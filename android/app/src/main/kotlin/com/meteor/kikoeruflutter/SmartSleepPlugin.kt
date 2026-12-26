package com.meteor.kikoeruflutter

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Low-power Android sensor & screen-state bridge for KikoNext Smart Sleep Auto-Pause.
 *
 * - Prefers TYPE_LINEAR_ACCELERATION and falls back to TYPE_ACCELEROMETER.
 * - Uses SENSOR_DELAY_NORMAL with 5-second hardware FIFO batching.
 * - Zero runtime permissions required; completely unregisters listeners when inactive.
 */
class SmartSleepPlugin(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, SensorEventListener {

    companion object {
        const val METHOD_CHANNEL = "com.kikonext.app/smart_sleep"
        const val EVENT_CHANNEL = "com.kikonext.app/smart_sleep_events"
        private const val SENSOR_BATCH_LATENCY_US = 5_000_000
        private const val HEARTBEAT_INTERVAL_MS = 5_000L
        private const val MOTION_EMIT_THROTTLE_MS = 1_500L
    }

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val sensorManager =
        appContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val powerManager =
        appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var eventSink: EventChannel.EventSink? = null
    private var detector: SmartSleepDetector? = null
    private var activeSensor: Sensor? = null
    private var activeSensorIsLinear: Boolean = false
    private var sensorTypeLabel: String = "none"
    private var screenReceiverRegistered: Boolean = false
    private var lastMotionResetEmittedMs: Long = Long.MIN_VALUE
    private var disposed: Boolean = false

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val current = detector ?: return
            val nowMs = SystemClock.elapsedRealtime()
            when (intent?.action) {
                Intent.ACTION_SCREEN_ON -> {
                    emit(current.onScreenStateChanged(screenOn = true, nowMs = nowMs))
                }
                Intent.ACTION_SCREEN_OFF -> {
                    emit(current.onScreenStateChanged(screenOn = false, nowMs = nowMs))
                }
                Intent.ACTION_USER_PRESENT -> {
                    emit(current.onUserUnlocked(nowMs = nowMs))
                }
            }
        }
    }

    private val heartbeatRunnable = object : Runnable {
        override fun run() {
            val current = detector ?: return
            if (disposed) return
            val snapshot = current.onHeartbeat(SystemClock.elapsedRealtime())
            emit(snapshot)
            mainHandler.postDelayed(this, HEARTBEAT_INTERVAL_MS)
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    private fun resolveSensor(): Pair<Sensor, Boolean>? {
        val mgr = sensorManager ?: return null
        val linear = mgr.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION)
        if (linear != null) {
            return linear to true
        }
        val accel = mgr.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        if (accel != null) {
            return accel to false
        }
        return null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> {
                result.success(resolveSensor() != null)
            }
            "start" -> {
                val config = parseConfig(call)
                if (config == null) {
                    result.error("bad_args", "Invalid smart sleep configuration", null)
                    return
                }
                val started = startMonitoring(config)
                if (started == null) {
                    result.error("unsupported", "No accelerometer sensor available", null)
                } else {
                    result.success(started)
                }
            }
            "updateConfig" -> {
                val config = parseConfig(call)
                if (config == null) {
                    result.error("bad_args", "Invalid smart sleep configuration", null)
                    return
                }
                val current = detector
                if (current == null) {
                    result.success(null)
                } else {
                    val snapshot = current.updateConfig(config, SystemClock.elapsedRealtime())
                    emit(snapshot)
                    result.success(snapshot.toMap(sensorTypeLabel))
                }
            }
            "notifyUserInteraction" -> {
                val current = detector
                if (current != null) {
                    val snapshot = current.onUserInteraction(SystemClock.elapsedRealtime())
                    emit(snapshot)
                    result.success(snapshot.toMap(sensorTypeLabel))
                } else {
                    result.success(null)
                }
            }
            "getSnapshot" -> {
                val current = detector
                result.success(
                    current?.snapshot(SystemClock.elapsedRealtime())?.toMap(sensorTypeLabel),
                )
            }
            "stop" -> {
                stopMonitoring()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        val current = detector ?: return
        emit(current.snapshot(SystemClock.elapsedRealtime()))
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onSensorChanged(event: SensorEvent?) {
        val current = detector ?: return
        val values = event?.values ?: return
        if (values.size < 3) return
        val nowMs = SystemClock.elapsedRealtime()
        val snapshot = current.onSensorSample(
            ax = values[0],
            ay = values[1],
            az = values[2],
            isLinear = activeSensorIsLinear,
            nowMs = nowMs,
        ) ?: return

        if (snapshot.event == SmartSleepDetector.EventType.MOTION_RESET) {
            if (lastMotionResetEmittedMs != Long.MIN_VALUE &&
                nowMs - lastMotionResetEmittedMs < MOTION_EMIT_THROTTLE_MS
            ) {
                return
            }
            lastMotionResetEmittedMs = nowMs
        }
        emit(snapshot)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        // Not needed for threshold-based motion detection.
    }

    private fun parseConfig(call: MethodCall): SmartSleepDetector.Config? {
        val stillDurationMs = (call.argument<Number>("stillDurationMs")?.toLong()) ?: return null
        if (stillDurationMs <= 0L) return null
        val sensitivity = SmartSleepDetector.Sensitivity.fromWireName(
            call.argument<String>("sensitivity"),
        )
        val requireScreenOff = call.argument<Boolean>("requireScreenOff") ?: true
        val maxDurationMs =
            (call.argument<Number>("maxDurationMs")?.toLong())
                ?: SmartSleepDetector.DEFAULT_MAX_DURATION_MS
        if (maxDurationMs < 0L) return null
        return SmartSleepDetector.Config(
            stillDurationMs = stillDurationMs,
            sensitivity = sensitivity,
            requireScreenOff = requireScreenOff,
            maxDurationMs = maxDurationMs,
        )
    }

    private fun startMonitoring(config: SmartSleepDetector.Config): Map<String, Any>? {
        stopMonitoring()
        val resolved = resolveSensor() ?: return null
        val (sensor, isLinear) = resolved
        val mgr = sensorManager ?: return null

        val initialScreenOn = powerManager?.isInteractive ?: true
        val nowMs = SystemClock.elapsedRealtime()
        val newDetector = SmartSleepDetector(
            config = config,
            initialScreenOn = initialScreenOn,
            nowMs = nowMs,
        )

        val registered = mgr.registerListener(
            this,
            sensor,
            SensorManager.SENSOR_DELAY_NORMAL,
            SENSOR_BATCH_LATENCY_US,
            mainHandler,
        )
        if (!registered) {
            return null
        }

        activeSensor = sensor
        activeSensorIsLinear = isLinear
        sensorTypeLabel = if (isLinear) "linear_acceleration" else "accelerometer"
        detector = newDetector
        lastMotionResetEmittedMs = Long.MIN_VALUE

        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            appContext.registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            appContext.registerReceiver(screenReceiver, filter)
        }
        screenReceiverRegistered = true

        mainHandler.removeCallbacks(heartbeatRunnable)
        mainHandler.postDelayed(heartbeatRunnable, HEARTBEAT_INTERVAL_MS)

        val initial = newDetector.snapshot(nowMs)
        emit(initial)
        return initial.toMap(sensorTypeLabel)
    }

    private fun stopMonitoring() {
        mainHandler.removeCallbacks(heartbeatRunnable)
        if (activeSensor != null) {
            sensorManager?.unregisterListener(this)
            activeSensor = null
        }
        if (screenReceiverRegistered) {
            runCatching { appContext.unregisterReceiver(screenReceiver) }
            screenReceiverRegistered = false
        }
        detector = null
        sensorTypeLabel = "none"
        lastMotionResetEmittedMs = Long.MIN_VALUE
    }

    private fun emit(snapshot: SmartSleepDetector.Snapshot) {
        if (disposed) return
        if (snapshot.event == SmartSleepDetector.EventType.SLEEP_TRIGGERED ||
            snapshot.event == SmartSleepDetector.EventType.MAX_DURATION_TRIGGERED
        ) {
            // Never throttle a motion-reset cancellation after fade-out starts.
            lastMotionResetEmittedMs = Long.MIN_VALUE
        }
        val sink = eventSink ?: return
        val payload = snapshot.toMap(sensorTypeLabel)
        if (Looper.myLooper() == Looper.getMainLooper()) {
            sink.success(payload)
        } else {
            mainHandler.post {
                if (!disposed) {
                    eventSink?.success(payload)
                }
            }
        }
    }

    fun dispose() {
        disposed = true
        stopMonitoring()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
    }
}
