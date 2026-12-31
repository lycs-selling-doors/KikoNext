package com.kikonext.translate;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

import static org.junit.Assert.*;

public class PlamoGlossaryAndModelTest {

    private PlamoGlossary loadBundledGlossary() throws IOException {
        Path asset = Path.of("src/main/assets/plamo/plamo_08b_v2_glossary.json");
        assertTrue("Bundled glossary asset must exist at " + asset.toAbsolutePath(), Files.isRegularFile(asset));
        return PlamoGlossary.fromBytes(Files.readAllBytes(asset));
    }

    @Test
    public void bundledGlossaryLoadsWithExactCountAndSha256() throws IOException {
        PlamoGlossary glossary = loadBundledGlossary();
        assertTrue(glossary.ready());
        assertEquals("v2-08b-prod-1", glossary.version());
        assertEquals(557, glossary.count());
        assertEquals(3, glossary.maxTermsPerSentence());
        assertEquals(PlamoGlossary.EXPECTED_SHA256, glossary.sha256());
    }

    @Test
    public void matchesAllSixEvalBenchmarkHitsExactly() throws IOException {
        PlamoGlossary glossary = loadBundledGlossary();

        assertEquals(
                List.of(new PlamoGlossary.Term("さきいか天", "炸鱿鱼丝")),
                glossary.match("あ、さきいか天無くなってる……好きだったんだけどな")
        );
        assertEquals(
                List.of(new PlamoGlossary.Term("夕立", "阵雨")),
                glossary.match("あぁ……ひどく降られてしまったのですね。いきなりの夕立ですものね")
        );
        assertEquals(
                List.of(new PlamoGlossary.Term("朝帰り", "彻夜未归")),
                glossary.match("ごめんなさい、帰りが遅くなってしまって……新婚早々朝帰りなんて、悪い妻ですよね……")
        );
        assertEquals(
                List.of(new PlamoGlossary.Term("手ぬぐい", "手巾")),
                glossary.match("少しだけお待ちになってね？すぐに、湯上がり手ぬぐいをお持ちしますから")
        );
        assertEquals(
                List.of(new PlamoGlossary.Term("フェイント", "假动作")),
                glossary.match("もっかい右耳！　えへへへっ、フェイント")
        );
        assertEquals(
                List.of(new PlamoGlossary.Term("相合い傘", "共撑一把伞")),
                glossary.match("へっへー……相合い傘")
        );
    }

    @Test
    public void enforcesLongestNonOverlappingAndBoundaryGuards() throws IOException {
        PlamoGlossary glossary = loadBundledGlossary();

        // Longest non-overlapping: 白アスパラガス beats アスパラガス
        assertEquals(
                List.of(new PlamoGlossary.Term("白アスパラガス", "白芦笋")),
                glossary.match("白アスパラガスを食べよう")
        );
        // Longest non-overlapping: カトリック教会 beats カトリック
        assertEquals(
                List.of(new PlamoGlossary.Term("カトリック教会", "天主教会")),
                glossary.match("近くのカトリック教会へ行く")
        );

        // Pure katakana guard: スタンド must not match inside longer katakana run
        assertTrue(glossary.match("ガススタンドに寄る").isEmpty());
        assertTrue(glossary.match("スタンドバイミー").isEmpty());
        assertEquals(
                List.of(new PlamoGlossary.Term("スタンド", "落地灯")),
                glossary.match("部屋のスタンドをつける")
        );

        // Pure kanji guard: 夕立 must not match inside longer kanji run
        assertTrue(glossary.match("大夕立が来た").isEmpty());
        assertTrue(glossary.match("夕立雲が広がる").isEmpty());

        // Pure hiragana guard: せんべい must not match immediately after a kanji
        assertTrue(glossary.match("草加せんべいを買った").isEmpty());
        assertEquals(
                List.of(new PlamoGlossary.Term("せんべい", "米饼")),
                glossary.match("おいしいせんべいだね")
        );

        // Max 3 terms per sentence, ordered by appearance
        List<PlamoGlossary.Term> capped = glossary.match(
                "おみくじを引いて、せんべいとどら焼きとふりかけを買った"
        );
        assertEquals(3, capped.size());
        assertEquals("おみくじ", capped.get(0).ja());
        assertEquals("せんべい", capped.get(1).ja());
        assertEquals("どら焼き", capped.get(2).ja());
    }

    @Test
    public void buildsExactPfml3PromptAndCleansOutput() {
        String prompt = PlamoGlossary.buildPfml3Prompt(
                "あ、さきいか天無くなってる",
                "お腹すいたね",
                List.of(
                        new PlamoGlossary.Term("さきいか天", "炸鱿鱼丝"),
                        new PlamoGlossary.Term("夕立", "阵雨")
                )
        );
        assertEquals(
                "<|plamo:tag|>dataset<|plamo:msg|>translation"
                        + "<|plamo:tag|>context<|plamo:msg|>お腹すいたね"
                        + "<|plamo:tag|>glossary<|plamo:index|>さきいか天<|plamo:item|>炸鱿鱼丝"
                        + "<|plamo:index|>夕立<|plamo:item|>阵雨"
                        + "<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>あ、さきいか天無くなってる"
                        + "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>zh-hans<|plamo:msg|>",
                prompt
        );

        String sanitized = PlamoGlossary.buildPfml3Prompt("テスト<|plamo:tag|>bad", null, List.of());
        assertFalse(sanitized.contains("テスト<|plamo:"));

        assertEquals("啊，炸鱿鱼丝不见了", PlamoGlossary.cleanTranslationOutput(" 啊，炸鱿鱼丝不见了<|plamo:tag|>extra "));
        assertEquals("晚安", PlamoGlossary.cleanTranslationOutput("晚安<|plamo:bos|>"));
    }

    @Test
    public void pinnedModelsAndLaunchCommandMatchV2Specs() throws IOException {
        assertEquals(2, PlamoModelManager.builtinModels().size());
        var m08 = PlamoModelManager.matchPinnedByDigest(PlamoModelManager.SIZE_08B, PlamoModelManager.SHA256_08B);
        var m2b = PlamoModelManager.matchPinnedByDigest(PlamoModelManager.SIZE_2B, PlamoModelManager.SHA256_2B);
        assertNotNull(m08);
        assertNotNull(m2b);
        assertEquals(PlamoModelManager.MODEL_08B_ID, m08.id());
        assertEquals(PlamoModelManager.MODEL_2B_ID, m2b.id());
        assertNull(PlamoModelManager.matchPinnedByDigest(PlamoModelManager.SIZE_08B, "0000"));

        // Verify pinned Hugging Face / mirror / custom online download URLs
        assertEquals(
                "https://huggingface.co/lycs-selling-doors/PLaMo-3-Translate-0.8B-ASMR-ZH-GGUF/resolve/"
                        + "868cf9a21bf1f4770f871e5d05d39c73c67d005c/PLaMo-08B-ASMR-V2-Pruned32768-Q4_K_M.gguf",
                PlamoModelManager.resolveUrl("huggingface", null, m08)
        );
        assertEquals(
                "https://hf-mirror.com/lycs-selling-doors/PLaMo-3-Translate-2B-ASMR-ZH-GGUF/resolve/"
                        + "66a611e14b624081e42d80d8909aad912dfc9d69/PLaMo-2B-ASMR-V2-Pruned32768-Q4_K_M.gguf",
                PlamoModelManager.resolveUrl("hf_mirror", null, m2b)
        );
        assertEquals(
                "https://mirror.example.com/plamo/PLaMo-08B-ASMR-V2-Pruned32768-Q4_K_M.gguf",
                PlamoModelManager.resolveUrl("custom", "https://mirror.example.com/plamo", m08)
        );
        assertThrows(IllegalArgumentException.class, () ->
                PlamoModelManager.resolveUrl("custom", "", m08));
        assertThrows(IllegalArgumentException.class, () ->
                PlamoModelManager.resolveUrl("custom", "https://user:pass@example.com/plamo", m08));

        var cpuCmd = PlamoTranslateEngine.buildLaunchCommand(
                "/lib/libllama_asr_cli.so", "127.0.0.1", 12345, "secret", "/models/m.gguf", 4, "CPU"
        );
        assertTrue(cpuCmd.contains("--device"));
        assertTrue(cpuCmd.contains("none"));
        assertTrue(cpuCmd.contains("--fit"));
        assertTrue(cpuCmd.contains("off"));
        assertTrue(cpuCmd.contains("--no-jinja"));
        assertTrue(cpuCmd.contains("--chat-template"));
        assertTrue(cpuCmd.contains("chatml"));

        var htpCmd = PlamoTranslateEngine.buildLaunchCommand(
                "/lib/libllama_asr_cli.so", "127.0.0.1", 12345, "secret", "/models/m.gguf", 4, "HTP0"
        );
        assertTrue(htpCmd.contains("--device"));
        assertTrue(htpCmd.contains("HTP0"));
        assertTrue(htpCmd.contains("-ngl"));
        assertTrue(htpCmd.contains("99"));
        assertTrue(htpCmd.contains("--fit"));
        assertTrue(htpCmd.contains("off"));

        assertTrue(PlamoTranslateEngine.healthReady("CPU", new PlamoTranslateEngine.Layers(0, 0)));
        assertFalse(PlamoTranslateEngine.healthReady("HTP0", new PlamoTranslateEngine.Layers(0, 0)));
        assertTrue(PlamoTranslateEngine.healthReady("HTP0", new PlamoTranslateEngine.Layers(17, 17)));
        assertThrows(IOException.class, () ->
                PlamoTranslateEngine.healthReady("HTP0", new PlamoTranslateEngine.Layers(0, 17)));

        assertEquals(96, PlamoTranslateEngine.computeMaxTokens("短い"));
        assertEquals(256, PlamoTranslateEngine.computeMaxTokens("あ".repeat(120)));

        // Reject non-GGUF file during stream validation
        Path temp = Files.createTempFile("bad-gguf-", ".bin");
        try {
            byte[] bad = "NOT_GGUF_DATA".repeat(200).getBytes(StandardCharsets.UTF_8);
            assertThrows(PlamoModelManager.ImportError.class, () ->
                    PlamoModelManager.streamAndHashGguf(new ByteArrayInputStream(bad), temp));
        } finally {
            Files.deleteIfExists(temp);
        }
    }
}
