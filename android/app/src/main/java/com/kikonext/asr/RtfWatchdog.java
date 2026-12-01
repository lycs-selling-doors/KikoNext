package com.kikonext.asr;

import java.util.ArrayDeque;
import java.util.Arrays;

final class RtfWatchdog {
    private static final int WINDOW = 9;
    private static final int MIN_SAMPLES = 5;
    private static final int STRIKES = 3;

    enum Decision { ACCEPT, RETRY, RELOAD }

    record Limit(double rtf, double overheadSeconds) {
        boolean exceeded(double audioSeconds, double elapsedSeconds) {
            return elapsedSeconds > audioSeconds * rtf + overheadSeconds;
        }
    }

    private final ArrayDeque<Double> healthy = new ArrayDeque<>(WINDOW);
    private final String backend;
    private int consecutive;

    RtfWatchdog(String backend) { this.backend = backend; }

    Limit limit(Double manualLimit) {
        if (manualLimit != null) return new Limit(manualLimit, 0);
        if (healthy.size() < MIN_SAMPLES) return new Limit("CPU".equals(backend) ? 1.2 : 0.8, 1);
        double[] values = healthy.stream().mapToDouble(Double::doubleValue).toArray();
        Arrays.sort(values);
        int mid = values.length / 2;
        double median = values.length % 2 == 0 ? (values[mid - 1] + values[mid]) / 2 : values[mid];
        return new Limit(3 * median, 1);
    }

    Decision observe(boolean enabled, Double manualLimit, double audioSeconds, double elapsedSeconds, boolean clean) {
        boolean over = limit(manualLimit).exceeded(audioSeconds, elapsedSeconds);
        if (enabled && over) {
            if (++consecutive < STRIKES) return Decision.RETRY;
            resetStrikes();
            return Decision.RELOAD;
        }
        resetStrikes();
        if (clean && !over && audioSeconds >= 4 && elapsedSeconds > 0 && Double.isFinite(elapsedSeconds)) {
            if (healthy.size() == WINDOW) healthy.removeFirst();
            healthy.addLast(elapsedSeconds / audioSeconds);
        }
        return Decision.ACCEPT;
    }

    void resetStrikes() { consecutive = 0; }
}
