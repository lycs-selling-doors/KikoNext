package com.kikonext.asr;

import org.junit.Test;
import java.util.Arrays;
import java.util.List;

import static org.junit.Assert.*;

public class AsmrSegmenterTest {
    private static List<AsmrSegmenter.SpeechSegment> segment(float[] speech, float ratio) {
        float[] ears = new float[speech.length];
        Arrays.fill(ears, ratio);
        return AsmrSegmenter.segment(speech, new float[speech.length], ears);
    }

    @Test public void hysteresisRequiresOnThresholdButSustainsBetweenThresholds() {
        float[] speech = new float[120];
        Arrays.fill(speech, 0, 20, .64f);
        Arrays.fill(speech, 20, 21, .66f);
        Arrays.fill(speech, 21, 50, .46f);
        Arrays.fill(speech, 50, 100, .44f);
        var clips = segment(speech, .5f);
        assertEquals(1, clips.size());
        assertEquals(200, clips.get(0).startMs(), 0);
        assertEquals(1200, clips.get(0).endMs(), 0);
    }

    @Test public void minimumSpeechIsNineteenFrames() {
        float[] speech = new float[120];
        Arrays.fill(speech, 0, 18, .9f);
        assertTrue(segment(speech, .5f).isEmpty());
        speech[18] = .9f;
        assertEquals(1, segment(speech, .5f).size());
    }

    @Test public void mergesShortSpeechAcrossEightHundredMillisecondGap() {
        float[] speech = new float[210];
        Arrays.fill(speech, 20, 50, .9f);
        Arrays.fill(speech, 90, 140, .9f);
        var clips = segment(speech, .5f);
        assertEquals(1, clips.size());
        assertEquals(200, clips.get(0).startMs(), 0);
        assertEquals(3000, clips.get(0).endMs(), 0);

        Arrays.fill(speech, 90, 140, 0);
        Arrays.fill(speech, 101, 150, .9f);
        assertEquals(2, segment(speech, .5f).size());
    }

    @Test public void splitsLongSpeechAtValleyAndCapsPaddedDuration() {
        float[] speech = new float[850];
        Arrays.fill(speech, 0, 820, .9f);
        speech[320] = .46f;
        speech[640] = .46f;
        var clips = segment(speech, .5f);
        assertEquals(3, clips.size());
        assertEquals(6400, clips.get(0).endMs(), 0);
        assertEquals(6400, clips.get(1).startMs(), 0);
        assertEquals(12800, clips.get(1).endMs(), 0);
        for (var clip : clips) assertTrue(clip.endMs() - clip.startMs() <= 8000);
    }

    @Test public void selectsDominantEarFromWeightedSpeechFrames() {
        float[] speech = new float[80];
        Arrays.fill(speech, 0, 30, .9f);
        assertEquals("left", segment(speech, .8f).get(0).channel());
        assertEquals("right", segment(speech, .2f).get(0).channel());
        assertEquals("mid", segment(speech, .5f).get(0).channel());
    }

    @Test public void nonverbalProbabilitySuppressesSpeechOnset() {
        float[] speech = new float[80], nonverbal = new float[80];
        Arrays.fill(speech, 0, 30, .8f);
        Arrays.fill(nonverbal, 0, 30, 1f);
        assertTrue(AsmrSegmenter.segment(speech, nonverbal, new float[80]).isEmpty());
    }
}
