package com.kikonext.asr;

// Keep only the foreground service between adjacent windows. No wake lock or model pin.
final class PreviewGrace {
    private static final long TIMEOUT_MS = 45_000;
    private String window;
    private long until;

    void begin(String id) {
        window = id;
        until = 0;
    }

    void completed(String id, boolean eof, long now) {
        if (!id.equals(window)) return; // Ended while running, or superseded.
        window = eof ? null : id;
        until = eof ? 0 : now + TIMEOUT_MS;
    }

    boolean end(String id) {
        if (window == null || !window.equals(id)) return false;
        begin(null);
        return true;
    }

    long remaining(long now) {
        return Math.max(0L, until - now);
    }
}
