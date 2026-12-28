package com.hjz101.music.dsp

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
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
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tanh

// ==================== DSP Configuration Models ====================

@Serializable
enum class ParametricFilterType(val displayName: String) {
    PEAKING("峰值滤波"),
    LOW_SHELF("低频搁架"),
    HIGH_SHELF("高频搁架")
}

@Serializable
data class ParametricEqBand(
    val frequencyHz: Double,
    val q: Double = 1.41,
    val gainDb: Double = 0.0,
    val filterType: ParametricFilterType = ParametricFilterType.PEAKING,
    val enabled: Boolean = true
) {
    fun clamped(): ParametricEqBand = copy(
        frequencyHz = frequencyHz.coerceIn(20.0, 20_000.0),
        q = q.coerceIn(0.25, 12.0),
        gainDb = gainDb.coerceIn(-15.0, 15.0)
    )
}

@Serializable
enum class ParametricEqPreset(
    val displayName: String,
    val gainsDb: List<Double>
) {
    FLAT("平直原声", listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),
    POP("流行", listOf(-1.5, -0.5, 1.5, 3.0, 4.0, 3.5, 2.0, 1.0, -0.5, -1.0)),
    ROCK("摇滚", listOf(4.5, 3.5, 2.5, 0.5, -1.5, -1.0, 1.5, 3.0, 4.0, 4.5)),
    CLASSICAL("古典", listOf(3.5, 2.5, 1.5, 0.5, -1.0, -0.5, 1.0, 2.0, 3.0, 3.5)),
    VOCAL("清澈人声", listOf(-2.5, -1.5, 0.0, 1.5, 3.5, 4.5, 3.5, 2.0, 0.5, 0.0)),
    BASS_BOOST("深潜低音", listOf(6.5, 5.5, 4.0, 2.0, 0.5, 0.0, 0.0, 0.0, 0.0, 0.0)),
    ELECTRONIC("电子律动", listOf(5.5, 4.0, 2.0, 0.5, 0.0, 0.5, 2.0, 3.0, 4.5, 5.0)),
    CUSTOM("自定义", listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0));

    companion object {
        val ISO_10_FREQUENCIES_HZ = listOf(31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)
        val ISO_10_LABELS = listOf("31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k")

        fun defaultBands(preset: ParametricEqPreset = FLAT): List<ParametricEqBand> =
            ISO_10_FREQUENCIES_HZ.mapIndexed { idx, freq ->
                ParametricEqBand(
                    frequencyHz = freq,
                    q = 1.41,
                    gainDb = preset.gainsDb.getOrElse(idx) { 0.0 },
                    filterType = when (idx) {
                        0 -> ParametricFilterType.LOW_SHELF
                        9 -> ParametricFilterType.HIGH_SHELF
                        else -> ParametricFilterType.PEAKING
                    }
                )
            }
    }
}

@Serializable
enum class HeadphoneAutoEqProfile(
    val displayName: String,
    val compensationDb: List<Double>
) {
    NONE("关闭 AutoEQ", listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),
    AIRPODS_PRO_2("AirPods Pro 2", listOf(0.8, 0.4, -0.8, -1.2, 0.3, 0.8, -0.5, 1.4, 2.0, 1.5)),
    SONY_WH1000XM5("Sony WH-1000XM5", listOf(-2.5, -3.2, -3.5, -2.0, 0.8, 1.5, 2.5, 1.8, 1.0, 1.2)),
    SONY_WF1000XM5("Sony WF-1000XM5", listOf(-1.5, -1.2, -1.5, -0.8, 0.4, 0.8, 1.8, 2.5, 1.2, 0.8)),
    SENNHEISER_HD650("Sennheiser HD 650", listOf(5.5, 3.2, 0.5, -1.4, -0.8, -0.3, 0.5, 1.0, 1.2, 1.8)),
    SENNHEISER_IE600("Sennheiser IE 600", listOf(-0.5, -0.8, -0.4, 0.4, 0.6, 0.2, -0.8, -1.2, -2.0, 0.5)),
    MOONDROP_BLESSING_3("Moondrop Blessing 3", listOf(2.4, 1.6, 0.6, 0.2, 0.0, -0.2, -0.6, -0.8, 0.6, 1.2)),
    BOSE_QC_ULTRA("Bose QC Ultra", listOf(-1.8, -2.2, -1.8, -0.8, 0.6, 1.0, 1.6, 1.2, -1.0, 0.8))
}

@Serializable
enum class CrossfeedPreset(
    val displayName: String,
    val subtitle: String,
    val cutoffHz: Double,
    val feedDb: Double,
    val delayMicros: Double
) {
    OFF("关闭", "直通立体声", 0.0, 0.0, 0.0),
    CMOY("Chu Moy", "700Hz · 6.0dB · 260µs", 700.0, 6.0, 260.0),
    MEIER("Meier", "650Hz · 9.5dB · 300µs", 650.0, 9.5, 300.0),
    JAN("Jan Bauer", "700Hz · 4.5dB · 220µs", 700.0, 4.5, 220.0),
    NATURAL("自然声场", "750Hz · 7.5dB · 280µs", 750.0, 7.5, 280.0);

    val isActive: Boolean get() = this != OFF
}

@Serializable
enum class BuiltInIrPreset(
    val displayName: String,
    val subtitle: String,
    val durationSec: Double
) {
    OFF("关闭", "直通无卷积", 0.0),
    CONCERT_HALL("金色音乐厅", "宽广鞋盒厅堂混响 · 1.2s", 1.2),
    JAZZ_CLUB("爵士俱乐部", "亲密木质近场声场 · 0.42s", 0.42),
    WARM_STUDIO("暖声录音棚", "模拟胆机与监听控制室 · 0.18s", 0.18),
    CATHEDRAL("宏伟教堂", "深邃穹顶扩散残响 · 1.8s", 1.8),
    CUSTOM_WAV("自定义 WAV IR", "外部脉冲响应文件", 0.0);

    companion object {
        val builtInSpaces = listOf(CONCERT_HALL, JAZZ_CLUB, WARM_STUDIO, CATHEDRAL)
    }
}

@Serializable
data class DspConfig(
    val enabled: Boolean = true,
    val eqEnabled: Boolean = false,
    val eqPreset: ParametricEqPreset = ParametricEqPreset.FLAT,
    val bands: List<ParametricEqBand> = ParametricEqPreset.defaultBands(),
    val autoEqProfile: HeadphoneAutoEqProfile = HeadphoneAutoEqProfile.NONE,
    val crossfeedPreset: CrossfeedPreset = CrossfeedPreset.OFF,
    val channelBalance: Float = 0f, // -1f (full left) .. +1f (full right)
    val monoDownmix: Boolean = false,
    val preampDb: Float = 0f, // -12f..+12f
    val replayGainDb: Float = 0f, // -18f..+18f
    val softLimiterEnabled: Boolean = true,
    val silenceTrimmerEnabled: Boolean = false,
    val silenceThresholdDb: Float = -50f,
    val silenceHoldMs: Int = 350,
    val silenceAttenuationDb: Float = -24f,
    val convolverPreset: BuiltInIrPreset = BuiltInIrPreset.OFF,
    val convolverWetMix: Float = 0.28f, // 0f..1f
    val customIrPath: String? = null,
    val headTrackingEnabled: Boolean = false,
    val headTrackingStrength: Float = 1.0f // 0f..1f
) {
    val isBypassed: Boolean
        get() = !enabled || (
            !eqEnabled &&
                autoEqProfile == HeadphoneAutoEqProfile.NONE &&
                !crossfeedPreset.isActive &&
                abs(channelBalance) < 0.005f &&
                !monoDownmix &&
                abs(preampDb) < 0.05f &&
                abs(replayGainDb) < 0.05f &&
                !silenceTrimmerEnabled &&
                convolverPreset == BuiltInIrPreset.OFF &&
                !headTrackingEnabled
            )
}

data class AudioTelemetry(
    val rmsLeft: Float = 0f,
    val rmsRight: Float = 0f,
    val peakLeft: Float = 0f,
    val peakRight: Float = 0f,
    val momentaryLufs: Float = -70f,
    val bandLevels: List<Float> = List(10) { 0f },
    val isSilenceDetected: Boolean = false,
    val timestampMs: Long = 0L
)

// ==================== RBJ Biquad Filter ====================

class RbjBiquadFilter(
    var b0: Double = 1.0,
    var b1: Double = 0.0,
    var b2: Double = 0.0,
    var a1: Double = 0.0,
    var a2: Double = 0.0
) {
    private var z1: Double = 0.0
    private var z2: Double = 0.0

    fun reset() {
        z1 = 0.0
        z2 = 0.0
    }

    fun process(input: Float): Float {
        val x = input.toDouble()
        val y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return if (y.isFinite()) y.toFloat() else 0f
    }

    fun magnitudeDb(freqHz: Double, sampleRate: Double): Double {
        if (sampleRate <= 0.0 || freqHz <= 0.0) return 0.0
        val w = 2.0 * PI * freqHz / sampleRate
        val cosW = cos(w)
        val sinW = sin(w)
        val cos2W = cos(2.0 * w)
        val sin2W = sin(2.0 * w)

        val numRe = b0 + b1 * cosW + b2 * cos2W
        val numIm = -(b1 * sinW + b2 * sin2W)
        val denRe = 1.0 + a1 * cosW + a2 * cos2W
        val denIm = -(a1 * sinW + a2 * sin2W)

        val numSq = numRe * numRe + numIm * numIm
        val denSq = (denRe * denRe + denIm * denIm).coerceAtLeast(1e-24)
        return 10.0 * log10((numSq / denSq).coerceAtLeast(1e-12))
    }

    companion object {
        fun design(band: ParametricEqBand, sampleRate: Double): RbjBiquadFilter {
            val safeSr = sampleRate.coerceAtLeast(8_000.0)
            val clamped = band.clamped()
            if (!clamped.enabled || abs(clamped.gainDb) < 0.01) {
                return RbjBiquadFilter()
            }
            val fc = clamped.frequencyHz.coerceIn(20.0, safeSr * 0.45)
            val a = 10.0.pow(clamped.gainDb / 40.0)
            val w0 = 2.0 * PI * fc / safeSr
            val cosW0 = cos(w0)
            val sinW0 = sin(w0)
            val alpha = sinW0 / (2.0 * clamped.q)

            val b0: Double
            val b1: Double
            val b2: Double
            val a0: Double
            val a1: Double
            val a2: Double

            when (clamped.filterType) {
                ParametricFilterType.PEAKING -> {
                    b0 = 1.0 + alpha * a
                    b1 = -2.0 * cosW0
                    b2 = 1.0 - alpha * a
                    a0 = 1.0 + alpha / a
                    a1 = -2.0 * cosW0
                    a2 = 1.0 - alpha / a
                }
                ParametricFilterType.LOW_SHELF -> {
                    val sqrtA2Alpha = 2.0 * sqrt(a) * alpha
                    b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + sqrtA2Alpha)
                    b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)
                    b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - sqrtA2Alpha)
                    a0 = (a + 1.0) + (a - 1.0) * cosW0 + sqrtA2Alpha
                    a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0)
                    a2 = (a + 1.0) + (a - 1.0) * cosW0 - sqrtA2Alpha
                }
                ParametricFilterType.HIGH_SHELF -> {
                    val sqrtA2Alpha = 2.0 * sqrt(a) * alpha
                    b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + sqrtA2Alpha)
                    b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)
                    b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - sqrtA2Alpha)
                    a0 = (a + 1.0) - (a - 1.0) * cosW0 + sqrtA2Alpha
                    a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0)
                    a2 = (a + 1.0) - (a - 1.0) * cosW0 - sqrtA2Alpha
                }
            }

            val invA0 = 1.0 / a0
            return RbjBiquadFilter(
                b0 = b0 * invA0,
                b1 = b1 * invA0,
                b2 = b2 * invA0,
                a1 = a1 * invA0,
                a2 = a2 * invA0
            )
        }
    }
}

// ==================== Bauer / bs2b Crossfeed ====================

internal class BauerCrossfeedEngine(sampleRate: Double, preset: CrossfeedPreset) {
    private val active = preset.isActive
    private val lpAlpha: Float
    private val directGain: Float
    private val crossGain: Float
    private val delaySamples: Int
    private val delayMask: Int
    private val delayBufL: FloatArray
    private val delayBufR: FloatArray
    private var writePos = 0
    private var lpStateL = 0f
    private var lpStateR = 0f

    init {
        if (active) {
            val sr = sampleRate.coerceAtLeast(8_000.0)
            lpAlpha = (1.0 - exp(-2.0 * PI * preset.cutoffHz / sr)).toFloat().coerceIn(0.001f, 0.999f)
            val feedLinear = 10.0.pow(-preset.feedDb / 20.0).toFloat()
            val norm = 1f / (1f + feedLinear)
            directGain = norm
            crossGain = feedLinear * norm
            delaySamples = max(1, (preset.delayMicros * 1e-6 * sr).roundToInt())
            var cap = 16
            while (cap <= delaySamples + 2) cap = cap shl 1
            delayMask = cap - 1
            delayBufL = FloatArray(cap)
            delayBufR = FloatArray(cap)
        } else {
            lpAlpha = 0f
            directGain = 1f
            crossGain = 0f
            delaySamples = 0
            delayMask = 0
            delayBufL = FloatArray(0)
            delayBufR = FloatArray(0)
        }
    }

    fun reset() {
        lpStateL = 0f
        lpStateR = 0f
        writePos = 0
        delayBufL.fill(0f)
        delayBufR.fill(0f)
    }

    fun processInPlace(left: FloatArray, right: FloatArray, frameCount: Int) {
        if (!active) return
        for (i in 0 until frameCount) {
            val inL = left[i]
            val inR = right[i]
            delayBufL[writePos] = inL
            delayBufR[writePos] = inR
            val readPos = (writePos - delaySamples) and delayMask
            val delayedL = delayBufL[readPos]
            val delayedR = delayBufR[readPos]
            writePos = (writePos + 1) and delayMask

            lpStateL += lpAlpha * (delayedL - lpStateL)
            lpStateR += lpAlpha * (delayedR - lpStateR)

            left[i] = inL * directGain + lpStateR * crossGain
            right[i] = inR * directGain + lpStateL * crossGain
        }
    }
}

// ==================== Stereo Impulse Response & Partitioned FFT Convolver ====================

data class StereoImpulseResponse(
    val left: FloatArray,
    val right: FloatArray,
    val sampleRate: Int,
    val name: String
) {
    val frameCount: Int get() = min(left.size, right.size)
    val durationSec: Double get() = if (sampleRate > 0) frameCount.toDouble() / sampleRate else 0.0

    fun envelopePreview(bins: Int = 48): List<Float> {
        val count = frameCount
        val targetBins = max(8, bins)
        if (count <= 0) return List(targetBins) { 0f }
        val result = FloatArray(targetBins)
        var maxVal = 0f
        for (b in 0 until targetBins) {
            val start = (b * count) / targetBins
            val end = max(start + 1, ((b + 1) * count) / targetBins).coerceAtMost(count)
            var peak = 0f
            for (i in start until end) {
                val m = 0.5f * (abs(left[i]) + abs(right[i]))
                if (m > peak) peak = m
            }
            val shaped = peak.toDouble().pow(0.45).toFloat()
            result[b] = shaped
            if (shaped > maxVal) maxVal = shaped
        }
        if (maxVal > 1e-6f) {
            for (i in result.indices) result[i] /= maxVal
        }
        return result.toList()
    }

    companion object {
        fun identity(sampleRate: Int = 48_000, name: String = "直通"): StereoImpulseResponse =
            StereoImpulseResponse(floatArrayOf(1f), floatArrayOf(1f), sampleRate, name)

        fun normalizeEnergy(left: FloatArray, right: FloatArray) {
            val n = min(left.size, right.size)
            if (n <= 0) return
            var sumSq = 0.0
            var peak = 0f
            for (i in 0 until n) {
                val l = if (left[i].isFinite()) left[i] else 0f
                val r = if (right[i].isFinite()) right[i] else 0f
                left[i] = l
                right[i] = r
                sumSq += (l * l + r * r) * 0.5
                peak = max(peak, max(abs(l), abs(r)))
            }
            if (sumSq < 1e-12) {
                left[0] = 1f
                right[0] = 1f
                return
            }
            var scale = (1.0 / sqrt(sumSq)).toFloat()
            if (peak * scale > 1.0f && peak > 0f) {
                scale = 1.0f / peak
            }
            for (i in 0 until n) {
                left[i] *= scale
                right[i] *= scale
            }
        }
    }
}

object BuiltInIrSynthesizer {
    private class SplitMix64(private var state: Long) {
        fun nextSignedFloat(): Float {
            state += -0x61c8864680b583ebL
            var z = state
            z = (z xor (z ushr 30)) * -0x40a7b892e31b1a47L
            z = (z xor (z ushr 27)) * -0x6b2fb644ecceee15L
            z = z xor (z ushr 31)
            val unit = ((z ushr 40).toDouble() / (1L shl 24).toDouble()).toFloat()
            return unit * 2f - 1f
        }
    }

    fun synthesize(preset: BuiltInIrPreset, sampleRate: Int): StereoImpulseResponse {
        val sr = sampleRate.coerceIn(8_000, 192_000)
        return when (preset) {
            BuiltInIrPreset.OFF, BuiltInIrPreset.CUSTOM_WAV -> StereoImpulseResponse.identity(sr, preset.displayName)
            BuiltInIrPreset.CONCERT_HALL -> synthesizeConcertHall(sr)
            BuiltInIrPreset.JAZZ_CLUB -> synthesizeJazzClub(sr)
            BuiltInIrPreset.WARM_STUDIO -> synthesizeWarmStudio(sr)
            BuiltInIrPreset.CATHEDRAL -> synthesizeCathedral(sr)
        }
    }

    private fun synthesizeConcertHall(sr: Int): StereoImpulseResponse {
        val count = max(512, (1.2 * sr).roundToInt())
        val l = FloatArray(count)
        val r = FloatArray(count)
        val rngL = SplitMix64(0x1101C0CE874AL)
        val rngR = SplitMix64(0x1102C0CE874AL)
        l[0] = 0.85f
        r[0] = 0.85f
        val early = listOf(
            Triple(14.5, 0.30f, 0.17f),
            Triple(18.4, 0.18f, 0.32f),
            Triple(25.1, -0.22f, 0.20f),
            Triple(32.0, 0.20f, -0.23f),
            Triple(42.5, 0.16f, 0.15f),
            Triple(56.0, -0.13f, 0.12f)
        )
        for ((ms, gL, gR) in early) {
            val idx = (ms * 0.001 * sr).roundToInt()
            if (idx in 1 until count) {
                l[idx] += gL
                r[idx] += gR
            }
        }
        val preDelay = (0.020 * sr).roundToInt()
        val lpAlpha = (1.0 - exp(-2.0 * PI * 3_800.0 / sr)).toFloat()
        var lpL = 0f
        var lpR = 0f
        for (i in preDelay until count) {
            val t = (i - preDelay).toDouble() / sr
            val attack = min(1.0, t / 0.03).toFloat()
            val env = exp(-6.91 * t / 1.15).toFloat() * attack
            val nL = rngL.nextSignedFloat()
            val nR = rngR.nextSignedFloat()
            val shared = 0.22f * (nL + nR)
            lpL += lpAlpha * (nL * 0.78f + shared - lpL)
            lpR += lpAlpha * (nR * 0.78f + shared - lpR)
            l[i] += lpL * env * 0.11f
            r[i] += lpR * env * 0.11f
        }
        StereoImpulseResponse.normalizeEnergy(l, r)
        return StereoImpulseResponse(l, r, sr, BuiltInIrPreset.CONCERT_HALL.displayName)
    }

    private fun synthesizeJazzClub(sr: Int): StereoImpulseResponse {
        val count = max(512, (0.42 * sr).roundToInt())
        val l = FloatArray(count)
        val r = FloatArray(count)
        val rngL = SplitMix64(0x2201B1A1800AL)
        val rngR = SplitMix64(0x2202B1A1800AL)
        l[0] = 0.92f
        r[0] = 0.92f
        val early = listOf(
            Triple(4.2, 0.25f, 0.15f),
            Triple(7.1, 0.16f, 0.26f),
            Triple(11.6, -0.17f, 0.14f),
            Triple(17.2, 0.13f, -0.15f),
            Triple(23.5, -0.09f, -0.08f)
        )
        for ((ms, gL, gR) in early) {
            val idx = (ms * 0.001 * sr).roundToInt()
            if (idx in 1 until count) {
                l[idx] += gL
                r[idx] += gR
            }
        }
        val woodModeW = 2.0 * PI * 145.0 / sr
        val lpAlpha = (1.0 - exp(-2.0 * PI * 3_100.0 / sr)).toFloat()
        var lpL = 0f
        var lpR = 0f
        for (i in 1 until count) {
            val t = i.toDouble() / sr
            val env = exp(-6.91 * t / 0.40).toFloat()
            val wood = (0.032 * exp(-t / 0.045) * sin(woodModeW * i)).toFloat()
            lpL += lpAlpha * (rngL.nextSignedFloat() * env - lpL)
            lpR += lpAlpha * (rngR.nextSignedFloat() * env - lpR)
            l[i] += lpL * 0.095f + wood
            r[i] += lpR * 0.095f + wood * 0.95f
        }
        StereoImpulseResponse.normalizeEnergy(l, r)
        return StereoImpulseResponse(l, r, sr, BuiltInIrPreset.JAZZ_CLUB.displayName)
    }

    private fun synthesizeWarmStudio(sr: Int): StereoImpulseResponse {
        val count = max(256, (0.18 * sr).roundToInt())
        val l = FloatArray(count)
        val r = FloatArray(count)
        val rngL = SplitMix64(0x3301570D1000L)
        val rngR = SplitMix64(0x3302570D1000L)
        l[0] = 1.0f
        r[0] = 1.0f
        val early = listOf(
            Triple(3.2, 0.12f, 0.08f),
            Triple(5.0, 0.08f, 0.12f),
            Triple(8.4, -0.06f, 0.05f),
            Triple(12.2, 0.045f, -0.05f)
        )
        for ((ms, gL, gR) in early) {
            val idx = (ms * 0.001 * sr).roundToInt()
            if (idx in 1 until count) {
                l[idx] += gL
                r[idx] += gR
            }
        }
        val lpAlpha = (1.0 - exp(-2.0 * PI * 6_800.0 / sr)).toFloat()
        var lpL = 0f
        var lpR = 0f
        val preDelay = (0.006 * sr).roundToInt()
        for (i in preDelay until count) {
            val t = (i - preDelay).toDouble() / sr
            val env = exp(-6.91 * t / 0.16).toFloat()
            lpL += lpAlpha * (rngL.nextSignedFloat() * env - lpL)
            lpR += lpAlpha * (rngR.nextSignedFloat() * env - lpR)
            l[i] += lpL * 0.05f
            r[i] += lpR * 0.05f
        }
        StereoImpulseResponse.normalizeEnergy(l, r)
        return StereoImpulseResponse(l, r, sr, BuiltInIrPreset.WARM_STUDIO.displayName)
    }

    private fun synthesizeCathedral(sr: Int): StereoImpulseResponse {
        val count = max(1024, (1.8 * sr).roundToInt())
        val l = FloatArray(count)
        val r = FloatArray(count)
        val rngL = SplitMix64(0x4401CA74ED8AL)
        val rngR = SplitMix64(0x4402CA74ED8AL)
        l[0] = 0.78f
        r[0] = 0.78f
        val early = listOf(
            Triple(22.0, 0.28f, 0.18f),
            Triple(31.0, 0.17f, 0.29f),
            Triple(48.0, -0.21f, 0.22f),
            Triple(67.0, 0.19f, -0.20f),
            Triple(89.0, -0.15f, -0.16f)
        )
        for ((ms, gL, gR) in early) {
            val idx = (ms * 0.001 * sr).roundToInt()
            if (idx in 1 until count) {
                l[idx] += gL
                r[idx] += gR
            }
        }
        val preDelay = (0.032 * sr).roundToInt()
        val lpLowAlpha = (1.0 - exp(-2.0 * PI * 1_400.0 / sr)).toFloat()
        val lpHighAlpha = (1.0 - exp(-2.0 * PI * 4_400.0 / sr)).toFloat()
        var lowL = 0f
        var lowR = 0f
        var hiL = 0f
        var hiR = 0f
        for (i in preDelay until count) {
            val t = (i - preDelay).toDouble() / sr
            val attack = min(1.0, t / 0.06).toFloat()
            val envLow = exp(-6.91 * t / 1.80).toFloat() * attack
            val envHi = exp(-6.91 * t / 0.95).toFloat() * attack
            val nL = rngL.nextSignedFloat()
            val nR = rngR.nextSignedFloat()
            lowL += lpLowAlpha * (nL - lowL)
            lowR += lpLowAlpha * (nR - lowR)
            hiL += lpHighAlpha * (nL - hiL)
            hiR += lpHighAlpha * (nR - hiR)
            l[i] += lowL * envLow * 0.12f + (hiL - lowL) * envHi * 0.06f
            r[i] += lowR * envLow * 0.12f + (hiR - lowR) * envHi * 0.06f
        }
        StereoImpulseResponse.normalizeEnergy(l, r)
        return StereoImpulseResponse(l, r, sr, BuiltInIrPreset.CATHEDRAL.displayName)
    }
}

object WavIrLoader {
    fun loadFromFile(file: File, targetSampleRate: Int? = null): StereoImpulseResponse {
        require(file.exists() && file.isFile) { "IR WAV 文件不存在：${file.path}" }
        return loadFromBytes(file.readBytes(), name = file.nameWithoutExtension, targetSampleRate = targetSampleRate)
    }

    fun loadFromBytes(
        bytes: ByteArray,
        name: String = "Custom IR",
        targetSampleRate: Int? = null,
        maxDurationSec: Double = 3.0
    ): StereoImpulseResponse {
        require(bytes.size >= 44) { "WAV 文件头长度不足" }
        val buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val riff = String(bytes, 0, 4, Charsets.US_ASCII)
        val wave = String(bytes, 8, 4, Charsets.US_ASCII)
        require(riff == "RIFF" && wave == "WAVE") { "仅支持标准 RIFF/WAVE 格式脉冲响应" }

        var audioFormat = 1
        var channels = 1
        var sampleRate = 48_000
        var bitsPerSample = 16
        var dataOffset = -1
        var dataSize = 0

        var pos = 12
        while (pos + 8 <= bytes.size) {
            val id = String(bytes, pos, 4, Charsets.US_ASCII)
            val size = buf.getInt(pos + 4)
            val chunkStart = pos + 8
            if (size < 0 || chunkStart + size > bytes.size) break
            when (id) {
                "fmt " -> if (size >= 16) {
                    audioFormat = buf.getShort(chunkStart).toInt() and 0xFFFF
                    channels = buf.getShort(chunkStart + 2).toInt() and 0xFFFF
                    sampleRate = buf.getInt(chunkStart + 4)
                    bitsPerSample = buf.getShort(chunkStart + 14).toInt() and 0xFFFF
                }
                "data" -> {
                    dataOffset = chunkStart
                    dataSize = size
                    break
                }
            }
            pos = chunkStart + size + (size and 1)
        }
        require(dataOffset >= 0 && dataSize > 0) { "WAV 文件缺少有效 data 块" }
        require(channels in 1..2) { "仅支持单声道或立体声 IR WAV（当前：$channels 声道）" }
        require(sampleRate in 8_000..192_000) { "不支持的 IR 采样率：$sampleRate" }

        val bytesPerSample = bitsPerSample / 8
        require(bytesPerSample in listOf(2, 3, 4)) { "不支持的 IR 位深：$bitsPerSample bit" }
        val frameStride = channels * bytesPerSample
        val maxFrames = (sampleRate * maxDurationSec).roundToInt().coerceAtLeast(1)
        val totalFrames = min(dataSize / frameStride, maxFrames)
        require(totalFrames > 0) { "IR WAV 无有效采样帧" }

        val left = FloatArray(totalFrames)
        val right = FloatArray(totalFrames)

        fun readSample(offset: Int): Float = when {
            audioFormat == 3 && bitsPerSample == 32 -> buf.getFloat(offset)
            bitsPerSample == 16 -> buf.getShort(offset).toFloat() / 32768f
            bitsPerSample == 24 -> {
                val b0 = bytes[offset].toInt() and 0xFF
                val b1 = bytes[offset + 1].toInt() and 0xFF
                val b2 = bytes[offset + 2].toInt()
                val raw = (b2 shl 16) or (b1 shl 8) or b0
                raw.toFloat() / 8388608f
            }
            bitsPerSample == 32 -> buf.getInt(offset).toFloat() / 2147483648f
            else -> 0f
        }

        for (i in 0 until totalFrames) {
            val base = dataOffset + i * frameStride
            val l = readSample(base)
            val r = if (channels == 2) readSample(base + bytesPerSample) else l
            left[i] = l
            right[i] = r
        }

        val finalSr = targetSampleRate ?: sampleRate
        val (outL, outR) = if (finalSr != sampleRate) {
            resampleLinear(left, sampleRate, finalSr) to resampleLinear(right, sampleRate, finalSr)
        } else {
            left to right
        }

        StereoImpulseResponse.normalizeEnergy(outL, outR)
        return StereoImpulseResponse(outL, outR, finalSr, name)
    }

    private fun resampleLinear(src: FloatArray, fromSr: Int, toSr: Int): FloatArray {
        val ratio = fromSr.toDouble() / toSr.toDouble()
        val dstLen = max(1, (src.size / ratio).roundToInt())
        val dst = FloatArray(dstLen)
        for (i in 0 until dstLen) {
            val pos = i * ratio
            val idx = pos.toInt().coerceIn(0, src.lastIndex)
            val next = (idx + 1).coerceAtMost(src.lastIndex)
            val frac = (pos - idx).toFloat()
            dst[i] = src[idx] * (1f - frac) + src[next] * frac
        }
        return dst
    }
}

/**
 * Pure-Kotlin Radix-2 Cooley-Tukey FFT utility used by the partitioned IR convolver and STFT stems separator.
 */
object Radix2Fft {
    fun fftInPlace(real: FloatArray, imag: FloatArray, inverse: Boolean = false) {
        val n = real.size
        require(n > 0 && (n and (n - 1)) == 0) { "FFT size must be a power of 2" }
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while ((j and bit) != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                val tr = real[i]; real[i] = real[j]; real[j] = tr
                val ti = imag[i]; imag[i] = imag[j]; imag[j] = ti
            }
        }
        val sign = if (inverse) 1.0 else -1.0
        var len = 2
        while (len <= n) {
            val ang = sign * 2.0 * PI / len
            val wLenRe = cos(ang).toFloat()
            val wLenIm = sin(ang).toFloat()
            var i = 0
            while (i < n) {
                var wRe = 1f
                var wIm = 0f
                val half = len shr 1
                for (k in 0 until half) {
                    val uRe = real[i + k]
                    val uIm = imag[i + k]
                    val vRe = real[i + k + half] * wRe - imag[i + k + half] * wIm
                    val vIm = real[i + k + half] * wIm + imag[i + k + half] * wRe
                    real[i + k] = uRe + vRe
                    imag[i + k] = uIm + vIm
                    real[i + k + half] = uRe - vRe
                    imag[i + k + half] = uIm - vIm
                    val nextWRe = wRe * wLenRe - wIm * wLenIm
                    wIm = wRe * wLenIm + wIm * wLenRe
                    wRe = nextWRe
                }
                i += len
            }
            len = len shl 1
        }
        if (inverse) {
            val invN = 1f / n.toFloat()
            for (i in 0 until n) {
                real[i] *= invN
                imag[i] *= invN
            }
        }
    }
}

/**
 * Uniform partitioned overlap-save stereo FFT convolver (with direct-FIR fast path for short IRs).
 */
class StereoPartitionedConvolver(
    ir: StereoImpulseResponse,
    blockSize: Int = 512
) {
    private val irL = ir.left
    private val irR = ir.right
    private val irLen = ir.frameCount
    private val useDirect = irLen <= 64

    // Direct FIR state
    private val histL = if (useDirect) FloatArray(max(1, irLen)) else FloatArray(0)
    private val histR = if (useDirect) FloatArray(max(1, irLen)) else FloatArray(0)
    private var histPos = 0

    // Uniform partitioned FFT overlap-save state (blockSize = B, fftSize = 2*B)
    private val b = blockSize
    private val fftSize = blockSize * 2
    private val numPartitions = if (useDirect) 0 else ((irLen + b - 1) / b).coerceAtLeast(1)
    private val irSpecReL: Array<FloatArray>
    private val irSpecImL: Array<FloatArray>
    private val irSpecReR: Array<FloatArray>
    private val irSpecImR: Array<FloatArray>
    private val fdlReL: Array<FloatArray>
    private val fdlImL: Array<FloatArray>
    private val fdlReR: Array<FloatArray>
    private val fdlImR: Array<FloatArray>
    private var fdlHead = 0

    private val inOverlapL = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private val inOverlapR = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private val outBlockL = if (useDirect) FloatArray(0) else FloatArray(b)
    private val outBlockR = if (useDirect) FloatArray(0) else FloatArray(b)
    private val workRe = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private val workIm = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private val accRe = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private val accIm = if (useDirect) FloatArray(0) else FloatArray(fftSize)
    private var blockFill = 0

    init {
        if (useDirect) {
            irSpecReL = emptyArray(); irSpecImL = emptyArray()
            irSpecReR = emptyArray(); irSpecImR = emptyArray()
            fdlReL = emptyArray(); fdlImL = emptyArray()
            fdlReR = emptyArray(); fdlImR = emptyArray()
        } else {
            irSpecReL = Array(numPartitions) { FloatArray(fftSize) }
            irSpecImL = Array(numPartitions) { FloatArray(fftSize) }
            irSpecReR = Array(numPartitions) { FloatArray(fftSize) }
            irSpecImR = Array(numPartitions) { FloatArray(fftSize) }
            fdlReL = Array(numPartitions) { FloatArray(fftSize) }
            fdlImL = Array(numPartitions) { FloatArray(fftSize) }
            fdlReR = Array(numPartitions) { FloatArray(fftSize) }
            fdlImR = Array(numPartitions) { FloatArray(fftSize) }

            for (p in 0 until numPartitions) {
                val start = p * b
                val end = min(start + b, irLen)
                for (k in start until end) {
                    irSpecReL[p][k - start] = irL[k]
                    irSpecReR[p][k - start] = irR[k]
                }
                Radix2Fft.fftInPlace(irSpecReL[p], irSpecImL[p], inverse = false)
                Radix2Fft.fftInPlace(irSpecReR[p], irSpecImR[p], inverse = false)
            }
        }
    }

    fun reset() {
        histPos = 0
        histL.fill(0f)
        histR.fill(0f)
        fdlHead = 0
        blockFill = 0
        inOverlapL.fill(0f)
        inOverlapR.fill(0f)
        outBlockL.fill(0f)
        outBlockR.fill(0f)
        for (p in 0 until numPartitions) {
            fdlReL[p].fill(0f); fdlImL[p].fill(0f)
            fdlReR[p].fill(0f); fdlImR[p].fill(0f)
        }
    }

    fun processInPlace(left: FloatArray, right: FloatArray, frameCount: Int, wetMix: Float) {
        val wet = wetMix.coerceIn(0f, 1f)
        val dry = 1f - wet
        if (wet <= 0.0001f || irLen == 0) return

        if (useDirect) {
            for (i in 0 until frameCount) {
                val xL = left[i]
                val xR = right[i]
                histL[histPos] = xL
                histR[histPos] = xR
                var yL = 0f
                var yR = 0f
                var idx = histPos
                for (k in 0 until irLen) {
                    yL += histL[idx] * irL[k]
                    yR += histR[idx] * irR[k]
                    idx = if (idx == 0) irLen - 1 else idx - 1
                }
                histPos = (histPos + 1) % irLen
                left[i] = xL * dry + yL * wet
                right[i] = xR * dry + yR * wet
            }
            return
        }

        for (i in 0 until frameCount) {
            val dryL = left[i]
            val dryR = right[i]
            inOverlapL[b + blockFill] = dryL
            inOverlapR[b + blockFill] = dryR
            val convL = outBlockL[blockFill]
            val convR = outBlockR[blockFill]
            left[i] = dryL * dry + convL * wet
            right[i] = dryR * dry + convR * wet
            blockFill++
            if (blockFill == b) {
                processPartitionBlock()
                System.arraycopy(inOverlapL, b, inOverlapL, 0, b)
                System.arraycopy(inOverlapR, b, inOverlapR, 0, b)
                blockFill = 0
            }
        }
    }

    private fun processPartitionBlock() {
        // Left channel FFT into FDL slot
        System.arraycopy(inOverlapL, 0, fdlReL[fdlHead], 0, fftSize)
        fdlImL[fdlHead].fill(0f)
        Radix2Fft.fftInPlace(fdlReL[fdlHead], fdlImL[fdlHead], inverse = false)

        // Right channel FFT into FDL slot
        System.arraycopy(inOverlapR, 0, fdlReR[fdlHead], 0, fftSize)
        fdlImR[fdlHead].fill(0f)
        Radix2Fft.fftInPlace(fdlReR[fdlHead], fdlImR[fdlHead], inverse = false)

        // Multiply-accumulate Left
        accRe.fill(0f)
        accIm.fill(0f)
        for (p in 0 until numPartitions) {
            val slot = (fdlHead - p + numPartitions) % numPartitions
            val xRe = fdlReL[slot]; val xIm = fdlImL[slot]
            val hRe = irSpecReL[p]; val hIm = irSpecImL[p]
            for (k in 0 until fftSize) {
                accRe[k] += xRe[k] * hRe[k] - xIm[k] * hIm[k]
                accIm[k] += xRe[k] * hIm[k] + xIm[k] * hRe[k]
            }
        }
        Radix2Fft.fftInPlace(accRe, accIm, inverse = true)
        System.arraycopy(accRe, b, outBlockL, 0, b)

        // Multiply-accumulate Right
        accRe.fill(0f)
        accIm.fill(0f)
        for (p in 0 until numPartitions) {
            val slot = (fdlHead - p + numPartitions) % numPartitions
            val xRe = fdlReR[slot]; val xIm = fdlImR[slot]
            val hRe = irSpecReR[p]; val hIm = irSpecImR[p]
            for (k in 0 until fftSize) {
                accRe[k] += xRe[k] * hRe[k] - xIm[k] * hIm[k]
                accIm[k] += xRe[k] * hIm[k] + xIm[k] * hRe[k]
            }
        }
        Radix2Fft.fftInPlace(accRe, accIm, inverse = true)
        System.arraycopy(accRe, b, outBlockR, 0, b)

        fdlHead = (fdlHead + 1) % numPartitions
    }
}

// ==================== Binaural Head-Tracking ITD / ILD Panner ====================

internal class HeadTrackingBinauralPanner(sampleRate: Double) {
    private val sr = sampleRate.coerceAtLeast(8_000.0)
    // Max Woodworth ITD ~ 0.66 ms -> ~128 samples even at 192 kHz; 256 power-of-2 ring buffer is safe.
    private val mask = 255
    private val ringL = FloatArray(256)
    private val ringR = FloatArray(256)
    private var writePos = 0
    private var smoothYaw = 0f
    private var smoothPitch = 0f
    private var pinnaLpL = 0f
    private var pinnaLpR = 0f

    fun reset() {
        ringL.fill(0f)
        ringR.fill(0f)
        writePos = 0
        smoothYaw = 0f
        smoothPitch = 0f
        pinnaLpL = 0f
        pinnaLpR = 0f
    }

    fun processInPlace(
        left: FloatArray,
        right: FloatArray,
        frameCount: Int,
        targetYawRad: Float,
        targetPitchRad: Float,
        strength: Float
    ) {
        val depth = strength.coerceIn(0f, 1f)
        if (depth <= 0.001f) return
        val clampedYaw = wrapRadians(targetYawRad) * depth
        val clampedPitch = targetPitchRad.coerceIn((-PI * 0.5).toFloat(), (PI * 0.5).toFloat()) * depth
        val coeff = (1.0 - exp(-2.0 * PI * 25.0 / sr)).toFloat()
        val pinnaAlpha = (1.0 - exp(-2.0 * PI * 4_500.0 / sr)).toFloat()
        // Head radius 0.0875 m, speed of sound 343 m/s -> base ITD factor ~0.255 ms
        val headFactorSamples = (0.000255 * sr).toFloat()

        for (i in 0 until frameCount) {
            smoothYaw += coeff * (clampedYaw - smoothYaw)
            smoothPitch += coeff * (clampedPitch - smoothPitch)

            val inL = left[i]
            val inR = right[i]
            ringL[writePos] = inL
            ringR[writePos] = inR

            // Turning head right (positive yaw) shifts virtual frontal soundstage to the left ear.
            val sinYaw = sin(smoothYaw.toDouble()).toFloat()
            val itdSamples = (headFactorSamples * (sinYaw + smoothYaw.coerceIn(-1.2f, 1.2f) * 0.65f))
                .coerceIn(-48f, 48f)
            val delayL = if (itdSamples < 0f) -itdSamples else 0f
            val delayR = if (itdSamples > 0f) itdSamples else 0f

            val dL = readInterpolated(ringL, writePos - delayL)
            val dR = readInterpolated(ringR, writePos - delayR)
            writePos = (writePos + 1) and mask

            // Interaural Level Difference (ILD): head shadow up to ~4.5 dB on contralateral ear
            val ildDb = sinYaw * 4.5f
            val gainL = 10.0.pow((ildDb * 0.5 / 20.0)).toFloat().coerceIn(0.45f, 1.35f)
            val gainR = 10.0.pow((-ildDb * 0.5 / 20.0)).toFloat().coerceIn(0.45f, 1.35f)

            // Mild rear/pitch pinna warmth coloration
            val rearAmount = ((1f - cos(smoothYaw.toDouble()).toFloat()) * 0.35f + abs(smoothPitch) * 0.15f)
                .coerceIn(0f, 0.55f)
            pinnaLpL += pinnaAlpha * (dL - pinnaLpL)
            pinnaLpR += pinnaAlpha * (dR - pinnaLpR)

            val outL = (dL * (1f - rearAmount) + pinnaLpL * rearAmount) * gainL
            val outR = (dR * (1f - rearAmount) + pinnaLpR * rearAmount) * gainR
            left[i] = outL
            right[i] = outR
        }
    }

    private fun readInterpolated(ring: FloatArray, exactIndex: Float): Float {
        val base = kotlin.math.floor(exactIndex.toDouble()).toInt()
        val frac = exactIndex - base
        val idx0 = base and mask
        val idx1 = (base + 1) and mask
        return ring[idx0] * (1f - frac) + ring[idx1] * frac
    }

    companion object {
        fun wrapRadians(rad: Float): Float {
            var r = rad
            val twoPi = (2.0 * PI).toFloat()
            while (r > PI) r -= twoPi
            while (r < -PI) r += twoPi
            return r
        }
    }
}

// ==================== ExoPlayer BaseAudioProcessor Pipeline ====================

/**
 * Unified Pro Audio DSP pipeline for Media3 ExoPlayer (`BaseAudioProcessor`).
 * Supports 16-bit PCM and 32-bit Float PCM, exposing thread-safe `DspConfig` StateFlow
 * and real-time RMS / 10-band spectrum telemetry for visualizers.
 */
@OptIn(UnstableApi::class)
class XinranAudioProcessor(
    initialConfig: DspConfig = DspConfig()
) : BaseAudioProcessor() {

    private val _config = MutableStateFlow(initialConfig)
    val config: StateFlow<DspConfig> = _config.asStateFlow()

    private val _telemetry = MutableStateFlow(AudioTelemetry())
    val telemetry: StateFlow<AudioTelemetry> = _telemetry.asStateFlow()

    private val configRef = AtomicReference(initialConfig)
    private val dirtyFilters = AtomicBoolean(true)

    @Volatile
    private var liveYawRad: Float = 0f

    @Volatile
    private var livePitchRad: Float = 0f

    private val customIrRef = AtomicReference<StereoImpulseResponse?>(null)
    private val convolverRef = AtomicReference<StereoPartitionedConvolver?>(null)
    private val convolverScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val convolverGeneration = AtomicLong(0L)
    private val convolverBuildJob = AtomicReference<Job?>(null)
    private val convolverLock = Any()

    private class ConvolverKey(
        val preset: BuiltInIrPreset,
        val customIrPath: String?,
        val customIr: StereoImpulseResponse?,
        val sampleRate: Int
    ) {
        fun matches(other: ConvolverKey?): Boolean {
            if (other == null) return false
            return preset == other.preset &&
                customIrPath == other.customIrPath &&
                customIr === other.customIr &&
                sampleRate == other.sampleRate
        }
    }

    private var activeConvolverKey: ConvolverKey? = null

    @Volatile
    private var activeSampleRate: Int = 48_000
    private var activeChannelCount: Int = 2
    private var activeEncoding: Int = C.ENCODING_PCM_16BIT

    private var eqFiltersL: Array<RbjBiquadFilter> = emptyArray()
    private var eqFiltersR: Array<RbjBiquadFilter> = emptyArray()
    private var crossfeedEngine = BauerCrossfeedEngine(48_000.0, CrossfeedPreset.OFF)
    private var headTracker = HeadTrackingBinauralPanner(48_000.0)

    // Silence trimmer gate state
    private var silenceConsecutiveSamples = 0
    private var silenceGateGain = 1f

    // Reusable stereo scratch buffers to avoid audio-thread allocations
    private var scratchL = FloatArray(4096)
    private var scratchR = FloatArray(4096)

    // Telemetry Goertzel-like 10-band envelope followers
    private val telemetryBands = FloatArray(10)
    private var lastTelemetryEmitNs = 0L

    init {
        if (initialConfig.convolverPreset != BuiltInIrPreset.OFF) {
            scheduleConvolverRebuild(initialConfig, activeSampleRate)
        }
    }

    fun updateConfig(transform: (DspConfig) -> DspConfig) {
        val next = transform(configRef.get())
        setConfig(next)
    }

    fun setConfig(next: DspConfig) {
        val prev = configRef.getAndSet(next)
        _config.value = next
        if (prev.bands != next.bands || prev.autoEqProfile != next.autoEqProfile || prev.eqEnabled != next.eqEnabled ||
            prev.crossfeedPreset != next.crossfeedPreset
        ) {
            dirtyFilters.set(true)
        }
        if (prev.convolverPreset != next.convolverPreset || prev.customIrPath != next.customIrPath) {
            scheduleConvolverRebuild(next, activeSampleRate)
        }
    }

    fun setCustomImpulseResponse(ir: StereoImpulseResponse?) {
        customIrRef.set(ir)
        scheduleConvolverRebuild(configRef.get(), activeSampleRate)
    }

    /**
     * Synchronous helper for deterministic unit tests that verify convolver audio output immediately
     * without waiting for background coroutine scheduling.
     */
    internal fun rebuildConvolverBlockingForTest(sampleRate: Int = activeSampleRate) {
        val cfg = configRef.get()
        val memIr = customIrRef.get()
        val sr = sampleRate.coerceAtLeast(8_000)
        val gen: Long
        synchronized(convolverLock) {
            gen = convolverGeneration.incrementAndGet()
            convolverBuildJob.getAndSet(null)?.cancel()
            activeConvolverKey = if (cfg.convolverPreset == BuiltInIrPreset.OFF) {
                null
            } else {
                ConvolverKey(cfg.convolverPreset, cfg.customIrPath, memIr, sr)
            }
        }
        val built = buildConvolverSync(cfg, memIr, sr)
        if (convolverGeneration.get() == gen) {
            convolverRef.set(built)
        }
    }

    internal fun hasActiveConvolver(): Boolean = convolverRef.get() != null

    fun updateHeadPose(yawRad: Float, pitchRad: Float) {
        liveYawRad = yawRad
        livePitchRad = pitchRad
    }

    /**
     * Computes composite 10-band EQ + AutoEQ frequency response in dB at [freqHz] for UI curve plotting.
     */
    fun compositeEqMagnitudeDb(freqHz: Double, sampleRate: Double = activeSampleRate.toDouble()): Double {
        val cfg = configRef.get()
        val effectiveBands = buildEffectiveEqBands(cfg)
        var totalDb = 0.0
        for (b in effectiveBands) {
            if (b.enabled && abs(b.gainDb) >= 0.01) {
                totalDb += RbjBiquadFilter.design(b, sampleRate).magnitudeDb(freqHz, sampleRate)
            }
        }
        return totalDb
    }

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val enc = inputAudioFormat.encoding
        if (enc != C.ENCODING_PCM_16BIT && enc != C.ENCODING_PCM_FLOAT) {
            return AudioFormat.NOT_SET
        }
        if (inputAudioFormat.channelCount !in 1..2) {
            return AudioFormat.NOT_SET
        }
        activeSampleRate = inputAudioFormat.sampleRate.coerceAtLeast(8_000)
        activeChannelCount = inputAudioFormat.channelCount
        activeEncoding = enc
        dirtyFilters.set(true)
        headTracker = HeadTrackingBinauralPanner(activeSampleRate.toDouble())
        scheduleConvolverRebuild(configRef.get(), activeSampleRate)
        return inputAudioFormat
    }

    override fun onFlush() {
        eqFiltersL.forEach { it.reset() }
        eqFiltersR.forEach { it.reset() }
        crossfeedEngine.reset()
        convolverRef.get()?.reset()
        headTracker.reset()
        silenceConsecutiveSamples = 0
        silenceGateGain = 1f
    }

    override fun onReset() {
        onFlush()
        synchronized(convolverLock) {
            convolverGeneration.incrementAndGet()
            convolverBuildJob.getAndSet(null)?.cancel()
            activeConvolverKey = null
        }
        convolverRef.set(null)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining <= 0) return

        val bytesPerSample = if (activeEncoding == C.ENCODING_PCM_FLOAT) 4 else 2
        val frameSize = bytesPerSample * activeChannelCount
        val frameCount = remaining / frameSize
        if (frameCount <= 0) return

        ensureScratchCapacity(frameCount)
        val srcOrder = inputBuffer.order()
        inputBuffer.order(ByteOrder.LITTLE_ENDIAN)

        if (activeEncoding == C.ENCODING_PCM_FLOAT) {
            for (i in 0 until frameCount) {
                val l = inputBuffer.float
                val r = if (activeChannelCount == 2) inputBuffer.float else l
                scratchL[i] = l
                scratchR[i] = r
            }
        } else {
            for (i in 0 until frameCount) {
                val l = inputBuffer.short.toFloat() / 32768f
                val r = if (activeChannelCount == 2) inputBuffer.short.toFloat() / 32768f else l
                scratchL[i] = l
                scratchR[i] = r
            }
        }
        inputBuffer.order(srcOrder)

        processStereoFloatBlock(scratchL, scratchR, frameCount, activeSampleRate)

        val outBuf = replaceOutputBuffer(frameCount * frameSize).order(ByteOrder.LITTLE_ENDIAN)
        if (activeEncoding == C.ENCODING_PCM_FLOAT) {
            for (i in 0 until frameCount) {
                outBuf.putFloat(scratchL[i])
                if (activeChannelCount == 2) outBuf.putFloat(scratchR[i])
            }
        } else {
            for (i in 0 until frameCount) {
                outBuf.putShort(floatToPcm16(scratchL[i]))
                if (activeChannelCount == 2) outBuf.putShort(floatToPcm16(scratchR[i]))
            }
        }
        outBuf.flip()
    }

    /**
     * Pure-Kotlin stereo Float32 block processor usable directly from unit tests or offline renderers
     * as well as inside ExoPlayer's `queueInput`.
     */
    fun processStereoFloatBlock(
        left: FloatArray,
        right: FloatArray,
        frameCount: Int = min(left.size, right.size),
        sampleRate: Int = activeSampleRate
    ) {
        if (frameCount <= 0) return
        if (sampleRate != activeSampleRate && sampleRate >= 8_000) {
            activeSampleRate = sampleRate
            dirtyFilters.set(true)
            headTracker = HeadTrackingBinauralPanner(sampleRate.toDouble())
            scheduleConvolverRebuild(configRef.get(), sampleRate)
        }

        val cfg = configRef.get()
        rebuildIfDirty(cfg)

        if (!cfg.isBypassed) {
            // 1. Preamp + ReplayGain linear scaling
            val totalGainDb = (cfg.preampDb + cfg.replayGainDb).coerceIn(-24f, 24f)
            if (abs(totalGainDb) >= 0.05f) {
                val lin = 10.0.pow(totalGainDb / 20.0).toFloat()
                for (i in 0 until frameCount) {
                    left[i] *= lin
                    right[i] *= lin
                }
            }

            // 2. 10-band RBJ Parametric EQ + AutoEQ
            if (eqFiltersL.isNotEmpty()) {
                for (b in eqFiltersL.indices) {
                    val fL = eqFiltersL[b]
                    val fR = eqFiltersR[b]
                    for (i in 0 until frameCount) {
                        left[i] = fL.process(left[i])
                        right[i] = fR.process(right[i])
                    }
                }
            }

            // 3. Bauer / bs2b Crossfeed
            if (cfg.crossfeedPreset.isActive) {
                crossfeedEngine.processInPlace(left, right, frameCount)
            }

            // 4. Partitioned FFT / Direct IR Convolver (lock-free read; passes dry while background build completes)
            val activeConv = convolverRef.get()
            if (cfg.convolverPreset != BuiltInIrPreset.OFF && activeConv != null) {
                activeConv.processInPlace(left, right, frameCount, cfg.convolverWetMix)
            }

            // 5. Head-Tracking Binaural ITD/ILD Panner
            if (cfg.headTrackingEnabled) {
                headTracker.processInPlace(
                    left,
                    right,
                    frameCount,
                    liveYawRad,
                    livePitchRad,
                    cfg.headTrackingStrength
                )
            }

            // 6. L/R Channel Balance & Mono Downmix
            val bal = cfg.channelBalance.coerceIn(-1f, 1f)
            if (abs(bal) >= 0.005f) {
                val gainL = if (bal > 0f) (1f - bal) else 1f
                val gainR = if (bal < 0f) (1f + bal) else 1f
                for (i in 0 until frameCount) {
                    left[i] *= gainL
                    right[i] *= gainR
                }
            }
            if (cfg.monoDownmix) {
                for (i in 0 until frameCount) {
                    val m = 0.5f * (left[i] + right[i])
                    left[i] = m
                    right[i] = m
                }
            }

            // 7. Silence Trimmer Gate
            if (cfg.silenceTrimmerEnabled) {
                applySilenceTrimmerGate(left, right, frameCount, cfg)
            }

            // 8. Soft Limiter / Hard Clamp
            if (cfg.softLimiterEnabled) {
                for (i in 0 until frameCount) {
                    left[i] = softLimit(left[i])
                    right[i] = softLimit(right[i])
                }
            }
        }

        // 9. Update real-time RMS / 10-band visualizer telemetry
        updateTelemetry(left, right, frameCount, cfg)
    }

    private fun buildEffectiveEqBands(cfg: DspConfig): List<ParametricEqBand> {
        val base = if (cfg.eqEnabled) cfg.bands else ParametricEqPreset.defaultBands(ParametricEqPreset.FLAT)
        val autoDb = cfg.autoEqProfile.compensationDb
        return base.mapIndexed { idx, band ->
            val extra = if (cfg.autoEqProfile != HeadphoneAutoEqProfile.NONE) autoDb.getOrElse(idx) { 0.0 } else 0.0
            band.copy(
                gainDb = (if (cfg.eqEnabled) band.gainDb else 0.0) + extra,
                enabled = (cfg.eqEnabled && band.enabled) || abs(extra) >= 0.05
            ).clamped()
        }
    }

    private fun rebuildIfDirty(cfg: DspConfig) {
        if (dirtyFilters.compareAndSet(true, false)) {
            val sr = activeSampleRate.toDouble()
            val effective = buildEffectiveEqBands(cfg).filter { it.enabled && abs(it.gainDb) >= 0.01 }
            eqFiltersL = Array(effective.size) { idx -> RbjBiquadFilter.design(effective[idx], sr) }
            eqFiltersR = Array(effective.size) { idx -> RbjBiquadFilter.design(effective[idx], sr) }
            crossfeedEngine = BauerCrossfeedEngine(sr, cfg.crossfeedPreset)
        }
    }

    private fun scheduleConvolverRebuild(cfg: DspConfig, sampleRate: Int) {
        val sr = sampleRate.coerceAtLeast(8_000)
        if (cfg.convolverPreset == BuiltInIrPreset.OFF) {
            synchronized(convolverLock) {
                convolverGeneration.incrementAndGet()
                convolverBuildJob.getAndSet(null)?.cancel()
                activeConvolverKey = null
            }
            convolverRef.set(null)
            return
        }

        val memIr = customIrRef.get()
        val key = ConvolverKey(cfg.convolverPreset, cfg.customIrPath, memIr, sr)
        val gen: Long
        synchronized(convolverLock) {
            if (key.matches(activeConvolverKey)) {
                return
            }
            activeConvolverKey = key
            gen = convolverGeneration.incrementAndGet()
            convolverBuildJob.getAndSet(null)?.cancel()
        }
        // Pass audio dry while the new convolver finishes building off the audio thread
        convolverRef.set(null)

        val dispatcher = if (cfg.convolverPreset == BuiltInIrPreset.CUSTOM_WAV && memIr == null) {
            Dispatchers.IO
        } else {
            Dispatchers.Default
        }
        val job = convolverScope.launch(dispatcher) {
            val built = runCatching { buildConvolverSync(cfg, memIr, sr) }.getOrNull()
            if (convolverGeneration.get() == gen && isActive) {
                convolverRef.set(built)
            }
        }
        convolverBuildJob.set(job)
    }

    private fun buildConvolverSync(
        cfg: DspConfig,
        memIr: StereoImpulseResponse?,
        sampleRate: Int
    ): StereoPartitionedConvolver? = when (cfg.convolverPreset) {
        BuiltInIrPreset.OFF -> null
        BuiltInIrPreset.CUSTOM_WAV -> {
            val loaded = memIr ?: cfg.customIrPath?.let { path ->
                runCatching { WavIrLoader.loadFromFile(File(path), sampleRate) }.getOrNull()
            }
            loaded?.let { StereoPartitionedConvolver(it) }
        }
        else -> {
            val ir = BuiltInIrSynthesizer.synthesize(cfg.convolverPreset, sampleRate)
            StereoPartitionedConvolver(ir)
        }
    }

    private fun applySilenceTrimmerGate(left: FloatArray, right: FloatArray, frameCount: Int, cfg: DspConfig) {
        val thresholdLin = 10.0.pow(cfg.silenceThresholdDb / 20.0).toFloat()
        val holdSamples = max(1, (cfg.silenceHoldMs * activeSampleRate) / 1000)
        val targetAtten = 10.0.pow(cfg.silenceAttenuationDb.coerceIn(-60f, 0f) / 20.0).toFloat()
        val releaseStep = 1f / max(1, activeSampleRate / 100) // ~10ms smooth ramp

        for (i in 0 until frameCount) {
            val level = max(abs(left[i]), abs(right[i]))
            if (level < thresholdLin) {
                silenceConsecutiveSamples++
            } else {
                silenceConsecutiveSamples = 0
            }
            val targetGain = if (silenceConsecutiveSamples >= holdSamples) targetAtten else 1f
            silenceGateGain += (targetGain - silenceGateGain).coerceIn(-releaseStep, releaseStep * 4f)
            left[i] *= silenceGateGain
            right[i] *= silenceGateGain
        }
    }

    private fun updateTelemetry(left: FloatArray, right: FloatArray, frameCount: Int, cfg: DspConfig) {
        val nowNs = System.nanoTime()
        // Throttle StateFlow updates to ~30 Hz during continuous playback (still emits immediately on first call)
        if (lastTelemetryEmitNs != 0L && nowNs - lastTelemetryEmitNs < 28_000_000L && frameCount < 2048) {
            return
        }
        lastTelemetryEmitNs = nowNs

        var sumL = 0.0
        var sumR = 0.0
        var peakL = 0f
        var peakR = 0f
        for (i in 0 until frameCount) {
            val l = left[i]
            val r = right[i]
            sumL += l * l
            sumR += r * r
            val al = abs(l)
            val ar = abs(r)
            if (al > peakL) peakL = al
            if (ar > peakR) peakR = ar
        }
        val rmsL = sqrt(sumL / frameCount).toFloat()
        val rmsR = sqrt(sumR / frameCount).toFloat()
        val meanEnergy = 0.5 * (sumL + sumR) / frameCount
        val lufs = if (meanEnergy > 1e-12) (-0.691 + 10.0 * log10(meanEnergy)).toFloat() else -70f

        // Compute lightweight Goertzel energy at the 10 ISO octave center frequencies
        val n = min(frameCount, 256)
        val sr = activeSampleRate.toDouble()
        for (b in 0 until 10) {
            val freq = ParametricEqPreset.ISO_10_FREQUENCIES_HZ[b]
            if (freq >= sr * 0.48) {
                telemetryBands[b] = 0f
                continue
            }
            val w = 2.0 * PI * freq / sr
            val coeff = 2.0 * cos(w)
            var s1 = 0.0
            var s2 = 0.0
            for (i in 0 until n) {
                val sample = 0.5 * (left[i] + right[i])
                val s0 = sample + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            val power = (s1 * s1 + s2 * s2 - coeff * s1 * s2).coerceAtLeast(0.0)
            val mag = (sqrt(power) / n).toFloat()
            val normalized = (mag * 3.2f).coerceIn(0f, 1f)
            telemetryBands[b] = telemetryBands[b] * 0.45f + normalized * 0.55f
        }

        val thresholdLin = 10.0.pow(cfg.silenceThresholdDb / 20.0).toFloat()
        _telemetry.value = AudioTelemetry(
            rmsLeft = rmsL,
            rmsRight = rmsR,
            peakLeft = peakL,
            peakRight = peakR,
            momentaryLufs = lufs,
            bandLevels = telemetryBands.toList(),
            isSilenceDetected = max(rmsL, rmsR) < thresholdLin,
            timestampMs = System.currentTimeMillis()
        )
    }

    private fun ensureScratchCapacity(frameCount: Int) {
        if (scratchL.size < frameCount) {
            scratchL = FloatArray(frameCount)
            scratchR = FloatArray(frameCount)
        }
    }

    private fun softLimit(x: Float): Float {
        if (!x.isFinite()) return 0f
        val threshold = 0.98f
        val ax = abs(x)
        if (ax <= threshold) return x
        val headroom = 1f - threshold
        val limited = threshold + headroom * tanh(((ax - threshold) / headroom).toDouble()).toFloat()
        return if (x >= 0f) limited else -limited
    }

    private fun floatToPcm16(sample: Float): Short {
        val clamped = sample.coerceIn(-1f, 1f)
        return (clamped * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
    }
}
