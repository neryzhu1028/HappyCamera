package studio.aceskills.qushi.sensor

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.sqrt

enum class PitchHint(val message: String) {
    NEUTRAL(""),
    TILT_UP_FOR_LONG_LEGS("略微仰拍更显腿长"),
    IDEAL_LOW_ANGLE("仰拍黄金角")
}

data class LevelReading(
    val rollDegrees: Double = 0.0,
    val pitchDegrees: Double = 0.0,
    val isActive: Boolean = false,
    val isLevel: Boolean = true,
    val pitchHint: PitchHint = PitchHint.NEUTRAL
) {
    companion object {
        val IDLE = LevelReading()
    }
}

object LevelGeometry {
    /**
     * Evaluates horizon roll & low-angle long-legs pitch from Android Sensor.TYPE_GRAVITY (m/s^2).
     * In Android device coordinates (portrait upright):
     *   +X = right, +Y = up, +Z = out of screen toward user.
     * Gravity vector in upright portrait points along +Y (~+9.81 m/s^2) because Android reports
     * the reaction acceleration resisting gravity.
     * Tilting phone backward to shoot slightly upward (仰拍大长腿) gives negative Z component (gz < 0).
     */
    fun evaluate(
        gx: Double,
        gy: Double,
        gz: Double,
        wasLevel: Boolean,
        fullBodyPoseActive: Boolean
    ): LevelReading {
        val mag = sqrt(gx * gx + gy * gy + gz * gz)
        if (mag < 1e-3) return LevelReading.IDLE
        val nx = gx / mag
        val ny = gy / mag
        val nz = (gz / mag).coerceIn(-1.0, 1.0)

        // Hide horizon indicator when held flat (overhead food shot / straight sky shot)
        if (abs(nz) >= 0.82) {
            return LevelReading(
                rollDegrees = 0.0,
                pitchDegrees = asin(-nz) * 180.0 / PI,
                isActive = false,
                isLevel = true,
                pitchHint = PitchHint.NEUTRAL
            )
        }

        // In portrait upright: ny ~ +1, nx ~ 0 -> roll ~ 0 deg
        val rollDegrees = atan2(-nx, ny) * 180.0 / PI
        // Positive pitchDegrees = tilting back camera slightly upward (仰拍显腿长)
        val pitchDegrees = asin(-nz) * 180.0 / PI

        val isLevel = if (wasLevel) abs(rollDegrees) <= 2.6 else abs(rollDegrees) <= 1.2
        val pitchHint = if (fullBodyPoseActive) {
            when {
                pitchDegrees < -5.5 -> PitchHint.TILT_UP_FOR_LONG_LEGS
                pitchDegrees in 5.5..18.0 -> PitchHint.IDEAL_LOW_ANGLE
                else -> PitchHint.NEUTRAL
            }
        } else {
            PitchHint.NEUTRAL
        }

        return LevelReading(
            rollDegrees = rollDegrees,
            pitchDegrees = pitchDegrees,
            isActive = true,
            isLevel = isLevel,
            pitchHint = pitchHint
        )
    }
}

class MotionLevelMonitor(
    context: Context,
    private val onReading: (LevelReading, Boolean, Boolean) -> Unit
) : SensorEventListener {
    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val gravitySensor = sensorManager.getDefaultSensor(Sensor.TYPE_GRAVITY)
        ?: sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)

    private var active = false
    private var fullBodyPose = false
    private var hasSample = false
    private var sgx = 0.0
    private var sgy = 9.81
    private var sgz = 0.0
    private var lastReading = LevelReading.IDLE
    private var levelSinceMs: Long? = null
    private var hapticArmed = true

    fun configure(enabled: Boolean, fullBody: Boolean) {
        fullBodyPose = fullBody
        if (enabled && !active && gravitySensor != null) {
            active = true
            sensorManager.registerListener(this, gravitySensor, SensorManager.SENSOR_DELAY_UI)
        } else if (!enabled && active) {
            stop()
        }
    }

    fun stop() {
        if (active) {
            sensorManager.unregisterListener(this)
            active = false
        }
        hasSample = false
        levelSinceMs = null
        lastReading = LevelReading.IDLE
        onReading(LevelReading.IDLE, false, false)
    }

    override fun onSensorChanged(event: SensorEvent) {
        val x = event.values[0].toDouble()
        val y = event.values[1].toDouble()
        val z = event.values[2].toDouble()
        if (!hasSample) {
            sgx = x; sgy = y; sgz = z; hasSample = true
        } else {
            val alpha = 0.26
            sgx += (x - sgx) * alpha
            sgy += (y - sgy) * alpha
            sgz += (z - sgz) * alpha
        }
        val next = LevelGeometry.evaluate(sgx, sgy, sgz, lastReading.isLevel, fullBodyPose)
        val now = System.currentTimeMillis()
        var triggerHaptic = false
        var settled = false
        if (next.isActive && next.isLevel) {
            if (!lastReading.isLevel && hapticArmed) {
                hapticArmed = false
                triggerHaptic = true
            }
            if (levelSinceMs == null) levelSinceMs = now
            settled = (now - (levelSinceMs ?: now)) >= 1200L
        } else {
            if (abs(next.rollDegrees) >= 3.8) hapticArmed = true
            levelSinceMs = null
        }
        lastReading = next
        onReading(next, settled, triggerHaptic)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
