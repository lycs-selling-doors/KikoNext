package com.kikonext.asr;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import okhttp3.OkHttpClient;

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
    final LocalAsrService.Queue jobs;

    private volatile Consumer<Map<String, Object>> listener;

    private AsrEnvironment(Context context) {
        settings = new AsrSettingsStore(context);
        log = new AsrRuntimeLog(this::emit);
        models = new AsrModelManager(context, http, settings, this::emit);
        engine = new LlamaAsrEngine(context, models, settings, log, this::emit);
        jobs = new LocalAsrService.Queue(context, this);
        commands.execute(engine::verifyVadAsset);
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
