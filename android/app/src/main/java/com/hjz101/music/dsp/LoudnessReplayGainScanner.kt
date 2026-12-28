package com.hjz101.music.dsp

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tan

@Serializable
enum class ReplayGainMode(val displayName: String) {
    OFF("关闭"),
    TRACK("单曲响度"),
    ALBUM("专辑响度")
}

@Serializable
data class LoudnessSettings(
    val mode: ReplayGainMode = ReplayGainMode.TRACK,
    val targetLufs: Double = DEFAULT_TARGET_LUFS,
    val preventClipping: Boolean = true,
    val fallbackPreampDb: Double = 0.0
) {
    fun normalized(): LoudnessSettings = copy(
        targetLufs = targetLufs.coerceIn(MIN_TARGET_LUFS, MAX_TARGET_LUFS),
        fallbackPreampDb = fallbackPreampDb.coerceIn(-6.0, 6.0)
    )

    companion object {
        const val DEFAULT_TARGET_LUFS = -14.0
        const val MIN_TARGET_LUFS = -24.0
        const val MAX_TARGET_LUFS = -6.0
        val SUPPORTED_PRESETS = listOf(-23.0, -18.0, -16.0, -14.0, -12.0, -11.0)
    }
}

@Serializable
data class LoudnessMeasurement(
    val integratedLufs: Double,
    val rmsDbfs: Double,
    val truePeakLinear: Double,
    val truePeakDbtp: Double,
    val durationSec: Double,
    val analyzedAtMs: Long = System.currentTimeMillis()
) {
    /**
     * Computes ReplayGain compensation in dB to reach [targetLufs], optionally limited to avoid clipping.
     */
    fun computeGainDb(
        targetLufs: Double = LoudnessSettings.DEFAULT_TARGET_LUFS,
        preventClipping: Boolean = true
    ): Double {
        if (!integratedLufs.isFinite() || integratedLufs <= -69.5) return 0.0
        val clampedTarget = targetLufs.coerceIn(LoudnessSettings.MIN_TARGET_LUFS, LoudnessSettings.MAX_TARGET_LUFS)
        var gain = clampedTarget - integratedLufs
        if (preventClipping && truePeakLinear > 1e-9) {
            val maxSafeGain = -20.0 * log10(truePeakLinear)
            if (maxSafeGain.isFinite()) {
                gain = min(gain, maxSafeGain)
            }
        }
        return gain.coerceIn(-12.0, 12.0)
    }
}

/**
 * EBU R128 / ITU-R BS.1770-4 K-weighted integrated loudness estimator.
 */
object EbuR128LoudnessEstimator {
    private const val ABSOLUTE_GATE_LUFS = -70.0
    private const val RELATIVE_GATE_OFFSET_LU = 10.0

    /**
     * Designs the two-stage ITU-R BS.1770-4 K-weighting cascade for arbitrary [sampleRate]:
     * Stage 1: High-shelf (+4 dB around 1681.97 Hz simulating acoustic head diffraction).
     * Stage 2: Revised Low-frequency B-weighting (RLB) 2nd-order high-pass (~38.135 Hz).
     */
    private fun createKWeightingPair(sampleRate: Double): Pair<RbjBiquadFilter, RbjBiquadFilter> {
        val sr = sampleRate.coerceAtLeast(8_000.0)
        // Stage 1: Exact BS.1770-4 analog pre-filter bilinear transform
        val f0Shelf = 1681.974450955533
        val gDb = 3.999843853973347
        val qShelf = 0.7071752369554196
        val kShelf = tan(PI * f0Shelf / sr)
        val vh = 10.0.pow(gDb / 20.0)
        val vb = vh.pow(0.4996667741545416)
        val a0S = 1.0 + kShelf / qShelf + kShelf * kShelf
        val preShelf = RbjBiquadFilter(
            b0 = (vh + vb * kShelf / qShelf + kShelf * kShelf) / a0S,
            b1 = 2.0 * (kShelf * kShelf - vh) / a0S,
            b2 = (vh - vb * kShelf / qShelf + kShelf * kShelf) / a0S,
            a1 = 2.0 * (kShelf * kShelf - 1.0) / a0S,
            a2 = (1.0 - kShelf / qShelf + kShelf * kShelf) / a0S
        )

        // Stage 2: Exact BS.1770-4 RLB high-pass bilinear transform
        val f0Hp = 38.13547087602444
        val qHp = 0.5003270373238773
        val kHp = tan(PI * f0Hp / sr)
        val a0H = 1.0 + kHp / qHp + kHp * kHp
        val rlbHp = RbjBiquadFilter(
            b0 = 1.0 / a0H,
            b1 = -2.0 / a0H,
            b2 = 1.0 / a0H,
            a1 = 2.0 * (kHp * kHp - 1.0) / a0H,
            a2 = (1.0 - kHp / qHp + kHp * kHp) / a0H
        )
        return preShelf to rlbHp
    }

    /**
     * Streaming ITU-R BS.1770-4 / EBU R128 K-weighted 100ms hop-energy accumulator.
     * Consumes arbitrary chunks of PCM in O(duration_sec) memory (~10 doubles/sec) with zero
     * full-track PCM buffering.
     */
    class StreamingAccumulator(
        sampleRate: Int,
        channelCount: Int
    ) {
        val sampleRate: Int = sampleRate.coerceAtLeast(8_000)
        val channelCount: Int = channelCount.coerceAtLeast(1)

        private val kFilters = Array(this.channelCount) { createKWeightingPair(this.sampleRate.toDouble()) }
        private val channelWeights = DoubleArray(this.channelCount) { ch ->
            when {
                this.channelCount == 6 && ch == 3 -> 0.0 // LFE excluded by BS.1770-4
                this.channelCount >= 5 && ch >= 4 -> 1.4125375446227544 // +1.5 dB surround weight
                else -> 1.0
            }
        }
        private val prevSamples = FloatArray(this.channelCount)
        private val hopSamples = max(1, (this.sampleRate * 0.1).roundToInt())
        private val hopEnergies = ArrayList<Double>(256)

        private var rawSumSq = 0.0
        private var truePeak = 0.0
        private var accEnergy = 0.0
        private var accSamples = 0
        private var totalFrames = 0L

        fun feedFrame(samples: FloatArray, count: Int = channelCount) {
            val chLimit = min(channelCount, count)
            var frameRawSq = 0.0
            var frameKwEnergy = 0.0
            for (ch in 0 until chLimit) {
                val raw = samples[ch].let { if (it.isFinite()) it else 0f }
                val absRaw = abs(raw).toDouble()
                if (absRaw > truePeak) truePeak = absRaw
                val mid = abs(0.5 * (prevSamples[ch] + raw))
                if (mid > truePeak) truePeak = mid
                prevSamples[ch] = raw

                frameRawSq += (raw * raw).toDouble()
                val w = channelWeights[ch]
                if (w > 0.0) {
                    val (shelf, hp) = kFilters[ch]
                    val kw = hp.process(shelf.process(raw)).toDouble()
                    frameKwEnergy += w * kw * kw
                }
            }
            rawSumSq += frameRawSq / chLimit.toDouble()
            accEnergy += frameKwEnergy
            accSamples++
            totalFrames++
            if (accSamples >= hopSamples) {
                hopEnergies.add(accEnergy / accSamples)
                accEnergy = 0.0
                accSamples = 0
            }
        }

        fun feedStereoArrays(left: FloatArray, right: FloatArray?, frameCount: Int) {
            val n = min(frameCount, if (right != null) min(left.size, right.size) else left.size)
            val frame = FloatArray(channelCount)
            for (i in 0 until n) {
                frame[0] = left[i]
                if (channelCount >= 2) {
                    frame[1] = right?.get(i) ?: left[i]
                }
                feedFrame(frame, channelCount)
            }
        }

        fun finish(): LoudnessMeasurement {
            if (totalFrames <= 0L) {
                return LoudnessMeasurement(-70.0, -96.0, 0.0, -120.0, 0.0)
            }
            if (accSamples > 0) {
                hopEnergies.add(accEnergy / accSamples)
                accEnergy = 0.0
                accSamples = 0
            }

            val rms = sqrt(rawSumSq / totalFrames.toDouble())
            val rmsDbfs = if (rms > 1e-9) 20.0 * log10(rms) else -96.0
            val truePeakDbtp = if (truePeak > 1e-9) 20.0 * log10(truePeak) else -120.0
            val durationSec = totalFrames.toDouble() / sampleRate.toDouble()

            // Form 400 ms gating blocks (windows of 4 hops)
            val blockEnergies = ArrayList<Double>(max(1, hopEnergies.size))
            if (hopEnergies.size >= 4) {
                for (i in 0..hopEnergies.size - 4) {
                    val z = 0.25 * (hopEnergies[i] + hopEnergies[i + 1] + hopEnergies[i + 2] + hopEnergies[i + 3])
                    blockEnergies.add(z)
                }
            } else if (hopEnergies.isNotEmpty()) {
                blockEnergies.add(hopEnergies.average())
            }

            // Step 1: Absolute gate at -70 LUFS
            val absThresholdZ = 10.0.pow((ABSOLUTE_GATE_LUFS + 0.691) / 10.0)
            val aboveAbs = blockEnergies.filter { it >= absThresholdZ }
            if (aboveAbs.isEmpty()) {
                return LoudnessMeasurement(-70.0, rmsDbfs, truePeak, truePeakDbtp, durationSec)
            }

            // Step 2: Relative gate at (ungated mean - 10 LU)
            val ungatedMean = aboveAbs.average()
            val ungatedLufs = -0.691 + 10.0 * log10(ungatedMean.coerceAtLeast(1e-12))
            val relThresholdZ = 10.0.pow(((ungatedLufs - RELATIVE_GATE_OFFSET_LU) + 0.691) / 10.0)
            val aboveRel = aboveAbs.filter { it >= relThresholdZ }
            val finalMean = if (aboveRel.isNotEmpty()) aboveRel.average() else ungatedMean
            val integratedLufs = (-0.691 + 10.0 * log10(finalMean.coerceAtLeast(1e-12))).coerceIn(-70.0, 0.0)

            return LoudnessMeasurement(
                integratedLufs = integratedLufs,
                rmsDbfs = rmsDbfs,
                truePeakLinear = truePeak,
                truePeakDbtp = truePeakDbtp,
                durationSec = durationSec
            )
        }
    }

    /**
     * Measures integrated LUFS, RMS dBFS, and true peak from stereo (or mono when right==null) float PCM.
     */
    fun analyzePcm(
        left: FloatArray,
        right: FloatArray?,
        sampleRate: Int,
        frameCount: Int = left.size
    ): LoudnessMeasurement {
        val count = min(frameCount, if (right != null) min(left.size, right.size) else left.size)
        if (count <= 0) {
            return LoudnessMeasurement(-70.0, -96.0, 0.0, -120.0, 0.0)
        }
        val acc = StreamingAccumulator(sampleRate, if (right != null) 2 else 1)
        acc.feedStereoArrays(left, right, count)
        return acc.finish()
    }

    /**
     * Combines multiple track measurements into an album-wide duration-weighted integrated loudness.
     */
    fun aggregateAlbum(tracks: List<LoudnessMeasurement>): LoudnessMeasurement {
        if (tracks.isEmpty()) return LoudnessMeasurement(-70.0, -96.0, 0.0, -120.0, 0.0)
        var totalWeight = 0.0
        var weightedEnergy = 0.0
        var weightedRmsEnergy = 0.0
        var maxPeak = 0.0
        var totalDur = 0.0
        for (m in tracks) {
            val w = m.durationSec.coerceAtLeast(1.0)
            totalWeight += w
            totalDur += m.durationSec
            weightedEnergy += w * 10.0.pow((m.integratedLufs + 0.691) / 10.0)
            weightedRmsEnergy += w * 10.0.pow(m.rmsDbfs / 10.0)
            maxPeak = max(maxPeak, m.truePeakLinear)
        }
        val albumLufs = (-0.691 + 10.0 * log10((weightedEnergy / totalWeight).coerceAtLeast(1e-12))).coerceIn(-70.0, 0.0)
        val albumRms = (10.0 * log10((weightedRmsEnergy / totalWeight).coerceAtLeast(1e-12))).coerceIn(-96.0, 0.0)
        val peakDbtp = if (maxPeak > 1e-9) 20.0 * log10(maxPeak) else -120.0
        return LoudnessMeasurement(
            integratedLufs = albumLufs,
            rmsDbfs = albumRms,
            truePeakLinear = maxPeak,
            truePeakDbtp = peakDbtp,
            durationSec = totalDur
        )
    }
}

// ==================== Persistent ReplayGain Store ====================

@Serializable
private data class ReplayGainStorePayload(
    val settings: LoudnessSettings = LoudnessSettings(),
    val tracks: Map<String, LoudnessMeasurement> = emptyMap(),
    val albums: Map<String, LoudnessMeasurement> = emptyMap(),
    val trackToAlbum: Map<String, String> = emptyMap()
)

class ReplayGainStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "replaygain_lufs_store.json")
    private val lock = Any()

    private val _settings = MutableStateFlow(LoudnessSettings())
    val settings: StateFlow<LoudnessSettings> = _settings.asStateFlow()

    private val _trackMeasurements = MutableStateFlow<Map<String, LoudnessMeasurement>>(emptyMap())
    val trackMeasurements: StateFlow<Map<String, LoudnessMeasurement>> = _trackMeasurements.asStateFlow()

    private val _albumMeasurements = MutableStateFlow<Map<String, LoudnessMeasurement>>(emptyMap())
    val albumMeasurements: StateFlow<Map<String, LoudnessMeasurement>> = _albumMeasurements.asStateFlow()

    private var trackToAlbumMap: MutableMap<String, String> = mutableMapOf()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val payload = json.decodeFromString<ReplayGainStorePayload>(file.readText())
                _settings.value = payload.settings.normalized()
                _trackMeasurements.value = payload.tracks
                _albumMeasurements.value = payload.albums
                trackToAlbumMap = payload.trackToAlbum.toMutableMap()
            }
        }
    }

    fun updateSettings(transform: (LoudnessSettings) -> LoudnessSettings) {
        synchronized(lock) {
            _settings.value = transform(_settings.value).normalized()
            persistLocked()
        }
    }

    fun saveTrackMeasurement(trackKey: String, measurement: LoudnessMeasurement, albumKey: String? = null) {
        synchronized(lock) {
            val next = _trackMeasurements.value.toMutableMap()
            next[trackKey] = measurement
            _trackMeasurements.value = next
            if (!albumKey.isNullOrBlank()) {
                trackToAlbumMap[trackKey] = albumKey
            }
            persistLocked()
        }
    }

    fun saveAlbumMeasurement(albumKey: String, measurement: LoudnessMeasurement) {
        synchronized(lock) {
            val next = _albumMeasurements.value.toMutableMap()
            next[albumKey] = measurement
            _albumMeasurements.value = next
            persistLocked()
        }
    }

    fun getTrackMeasurement(trackKey: String): LoudnessMeasurement? =
        _trackMeasurements.value[trackKey]

    fun getAlbumMeasurement(albumKey: String): LoudnessMeasurement? =
        _albumMeasurements.value[albumKey]

    /**
     * Resolves the effective ReplayGain dB to feed into `XinranAudioProcessor.config.replayGainDb`.
     */
    fun resolvePlaybackGainDb(trackKey: String, albumKey: String? = null): Float {
        val cfg = _settings.value
        if (cfg.mode == ReplayGainMode.OFF) return 0f
        val effectiveAlbumKey = albumKey ?: synchronized(lock) { trackToAlbumMap[trackKey] }
        val chosen = when (cfg.mode) {
            ReplayGainMode.ALBUM -> effectiveAlbumKey?.let { _albumMeasurements.value[it] } ?: _trackMeasurements.value[trackKey]
            ReplayGainMode.TRACK -> _trackMeasurements.value[trackKey]
            ReplayGainMode.OFF -> null
        }
        return chosen?.computeGainDb(cfg.targetLufs, cfg.preventClipping)?.toFloat()
            ?: cfg.fallbackPreampDb.toFloat()
    }

    fun clearAll() {
        synchronized(lock) {
            _trackMeasurements.value = emptyMap()
            _albumMeasurements.value = emptyMap()
            trackToAlbumMap.clear()
            persistLocked()
        }
    }

    private fun persistLocked() {
        val payload = ReplayGainStorePayload(
            settings = _settings.value,
            tracks = _trackMeasurements.value,
            albums = _albumMeasurements.value,
            trackToAlbum = trackToAlbumMap.toMap()
        )
        runCatching { file.writeText(json.encodeToString(payload)) }
    }
}

// ==================== Batch Album Loudness Scan Runner ====================

data class BatchScanItem(
    val trackKey: String,
    val title: String,
    val albumKey: String,
    val file: File
)

data class BatchScanProgress(
    val isRunning: Boolean = false,
    val totalCount: Int = 0,
    val completedCount: Int = 0,
    val currentTitle: String = "",
    val failedCount: Int = 0,
    val lastError: String? = null
) {
    val fraction: Float get() = if (totalCount > 0) (completedCount.toFloat() / totalCount).coerceIn(0f, 1f) else 0f
}

data class DecodedStereoPcm(
    val left: FloatArray,
    val right: FloatArray?,
    val sampleRate: Int
)

class BatchAlbumLoudnessScanner(
    private val store: ReplayGainStore,
    private val pcmDecoder: (suspend (File) -> DecodedStereoPcm)? = null
) {
    private val _progress = MutableStateFlow(BatchScanProgress())
    val progress: StateFlow<BatchScanProgress> = _progress.asStateFlow()

    suspend fun scanBatch(
        items: List<BatchScanItem>,
        forceRescan: Boolean = false
    ): Map<String, LoudnessMeasurement> = withContext(Dispatchers.IO) {
        if (items.isEmpty()) return@withContext emptyMap()
        _progress.value = BatchScanProgress(isRunning = true, totalCount = items.size)

        val results = mutableMapOf<String, LoudnessMeasurement>()
        val byAlbum = mutableMapOf<String, MutableList<LoudnessMeasurement>>()
        var completed = 0
        var failed = 0
        var lastError: String? = null

        for (item in items) {
            _progress.value = BatchScanProgress(
                isRunning = true,
                totalCount = items.size,
                completedCount = completed,
                currentTitle = item.title,
                failedCount = failed,
                lastError = lastError
            )
            try {
                val existing = if (!forceRescan) store.getTrackMeasurement(item.trackKey) else null
                val measurement = existing ?: if (pcmDecoder != null) {
                    val pcm = pcmDecoder.invoke(item.file)
                    EbuR128LoudnessEstimator.analyzePcm(pcm.left, pcm.right, pcm.sampleRate)
                } else {
                    analyzeFileStreaming(item.file)
                }
                store.saveTrackMeasurement(item.trackKey, measurement, item.albumKey)
                results[item.trackKey] = measurement
                byAlbum.getOrPut(item.albumKey) { mutableListOf() }.add(measurement)
            } catch (ce: CancellationException) {
                _progress.value = _progress.value.copy(isRunning = false)
                throw ce
            } catch (t: Throwable) {
                failed++
                lastError = t.message
            }
            completed++
        }

        for ((albumKey, list) in byAlbum) {
            if (list.isNotEmpty()) {
                val albumMeasurement = EbuR128LoudnessEstimator.aggregateAlbum(list)
                store.saveAlbumMeasurement(albumKey, albumMeasurement)
            }
        }

        _progress.value = BatchScanProgress(
            isRunning = false,
            totalCount = items.size,
            completedCount = completed,
            currentTitle = "",
            failedCount = failed,
            lastError = lastError
        )
        results
    }

    companion object {
        private const val ENCODING_PCM_24BIT_PACKED = 21
        private const val ENCODING_PCM_32BIT = 22

        /**
         * Measures loudness directly via chunked streaming without loading full tracks into RAM
         * and without energy normalization.
         */
        fun analyzeFileStreaming(file: File): LoudnessMeasurement {
            if (file.extension.equals("wav", ignoreCase = true) || looksLikeWav(file)) {
                return analyzeWavFileStreaming(file)
            }
            return analyzeViaMediaCodecStreaming(file)
        }

        /**
         * Streaming WAV PCM loudness analyzer supporting 8/16/24/32-bit integer PCM and 32-bit IEEE float.
         */
        fun analyzeWavFileStreaming(file: File): LoudnessMeasurement {
            require(file.exists() && file.isFile) { "WAV 文件不存在：${file.path}" }
            RandomAccessFile(file, "r").use { raf ->
                val fileLen = raf.length()
                require(fileLen >= 44L) { "WAV 文件头长度不足" }
                val riffHdr = ByteArray(12)
                raf.readFully(riffHdr)
                require(
                    String(riffHdr, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                        String(riffHdr, 8, 4, Charsets.US_ASCII) == "WAVE"
                ) { "仅支持标准 RIFF/WAVE 文件" }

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
                            // WAVE_FORMAT_EXTENSIBLE (0xFFFE): read actual subformat code (1=PCM, 3=IEEE Float)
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
                val totalFrames = dataSize / frameBytes.toLong()
                require(totalFrames > 0L) { "WAV 文件无有效音频帧" }

                val accumulator = EbuR128LoudnessEstimator.StreamingAccumulator(sampleRate, channels)
                val chunkFrames = 4096
                val rawBuf = ByteArray(chunkFrames * frameBytes)
                val frameFloats = FloatArray(channels)
                raf.seek(dataOffset)
                var remainingBytes = totalFrames * frameBytes.toLong()
                while (remainingBytes > 0L) {
                    val toRead = min(rawBuf.size.toLong(), remainingBytes).toInt()
                    val alignedToRead = (toRead / frameBytes) * frameBytes
                    if (alignedToRead <= 0) break
                    val read = raf.read(rawBuf, 0, alignedToRead)
                    if (read <= 0) break
                    remainingBytes -= read.toLong()
                    val frames = read / frameBytes
                    for (f in 0 until frames) {
                        val base = f * frameBytes
                        for (ch in 0 until channels) {
                            frameFloats[ch] = decodeWavSample(rawBuf, base + ch * bytesPerSample, bitsPerSample, audioFormat)
                        }
                        accumulator.feedFrame(frameFloats, channels)
                    }
                }
                return accumulator.finish()
            }
        }

        private fun looksLikeWav(file: File): Boolean {
            if (!file.exists() || file.length() < 12L) return false
            return runCatching {
                RandomAccessFile(file, "r").use { raf ->
                    val hdr = ByteArray(12)
                    raf.readFully(hdr)
                    String(hdr, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                        String(hdr, 8, 4, Charsets.US_ASCII) == "WAVE"
                }
            }.getOrDefault(false)
        }

        private fun decodeWavSample(buf: ByteArray, offset: Int, bitsPerSample: Int, audioFormat: Int): Float =
            when {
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

        internal fun feedPcmBufferToAccumulator(
            buffer: ByteBuffer,
            channelCount: Int,
            pcmEncoding: Int,
            accumulator: EbuR128LoudnessEstimator.StreamingAccumulator
        ): Int {
            val dup = buffer.slice().order(ByteOrder.LITTLE_ENDIAN)
            val bps = when (pcmEncoding) {
                AudioFormat.ENCODING_PCM_8BIT -> 1
                AudioFormat.ENCODING_PCM_16BIT -> 2
                ENCODING_PCM_24BIT_PACKED -> 3
                ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
                else -> 2
            }
            val chCount = channelCount.coerceAtLeast(1)
            val frames = dup.remaining() / (bps * chCount)
            if (frames <= 0) return 0
            val frame = FloatArray(chCount)
            for (f in 0 until frames) {
                for (ch in 0 until chCount) {
                    frame[ch] = when (pcmEncoding) {
                        AudioFormat.ENCODING_PCM_FLOAT -> dup.float
                        ENCODING_PCM_24BIT_PACKED -> {
                            val b0 = dup.get().toInt() and 0xFF
                            val b1 = dup.get().toInt() and 0xFF
                            val b2 = dup.get().toInt()
                            ((b2 shl 16) or (b1 shl 8) or b0) / 8388608f
                        }
                        ENCODING_PCM_32BIT -> (dup.int / 2147483648.0).toFloat()
                        AudioFormat.ENCODING_PCM_8BIT -> ((dup.get().toInt() and 0xFF) - 128) / 128f
                        else -> dup.short / 32768f
                    }
                }
                accumulator.feedFrame(frame, chCount)
            }
            return frames
        }

        private fun analyzeViaMediaCodecStreaming(file: File): LoudnessMeasurement {
            val extractor = MediaExtractor()
            var codec: MediaCodec? = null
            try {
                extractor.setDataSource(file.absolutePath)
                var trackIndex = -1
                var format: MediaFormat? = null
                for (i in 0 until extractor.trackCount) {
                    val f = extractor.getTrackFormat(i)
                    if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                        trackIndex = i
                        format = f
                        break
                    }
                }
                require(trackIndex >= 0 && format != null) { "未找到音频轨道" }
                extractor.selectTrack(trackIndex)
                val mime = format.getString(MediaFormat.KEY_MIME)!!
                var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8_000)
                var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                var pcmEncoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                    format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                } else {
                    AudioFormat.ENCODING_PCM_16BIT
                }

                codec = MediaCodec.createDecoderByType(mime).apply {
                    configure(format, null, null, 0)
                    start()
                }

                var accumulator: EbuR128LoudnessEstimator.StreamingAccumulator? = null
                val info = MediaCodec.BufferInfo()
                var inEos = false
                var outEos = false
                var decodedFrames = 0L
                val maxFrames = sampleRate.toLong() * 1800L // up to 30 min streaming, O(1) RAM

                while (!outEos && decodedFrames < maxFrames) {
                    if (!inEos) {
                        val inIdx = codec.dequeueInputBuffer(10_000)
                        if (inIdx >= 0) {
                            val inBuf = codec.getInputBuffer(inIdx)!!
                            val sz = extractor.readSampleData(inBuf, 0)
                            if (sz < 0) {
                                codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inEos = true
                            } else {
                                codec.queueInputBuffer(inIdx, 0, sz, extractor.sampleTime, 0)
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
                                channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                            }
                            if (outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                            if (decodedFrames == 0L) {
                                accumulator = EbuR128LoudnessEstimator.StreamingAccumulator(sampleRate, channels)
                            }
                        }
                        outIdx >= 0 -> {
                            val outBuf = codec.getOutputBuffer(outIdx)
                            if (outBuf != null && info.size > 0) {
                                val acc = accumulator ?: EbuR128LoudnessEstimator.StreamingAccumulator(sampleRate, channels)
                                    .also { accumulator = it }
                                outBuf.position(info.offset)
                                outBuf.limit(info.offset + info.size)
                                decodedFrames += feedPcmBufferToAccumulator(outBuf, channels, pcmEncoding, acc).toLong()
                            }
                            codec.releaseOutputBuffer(outIdx, false)
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outEos = true
                        }
                    }
                }
                return accumulator?.finish() ?: LoudnessMeasurement(-70.0, -96.0, 0.0, -120.0, 0.0)
            } finally {
                runCatching { codec?.stop() }
                runCatching { codec?.release() }
                runCatching { extractor.release() }
            }
        }
    }
}
