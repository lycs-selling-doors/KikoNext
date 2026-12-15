package com.meteor.kikoeruflutter

import kotlin.math.max
import kotlin.math.sqrt

/**
 * Pure-Kotlin stillness & screen-gated sleep detector for KikoNext Smart Sleep Auto-Pause.
 *
 * Uses monotonic elapsedRealtime milliseconds so countdowns remain accurate across
 * NTP adjustments and Android Doze scheduling delays.
 */
class SmartSleepDetector(
    config: Config,
    initialScreenOn: Boolean,
    nowMs: Long,
) {
    enum class Sensitivity(
        val wireName: String,
        val sustainedThresholdMs2: Float,
        val peakThresholdMs2: Float,
    ) {
        RELAXED("relaxed", sustainedThresholdMs2 = 0.85f, peakThresholdMs2 = 1.80f),
        STANDARD("standard", sustainedThresholdMs2 = 0.45f, peakThresholdMs2 = 1.10f),
        SENSITIVE("sensitive", sustainedThresholdMs2 = 0.22f, peakThresholdMs2 = 0.60f);

        companion object {
            fun fromWireName(value: String?): Sensitivity =
                entries.firstOrNull { it.wireName == value } ?: STANDARD
        }
    }

    enum class Phase(val wireName: String) {
        WAITING_SCREEN_OFF("waiting_screen_off"),
        DETECTING_STILLNESS("detecting_stillness"),
        TRIGGERED("triggered"),
    }

    enum class EventType(val wireName: String) {
        SNAPSHOT("snapshot"),
        PROGRESS("progress"),
        MOTION_RESET("motion_reset"),
        SCREEN_ON_RESET("screen_on_reset"),
        INTERACTION_RESET("interaction_reset"),
        SLEEP_TRIGGERED("sleep_triggered"),
        MAX_DURATION_TRIGGERED("max_duration_triggered"),
    }

    data class Config(
        val stillDurationMs: Long,
        val sensitivity: Sensitivity = Sensitivity.STANDARD,
        val requireScreenOff: Boolean = true,
        val maxDurationMs: Long = DEFAULT_MAX_DURATION_MS,
    ) {
        init {
            require(stillDurationMs > 0L) { "stillDurationMs must be positive" }
            require(maxDurationMs >= 0L) { "maxDurationMs must be non-negative" }
        }
    }

    data class Snapshot(
        val event: EventType,
        val phase: Phase,
        val stillElapsedMs: Long,
        val stillTargetMs: Long,
        val totalElapsedMs: Long,
        val maxDurationMs: Long,
        val isScreenOn: Boolean,
        val timestampMs: Long,
    ) {
        fun toMap(sensorType: String): Map<String, Any> = mapOf(
            "event" to event.wireName,
            "phase" to phase.wireName,
            "stillElapsedMs" to stillElapsedMs,
            "stillTargetMs" to stillTargetMs,
            "totalElapsedMs" to totalElapsedMs,
            "maxDurationMs" to maxDurationMs,
            "isScreenOn" to isScreenOn,
            "sensorType" to sensorType,
            "timestampMs" to timestampMs,
        )
    }

    companion object {
        const val DEFAULT_MAX_DURATION_MS: Long = 2L * 60L * 60L * 1000L
        private const val GRAVITY_ALPHA = 0.85f
        private const val MOTION_BURST_WINDOW_MS = 1_500L
    }

    var config: Config = config
        private set

    private var isScreenOn: Boolean = initialScreenOn
    private val armedAtMs: Long = nowMs
    private var stillSinceMs: Long? =
        if (config.requireScreenOff && initialScreenOn) null else nowMs
    private var triggered: Boolean = false
    private var triggerEvent: EventType? = null

    // Gravity low-pass filter state for raw TYPE_ACCELEROMETER fallback.
    private var gravityInitialized = false
    private var gx = 0f
    private var gy = 0f
    private var gz = 0f

    // Two-sample sustained motion burst tracking to avoid single-sample jitter resets.
    private var lastAboveThresholdMs: Long = Long.MIN_VALUE

    fun snapshot(nowMs: Long, event: EventType = EventType.SNAPSHOT): Snapshot {
        val totalElapsed = max(0L, nowMs - armedAtMs)
        val stillElapsed = when {
            triggered && triggerEvent == EventType.SLEEP_TRIGGERED -> config.stillDurationMs
            stillSinceMs == null -> 0L
            else -> max(0L, nowMs - stillSinceMs!!).coerceAtMost(config.stillDurationMs)
        }
        val phase = when {
            triggered -> Phase.TRIGGERED
            stillSinceMs == null -> Phase.WAITING_SCREEN_OFF
            else -> Phase.DETECTING_STILLNESS
        }
        return Snapshot(
            event = event,
            phase = phase,
            stillElapsedMs = stillElapsed,
            stillTargetMs = config.stillDurationMs,
            totalElapsedMs = totalElapsed,
            maxDurationMs = config.maxDurationMs,
            isScreenOn = isScreenOn,
            timestampMs = nowMs,
        )
    }

    fun updateConfig(newConfig: Config, nowMs: Long): Snapshot {
        val oldRequireScreenOff = config.requireScreenOff
        config = newConfig
        if (!triggered) {
            if (newConfig.requireScreenOff && isScreenOn) {
                stillSinceMs = null
                lastAboveThresholdMs = Long.MIN_VALUE
            } else if (oldRequireScreenOff && !newConfig.requireScreenOff && stillSinceMs == null) {
                stillSinceMs = nowMs
                lastAboveThresholdMs = Long.MIN_VALUE
            }
        }
        return evaluateOrSnapshot(nowMs, EventType.SNAPSHOT)
    }

    fun onScreenStateChanged(screenOn: Boolean, nowMs: Long): Snapshot {
        isScreenOn = screenOn
        if (screenOn) {
            if (config.requireScreenOff) {
                val hadProgressOrTrigger = triggered || stillSinceMs != null
                triggered = false
                triggerEvent = null
                stillSinceMs = null
                lastAboveThresholdMs = Long.MIN_VALUE
                return snapshot(
                    nowMs,
                    if (hadProgressOrTrigger) EventType.SCREEN_ON_RESET else EventType.SNAPSHOT,
                )
            }
            // Even when screen-off is not required, waking the screen during fade-out
            // lets the user cancel the impending pause naturally.
            if (triggered) {
                triggered = false
                triggerEvent = null
                stillSinceMs = nowMs
                lastAboveThresholdMs = Long.MIN_VALUE
                return snapshot(nowMs, EventType.SCREEN_ON_RESET)
            }
            return evaluateOrSnapshot(nowMs, EventType.SNAPSHOT)
        } else {
            // Screen turned off: start counting stillness if not already counting or triggered.
            if (!triggered && stillSinceMs == null) {
                stillSinceMs = nowMs
                lastAboveThresholdMs = Long.MIN_VALUE
            }
            return evaluateOrSnapshot(nowMs, EventType.PROGRESS)
        }
    }

    fun onUserUnlocked(nowMs: Long): Snapshot {
        val wasTriggered = triggered
        triggered = false
        triggerEvent = null
        lastAboveThresholdMs = Long.MIN_VALUE
        stillSinceMs = if (config.requireScreenOff && isScreenOn) null else nowMs
        return snapshot(
            nowMs,
            if (wasTriggered || !config.requireScreenOff) {
                EventType.SCREEN_ON_RESET
            } else {
                EventType.INTERACTION_RESET
            },
        )
    }

    fun onUserInteraction(nowMs: Long): Snapshot {
        triggered = false
        triggerEvent = null
        lastAboveThresholdMs = Long.MIN_VALUE
        stillSinceMs = if (config.requireScreenOff && isScreenOn) null else nowMs
        return snapshot(nowMs, EventType.INTERACTION_RESET)
    }

    /**
     * Feeds one 3-axis accelerometer sample.
     * Returns a Snapshot only when state meaningfully changes (motion reset or trigger),
     * or null when the device remains quietly still within the current phase.
     */
    fun onSensorSample(
        ax: Float,
        ay: Float,
        az: Float,
        isLinear: Boolean,
        nowMs: Long,
    ): Snapshot? {
        val linearMagnitude = computeLinearMagnitude(ax, ay, az, isLinear)

        // While waiting for screen-off, keep gravity baseline converged without resetting.
        if (!triggered && stillSinceMs == null) {
            return checkMaxDuration(nowMs)
        }

        if (isSignificantMotion(linearMagnitude, nowMs)) {
            val wasTriggered = triggered
            triggered = false
            triggerEvent = null
            lastAboveThresholdMs = Long.MIN_VALUE
            stillSinceMs = if (config.requireScreenOff && isScreenOn) null else nowMs
            // Resetting from fade-out or after meaningful stillness notifies Flutter.
            return if (wasTriggered || stillSinceMs != null) {
                snapshot(nowMs, EventType.MOTION_RESET)
            } else {
                null
            }
        }

        return checkDeadlines(nowMs)
    }

    /**
     * Periodic heartbeat called even if no sensor events arrived (e.g., phone completely still).
     */
    fun onHeartbeat(nowMs: Long): Snapshot {
        return evaluateOrSnapshot(nowMs, EventType.PROGRESS)
    }

    private fun evaluateOrSnapshot(nowMs: Long, fallbackEvent: EventType): Snapshot {
        return checkDeadlines(nowMs) ?: snapshot(nowMs, fallbackEvent)
    }

    private fun checkDeadlines(nowMs: Long): Snapshot? {
        if (triggered) {
            return null
        }
        val maxHit = checkMaxDuration(nowMs)
        if (maxHit != null) {
            return maxHit
        }
        val since = stillSinceMs ?: return null
        if (nowMs - since >= config.stillDurationMs) {
            triggered = true
            triggerEvent = EventType.SLEEP_TRIGGERED
            return snapshot(nowMs, EventType.SLEEP_TRIGGERED)
        }
        return null
    }

    private fun checkMaxDuration(nowMs: Long): Snapshot? {
        if (triggered || config.maxDurationMs <= 0L) {
            return null
        }
        if (nowMs - armedAtMs >= config.maxDurationMs) {
            triggered = true
            triggerEvent = EventType.MAX_DURATION_TRIGGERED
            return snapshot(nowMs, EventType.MAX_DURATION_TRIGGERED)
        }
        return null
    }

    private fun computeLinearMagnitude(
        ax: Float,
        ay: Float,
        az: Float,
        isLinear: Boolean,
    ): Float {
        if (isLinear) {
            return sqrt(ax * ax + ay * ay + az * az)
        }
        if (!gravityInitialized) {
            gx = ax
            gy = ay
            gz = az
            gravityInitialized = true
            return 0f
        }
        gx = GRAVITY_ALPHA * gx + (1f - GRAVITY_ALPHA) * ax
        gy = GRAVITY_ALPHA * gy + (1f - GRAVITY_ALPHA) * ay
        gz = GRAVITY_ALPHA * gz + (1f - GRAVITY_ALPHA) * az
        val lx = ax - gx
        val ly = ay - gy
        val lz = az - gz
        return sqrt(lx * lx + ly * ly + lz * lz)
    }

    private fun isSignificantMotion(magnitude: Float, nowMs: Long): Boolean {
        val sens = config.sensitivity
        if (magnitude >= sens.peakThresholdMs2) {
            return true
        }
        if (magnitude >= sens.sustainedThresholdMs2) {
            val prev = lastAboveThresholdMs
            lastAboveThresholdMs = nowMs
            if (prev != Long.MIN_VALUE && nowMs - prev <= MOTION_BURST_WINDOW_MS) {
                return true
            }
        }
        return false
    }
}
