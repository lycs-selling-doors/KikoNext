package com.kikonext.asr;

import org.junit.Test;
import java.util.List;
import static org.junit.Assert.*;

public class PreviewGraceTest {
    @Test public void endingInFlightSuppressesLateCompletion() {
        var grace = new PreviewGrace();
        grace.begin("running");
        assertTrue(grace.end("running"));
        grace.completed("running", false, 100);
        assertEquals(0, grace.remaining(101));
        grace.begin("next");
        grace.completed("running", false, 102);
        assertEquals(0, grace.remaining(103));
        grace.completed("next", false, 104);
        assertEquals(45_000, grace.remaining(104));
    }

    @Test public void fullWindowIsNotEofEvenWhenSpeechConsumesAllLookahead() {
        long full = 38L * StereoAudioDecoder.RATE;
        var tail = new AsmrSegmenter.SpeechSegment(29_999, 38_000, 1, 1, 0, 0, "left");
        var audio = new StereoAudioDecoder.Decoded(null, full, false, false);
        var result = LocalAsrService.PreviewResult.from(audio, List.of(tail));
        assertEquals(38_000, result.advanceMs(), 0);
        assertFalse(result.eof());
        assertEquals(30_000, LocalAsrService.PreviewResult.from(audio, List.of()).advanceMs(), 0);
        var last = new StereoAudioDecoder.Decoded(null, 35L * StereoAudioDecoder.RATE, false, false);
        var end = LocalAsrService.PreviewResult.from(last, List.of());
        assertTrue(end.eof());
        assertEquals(35_000, end.advanceMs(), 0);
        assertFalse(new StereoAudioDecoder.Decoded(null, full + 1, false, false).previewEof());
        assertTrue(new StereoAudioDecoder.Decoded(null, full - 1, false, false).previewEof());
        assertTrue(new StereoAudioDecoder.Decoded(null, full, false, true).previewEof());
    }

    @Test public void bridgeOrdinaryGapWithoutKeepingPausedSessionAliveForever() {
        var grace = new PreviewGrace();
        assertEquals(0, grace.remaining(100));
        grace.begin("window");
        grace.completed("window", false, 100);
        assertTrue(grace.remaining(38_100) > 0);
        assertEquals(0, grace.remaining(45_100));
    }

    @Test public void stopAndEndOfTrackReleaseImmediatelyAndIgnoreLateStops() {
        var grace = new PreviewGrace();
        grace.begin("old");
        grace.completed("old", false, 100);
        grace.begin("next");
        assertEquals(0, grace.remaining(101));
        grace.completed("next", false, 200);
        assertFalse(grace.end("old"));
        assertTrue(grace.remaining(201) > 0);
        assertTrue(grace.end("next"));
        assertEquals(0, grace.remaining(202));
        grace.begin("last");
        grace.completed("last", true, 300);
        assertEquals(0, grace.remaining(300));
    }
}
