package com.kikonext.asr;

/**
 * Real-time repetition loop detector for streaming ASR token output.
 */
final class RepetitionMonitor {
    private static final int SHORT_UNIT_MAX = 2;
    private static final int SHORT_MIN_REPEATS = 12;
    private static final int LONG_UNIT_MIN = 3;
    private static final int LONG_UNIT_MAX = 16;
    private static final int LONG_MIN_REPEATS = 6;

    record Detection(boolean triggered, String unit, int repeats, String cleanedText) {}

    /**
     * Inspect text after <asr_text> for consecutive trailing n-gram repetition loops.
     */
    static Detection check(String text) {
        if (text == null || text.isEmpty()) {
            return new Detection(false, "", 0, "");
        }
        int len = text.length();
        // Check short units (1..2 chars repeated >= 12 times at the tail)
        for (int u = 1; u <= SHORT_UNIT_MAX; u++) {
            if (len < u * SHORT_MIN_REPEATS) continue;
            String unit = text.substring(len - u, len);
            int count = trailingRepeats(text, unit);
            if (count >= SHORT_MIN_REPEATS) {
                int cut = len - (count - 2) * u;
                return new Detection(true, unit, count, text.substring(0, Math.max(0, cut)).strip());
            }
        }
        // Check longer phrase units (3..16 chars repeated >= 6 times at the tail)
        for (int u = LONG_UNIT_MIN; u <= LONG_UNIT_MAX; u++) {
            if (len < u * LONG_MIN_REPEATS) continue;
            String unit = text.substring(len - u, len);
            int count = trailingRepeats(text, unit);
            if (count >= LONG_MIN_REPEATS) {
                int cut = len - (count - 1) * u;
                return new Detection(true, unit, count, text.substring(0, Math.max(0, cut)).strip());
            }
        }
        return new Detection(false, "", 0, text);
    }

    private static int trailingRepeats(String text, String unit) {
        int u = unit.length();
        int pos = text.length();
        int count = 0;
        while (pos >= u && text.regionMatches(pos - u, unit, 0, u)) {
            count++;
            pos -= u;
        }
        return count;
    }
}
