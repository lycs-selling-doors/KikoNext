package com.kikonext.asr;

import okhttp3.Call;

import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Consumer;

interface AsrInferenceBackend {
    record Recognition(String text, double seconds, boolean clean) {}

    Map<String, Object> runtimeInfo();
    String ensureLoaded(AsrSettingsStore.Settings settings, Runnable checkpoint) throws Exception;
    Recognition transcribe(byte[] pcm, AsrSettingsStore.Settings settings, Runnable checkpoint,
                           AtomicReference<Call> callRef, Consumer<String> backendConsumer) throws Exception;
    Map<String, Object> selfTest(AsrSettingsStore.Settings settings, Runnable checkpoint);
    void unload();
}
