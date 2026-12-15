package com.kikonext.asr;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import java.nio.FloatBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Collections;
import java.util.List;
import java.util.Map;

import static org.junit.Assert.*;

public class AsrSettingsAndModelV011Test {
    @Rule public final TemporaryFolder temporary = new TemporaryFolder();

    @Test public void nanoBundlesRequireExactlyFourLocalFiles() throws Exception {
        for (String last : List.of("tokens.txt", "../tokens.txt", "other")) {
            var data = new java.io.ByteArrayOutputStream();
            try (var zip = new java.util.zip.ZipOutputStream(data)) {
                for (String name : List.of("encoder.onnx", "decoder.onnx", "nemo128.onnx", last)) {
                    zip.putNextEntry(new java.util.zip.ZipEntry(name));
                    zip.write(1);
                    zip.closeEntry();
                }
            }
            var dest = temporary.newFolder().toPath();
            var stream = new java.io.ByteArrayInputStream(data.toByteArray());
            if (last.equals("tokens.txt")) {
                AsrModelManager.extractNano(stream, dest);
                assertTrue(Files.exists(dest.resolve(last)));
            } else {
                assertThrows(java.io.IOException.class, () -> AsrModelManager.extractNano(stream, dest));
            }
        }
    }

    @Test public void nanoJoinsJapaneseAndByteFallback() {
        assertEquals("雨。", NanoTranscriber.decode(List.of(0,1,2,3),
                List.of("▁雨", "<0xE3>", "<0x80>", "<0x82>")));
    }

    private static final CpuTopology.Snapshot TOPOLOGY = new CpuTopology.Snapshot(CpuTopology.classifyCores(List.of(
            new CpuTopology.RawCore(0, 100, 200, false), new CpuTopology.RawCore(1, 100, 200, true),
            new CpuTopology.RawCore(2, 100, 200, true), new CpuTopology.RawCore(3, 200, 300, true))), true);

    @Test public void silentBatchSurvivesSettingsRoundTripAndOverrideReset() {
        var balanced = settings("balanced");
        var args = balanced.toMap();
        args.put("performancePreset", "silent_background");
        var silent = balanced.updated(args);
        assertEquals(256, silent.toMap().get("batchSize"));
        var roundTrip = silent.updated(silent.toMap());
        assertNull(roundTrip.batchOverride());
        assertEquals(256, roundTrip.resolveEffectiveConfig(TOPOLOGY).batchSize());
        var custom = silent.updated(Map.of("batchSize", 768));
        assertEquals(custom, custom.updated(custom.toMap()));
        assertNull(custom.updated(Collections.singletonMap("batchSize", null)).batchOverride());
        assertNull(custom.updated(Map.of("batchSize", 256)).batchOverride());
        assertEquals(512, roundTrip.updated(Map.of("performancePreset", "balanced")).batchSize());
    }

    @Test public void healthyHtpFailsOnlyAfterExplicitZeroLayerReport() throws Exception {
        var zero = new LlamaAsrEngine.Layers(0, 25);
        assertThrows(java.io.IOException.class, () -> LlamaAsrEngine.healthReady("HTP0", zero));
        assertTrue(LlamaAsrEngine.healthReady("CPU", zero));
        assertFalse(LlamaAsrEngine.healthReady("HTP0", new LlamaAsrEngine.Layers(0, 0)));
        assertTrue(LlamaAsrEngine.healthReady("HTP0", new LlamaAsrEngine.Layers(1, 25)));
    }

    @Test public void silentPresetPinsTwoLittleCoresAndPreservesHtpSelection() {
        var silent = settings("silent_background");
        var effective = silent.resolveEffectiveConfig(TOPOLOGY);
        assertEquals(new AsrSettingsStore.EffectiveConfig(2, 256, 128, 2048, 256, 10, 250, "little_2", "0x6"),
                effective);
        assertEquals("HTP0", silent.backendMode());
        assertEquals(256, silent.batchSize());
        assertEquals("auto", silent.toMap().get("cpuAffinityMode"));
        assertEquals(300, settings("foreground").resolveEffectiveConfig(TOPOLOGY).bulkGapMillis());
        assertEquals(0, settings("balanced").resolveEffectiveConfig(TOPOLOGY).bulkGapMillis());
        assertEquals(6, settings("full_speed").resolveEffectiveConfig(TOPOLOGY).threads());
    }

    @Test public void expertOverridesValidateAndResolveAgainstAllowedCores() {
        var updated = settings("silent_background").updated(Map.of("cpuAffinityMode", "custom_cores",
                "customCpuCores", List.of(3, 0, 3), "customThreads", 8, "batchSize", 768, "ubatchSize", 384,
                "contextSize", 4096, "maxTokens", 512, "customNice", 0, "customBulkGapMillis", 0));
        assertEquals(List.of(0, 3), updated.toMap().get("customCpuCores"));
        assertEquals(new AsrSettingsStore.EffectiveConfig(8, 768, 384, 4096, 512, 0, 0, "custom_cores", "0x8"),
                updated.resolveEffectiveConfig(TOPOLOGY));
        var cleared = updated.updated(Collections.singletonMap("customThreads", null));
        assertNull(cleared.customThreads());
        assertEquals(2, cleared.resolveEffectiveConfig(TOPOLOGY).threads());
        assertThrows(IllegalArgumentException.class, () -> updated.updated(Map.of("ubatchSize", 1025)));
        assertThrows(IllegalArgumentException.class, () -> updated.updated(Map.of("customThreads", 1.5)));
        assertThrows(IllegalArgumentException.class, () -> updated.updated(Map.of("customCpuMask", "invalid")));
    }

    @Test public void nanoAssetsMatchRelease() throws Exception {
        for (var file : java.util.List.of(AsrModelManager.NANO_TOKENS, AsrModelManager.NANO_MEL)) {
            var path = java.nio.file.Path.of("src/main/assets/nano", file.name());
            assertEquals(file.size(), java.nio.file.Files.size(path));
            try (var stream = java.nio.file.Files.newInputStream(path)) {
                assertEquals(file.sha256(), AsrModelManager.sha256(stream, () -> {}));
            }
        }
    }

    @Test public void catalogPreservesPinnedEntryAndDefinesUnpinnedImportSlot() {
        var entries = AsrModelManager.builtinModels();
        assertEquals(5, entries.size());
        for (var model : entries.subList(3,5)) {
            assertTrue(model.displayName().contains("日语 Galgame / ASMR 微调版"));
            assertTrue(model.displayName().endsWith(model.id().endsWith("w8") ? "W8" : "W4"));
            assertTrue(AsrModelManager.isNano(model.id()));
            assertTrue(AsrModelManager.downloadableNano(model.id()));
            String variant = model.id().equals(AsrModelManager.NANO_W8) ? "w8" : "w4";
            for (var graph : java.util.List.of(model.main(),model.mmproj())) {
                assertEquals(64, graph.sha256().length());
                assertTrue(graph.size() > 100_000_000);
                assertTrue(AsrModelManager.resolveUrl("huggingface", null, model, graph)
                    .endsWith("/onnx/" + variant + "/" + graph.name()));
                assertTrue(AsrModelManager.resolveUrl("hf_mirror", null, model, graph)
                    .startsWith("https://hf-mirror.com/lycs-selling-doors/"));
            }
        }
        assertFalse(AsrModelManager.downloadableNano(AsrModelManager.NANO_ID));
        assertEquals(AsrModelManager.NANO_ID, entries.get(2).id());
        assertEquals(AsrModelManager.MAIN, entries.get(0).main());
        assertEquals(AsrModelManager.MMPROJ, entries.get(0).mmproj());
        var larger = entries.get(1);
        assertEquals(AsrModelManager.QWEN_17B_ID, larger.id());
        assertEquals("Qwen3-ASR-1.7B-Q4_K_M.gguf", larger.mainFileName());
        assertEquals("mmproj-Qwen3-ASR-1.7B-Q8_0.gguf", larger.mmprojFileName());
        assertEquals(-1, larger.mainSize());
        assertEquals(-1, larger.mmprojSize());
        assertNull(larger.mainSha256());
        assertNull(larger.mmprojSha256());
        assertEquals("/ggml-org/Qwen3-ASR-1.7B-GGUF/resolve/main/", larger.repoPath());

        var custom = AsrModelManager.customEntry("custom_1", "Custom ONNX", "onnx", " Japanese ");
        assertFalse(custom.builtin());
        assertEquals("model.onnx", custom.mainFileName());
        assertEquals("tokens.txt", custom.tokensFileName());
        assertEquals("cmvn.json", custom.cmvnFileName());
        assertNull(custom.mmproj());
        assertEquals("Japanese", custom.customPrompt());
    }

    @Test public void checksGgufMagicAndMinimumSize() throws Exception {
        var file = temporary.newFile();
        var bytes = new byte[1025];
        assertFalse(AsrModelManager.hasGgufHeader(file));
        Files.write(file.toPath(), bytes);
        assertFalse(AsrModelManager.hasGgufHeader(file));
        System.arraycopy(new byte[]{'G', 'G', 'U', 'F'}, 0, bytes, 0, 4);
        Files.write(file.toPath(), java.util.Arrays.copyOf(bytes, 1024));
        assertFalse(AsrModelManager.hasGgufHeader(file));
        Files.write(file.toPath(), bytes);
        assertTrue(AsrModelManager.hasGgufHeader(file));
    }

    @Test public void onnxHelpersWindowStackAndDecodeCtc() throws Exception {
        var file = temporary.newFile("tokens.txt");
        Files.write(file.toPath(), "<|ja|> 3\n<blank> 0\nあ 1\nい 2\n".getBytes(StandardCharsets.UTF_8));
        var tokens = OnnxAsrEngine.readTokens(file);
        assertEquals(List.of("<blank>", "あ", "い", "<|ja|>"), tokens);
        int[] winners = {3, 1, 1, 0, 1, 2};
        var logits = FloatBuffer.allocate(winners.length * tokens.size());
        for (int winner : winners) for (int i = 0; i < tokens.size(); i++) logits.put(i == winner ? 1f : -1f);
        logits.flip();
        assertEquals("ああい", OnnxAsrEngine.decode(logits, winners.length, tokens, () -> {}));

        var features = OnnxAsrEngine.fbank(new byte[(400 + 6 * 160) * 2], () -> {});
        assertEquals(7, features.length);
        assertEquals(80, features[0].length);
        for (int frame = 0; frame < features.length; frame++) features[frame][0] = frame;
        var stacked = OnnxAsrEngine.stackFeatures(features);
        assertEquals(2, stacked.length);
        assertEquals(560, stacked[0].length);
        assertEquals(0f, stacked[0][0], 0f);
        assertEquals(3f, stacked[0][480], 0f);
        assertEquals(3f, stacked[1][0], 0f);
        assertEquals(6f, stacked[1][480], 0f);
    }

    @Test public void validatesCmvnDimensionsAndNormalizesFeatures() throws Exception {
        var file = temporary.newFile("cmvn.json");
        String means = String.join(",", Collections.nCopies(80, "2"));
        String deviations = String.join(",", Collections.nCopies(80, "4"));
        Files.write(file.toPath(), ("{\"mean\":[" + means + "],\"std\":[" + deviations + "]}").getBytes(StandardCharsets.UTF_8));
        var cmvn = OnnxAsrEngine.readCmvn(file);
        var features = new float[1][80];
        java.util.Arrays.fill(features[0], 6f);
        cmvn.apply(features);
        assertEquals(80, cmvn.dimension());
        assertEquals(1f, features[0][79], 0f);
        Files.write(file.toPath(), "{\"shift\":[0],\"scale\":[1]}".getBytes(StandardCharsets.UTF_8));
        assertThrows(java.io.IOException.class, () -> OnnxAsrEngine.readCmvn(file));
    }

    private static AsrSettingsStore.Settings settings(String preset) {
        return new AsrSettingsStore.Settings("HTP0", preset, true, null, true, 5, "huggingface", null);
    }
}
