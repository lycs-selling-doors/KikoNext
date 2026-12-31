package com.kikonext.translate;

import android.content.Context;
import android.content.SharedPreferences;

import com.meteor.kikoeruflutter.BuildConfig;

import java.util.LinkedHashMap;
import java.util.Map;

final class PlamoSettingsStore {
    private static final String PREFS = "kikonext_local_translate_settings";

    record Settings(
            String activeModelId,
            String backendMode,
            boolean glossaryEnabled,
            boolean useContext,
            int threads,
            int idleUnloadMinutes,
            String mirrorMode,
            String customBaseUrl
    ) {
        Map<String, Object> toMap() {
            var map = new LinkedHashMap<String, Object>();
            map.put("activeModelId", activeModelId);
            map.put("backendMode", backendMode);
            map.put("glossaryEnabled", glossaryEnabled);
            map.put("useContext", useContext);
            map.put("threads", threads);
            map.put("idleUnloadMinutes", idleUnloadMinutes);
            map.put("mirrorMode", mirrorMode);
            map.put("customBaseUrl", customBaseUrl);
            return map;
        }
    }

    private final SharedPreferences prefs;
    private Settings current;

    PlamoSettingsStore(Context context) {
        prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String defaultBackend = BuildConfig.CPU_ONLY ? "CPU" : "auto";
        String savedCustom = prefs.getString("customBaseUrl", null);
        current = new Settings(
                prefs.getString("activeModelId", PlamoModelManager.MODEL_08B_ID),
                normalizeBackend(prefs.getString("backendMode", defaultBackend)),
                prefs.getBoolean("glossaryEnabled", true),
                prefs.getBoolean("useContext", true),
                clampThreads(prefs.getInt("threads", 4)),
                clampIdle(prefs.getInt("idleUnloadMinutes", 5)),
                normalizeMirrorMode(prefs.getString("mirrorMode", "hf_mirror")),
                savedCustom != null && !savedCustom.isBlank() ? savedCustom : null
        );
    }

    synchronized Settings get() {
        return current;
    }

    synchronized Settings update(Map<?, ?> updates) {
        String activeModelId = current.activeModelId();
        String backendMode = current.backendMode();
        boolean glossaryEnabled = current.glossaryEnabled();
        boolean useContext = current.useContext();
        int threads = current.threads();
        int idleUnloadMinutes = current.idleUnloadMinutes();
        String mirrorMode = current.mirrorMode();
        String customBaseUrl = current.customBaseUrl();

        if (updates.containsKey("activeModelId")) {
            Object raw = updates.get("activeModelId");
            if (!(raw instanceof String id) || id.isBlank()) {
                throw new IllegalArgumentException("Invalid activeModelId");
            }
            activeModelId = id;
        }
        if (updates.containsKey("backendMode")) {
            Object raw = updates.get("backendMode");
            if (!(raw instanceof String mode)) {
                throw new IllegalArgumentException("Invalid backendMode");
            }
            backendMode = normalizeBackend(mode);
        }
        if (updates.containsKey("glossaryEnabled")) {
            Object raw = updates.get("glossaryEnabled");
            if (!(raw instanceof Boolean b)) {
                throw new IllegalArgumentException("Invalid glossaryEnabled");
            }
            glossaryEnabled = b;
        }
        if (updates.containsKey("useContext")) {
            Object raw = updates.get("useContext");
            if (!(raw instanceof Boolean b)) {
                throw new IllegalArgumentException("Invalid useContext");
            }
            useContext = b;
        }
        if (updates.containsKey("threads")) {
            Object raw = updates.get("threads");
            if (!(raw instanceof Number n)) {
                throw new IllegalArgumentException("Invalid threads");
            }
            threads = clampThreads(n.intValue());
        }
        if (updates.containsKey("idleUnloadMinutes")) {
            Object raw = updates.get("idleUnloadMinutes");
            if (!(raw instanceof Number n)) {
                throw new IllegalArgumentException("Invalid idleUnloadMinutes");
            }
            idleUnloadMinutes = clampIdle(n.intValue());
        }
        if (updates.containsKey("mirrorMode")) {
            Object raw = updates.get("mirrorMode");
            if (!(raw instanceof String mode)) {
                throw new IllegalArgumentException("Invalid mirrorMode");
            }
            mirrorMode = normalizeMirrorMode(mode);
        }
        if (updates.containsKey("customBaseUrl")) {
            Object raw = updates.get("customBaseUrl");
            if (raw == null) {
                customBaseUrl = null;
            } else if (raw instanceof String s) {
                customBaseUrl = s.isBlank() ? null : PlamoModelManager.normalizeBase(s);
            } else {
                throw new IllegalArgumentException("Invalid customBaseUrl");
            }
        }

        current = new Settings(
                activeModelId,
                backendMode,
                glossaryEnabled,
                useContext,
                threads,
                idleUnloadMinutes,
                mirrorMode,
                customBaseUrl
        );
        var editor = prefs.edit()
                .putString("activeModelId", activeModelId)
                .putString("backendMode", backendMode)
                .putBoolean("glossaryEnabled", glossaryEnabled)
                .putBoolean("useContext", useContext)
                .putInt("threads", threads)
                .putInt("idleUnloadMinutes", idleUnloadMinutes)
                .putString("mirrorMode", mirrorMode);
        if (customBaseUrl == null) {
            editor.remove("customBaseUrl");
        } else {
            editor.putString("customBaseUrl", customBaseUrl);
        }
        editor.apply();
        return current;
    }

    static String normalizeBackend(String mode) {
        if (BuildConfig.CPU_ONLY) return "CPU";
        if ("HTP0".equals(mode) || "CPU".equals(mode) || "auto".equals(mode)) return mode;
        return "auto";
    }

    static String normalizeMirrorMode(String mode) {
        if ("huggingface".equals(mode) || "hf_mirror".equals(mode) || "custom".equals(mode)) {
            return mode;
        }
        return "hf_mirror";
    }

    static int clampThreads(int value) {
        int max = Math.max(1, Math.min(8, Runtime.getRuntime().availableProcessors()));
        return Math.max(1, Math.min(max, value));
    }

    static int clampIdle(int value) {
        return Math.max(0, Math.min(60, value));
    }
}
