package com.meteor.kikoeruflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class SmartSleepDetectorTest {

    @Test
    public void waitsForScreenOffWhenRequireScreenOffEnabled() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                60_000L,
                SmartSleepDetector.Sensitivity.STANDARD,
                true,
                7_200_000L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, true, 1_000L);

        SmartSleepDetector.Snapshot s0 = detector.snapshot(1_000L, SmartSleepDetector.EventType.SNAPSHOT);
        assertEquals(SmartSleepDetector.Phase.WAITING_SCREEN_OFF, s0.getPhase());
        assertEquals(0L, s0.getStillElapsedMs());

        // Even after 2 minutes with screen ON, stillness does not trigger.
        SmartSleepDetector.Snapshot hb = detector.onHeartbeat(121_000L);
        assertEquals(SmartSleepDetector.Phase.WAITING_SCREEN_OFF, hb.getPhase());
        assertEquals(0L, hb.getStillElapsedMs());

        // Screen turns off -> starts detecting stillness.
        SmartSleepDetector.Snapshot off = detector.onScreenStateChanged(false, 125_000L);
        assertEquals(SmartSleepDetector.Phase.DETECTING_STILLNESS, off.getPhase());
        assertEquals(0L, off.getStillElapsedMs());

        // 30s later -> halfway.
        SmartSleepDetector.Snapshot mid = detector.onHeartbeat(155_000L);
        assertEquals(SmartSleepDetector.Phase.DETECTING_STILLNESS, mid.getPhase());
        assertEquals(30_000L, mid.getStillElapsedMs());

        // 60s after screen-off -> sleep triggered.
        SmartSleepDetector.Snapshot trig = detector.onHeartbeat(185_000L);
        assertEquals(SmartSleepDetector.Phase.TRIGGERED, trig.getPhase());
        assertEquals(SmartSleepDetector.EventType.SLEEP_TRIGGERED, trig.getEvent());
        assertEquals(60_000L, trig.getStillElapsedMs());
    }

    @Test
    public void screenOnCancelsTriggerAndResetsStillness() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                10_000L,
                SmartSleepDetector.Sensitivity.STANDARD,
                true,
                7_200_000L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, false, 0L);

        SmartSleepDetector.Snapshot trig = detector.onHeartbeat(10_000L);
        assertEquals(SmartSleepDetector.EventType.SLEEP_TRIGGERED, trig.getEvent());

        // User turns on screen during fade-out -> cancels trigger cleanly.
        SmartSleepDetector.Snapshot wake = detector.onScreenStateChanged(true, 12_000L);
        assertEquals(SmartSleepDetector.EventType.SCREEN_ON_RESET, wake.getEvent());
        assertEquals(SmartSleepDetector.Phase.WAITING_SCREEN_OFF, wake.getPhase());
        assertEquals(0L, wake.getStillElapsedMs());
    }

    @Test
    public void singleJitterDoesNotResetButSustainedOrPeakMotionDoes() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                20_000L,
                SmartSleepDetector.Sensitivity.STANDARD,
                false,
                7_200_000L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, false, 0L);

        // Quiet samples advance stillness.
        assertNull(detector.onSensorSample(0.05f, 0.02f, 0.01f, true, 5_000L));
        assertEquals(5_000L, detector.snapshot(5_000L, SmartSleepDetector.EventType.SNAPSHOT).getStillElapsedMs());

        // Single mild sample above sustained (0.45) but below peak (1.10) does NOT reset.
        assertNull(detector.onSensorSample(0.60f, 0.0f, 0.0f, true, 6_000L));
        assertEquals(6_000L, detector.snapshot(6_000L, SmartSleepDetector.EventType.SNAPSHOT).getStillElapsedMs());

        // Wait past burst window (1500ms), another isolated sample still does not reset.
        assertNull(detector.onSensorSample(0.60f, 0.0f, 0.0f, true, 8_000L));
        assertEquals(8_000L, detector.snapshot(8_000L, SmartSleepDetector.EventType.SNAPSHOT).getStillElapsedMs());

        // Second sample within 1500ms confirms sustained motion -> resets!
        SmartSleepDetector.Snapshot reset = detector.onSensorSample(0.55f, 0.0f, 0.0f, true, 8_400L);
        assertNotNull(reset);
        assertEquals(SmartSleepDetector.EventType.MOTION_RESET, reset.getEvent());
        assertEquals(0L, reset.getStillElapsedMs());

        // Advance 10s, then strong pickup spike (>= 1.10) resets immediately in 1 sample.
        assertNull(detector.onSensorSample(0.01f, 0.01f, 0.01f, true, 18_400L));
        assertEquals(10_000L, detector.snapshot(18_400L, SmartSleepDetector.EventType.SNAPSHOT).getStillElapsedMs());

        SmartSleepDetector.Snapshot peakReset = detector.onSensorSample(1.30f, 0.0f, 0.0f, true, 18_600L);
        assertNotNull(peakReset);
        assertEquals(SmartSleepDetector.EventType.MOTION_RESET, peakReset.getEvent());
        assertEquals(0L, peakReset.getStillElapsedMs());
    }

    @Test
    public void rawAccelerometerRemovesGravityWithoutStartupFalsePositive() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                10_000L,
                SmartSleepDetector.Sensitivity.SENSITIVE,
                false,
                7_200_000L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, false, 0L);

        // Phone resting flat on table: ~9.81 m/s^2 on Z axis should NOT trigger motion.
        for (int i = 1; i <= 20; i++) {
            SmartSleepDetector.Snapshot ev = detector.onSensorSample(0.01f, -0.02f, 9.81f, false, i * 400L);
            assertNull("Stationary gravity sample " + i + " should not reset", ev);
        }

        // Stillness triggers at 10s.
        SmartSleepDetector.Snapshot trig = detector.onSensorSample(0.0f, 0.0f, 9.81f, false, 10_000L);
        assertNotNull(trig);
        assertEquals(SmartSleepDetector.EventType.SLEEP_TRIGGERED, trig.getEvent());

        // Picking up phone while fading out cancels trigger.
        SmartSleepDetector.Snapshot cancel = detector.onSensorSample(1.8f, 0.4f, 8.2f, false, 11_000L);
        assertNotNull(cancel);
        assertEquals(SmartSleepDetector.EventType.MOTION_RESET, cancel.getEvent());
        assertEquals(SmartSleepDetector.Phase.DETECTING_STILLNESS, cancel.getPhase());
    }

    @Test
    public void sensitivityTiersOrderThresholdsProperly() {
        assertTrue(
                SmartSleepDetector.Sensitivity.RELAXED.getSustainedThresholdMs2()
                        > SmartSleepDetector.Sensitivity.STANDARD.getSustainedThresholdMs2()
        );
        assertTrue(
                SmartSleepDetector.Sensitivity.STANDARD.getSustainedThresholdMs2()
                        > SmartSleepDetector.Sensitivity.SENSITIVE.getSustainedThresholdMs2()
        );
    }

    @Test
    public void maxDurationCapTriggersEvenWhenMotionResetsStillness() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                30_000L,
                SmartSleepDetector.Sensitivity.STANDARD,
                false,
                60_000L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, false, 0L);

        // Repeatedly reset stillness every 20s so stillness never reaches 30s.
        assertNotNull(detector.onSensorSample(2.0f, 0f, 0f, true, 20_000L));
        assertNotNull(detector.onSensorSample(2.0f, 0f, 0f, true, 40_000L));

        // At 60s total elapsed, maxDurationMs cap triggers!
        SmartSleepDetector.Snapshot cap = detector.onHeartbeat(60_000L);
        assertEquals(SmartSleepDetector.EventType.MAX_DURATION_TRIGGERED, cap.getEvent());
        assertEquals(SmartSleepDetector.Phase.TRIGGERED, cap.getPhase());
    }

    @Test
    public void updateConfigTogglesRequireScreenOffCleanly() {
        SmartSleepDetector.Config cfg = new SmartSleepDetector.Config(
                30_000L,
                SmartSleepDetector.Sensitivity.STANDARD,
                true,
                0L
        );
        SmartSleepDetector detector = new SmartSleepDetector(cfg, true, 1_000L);
        assertEquals(
                SmartSleepDetector.Phase.WAITING_SCREEN_OFF,
                detector.snapshot(1_000L, SmartSleepDetector.EventType.SNAPSHOT).getPhase()
        );

        // Disable requireScreenOff while screen is on -> immediately begins stillness counting.
        SmartSleepDetector.Snapshot updated = detector.updateConfig(
                new SmartSleepDetector.Config(30_000L, SmartSleepDetector.Sensitivity.RELAXED, false, 0L),
                5_000L
        );
        assertEquals(SmartSleepDetector.Phase.DETECTING_STILLNESS, updated.getPhase());
        assertEquals(0L, updated.getStillElapsedMs());
    }
}
