package com.kikonext.asr;

import org.junit.Test;

import java.io.IOException;
import java.nio.FloatBuffer;
import java.util.List;

import static org.junit.Assert.*;

public class NanoTranscriberTest {
    @Test public void loopStopsWithOnlyTheNonRepeatingPrefix() {
        var pure = new NanoTranscriber.Generation();
        for (int i = 0; i < 11; i++) assertTrue(pure.append(7));
        assertFalse(pure.append(7));
        assertTrue(pure.ids.isEmpty());

        var phrase = new NanoTranscriber.Generation();
        assertTrue(phrase.append(42));
        for (int i = 0; i < 18; i++) assertEquals(i < 17, phrase.append(10 + i % 3));
        assertEquals(List.of(42), phrase.ids);
    }

    @Test public void generationCapKeepsOutputAndEosIsExcluded() {
        var result = new NanoTranscriber.Generation();
        for (int i = 0; i < 506; i++) assertEquals(i < 505, result.append(100 + i));
        assertEquals(506, result.ids.size());
        var eos = new NanoTranscriber.Generation();
        assertFalse(eos.append(3));
        assertTrue(eos.ids.isEmpty());
    }

    @Test public void silenceDoesNotRemoveDialogueWithEllipses() {
        for (String silence : List.of("...", "…", "……", ".", "。", "▁「…」！？")) {
            assertEquals("", NanoTranscriber.decode(List.of(0), List.of(silence)));
        }
        assertEquals("あの...雨。", NanoTranscriber.decode(List.of(0, 1, 2), List.of("あの", "...", "雨。")));
    }

    @Test public void featureLengthClampsBeforeNarrowing() {
        assertEquals(0, NanoTranscriber.validLength(-1, 12));
        assertEquals(4, NanoTranscriber.validLength(4, 12));
        assertEquals(12, NanoTranscriber.validLength(Long.MAX_VALUE, 12));
    }

    @Test public void logitsMustContainValidScoresForTheVocabulary() throws Exception {
        assertEquals(1, NanoTranscriber.argmax(FloatBuffer.wrap(new float[]{-4, -1}), 2));
        assertThrows(IOException.class, () -> NanoTranscriber.argmax(null, 2));
        assertThrows(IOException.class, () -> NanoTranscriber.argmax(FloatBuffer.allocate(1), 2));
        assertThrows(IOException.class, () -> NanoTranscriber.argmax(FloatBuffer.wrap(new float[]{Float.NaN}), 1));
    }
}
