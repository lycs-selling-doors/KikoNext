package com.kikonext.asr;

import java.io.File;
import java.io.IOException;
import java.math.BigInteger;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Collection;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import java.util.TreeSet;

final class CpuTopology {
    static final String TASKSET = "/system/bin/taskset";
    private static final Path SYS_CPU = Paths.get("/sys/devices/system/cpu");
    private static final int MAX_CPU_ID = 65535;

    record RawCore(int id, int capacity, int maxFreqKhz, boolean allowed) {}
    record CoreInfo(int id, String cluster, int capacity, int maxFreqKhz, boolean allowed) {
        int score() { return capacity > 0 ? capacity : maxFreqKhz; }
    }

    record Snapshot(List<CoreInfo> cores, boolean tasksetAvailable) {
        Snapshot { cores = List.copyOf(cores); }

        Map<String, Object> toMap() {
            var map = new java.util.LinkedHashMap<String, Object>();
            map.put("cores", cores.stream().map(core -> Map.of("id", core.id(), "cluster", core.cluster(),
                    "capacity", core.capacity(), "maxFreqKhz", core.maxFreqKhz(), "allowed", core.allowed())).collect(Collectors.toList()));
            map.put("littleCoreIds", cores.stream().filter(c -> "little".equals(c.cluster())).map(CoreInfo::id).sorted().collect(Collectors.toList()));
            map.put("little2MaskHex", resolveAffinityMask(cores, "little_2", List.of(), null));
            map.put("allowedCoreIds", cores.stream().filter(CoreInfo::allowed).map(CoreInfo::id).sorted().collect(Collectors.toList()));
            map.put("tasksetAvailable", tasksetAvailable);
            return map;
        }
    }

    static List<Integer> parseCpuList(String text) {
        var ids = new TreeSet<Integer>();
        if (text == null || text.isBlank()) return List.of();
        for (String item : text.strip().split(",", -1)) {
            String[] range = item.strip().split("-", -1);
            if (range.length > 2) throw new IllegalArgumentException("Invalid CPU range");
            int first = cpuId(range[0]);
            int last = range.length == 1 ? first : cpuId(range[1]);
            if (last < first) throw new IllegalArgumentException("Invalid CPU range");
            for (int id = first; id <= last; id++) ids.add(id);
        }
        return List.copyOf(ids);
    }

    private static int cpuId(String text) {
        int id = Integer.parseInt(text.strip());
        if (id < 0 || id > MAX_CPU_ID) throw new IllegalArgumentException("Invalid CPU ID");
        return id;
    }

    static List<Integer> parseHexMask(String hex) {
        if (hex == null || hex.isBlank()) return List.of();
        String digits = hex.strip().replaceFirst("^0[xX]", "");
        if (digits.length() > (MAX_CPU_ID + 1) / 4 || !digits.matches("[0-9a-fA-F]+")) {
            throw new IllegalArgumentException("Invalid CPU mask");
        }
        var mask = new BigInteger(digits, 16);
        var ids = new java.util.ArrayList<Integer>();
        for (int id = 0; id < mask.bitLength(); id++) if (mask.testBit(id)) ids.add(id);
        return List.copyOf(ids);
    }

    static String toHexMask(Collection<Integer> cores) {
        BigInteger mask = BigInteger.ZERO;
        for (Integer id : cores) {
            if (id == null || id < 0 || id > MAX_CPU_ID) throw new IllegalArgumentException("Invalid CPU ID");
            mask = mask.setBit(id);
        }
        return mask.signum() == 0 ? null : "0x" + mask.toString(16);
    }

    static List<CoreInfo> classifyCores(List<RawCore> samples) {
        if (samples.isEmpty()) return List.of();
        int min = samples.stream().mapToInt(CpuTopology::score).min().orElseThrow();
        int max = samples.stream().mapToInt(CpuTopology::score).max().orElseThrow();
        return samples.stream().sorted(Comparator.comparingInt(RawCore::id))
                .map(c -> new CoreInfo(c.id(), score(c) == min ? "little" : score(c) == max ? "big" : "medium",
                        c.capacity(), c.maxFreqKhz(), c.allowed())).collect(Collectors.toList());
    }

    private static int score(RawCore core) { return core.capacity() > 0 ? core.capacity() : core.maxFreqKhz(); }

    static String resolveAffinityMask(List<CoreInfo> cores, String mode, List<Integer> customCores, String customMaskHex) {
        var allowed = cores.stream().filter(CoreInfo::allowed)
                .sorted(Comparator.comparingInt(CoreInfo::score).thenComparingInt(CoreInfo::id)).collect(Collectors.toList());
        var little = allowed.stream().filter(core -> "little".equals(core.cluster())).collect(Collectors.toList());
        var selected = switch (mode) {
            case "little_2" -> (little.size() >= 2 ? little : allowed).stream().limit(2).map(CoreInfo::id).collect(Collectors.toList());
            case "little_all" -> little.stream().map(CoreInfo::id).collect(Collectors.toList());
            case "custom_cores" -> intersect(allowed, customCores);
            case "custom_mask" -> intersect(allowed, parseHexMask(customMaskHex));
            default -> List.<Integer>of();
        };
        return toHexMask(selected);
    }

    private static List<Integer> intersect(List<CoreInfo> allowed, List<Integer> requested) {
        if (requested == null) return List.of();
        var ids = new java.util.HashSet<>(requested);
        return allowed.stream().map(CoreInfo::id).filter(ids::contains).collect(Collectors.toList());
    }

    static Snapshot detect() {
        List<Integer> online = List.of(), permitted = List.of();
        try { online = parseCpuList(readFirstLine(SYS_CPU.resolve("online"))); }
        catch (IOException | IllegalArgumentException | SecurityException ignored) {}
        try (var reader = Files.newBufferedReader(Paths.get("/proc/self/status"))) {
            for (String line; (line = reader.readLine()) != null;) {
                if (line.startsWith("Cpus_allowed_list:")) {
                    permitted = parseCpuList(line.substring(line.indexOf(':') + 1));
                    break;
                }
            }
        } catch (IOException | IllegalArgumentException | SecurityException ignored) {}
        if (online.isEmpty()) online = permitted;
        var samples = new java.util.ArrayList<RawCore>();
        for (int id : online) {
            Path cpu = SYS_CPU.resolve("cpu" + id);
            samples.add(new RawCore(id, readInt(cpu.resolve("cpu_capacity")),
                    readInt(cpu.resolve("cpufreq/cpuinfo_max_freq")), permitted.contains(id)));
        }
        return new Snapshot(classifyCores(samples), new File(TASKSET).canExecute());
    }

    private static String readFirstLine(Path path) throws IOException {
        try (var reader = Files.newBufferedReader(path)) {
            String value = reader.readLine();
            return value == null ? "" : value;
        }
    }

    private static int readInt(Path path) {
        try { return Integer.parseInt(readFirstLine(path).strip()); }
        catch (IOException | NumberFormatException | SecurityException ignored) { return 0; }
    }
}
