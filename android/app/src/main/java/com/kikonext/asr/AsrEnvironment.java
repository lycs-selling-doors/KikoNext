package com.kikonext.asr;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import okhttp3.OkHttpClient;

import java.io.File;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

final class AsrEnvironment {
    private static AsrEnvironment instance;

    static synchronized AsrEnvironment get(Context context) {
        if (instance == null) instance = new AsrEnvironment(context.getApplicationContext());
        return instance;
    }

    final Handler main = new Handler(Looper.getMainLooper());
    final ExecutorService commands = Executors.newSingleThreadExecutor();
    final ExecutorService imports = Executors.newSingleThreadExecutor();
    final OkHttpClient http = new OkHttpClient.Builder().readTimeout(25, TimeUnit.SECONDS).build();
    final AsrSettingsStore settings;
    final AsrRuntimeLog log;
    final AsrModelManager models;
    final LlamaAsrEngine engine;
    final OnnxAsrEngine onnx;
    final LocalAsrService.Queue jobs;

    private volatile Consumer<Map<String, Object>> listener;

    private AsrEnvironment(Context context) {
        settings = new AsrSettingsStore(context);
        log = new AsrRuntimeLog(this::emit);
        models = new AsrModelManager(context, http, settings, log, this::emit);
        engine = new LlamaAsrEngine(context, models, settings, log, ignored -> publishRuntime());
        onnx = new OnnxAsrEngine(models, settings, log, ignored -> publishRuntime());
        jobs = new LocalAsrService.Queue(context, this);
        commands.execute(() -> {
            models.initializeRegistry();
            engine.verifyVadAsset();
        });
    }

    // Hold from selection through the complete clip, including transport recovery.
    final Object runtimeLock = new Object();
    final Object vadLock = new Object();
    private V3CrnnVad vad;
    private String vadPath;

    boolean usesModel(String id) {
        return id == null || id.equals(settings.get().activeModelId()) || engine.usesModel(id)
                || id.equals(onnx.runtimeInfo().get("activeModelId"));
    }

    AsrInferenceBackend backend(AsrSettingsStore.Settings configuration) {
        assert Thread.holdsLock(runtimeLock);
        if ("onnx".equals(models.activeModel(configuration.activeModelId()).format())) {
            if (Boolean.TRUE.equals(engine.runtimeInfo().get("modelLoaded"))) engine.unload();
            return onnx;
        }
        if (Boolean.TRUE.equals(onnx.runtimeInfo().get("modelLoaded"))) onnx.unload();
        return engine;
    }

    Map<String, Object> runtimeInfo() {
        var configuration = settings.get();
        var entry = models.activeModel(configuration.activeModelId());
        var info = engine.runtimeInfo();
        if ("onnx".equals(entry.format())) {
            info.putAll(onnx.runtimeInfo());
            info.put("runtimeLabel", "ONNX Runtime · CPU");
            info.put("cpuOnly", true);
            info.remove("htpVerified");
            info.remove("htpProbeMessage");
        }
        if (!entry.id().equals(info.get("activeModelId"))) {
            info.put("modelLoaded", false);
            info.put("activeBackend", null);
            info.put("activeAffinityMask", null);
        }
        info.put("activeModelId", entry.id());
        info.put("activeModelFormat", entry.format());
        return info;
    }

    void publishRuntime() { emit(Map.of("type", "runtime_update", "runtime", runtimeInfo())); }

    void validateNano(AsrModelManager.ModelFiles files) throws IOException {
        synchronized (runtimeLock) {
            unloadRuntime();
            try (var test = new NanoTranscriber(files, 1)) {
                test.recognize(new byte[32000], () -> {});
            } catch (ai.onnxruntime.OrtException | RuntimeException invalid) {
                throw new AsrModelManager.ImportError("INVALID_FILE", "Incompatible Nano encoder or decoder");
            }
        }
    }

    void unloadRuntime() {
        engine.cancelActiveRequest();
        synchronized (runtimeLock) {
            engine.unload();
            onnx.unload();
            invalidateVad();
        }
    }

    void refreshIdleTimers() {
        engine.refreshIdleTimer();
        onnx.refreshIdleTimer();
    }

    void invalidateVad() {
        synchronized (vadLock) {
            if (vad == null) return;
            try { vad.close(); }
            catch (ai.onnxruntime.OrtException failure) { log.add("WARN", "VAD", "Could not close VAD"); }
            vad = null;
        }
    }

    V3CrnnVad windowVad(android.content.res.AssetManager assets) throws IOException, ai.onnxruntime.OrtException {
        assert Thread.holdsLock(vadLock);
        String path = settings.get().customVadPath();
        if (!java.util.Objects.equals(path, vadPath)) invalidateVad();
        if (vad == null) {
            vad = openVad(assets, path);
            vadPath = path;
        }
        vad.resetState();
        return vad;
    }

    private V3CrnnVad openVad(android.content.res.AssetManager assets, String path)
            throws IOException, ai.onnxruntime.OrtException {
        if (path != null) {
            try { return V3CrnnVad.fromFile(new File(path)); }
            catch (IOException | ai.onnxruntime.OrtException | RuntimeException failure) {
                log.add("WARN", "VAD", "Could not load custom VAD, using the bundled model");
            }
        }
        return V3CrnnVad.fromAssets(assets);
    }

    void setListener(Consumer<Map<String, Object>> listener) { this.listener = listener; }

    void clearListener(Consumer<Map<String, Object>> current) {
        if (listener == current) listener = null;
    }

    void emit(Map<String, Object> event) {
        var current = listener;
        if (current != null) main.post(() -> {
            if (listener == current) current.accept(event);
        });
    }
}
