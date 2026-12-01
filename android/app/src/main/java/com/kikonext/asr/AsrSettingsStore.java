package com.kikonext.asr;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

final class AsrSettingsStore {
    record Preset(int threads, int ubatch, int nice, int bulkGapMillis) {
        static Preset of(String id) {
            return switch (id) {
                case "foreground" -> new Preset(4, 256, 1, 300);
                case "full_speed" -> new Preset(6, 512, 0, 0);
                default -> new Preset(4, 256, 1, 0);
            };
        }
    }

    record Settings(String backendMode, String performancePreset, boolean rtfWatchdogEnabled,
                    Double rtfManualLimit, boolean autoSaveToSubtitleLibrary, int idleUnloadMinutes,
                    String mirrorMode, String customBaseUrl) {
        Preset preset() { return Preset.of(performancePreset); }

        Map<String, Object> toMap() {
            Map<String, Object> map = new LinkedHashMap<>();
            map.put("backendMode", backendMode);
            map.put("performancePreset", performancePreset);
            map.put("rtfWatchdogEnabled", rtfWatchdogEnabled);
            map.put("rtfManualLimit", rtfManualLimit);
            map.put("autoSaveToSubtitleLibrary", autoSaveToSubtitleLibrary);
            map.put("idleUnloadMinutes", idleUnloadMinutes);
            map.put("mirrorMode", mirrorMode);
            map.put("customBaseUrl", customBaseUrl);
            return map;
        }
    }

    private final SharedPreferences prefs;
    private Settings settings;

    AsrSettingsStore(Context context) {
        prefs = context.getSharedPreferences("kikonext_local_asr_settings", Context.MODE_PRIVATE);
        String limit = prefs.getString("rtfManualLimit", null);
        settings = new Settings(prefs.getString("backendMode", "auto"),
                prefs.getString("performancePreset", "balanced"),
                prefs.getBoolean("rtfWatchdogEnabled", true), limit == null ? null : Double.valueOf(limit),
                prefs.getBoolean("autoSaveToSubtitleLibrary", true), prefs.getInt("idleUnloadMinutes", 5),
                prefs.getString("mirrorMode", "huggingface"), prefs.getString("customBaseUrl", null));
    }

    synchronized Settings get() { return settings; }

    synchronized Settings update(Map<?, ?> args) {
        var previous = settings;
        String backend = choice(args, "backendMode", previous.backendMode(), Set.of("auto", "CPU", "HTP0"));
        String preset = choice(args, "performancePreset", previous.performancePreset(),
                Set.of("foreground", "balanced", "full_speed"));
        boolean watchdog = bool(args, "rtfWatchdogEnabled", previous.rtfWatchdogEnabled());
        boolean autoSave = bool(args, "autoSaveToSubtitleLibrary", previous.autoSaveToSubtitleLibrary());
        Double limit = previous.rtfManualLimit();
        if (args.containsKey("rtfManualLimit")) {
            Object raw = args.get("rtfManualLimit");
            if (raw == null) limit = null;
            else if (raw instanceof Number value && Double.isFinite(value.doubleValue()) && value.doubleValue() > 0) {
                limit = value.doubleValue();
            } else throw new IllegalArgumentException("rtfManualLimit must be a positive number or null");
        }
        int idle = previous.idleUnloadMinutes();
        if (args.containsKey("idleUnloadMinutes")) {
            if (!(args.get("idleUnloadMinutes") instanceof Number value) || value.doubleValue() != value.intValue()
                    || value.intValue() < 0) {
                throw new IllegalArgumentException("idleUnloadMinutes must be a nonnegative integer");
            }
            idle = value.intValue();
        }
        String mirror = choice(args, "mirrorMode", previous.mirrorMode(), Set.of("huggingface", "hf_mirror", "custom"));
        String custom = previous.customBaseUrl();
        if (args.containsKey("customBaseUrl")) {
            Object raw = args.get("customBaseUrl");
            if (raw != null && !(raw instanceof String)) throw new IllegalArgumentException("Invalid customBaseUrl");
            custom = AsrModelManager.normalizeBase((String) raw);
        }
        settings = new Settings(backend, preset, watchdog, limit, autoSave, idle, mirror, custom);
        prefs.edit().putString("backendMode", backend).putString("performancePreset", preset)
                .putBoolean("rtfWatchdogEnabled", watchdog).putString("rtfManualLimit", limit == null ? null : limit.toString())
                .putBoolean("autoSaveToSubtitleLibrary", autoSave).putInt("idleUnloadMinutes", idle)
                .putString("mirrorMode", mirror).putString("customBaseUrl", custom).apply();
        return settings;
    }

    private static String choice(Map<?, ?> args, String key, String fallback, Set<String> choices) {
        if (!args.containsKey(key)) return fallback;
        if (!(args.get(key) instanceof String value) || !choices.contains(value)) {
            throw new IllegalArgumentException("Invalid " + key);
        }
        return value;
    }

    private static boolean bool(Map<?, ?> args, String key, boolean fallback) {
        if (!args.containsKey(key)) return fallback;
        if (!(args.get(key) instanceof Boolean value)) throw new IllegalArgumentException("Invalid " + key);
        return value;
    }
}
