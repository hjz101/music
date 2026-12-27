package com.hjz101.music.hardware

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.time.DayOfWeek
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.math.sqrt

@Serializable
data class MusicAlarmConfig(
    val enabled: Boolean = false,
    val hour: Int = 7,
    val minute: Int = 30,
    val repeatDays: Set<Int> = setOf(1, 2, 3, 4, 5), // 1=Mon .. 7=Sun
    val fadeInSeconds: Int = 45,
    val targetVolume: Float = 0.8f,
    val sourceLabel: String = "收藏曲库随机播放"
) {
    fun formattedTime(): String = "%02d:%02d".format(hour.coerceIn(0, 23), minute.coerceIn(0, 59))

    fun fadeInVolumeAt(elapsedSeconds: Double): Float {
        if (fadeInSeconds <= 0) return targetVolume.coerceIn(0.05f, 1f)
        val fraction = (elapsedSeconds / fadeInSeconds.toDouble()).coerceIn(0.0, 1.0)
        // Smooth ease-in curve
        return (targetVolume.coerceIn(0.05f, 1f) * (fraction * fraction)).toFloat().coerceIn(0.02f, 1f)
    }

    fun nextTriggerEpochMillis(now: ZonedDateTime = ZonedDateTime.now(ZoneId.systemDefault())): Long? {
        if (!enabled) return null
        val safeHour = hour.coerceIn(0, 23)
        val safeMinute = minute.coerceIn(0, 59)
        for (dayOffset in 0..7) {
            val candidate = now.plusDays(dayOffset.toLong())
                .withHour(safeHour)
                .withMinute(safeMinute)
                .withSecond(0)
                .withNano(0)
            if (!candidate.isAfter(now)) continue
            val isoDay = candidate.dayOfWeek.value // 1=Mon..7=Sun
            if (repeatDays.isEmpty() || isoDay in repeatDays) {
                return candidate.toInstant().toEpochMilli()
            }
        }
        return null
    }
}

@Serializable
enum class SleepTimerMode(val displayName: String) {
    OFF("关闭"),
    MINUTES("倒计时（分钟）"),
    TRACK_COUNTDOWN("按曲目数停止")
}

data class SleepTimerState(
    val mode: SleepTimerMode = SleepTimerMode.OFF,
    val remainingSeconds: Int = 0,
    val remainingTracks: Int = 0,
    val shakeToExtendEnabled: Boolean = true,
    val shakeExtendMinutes: Int = 10,
    val fadeOutLastSeconds: Int = 15
)

/**
 * Persistent music alarm scheduler store (with gradual fade-in curve) + enhanced sleep timer
 * supporting track-countdown mode and accelerometer shake-to-extend.
 */
class MusicAlarmAndSleepService(
    storageDir: File,
    private val context: Context? = null
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val alarmFile = File(storageDir, "music_alarm_config.json")

    private val _alarm = MutableStateFlow(MusicAlarmConfig())
    val alarm: StateFlow<MusicAlarmConfig> = _alarm.asStateFlow()

    private val _sleep = MutableStateFlow(SleepTimerState())
    val sleep: StateFlow<SleepTimerState> = _sleep.asStateFlow()

    private var sensorManager: SensorManager? = null
    private var shakeListener: SensorEventListener? = null
    private var lastShakeAtMs = 0L

    var onSleepTimerExpired: () -> Unit = {}
    var onSleepTimerExtended: (Int) -> Unit = {}

    init {
        storageDir.mkdirs()
        if (alarmFile.exists()) {
            runCatching { _alarm.value = json.decodeFromString(alarmFile.readText()) }
        }
    }

    fun updateAlarm(updated: MusicAlarmConfig) {
        val clean = updated.copy(
            hour = updated.hour.coerceIn(0, 23),
            minute = updated.minute.coerceIn(0, 59),
            fadeInSeconds = updated.fadeInSeconds.coerceIn(5, 300),
            targetVolume = updated.targetVolume.coerceIn(0.1f, 1.0f)
        )
        _alarm.value = clean
        runCatching {
            val tmp = File(alarmFile.parentFile, "${alarmFile.name}.tmp")
            tmp.writeText(json.encodeToString(clean))
            if (!tmp.renameTo(alarmFile)) {
                alarmFile.writeText(tmp.readText())
                tmp.delete()
            }
        }
    }

    fun startMinuteTimer(minutes: Int) {
        val secs = (minutes.coerceIn(1, 240)) * 60
        _sleep.value = _sleep.value.copy(
            mode = SleepTimerMode.MINUTES,
            remainingSeconds = secs,
            remainingTracks = 0
        )
        if (_sleep.value.shakeToExtendEnabled) registerShakeDetector()
    }

    fun startTrackCountdown(trackCount: Int) {
        _sleep.value = _sleep.value.copy(
            mode = SleepTimerMode.TRACK_COUNTDOWN,
            remainingTracks = trackCount.coerceIn(1, 50),
            remainingSeconds = 0
        )
        if (_sleep.value.shakeToExtendEnabled) registerShakeDetector()
    }

    fun cancelSleepTimer() {
        _sleep.value = _sleep.value.copy(
            mode = SleepTimerMode.OFF,
            remainingSeconds = 0,
            remainingTracks = 0
        )
        unregisterShakeDetector()
    }

    fun setShakeToExtend(enabled: Boolean, extendMinutes: Int = _sleep.value.shakeExtendMinutes) {
        _sleep.value = _sleep.value.copy(
            shakeToExtendEnabled = enabled,
            shakeExtendMinutes = extendMinutes.coerceIn(5, 60)
        )
        if (enabled && _sleep.value.mode != SleepTimerMode.OFF) registerShakeDetector()
        else unregisterShakeDetector()
    }

    /** Call once per second while timer is active. Returns true when playback should stop. */
    fun tickSecond(): Boolean {
        val cur = _sleep.value
        if (cur.mode != SleepTimerMode.MINUTES) return false
        val next = (cur.remainingSeconds - 1).coerceAtLeast(0)
        if (next == 0) {
            cancelSleepTimer()
            onSleepTimerExpired()
            return true
        }
        _sleep.value = cur.copy(remainingSeconds = next)
        return false
    }

    /** Call whenever a track finishes playing. Returns true when countdown reaches 0 and playback should stop. */
    fun onTrackCompleted(): Boolean {
        val cur = _sleep.value
        if (cur.mode != SleepTimerMode.TRACK_COUNTDOWN) return false
        val next = (cur.remainingTracks - 1).coerceAtLeast(0)
        if (next == 0) {
            cancelSleepTimer()
            onSleepTimerExpired()
            return true
        }
        _sleep.value = cur.copy(remainingTracks = next)
        return false
    }

    /** Extends an active sleep timer (e.g. via shake gesture). */
    fun extendByShake(): Boolean {
        val cur = _sleep.value
        if (!cur.shakeToExtendEnabled || cur.mode == SleepTimerMode.OFF) return false
        when (cur.mode) {
            SleepTimerMode.MINUTES -> {
                val addSecs = cur.shakeExtendMinutes * 60
                _sleep.value = cur.copy(remainingSeconds = cur.remainingSeconds + addSecs)
                onSleepTimerExtended(cur.shakeExtendMinutes)
            }
            SleepTimerMode.TRACK_COUNTDOWN -> {
                _sleep.value = cur.copy(remainingTracks = cur.remainingTracks + 1)
                onSleepTimerExtended(1)
            }
            SleepTimerMode.OFF -> return false
        }
        return true
    }

    private fun registerShakeDetector() {
        val ctx = context ?: return
        if (shakeListener != null) return
        runCatching {
            val sm = ctx.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
            val accel = sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
            val listener = object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) {
                    val x = event.values[0] / SensorManager.GRAVITY_EARTH
                    val y = event.values[1] / SensorManager.GRAVITY_EARTH
                    val z = event.values[2] / SensorManager.GRAVITY_EARTH
                    val gForce = sqrt(x * x + y * y + z * z)
                    val now = System.currentTimeMillis()
                    if (gForce > 2.4f && now - lastShakeAtMs > 2500L) {
                        lastShakeAtMs = now
                        extendByShake()
                    }
                }
                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            }
            sensorManager = sm
            shakeListener = listener
            sm.registerListener(listener, accel, SensorManager.SENSOR_DELAY_UI)
        }
    }

    private fun unregisterShakeDetector() {
        val sm = sensorManager ?: return
        shakeListener?.let { runCatching { sm.unregisterListener(it) } }
        shakeListener = null
    }

    companion object {
        fun dayLabel(isoDay: Int): String = when (DayOfWeek.of(isoDay.coerceIn(1, 7))) {
            DayOfWeek.MONDAY -> "一"
            DayOfWeek.TUESDAY -> "二"
            DayOfWeek.WEDNESDAY -> "三"
            DayOfWeek.THURSDAY -> "四"
            DayOfWeek.FRIDAY -> "五"
            DayOfWeek.SATURDAY -> "六"
            DayOfWeek.SUNDAY -> "日"
        }
    }
}
