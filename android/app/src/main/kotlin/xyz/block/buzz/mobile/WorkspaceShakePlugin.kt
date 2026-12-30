package xyz.block.buzz.mobile

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.sqrt

/**
 * Stateful accelerometer shake detector requiring two acceleration spikes above
 * [gThreshold] within [windowMs], with a [cooldownMs] lockout after firing.
 */
internal class WorkspaceShakeDetector(
    private val gThreshold: Float = DEFAULT_G_THRESHOLD,
    private val minPeaks: Int = DEFAULT_MIN_PEAKS,
    private val windowMs: Long = DEFAULT_WINDOW_MS,
    private val cooldownMs: Long = DEFAULT_COOLDOWN_MS,
) {
    private var peakCount = 0
    private var windowStartMs = 0L
    private var lastTriggerMs = Long.MIN_VALUE

    fun onAcceleration(ax: Float, ay: Float, az: Float, timestampMs: Long): Boolean {
        val gx = ax / SensorManager.GRAVITY_EARTH
        val gy = ay / SensorManager.GRAVITY_EARTH
        val gz = az / SensorManager.GRAVITY_EARTH
        val gForce = sqrt((gx * gx + gy * gy + gz * gz).toDouble()).toFloat()
        if (gForce < gThreshold) return false

        if (lastTriggerMs != Long.MIN_VALUE && timestampMs - lastTriggerMs < cooldownMs) {
            return false
        }
        if (peakCount == 0 || timestampMs - windowStartMs > windowMs) {
            windowStartMs = timestampMs
            peakCount = 1
        } else {
            peakCount += 1
        }
        if (peakCount >= minPeaks) {
            peakCount = 0
            lastTriggerMs = timestampMs
            return true
        }
        return false
    }

    fun reset() {
        peakCount = 0
        windowStartMs = 0L
    }

    companion object {
        const val DEFAULT_G_THRESHOLD = 2.35f
        const val DEFAULT_MIN_PEAKS = 2
        const val DEFAULT_WINDOW_MS = 500L
        const val DEFAULT_COOLDOWN_MS = 1200L
    }
}

/**
 * Bridges Android accelerometer shake gestures to Flutter over
 * `buzz/workspace_shake`. The sensor listener is registered only while
 * shake-to-swap is enabled and the host Activity is resumed.
 */
internal class WorkspaceShakePlugin(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, SensorEventListener {
    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val detector = WorkspaceShakeDetector()

    private var enabled = false
    private var resumed = false
    private var registered = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setEnabled" -> {
                enabled = call.arguments as? Boolean ?: false
                syncRegistration()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onResume() {
        resumed = true
        syncRegistration()
    }

    fun onPause() {
        resumed = false
        syncRegistration()
    }

    fun dispose() {
        enabled = false
        resumed = false
        syncRegistration()
        channel.setMethodCallHandler(null)
    }

    private fun syncRegistration() {
        val shouldRegister = enabled && resumed && sensorManager != null && accelerometer != null
        if (shouldRegister == registered) return
        if (shouldRegister) {
            detector.reset()
            registered = sensorManager?.registerListener(
                this,
                accelerometer,
                SensorManager.SENSOR_DELAY_UI,
            ) == true
        } else {
            sensorManager?.unregisterListener(this)
            detector.reset()
            registered = false
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (event.sensor.type != Sensor.TYPE_ACCELEROMETER || event.values.size < 3) return
        val nowMs = SystemClock.elapsedRealtime()
        if (detector.onAcceleration(event.values[0], event.values[1], event.values[2], nowMs)) {
            channel.invokeMethod("onShake", null)
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    companion object {
        const val CHANNEL_NAME = "buzz/workspace_shake"
    }
}
