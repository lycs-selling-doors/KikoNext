package com.kikonext.translate;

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
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CancellationException;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;

final class PlamoTranslateEngine {
    private static final String HOST = "127.0.0.1";
    private static final long LOAD_TIMEOUT_NS = TimeUnit.SECONDS.toNanos(90);
    private static final Pattern OFFLOAD = Pattern.compile("offloaded (\\d+)/(\\d+) layers");
    private static final MediaType JSON = MediaType.get("application/json; charset=utf-8");
    private static final String SELF_TEST_GLOSSARY_SAMPLE =
            "あ、さきいか天無くなってる……好きだったんだけどな";
    private static final String SELF_TEST_PLAIN_SAMPLE =
            "おやすみ、また明日ね。";

    record Layers(int offloaded, int total) {}
    private record Probe(boolean verified, String message) {}

    record TranslationOutcome(
            String text,
            List<PlamoGlossary.Term> matchedTerms,
            long latencyMs,
            String modelId,
            String backend
    ) {
        Map<String, Object> toMap() {
            var map = new LinkedHashMap<String, Object>();
            map.put("text", text);
            var terms = new ArrayList<Map<String, Object>>(matchedTerms.size());
            for (var t : matchedTerms) terms.add(t.toMap());
            map.put("matchedTerms", terms);
            map.put("latencyMs", latencyMs);
            map.put("modelId", modelId);
            map.put("backend", backend);
            return map;
        }
    }

    private record LaunchConfig(String modelId, String backendMode, File file, long revision, int threads) {}

    private static final class Session {
        final Process process;
        final String url;
        final String key;
        final String backend;
        final LaunchConfig launch;
        volatile Layers layers = new Layers(0, 0);
        volatile boolean ready;
        long loadMs;

        Session(Process process, int port, String key, String backend, LaunchConfig launch) {
            this.process = process;
            this.url = "http://" + HOST + ":" + port;
            this.key = key;
            this.backend = backend;
            this.launch = launch;
        }

        boolean usable(LaunchConfig config) {
            return ready && process.isAlive() && launch.equals(config);
        }
    }

    private final Context context;
    private final PlamoModelManager models;
    private final PlamoSettingsStore settings;
    private final PlamoRuntimeLog log;
    private final Runnable onStateChanged;
    private final ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor();
    private final OkHttpClient localhost = new OkHttpClient.Builder()
            .proxy(Proxy.NO_PROXY)
            .connectTimeout(3, TimeUnit.SECONDS)
            .readTimeout(60, TimeUnit.SECONDS)
            .callTimeout(75, TimeUnit.SECONDS)
            .retryOnConnectionFailure(false)
            .build();
    private final OkHttpClient healthClient = localhost.newBuilder()
            .callTimeout(2, TimeUnit.SECONDS)
            .build();
    private final AtomicReference<Call> activeRequest = new AtomicReference<>();
    private final AtomicLong cancellations = new AtomicLong();
    private final Object idleLock = new Object();
    private ScheduledFuture<?> idleTask;
    private long idleGeneration;
    private Path stagedHtp;
    private volatile Session session;
    private volatile Probe probe;

    PlamoTranslateEngine(Context context, PlamoModelManager models, PlamoSettingsStore settings,
                         PlamoRuntimeLog log, Runnable onStateChanged) {
        this.context = context;
        this.models = models;
        this.settings = settings;
        this.log = log;
        this.onStateChanged = onStateChanged;
        var prefs = context.getSharedPreferences("kikonext_plamo_runtime", Context.MODE_PRIVATE);
        probe = new Probe(
                !BuildConfig.CPU_ONLY && prefs.getBoolean("htpVerifiedB13876", false),
                BuildConfig.CPU_ONLY
                        ? "ARM64 CPU 运行时"
                        : prefs.getString("htpProbeMessage", "HTP0 尚未验证")
        );
    }

    Map<String, Object> runtimeInfo() {
        Session current = session;
        Probe verification = probe;
        boolean loaded = current != null && current.ready && current.process.isAlive();
        Layers layers = loaded ? current.layers : new Layers(0, 0);
        var map = new LinkedHashMap<String, Object>();
        map.put("flavor", BuildConfig.FLAVOR);
        map.put("cpuOnly", BuildConfig.CPU_ONLY);
        map.put("runtimeLabel", BuildConfig.RUNTIME_LABEL);
        map.put("supportedBackends", BuildConfig.CPU_ONLY ? List.of("CPU") : List.of("auto", "HTP0", "CPU"));
        map.put("activeBackend", loaded ? current.backend : null);
        map.put("offloadedLayers", layers.offloaded());
        map.put("totalLayers", layers.total());
        map.put("htpVerified", verification.verified());
        map.put("htpProbeMessage", verification.message());
        map.put("modelLoaded", loaded);
        map.put("loadedModelId", loaded ? current.launch.modelId() : null);
        map.put("loadMs", loaded ? current.loadMs : 0L);
        map.put("availableProcessors", Runtime.getRuntime().availableProcessors());
        return map;
    }

    boolean usesModel(String modelId) {
        Session current = session;
        return current != null && current.launch.modelId().equals(modelId);
    }

    void cancelActiveRequest() {
        cancellations.incrementAndGet();
        Call call = activeRequest.get();
        if (call != null) call.cancel();
    }

    synchronized TranslationOutcome translate(String jaText, String prevContext, Boolean glossaryOverride,
                                              PlamoGlossary glossary) throws Exception {
        if (jaText == null || jaText.trim().isEmpty()) {
            return new TranslationOutcome("", List.of(), 0L, settings.get().activeModelId(), "CPU");
        }
        long generation = cancellations.get();
        Runnable checkpoint = () -> {
            if (generation != cancellations.get()) {
                throw new CancellationException("Translation cancelled");
            }
        };
        stopIdleTimer();
        try {
            var config = settings.get();
            boolean useGlossary = glossaryOverride != null ? glossaryOverride : config.glossaryEnabled();
            String effectivePrev = config.useContext() ? prevContext : null;
            List<PlamoGlossary.Term> matched = useGlossary ? glossary.match(jaText) : List.of();
            String prompt = PlamoGlossary.buildPfml3Prompt(jaText, effectivePrev, matched);
            int maxTokens = computeMaxTokens(jaText);

            Session current = ensureSession(config, checkpoint);
            long started = System.nanoTime();
            try {
                String translated = complete(current, prompt, maxTokens, checkpoint);
                long ms = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started);
                return new TranslationOutcome(translated, matched, ms, current.launch.modelId(), current.backend);
            } catch (IOException failure) {
                checkpoint.run();
                if ("HTP0".equals(current.backend) && "auto".equals(config.backendMode())) {
                    log.add("WARN", "plamo-server", "HTP0 推理失败，回退至 CPU：" + failure.getMessage());
                    markHtp(false, "HTP0 推理失败，已回退 CPU");
                    var launch = current.launch;
                    closeSession();
                    current = startSession("CPU", launch, checkpoint);
                    started = System.nanoTime();
                    String translated = complete(current, prompt, maxTokens, checkpoint);
                    long ms = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started);
                    return new TranslationOutcome(translated, matched, ms, current.launch.modelId(), current.backend);
                }
                if (!current.process.isAlive()) {
                    log.add("WARN", "plamo-server", "会话异常退出，正在重启一次");
                    closeSession();
                    current = ensureSession(config, checkpoint);
                    started = System.nanoTime();
                    String translated = complete(current, prompt, maxTokens, checkpoint);
                    long ms = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started);
                    return new TranslationOutcome(translated, matched, ms, current.launch.modelId(), current.backend);
                }
                throw failure;
            }
        } finally {
            scheduleIdle();
        }
    }

    synchronized Map<String, Object> selfTest(PlamoGlossary glossary) {
        long generation = cancellations.get();
        Runnable checkpoint = () -> {
            if (generation != cancellations.get()) {
                throw new CancellationException("Self-test cancelled");
            }
        };
        stopIdleTimer();
        Session current = null;
        try {
            var config = settings.get();
            current = ensureSession(config, checkpoint);
            String sample = config.glossaryEnabled() && glossary.ready()
                    ? SELF_TEST_GLOSSARY_SAMPLE
                    : SELF_TEST_PLAIN_SAMPLE;
            List<PlamoGlossary.Term> matched = config.glossaryEnabled() ? glossary.match(sample) : List.of();
            String prompt = PlamoGlossary.buildPfml3Prompt(sample, null, matched);
            long started = System.nanoTime();
            String output;
            try {
                output = complete(current, prompt, 96, checkpoint);
                if (output.isEmpty()) throw new IOException("模型返回空译文");
            } catch (Exception failure) {
                if (!"HTP0".equals(current.backend) || !"auto".equals(config.backendMode())) {
                    throw failure;
                }
                checkpoint.run();
                markHtp(false, "HTP0 推理自检失败，已回退 CPU");
                log.add("WARN", "self-test", "HTP0 自检失败，回退 CPU：" + failure.getMessage());
                var launch = current.launch;
                closeSession();
                current = startSession("CPU", launch, checkpoint);
                started = System.nanoTime();
                output = complete(current, prompt, 96, checkpoint);
                if (output.isEmpty()) throw new IOException("模型返回空译文");
            }
            long inferMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started);
            String msg = "CPU".equals(current.backend)
                    ? "PLaMo 3 CPU 推理通过"
                    : offloadMessage(current.layers);
            var result = new LinkedHashMap<String, Object>();
            result.put("ok", true);
            result.put("modelId", current.launch.modelId());
            result.put("backend", current.backend);
            result.put("offloadedLayers", current.layers.offloaded());
            result.put("totalLayers", current.layers.total());
            result.put("loadMs", current.loadMs);
            result.put("inferMs", inferMs);
            result.put("sampleInput", sample);
            result.put("sampleOutput", output);
            var terms = new ArrayList<Map<String, Object>>(matched.size());
            for (var t : matched) terms.add(t.toMap());
            result.put("matchedTerms", terms);
            result.put("message", msg);
            return result;
        } catch (Exception ex) {
            if (!(ex instanceof CancellationException) && current != null && "HTP0".equals(current.backend)) {
                markHtp(false, "HTP0 推理自检失败");
            }
            closeSession();
            String msg = ex.getMessage() == null || ex.getMessage().isBlank()
                    ? "PLaMo 3 自检失败" : ex.getMessage();
            log.add("ERROR", "self-test", msg);
            var result = new LinkedHashMap<String, Object>();
            result.put("ok", false);
            result.put("modelId", settings.get().activeModelId());
            result.put("backend", current != null ? current.backend
                    : (BuildConfig.CPU_ONLY || "CPU".equals(settings.get().backendMode()) ? "CPU" : "HTP0"));
            result.put("offloadedLayers", current == null ? 0 : current.layers.offloaded());
            result.put("totalLayers", current == null ? 0 : current.layers.total());
            result.put("loadMs", current == null ? 0L : current.loadMs);
            result.put("inferMs", 0L);
            result.put("sampleInput", "");
            result.put("sampleOutput", "");
            result.put("matchedTerms", List.of());
            result.put("message", msg);
            return result;
        } finally {
            scheduleIdle();
        }
    }

    private Session ensureSession(PlamoSettingsStore.Settings config, Runnable checkpoint) throws IOException {
        checkpoint.run();
        var handle = models.requireInstalled(config.activeModelId());
        var launch = new LaunchConfig(
                handle.spec().id(),
                config.backendMode(),
                handle.file(),
                handle.revision(),
                config.threads()
        );
        if (session != null && session.usable(launch)) return session;
        closeSession();
        if (BuildConfig.CPU_ONLY || "CPU".equals(config.backendMode())) {
            return startSession("CPU", launch, checkpoint);
        }
        try {
            return startSession("HTP0", launch, checkpoint);
        } catch (IOException ex) {
            checkpoint.run();
            markHtp(false, ex.getMessage());
            if (!"auto".equals(config.backendMode())) throw ex;
            log.add("WARN", "plamo-server", "HTP0 不可用，回退至 CPU：" + ex.getMessage());
            return startSession("CPU", launch, checkpoint);
        }
    }

    private Session startSession(String backend, LaunchConfig launch, Runnable checkpoint) throws IOException {
        long startedNs = System.nanoTime();
        var nativeDir = new File(context.getApplicationInfo().nativeLibraryDir);
        var executable = new File(nativeDir, "libllama_asr_cli.so");
        if (!executable.canExecute()) {
            throw new IOException("当前安装包缺少可执行的 ARM64 llama.cpp 运行时");
        }
        boolean cpu = "CPU".equals(backend);
        Path htp = cpu ? null : stageHtpAssets();
        if (!cpu && htp == null) {
            throw new IOException("当前安装包缺少 Hexagon HTP0 运行时组件");
        }

        int port;
        try (var socket = new ServerSocket(0, 1, InetAddress.getByName(HOST))) {
            port = socket.getLocalPort();
        }
        String key = UUID.randomUUID().toString();
        var command = buildLaunchCommand(
                executable.getAbsolutePath(),
                HOST,
                port,
                key,
                launch.file().getAbsolutePath(),
                launch.threads(),
                backend
        );
        var builder = new ProcessBuilder(command).directory(nativeDir).redirectErrorStream(true);
        builder.environment().put("LD_LIBRARY_PATH", nativeDir.getAbsolutePath() + ":/system/lib64:/vendor/lib64");
        if (htp != null) {
            builder.environment().put("ADSP_LIBRARY_PATH", htp.toString());
        }

        checkpoint.run();
        log.add("INFO", "plamo-server", "启动 PLaMo 3 · " + backend + " · " + launch.modelId() + " · " + launch.threads() + " 线程");
        Process process;
        try {
            process = builder.start();
        } catch (IOException error) {
            throw new IOException("无法启动本地 PLaMo 3 " + backend + " 推理进程");
        }
        var current = new Session(process, port, key, backend, launch);
        session = current;
        var reader = new Thread(() -> readLogs(current), "kikonext-plamo-log");
        reader.setDaemon(true);
        reader.start();

        boolean ok = false;
        try {
            waitForHealth(current, checkpoint);
            if (!cpu && current.layers.offloaded() == 0) {
                throw new IOException("HTP0 未上报已卸载层数");
            }
            current.loadMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startedNs);
            current.ready = true;
            log.add("INFO", "模型", "已加载 · " + current.backend + " · " + launch.modelId() + " · " + current.loadMs + " ms");
            if (!cpu) {
                String message = offloadMessage(current.layers);
                markHtp(true, message);
                Log.i("LocalTranslate", message);
            }
            onStateChanged.run();
            ok = true;
            return current;
        } finally {
            if (!ok) closeSession();
        }
    }

    private Path stageHtpAssets() throws IOException {
        if (BuildConfig.CPU_ONLY) return null;
        if (stagedHtp != null) return stagedHtp;
        String[] assets = context.getAssets().list("htp");
        if (assets == null || assets.length == 0) return null;
        Path directory = context.getFilesDir().toPath().resolve("plamo-htp");
        Files.createDirectories(directory);
        for (String asset : assets) {
            Path temporary = Files.createTempFile(directory, ".htp-", ".so");
            try (var in = context.getAssets().open("htp/" + asset)) {
                Files.copy(in, temporary, StandardCopyOption.REPLACE_EXISTING);
                try {
                    Files.move(temporary, directory.resolve(asset),
                            StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                } catch (java.nio.file.AtomicMoveNotSupportedException ignored) {
                    Files.move(temporary, directory.resolve(asset), StandardCopyOption.REPLACE_EXISTING);
                }
            } finally {
                Files.deleteIfExists(temporary);
            }
        }
        stagedHtp = directory;
        return directory;
    }

    static List<String> buildLaunchCommand(String executablePath, String host, int port, String apiKey,
                                           String modelPath, int threads) {
        return buildLaunchCommand(executablePath, host, port, apiKey, modelPath, threads, "CPU");
    }

    static List<String> buildLaunchCommand(String executablePath, String host, int port, String apiKey,
                                           String modelPath, int threads, String backend) {
        boolean cpu = "CPU".equals(backend);
        return List.of(
                executablePath,
                "--host", host,
                "--port", Integer.toString(port),
                "--api-key", apiKey,
                "-m", modelPath,
                "--device", cpu ? "none" : "HTP0",
                "-ngl", cpu ? "0" : "99",
                "--fit", "off",
                "-t", Integer.toString(threads),
                "--threads-batch", Integer.toString(threads),
                "-c", "512",
                "--cache-ram", "0",
                "--parallel", "1",
                "--no-jinja",
                "--chat-template", "chatml",
                "-lv", "4"
        );
    }

    static boolean healthReady(String backend, Layers layers) throws IOException {
        if ("CPU".equals(backend) || layers.offloaded() > 0) return true;
        if (layers.total() > 0) throw new IOException("HTP0 卸载了 0/" + layers.total() + " 层");
        return false;
    }

    private static String offloadMessage(Layers layers) {
        return "HTP0 已验证：已卸载 " + layers.offloaded() + "/" + layers.total() + " 层";
    }

    private void markHtp(boolean verified, String message) {
        String safe = message == null || message.isBlank() ? (verified ? "HTP0 已验证" : "HTP0 不可用") : message;
        probe = new Probe(verified, safe);
        context.getSharedPreferences("kikonext_plamo_runtime", Context.MODE_PRIVATE).edit()
                .putBoolean("htpVerifiedB13876", verified)
                .putString("htpProbeMessage", safe)
                .apply();
        onStateChanged.run();
    }

    static int computeMaxTokens(String jaText) {
        int len = jaText == null ? 0 : jaText.length();
        return Math.max(96, Math.min(256, len * 3));
    }

    private void waitForHealth(Session current, Runnable checkpoint) throws IOException {
        long start = System.nanoTime();
        var reqBuilder = new Request.Builder()
                .url(current.url + "/health")
                .header("Authorization", "Bearer " + current.key);
        while (System.nanoTime() - start < LOAD_TIMEOUT_NS) {
            checkpoint.run();
            if (!current.process.isAlive()) {
                throw new IOException("PLaMo 3 " + current.backend + " 运行时提前退出（code " + current.process.exitValue() + "）");
            }
            Call call = healthClient.newCall(reqBuilder.build());
            activeRequest.set(call);
            boolean healthy = false;
            try {
                checkpoint.run();
                try (var resp = call.execute()) {
                    healthy = resp.isSuccessful();
                }
            } catch (IOException pending) {
                // Server socket is still binding or model is loading.
            } finally {
                activeRequest.compareAndSet(call, null);
            }
            checkpoint.run();
            if (healthy && healthReady(current.backend, current.layers)) return;
            try {
                Thread.sleep(200);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new IOException("PLaMo 3 加载被中断");
            }
        }
        throw new IOException("等待 PLaMo 3 " + current.backend + " 就绪与层卸载确认超时");
    }

    private String complete(Session current, String prompt, int maxTokens, Runnable checkpoint) throws Exception {
        var payload = new JSONObject()
                .put("prompt", prompt)
                .put("temperature", 0)
                .put("max_tokens", maxTokens)
                .put("seed", 42)
                .put("stop", new JSONArray().put("<|plamo:tag|>").put("<|plamo:bos|>"));
        var request = new Request.Builder()
                .url(current.url + "/v1/completions")
                .header("Authorization", "Bearer " + current.key)
                .post(RequestBody.create(payload.toString(), JSON))
                .build();
        Call call = localhost.newCall(request);
        activeRequest.set(call);
        try {
            checkpoint.run();
            try (var response = call.execute()) {
                if (!response.isSuccessful() || response.body() == null) {
                    throw new IOException("PLaMo 3 推理返回 HTTP " + response.code());
                }
                var body = new JSONObject(response.body().string());
                if (body.has("error")) {
                    throw new IOException("PLaMo 3 返回推理错误");
                }
                var choices = body.optJSONArray("choices");
                if (choices == null || choices.length() == 0) {
                    throw new IOException("PLaMo 3 未返回有效译文");
                }
                String raw = choices.getJSONObject(0).optString("text", "");
                return PlamoGlossary.cleanTranslationOutput(raw);
            }
        } finally {
            activeRequest.compareAndSet(call, null);
        }
    }

    private void readLogs(Session current) {
        try (var reader = new BufferedReader(
                new InputStreamReader(current.process.getInputStream(), StandardCharsets.UTF_8))) {
            for (String line; (line = reader.readLine()) != null; ) {
                var match = OFFLOAD.matcher(line);
                if (match.find()) {
                    current.layers = new Layers(
                            Integer.parseInt(match.group(1)),
                            Integer.parseInt(match.group(2))
                    );
                }
                String lower = line.toLowerCase(Locale.ROOT);
                String level = lower.contains(" error") || lower.startsWith("error") ? "ERROR"
                        : lower.contains(" warn") || lower.startsWith("warn") ? "WARN" : "INFO";
                log.add(level, "plamo-server", line, current.key);
            }
        } catch (IOException ignored) {
            // Pipe closed on teardown.
        } finally {
            try {
                if (current.process.waitFor(200, TimeUnit.MILLISECONDS) && session == current && current.ready) {
                    onStateChanged.run();
                }
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        }
    }

    synchronized void unload() {
        stopIdleTimer();
        closeSession();
    }

    private void closeSession() {
        Session old = session;
        if (old == null) return;
        session = null;
        if (old.ready) log.add("INFO", "模型", "关闭会话 · " + old.backend + " · " + old.launch.modelId());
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
        onStateChanged.run();
    }

    void refreshIdleTimer() {
        scheduleIdle();
    }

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
                    log.add("INFO", "模型", "空闲超时 · " + minutes + " 分钟，释放内存");
                    unload();
                }
            }, minutes, TimeUnit.MINUTES);
        }
    }
}
