package com.hjz101.music.dsp

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioManager
import android.media.Spatializer
import android.os.Build
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlin.math.PI

data class SpatializerCapabilities(
    val apiSupported: Boolean = false,
    val isAvailable: Boolean = false,
    val isEnabled: Boolean = false,
    val isHeadTrackerAvailable: Boolean = false,
    val immersiveLevelLabel: String = "系统不支持 Spatializer（需 Android 12L+）"
)

data class HeadTrackingUiState(
    val isTrackingActive: Boolean = false,
    val isSensorAvailable: Boolean = false,
    val isManualPreviewMode: Boolean = false,
    val liveYawDeg: Float = 0f,
    val livePitchDeg: Float = 0f,
    val spatializer: SpatializerCapabilities = SpatializerCapabilities(),
    val statusMessage: String = "未开启头部追踪"
)

/**
 * Android Spatializer API 32+ capability inspector + Rotation Vector / Gyroscope
 * head-tracking feed directly into [XinranAudioProcessor.updateHeadPose].
 */
class HeadTrackingSpatialService(
    private val context: Context?,
    private val audioProcessor: XinranAudioProcessor
) : SensorEventListener {

    private val sensorManager: SensorManager? =
        context?.getSystemService(Context.SENSOR_SERVICE) as? SensorManager

    private val _state = MutableStateFlow(
        HeadTrackingUiState(
            isSensorAvailable = resolvePreferredSensor() != null,
            spatializer = inspectSpatializerCapabilities()
        )
    )
    val state: StateFlow<HeadTrackingUiState> = _state.asStateFlow()

    private val rotationMatrix = FloatArray(9)
    private val orientationAngles = FloatArray(3)
    private var refYawRad: Float? = null
    private var refPitchRad: Float? = null
    private var lastRawYawRad: Float = 0f
    private var lastRawPitchRad: Float = 0f
    private var gyroYawAccumRad: Float = 0f
    private var gyroPitchAccumRad: Float = 0f
    private var lastGyroTimestampNs: Long = 0L
    private var activeSensor: Sensor? = null

    fun inspectSpatializerCapabilities(): SpatializerCapabilities {
        if (context == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) {
            return SpatializerCapabilities(
                apiSupported = false,
                immersiveLevelLabel = "当前系统 API ${Build.VERSION.SDK_INT}，启用软件双耳 ITD/ILD 空间引擎"
            )
        }
        val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return SpatializerCapabilities(apiSupported = true)
        val spatializer = runCatching { audioManager.spatializer }.getOrNull()
            ?: return SpatializerCapabilities(apiSupported = true)

        val level = runCatching { spatializer.immersiveAudioLevel }.getOrDefault(Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE)
        val available = runCatching { spatializer.isAvailable }.getOrDefault(false)
        val enabled = runCatching { spatializer.isEnabled }.getOrDefault(false)
        val headTracker = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            runCatching { spatializer.isHeadTrackerAvailable }.getOrDefault(false)
        } else {
            false
        }
        val label = when {
            level == Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_MULTICHANNEL -> "Android 硬件多声道 Spatializer 就绪"
            level > Spatializer.SPATIALIZER_IMMERSIVE_LEVEL_NONE -> "Android 空间音频硬件加速就绪"
            else -> "软件双耳 ITD/ILD 空间渲染"
        }
        return SpatializerCapabilities(
            apiSupported = true,
            isAvailable = available,
            isEnabled = enabled,
            isHeadTrackerAvailable = headTracker,
            immersiveLevelLabel = label
        )
    }

    fun startTracking() {
        val caps = inspectSpatializerCapabilities()
        val sensor = resolvePreferredSensor()
        audioProcessor.updateConfig { it.copy(headTrackingEnabled = true) }

        if (sensor == null || sensorManager == null) {
            _state.value = HeadTrackingUiState(
                isTrackingActive = true,
                isSensorAvailable = false,
                isManualPreviewMode = true,
                liveYawDeg = _state.value.liveYawDeg,
                livePitchDeg = _state.value.livePitchDeg,
                spatializer = caps,
                statusMessage = "未检测到姿态传感器，已切换为手动声场转向预览"
            )
            return
        }

        stopSensorOnly()
        refYawRad = null
        refPitchRad = null
        gyroYawAccumRad = 0f
        gyroPitchAccumRad = 0f
        lastGyroTimestampNs = 0L
        activeSensor = sensor

        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_GAME)
        _state.value = HeadTrackingUiState(
            isTrackingActive = true,
            isSensorAvailable = true,
            isManualPreviewMode = false,
            liveYawDeg = 0f,
            livePitchDeg = 0f,
            spatializer = caps,
            statusMessage = "已连接 ${sensor.name} 实时双耳追踪"
        )
    }

    fun stopTracking() {
        stopSensorOnly()
        audioProcessor.updateHeadPose(0f, 0f)
        audioProcessor.updateConfig { it.copy(headTrackingEnabled = false) }
        _state.value = _state.value.copy(
            isTrackingActive = false,
            isManualPreviewMode = false,
            liveYawDeg = 0f,
            livePitchDeg = 0f,
            spatializer = inspectSpatializerCapabilities(),
            statusMessage = "头部追踪已关闭"
        )
    }

    fun recenter() {
        refYawRad = lastRawYawRad
        refPitchRad = lastRawPitchRad
        gyroYawAccumRad = 0f
        gyroPitchAccumRad = 0f
        audioProcessor.updateHeadPose(0f, 0f)
        _state.value = _state.value.copy(liveYawDeg = 0f, livePitchDeg = 0f)
    }

    /**
     * Allows manual yaw/pitch slider preview (and deterministic unit testing) without hardware sensors.
     */
    fun setManualPose(yawDeg: Float, pitchDeg: Float) {
        val clampedYaw = yawDeg.coerceIn(-180f, 180f)
        val clampedPitch = pitchDeg.coerceIn(-90f, 90f)
        val yawRad = (clampedYaw * PI / 180.0).toFloat()
        val pitchRad = (clampedPitch * PI / 180.0).toFloat()
        audioProcessor.updateHeadPose(yawRad, pitchRad)
        _state.value = _state.value.copy(
            isManualPreviewMode = true,
            liveYawDeg = clampedYaw,
            livePitchDeg = clampedPitch,
            statusMessage = "手动预览 · 偏航 ${clampedYaw.toInt()}° · 俯仰 ${clampedPitch.toInt()}°"
        )
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null || _state.value.isManualPreviewMode) return
        when (event.sensor.type) {
            Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_GAME_ROTATION_VECTOR -> {
                SensorManager.getRotationMatrixFromVector(rotationMatrix, event.values)
                SensorManager.getOrientation(rotationMatrix, orientationAngles)
                val rawYaw = orientationAngles[0]
                val rawPitch = orientationAngles[1]
                lastRawYawRad = rawYaw
                lastRawPitchRad = rawPitch
                if (refYawRad == null || refPitchRad == null) {
                    refYawRad = rawYaw
                    refPitchRad = rawPitch
                }
                val relYaw = HeadTrackingBinauralPanner.wrapRadians(rawYaw - (refYawRad ?: 0f))
                val relPitch = (rawPitch - (refPitchRad ?: 0f)).coerceIn((-PI * 0.5).toFloat(), (PI * 0.5).toFloat())
                applyPoseRad(relYaw, relPitch)
            }
            Sensor.TYPE_GYROSCOPE -> {
                val ts = event.timestamp
                if (lastGyroTimestampNs != 0L) {
                    val dt = ((ts - lastGyroTimestampNs) * 1e-9f).coerceIn(0f, 0.2f)
                    // High-pass gentle drift decay toward center
                    gyroYawAccumRad = HeadTrackingBinauralPanner.wrapRadians((gyroYawAccumRad + event.values[2] * dt) * 0.998f)
                    gyroPitchAccumRad = ((gyroPitchAccumRad + event.values[0] * dt) * 0.998f)
                        .coerceIn((-PI * 0.5).toFloat(), (PI * 0.5).toFloat())
                    lastRawYawRad = gyroYawAccumRad
                    lastRawPitchRad = gyroPitchAccumRad
                    applyPoseRad(gyroYawAccumRad, gyroPitchAccumRad)
                }
                lastGyroTimestampNs = ts
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    private fun applyPoseRad(yawRad: Float, pitchRad: Float) {
        audioProcessor.updateHeadPose(yawRad, pitchRad)
        val yawDeg = (yawRad * 180.0 / PI).toFloat()
        val pitchDeg = (pitchRad * 180.0 / PI).toFloat()
        _state.value = _state.value.copy(
            liveYawDeg = yawDeg,
            livePitchDeg = pitchDeg
        )
    }

    private fun resolvePreferredSensor(): Sensor? {
        val mgr = sensorManager ?: return null
        return mgr.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: mgr.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: mgr.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
    }

    private fun stopSensorOnly() {
        if (activeSensor != null) {
            runCatching { sensorManager?.unregisterListener(this) }
            activeSensor = null
        }
    }
}
