package com.kikonext.asr;

import org.junit.Test;
import static org.junit.Assert.*;

public class RepetitionMonitorTest {
    @Test public void shortLoopsStartAtTwelveAndKeepTwoRepeats() {
        for (String unit : new String[] {"ね", "はい"}) {
            assertFalse(RepetitionMonitor.check(unit.repeat(11)).triggered());
            var result = RepetitionMonitor.check("  こんばんは。" + unit.repeat(12));
            assertTrue(result.triggered());
            assertEquals(unit, result.unit());
            assertEquals(12, result.repeats());
            assertEquals("こんばんは。" + unit.repeat(2), result.cleanedText());
        }
    }

    @Test public void longLoopsStartAtSixAndKeepOneOccurrence() {
        for (String unit : new String[] {"おやす", "春夏秋冬上下左右東西南北白黒赤青"}) {
            assertFalse(RepetitionMonitor.check(unit.repeat(5)).triggered());
            var result = RepetitionMonitor.check("  もう寝よう。" + unit.repeat(6));
            assertTrue(result.triggered());
            assertEquals(unit, result.unit());
            assertEquals(6, result.repeats());
            assertEquals("もう寝よう。" + unit, result.cleanedText());
        }
    }

    @Test public void ordinaryJapaneseAndShortNaturalRepetitionsStayIntact() {
        String dialogue = "あ、はいはい。ゆっくりで大丈夫ですよ。今日は何を聞きたいですか？";
        var result = RepetitionMonitor.check(dialogue);
        assertFalse(result.triggered());
        assertEquals(dialogue, result.cleanedText());
        assertEquals("", RepetitionMonitor.check(null).cleanedText());
    }
}
