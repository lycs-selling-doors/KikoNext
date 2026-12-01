package com.kikonext.asr;

import org.junit.Test;
import static org.junit.Assert.*;
import static com.kikonext.asr.RtfWatchdog.Decision.*;

public class RtfWatchdogTest {
    @Test public void coldStartThresholdUsesBackendAndOneSecondMargin() {
        var cpu = new RtfWatchdog("CPU").limit(null);
        var htp = new RtfWatchdog("HTP0").limit(null);
        assertEquals(1.2, cpu.rtf(), 0);
        assertEquals(.8, htp.rtf(), 0);
        assertEquals(1, cpu.overheadSeconds(), 0);
        assertEquals(1, htp.overheadSeconds(), 0);
        assertFalse(cpu.exceeded(5, 7));
        assertTrue(cpu.exceeded(5, 7.001));
        assertFalse(htp.exceeded(5, 5));
        assertTrue(htp.exceeded(5, 5.001));
    }

    @Test public void dynamicThresholdUsesMedianOfLastNineEligibleHealthyClips() {
        var watchdog = new RtfWatchdog("CPU");
        for (int i = 0; i < 8; i++) {
            watchdog.observe(true, null, 3.9, .2, true);
            watchdog.observe(true, null, 4, .2, false);
        }
        assertEquals(1.2, watchdog.limit(null).rtf(), 0);
        for (int i = 1; i <= 5; i++) watchdog.observe(true, null, 4, .4 * i, true);
        assertEquals(.9, watchdog.limit(null).rtf(), 1e-12);
        watchdog.observe(true, null, 4, 2.4, true);
        assertEquals(1.05, watchdog.limit(null).rtf(), 1e-12);
        for (int i = 7; i <= 10; i++) watchdog.observe(true, null, 4, .4 * i, true);
        assertEquals(1.8, watchdog.limit(null).rtf(), 1e-12);
    }

    @Test public void reloadRequiresThreeConsecutiveOverrunsAndHealthyResetsStrikes() {
        var watchdog = new RtfWatchdog("HTP0");
        assertEquals(RETRY, watchdog.observe(true, null, 5, 6, true));
        assertEquals(RETRY, watchdog.observe(true, null, 5, 6, true));
        assertEquals(ACCEPT, watchdog.observe(true, null, 5, 4, true));
        assertEquals(RETRY, watchdog.observe(true, null, 5, 6, true));
        assertEquals(RETRY, watchdog.observe(true, null, 5, 6, true));
        assertEquals(RELOAD, watchdog.observe(true, null, 5, 6, true));
        assertEquals(RETRY, watchdog.observe(true, null, 5, 6, true));
        assertEquals(ACCEPT, watchdog.observe(false, null, 5, 6, true));
    }

    @Test public void manualLimitOmitsFixedMargin() {
        var watchdog = new RtfWatchdog("CPU");
        assertEquals(0, watchdog.limit(.5).overheadSeconds(), 0);
        assertEquals(ACCEPT, watchdog.observe(true, .5, 4, 2, true));
        assertEquals(RETRY, watchdog.observe(true, .5, 4, 2.001, true));
    }
}
