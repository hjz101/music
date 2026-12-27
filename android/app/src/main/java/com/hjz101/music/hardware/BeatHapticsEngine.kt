package com.hjz101.music.hardware

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.roundToInt

@Serializable
enum class BeatHapticStyle(val displayName: String, val durationMs: Long, val baseAmplitude: Int) {
    SUBTLE_PULSE("柔和律动", 22L, 90),
    BASS_KICK("重低音鼓点", 40L, 190),
    CRISP_TICK("清脆节拍", 14L, 140),
    CINEMATIC_SWELL("沉浸双振", 55L, 210)
}

@Serializable
data class BeatHapticsConfig(
    val enabled: Boolean = false,
    val style: BeatHapticStyle = BeatHapticStyle.BASS_KICK,
    val intensity: Float = 0.7f,
    val energyThreshold: Float = 0.62f,
    val minBeatIntervalMs: Long = 220L
)

/**
 * Beat-synced rhythmic haptic feedback engine backed by Android VibratorManager (API 31+)
 * / Vibrator (API 26-30) and `VibrationEffect`.
 */
class BeatHapticsEngine(
    private val context: Context? = null,
    storageDir: File? = null
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val configFile = storageDir?.let { File(it, "beat_haptics_config.json") }

    private val _config = MutableStateFlow(BeatHapticsConfig())
    val config: StateFlow<BeatHapticsConfig> = _config.asStateFlow()

    @Volatile
    private var lastPulseTimeMs: Long = 0L

    init {
        storageDir?.mkdirs()
        configFile?.takeIf { it.exists() }?.let { file ->
            runCatching { _config.value = json.decodeFromString(file.readText()) }
        }
    }

    fun updateConfig(updated: BeatHapticsConfig) {
        val clean = updated.copy(
            intensity = updated.intensity.coerceIn(0.1f, 1.0f),
            energyThreshold = updated.energyThreshold.coerceIn(0.2f, 0.95f),
            minBeatIntervalMs = updated.minBeatIntervalMs.coerceIn(120L, 1000L)
        )
        _config.value = clean
        configFile?.let { file ->
            runCatching { file.writeText(json.encodeToString(clean)) }
        }
    }

    /**
     * Evaluates an incoming normalized bass/beat energy sample in `[0f, 1f]` and triggers a haptic
     * pulse when enabled, above threshold, and past the refractory cooldown.
     * Returns `true` if a beat pulse was triggered.
     */
    fun onAudioEnergySample(
        normalizedEnergy: Float,
        nowMs: Long = System.currentTimeMillis()
    ): Boolean {
        val cfg = _config.value
        if (!cfg.enabled) return false
        if (normalizedEnergy < cfg.energyThreshold) return false
        if (nowMs - lastPulseTimeMs < cfg.minBeatIntervalMs) return false
        lastPulseTimeMs = nowMs

        val scaledAmplitude = computeAmplitude(cfg.style, cfg.intensity, normalizedEnergy)
        triggerHardwarePulse(cfg.style, scaledAmplitude)
        return true
    }

    fun previewPulse() {
        val cfg = _config.value
        val amp = computeAmplitude(cfg.style, cfg.intensity, 0.9f)
        triggerHardwarePulse(cfg.style, amp)
    }

    fun cancel() {
        runCatching { resolveVibrator()?.cancel() }
    }

    private fun triggerHardwarePulse(style: BeatHapticStyle, amplitude: Int) {
        val vibrator = resolveVibrator() ?: return
        if (!vibrator.hasVibrator()) return
        runCatching {
            val effect = when (style) {
                BeatHapticStyle.CINEMATIC_SWELL -> {
                    val soft = (amplitude * 0.55f).roundToInt().coerceIn(1, 255)
                    VibrationEffect.createWaveform(
                        longArrayOf(0L, 18L, 22L, 35L),
                        intArrayOf(0, soft, 0, amplitude),
                        -1
                    )
                }
                else -> VibrationEffect.createOneShot(style.durationMs, amplitude)
            }
            vibrator.vibrate(effect)
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveVibrator(): Vibrator? {
        val ctx = context ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            ctx.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    companion object {
        fun computeAmplitude(style: BeatHapticStyle, intensity: Float, energy: Float): Int {
            val raw = style.baseAmplitude * intensity.coerceIn(0.1f, 1.0f) * (0.7f + 0.3f * energy.coerceIn(0f, 1f))
            return raw.roundToInt().coerceIn(1, 255)
        }
    }
}
