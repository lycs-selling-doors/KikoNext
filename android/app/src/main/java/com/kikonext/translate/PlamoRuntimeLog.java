package com.kikonext.translate;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

final class PlamoRuntimeLog {
    private static final int MAX_ENTRIES = 400;
    private final ArrayDeque<Map<String, Object>> entries = new ArrayDeque<>(MAX_ENTRIES);
    private final Consumer<Map<String, Object>> emit;

    PlamoRuntimeLog(Consumer<Map<String, Object>> emit) {
        this.emit = emit;
    }

    void add(String level, String component, String message) {
        add(level, component, message, null);
    }

    void add(String level, String component, String message, String secret) {
        if (message == null || message.isBlank()) return;
        String clean = secret == null || secret.isEmpty() ? message : message.replace(secret, "***");
        var row = new LinkedHashMap<String, Object>();
        row.put("timestampMs", System.currentTimeMillis());
        row.put("level", level);
        row.put("component", component);
        row.put("message", clean);
        synchronized (entries) {
            while (entries.size() >= MAX_ENTRIES) entries.removeFirst();
            entries.addLast(row);
        }
        emit.accept(Map.of("type", "log", "entry", row));
    }

    List<Map<String, Object>> snapshot(int limit) {
        int cap = Math.max(1, Math.min(limit, MAX_ENTRIES));
        synchronized (entries) {
            var list = new ArrayList<>(entries);
            int from = Math.max(0, list.size() - cap);
            return new ArrayList<>(list.subList(from, list.size()));
        }
    }

    void clear() {
        synchronized (entries) {
            entries.clear();
        }
    }
}
