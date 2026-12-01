package com.kikonext.asr;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

final class AsrRuntimeLog {
    private static final int CAPACITY = 500;
    private final ArrayDeque<Map<String, Object>> entries = new ArrayDeque<>(CAPACITY);
    private final Consumer<Map<String, Object>> emit;

    AsrRuntimeLog(Consumer<Map<String, Object>> emit) { this.emit = emit; }

    synchronized void add(String level, String component, String message) {
        add(level, component, message, null);
    }

    synchronized void add(String level, String component, String message, String secret) {
        if (secret != null && !secret.isEmpty()) message = message.replace(secret, "[redacted]");
        var entry = Map.<String, Object>of("timestampMs", System.currentTimeMillis(), "level", level,
                "component", component, "message", message);
        if (entries.size() == CAPACITY) entries.removeFirst();
        entries.addLast(entry);
        emit.accept(Map.of("type", "log_line", "entry", entry));
    }

    synchronized List<Map<String, Object>> snapshot(int limit) {
        var items = new ArrayList<>(entries);
        return List.copyOf(items.subList(items.size() - Math.min(Math.max(limit, 0), items.size()), items.size()));
    }

    synchronized void clear() { entries.clear(); }
}
