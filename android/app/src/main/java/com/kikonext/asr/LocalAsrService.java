package com.kikonext.asr;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.os.IBinder;
import android.os.SystemClock;
import android.os.PowerManager;
import android.util.Log;

import okhttp3.Call;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicReference;

public final class LocalAsrService extends Service {
    private static final String CHANNEL = "kikonext_local_asr";
    private static final String SILENT_CHANNEL = "kikonext_local_asr_silent";
    private static final int NOTIFICATION = 0x4b41;
    private static final int CHUNK_FRAMES = 800;
    private static final List<String> TEMP_FILES = List.of("audio.part", "audio", "stereo-16k.pcm", "vad.bin");
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private AsrEnvironment asr;
    private volatile boolean destroyed;
    private volatile String stopReason = "The Local ASR service stopped";
    private volatile Job active;
    private int startId;
    private volatile int queuePosition;
    private final Runnable notificationUpdate = this::updateNotification;

    private record Input(String jobId, String workId, String trackId, String trackTitle, String sourceType,
                         String source, Map<String, String> headers, String directory, String baseName, long previewMs) {
        static Input parse(Map<?, ?> args) {
            String sourceType = string(args, "sourceType");
            if (!"url".equals(sourceType) && !"file".equals(sourceType)) throw new IllegalArgumentException("Invalid sourceType");
            Map<String, String> headers = new LinkedHashMap<>();
            if (args.get("headers") != null) {
                if (!(args.get("headers") instanceof Map<?, ?> raw)) throw new IllegalArgumentException("Invalid headers");
                raw.forEach((key, value) -> {
                    if (!(key instanceof String name) || !(value instanceof String text)) {
                        throw new IllegalArgumentException("Expected string HTTP headers");
                    }
                    headers.put(name, text);
                });
            }
            String output = string(args, "outputBaseName");
            if (output.contains("/") || output.contains("\\") || output.equals(".") || output.equals("..")) {
                throw new IllegalArgumentException("outputBaseName must be a file name");
            }
            String source = string(args, "sourcePathOrUrl");
            if ("url".equals(sourceType) && okhttp3.HttpUrl.parse(source) == null) {
                throw new IllegalArgumentException("Expected an HTTP(S) source URL");
            }
            Object workId = args.get("workId");
            if (workId != null && !(workId instanceof String)) throw new IllegalArgumentException("Invalid workId");
            long preview = args.get("previewMs") instanceof Number n ? n.longValue() : -1;
            if (preview < -1 || preview > Long.MAX_VALUE / 1000) throw new IllegalArgumentException("Invalid position");
            return new Input(string(args, "jobId"), (String) workId, string(args, "trackId"),
                    string(args, "trackTitle"), sourceType, source, Map.copyOf(headers), string(args, "outputDir"), output, preview);
        }
    }

    private static String string(Map<?, ?> args, String key) {
        if (!(args.get(key) instanceof String value) || value.isBlank()) throw new IllegalArgumentException("Missing " + key);
        return value;
    }

    private static final class Job {
        final Input input;
        final long created = System.currentTimeMillis();
        final AtomicReference<Call> call = new AtomicReference<>();
        // Queue owns snapshots and retirement. Only the current worker advances watchdogs.
        final List<SubtitleWriter.Cue> cues = java.util.Collections.synchronizedList(new ArrayList<>());
        final Map<String, RtfWatchdog> watchdogs = new java.util.concurrent.ConcurrentHashMap<>();
        volatile int epoch;
        long updated = created;
        long lastProgress;
        String stage = "queued";
        String backend, modelId, modelName, lrc, vtt, error;
        Double latest, average;
        double rtfSum, progress;
        int completed, total, attemptsMeasured;
        volatile boolean reloadedClip;
        volatile Path directory;
        volatile StereoAudioDecoder.Decoded decoded;
        volatile List<AsmrSegmenter.SpeechSegment> clips;

        Job(Input input) { this.input = input; }

        boolean terminal() {
            return "completed".equals(stage) || "failed".equals(stage) || "cancelled".equals(stage);
        }

        Map<String, Object> toMap() {
            Map<String, Object> map = new LinkedHashMap<>();
            map.put("jobId", input.jobId());
            map.put("workId", input.workId());
            map.put("trackId", input.trackId());
            map.put("trackTitle", input.trackTitle());
            map.put("stage", stage);
            map.put("progress", progress);
            map.put("completedClips", completed);
            map.put("totalClips", total);
            map.put("latestRtf", latest);
            map.put("avgRtf", average);
            map.put("backend", backend);
            map.put("modelId", modelId);
            map.put("modelName", modelName);
            map.put("lrcPath", lrc);
            map.put("vttPath", vtt);
            map.put("error", error);
            map.put("createdAtMs", created);
            map.put("updatedAtMs", updated);
            return map;
        }

        void cancelCall() {
            Call request = call.get();
            if (request != null) request.cancel();
        }

        void cleanup() {
            if (directory == null) return;
            cleanupTemp(directory);
            directory = null;
            decoded = null;
            clips = null;
            cues.clear();
            watchdogs.clear();
        }
    }

    private record Run(Job job, int epoch) {}

    record PreviewResult(double advanceMs, boolean eof) {
        static PreviewResult from(StereoAudioDecoder.Decoded audio, List<AsmrSegmenter.SpeechSegment> clips) {
            if (audio == null) return new PreviewResult(0, false);
            double length = audio.totalSamples() * 1000.0 / StereoAudioDecoder.RATE;
            if (audio.previewEof()) return new PreviewResult(length, true);
            double advance = 30_000;
            if (clips != null) for (var clip : clips) advance = Math.max(advance, clip.endMs());
            return new PreviewResult(Math.min(length, advance), false);
        }
    }

    static final class Queue {
        private final Context context;
        private final AsrEnvironment asr;
        private final SharedPreferences history;
        private final Map<String, Job> live = new LinkedHashMap<>();
        private final Map<String, Map<String, Object>> previous = new LinkedHashMap<>();
        private Job running;
        private boolean cacheChecked;
        private Runnable notificationUpdate;
        private final PreviewGrace grace = new PreviewGrace();

        synchronized boolean endPreview(String id) {
            if (!grace.end(id)) return false;
            refreshNotification();
            return true;
        }

        synchronized long previewWait() {
            return grace.remaining(SystemClock.elapsedRealtime());
        }

        synchronized boolean hasPreview() {
            return previewWait() > 0 || live.values().stream()
                    .anyMatch(j -> j.input.previewMs() >= 0 && !j.terminal());
        }

        Queue(Context context, AsrEnvironment asr) {
            this.context = context;
            this.asr = asr;
            history = context.getSharedPreferences("kikonext_asr_jobs", MODE_PRIVATE);
            restore();
        }

        synchronized Map<String, Object> enqueue(Map<?, ?> args) {
            Input input = Input.parse(args);
            if (live.containsKey(input.jobId())) return live.get(input.jobId()).toMap();
            if (previous.containsKey(input.jobId())) return previous.get(input.jobId());
            Job job = new Job(input);
            if (input.previewMs() >= 0) grace.begin(input.jobId());
            live.put(input.jobId(), job);
            publish(job, true);
            startService(job);
            refreshNotification();
            return job.toMap();
        }

        synchronized boolean pause(String id) {
            Job job = live.get(id);
            if (job == null || job.terminal() || "paused".equals(job.stage) || "writing_subtitles".equals(job.stage)) return false;
            job.epoch++;
            job.stage = "paused";
            job.cancelCall();
            publish(job, true);
            refreshNotification();
            return true;
        }

        synchronized boolean resume(String id) {
            Job job = live.get(id);
            if (job == null || !"paused".equals(job.stage)) return false;
            job.stage = "queued";
            publish(job, true);
            startService(job);
            refreshNotification();
            return !job.terminal();
        }

        synchronized boolean cancel(String id) {
            Job job = live.get(id);
            if (job == null || job.terminal() || "writing_subtitles".equals(job.stage)) return false;
            job.epoch++;
            job.stage = "cancelled";
            job.cancelCall();
            publish(job, true);
            if (running != job) retire(job);
            refreshNotification();
            return true;
        }

        synchronized int pauseAll() {
            int count = 0;
            for (String id : List.copyOf(live.keySet())) if (pause(id)) count++;
            return count;
        }

        synchronized int resumeAll() {
            int count = 0;
            Job first = null;
            for (Job job : live.values()) {
                if (!"paused".equals(job.stage)) continue;
                job.stage = "queued";
                publish(job, true);
                if (first == null) first = job;
                count++;
            }
            if (first != null) {
                startService(first);
                if (first.terminal()) {
                    stopPending("Android could not start the Local ASR foreground service");
                    count = 0;
                }
                refreshNotification();
            }
            return count;
        }

        synchronized int cancelPending() {
            int count = 0;
            for (Job job : List.copyOf(live.values())) {
                if (job != running && ("queued".equals(job.stage) || "paused".equals(job.stage))
                        && cancel(job.input.jobId())) count++;
            }
            return count;
        }

        synchronized int queuedCount() {
            return (int) live.values().stream().filter(job -> job != running && "queued".equals(job.stage)).count();
        }

        synchronized void setNotificationUpdate(Runnable update) { notificationUpdate = update; }

        synchronized void clearNotificationUpdate(Runnable update) {
            if (notificationUpdate == update) notificationUpdate = null;
        }

        synchronized void refreshNotification() {
            if (notificationUpdate != null) asr.main.post(notificationUpdate);
        }

        private void startService(Job job) {
            try {
                context.startForegroundService(new Intent(context, LocalAsrService.class));
            } catch (RuntimeException failure) {
                job.stage = "failed";
                job.error = "Android could not start the Local ASR foreground service";
                publish(job, true);
                if (running != job) retire(job);
            }
        }

        synchronized List<Map<String, Object>> get() {
            var snapshots = new ArrayList<>(previous.values());
            live.values().stream().filter(job -> job.input.previewMs() < 0).forEach(job -> snapshots.add(job.toMap()));
            snapshots.sort((a, b) -> Long.compare((Long) a.get("createdAtMs"), (Long) b.get("createdAtMs")));
            return snapshots;
        }

        synchronized List<Map<String, Object>> clearFinished() {
            if (!previous.isEmpty()) {
                var edit = history.edit();
                previous.keySet().forEach(edit::remove);
                edit.apply();
                previous.clear();
            }
            return get();
        }

        synchronized Run next() {
            if (running != null) return null;
            for (Job job : live.values()) {
                if ("queued".equals(job.stage)) {
                    running = job;
                    return new Run(job, job.epoch);
                }
            }
            return null;
        }

        synchronized void clearAbandonedCache() {
            if (cacheChecked) return;
            cacheChecked = true;
            File root = new File(context.getCacheDir(), "local-asr");
            File[] entries = root.listFiles((directory, name) -> name.startsWith("job-"));
            if (entries != null) for (File entry : entries) cleanupTemp(entry.toPath());
        }

        synchronized boolean hasWork() {
            return running != null || live.values().stream().anyMatch(job -> "queued".equals(job.stage));
        }

        synchronized void stopPending(String reason) {
            for (Job job : List.copyOf(live.values())) {
                if (job != running && "queued".equals(job.stage)) {
                    fail(job, job.epoch, reason);
                    retire(job);
                }
            }
        }

        synchronized void release(Job job) {
            if (job == running) running = null;
            if (job.terminal()) retire(job);
            refreshNotification();
        }

        private void retire(Job job) {
            live.remove(job.input.jobId(), job);
            if (job.input.previewMs() < 0) previous.put(job.input.jobId(), job.toMap());
            job.cleanup();
        }

        synchronized void progress(Job job, Runnable check, double value) {
            check.run();
            long now = System.nanoTime();
            job.progress = Math.max(job.progress, Math.min(1, value));
            if (now - job.lastProgress >= 300_000_000L) {
                job.lastProgress = now;
                publish(job, false);
            }
        }

        synchronized void stage(Job job, Runnable check, String stage, double progress, String details) {
            check.run();
            job.stage = stage;
            job.progress = Math.max(job.progress, progress);
            logStage(job, details);
            publish(job, true);
        }

        private void logStage(Job job, String details) {
            String message = job.stage + " [" + job.input.jobId() + "] " + details;
            asr.log.add("INFO", "Local ASR", message);
            Log.i("LocalAsr", message);
        }

        synchronized void backend(Job job, Runnable check, String backend, String selectedId) {
            check.run();
            if (!backend.equals(job.backend) || !selectedId.equals(job.modelId)) {
                var model = asr.models.activeModel(selectedId);
                job.modelId = model.id();
                job.modelName = asr.models.displayName(model);
                job.backend = backend;
                publish(job, true);
            }
        }

        synchronized void segmented(Job job, Runnable check, int frames, List<AsmrSegmenter.SpeechSegment> clips) {
            check.run();
            job.clips = List.copyOf(clips);
            job.total = clips.size();
            logStage(job, "Processed " + frames + " frames and emitted " + job.total + " speech segments");
            publish(job, true);
        }

        synchronized void accept(Job job, Runnable check, AsmrSegmenter.SpeechSegment clip,
                                 AsrInferenceBackend.Recognition result, double rtf) {
            check.run();
            job.stage = "transcribing";
            job.completed++;
            job.reloadedClip = false;
            if (result != null) {
                job.latest = rtf;
                job.rtfSum += rtf;
                job.average = job.rtfSum / ++job.attemptsMeasured;
                if (!result.text().isBlank()) {
                    double end = Math.min(clip.endMs(), job.decoded.totalSamples() * 1000.0 / StereoAudioDecoder.RATE);
                    job.cues.add(new SubtitleWriter.Cue(clip.startMs(), end, result.text()));
                    asr.emit(Map.of("type", job.input.previewMs() >= 0 ? "live_cue" : "segment_emitted", "jobId", job.input.jobId(), "trackId", job.input.trackId(),
                            "startMs", clip.startMs(), "endMs", end, "text", result.text(), "channel", clip.channel(), "rtf", rtf));
                }
            }
            job.progress = Math.max(job.progress, .4 + .55 * job.completed / job.total);
            publish(job, true);
        }

        synchronized void finishPreview(Job job, Runnable check) {
            check.run();
            job.stage = "completed";
            publish(job, false);
        }

        synchronized void complete(Job job, SubtitleWriter.Paths paths) {
            if (job.terminal()) return;
            job.lrc = paths.lrc().toAbsolutePath().toString();
            job.vtt = paths.vtt().toAbsolutePath().toString();
            job.stage = "completed";
            job.progress = 1;
            logStage(job, "backend=" + job.backend + ", segments=" + job.cues.size() + "/" + job.total
                    + ", latestRtf=" + job.latest + ", averageRtf=" + job.average
                    + ", lrc=" + job.lrc + ", vtt=" + job.vtt);
            publish(job, true);
        }

        synchronized void fail(Job job, int epoch, String message) {
            if (job.epoch != epoch || job.terminal()) return;
            job.stage = "failed";
            job.error = message;
            asr.log.add("ERROR", "Local ASR", message);
            Log.e("LocalAsr", "failed [" + job.input.jobId() + "]");
            publish(job, true);
        }

        private void publish(Job job, boolean persist) {
            job.updated = System.currentTimeMillis();
            if (job.input.previewMs() >= 0) {
                if (job.terminal() || "paused".equals(job.stage)) {
                    var result = PreviewResult.from(job.decoded, job.clips);
                    if ("completed".equals(job.stage)) {
                        grace.completed(job.input.jobId(), result.eof(), SystemClock.elapsedRealtime());
                    }
                    asr.emit(Map.of("type","live_window","jobId",job.input.jobId(),"stage",job.stage,
                            "advanceMs", result.advanceMs(), "eof", result.eof()));
                }
                return;
            }
            Map<String, Object> snapshot = job.toMap();
            if (persist) history.edit().putString(job.input.jobId(), serialize(snapshot)).apply();
            asr.emit(Map.of("type", "job_update", "job", snapshot));
        }

        private static String serialize(Map<String, Object> map) {
            JSONObject json = new JSONObject();
            try {
                for (var entry : map.entrySet()) {
                    json.put(entry.getKey(), entry.getValue() == null ? JSONObject.NULL : entry.getValue());
                }
                return json.toString();
            } catch (JSONException invalid) {
                throw new IllegalStateException(invalid);
            }
        }

        private void restore() {
            history.getAll().forEach((id, stored) -> {
                if (!(stored instanceof String value)) return;
                try {
                    JSONObject json = new JSONObject(value);
                    Map<String, Object> map = new LinkedHashMap<>();
                    for (var keys = json.keys(); keys.hasNext();) {
                        String key = keys.next();
                        map.put(key, json.isNull(key) ? null : json.get(key));
                    }
                    map.put("createdAtMs", json.getLong("createdAtMs"));
                    if (!List.of("completed", "failed", "cancelled").contains(json.optString("stage"))) {
                        map.put("stage", "failed");
                        map.put("error", "Local ASR was interrupted when the app process stopped");
                        map.put("updatedAtMs", System.currentTimeMillis());
                        history.edit().putString(id, serialize(map)).apply();
                    }
                    previous.put(id, map);
                } catch (JSONException ignored) {
                    // An invalid history entry cannot be resumed.
                }
            });
        }
    }

    @Override public void onCreate() {
        super.onCreate();
        asr = AsrEnvironment.get(this);
        var manager = getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel(CHANNEL, "Local ASR", NotificationManager.IMPORTANCE_LOW));
        var silent = new NotificationChannel(SILENT_CHANNEL, "Local ASR (silent)", NotificationManager.IMPORTANCE_MIN);
        silent.setSound(null, null);
        silent.enableVibration(false);
        manager.createNotificationChannel(silent);
        asr.jobs.setNotificationUpdate(notificationUpdate);
    }

    @Override public int onStartCommand(Intent intent, int flags, int id) {
        asr.main.removeCallbacks(idleStop);
        startId = id;
        startForeground(NOTIFICATION, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        worker.execute(this::drain);
        return START_NOT_STICKY;
    }

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public void onTimeout(int id, int type) {
        stopReason = "Android reached the foreground data-sync time limit";
        shutdownRuntime();
        asr.jobs.stopPending(stopReason);
        stopSelf(id);
    }

    private void shutdownRuntime() {
        if (destroyed) return;
        synchronized (asr.jobs) {
            destroyed = true;
            Job job = active;
            if (job != null && !"paused".equals(job.stage) && !"queued".equals(job.stage)) {
                asr.jobs.fail(job, job.epoch, stopReason);
                job.cancelCall();
            }
        }
        asr.engine.cancelActiveRequest();
        // Never wait for native inference or process teardown on the main thread.
        asr.commands.execute(() -> {
            // A replacement service may already have started another clip.
            synchronized (asr.runtimeLock) { asr.unloadRuntime(); }
        });
    }

    @Override public void onDestroy() {
        shutdownRuntime();
        asr.main.removeCallbacks(idleStop);
        asr.jobs.clearNotificationUpdate(notificationUpdate);
        worker.shutdownNow();
        super.onDestroy();
    }

    private final Runnable idleStop = this::stopWhenIdle;

    private void stopWhenIdle() {
        asr.main.removeCallbacks(idleStop);
        if (destroyed || startId == 0 || asr.jobs.hasWork()) return;
        long remaining = asr.jobs.previewWait();
        if (remaining > 0) asr.main.postDelayed(idleStop, remaining);
        else stopSelfResult(startId);
    }

    private void updateNotification() {
        if (!destroyed && startId != 0 && asr.jobs.hasWork()) {
            getSystemService(NotificationManager.class).notify(NOTIFICATION, notification());
        } else if (!destroyed && startId != 0) {
            stopWhenIdle();
        }
    }

    private Notification notification() {
        boolean silent = "silent_background".equals(asr.settings.get().performancePreset());
        int position = active == null ? queuePosition + 1 : Math.max(1, queuePosition);
        int total = position + asr.jobs.queuedCount() - (active == null ? 1 : 0);
        String progress = total > 1 ? " (" + position + "/" + total + ")" : "";
        Job current = active;
        boolean preview = asr.jobs.hasPreview() && (current == null || current.input.previewMs() >= 0);
        var builder = new Notification.Builder(this, silent ? SILENT_CHANNEL : CHANNEL);
        if (preview && android.os.Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        }
        return builder.setContentTitle("KikoNext · 本地听写")
                .setContentText(preview ? "随听字幕已开启" : "正在处理听写队列" + progress)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setOngoing(true).setOnlyAlertOnce(true).build();
    }

    private void drain() {
        asr.jobs.clearAbandonedCache();
        while (!destroyed) {
            Run run = asr.jobs.next();
            if (run == null) {
                queuePosition = 0;
                break;
            }
            Job job = run.job();
            queuePosition++;
            active = job;
            asr.jobs.refreshNotification();
            int epoch = run.epoch();
            var wakeLock = getSystemService(PowerManager.class).newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK, "KikoNext:LocalAsr");
            try {
                wakeLock.setReferenceCounted(false);
                long[] renewed = {SystemClock.elapsedRealtime()};
                wakeLock.acquire(600_000L);
                Runnable checkpoint = () -> {
                    if (destroyed || job.epoch != epoch) throw new CancellationException();
                    long now = SystemClock.elapsedRealtime();
                    if (now - renewed[0] >= 300_000L) {
                        wakeLock.acquire(600_000L);
                        renewed[0] = now;
                    }
                };
                runJob(job, checkpoint);
            } catch (CancellationException stopped) {
                asr.jobs.fail(job, epoch, destroyed ? stopReason : "ASR runtime unloaded");
            } catch (Exception failure) {
                String message = failure instanceof IOException ? failure.getMessage() : "Local ASR failed: " + failure.getClass().getSimpleName();
                if (message == null) message = "Local ASR failed";
                asr.jobs.fail(job, epoch, destroyed ? stopReason : message);
            } finally {
                if (wakeLock.isHeld()) wakeLock.release();
                active = null;
                asr.jobs.release(job);
            }
        }
        asr.main.post(idleStop);
    }

    private void runJob(Job job, Runnable check) throws Exception {
        check.run();
        if (job.directory == null) {
            Path root = getCacheDir().toPath().resolve("local-asr");
            Files.createDirectories(root);
            job.directory = Files.createTempDirectory(root, "job-");
        }
        boolean preview = job.input.previewMs() >= 0;
        if (preview && job.decoded == null) {
            asr.jobs.stage(job, check, "decoding_stereo", .12, "Decoding preview");
            job.decoded = StereoAudioDecoder.preview(job.input.source(),
                    "url".equals(job.input.sourceType()) ? job.input.headers() : null, job.input.previewMs(),
                    job.directory.resolve("stereo-16k.pcm").toFile(), check);
        } else if (job.decoded == null) {
            File source = "url".equals(job.input.sourceType()) ? downloadAudio(job, check) : new File(job.input.source());
            asr.jobs.stage(job, check, "decoding_stereo", .12, "Decoding audio to 16 kHz PCM");
            job.decoded = StereoAudioDecoder.decode(source, job.directory.resolve("stereo-16k.pcm").toFile(), check,
                    value -> asr.jobs.progress(job, check, .12 + .16 * clamp(value)));
            if ("url".equals(job.input.sourceType())) Files.deleteIfExists(source.toPath());
        }
        if (job.clips == null) {
            int frames = Math.toIntExact((job.decoded.totalSamples() - 1) / StereoPcenExtractor.HOP_LENGTH + 1);
            asr.jobs.stage(job, check, "vad_segmenting", .28, "Analyzing " + frames + " frames");
            List<AsmrSegmenter.SpeechSegment> clips;
            synchronized (asr.vadLock) {
                check.run();
                clips = segment(job, check, frames);
            }
            if (preview && !job.decoded.previewEof()) clips = clips.stream().filter(c -> c.startMs() < 30000).collect(java.util.stream.Collectors.toList());
            asr.jobs.segmented(job, check, frames, clips);
        }
        if (job.completed < job.total) {
            asr.jobs.stage(job, check, "loading_model", .36, "Preparing the local ASR model");
            synchronized (asr.runtimeLock) {
                check.run();
                var configuration = asr.settings.get();
                asr.jobs.backend(job, check, asr.backend(configuration).ensureLoaded(configuration, check), configuration.activeModelId());
            }
            asr.jobs.stage(job, check, "transcribing", .4,
                    "Transcribing " + (job.total - job.completed) + " of " + job.total + " clips");
            for (int i = job.completed; i < job.total; i++) {
                check.run();
                if (i > 0) gap(asr.settings.get().bulkGapMillis(), check);
                var clip = job.clips.get(i);
                byte[] pcm = StereoAudioDecoder.readSegmentMono(job.decoded.pcmFile(), job.decoded.totalSamples(), clip);
                synchronized (asr.runtimeLock) {
                    transcribe(job, clip, pcm, check);
                }
            }
        }
        if (preview) {
            asr.jobs.finishPreview(job, check);
            return;
        }
        asr.jobs.stage(job, check, "writing_subtitles", .95, "Writing LRC and WebVTT subtitles");
        var paths = SubtitleWriter.write(Paths.get(job.input.directory()), job.input.baseName(), List.copyOf(job.cues));
        asr.jobs.complete(job, paths);
    }

    private File downloadAudio(Job job, Runnable check) throws IOException, InterruptedException {
        Path audio = job.directory.resolve("audio");
        if (Files.isRegularFile(audio)) return audio.toFile();
        asr.jobs.stage(job, check, "downloading_audio", 0, "Downloading the source audio");
        Path part = job.directory.resolve("audio.part");
        for (int attempt = 1; ; attempt++) {
            try {
                ResumableDownload.get(asr.http, job.input.source(), job.input.headers(), part.toFile(), -1, job.call,
                        check, (bytes, total) -> {
                            if (total > 0) asr.jobs.progress(job, check, .12 * bytes / total);
                        });
                SubtitleWriter.replace(part, audio);
                return audio.toFile();
            } catch (IOException failure) {
                check.run();
                if (attempt >= 3) throw failure;
                gap(250 << (attempt - 1), check);
            }
        }
    }

    private List<AsmrSegmenter.SpeechSegment> segment(Job job, Runnable check, int frames) throws Exception {
        var pcm = job.decoded;
        var extractor = new StereoPcenExtractor();
        var vad = asr.windowVad(getAssets());
        Path values = job.directory.resolve("vad.bin");
        try (var reader = new StereoAudioDecoder.Reader(pcm.pcmFile(), pcm.totalSamples());
             var file = FileChannel.open(values, StandardOpenOption.READ, StandardOpenOption.WRITE,
                     StandardOpenOption.CREATE, StandardOpenOption.TRUNCATE_EXISTING)) {
            final int frameBytes = 3 * Float.BYTES;
            ByteBuffer mapped = file.map(FileChannel.MapMode.READ_WRITE, 0, (long) frames * frameBytes).order(ByteOrder.LITTLE_ENDIAN);
            for (int from = 0; from < frames;) {
                check.run();
                int to = Math.min(from + CHUNK_FRAMES, frames);
                var chunk = extractor.extractWindow(reader, from, to, pcm.isMono());
                float[][] probabilities = vad.runChunk(chunk.tensorNCHW(), chunk.frames());
                for (int i = 0; i < chunk.frames(); i++) {
                    mapped.putFloat(probabilities[i][0]).putFloat(probabilities[i][1]).putFloat(chunk.leftRatio()[i]);
                }
                from = to;
                asr.jobs.progress(job, check, .28 + .08 * from / frames);
            }
            return AsmrSegmenter.segment(frames, new AsmrSegmenter.Frames() {
                @Override public float speech(int i) {
                    if ((i & 1023) == 0) check.run();
                    return mapped.getFloat(i * frameBytes);
                }
                @Override public float nonverbal(int i) { return mapped.getFloat(i * frameBytes + Float.BYTES); }
                @Override public float ratio(int i) { return mapped.getFloat(i * frameBytes + 2 * Float.BYTES); }
            });
        } finally {
            Files.deleteIfExists(values);
        }
    }

    private void transcribe(Job job, AsmrSegmenter.SpeechSegment clip, byte[] pcm, Runnable check) throws Exception {
        if (pcm.length == 0) {
            asr.jobs.accept(job, check, clip, null, 0);
            return;
        }
        double duration = pcm.length / (2.0 * StereoAudioDecoder.RATE);
        RtfWatchdog watchdog = null;
        AsrSettingsStore.Settings previous = null;
        while (true) {
            check.run();
            var configuration = asr.settings.get();
            var inference = asr.backend(configuration);
            AsrInferenceBackend.Recognition result;
            try {
                result = inference.transcribe(pcm, configuration, check, job.call,
                        backend -> asr.jobs.backend(job, check, backend, configuration.activeModelId()));
            } catch (IOException failure) {
                check.run();
                if (job.reloadedClip || !(inference instanceof LlamaAsrEngine llama)
                        || !llama.needsTransportRecovery(failure)) throw failure;
                asr.jobs.stage(job, check, "recovering", job.progress, "Reloading the runtime after a transport error");
                job.reloadedClip = true;
                inference.unload();
                if (watchdog != null) watchdog.resetStrikes();
                continue;
            }
            RtfWatchdog current = job.watchdogs.computeIfAbsent(job.backend, name ->
                    new RtfWatchdog("ONNX".equals(name) ? "CPU" : name));
            if (current != watchdog || previous == null || configuration.rtfWatchdogEnabled() != previous.rtfWatchdogEnabled()
                    || !java.util.Objects.equals(configuration.rtfManualLimit(), previous.rtfManualLimit())) current.resetStrikes();
            watchdog = current;
            previous = configuration;
            var decision = watchdog.observe(configuration.rtfWatchdogEnabled(), configuration.rtfManualLimit(),
                    duration, result.seconds(), result.clean());
            if (decision == RtfWatchdog.Decision.ACCEPT) {
                asr.jobs.accept(job, check, clip, result, result.seconds() / duration);
                return;
            }
            asr.jobs.stage(job, check, "recovering", job.progress, "Retrying a clip after an RTF overrun");
            asr.log.add("WARN", "RTF watchdog", decision == RtfWatchdog.Decision.RELOAD ? "Three overruns, reloading runtime"
                    : "Overrun, withholding result and retrying the clip");
            if (decision == RtfWatchdog.Decision.RELOAD) {
                if (job.reloadedClip) throw new IOException("ASR clip exceeded the RTF limit after reloading");
                job.reloadedClip = true;
                inference.unload();
            }
        }
    }

    private static double clamp(double value) { return Math.max(0, Math.min(1, value)); }

    private static void cleanupTemp(Path directory) {
        if (!Files.isDirectory(directory, java.nio.file.LinkOption.NOFOLLOW_LINKS)) return;
        for (String name : TEMP_FILES) {
            try { Files.deleteIfExists(directory.resolve(name)); } catch (IOException ignored) {}
        }
        try { Files.deleteIfExists(directory); } catch (IOException ignored) {}
    }

    private static void gap(int millis, Runnable check) throws InterruptedException {
        for (int left = millis; left > 0; left -= 50) {
            check.run();
            Thread.sleep(Math.min(50, left));
        }
    }
}
