package com.kikonext.asr;

import okhttp3.OkHttpClient;
import okhttp3.mockwebserver.MockResponse;
import okhttp3.mockwebserver.MockWebServer;
import okio.Buffer;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Proxy;
import java.nio.file.Files;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.Assert.*;

public class AsrModelManagerTest {
    @Rule public final TemporaryFolder temporary = new TemporaryFolder();

    @Test public void customVadLimitAppliesWhileStreaming() throws Exception {
        assertEquals(32L << 20, AsrModelManager.MAX_VAD_BYTES);
        var source = new InputStream() {
            long remaining = AsrModelManager.MAX_VAD_BYTES;
            @Override public int read() { throw new AssertionError(); }
            @Override public int read(byte[] buffer, int off, int len) {
                if (remaining == 0) return -1;
                int count = (int) Math.min(remaining, len);
                remaining -= count;
                return count;
            }
        };
        var sink = OutputStream.nullOutputStream();
        AsrModelManager.copyImport(source, sink, null, AsrModelManager.MAX_VAD_BYTES);
        source.remaining = AsrModelManager.MAX_VAD_BYTES + 1;
        IOException error = assertThrows(IOException.class, () ->
                AsrModelManager.copyImport(source, sink, null, AsrModelManager.MAX_VAD_BYTES));
        assertTrue(error.getMessage().contains("32 MiB"));
    }

    @Test public void nanoSwapReplacesPartialDirectoryAndRollsBackFailedMove() throws Exception {
        var dest = temporary.newFolder("nano").toPath();
        var stale = Files.createDirectories(dest.resolve("partial")).resolve("old.onnx");
        Files.write(stale, new byte[]{1});
        var stage = dest.resolveSibling("stage");
        assertThrows(IOException.class, () -> AsrModelManager.replaceNanoDirectory(stage, dest));
        assertArrayEquals(new byte[]{1}, Files.readAllBytes(stale));
        Files.createDirectory(stage);
        Files.write(stage.resolve("encoder.onnx"), new byte[]{2});
        AsrModelManager.replaceNanoDirectory(stage, dest);
        assertFalse(Files.exists(stale));
        assertFalse(Files.exists(stage));
        assertArrayEquals(new byte[]{2}, Files.readAllBytes(dest.resolve("encoder.onnx")));
        assertArrayEquals(new String[]{"nano"}, temporary.getRoot().list());
    }

    @Test public void sweepSkipsActiveStageAndInstalledModels() throws Exception {
        var abandoned = temporary.newFolder("nano-123").toPath();
        Files.write(abandoned.resolve("encoder.onnx"), new byte[]{1});
        var active = temporary.newFolder("nano-456").toPath();
        var installed = temporary.newFolder(AsrModelManager.NANO_ID).toPath();
        AsrModelManager.sweepNanoStages(temporary.getRoot().toPath(), active);
        assertFalse(Files.exists(abandoned));
        assertTrue(Files.isDirectory(active));
        assertTrue(Files.isDirectory(installed));
    }

    @Test public void staleAudioRangeIsDiscardedBeforeRetry() throws Exception {
        var part = temporary.newFile("audio.part");
        Files.write(part.toPath(), "stale".getBytes(java.nio.charset.StandardCharsets.UTF_8));
        try (var server = new MockWebServer()) {
            server.enqueue(new MockResponse().setResponseCode(416).addHeader("Content-Range", "bytes */5"));
            server.enqueue(new MockResponse().setBody("fresh"));
            var http = new OkHttpClient.Builder().proxy(Proxy.NO_PROXY).build();
            var url = server.url("/audio").toString();
            assertThrows(IOException.class, () -> ResumableDownload.get(http, url, Map.of(), part, -1,
                    new AtomicReference<>(), () -> {}, (bytes, total) -> {}));
            assertFalse(part.exists());
            ResumableDownload.get(http, url, Map.of(), part, -1, new AtomicReference<>(), () -> {}, (bytes, total) -> {});
            assertEquals("bytes=5-", server.takeRequest().getHeader("Range"));
            assertNull(server.takeRequest().getHeader("Range"));
            assertEquals("fresh", new String(Files.readAllBytes(part.toPath()), java.nio.charset.StandardCharsets.UTF_8));
        }
    }

    @Test public void rejectsTruncatedUnpinnedGgufWithDeclaredLengthOrRange() throws Exception {
        try (var server = new MockWebServer()) {
            server.enqueue(new MockResponse().setBody("GGUF").setHeader("Content-Length", 20)
                    .setSocketPolicy(okhttp3.mockwebserver.SocketPolicy.DISCONNECT_AT_END));
            server.enqueue(new MockResponse().setResponseCode(206).setBody("GGUF")
                    .addHeader("Content-Range", "bytes 0-3/20"));
            var http = new OkHttpClient.Builder().proxy(Proxy.NO_PROXY).readTimeout(2, TimeUnit.SECONDS).build();
            for (int i = 0; i < 2; i++) {
                var part = temporary.newFile();
                assertThrows(IOException.class, () -> ResumableDownload.get(http, server.url("/qwen").toString(),
                        Map.of(), part, -1, new AtomicReference<>(), () -> {}, (bytes, total) -> {}));
            }
        }
    }

    @Test public void verifiesPinnedQwenCatalog() {
        assertEquals("qwen3-asr-0.6b-ja-anime-galgame-q8_0", AsrModelManager.MODEL_ID);
        assertEquals("Qwen3-ASR-0.6B JA-Anime-Galgame (Q8_0)", AsrModelManager.DISPLAY_NAME);
        var main = AsrModelManager.kind("main");
        var projector = AsrModelManager.kind("mmproj");
        assertEquals("Qwen3-ASR-0.6B-JA-Anime-Galgame.Q8_0.gguf", main.name());
        assertEquals("Qwen3-ASR-0.6B-JA-Anime-Galgame.mmproj-Q8_0.gguf", projector.name());
        assertEquals(639444224, main.size());
        assertEquals(214393344, projector.size());
        assertEquals(853837568, AsrModelManager.TOTAL);
        assertTrue(main.sha256().matches("[0-9a-f]{64}"));
        assertTrue(projector.sha256().matches("[0-9a-f]{64}"));
        assertEquals("ee51bec821198866c6ccff88af6d949e2b15a97ede0690064aed41efe14bc1fd", main.sha256());
        assertEquals("5bd069c09f60f089377dd7efcdf940ad50509ae4c527b062aac7ce83b4d19d74", projector.sha256());
    }

    @Test public void resolvesPinnedHuggingFaceAndMirrorRevisionAndCustomDirectory() {
        String pinned = "/mradermacher/Qwen3-ASR-0.6B-JA-Anime-Galgame-GGUF/resolve/"
                + "2efed6929be6178c8420452ee94ffaf8c139d334/";
        var main = AsrModelManager.MAIN;
        var projector = AsrModelManager.MMPROJ;
        assertEquals("https://huggingface.co" + pinned + main.name(),
                AsrModelManager.resolveUrl("huggingface", null, main));
        assertEquals("https://hf-mirror.com" + pinned + projector.name(),
                AsrModelManager.resolveUrl("hf_mirror", null, projector));
        assertEquals("https://example.org/releases/" + main.name(),
                AsrModelManager.resolveUrl("custom", " https://example.org/releases ", main));
        assertEquals("https://example.org/releases/" + projector.name(),
                AsrModelManager.resolveUrl("custom", "https://example.org/releases/", projector));
    }

    @Test public void rejectsInvalidMirrorAndMissingCustomBase() {
        assertThrows(IllegalArgumentException.class, () -> AsrModelManager.resolveUrl("custom", null, AsrModelManager.MAIN));
        assertThrows(IllegalArgumentException.class, () -> AsrModelManager.resolveUrl("unknown", null, AsrModelManager.MAIN));
        assertThrows(IllegalArgumentException.class, () -> AsrModelManager.normalizeBase("ftp://example.org/model"));
    }

    @Test public void resumesFromPartialBytesAndRestartsWhenOriginIgnoresRange() throws Exception {
        var part = temporary.newFile("download.part");
        try (MockWebServer server = new MockWebServer()) {
            server.enqueue(new MockResponse().setResponseCode(206)
                    .addHeader("Content-Range", "bytes 3-5/6")
                    .setBody(new Buffer().write(new byte[] {4, 5, 6})));
            server.enqueue(new MockResponse().setBody(new Buffer().write(new byte[] {1, 2, 3, 4, 5, 6})));
            var http = new OkHttpClient.Builder().proxy(Proxy.NO_PROXY).build();
            for (String path : new String[] {"/resume", "/restart"}) {
                Files.write(part.toPath(), new byte[] {1, 2, 3});
                ResumableDownload.get(http, server.url(path).toString(), Map.of(), part, 6, new AtomicReference<>(),
                        () -> {}, (bytes, total) -> {});
                var request = server.takeRequest(1, TimeUnit.SECONDS);
                assertNotNull(request);
                assertEquals("bytes=3-", request.getHeader("Range"));
                assertArrayEquals(new byte[] {1, 2, 3, 4, 5, 6}, Files.readAllBytes(part.toPath()));
            }
        }
    }
}
