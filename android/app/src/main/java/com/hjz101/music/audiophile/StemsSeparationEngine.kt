package com.hjz101.music.audiophile

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import com.hjz101.music.dsp.Radix2Fft
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tanh

// ==================== Domain Types & Studio Console Mixer State ====================

@Serializable
enum class StemTrackKind(
    val apiKey: String,
    val displayName: String,
    val accentHex: Long
) {
    VOCALS("vocals", "人声", 0xFFEC4899),
    DRUMS("drums", "鼓点", 0xFFF59E0B),
    BASS("bass", "贝斯", 0xFF8B5CF6),
    OTHER("other", "伴奏/器乐", 0xFF10B981)
}

@Serializable
enum class StemsBackendMode(val displayName: String, val subtitle: String) {
    INSTANT_ON_DEVICE_DSP(
        "端侧即时 4 轨分轨（零下载）",
        "纯 Kotlin STFT 4 频段 / Mid-Side 与瞬态包络分离，即点即分"
    ),
    SELF_HOSTED_DEMUCS(
        "自托管 Demucs 高精度服务",
        "连接局域网或自建 Python Demucs (htdemucs) FastAPI 服务端"
    )
}

@Serializable
data class StemChannelState(
    val gain: Float = 1.0f, // 0.0..1.5
    val isMuted: Boolean = false,
    val isSoloed: Boolean = false
) {
    fun clamped(): StemChannelState = copy(gain = gain.coerceIn(0f, 1.5f))
}

enum class StemsMixerPreset(val displayName: String, val state: StemsMixerState) {
    ORIGINAL("原曲", StemsMixerState.original()),
    KARAOKE_BACKING("纯伴奏", StemsMixerState.karaokeBacking()),
    ACAPELLA_VOCALS("清唱人声", StemsMixerState.acapellaVocals()),
    DRUMS_PRACTICE("纯鼓点", StemsMixerState.drumsPractice()),
    BASS_TRANSCRIPTION("贝斯扒谱", StemsMixerState.bassTranscription())
}

@Serializable
data class StemsMixerState(
    val channels: Map<StemTrackKind, StemChannelState> = StemTrackKind.entries.associateWith { StemChannelState() }
) {
    val hasAnySolo: Boolean get() = StemTrackKind.entries.any { channel(it).isSoloed }

    fun channel(kind: StemTrackKind): StemChannelState = channels[kind] ?: StemChannelState()

    fun withGain(kind: StemTrackKind, gain: Float): StemsMixerState {
        val next = channels.toMutableMap()
        next[kind] = channel(kind).copy(gain = gain).clamped()
        return copy(channels = next)
    }

    fun toggleMute(kind: StemTrackKind): StemsMixerState {
        val next = channels.toMutableMap()
        val cur = channel(kind)
        next[kind] = cur.copy(isMuted = !cur.isMuted)
        return copy(channels = next)
    }

    fun toggleSolo(kind: StemTrackKind): StemsMixerState {
        val next = channels.toMutableMap()
        val cur = channel(kind)
        next[kind] = cur.copy(isSoloed = !cur.isSoloed)
        return copy(channels = next)
    }

    /**
     * Studio console Solo/Mute routing:
     * - Muted channels always output 0.
     * - If ANY channel is soloed, non-soloed channels output 0.
     */
    fun effectiveGain(kind: StemTrackKind): Float {
        val ch = channel(kind)
        if (ch.isMuted) return 0f
        if (hasAnySolo && !ch.isSoloed) return 0f
        return ch.gain.coerceIn(0f, 1.5f)
    }

    companion object {
        fun original() = StemsMixerState()

        fun karaokeBacking() = StemsMixerState(
            mapOf(
                StemTrackKind.VOCALS to StemChannelState(gain = 0f, isMuted = true),
                StemTrackKind.DRUMS to StemChannelState(gain = 1f),
                StemTrackKind.BASS to StemChannelState(gain = 1f),
                StemTrackKind.OTHER to StemChannelState(gain = 1f)
            )
        )

        fun acapellaVocals() = StemsMixerState(
            mapOf(
                StemTrackKind.VOCALS to StemChannelState(gain = 1.15f, isSoloed = true),
                StemTrackKind.DRUMS to StemChannelState(gain = 1f),
                StemTrackKind.BASS to StemChannelState(gain = 1f),
                StemTrackKind.OTHER to StemChannelState(gain = 1f)
            )
        )

        fun drumsPractice() = StemsMixerState(
            mapOf(
                StemTrackKind.VOCALS to StemChannelState(gain = 1f),
                StemTrackKind.DRUMS to StemChannelState(gain = 1.1f, isSoloed = true),
                StemTrackKind.BASS to StemChannelState(gain = 1f),
                StemTrackKind.OTHER to StemChannelState(gain = 1f)
            )
        )

        fun bassTranscription() = StemsMixerState(
            mapOf(
                StemTrackKind.VOCALS to StemChannelState(gain = 1f),
                StemTrackKind.DRUMS to StemChannelState(gain = 1f),
                StemTrackKind.BASS to StemChannelState(gain = 1.2f, isSoloed = true),
                StemTrackKind.OTHER to StemChannelState(gain = 1f)
            )
        )
    }
}

data class StereoStemBuffer(
    val left: FloatArray,
    val right: FloatArray
)

data class SeparatedStemsPcm(
    val sampleRate: Int,
    val stems: Map<StemTrackKind, StereoStemBuffer>
) {
    val frameCount: Int get() = stems.values.minOfOrNull { min(it.left.size, it.right.size) } ?: 0
}

data class SeparatedStemsFiles(
    val trackKey: String,
    val backend: StemsBackendMode,
    val sampleRate: Int,
    val files: Map<StemTrackKind, File>
)

// ==================== Instant On-Device STFT 4-Band / Mid-Side Separator ====================

/**
 * Energy-conserving pure-Kotlin STFT 4-band / Mid-Side + transient percussion stem separator.
 * Separates stereo PCM into `vocals`, `drums`, `bass`, `other` with zero ML model downloads.
 */
object InstantDspStemsSeparator {
    private const val FFT_SIZE = 2048
    private const val HOP_SIZE = 1024 // 50% overlap Hann window -> exact COLA sum = 1.0

    fun separateStereoPcm(
        left: FloatArray,
        right: FloatArray,
        sampleRate: Int,
        onProgress: (Float) -> Unit = {}
    ): SeparatedStemsPcm {
        val sr = sampleRate.coerceAtLeast(8_000)
        val totalFrames = min(left.size, right.size)
        if (totalFrames == 0) {
            return SeparatedStemsPcm(
                sr,
                StemTrackKind.entries.associateWith { StereoStemBuffer(FloatArray(0), FloatArray(0)) }
            )
        }

        // Hann analysis window (COLA at 50% overlap when applied once on analysis + normalized overlap-add)
        val window = FloatArray(FFT_SIZE) { n ->
            (0.5 * (1.0 - cos(2.0 * PI * n / FFT_SIZE))).toFloat()
        }

        val outL = Array(4) { FloatArray(totalFrames) }
        val outR = Array(4) { FloatArray(totalFrames) }
        val normAcc = FloatArray(totalFrames)

        val reL = FloatArray(FFT_SIZE)
        val imL = FloatArray(FFT_SIZE)
        val reR = FloatArray(FFT_SIZE)
        val imR = FloatArray(FFT_SIZE)
        val stemReL = Array(4) { FloatArray(FFT_SIZE) }
        val stemImL = Array(4) { FloatArray(FFT_SIZE) }
        val stemReR = Array(4) { FloatArray(FFT_SIZE) }
        val stemImR = Array(4) { FloatArray(FFT_SIZE) }

        val halfBins = FFT_SIZE / 2
        val prevMag = FloatArray(halfBins + 1)
        val binHz = sr.toDouble() / FFT_SIZE.toDouble()

        val numHops = (totalFrames + HOP_SIZE - 1) / HOP_SIZE + 1
        for (h in 0 until numHops) {
            val frameStart = h * HOP_SIZE - HOP_SIZE
            for (n in 0 until FFT_SIZE) {
                val srcIdx = frameStart + n
                val w = window[n]
                reL[n] = if (srcIdx in 0 until totalFrames) left[srcIdx] * w else 0f
                reR[n] = if (srcIdx in 0 until totalFrames) right[srcIdx] * w else 0f
                imL[n] = 0f
                imR[n] = 0f
            }

            Radix2Fft.fftInPlace(reL, imL, inverse = false)
            Radix2Fft.fftInPlace(reR, imR, inverse = false)

            for (s in 0 until 4) {
                stemReL[s].fill(0f); stemImL[s].fill(0f)
                stemReR[s].fill(0f); stemImR[s].fill(0f)
            }

            for (k in 0..halfBins) {
                val freq = k * binHz
                val lRe = reL[k]; val lIm = imL[k]
                val rRe = reR[k]; val rIm = imR[k]

                // Mid/Side decomposition
                val mRe = 0.5f * (lRe + rRe); val mIm = 0.5f * (lIm + rIm)
                val sRe = 0.5f * (lRe - rRe); val sIm = 0.5f * (lIm - rIm)
                val midMag = sqrt(mRe * mRe + mIm * mIm)
                val sideMag = sqrt(sRe * sRe + sIm * sIm)
                val totMag = midMag + sideMag + 1e-7f
                val centerCorr = (midMag / totMag).coerceIn(0f, 1f)

                // Spectral flux transient score for drums (sharp positive magnitude jumps)
                val curMag = sqrt(lRe * lRe + lIm * lIm) + sqrt(rRe * rRe + rIm * rIm)
                val flux = max(0f, curMag - prevMag[k]) / (curMag + prevMag[k] + 1e-6f)
                prevMag[k] = prevMag[k] * 0.65f + curMag * 0.35f

                // Soft spectral masks that sum to 1.0 (energy-conserving)
                var wBass = smoothLowPassMask(freq, cutoff = 180.0, slope = 70.0)
                val drumTransient = ((flux - 0.22f) * 2.4f).coerceIn(0f, 0.88f)
                val drumBandWeight = when {
                    freq < 140.0 -> 0.55f // kick drum body
                    freq in 140.0..5_000.0 -> 0.45f // snare & toms
                    else -> 0.80f // hi-hats & cymbals
                }
                var wDrums = (drumTransient * drumBandWeight).coerceIn(0f, 0.85f)

                // Vocal presence band (220 Hz .. 4.5 kHz) weighted strongly by center Mid correlation
                val vocalBand = smoothBandPassMask(freq, lowHz = 210.0, highHz = 4_600.0, edge = 120.0)
                val centerFocus = ((centerCorr - 0.52f) / 0.48f).coerceIn(0f, 1f)
                var wVocals = (vocalBand * centerFocus * (1f - wDrums * 0.6f)).coerceIn(0f, 0.95f)

                // Prevent bass from swallowing high-transient kick completely
                wBass *= (1f - wDrums * 0.45f)

                val sum3 = wVocals + wDrums + wBass
                if (sum3 > 1f) {
                    val inv = 1f / sum3
                    wVocals *= inv
                    wDrums *= inv
                    wBass *= inv
                }
                val wOther = (1f - (wVocals + wDrums + wBass)).coerceAtLeast(0f)

                // Route vocals primarily from Mid component; Other gets Side + residual Mid
                val vocLRe = mRe * wVocals; val vocLIm = mIm * wVocals
                val vocRRe = mRe * wVocals; val vocRIm = mIm * wVocals

                val remLRe = lRe - vocLRe; val remLIm = lIm - vocLIm
                val remRRe = rRe - vocRRe; val remRIm = rIm - vocRIm
                val remDen = (wDrums + wBass + wOther).coerceAtLeast(1e-6f)
                val dRatio = wDrums / remDen
                val bRatio = wBass / remDen
                val oRatio = wOther / remDen

                assignBin(stemReL[0], stemImL[0], k, vocLRe, vocLIm)
                assignBin(stemReR[0], stemImR[0], k, vocRRe, vocRIm)
                assignBin(stemReL[1], stemImL[1], k, remLRe * dRatio, remLIm * dRatio)
                assignBin(stemReR[1], stemImR[1], k, remRRe * dRatio, remRIm * dRatio)
                assignBin(stemReL[2], stemImL[2], k, remLRe * bRatio, remLIm * bRatio)
                assignBin(stemReR[2], stemImR[2], k, remRRe * bRatio, remRIm * bRatio)
                assignBin(stemReL[3], stemImL[3], k, remLRe * oRatio, remLIm * oRatio)
                assignBin(stemReR[3], stemImR[3], k, remRRe * oRatio, remRIm * oRatio)
            }

            for (s in 0 until 4) {
                Radix2Fft.fftInPlace(stemReL[s], stemImL[s], inverse = true)
                Radix2Fft.fftInPlace(stemReR[s], stemImR[s], inverse = true)
                for (n in 0 until FFT_SIZE) {
                    val dst = frameStart + n
                    if (dst in 0 until totalFrames) {
                        outL[s][dst] += stemReL[s][n]
                        outR[s][dst] += stemReR[s][n]
                    }
                }
            }
            for (n in 0 until FFT_SIZE) {
                val dst = frameStart + n
                if (dst in 0 until totalFrames) normAcc[dst] += window[n]
            }
            onProgress(((h + 1).toFloat() / numHops).coerceIn(0f, 1f))
        }

        val stemsMap = LinkedHashMap<StemTrackKind, StereoStemBuffer>()
        val kinds = listOf(StemTrackKind.VOCALS, StemTrackKind.DRUMS, StemTrackKind.BASS, StemTrackKind.OTHER)
        for (s in 0 until 4) {
            val l = outL[s]
            val r = outR[s]
            for (i in 0 until totalFrames) {
                val invNorm = if (normAcc[i] > 1e-4f) 1f / normAcc[i] else 1f
                l[i] = (l[i] * invNorm).coerceIn(-1f, 1f)
                r[i] = (r[i] * invNorm).coerceIn(-1f, 1f)
            }
            stemsMap[kinds[s]] = StereoStemBuffer(l, r)
        }
        return SeparatedStemsPcm(sr, stemsMap)
    }

    internal data class RawStereoWavPcm(
        val left: FloatArray,
        val right: FloatArray,
        val sampleRate: Int
    )

    /**
     * Reads a full-length RIFF/WAVE file in buffered chunks with NO 3-second truncation and NO
     * energy normalization so original duration and loudness are preserved intact.
     */
    internal fun readStereoWavUnnormalized(file: File): RawStereoWavPcm {
        require(file.exists() && file.isFile) { "WAV 文件不存在：${file.path}" }
        RandomAccessFile(file, "r").use { raf ->
            val fileLen = raf.length()
            require(fileLen >= 44L) { "WAV 文件头长度不足" }
            val riff = ByteArray(12)
            raf.readFully(riff)
            require(
                String(riff, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                    String(riff, 8, 4, Charsets.US_ASCII) == "WAVE"
            ) { "仅支持标准 RIFF/WAVE 格式" }

            var audioFormat = 1
            var channels = 1
            var sampleRate = 44_100
            var bitsPerSample = 16
            var dataOffset = -1L
            var dataSize = 0L

            val chunkHdr = ByteArray(8)
            while (raf.filePointer + 8L <= fileLen) {
                raf.readFully(chunkHdr)
                val id = String(chunkHdr, 0, 4, Charsets.US_ASCII)
                val size = ByteBuffer.wrap(chunkHdr, 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
                val bodyPos = raf.filePointer
                when (id) {
                    "fmt " -> if (size >= 16L) {
                        val fmtLen = min(size, 64L).toInt()
                        val fmtBytes = ByteArray(fmtLen)
                        raf.readFully(fmtBytes)
                        val bb = ByteBuffer.wrap(fmtBytes).order(ByteOrder.LITTLE_ENDIAN)
                        audioFormat = bb.short.toInt() and 0xFFFF
                        channels = (bb.short.toInt() and 0xFFFF).coerceAtLeast(1)
                        sampleRate = bb.int.coerceAtLeast(8_000)
                        bb.int // byteRate
                        bb.short // blockAlign
                        bitsPerSample = (bb.short.toInt() and 0xFFFF).coerceAtLeast(8)
                        if (audioFormat == 0xFFFE && fmtLen >= 26) {
                            audioFormat = bb.getShort(24).toInt() and 0xFFFF
                        }
                    }
                    "data" -> {
                        dataOffset = bodyPos
                        dataSize = min(size, fileLen - bodyPos)
                        break
                    }
                }
                val nextPos = bodyPos + size + (size and 1L)
                if (nextPos < bodyPos || nextPos > fileLen) break
                raf.seek(nextPos)
            }

            require(dataOffset >= 0L && dataSize > 0L) { "WAV 文件缺少有效 data 块" }
            val bytesPerSample = bitsPerSample / 8
            require(bytesPerSample in 1..4) { "不支持的 WAV 位深：$bitsPerSample bit" }
            val frameBytes = bytesPerSample * channels
            val totalFrames = (dataSize / frameBytes.toLong()).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            require(totalFrames > 0) { "WAV 文件无有效音频帧" }

            val left = FloatArray(totalFrames)
            val right = FloatArray(totalFrames)
            val chunkFrames = 4096
            val raw = ByteArray(chunkFrames * frameBytes)
            raf.seek(dataOffset)
            var outIdx = 0
            while (outIdx < totalFrames) {
                val batch = min(chunkFrames, totalFrames - outIdx)
                val read = raf.read(raw, 0, batch * frameBytes)
                if (read <= 0) break
                val actualFrames = read / frameBytes
                for (f in 0 until actualFrames) {
                    val base = f * frameBytes
                    val l = decodeWavSample(raw, base, bitsPerSample, audioFormat)
                    val r = if (channels >= 2) {
                        decodeWavSample(raw, base + bytesPerSample, bitsPerSample, audioFormat)
                    } else {
                        l
                    }
                    left[outIdx] = l
                    right[outIdx] = r
                    outIdx++
                }
            }
            val finalL = if (outIdx == totalFrames) left else left.copyOf(outIdx)
            val finalR = if (outIdx == totalFrames) right else right.copyOf(outIdx)
            return RawStereoWavPcm(finalL, finalR, sampleRate)
        }
    }

    private fun decodeWavSample(buf: ByteArray, offset: Int, bitsPerSample: Int, audioFormat: Int): Float =
        when {
            audioFormat == 3 && bitsPerSample == 32 -> {
                val bits = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    ((buf[offset + 3].toInt() and 0xFF) shl 24)
                Float.fromBits(bits).let { if (it.isFinite()) it.coerceIn(-1f, 1f) else 0f }
            }
            bitsPerSample == 8 -> ((buf[offset].toInt() and 0xFF) - 128) / 128f
            bitsPerSample == 16 -> {
                val lo = buf[offset].toInt() and 0xFF
                val hi = buf[offset + 1].toInt()
                ((hi shl 8) or lo).toShort() / 32768f
            }
            bitsPerSample == 24 -> {
                val b0 = buf[offset].toInt() and 0xFF
                val b1 = buf[offset + 1].toInt() and 0xFF
                val b2 = buf[offset + 2].toInt()
                ((b2 shl 16) or (b1 shl 8) or b0) / 8388608f
            }
            bitsPerSample == 32 -> {
                val v = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    ((buf[offset + 3].toInt() and 0xFF) shl 24)
                (v / 2147483648.0).toFloat()
            }
            else -> 0f
        }

    suspend fun separateWavFileToDir(
        sourceWav: File,
        trackKey: String,
        outputDir: File,
        onProgress: (Float) -> Unit = {}
    ): SeparatedStemsFiles = withContext(Dispatchers.IO) {
        outputDir.mkdirs()
        val wav = readStereoWavUnnormalized(sourceWav)
        val separated = separateStereoPcm(wav.left, wav.right, wav.sampleRate, onProgress)
        val files = LinkedHashMap<StemTrackKind, File>()
        for (kind in StemTrackKind.entries) {
            val buf = separated.stems[kind]!!
            val outFile = File(outputDir, "${kind.apiKey}.wav")
            NativeDsdSoftDecoder.writeWavFile(outFile, arrayOf(buf.left, buf.right), separated.sampleRate, float32 = false)
            files[kind] = outFile
        }
        SeparatedStemsFiles(trackKey, StemsBackendMode.INSTANT_ON_DEVICE_DSP, separated.sampleRate, files)
    }

    private fun assignBin(re: FloatArray, im: FloatArray, k: Int, vRe: Float, vIm: Float) {
        re[k] = vRe
        im[k] = vIm
        if (k > 0 && k < FFT_SIZE / 2) {
            val mirror = FFT_SIZE - k
            re[mirror] = vRe
            im[mirror] = -vIm
        }
    }

    private fun smoothLowPassMask(freqHz: Double, cutoff: Double, slope: Double): Float {
        if (freqHz <= cutoff - slope) return 1f
        if (freqHz >= cutoff + slope) return 0f
        val t = (freqHz - (cutoff - slope)) / (2.0 * slope)
        return (0.5 * (1.0 + cos(PI * t))).toFloat()
    }

    private fun smoothBandPassMask(freqHz: Double, lowHz: Double, highHz: Double, edge: Double): Float {
        val lo = when {
            freqHz <= lowHz - edge -> 0f
            freqHz >= lowHz + edge -> 1f
            else -> (0.5 * (1.0 - cos(PI * (freqHz - (lowHz - edge)) / (2.0 * edge)))).toFloat()
        }
        val hi = smoothLowPassMask(freqHz, highHz, edge * 4.0)
        return lo * hi
    }
}

// ==================== Self-Hosted Demucs FastAPI HTTP Client ====================

@Serializable
data class DemucsHealthResponse(
    val status: String = "unknown",
    val model: String = "htdemucs",
    @SerialName("auth_required") val authRequired: Boolean = false
)

@Serializable
data class DemucsSeparateResponse(
    @SerialName("job_id") val jobId: String,
    val model: String = "htdemucs",
    val stems: Map<String, String>
)

/**
 * Self-hosted Demucs FastAPI client 100% compatible with `docs/stems-server/demucs_server.py`:
 * - `GET /v1/health`
 * - `POST /v1/separate` (multipart form `file`, optional Bearer auth)
 * - `GET /v1/stems/{job_id}/{stem}.wav`
 */
class DemucsHttpClient(
    private val httpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(300, TimeUnit.SECONDS)
        .writeTimeout(120, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build()
) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun checkHealth(baseUrl: String): Result<DemucsHealthResponse> = withContext(Dispatchers.IO) {
        runCatching {
            val cleanBase = baseUrl.trim().trimEnd('/')
            val req = Request.Builder().url("$cleanBase/v1/health").get().build()
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) error("HTTP ${resp.code}: ${resp.message}")
                val body = resp.body?.string().orEmpty()
                json.decodeFromString<DemucsHealthResponse>(body)
            }
        }
    }

    suspend fun separateAndDownload(
        baseUrl: String,
        apiToken: String?,
        audioFile: File,
        trackKey: String,
        outputDir: File,
        onProgress: (Float) -> Unit = {}
    ): SeparatedStemsFiles = withContext(Dispatchers.IO) {
        outputDir.mkdirs()
        val cleanBase = baseUrl.trim().trimEnd('/')
        onProgress(0.1f)

        val multipart = MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .addFormDataPart(
                "file",
                audioFile.name,
                audioFile.asRequestBody("application/octet-stream".toMediaType())
            )
            .build()

        val sepReqBuilder = Request.Builder()
            .url("$cleanBase/v1/separate")
            .post(multipart)
        if (!apiToken.isNullOrBlank()) {
            sepReqBuilder.header("Authorization", "Bearer ${apiToken.trim()}")
        }

        val sepResp = httpClient.newCall(sepReqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) {
                error("Demucs 分轨请求失败 HTTP ${resp.code}: ${resp.body?.string().orEmpty().take(200)}")
            }
            json.decodeFromString<DemucsSeparateResponse>(resp.body?.string().orEmpty())
        }
        onProgress(0.55f)

        val downloaded = LinkedHashMap<StemTrackKind, File>()
        val kinds = StemTrackKind.entries
        for ((idx, kind) in kinds.withIndex()) {
            val relPath = sepResp.stems[kind.apiKey]
                ?: error("服务端缺少分轨地址：${kind.apiKey}")
            val resolvedUrl = resolveSameOriginStemUrl(cleanBase, relPath)
            val dlReqBuilder = Request.Builder().url(resolvedUrl).get()
            if (!apiToken.isNullOrBlank()) {
                dlReqBuilder.header("Authorization", "Bearer ${apiToken.trim()}")
            }
            val target = File(outputDir, "${kind.apiKey}.wav")
            httpClient.newCall(dlReqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) error("下载 ${kind.apiKey}.wav 失败 HTTP ${resp.code}")
                val stream = resp.body?.byteStream() ?: error("空响应流")
                FileOutputStream(target).use { fos -> stream.copyTo(fos) }
            }
            downloaded[kind] = target
            onProgress(0.55f + 0.45f * (idx + 1) / kinds.size)
        }

        SeparatedStemsFiles(
            trackKey = trackKey,
            backend = StemsBackendMode.SELF_HOSTED_DEMUCS,
            sampleRate = 44_100,
            files = downloaded
        )
    }

    companion object {
        /**
         * Resolves a stem download path returned by `/v1/separate` against [baseUrl] and strictly
         * enforces same-origin (matching scheme, host, and port) to prevent SSRF and Bearer token leaks.
         */
        fun resolveSameOriginStemUrl(baseUrl: String, stemPath: String): HttpUrl {
            val baseHttpUrl = baseUrl.trim().trimEnd('/').toHttpUrl()
            val cleanedPath = stemPath.trim()
            require(cleanedPath.isNotEmpty()) { "分轨下载地址不能为空" }
            val resolved = baseHttpUrl.resolve(cleanedPath)
                ?: throw IllegalArgumentException("无效的分轨下载地址：$cleanedPath")
            require(
                resolved.scheme == baseHttpUrl.scheme &&
                    resolved.host.equals(baseHttpUrl.host, ignoreCase = true) &&
                    resolved.port == baseHttpUrl.port
            ) {
                "拒绝跨源分轨下载地址：${resolved.scheme}://${resolved.host}:${resolved.port}"
            }
            return resolved
        }
    }
}

// ==================== 4-Track Synchronized AudioTrack / PCM Stem Mixer ====================

data class StemMixerPlaybackUiState(
    val isPlaying: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val mixerState: StemsMixerState = StemsMixerState.original(),
    val stemMeters: Map<StemTrackKind, Float> = StemTrackKind.entries.associateWith { 0f }
)

class FourTrackStemMixer {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var playbackJob: Job? = null
    private var audioTrack: AudioTrack? = null

    @Volatile
    private var loadedPcm: SeparatedStemsPcm? = null

    @Volatile
    private var currentFrame: Int = 0

    @Volatile
    private var liveMixerState: StemsMixerState = StemsMixerState.original()

    private val _uiState = MutableStateFlow(StemMixerPlaybackUiState())
    val uiState: StateFlow<StemMixerPlaybackUiState> = _uiState.asStateFlow()

    fun loadStems(pcm: SeparatedStemsPcm) {
        pause()
        loadedPcm = pcm
        currentFrame = 0
        val durMs = if (pcm.sampleRate > 0) (pcm.frameCount * 1000L) / pcm.sampleRate else 0L
        _uiState.value = _uiState.value.copy(isPlaying = false, positionMs = 0L, durationMs = durMs)
    }

    /**
     * Loads 4 separated WAV stems from [files] on [Dispatchers.IO] without truncation or
     * energy normalization and binds them into this mixer for immediate playback.
     */
    suspend fun loadStemsFromFiles(files: SeparatedStemsFiles) {
        val loaded = withContext(Dispatchers.IO) {
            var resolvedSampleRate = files.sampleRate.coerceAtLeast(8_000)
            val stemsMap = LinkedHashMap<StemTrackKind, StereoStemBuffer>(StemTrackKind.entries.size)
            for (kind in StemTrackKind.entries) {
                val stemFile = files.files[kind] ?: continue
                if (!stemFile.exists() || stemFile.length() <= 44L) continue
                val wav = InstantDspStemsSeparator.readStereoWavUnnormalized(stemFile)
                resolvedSampleRate = wav.sampleRate
                stemsMap[kind] = StereoStemBuffer(wav.left, wav.right)
            }
            require(stemsMap.isNotEmpty()) { "未找到可加载的分轨 WAV 文件" }
            SeparatedStemsPcm(sampleRate = resolvedSampleRate, stems = stemsMap)
        }
        loadStems(loaded)
    }

    fun updateMixerState(transform: (StemsMixerState) -> StemsMixerState) {
        val next = transform(liveMixerState)
        liveMixerState = next
        _uiState.value = _uiState.value.copy(mixerState = next)
    }

    fun applyPreset(preset: StemsMixerPreset) {
        liveMixerState = preset.state
        _uiState.value = _uiState.value.copy(mixerState = preset.state)
    }

    fun seekToMs(positionMs: Long) {
        val pcm = loadedPcm ?: return
        val frame = ((positionMs.coerceAtLeast(0L) * pcm.sampleRate) / 1000L).toInt()
            .coerceIn(0, pcm.frameCount.coerceAtLeast(0))
        currentFrame = frame
        _uiState.value = _uiState.value.copy(positionMs = (frame * 1000L) / pcm.sampleRate.coerceAtLeast(1))
    }

    fun play() {
        val pcm = loadedPcm ?: return
        if (pcm.frameCount <= 0 || playbackJob?.isActive == true) return
        _uiState.value = _uiState.value.copy(isPlaying = true)

        playbackJob = scope.launch {
            val sr = pcm.sampleRate.coerceIn(8_000, 192_000)
            val minBuf = AudioTrack.getMinBufferSize(
                sr,
                AudioFormat.CHANNEL_OUT_STEREO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(4096)

            val track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(sr)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                        .build()
                )
                .setBufferSizeInBytes(minBuf * 2)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            audioTrack = track
            track.play()

            val chunkFrames = 1024
            val mixL = FloatArray(chunkFrames)
            val mixR = FloatArray(chunkFrames)
            val pcm16 = ShortArray(chunkFrames * 2)

            try {
                while (isActive && currentFrame < pcm.frameCount) {
                    val start = currentFrame
                    val count = min(chunkFrames, pcm.frameCount - start)
                    val meters = mixFrames(pcm, liveMixerState, start, count, mixL, mixR)
                    for (i in 0 until count) {
                        pcm16[i * 2] = (mixL[i].coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
                        pcm16[i * 2 + 1] = (mixR[i].coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
                    }
                    track.write(pcm16, 0, count * 2)
                    currentFrame = start + count
                    _uiState.value = _uiState.value.copy(
                        positionMs = (currentFrame * 1000L) / sr,
                        stemMeters = meters
                    )
                }
            } finally {
                runCatching { track.stop() }
                runCatching { track.release() }
                if (audioTrack === track) {
                    audioTrack = null
                    _uiState.value = _uiState.value.copy(isPlaying = false)
                }
            }
        }
    }

    fun pause() {
        playbackJob?.cancel()
        playbackJob = null
        runCatching { audioTrack?.pause() }
        _uiState.value = _uiState.value.copy(isPlaying = false)
    }

    fun release() {
        pause()
        loadedPcm = null
    }

    companion object {
        /**
         * Pure-Kotlin sample-accurate 4-track stereo stem mixer returning per-stem peak meter levels.
         */
        fun mixFrames(
            pcm: SeparatedStemsPcm,
            state: StemsMixerState,
            startFrame: Int,
            frameCount: Int,
            outLeft: FloatArray,
            outRight: FloatArray
        ): Map<StemTrackKind, Float> {
            for (i in 0 until frameCount) {
                outLeft[i] = 0f
                outRight[i] = 0f
            }
            val meters = LinkedHashMap<StemTrackKind, Float>(4)
            for (kind in StemTrackKind.entries) {
                val gain = state.effectiveGain(kind)
                val stem = pcm.stems[kind]
                if (stem == null || gain <= 0.0001f) {
                    meters[kind] = 0f
                    continue
                }
                var peak = 0f
                val lArr = stem.left
                val rArr = stem.right
                for (i in 0 until frameCount) {
                    val idx = startFrame + i
                    if (idx >= lArr.size || idx >= rArr.size) break
                    val sl = lArr[idx] * gain
                    val sr = rArr[idx] * gain
                    outLeft[i] += sl
                    outRight[i] += sr
                    val m = max(abs(sl), abs(sr))
                    if (m > peak) peak = m
                }
                meters[kind] = peak.coerceIn(0f, 1f)
            }
            // Gentle soft-limiter to prevent clipping when boosting stems above 100%
            for (i in 0 until frameCount) {
                outLeft[i] = softClip(outLeft[i])
                outRight[i] = softClip(outRight[i])
            }
            return meters
        }

        private fun softClip(x: Float): Float {
            val ax = abs(x)
            if (ax <= 0.98f) return x
            val limited = 0.98f + 0.02f * tanh(((ax - 0.98f) / 0.02f).toDouble()).toFloat()
            return if (x >= 0f) limited else -limited
        }
    }
}
