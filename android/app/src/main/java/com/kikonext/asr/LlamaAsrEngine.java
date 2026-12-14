package com.kikonext.asr;

import android.content.Context;
import android.util.Log;

import com.meteor.kikoeruflutter.BuildConfig;

import okhttp3.Call;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.InetAddress;
import java.net.Proxy;
import java.net.ServerSocket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;
import java.util.regex.Pattern;

final class LlamaAsrEngine implements AsrInferenceBackend {
    private static final String HOST = "127.0.0.1";
    private static final String NICE = "/system/bin/nice";
    private static final long LOAD_TIMEOUT_NS = TimeUnit.SECONDS.toNanos(75);
    private static final Pattern OFFLOAD = Pattern.compile("offloaded (\\d+)/(\\d+) layers");
    private static final MediaType JSON = MediaType.get("application/json; charset=utf-8");

    record Layers(int offloaded, int total) {}
    private record Probe(boolean verified, String message) {}

    private record LaunchConfig(String backendMode, AsrModelManager.ModelFiles files,
                                AsrSettingsStore.EffectiveConfig effective, String affinityMask) {
        String activeModelId() { return files.entry().id(); }
        File mainPath() { return files.main(); }
        File mmprojPath() { return files.mmproj(); }

        String prompt() {
            String custom = files.entry().customPrompt();
            return custom == null || custom.isBlank() ? "Transcribe the audio." : custom;
        }
    }

    private static final class Session {
        final Process process;
        final String url, key, backend;
        final LaunchConfig launch;
        volatile Layers layers = new Layers(0, 0);
        volatile boolean ready;
        long loadMs;

        Session(Process process, int port, String key, String backend, LaunchConfig launch) {
            this.process = process;
            url = "http://" + HOST + ":" + port;
            this.key = key;
            this.backend = backend;
            this.launch = launch;
        }

        boolean usable(LaunchConfig config) {
            return ready && process.isAlive() && launch.equals(config);
        }
    }

    private final Context context;
    private final AsrModelManager models;
    private final AsrSettingsStore settings;
    private final AsrRuntimeLog log;
    private final Consumer<Map<String, Object>> emit;
    private final ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor();
    private final OkHttpClient localhost = new OkHttpClient.Builder().proxy(Proxy.NO_PROXY)
            .connectTimeout(3, TimeUnit.SECONDS).readTimeout(90, TimeUnit.SECONDS)
            .callTimeout(120, TimeUnit.SECONDS).retryOnConnectionFailure(false).build();
    private final OkHttpClient health = localhost.newBuilder().callTimeout(2, TimeUnit.SECONDS).build();
    private final AtomicReference<Call> activeRequest = new AtomicReference<>();
    private final java.util.concurrent.atomic.AtomicLong cancellations = new java.util.concurrent.atomic.AtomicLong();
    private Path stagedHtp;
    private volatile Session session;
    private volatile Probe probe;
    private volatile boolean vadModelReady;
    private volatile CpuTopology.Snapshot topology = new CpuTopology.Snapshot(List.of(), false);
    private final Object idleLock = new Object();
    private ScheduledFuture<?> idleTask;
    private long idleGeneration;

    LlamaAsrEngine(Context context, AsrModelManager models, AsrSettingsStore settings, AsrRuntimeLog log,
                   Consumer<Map<String, Object>> emit) {
        this.context = context;
        this.models = models;
        this.settings = settings;
        this.log = log;
        this.emit = emit;
        var prefs = context.getSharedPreferences("kikonext_asr_runtime", Context.MODE_PRIVATE);
        probe = new Probe(!BuildConfig.CPU_ONLY && prefs.getBoolean("htpVerifiedB12470", false),
                BuildConfig.CPU_ONLY ? "ARM64 CPU runtime" : prefs.getString("htpProbeMessage", "HTP0 has not been tested"));
    }

    void verifyVadAsset() {
        topology = CpuTopology.detect();
        try (var in = context.getAssets().open(V3CrnnVad.ASSET)) {
            vadModelReady = V3CrnnVad.SHA256.equals(AsrModelManager.sha256(in, () -> {}));
            if (!vadModelReady) log.add("ERROR", "VAD", "Bundled model checksum mismatch");
        } catch (IOException e) {
            log.add("ERROR", "VAD", "Bundled model is unavailable");
        }
        publish();
    }

    @Override public Map<String, Object> runtimeInfo() {
        Session current = session;
        Probe verification = probe;
        boolean loaded = current != null && current.ready && current.process.isAlive();
        Map<String, Object> map = new LinkedHashMap<>();
        map.put("flavor", BuildConfig.FLAVOR);
        map.put("cpuOnly", BuildConfig.CPU_ONLY);
        map.put("runtimeLabel", BuildConfig.RUNTIME_LABEL);
        map.put("vadModelReady", vadModelReady);
        map.put("vadModelSha256", V3CrnnVad.SHA256);
        map.put("supportedBackends", BuildConfig.CPU_ONLY ? List.of("CPU") : List.of("auto", "HTP0", "CPU"));
        map.put("activeBackend", loaded ? current.backend : null);
        map.put("activeModelId", loaded ? current.launch.activeModelId() : settings.get().activeModelId());
        map.put("cpuTopology", topology.toMap());
        map.put("activeAffinityMask", loaded ? current.launch.affinityMask() : null);
        map.put("modelLoaded", loaded);
        map.put("htpVerified", verification.verified());
        map.put("htpProbeMessage", verification.message());
        return map;
    }

    @Override public synchronized String ensureLoaded(AsrSettingsStore.Settings configuration, Runnable checkpoint) throws IOException {
        checkpoint = cancellable(checkpoint);
        stopIdleTimer();
        try {
            return load(configuration, checkpoint).backend;
        } finally {
            scheduleIdle();
        }
    }

    private Session load(AsrSettingsStore.Settings configuration, Runnable checkpoint) throws IOException {
        checkpoint.run();
        LaunchConfig launch;
        try {
            var files = models.files(configuration.activeModelId());
            if (!"gguf".equals(files.entry().format())) throw new IOException("Select a GGUF ASR model");
            topology = CpuTopology.detect();
            var effective = configuration.resolveEffectiveConfig(topology);
            launch = new LaunchConfig(configuration.backendMode(), files, effective,
                    topology.tasksetAvailable() ? effective.affinityMaskHex() : null);
        } catch (IOException failure) {
            closeSession();
            throw failure;
        }
        if (session != null && session.usable(launch)) return session;
        closeSession();
        if (BuildConfig.CPU_ONLY || "CPU".equals(configuration.backendMode())) {
            return start("CPU", launch, checkpoint);
        }
        try {
            return start("HTP0", launch, checkpoint);
        } catch (IOException ex) {
            checkpoint.run();
            markHtp(false, ex.getMessage());
            if (!"auto".equals(configuration.backendMode())) throw ex;
            log.add("WARN", "llama-server", "HTP0 unavailable, trying CPU");
            return start("CPU", launch, checkpoint);
        }
    }

    private Session start(String backend, LaunchConfig launch, Runnable checkpoint) throws IOException {
        long startedNs = System.nanoTime();
        var nativeDir = new File(context.getApplicationInfo().nativeLibraryDir);
        var executable = new File(nativeDir, "libllama_asr_cli.so");
        if (!executable.canExecute()) throw new IOException("This build is missing the executable ARM64 runtime");
        boolean cpu = "CPU".equals(backend);
        Path htp = cpu ? null : stageHtpAssets();
        if (!cpu && htp == null) throw new IOException("This build is missing the Hexagon runtime assets");

        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getByName(HOST))) {
            port = socket.getLocalPort();
        }
        String key = UUID.randomUUID().toString();
        var effective = launch.effective();
        var command = new ArrayList<String>();
        if (launch.affinityMask() != null) command.addAll(List.of(CpuTopology.TASKSET, launch.affinityMask()));
        if (effective.nice() != 0) {
            if (new File(NICE).canExecute()) command.addAll(List.of(NICE, "-n", Integer.toString(effective.nice())));
            else log.add("WARN", "llama-server", "Android nice is unavailable");
        }
        // b12470 rejects explicit CPU device names. "none" disables accelerator offload.
        command.addAll(List.of(executable.getAbsolutePath(), "--host", HOST, "--port", Integer.toString(port),
                "--api-key", key, "-m", launch.mainPath().getAbsolutePath(),
                "--mmproj", launch.mmprojPath().getAbsolutePath(),
                "--device", cpu ? "none" : "HTP0", "-ngl", cpu ? "0" : "99", "--no-mmproj-offload",
                "-t", Integer.toString(effective.threads()), "--threads-batch", Integer.toString(effective.threads()),
                "-b", Integer.toString(effective.batchSize()), "--ubatch-size", Integer.toString(effective.ubatchSize()),
                "--cache-ram", "0", "-c", Integer.toString(effective.contextSize()), "-n",
                Integer.toString(effective.maxTokens()), "--parallel", "1", "-lv", "4"));
        var builder = new ProcessBuilder(command).directory(nativeDir).redirectErrorStream(true);
        builder.environment().put("LD_LIBRARY_PATH", nativeDir.getAbsolutePath() + ":/system/lib64:/vendor/lib64");
        if (htp != null) builder.environment().put("ADSP_LIBRARY_PATH", htp.toString());
        checkpoint.run();
        log.add("INFO", "llama-server", "Starting " + backend);
        Process process;
        try {
            process = builder.start();
        } catch (IOException error) {
            // ProcessBuilder exceptions can include command arguments.
            throw new IOException("Could not start the " + backend + " runtime");
        }
        var current = new Session(process, port, key, backend, launch);
        session = current;
        var reader = new Thread(() -> readLogs(current), "kikonext-llama-log");
        reader.setDaemon(true);
        reader.start();
        boolean success = false;
        try {
            waitForHealth(current, checkpoint);
            if (!cpu && current.layers.offloaded() == 0) throw new IOException("HTP0 did not report offloaded layers");
            current.loadMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startedNs);
            current.ready = true;
            log.add("INFO", "模型", "已加载 · " + current.backend + " · " + current.loadMs + " ms");
            if (!cpu) {
                String message = offloadMessage(current.layers);
                markHtp(true, message);
                Log.i("LocalAsr", message);
            }
            publish();
            success = true;
            return current;
        } finally {
            if (!success) closeSession();
        }
    }

    private Path stageHtpAssets() throws IOException {
        if (BuildConfig.CPU_ONLY) return null;
        if (stagedHtp != null) return stagedHtp;
        String[] assets = context.getAssets().list("htp");
        if (assets == null || assets.length == 0) return null;
        Path directory = context.getFilesDir().toPath().resolve("asr-htp");
        Files.createDirectories(directory);
        for (String asset : assets) {
            Path temporary = Files.createTempFile(directory, ".htp-", ".so");
            try (var in = context.getAssets().open("htp/" + asset)) {
                Files.copy(in, temporary, StandardCopyOption.REPLACE_EXISTING);
                SubtitleWriter.replace(temporary, directory.resolve(asset));
            } finally {
                Files.deleteIfExists(temporary);
            }
        }
        stagedHtp = directory;
        return directory;
    }

    static boolean healthReady(String backend, Layers layers) throws IOException {
        if ("CPU".equals(backend) || layers.offloaded() > 0) return true;
        if (layers.total() > 0) throw new IOException("HTP0 offloaded 0/" + layers.total() + " layers");
        return false; // The log reader has not seen an offload report yet.
    }

    private void waitForHealth(Session current, Runnable checkpoint) throws IOException {
        long start = System.nanoTime();
        var request = new Request.Builder().url(current.url + "/health").header("Authorization", "Bearer " + current.key);
        while (System.nanoTime() - start < LOAD_TIMEOUT_NS) {
            checkpoint.run();
            if (!current.process.isAlive()) {
                throw new IOException(current.backend + " runtime exited (" + current.process.exitValue() + ")");
            }
            Call call = health.newCall(request.build());
            activeRequest.set(call);
            boolean healthy = false;
            try {
                checkpoint.run();
                try (var response = call.execute()) {
                    healthy = response.isSuccessful();
                }
            } catch (IOException pending) {
                // The server socket may not yet be listening.
            } finally {
                activeRequest.compareAndSet(call, null);
            }
            checkpoint.run();
            if (healthy && healthReady(current.backend, current.layers)) return;
            try {
                Thread.sleep(200);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new IOException("Runtime load interrupted");
            }
        }
        throw new IOException("Timed out waiting for " + current.backend + " runtime and offload confirmation");
    }

    private void readLogs(Session current) {
        try (var reader = new BufferedReader(new InputStreamReader(current.process.getInputStream(), StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null;) {
                var match = OFFLOAD.matcher(line);
                if (match.find()) current.layers = new Layers(Integer.parseInt(match.group(1)), Integer.parseInt(match.group(2)));
                String lower = line.toLowerCase(java.util.Locale.ROOT);
                String level = lower.contains(" error") || lower.startsWith("error") ? "ERROR"
                        : lower.contains(" warn") || lower.startsWith("warn") ? "WARN" : "INFO";
                log.add(level, "llama-server", line, current.key);
            }
        } catch (IOException ignored) {
            // Process teardown can close the pipe.
        } finally {
            try {
                if (current.process.waitFor(200, TimeUnit.MILLISECONDS) && session == current && current.ready) publish();
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        }
    }

    @Override public synchronized Recognition transcribe(byte[] pcm, AsrSettingsStore.Settings configuration, Runnable checkpoint,
                                        AtomicReference<Call> request, Consumer<String> backend) throws Exception {
        checkpoint = cancellable(checkpoint);
        stopIdleTimer();
        try {
            Session current = load(configuration, checkpoint);
            backend.accept(current.backend);
            return recognize(current, pcm, checkpoint, request);
        } finally {
            scheduleIdle();
        }
    }

    private Recognition recognize(Session current, byte[] pcm, Runnable checkpoint, AtomicReference<Call> owner)
            throws Exception {
        String audio = Base64.getEncoder().encodeToString(wave(pcm));
        var content = new JSONArray()
                .put(new JSONObject().put("type", "text").put("text", current.launch.prompt()))
                .put(new JSONObject().put("type", "input_audio").put("input_audio",
                        new JSONObject().put("data", audio).put("format", "wav")));
        var payload = new JSONObject().put("messages", new JSONArray()
                .put(new JSONObject().put("role", "user").put("content", content)))
                .put("temperature", 0).put("max_tokens", current.launch.effective().maxTokens()).put("stream", true);
        var request = new Request.Builder().url(current.url + "/v1/chat/completions").header("Authorization", "Bearer " + current.key)
                .post(RequestBody.create(payload.toString(), JSON)).build();
        Call call = localhost.newCall(request);
        activeRequest.set(call);
        owner.set(call);
        long started = System.nanoTime();
        try {
            checkpoint.run();
            try (var response = call.execute()) {
                if (!response.isSuccessful() || response.body() == null) {
                    throw new IOException("ASR inference returned HTTP " + response.code());
                }
                try (var reader = new BufferedReader(response.body().charStream())) {
                    StringBuilder raw = new StringBuilder();
                    boolean done = false, truncated = false;
                    for (String line; (line = reader.readLine()) != null;) {
                        checkpoint.run();
                        if (!line.startsWith("data:")) continue;
                        String data = line.substring(5).strip();
                        if ("[DONE]".equals(data)) {
                            done = true;
                            break;
                        }
                        var chunk = new JSONObject(data);
                        if (chunk.has("error")) throw new IOException("ASR server reported an inference error");
                        var choices = chunk.optJSONArray("choices");
                        if (choices == null || choices.length() == 0) continue;
                        var choice = choices.getJSONObject(0);
                        truncated |= "length".equals(choice.optString("finish_reason"));
                        var delta = choice.optJSONObject("delta");
                        if (delta == null || delta.isNull("content")) continue;
                        raw.append(delta.getString("content"));
                        var loop = RepetitionMonitor.check(stripPrefix(raw.toString()));
                        if (loop.triggered()) {
                            call.cancel();
                            log.add("WARN", "llama-server", "Stopped a repeating transcription");
                            return new Recognition(loop.cleanedText(), elapsedSeconds(started), false);
                        }
                    }
                    if (!done) throw new IOException("Incomplete ASR event stream");
                    return new Recognition(stripPrefix(raw.toString()), elapsedSeconds(started), !truncated);
                }
            }
        } catch (IOException failure) {
            checkpoint.run(); // Explicit unload must not trigger transport recovery.
            throw failure;
        } finally {
            owner.compareAndSet(call, null);
            activeRequest.compareAndSet(call, null);
        }
    }

    private static double elapsedSeconds(long started) { return (System.nanoTime() - started) / 1_000_000_000.0; }

    private static String stripPrefix(String text) {
        int marker = text.indexOf("<asr_text>");
        if (marker >= 0) text = text.substring(marker + "<asr_text>".length());
        return text.replace("<|im_end|>", "").replace("<|endoftext|>", "").strip();
    }

    static byte[] wave(byte[] pcm) {
        return ByteBuffer.allocate(44 + pcm.length).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(0x46464952).putInt(36 + pcm.length).putInt(0x45564157)
                .putInt(0x20746d66).putInt(16).putShort((short) 1).putShort((short) 1)
                .putInt(StereoAudioDecoder.RATE).putInt(StereoAudioDecoder.RATE * 2)
                .putShort((short) 2).putShort((short) 16).putInt(0x61746164).putInt(pcm.length).put(pcm).array();
    }

    @Override public synchronized Map<String, Object> selfTest(AsrSettingsStore.Settings configuration, Runnable checkpoint) {
        checkpoint = cancellable(checkpoint);
        stopIdleTimer();
        Session current = null;
        try {
            current = load(configuration, checkpoint);
            byte[] tone = new byte[StereoAudioDecoder.RATE * 4];
            var signal = ByteBuffer.wrap(tone).order(ByteOrder.LITTLE_ENDIAN);
            for (int i = 0; i < StereoAudioDecoder.RATE * 2; i++) {
                signal.putShort((short) (128 * Math.sin(2 * Math.PI * 440 * i / StereoAudioDecoder.RATE)));
            }
            try {
                recognize(current, tone, checkpoint, new AtomicReference<>());
            } catch (Exception failure) {
                if (!"HTP0".equals(current.backend) || !"auto".equals(configuration.backendMode())) throw failure;
                checkpoint.run();
                markHtp(false, "HTP0 failed the inference self-test");
                var launch = current.launch;
                closeSession();
                current = start("CPU", launch, checkpoint);
                recognize(current, tone, checkpoint, new AtomicReference<>());
            }
            String message = "CPU".equals(current.backend) ? "CPU inference verified" : offloadMessage(current.layers);
            return selfTestResult(true, current, message);
        } catch (Exception ex) {
            if (!(ex instanceof java.util.concurrent.CancellationException)
                    && current != null && "HTP0".equals(current.backend)) {
                markHtp(false, "HTP0 failed the inference self-test");
            }
            closeSession();
            String message = ex instanceof IOException ? ex.getMessage() : "ASR self-test failed";
            log.add("ERROR", "self-test", message);
            return selfTestResult(false, current, message);
        } finally {
            scheduleIdle();
        }
    }

    private Map<String, Object> selfTestResult(boolean ok, Session current, String message) {
        String requested = settings.get().backendMode();
        String backend = current != null ? current.backend : BuildConfig.CPU_ONLY || "CPU".equals(requested) ? "CPU" : "HTP0";
        Layers layers = current == null ? new Layers(0, 0) : current.layers;
        return Map.of("ok", ok, "backend", backend, "offloadedLayers", layers.offloaded(), "totalLayers", layers.total(),
                "loadMs", current == null ? 0L : current.loadMs, "message", message);
    }

    private static String offloadMessage(Layers layers) {
        return "HTP0 verified: offloaded " + layers.offloaded() + "/" + layers.total() + " layers";
    }

    private void markHtp(boolean verified, String message) {
        probe = new Probe(verified, message);
        context.getSharedPreferences("kikonext_asr_runtime", Context.MODE_PRIVATE).edit()
                .putBoolean("htpVerifiedB12470", verified).putString("htpProbeMessage", message).apply();
        publish();
    }

    private Runnable cancellable(Runnable checkpoint) {
        long generation = cancellations.get();
        return () -> {
            checkpoint.run();
            if (generation != cancellations.get()) throw new java.util.concurrent.CancellationException("Runtime unloaded");
        };
    }

    boolean usesModel(String id) {
        Session current = session;
        return current != null && current.launch.activeModelId().equals(id);
    }

    void cancelActiveRequest() {
        cancellations.incrementAndGet();
        Call call = activeRequest.get();
        if (call != null) call.cancel();
    }

    boolean needsTransportRecovery(IOException failure) {
        Session current = session;
        return current != null && (!current.process.isAlive() || failure instanceof java.io.InterruptedIOException);
    }

    @Override public synchronized void unload() {
        stopIdleTimer();
        closeSession();
    }

    private void closeSession() {
        Session old = session;
        if (old == null) return;
        session = null;
        if (old.ready) log.add("INFO", "模型", "关闭会话 · " + old.backend);
        old.process.destroy();
        try {
            if (!old.process.waitFor(1500, TimeUnit.MILLISECONDS)) {
                old.process.destroyForcibly();
                old.process.waitFor(1500, TimeUnit.MILLISECONDS);
            }
        } catch (InterruptedException ex) {
            old.process.destroyForcibly();
            Thread.currentThread().interrupt();
        }
        publish();
    }

    void refreshIdleTimer() { scheduleIdle(); }

    private void stopIdleTimer() {
        synchronized (idleLock) {
            idleGeneration++;
            if (idleTask != null) idleTask.cancel(false);
            idleTask = null;
        }
    }

    private void scheduleIdle() {
        synchronized (idleLock) {
            stopIdleTimer();
            int minutes = settings.get().idleUnloadMinutes();
            if (session == null || minutes == 0) return;
            long generation = idleGeneration;
            idleTask = timer.schedule(() -> {
                synchronized (this) {
                    synchronized (idleLock) {
                        if (generation != idleGeneration) return;
                    }
                    log.add("INFO", "模型", "空闲超时 · " + minutes + " 分钟");
                    unload();
                }
            }, minutes, TimeUnit.MINUTES);
        }
    }

    private void publish() { emit.accept(Map.of("type", "runtime_update", "runtime", runtimeInfo())); }
}
