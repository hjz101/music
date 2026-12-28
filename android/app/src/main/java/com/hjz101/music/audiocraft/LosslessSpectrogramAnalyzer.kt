package com.hjz101.music.audiocraft

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import com.hjz101.music.dsp.Radix2Fft
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Authenticity verdict derived from STFT spectral cutoff & container analysis.
 */
enum class LosslessAuthenticityVerdict(
    val displayTitle: String,
    val summary: String
) {
    HI_RES_AUTHENTIC(
        displayTitle = "真 Hi-Res 母带级无损",
        summary = "频谱有效高频延伸超过 22 kHz，保留丰富超高频谐波信息，符合高解析母带特征。"
    ),
    CD_LOSSLESS_AUTHENTIC(
        displayTitle = "真 CD 级无损音源",
        summary = "频谱在 20 kHz 以上仍具自然衰减与高频细节，无明显低通硬切痕迹。"
    ),
    SUSPECTED_320K_TRANSCODE(
        displayTitle = "疑似 320kbps 有损转无损",
        summary = "频谱在 18–20 kHz 区间出现明显断崖式低通滤波截断，疑似 MP3 320k/AAC 重封装。"
    ),
    SUSPECTED_LOW_BITRATE_TRANSCODE(
        displayTitle = "疑似低码率 (128k/192k) 假无损",
        summary = "有效高频在 17.5 kHz 以下即彻底截断，属于典型的低码率有损音源升频伪装。"
    ),
    LOSSY_SOURCE(
        displayTitle = "有损压缩音源",
        summary = "容器本身为有损编码格式，已测得其心理声学低通截止频率供参考。"
    ),
    INCONCLUSIVE(
        displayTitle = "频谱信息不足",
        summary = "音频时长过短、电平过低或为纯低频素材，无法给出可靠无损真伪判定。"
    )
}

/**
 * Result of STFT spectrogram analysis.
 *
 * @property sampleRateHz Audio sample rate in Hz.
 * @property nyquistHz Nyquist frequency (`sampleRateHz / 2.0`).
 * @property durationSec Analyzed or total audio duration in seconds.
 * @property fileExtension Lowercase source extension (e.g. "flac", "wav", "mp3").
 * @property fftSize Radix-2 FFT window length used.
 * @property frequencyBinCount Number of vertical spectrogram rows rendered.
 * @property columns Normalized 0f..1f magnitude values per time column (`columns[timeIdx][freqRow]`).
 * @property dbMatrix Raw dBFS values per time column (`dbMatrix[timeIdx][freqRow]`, typically -100..0 dB).
 * @property estimatedCutoffHz Detected effective upper spectral cutoff frequency in Hz.
 * @property energyAbove16kDb Mean spectral energy (dBFS) across 16–20 kHz.
 * @property energyAbove20kDb Mean spectral energy (dBFS) across 20 kHz–Nyquist.
 * @property verdict Authenticity classification.
 */
data class SpectrogramAnalysisResult(
    val sampleRateHz: Int,
    val nyquistHz: Double,
    val durationSec: Double,
    val fileExtension: String,
    val fftSize: Int,
    val frequencyBinCount: Int,
    val columns: List<FloatArray>,
    val dbMatrix: List<FloatArray>,
    val estimatedCutoffHz: Double,
    val energyAbove16kDb: Double,
    val energyAbove20kDb: Double,
    val verdict: LosslessAuthenticityVerdict
)

/**
 * Pure-Kotlin WAV PCM header & sample reader (supports 8/16/24/32-bit PCM & 32-bit IEEE float WAV)
 * usable both on Android and in pure JVM unit tests.
 */
internal data class DecodedMonoAudio(
    val samples: FloatArray,
    val sampleRateHz: Int,
    val originalChannels: Int,
    val durationSec: Double
)

/**
 * Pure-Kotlin Radix-2 STFT Spectrogram Analyzer with Hann windowing and spectral cutoff detection.
 *
 * Decodes WAV files directly in pure Kotlin, and decodes compressed/lossless containers
 * (FLAC, MP3, M4A, AAC, OGG, OPUS) on Android via [MediaExtractor] + [MediaCodec] on [Dispatchers.IO].
 */
object LosslessSpectrogramAnalyzer {

    private val LOSSY_EXTENSIONS = setOf("mp3", "aac", "m4a", "ogg", "opus", "wma", "amr")
    private const val MIN_DB = -96f
    private const val MAX_DB = 0f
    private const val DEFAULT_TARGET_COLUMNS = 64
    private const val DEFAULT_DISPLAY_ROWS = 96
    internal const val PCM_ENCODING_8BIT = AudioFormat.ENCODING_PCM_8BIT
    internal const val PCM_ENCODING_16BIT = AudioFormat.ENCODING_PCM_16BIT
    internal const val PCM_ENCODING_FLOAT = AudioFormat.ENCODING_PCM_FLOAT
    internal const val PCM_ENCODING_24BIT_PACKED = 21 // AudioFormat.ENCODING_PCM_24BIT_PACKED (API 31+)
    internal const val PCM_ENCODING_32BIT = 22 // AudioFormat.ENCODING_PCM_32BIT (API 31+)

    /**
     * Decodes an interleaved MediaCodec PCM [ByteBuffer] (8/16/24-bit packed/32-bit int or 32-bit
     * IEEE float) directly into mono float PCM frames in [out] starting at [outOffset].
     */
    internal fun decodePcmBufferToMonoFloats(
        buffer: ByteBuffer,
        channelCount: Int,
        pcmEncoding: Int,
        out: FloatArray,
        outOffset: Int,
        maxFrames: Int
    ): Int {
        val dup = buffer.slice().order(ByteOrder.LITTLE_ENDIAN)
        val chCount = channelCount.coerceAtLeast(1)
        val bps = when (pcmEncoding) {
            PCM_ENCODING_8BIT -> 1
            PCM_ENCODING_16BIT -> 2
            PCM_ENCODING_24BIT_PACKED -> 3
            PCM_ENCODING_32BIT, PCM_ENCODING_FLOAT -> 4
            else -> 2
        }
        val availableFrames = dup.remaining() / (bps * chCount)
        val frames = min(availableFrames, min(maxFrames, out.size - outOffset)).coerceAtLeast(0)
        for (f in 0 until frames) {
            var sum = 0f
            for (ch in 0 until chCount) {
                val sample = when (pcmEncoding) {
                    PCM_ENCODING_FLOAT -> {
                        val v = dup.float
                        if (v.isFinite()) v else 0f
                    }
                    PCM_ENCODING_24BIT_PACKED -> {
                        val b0 = dup.get().toInt() and 0xFF
                        val b1 = dup.get().toInt() and 0xFF
                        val b2 = dup.get().toInt()
                        ((b2 shl 16) or (b1 shl 8) or b0) / 8388608f
                    }
                    PCM_ENCODING_32BIT -> (dup.int / 2147483648.0).toFloat()
                    PCM_ENCODING_8BIT -> ((dup.get().toInt() and 0xFF) - 128) / 128f
                    else -> dup.short / 32768f
                }
                sum += sample
            }
            out[outOffset + f] = (sum / chCount.toFloat()).coerceIn(-1f, 1f)
        }
        return frames
    }

    /**
     * Analyzes a local audio [File] on [Dispatchers.IO].
     * WAV files use the pure-Kotlin reader; other formats use Android MediaExtractor/MediaCodec.
     */
    suspend fun analyzeFile(
        file: File,
        targetColumns: Int = DEFAULT_TARGET_COLUMNS,
        displayRows: Int = DEFAULT_DISPLAY_ROWS
    ): SpectrogramAnalysisResult = withContext(Dispatchers.IO) {
        require(file.exists() && file.length() > 0L) { "音频文件不存在或为空：${file.name}" }
        val ext = file.extension.lowercase().ifBlank { "pcm" }
        val decoded = if (ext == "wav" || looksLikeWav(file)) {
            readWavAsMono(file)
        } else {
            decodeWithMediaCodec(filePath = file.absolutePath, context = null, uri = null)
        }
        analyzePcm(
            monoSamples = decoded.samples,
            sampleRateHz = decoded.sampleRateHz,
            fileExtension = ext,
            totalDurationSec = decoded.durationSec,
            targetColumns = targetColumns,
            displayRows = displayRows
        )
    }

    /**
     * Analyzes an Android content/file [Uri] on [Dispatchers.IO].
     */
    suspend fun analyzeUri(
        context: Context,
        uri: Uri,
        fileExtension: String = "audio",
        targetColumns: Int = DEFAULT_TARGET_COLUMNS,
        displayRows: Int = DEFAULT_DISPLAY_ROWS
    ): SpectrogramAnalysisResult = withContext(Dispatchers.IO) {
        val ext = fileExtension.lowercase().ifBlank { "audio" }
        val decoded = if (uri.scheme == "file" && uri.path != null) {
            val f = File(uri.path!!)
            if (ext == "wav" || looksLikeWav(f)) readWavAsMono(f)
            else decodeWithMediaCodec(filePath = f.absolutePath, context = null, uri = null)
        } else {
            decodeWithMediaCodec(filePath = null, context = context, uri = uri)
        }
        analyzePcm(
            monoSamples = decoded.samples,
            sampleRateHz = decoded.sampleRateHz,
            fileExtension = ext,
            totalDurationSec = decoded.durationSec,
            targetColumns = targetColumns,
            displayRows = displayRows
        )
    }

    /**
     * Pure-Kotlin STFT analysis over normalized mono float PCM samples (-1f..+1f).
     * Directly callable in JVM unit tests with zero Android dependencies.
     */
    fun analyzePcm(
        monoSamples: FloatArray,
        sampleRateHz: Int,
        fileExtension: String = "flac",
        totalDurationSec: Double? = null,
        targetColumns: Int = DEFAULT_TARGET_COLUMNS,
        displayRows: Int = DEFAULT_DISPLAY_ROWS
    ): SpectrogramAnalysisResult {
        require(sampleRateHz > 0) { "采样率必须大于 0" }
        val fftSize = if (sampleRateHz > 48_000) 4096 else 2048
        val halfBins = fftSize / 2
        val nyquistHz = sampleRateHz / 2.0
        val durationSec = totalDurationSec ?: (monoSamples.size.toDouble() / sampleRateHz.toDouble())
        val ext = fileExtension.lowercase()

        if (monoSamples.size < fftSize / 2) {
            return SpectrogramAnalysisResult(
                sampleRateHz = sampleRateHz,
                nyquistHz = nyquistHz,
                durationSec = durationSec,
                fileExtension = ext,
                fftSize = fftSize,
                frequencyBinCount = displayRows,
                columns = emptyList(),
                dbMatrix = emptyList(),
                estimatedCutoffHz = 0.0,
                energyAbove16kDb = MIN_DB.toDouble(),
                energyAbove20kDb = MIN_DB.toDouble(),
                verdict = LosslessAuthenticityVerdict.INCONCLUSIVE
            )
        }

        // Precompute Hann window: w[n] = 0.5 * (1 - cos(2*pi*n / (N - 1)))
        val hann = FloatArray(fftSize) { n ->
            (0.5 * (1.0 - cos(2.0 * PI * n / (fftSize - 1)))).toFloat()
        }
        // Coherent gain of Hann window is 0.5; single-sided scale = 2 / (N * 0.5) = 4 / N
        val magScale = 4.0 / fftSize.toDouble()

        val maxStart = (monoSamples.size - fftSize).coerceAtLeast(0)
        val columnCount = when {
            maxStart == 0 -> 1
            monoSamples.size <= fftSize * 4 -> ((maxStart / (fftSize / 4)) + 1).coerceIn(1, targetColumns)
            else -> targetColumns.coerceIn(8, 128)
        }

        val real = FloatArray(fftSize)
        val imag = FloatArray(fftSize)
        val fullSpectrumCols = ArrayList<FloatArray>(columnCount)
        val displayDbCols = ArrayList<FloatArray>(columnCount)
        val displayNormCols = ArrayList<FloatArray>(columnCount)

        for (c in 0 until columnCount) {
            val start = if (columnCount == 1) 0 else ((c.toLong() * maxStart.toLong()) / (columnCount - 1).toLong()).toInt()
            for (i in 0 until fftSize) {
                val sampleIdx = start + i
                val s = if (sampleIdx < monoSamples.size) monoSamples[sampleIdx] else 0f
                real[i] = s * hann[i]
                imag[i] = 0f
            }

            Radix2Fft.fftInPlace(real, imag, inverse = false)

            val binDb = FloatArray(halfBins)
            for (b in 0 until halfBins) {
                val re = real[b].toDouble()
                val im = imag[b].toDouble()
                val mag = sqrt(re * re + im * im) * magScale
                val db = (20.0 * log10(max(mag, 1e-6))).toFloat().coerceIn(MIN_DB, MAX_DB)
                binDb[b] = db
            }
            fullSpectrumCols.add(binDb)

            // Downsample frequency bins into displayRows via local peak-preserving pooling
            val rows = displayRows.coerceIn(16, halfBins)
            val rowDb = FloatArray(rows)
            val rowNorm = FloatArray(rows)
            for (r in 0 until rows) {
                val b0 = (r * halfBins) / rows
                val b1 = (((r + 1) * halfBins) / rows).coerceAtLeast(b0 + 1).coerceAtMost(halfBins)
                var maxVal = MIN_DB
                for (b in b0 until b1) {
                    if (binDb[b] > maxVal) maxVal = binDb[b]
                }
                rowDb[r] = maxVal
                rowNorm[r] = ((maxVal - MIN_DB) / (MAX_DB - MIN_DB)).coerceIn(0f, 1f)
            }
            displayDbCols.add(rowDb)
            displayNormCols.add(rowNorm)
        }

        // Compute per-bin 90th-percentile energy across time frames so transient cymbals and steady tones both register
        val p90BinDb = FloatArray(halfBins)
        val scratch = FloatArray(columnCount)
        val p90Index = ((columnCount - 1) * 0.90).roundToInt().coerceIn(0, columnCount - 1)
        for (b in 0 until halfBins) {
            for (c in 0 until columnCount) {
                scratch[c] = fullSpectrumCols[c][b]
            }
            scratch.sort()
            p90BinDb[b] = scratch[p90Index]
        }

        val binHz = sampleRateHz.toDouble() / fftSize.toDouble()
        val energy16kTo20k = meanBandDb(p90BinDb, binHz, 16_000.0, min(20_000.0, nyquistHz))
        val energyAbove20k = meanBandDb(p90BinDb, binHz, 20_000.0, nyquistHz)

        var peakDb = MIN_DB
        for (b in 1 until halfBins) {
            if (p90BinDb[b] > peakDb) peakDb = p90BinDb[b]
        }

        if (peakDb < -64f) {
            return SpectrogramAnalysisResult(
                sampleRateHz = sampleRateHz,
                nyquistHz = nyquistHz,
                durationSec = durationSec,
                fileExtension = ext,
                fftSize = fftSize,
                frequencyBinCount = displayDbCols.first().size,
                columns = displayNormCols,
                dbMatrix = displayDbCols,
                estimatedCutoffHz = 0.0,
                energyAbove16kDb = energy16kTo20k,
                energyAbove20kDb = energyAbove20k,
                verdict = LosslessAuthenticityVerdict.INCONCLUSIVE
            )
        }

        // Adaptive threshold relative to signal peak (Hann sidelobes drop >38 dB beyond +-3 bins)
        val activeThresholdDb = max(peakDb - 38f, -68f)

        // Walk downward from Nyquist to find highest sustained/tonal spectral bin above threshold
        var cutoffBin = 0
        for (b in (halfBins - 1) downTo 1) {
            val valDb = p90BinDb[b]
            if (valDb >= activeThresholdDb) {
                cutoffBin = b
                break
            }
        }
        val estimatedCutoffHz = (cutoffBin * binHz).coerceIn(0.0, nyquistHz)

        val verdict = classifyAuthenticity(
            estimatedCutoffHz = estimatedCutoffHz,
            sampleRateHz = sampleRateHz,
            energyAbove16kDb = energy16kTo20k,
            energyAbove20kDb = energyAbove20k,
            fileExtension = ext
        )

        return SpectrogramAnalysisResult(
            sampleRateHz = sampleRateHz,
            nyquistHz = nyquistHz,
            durationSec = durationSec,
            fileExtension = ext,
            fftSize = fftSize,
            frequencyBinCount = displayDbCols.first().size,
            columns = displayNormCols,
            dbMatrix = displayDbCols,
            estimatedCutoffHz = estimatedCutoffHz,
            energyAbove16kDb = energy16kTo20k,
            energyAbove20kDb = energyAbove20k,
            verdict = verdict
        )
    }

    internal fun classifyAuthenticity(
        estimatedCutoffHz: Double,
        sampleRateHz: Int,
        energyAbove16kDb: Double,
        energyAbove20kDb: Double,
        fileExtension: String
    ): LosslessAuthenticityVerdict {
        if (fileExtension.lowercase() in LOSSY_EXTENSIONS) {
            return LosslessAuthenticityVerdict.LOSSY_SOURCE
        }
        if (estimatedCutoffHz <= 0.0) {
            return LosslessAuthenticityVerdict.INCONCLUSIVE
        }
        return when {
            sampleRateHz > 48_000 && estimatedCutoffHz > 22_000.0 ->
                LosslessAuthenticityVerdict.HI_RES_AUTHENTIC
            estimatedCutoffHz > 22_000.0 ->
                LosslessAuthenticityVerdict.HI_RES_AUTHENTIC
            estimatedCutoffHz >= 20_000.0 || (energyAbove20kDb > -65.0 && estimatedCutoffHz >= 19_800.0) ->
                LosslessAuthenticityVerdict.CD_LOSSLESS_AUTHENTIC
            estimatedCutoffHz >= 17_500.0 || (energyAbove16kDb > -65.0 && estimatedCutoffHz >= 17_200.0) ->
                LosslessAuthenticityVerdict.SUSPECTED_320K_TRANSCODE
            else ->
                LosslessAuthenticityVerdict.SUSPECTED_LOW_BITRATE_TRANSCODE
        }
    }

    private fun meanBandDb(binDb: FloatArray, binHz: Double, lowHz: Double, highHz: Double): Double {
        if (highHz <= lowHz) return MIN_DB.toDouble()
        val start = (lowHz / binHz).toInt().coerceIn(1, binDb.lastIndex)
        val end = (highHz / binHz).toInt().coerceIn(start, binDb.lastIndex)
        if (end < start) return MIN_DB.toDouble()
        var sum = 0.0
        for (b in start..end) sum += binDb[b]
        return sum / (end - start + 1)
    }

    internal fun looksLikeWav(file: File): Boolean {
        if (!file.exists() || file.length() < 12) return false
        return runCatching {
            RandomAccessFile(file, "r").use { raf ->
                val header = ByteArray(12)
                raf.readFully(header)
                header[0] == 'R'.code.toByte() &&
                    header[1] == 'I'.code.toByte() &&
                    header[2] == 'F'.code.toByte() &&
                    header[3] == 'F'.code.toByte() &&
                    header[8] == 'W'.code.toByte() &&
                    header[9] == 'A'.code.toByte() &&
                    header[10] == 'V'.code.toByte() &&
                    header[11] == 'E'.code.toByte()
            }
        }.getOrDefault(false)
    }

    /**
     * Pure-Kotlin WAV reader (PCM 8/16/24/32-bit and IEEE float 32-bit) that downmixes to mono float PCM.
     * Caps memory usage for very long WAV files by reading at most [maxFramesToLoad] evenly spaced samples
     * or full stream when shorter than cap.
     */
    internal fun readWavAsMono(file: File, maxFramesToLoad: Int = 48_000 * 60): DecodedMonoAudio {
        RandomAccessFile(file, "r").use { raf ->
            val fileLen = raf.length()
            require(fileLen >= 44) { "无效 WAV 文件（文件过小）" }

            val riff = ByteArray(12)
            raf.readFully(riff)
            require(String(riff, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                String(riff, 8, 4, Charsets.US_ASCII) == "WAVE") { "非标准 RIFF/WAVE 文件" }

            var audioFormat = 1
            var channels = 1
            var sampleRate = 44_100
            var bitsPerSample = 16
            var dataOffset = -1L
            var dataSize = 0L

            val chunkHeader = ByteArray(8)
            while (raf.filePointer + 8 <= fileLen) {
                raf.readFully(chunkHeader)
                val id = String(chunkHeader, 0, 4, Charsets.US_ASCII)
                val size = ByteBuffer.wrap(chunkHeader, 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
                val bodyPos = raf.filePointer
                when (id) {
                    "fmt " -> {
                        val fmtBytes = ByteArray(size.coerceAtMost(64).toInt())
                        raf.readFully(fmtBytes)
                        val bb = ByteBuffer.wrap(fmtBytes).order(ByteOrder.LITTLE_ENDIAN)
                        audioFormat = bb.short.toInt() and 0xFFFF
                        channels = (bb.short.toInt() and 0xFFFF).coerceAtLeast(1)
                        sampleRate = bb.int.coerceAtLeast(8_000)
                        bb.int // byteRate
                        bb.short // blockAlign
                        bitsPerSample = (bb.short.toInt() and 0xFFFF).coerceAtLeast(8)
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

            require(dataOffset >= 0 && dataSize > 0) { "WAV 文件缺少 data 音频数据块" }
            val bytesPerSample = (bitsPerSample / 8).coerceAtLeast(1)
            val frameBytes = bytesPerSample * channels
            val totalFrames = (dataSize / frameBytes).toInt().coerceAtLeast(0)
            val durationSec = totalFrames.toDouble() / sampleRate.toDouble()

            val framesToRead = min(totalFrames, maxFramesToLoad)
            val mono = FloatArray(framesToRead)
            raf.seek(dataOffset)

            val chunkFrames = 4096
            val rawBuf = ByteArray(chunkFrames * frameBytes)
            var outIdx = 0
            while (outIdx < framesToRead) {
                val batch = min(chunkFrames, framesToRead - outIdx)
                val bytesNeeded = batch * frameBytes
                val read = raf.read(rawBuf, 0, bytesNeeded)
                if (read <= 0) break
                val actualFrames = read / frameBytes
                for (f in 0 until actualFrames) {
                    var sum = 0f
                    val base = f * frameBytes
                    for (ch in 0 until channels) {
                        val off = base + ch * bytesPerSample
                        sum += decodeSample(rawBuf, off, bitsPerSample, audioFormat)
                    }
                    mono[outIdx++] = (sum / channels.toFloat()).coerceIn(-1f, 1f)
                }
            }
            val trimmed = if (outIdx == mono.size) mono else mono.copyOf(outIdx)
            return DecodedMonoAudio(trimmed, sampleRate, channels, durationSec)
        }
    }

    private fun decodeSample(buf: ByteArray, offset: Int, bitsPerSample: Int, audioFormat: Int): Float {
        return when {
            audioFormat == 3 && bitsPerSample == 32 -> {
                val bits = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    ((buf[offset + 3].toInt() and 0xFF) shl 24)
                Float.fromBits(bits)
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
                val v = (b2 shl 16) or (b1 shl 8) or b0
                v / 8388608f
            }
            bitsPerSample == 32 -> {
                val v = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    (buf[offset + 3].toInt() shl 24)
                (v / 2147483648.0).toFloat()
            }
            else -> 0f
        }
    }

    /**
     * Decodes a compressed or lossless container via Android [MediaExtractor] + [MediaCodec]
     * into mono float PCM (capped at ~45 seconds of audio to stay fast and memory-safe).
     */
    private fun decodeWithMediaCodec(
        filePath: String?,
        context: Context?,
        uri: Uri?,
        maxDurationSecToDecode: Double = 45.0
    ): DecodedMonoAudio {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            when {
                context != null && uri != null -> extractor.setDataSource(context, uri, null)
                filePath != null -> extractor.setDataSource(filePath)
                else -> error("缺少有效音频路径或 Uri")
            }

            var audioTrackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME).orEmpty()
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    format = fmt
                    break
                }
            }
            require(audioTrackIndex >= 0 && format != null) { "未在文件中找到音频轨道" }
            extractor.selectTrack(audioTrackIndex)

            val mime = format.getString(MediaFormat.KEY_MIME)!!
            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8_000)
            var channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var pcmEncoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                format.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                PCM_ENCODING_16BIT
            }
            val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            val maxSamples = (sampleRate * maxDurationSecToDecode).toInt().coerceIn(8192, 4_500_000)

            // If track is long, start slightly past silent intro (~15% into song) for representative spectrogram
            if (durationUs > 45_000_000L) {
                extractor.seekTo((durationUs * 0.15).toLong(), MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            }

            codec = MediaCodec.createDecoderByType(mime).apply {
                configure(format, null, null, 0)
                start()
            }

            val outSamples = FloatArray(min(maxSamples, (sampleRate * 30).coerceAtLeast(16384)))
            var written = 0
            val info = MediaCodec.BufferInfo()
            var sawInputEos = false
            var sawOutputEos = false

            while (!sawOutputEos && written < outSamples.size) {
                if (!sawInputEos) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        val size = extractor.readSampleData(inBuf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            sawInputEos = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = codec.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8_000)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channelCount = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            written += decodePcmBufferToMonoFloats(
                                buffer = outBuf,
                                channelCount = channelCount,
                                pcmEncoding = pcmEncoding,
                                out = outSamples,
                                outOffset = written,
                                maxFrames = outSamples.size - written
                            )
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            sawOutputEos = true
                        }
                    }
                }
            }

            val finalSamples = if (written == outSamples.size) outSamples else outSamples.copyOf(written)
            val durationSec = if (durationUs > 0) durationUs / 1_000_000.0 else finalSamples.size.toDouble() / sampleRate.toDouble()
            return DecodedMonoAudio(finalSamples, sampleRate, channelCount, durationSec)
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }

    /**
     * Maps normalized 0..1 intensity to an Inferno RGB triple (each 0f..1f).
     */
    fun infernoColorRgb(normalizedValue: Float): Triple<Float, Float, Float> {
        val t = normalizedValue.coerceIn(0f, 1f)
        return when {
            t < 0.25f -> {
                val p = t / 0.25f
                Triple(0.02f + 0.26f * p, 0.01f + 0.04f * p, 0.06f + 0.36f * p)
            }
            t < 0.50f -> {
                val p = (t - 0.25f) / 0.25f
                Triple(0.28f + 0.44f * p, 0.05f + 0.13f * p, 0.42f + 0.03f * p)
            }
            t < 0.75f -> {
                val p = (t - 0.50f) / 0.25f
                Triple(0.72f + 0.25f * p, 0.18f + 0.38f * p, 0.45f - 0.35f * p)
            }
            else -> {
                val p = (t - 0.75f) / 0.25f
                Triple(0.97f + 0.03f * p, 0.56f + 0.42f * p, 0.10f + 0.55f * p)
            }
        }
    }
}
