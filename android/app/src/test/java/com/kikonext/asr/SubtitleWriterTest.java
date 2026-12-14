package com.kikonext.asr;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

import static org.junit.Assert.*;

public class SubtitleWriterTest {
    @Rule public final TemporaryFolder temporary = new TemporaryFolder();

    private final List<SubtitleWriter.Cue> cues = List.of(
            new SubtitleWriter.Cue(1234, 3456, "  ねえ\r\n今日は\n元気？  "),
            new SubtitleWriter.Cue(3661427, 3665711, "a < b & c → d"),
            new SubtitleWriter.Cue(3667000, 3670000, "\n  "));

    @Test public void formatsLrcCentisecondsAndSanitizesMultilineText() {
        assertEquals("[00:01.23]ねえ 今日は 元気？\n[61:01.42]a < b & c → d\n", SubtitleWriter.lrc(cues));
    }

    @Test public void formatsWebVttHoursAndMillisecondsAndEscapesCueText() {
        assertEquals("WEBVTT\n\n00:00:01.234 --> 00:00:03.456\nねえ 今日は 元気？\n\n"
                + "01:01:01.427 --> 01:01:05.711\na &lt; b &amp; c → d\n\n", SubtitleWriter.vtt(cues));
    }

    @Test public void writesAndReplacesBothFilesWithoutLeavingTemporaryFiles() throws Exception {
        var output = temporary.getRoot().toPath().resolve("tracks");
        var first = SubtitleWriter.write(output, "01.track", cues);
        assertEquals("01.track.lrc", first.lrc().getFileName().toString());
        assertEquals("01.track.vtt", first.vtt().getFileName().toString());
        assertEquals(SubtitleWriter.lrc(cues), readUtf8(first.lrc()));
        assertEquals(SubtitleWriter.vtt(cues), readUtf8(first.vtt()));
        assertEquals(first, SubtitleWriter.write(output, "01.track", List.of()));
        assertEquals("", readUtf8(first.lrc()));
        assertEquals("WEBVTT\n\n", readUtf8(first.vtt()));
        try (var files = Files.list(output)) {
            assertEquals(2, files.count());
        }
    }

    @Test public void fallsBackWhenMovingAcrossFileSystemProviders() throws Exception {
        var archive = temporary.getRoot().toPath().resolve("external.zip");
        var source = temporary.newFile("subtitle.tmp").toPath();
        Files.write(source, "new".getBytes(StandardCharsets.UTF_8));
        try (var zip = java.nio.file.FileSystems.newFileSystem(
                java.net.URI.create("jar:" + archive.toUri()), java.util.Map.of("create", "true"))) {
            var target = zip.getPath("/subtitle.lrc");
            Files.write(target, "old".getBytes(StandardCharsets.UTF_8));
            SubtitleWriter.replace(source, target);
            assertEquals("new", readUtf8(target));
            assertFalse(Files.exists(source));
        }
    }

    private static String readUtf8(Path path) throws IOException {
        return new String(Files.readAllBytes(path), StandardCharsets.UTF_8);
    }
}
