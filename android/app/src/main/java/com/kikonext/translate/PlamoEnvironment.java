package com.kikonext.translate;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import okhttp3.OkHttpClient;

import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

public final class PlamoEnvironment {
    private static PlamoEnvironment instance;

    public static synchronized PlamoEnvironment get(Context context) {
        if (instance == null) {
            instance = new PlamoEnvironment(context.getApplicationContext());
        }
        return instance;
    }

    public final Handler main = new Handler(Looper.getMainLooper());
    public final ExecutorService commands = Executors.newSingleThreadExecutor();
    public final ExecutorService imports = Executors.newSingleThreadExecutor();
    public final OkHttpClient http = new OkHttpClient.Builder()
            .connectTimeout(20, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .build();
    public final Object runtimeLock = new Object();

    final PlamoSettingsStore settings;
    final PlamoRuntimeLog log;
    final PlamoModelManager models;
    final PlamoTranslateEngine engine;
    private volatile PlamoGlossary glossary = PlamoGlossary.empty();
    private volatile Consumer<Map<String, Object>> listener;

    private PlamoEnvironment(Context context) {
        settings = new PlamoSettingsStore(context);
        log = new PlamoRuntimeLog(this::emit);
        models = new PlamoModelManager(context, http, settings, log, ignored -> publishStatus());
        engine = new PlamoTranslateEngine(context, models, settings, log, this::publishStatus);
        commands.execute(() -> {
            loadBundledGlossary(context);
            models.refreshVerificationCache();
            publishStatus();
        });
    }

    private void loadBundledGlossary(Context context) {
        try {
            glossary = PlamoGlossary.fromAssets(context.getAssets());
            if (!PlamoGlossary.EXPECTED_SHA256.equalsIgnoreCase(glossary.sha256())) {
                log.add("WARN", "术语库", "内置术语库校验和与基线不一致 · " + glossary.count() + " 条");
            } else {
                log.add("INFO", "术语库", "已载入内置术语库 " + glossary.version() + " · " + glossary.count() + " 条");
            }
        } catch (IOException ex) {
            glossary = PlamoGlossary.empty();
            log.add("ERROR", "术语库", "内置术语库载入失败");
        }
    }

    public PlamoGlossary glossary() {
        return glossary;
    }

    public Map<String, Object> status() {
        var map = new LinkedHashMap<String, Object>();
        map.put("models", models.statusMap());
        map.put("runtime", engine.runtimeInfo());
        map.put("settings", settings.get().toMap());
        var g = glossary;
        var glossaryMap = new LinkedHashMap<String, Object>();
        glossaryMap.put("ready", g.ready());
        glossaryMap.put("version", g.version());
        glossaryMap.put("count", g.count());
        glossaryMap.put("maxTermsPerSentence", g.maxTermsPerSentence());
        glossaryMap.put("sha256", g.sha256());
        map.put("glossary", glossaryMap);
        return map;
    }

    public Map<String, Object> translate(String text, String prevContext, Boolean useGlossary) throws Exception {
        synchronized (runtimeLock) {
            return engine.translate(text, prevContext, useGlossary, glossary).toMap();
        }
    }

    public List<Map<String, Object>> matchGlossary(String text) {
        var matched = glossary.match(text);
        var out = new ArrayList<Map<String, Object>>(matched.size());
        for (var term : matched) out.add(term.toMap());
        return out;
    }

    public List<Map<String, Object>> searchGlossary(String query, int limit) {
        var items = glossary.search(query, limit);
        var out = new ArrayList<Map<String, Object>>(items.size());
        for (var term : items) out.add(term.toMap());
        return out;
    }

    public Map<String, Object> selfTest() {
        synchronized (runtimeLock) {
            return engine.selfTest(glossary);
        }
    }

    public void unloadRuntime() {
        engine.cancelActiveRequest();
        synchronized (runtimeLock) {
            engine.unload();
        }
    }

    public void cancelActiveTranslation() {
        engine.cancelActiveRequest();
    }

    public Map<String, Object> selectModel(String modelId) {
        synchronized (runtimeLock) {
            models.selectModel(modelId);
            if (!engine.usesModel(modelId)) {
                engine.unload();
            }
            return status();
        }
    }

    public Map<String, Object> startModelDownload(String modelId, String mirrorMode, String customBaseUrl) {
        models.startDownload(modelId, mirrorMode, customBaseUrl);
        return status();
    }

    public Map<String, Object> cancelModelDownload() {
        models.cancelDownload();
        return status();
    }

    public Map<String, Object> updateSettings(Map<?, ?> args) {
        if (args.containsKey("activeModelId")) {
            Object id = args.get("activeModelId");
            if (id instanceof String s) models.requireSpec(s);
        }
        settings.update(args);
        engine.refreshIdleTimer();
        publishStatus();
        return status();
    }

    public Map<String, Object> deleteModel(String modelId) throws IOException {
        if (engine.usesModel(modelId)) {
            engine.cancelActiveRequest();
        }
        synchronized (runtimeLock) {
            if (engine.usesModel(modelId)) engine.unload();
            models.deleteModel(modelId);
            return status();
        }
    }

    public void publishStatus() {
        emit(Map.of("type", "status_update", "status", status()));
    }

    public void setListener(Consumer<Map<String, Object>> listener) {
        this.listener = listener;
    }

    public void clearListener(Consumer<Map<String, Object>> current) {
        if (listener == current) listener = null;
    }

    void emit(Map<String, Object> event) {
        var current = listener;
        if (current != null) {
            main.post(() -> {
                if (listener == current) current.accept(event);
            });
        }
    }
}
