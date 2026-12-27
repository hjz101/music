package com.hjz101.music.hardware

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.sin
import kotlin.random.Random

@Serializable
enum class AmbientLayer(val displayName: String, val subtitle: String) {
    RAIN("细雨滴答", "柔润粉噪雨幕"),
    FIREPLACE("壁炉柴火", "低频暖燃与爆裂火星"),
    FOREST_WIND("松林微风", "缓慢呼吸感林间风声"),
    OCEAN_WAVES("深夜海浪", "周期性潮汐拍岸"),
    VINYL_CRACKLE("黑胶底噪", "温暖唱针沙沙与偶发爆音")
}

data class AmbientMixerState(
    val isPlaying: Boolean = false,
    val masterVolume: Float = 0.7f,
    val layerVolumes: Map<AmbientLayer, Float> = mapOf(
        AmbientLayer.RAIN to 0.45f,
        AmbientLayer.FIREPLACE to 0.0f,
        AmbientLayer.FOREST_WIND to 0.0f,
        AmbientLayer.OCEAN_WAVES to 0.0f,
        AmbientLayer.VINYL_CRACKLE to 0.25f
    )
)

data class AmbientScenePreset(
    val name: String,
    val volumes: Map<AmbientLayer, Float>
)

/**
 * Pure-Kotlin 5-layer procedural PCM synthesizer powering `AmbientSoundMixer`
 * (deterministic/testable on JVM without requiring Android audio hardware).
 */
class AmbientPcmSynthesizer(private val sampleRate: Int = 22_050, seed: Long = 42L) {
    private val rng = Random(seed)
    private var sampleIndex = 0L

    // Pink / Brown filter states
    private var rainLp = 0.0
    private var fireLp = 0.0
    private var fireCrackleEnv = 0.0
    private var windLp = 0.0
    private var oceanLp = 0.0
    private var vinylHpPrev = 0.0
    private var vinylPopEnv = 0.0

    fun renderChunk(
        frameCount: Int,
        layerVolumes: Map<AmbientLayer, Float>,
        masterVolume: Float
    ): ShortArray {
        val out = ShortArray(frameCount)
        val master = masterVolume.coerceIn(0f, 1f).toDouble()
        val vRain = (layerVolumes[AmbientLayer.RAIN] ?: 0f).coerceIn(0f, 1f).toDouble()
        val vFire = (layerVolumes[AmbientLayer.FIREPLACE] ?: 0f).coerceIn(0f, 1f).toDouble()
        val vWind = (layerVolumes[AmbientLayer.FOREST_WIND] ?: 0f).coerceIn(0f, 1f).toDouble()
        val vOcean = (layerVolumes[AmbientLayer.OCEAN_WAVES] ?: 0f).coerceIn(0f, 1f).toDouble()
        val vVinyl = (layerVolumes[AmbientLayer.VINYL_CRACKLE] ?: 0f).coerceIn(0f, 1f).toDouble()

        val sr = sampleRate.toDouble()
        for (i in 0 until frameCount) {
            val t = sampleIndex / sr
            sampleIndex++
            var mix = 0.0

            if (vRain > 0.001) {
                val white = rng.nextDouble(-1.0, 1.0)
                rainLp = rainLp * 0.72 + white * 0.28
                val shimmer = 0.85 + 0.15 * sin(2.0 * PI * 0.17 * t)
                mix += rainLp * shimmer * vRain * 0.55
            }

            if (vFire > 0.001) {
                val white = rng.nextDouble(-1.0, 1.0)
                fireLp = fireLp * 0.94 + white * 0.06
                if (rng.nextDouble() < 0.0006) {
                    fireCrackleEnv = rng.nextDouble(0.45, 1.0)
                }
                val crackle = white * fireCrackleEnv
                fireCrackleEnv *= 0.96
                mix += (fireLp * 1.4 + crackle * 0.45) * vFire * 0.55
            }

            if (vWind > 0.001) {
                val white = rng.nextDouble(-1.0, 1.0)
                val lfo = 0.5 + 0.5 * sin(2.0 * PI * 0.11 * t)
                val alpha = 0.04 + 0.14 * lfo
                windLp += alpha * (white - windLp)
                mix += windLp * (0.45 + 0.55 * lfo) * vWind * 0.65
            }

            if (vOcean > 0.001) {
                val white = rng.nextDouble(-1.0, 1.0)
                oceanLp = oceanLp * 0.86 + white * 0.14
                val wave = 0.25 + 0.75 * (0.5 + 0.5 * sin(2.0 * PI * 0.125 * t))
                mix += oceanLp * wave * vOcean * 0.75
            }

            if (vVinyl > 0.001) {
                val white = rng.nextDouble(-1.0, 1.0)
                val hiss = white - vinylHpPrev * 0.85
                vinylHpPrev = white
                if (rng.nextDouble() < 0.00045) {
                    vinylPopEnv = rng.nextDouble(0.5, 1.0)
                }
                val pop = (if (rng.nextBoolean()) 1.0 else -1.0) * vinylPopEnv
                vinylPopEnv *= 0.82
                mix += (hiss * 0.08 + pop * 0.5) * vVinyl * 0.5
            }

            // Soft clip to avoid harsh digital clipping
            val scaled = (mix * master).coerceIn(-0.98, 0.98)
            out[i] = (scaled * Short.MAX_VALUE).toInt().toShort()
        }
        return out
    }
}

/**
 * 5-layer procedural PCM `AudioTrack` ambient noise mixer (Rain, Fireplace, Forest Wind, Ocean Waves, Vinyl Crackle).
 */
class AmbientSoundMixer {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val synthesizer = AmbientPcmSynthesizer(SAMPLE_RATE)
    private var playJob: Job? = null

    private val _state = MutableStateFlow(AmbientMixerState())
    val state: StateFlow<AmbientMixerState> = _state.asStateFlow()

    fun setLayerVolume(layer: AmbientLayer, volume: Float) {
        val clamped = volume.coerceIn(0f, 1f)
        _state.value = _state.value.copy(
            layerVolumes = _state.value.layerVolumes + (layer to clamped)
        )
    }

    fun setMasterVolume(volume: Float) {
        _state.value = _state.value.copy(masterVolume = volume.coerceIn(0f, 1f))
    }

    fun applyPreset(preset: AmbientScenePreset) {
        val merged = AmbientLayer.entries.associateWith { preset.volumes[it] ?: 0f }
        _state.value = _state.value.copy(layerVolumes = merged)
    }

    fun start() {
        if (_state.value.isPlaying) return
        _state.value = _state.value.copy(isPlaying = true)
        playJob = scope.launch {
            val minBuf = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(CHUNK_FRAMES * 2)

            val track = runCatching {
                AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setSampleRate(SAMPLE_RATE)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(minBuf * 2)
                    .build()
            }.getOrNull()

            if (track == null) {
                _state.value = _state.value.copy(isPlaying = false)
                return@launch
            }

            try {
                track.play()
                while (isActive && _state.value.isPlaying) {
                    val cur = _state.value
                    val pcm = synthesizer.renderChunk(CHUNK_FRAMES, cur.layerVolumes, cur.masterVolume)
                    track.write(pcm, 0, pcm.size)
                }
            } finally {
                runCatching { track.stop() }
                runCatching { track.release() }
            }
        }
    }

    fun stop() {
        _state.value = _state.value.copy(isPlaying = false)
        playJob?.cancel()
        playJob = null
    }

    companion object {
        const val SAMPLE_RATE = 22_050
        private const val CHUNK_FRAMES = 2048

        val PRESETS = listOf(
            AmbientScenePreset(
                name = "雨夜黑胶",
                volumes = mapOf(AmbientLayer.RAIN to 0.55f, AmbientLayer.VINYL_CRACKLE to 0.35f)
            ),
            AmbientScenePreset(
                name = "炉火冬夜",
                volumes = mapOf(AmbientLayer.FIREPLACE to 0.65f, AmbientLayer.RAIN to 0.25f)
            ),
            AmbientScenePreset(
                name = "海岸松风",
                volumes = mapOf(AmbientLayer.OCEAN_WAVES to 0.55f, AmbientLayer.FOREST_WIND to 0.40f)
            )
        )
    }
}
