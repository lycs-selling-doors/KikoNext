package com.kikonext.asr;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.stream.Collectors;

final class AsrSettingsStore {
    private static final Set<String> AFFINITY_MODES = Set.of("auto", "little_2", "little_all", "custom_cores", "custom_mask");

    record Preset(int threads, int ubatch, int batch, int nice, int bulkGapMillis, String defaultAffinity) {
        static Preset of(String id) {
            return switch (id) {
                case "foreground" -> new Preset(4, 256, 512, 1, 300, "auto");
                case "full_speed" -> new Preset(6, 512, 512, 0, 0, "auto");
                case "silent_background" -> new Preset(2, 128, 256, 10, 250, "little_2");
                default -> new Preset(4, 256, 512, 1, 0, "auto");
            };
        }
    }

    record EffectiveConfig(int threads, int batchSize, int ubatchSize, int contextSize, int maxTokens,
                           int nice, int bulkGapMillis, String effectiveAffinityMode, String affinityMaskHex) {}

    record Settings(String backendMode, String performancePreset, boolean rtfWatchdogEnabled,
                    Double rtfManualLimit, boolean autoSaveToSubtitleLibrary, int idleUnloadMinutes,
                    String mirrorMode, String customBaseUrl, String cpuAffinityMode, List<Integer> customCpuCores,
                    String customCpuMask, Integer customThreads, Integer batchOverride, Integer ubatchSize,
                    int contextSize, int maxTokens, Integer customNice, Integer customBulkGapMillis,
                    String activeModelId, String customVadPath) {
        Settings {
            customCpuCores = List.copyOf(customCpuCores);
        }

        Settings(String backendMode, String performancePreset, boolean rtfWatchdogEnabled,
                 Double rtfManualLimit, boolean autoSaveToSubtitleLibrary, int idleUnloadMinutes,
                 String mirrorMode, String customBaseUrl) {
            this(backendMode, performancePreset, rtfWatchdogEnabled, rtfManualLimit, autoSaveToSubtitleLibrary,
                    idleUnloadMinutes, mirrorMode, customBaseUrl, "auto", List.of(), null, null, null, null,
                    2048, 256, null, null, AsrModelManager.MODEL_ID, null);
        }

        Preset preset() { return Preset.of(performancePreset); }

        int batchSize() { return batchOverride == null ? preset().batch() : batchOverride; }

        int bulkGapMillis() { return customBulkGapMillis == null ? preset().bulkGapMillis() : customBulkGapMillis; }

        EffectiveConfig resolveEffectiveConfig(CpuTopology.Snapshot topology) {
            var preset = preset();
            String mode = "auto".equals(cpuAffinityMode) ? preset.defaultAffinity() : cpuAffinityMode;
            int batch = batchSize();
            return new EffectiveConfig(customThreads == null ? preset.threads() : customThreads, batch,
                    ubatchSize == null ? Math.min(preset.ubatch(), batch) : ubatchSize, contextSize, maxTokens,
                    customNice == null ? preset.nice() : customNice, bulkGapMillis(), mode,
                    CpuTopology.resolveAffinityMask(topology.cores(), mode, customCpuCores, customCpuMask));
        }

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
            map.put("cpuAffinityMode", cpuAffinityMode);
            map.put("customCpuCores", customCpuCores);
            map.put("customCpuMask", customCpuMask);
            map.put("customThreads", customThreads);
            map.put("batchSize", batchSize());
            map.put("ubatchSize", ubatchSize);
            map.put("contextSize", contextSize);
            map.put("maxTokens", maxTokens);
            map.put("customNice", customNice);
            map.put("customBulkGapMillis", customBulkGapMillis);
            map.put("activeModelId", activeModelId);
            map.put("customVadPath", customVadPath);
            return map;
        }

        Settings updated(Map<?, ?> args) {
            String backend = choice(args, "backendMode", backendMode, Set.of("auto", "CPU", "HTP0"));
            String preset = choice(args, "performancePreset", performancePreset,
                    Set.of("foreground", "balanced", "full_speed", "silent_background"));
            Double limit = rtfManualLimit;
            if (args.containsKey("rtfManualLimit")) {
                Object raw = args.get("rtfManualLimit");
                if (raw == null) limit = null;
                else if (raw instanceof Number value && Double.isFinite(value.doubleValue()) && value.doubleValue() > 0) {
                    limit = value.doubleValue();
                } else throw new IllegalArgumentException("rtfManualLimit must be a positive number or null");
            }
            String base = args.containsKey("customBaseUrl")
                    ? AsrModelManager.normalizeBase(string(args, "customBaseUrl", null, true)) : customBaseUrl;
            String mask = string(args, "customCpuMask", customCpuMask, true);
            CpuTopology.parseHexMask(mask);
            Integer batch = integer(args, "batchSize", batchOverride, 64, 2048, true);
            // Full settings maps echo the previous effective value on a preset switch.
            if (args.containsKey("batchSize") && batch != null
                    && (batch == Preset.of(preset).batch()
                        || (batchOverride == null && batch == preset().batch()))) {
                batch = null;
            }
            return new Settings(backend, preset, bool(args, "rtfWatchdogEnabled", rtfWatchdogEnabled), limit,
                    bool(args, "autoSaveToSubtitleLibrary", autoSaveToSubtitleLibrary),
                    integer(args, "idleUnloadMinutes", idleUnloadMinutes, 0, Integer.MAX_VALUE, false),
                    choice(args, "mirrorMode", mirrorMode, Set.of("huggingface", "hf_mirror", "custom")), base,
                    choice(args, "cpuAffinityMode", cpuAffinityMode, AFFINITY_MODES),
                    args.containsKey("customCpuCores") ? cpuCores(args.get("customCpuCores")) : customCpuCores,
                    mask, integer(args, "customThreads", customThreads, 1, 16, true),
                    batch, integer(args, "ubatchSize", ubatchSize, 32, 1024, true),
                    integer(args, "contextSize", contextSize, 512, 8192, false),
                    integer(args, "maxTokens", maxTokens, 32, 1024, false),
                    integer(args, "customNice", customNice, 0, 19, true),
                    integer(args, "customBulkGapMillis", customBulkGapMillis, 0, 5000, true),
                    string(args, "activeModelId", activeModelId, false), string(args, "customVadPath", customVadPath, true));
        }
    }

    private final SharedPreferences prefs;
    private Settings settings;

    AsrSettingsStore(Context context) {
        prefs = context.getSharedPreferences("kikonext_local_asr_settings", Context.MODE_PRIVATE);
        String limit = prefs.getString("rtfManualLimit", null);
        String preset = prefs.getString("performancePreset", "balanced");
        // Older clients persisted the displayed default as if it were an override.
        Integer batch = nullableInt("batchSize");
        if (batch != null && batch == Preset.of(preset).batch()) batch = null;
        settings = new Settings(prefs.getString("backendMode", "auto"), preset,
                prefs.getBoolean("rtfWatchdogEnabled", true), limit == null ? null : Double.valueOf(limit),
                prefs.getBoolean("autoSaveToSubtitleLibrary", true), prefs.getInt("idleUnloadMinutes", 5),
                prefs.getString("mirrorMode", "huggingface"), prefs.getString("customBaseUrl", null),
                prefs.getString("cpuAffinityMode", "auto"), CpuTopology.parseCpuList(prefs.getString("customCpuCores", "")),
                prefs.getString("customCpuMask", null), nullableInt("customThreads"), batch,
                nullableInt("ubatchSize"), prefs.getInt("contextSize", 2048), prefs.getInt("maxTokens", 256),
                nullableInt("customNice"), nullableInt("customBulkGapMillis"),
                prefs.getString("activeModelId", AsrModelManager.MODEL_ID), prefs.getString("customVadPath", null));
    }

    private Integer nullableInt(String key) { return prefs.contains(key) ? prefs.getInt(key, 0) : null; }

    synchronized Settings get() { return settings; }

    synchronized Settings update(Map<?, ?> args) {
        var updated = settings.updated(args);
        var edit = prefs.edit();
        updated.toMap().forEach((key, value) -> {
            if (value == null || ("batchSize".equals(key) && updated.batchOverride() == null)) edit.remove(key);
            else if (value instanceof Integer number) edit.putInt(key, number);
            else if (value instanceof Boolean flag) edit.putBoolean(key, flag);
            else if (value instanceof List<?> cores) edit.putString(key,
                    cores.stream().map(Object::toString).collect(Collectors.joining(",")));
            else edit.putString(key, value.toString());
        });
        edit.apply();
        settings = updated;
        return updated;
    }

    private static List<Integer> cpuCores(Object raw) {
        if (!(raw instanceof List<?> values)) throw new IllegalArgumentException("Invalid customCpuCores");
        var ids = new TreeSet<Integer>();
        for (Object value : values) {
            if (value == null) throw new IllegalArgumentException("Invalid CPU ID");
            ids.add(integer(Map.of("core", value), "core", null, 0, 65535, false));
        }
        return List.copyOf(ids);
    }

    private static Integer integer(Map<?, ?> args, String key, Integer fallback, int min, int max, boolean nullable) {
        if (!args.containsKey(key)) return fallback;
        Object raw = args.get(key);
        if (raw == null && nullable) return null;
        if (raw instanceof Number number && number.doubleValue() == number.intValue()
                && number.intValue() >= min && number.intValue() <= max) return number.intValue();
        throw new IllegalArgumentException(key + " must be an integer from " + min + " to " + max);
    }

    private static String string(Map<?, ?> args, String key, String fallback, boolean nullable) {
        if (!args.containsKey(key)) return fallback;
        Object raw = args.get(key);
        if (raw == null && nullable) return null;
        if (raw instanceof String value && !value.isBlank()) return value.strip();
        if (raw instanceof String && nullable) return null;
        throw new IllegalArgumentException("Invalid " + key);
    }

    private static String choice(Map<?, ?> args, String key, String fallback, Set<String> choices) {
        String value = string(args, key, fallback, false);
        if (!choices.contains(value)) throw new IllegalArgumentException("Invalid " + key);
        return value;
    }

    private static boolean bool(Map<?, ?> args, String key, boolean fallback) {
        if (!args.containsKey(key)) return fallback;
        if (!(args.get(key) instanceof Boolean value)) throw new IllegalArgumentException("Invalid " + key);
        return value;
    }
}
