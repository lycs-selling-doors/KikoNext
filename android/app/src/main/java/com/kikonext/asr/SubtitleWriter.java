package com.kikonext.asr;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.List;
import java.util.Locale;

final class SubtitleWriter {
    record Cue(double startMs, double endMs, String text) {}
    record Paths(Path lrc, Path vtt) {}

    static Paths write(Path directory, String baseName, List<Cue> cues) throws IOException {
        if (baseName.isBlank() || baseName.equals(".") || baseName.equals("..")
                || baseName.indexOf('/') >= 0 || baseName.indexOf('\\') >= 0) {
            throw new IllegalArgumentException("outputBaseName must be a file name");
        }
        Files.createDirectories(directory);
        Path lrc = directory.resolve(baseName + ".lrc");
        Path vtt = directory.resolve(baseName + ".vtt");
        Path lrcTemp = Files.createTempFile(directory, ".asr-", ".lrc");
        try {
            Path vttTemp = Files.createTempFile(directory, ".asr-", ".vtt");
            try {
                Files.write(lrcTemp, lrc(cues).getBytes(StandardCharsets.UTF_8));
                Files.write(vttTemp, vtt(cues).getBytes(StandardCharsets.UTF_8));
                replace(lrcTemp, lrc);
                replace(vttTemp, vtt);
                return new Paths(lrc, vtt);
            } finally {
                Files.deleteIfExists(vttTemp);
            }
        } finally {
            Files.deleteIfExists(lrcTemp);
        }
    }

    static void replace(Path from, Path to) throws IOException {
        try {
            Files.move(from, to, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } catch (java.nio.file.AtomicMoveNotSupportedException unsupported) {
            Files.move(from, to, StandardCopyOption.REPLACE_EXISTING);
        }
    }

    static String lrc(List<Cue> cues) {
        StringBuilder out = new StringBuilder();
        for (Cue cue : cues) {
            String text = sanitize(cue.text());
            if (text.isEmpty()) continue;
            long cs = Math.max(0, Math.round(cue.startMs())) / 10;
            out.append(String.format(Locale.ROOT, "[%02d:%02d.%02d]", cs / 6000, cs / 100 % 60, cs % 100))
                    .append(text).append('\n');
        }
        return out.toString();
    }

    static String vtt(List<Cue> cues) {
        StringBuilder out = new StringBuilder("WEBVTT\n\n");
        for (Cue cue : cues) {
            String text = sanitize(cue.text());
            if (text.isEmpty()) continue;
            out.append(vttTime(cue.startMs())).append(" --> ").append(vttTime(cue.endMs())).append('\n')
                    .append(text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")).append("\n\n");
        }
        return out.toString();
    }

    private static String vttTime(double ms) {
        long time = Math.max(0, Math.round(ms));
        return String.format(Locale.ROOT, "%02d:%02d:%02d.%03d", time / 3_600_000,
                time / 60_000 % 60, time / 1000 % 60, time % 1000);
    }

    private static String sanitize(String text) {
        return text.replaceAll("[\\t\\x0B\\f\\r\\n\\x85\\u2028\\u2029]+", " ").strip();
    }
}
