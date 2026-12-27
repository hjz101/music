package com.hjz101.music.dsp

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
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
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
     * Measures integrated LUFS, RMS dBFS, and true peak from stereo (or mono when right==null) float PCM.
     */
    fun analyzePcm(
        left: FloatArray,
        right: FloatArray?,
        sampleRate: Int,
        frameCount: Int = left.size
    ): LoudnessMeasurement {
        val sr = sampleRate.coerceAtLeast(8_000)
        val count = min(frameCount, if (right != null) min(left.size, right.size) else left.size)
        if (count <= 0) {
            return LoudnessMeasurement(-70.0, -96.0, 0.0, -120.0, 0.0)
        }

        val (shelfL, hpL) = createKWeightingPair(sr.toDouble())
        val (shelfR, hpR) = createKWeightingPair(sr.toDouble())

        var rawSumSq = 0.0
        var truePeak = 0.0
        var prevL = 0f
        var prevR = 0f

        // 100 ms hop sub-blocks so 4 consecutive sub-blocks form a 400 ms BS.1770 gating block (75% overlap).
        val hopSamples = max(1, (sr * 0.1).roundToInt())
        val hopEnergies = ArrayList<Double>(count / hopSamples + 2)
        var accEnergy = 0.0
        var accSamples = 0

        for (i in 0 until count) {
            val rawL = left[i]
            val rawR = right?.get(i) ?: rawL
            val al = abs(rawL).toDouble()
            val ar = abs(rawR).toDouble()
            if (al > truePeak) truePeak = al
            if (ar > truePeak) truePeak = ar
            // Simple 2x midpoint inter-sample peak estimation
            val midL = abs(0.5 * (prevL + rawL))
            val midR = abs(0.5 * (prevR + rawR))
            if (midL > truePeak) truePeak = midL
            if (midR > truePeak) truePeak = midR
            prevL = rawL
            prevR = rawR

            rawSumSq += if (right != null) 0.5 * (rawL * rawL + rawR * rawR) else (rawL * rawL).toDouble()

            val kwL = hpL.process(shelfL.process(rawL)).toDouble()
            val kwR = if (right != null) hpR.process(shelfR.process(rawR)).toDouble() else 0.0
            // BS.1770-4 channel weights G_L = G_R = 1.0 (sum across channels)
            accEnergy += if (right != null) (kwL * kwL + kwR * kwR) else (kwL * kwL)
            accSamples++

            if (accSamples >= hopSamples) {
                hopEnergies.add(accEnergy / accSamples)
                accEnergy = 0.0
                accSamples = 0
            }
        }
        if (accSamples > 0) {
            hopEnergies.add(accEnergy / accSamples)
        }

        val rms = sqrt(rawSumSq / count)
        val rmsDbfs = if (rms > 1e-9) 20.0 * log10(rms) else -96.0
        val truePeakDbtp = if (truePeak > 1e-9) 20.0 * log10(truePeak) else -120.0
        val durationSec = count.toDouble() / sr

        // Form 400 ms gating blocks (windows of 4 hops)
        val blockEnergies = ArrayList<Double>()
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
    private val pcmDecoder: suspend (File) -> DecodedStereoPcm = { defaultDecodeFileToPcm(it) }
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
                val measurement = existing ?: run {
                    val pcm = pcmDecoder(item.file)
                    EbuR128LoudnessEstimator.analyzePcm(pcm.left, pcm.right, pcm.sampleRate)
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
        /**
         * Decodes WAV directly in pure Kotlin (works on JVM & Android) or falls back to
         * Android MediaExtractor + MediaCodec for compressed local files (FLAC/MP3/M4A/OGG).
         */
        fun defaultDecodeFileToPcm(file: File): DecodedStereoPcm {
            if (file.extension.equals("wav", ignoreCase = true)) {
                val ir = WavIrLoader.loadFromBytes(file.readBytes(), name = file.name, maxDurationSec = 600.0)
                return DecodedStereoPcm(ir.left, ir.right, ir.sampleRate)
            }
            return decodeViaMediaCodec(file)
        }

        private fun decodeViaMediaCodec(file: File): DecodedStereoPcm {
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
                val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)

                codec = MediaCodec.createDecoderByType(mime).apply {
                    configure(format, null, null, 0)
                    start()
                }
                val leftList = ArrayList<Float>(sampleRate * 10)
                val rightList = ArrayList<Float>(sampleRate * 10)
                val info = MediaCodec.BufferInfo()
                var inEos = false
                var outEos = false
                val maxFrames = sampleRate * 300 // cap 5 minutes for fast batch scan

                while (!outEos && leftList.size < maxFrames) {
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
                    if (outIdx >= 0) {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            val dup = outBuf.duplicate().order(ByteOrder.LITTLE_ENDIAN)
                            dup.position(info.offset)
                            dup.limit(info.offset + info.size)
                            val frames = info.size / (2 * channels)
                            for (f in 0 until frames) {
                                val l = dup.short.toFloat() / 32768f
                                val r = if (channels == 2) dup.short.toFloat() / 32768f else l
                                leftList.add(l)
                                rightList.add(r)
                            }
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outEos = true
                    }
                }
                return DecodedStereoPcm(leftList.toFloatArray(), rightList.toFloatArray(), sampleRate)
            } finally {
                runCatching { codec?.stop() }
                runCatching { codec?.release() }
                extractor.release()
            }
        }
    }
}
