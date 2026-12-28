package com.hjz101.music.audiocraft

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import com.hjz101.music.dsp.DspConfig
import com.hjz101.music.dsp.ParametricEqBand
import com.hjz101.music.dsp.ParametricEqPreset
import com.hjz101.music.dsp.ParametricFilterType
import com.hjz101.music.dsp.XinranAudioProcessor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.coroutines.coroutineContext
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tanh

// ==================== 1. Karaoke DSP & Pitch Models ====================

enum class KaraokeReverbPreset(
    val displayName: String,
    val defaultWetMix: Float,
    val feedback: Float,
    val damping: Float
) {
    DRY("原声干声", 0.0f, 0.0f, 0.5f),
    KTV_BOOTH("KTV 包厢", 0.30f, 0.72f, 0.35f),
    STUDIO("录音棚", 0.18f, 0.58f, 0.45f),
    CONCERT_HALL("演唱会大厅", 0.46f, 0.84f, 0.25f)
}

data class VocalPitchSample(
    val frequencyHz: Double,
    val midiNote: Double,
    val noteName: String,
    val centsOffset: Double
)

data class KaraokeRecordingItem(
    val file: File,
    val title: String,
    val durationMs: Long,
    val createdAtMs: Long
)

data class KaraokeUiState(
    val hasMicPermission: Boolean = false,
    val isMonitoring: Boolean = false,
    val isRecording: Boolean = false,
    val isPlayingPreview: Boolean = false,
    val vocalAttenuationEnabled: Boolean = true,
    val micGain: Float = 1.25f, // 0.25f .. 3.0f
    val reverbPreset: KaraokeReverbPreset = KaraokeReverbPreset.KTV_BOOTH,
    val reverbWetMix: Float = KaraokeReverbPreset.KTV_BOOTH.defaultWetMix,
    val micLevel: Float = 0f, // 0f .. 1f normalized RMS
    val micDb: Float = -60f,
    val recordingElapsedMs: Long = 0L,
    val previewPositionMs: Long = 0L,
    val previewDurationMs: Long = 0L,
    val latestPitch: VocalPitchSample? = null,
    val pitchStabilityScore: Int = 0,
    val lastRecording: KaraokeRecordingItem? = null,
    val recordings: List<KaraokeRecordingItem> = emptyList(),
    val errorMessage: String? = null
)

// ==================== 2. Pure-Kotlin Vocal Reverb & Gain DSP ====================

/**
 * Pure-Kotlin real-time Schroeder vocal reverb + mic gain + gentle noise gate + soft limiter.
 * Zero allocations on the per-sample path.
 */
class KaraokeVocalDspChain(
    sampleRateHz: Int = 44_100
) {
    @Volatile
    var micGain: Float = 1.25f

    @Volatile
    var reverbWetMix: Float = 0.30f

    @Volatile
    var preset: KaraokeReverbPreset = KaraokeReverbPreset.KTV_BOOTH

    private val combDelays: Array<FloatArray>
    private val combIndices: IntArray
    private val combFilterStore: FloatArray

    private val allpassDelays: Array<FloatArray>
    private val allpassIndices: IntArray

    private var gateEnvelope = 0f

    init {
        val scale = sampleRateHz / 44_100.0
        val combLengths = intArrayOf(1116, 1188, 1277, 1356).map { max(16, (it * scale).roundToInt()) }
        val allpassLengths = intArrayOf(225, 556).map { max(16, (it * scale).roundToInt()) }

        combDelays = Array(combLengths.size) { i -> FloatArray(combLengths[i]) }
        combIndices = IntArray(combLengths.size)
        combFilterStore = FloatArray(combLengths.size)

        allpassDelays = Array(allpassLengths.size) { i -> FloatArray(allpassLengths[i]) }
        allpassIndices = IntArray(allpassLengths.size)
    }

    fun reset() {
        combDelays.forEach { it.fill(0f) }
        combIndices.fill(0)
        combFilterStore.fill(0f)
        allpassDelays.forEach { it.fill(0f) }
        allpassIndices.fill(0)
        gateEnvelope = 0f
    }

    /**
     * Processes mono 16-bit PCM samples in-place, returning the normalized RMS level (0f..1f).
     */
    fun processBlockInPlace(pcm16: ShortArray, count: Int = pcm16.size): Float {
        if (count <= 0) return 0f
        val gain = micGain.coerceIn(0.25f, 3.0f)
        val activePreset = preset
        val wet = if (activePreset == KaraokeReverbPreset.DRY) 0f else reverbWetMix.coerceIn(0f, 0.75f)
        val dry = 1f - wet * 0.45f
        val fb = activePreset.feedback.coerceIn(0f, 0.88f)
        val damp1 = activePreset.damping.coerceIn(0.05f, 0.85f)
        val damp2 = 1f - damp1

        var sumSq = 0.0
        for (i in 0 until count) {
            val raw = pcm16[i] / 32768f
            // Gentle noise gate for room floor suppression (-54 dB)
            val absIn = abs(raw)
            val targetGate = if (absIn > 0.002f) 1f else 0f
            val coeff = if (targetGate > gateEnvelope) 0.12f else 0.004f
            gateEnvelope += coeff * (targetGate - gateEnvelope)

            val driven = raw * gain * gateEnvelope
            sumSq += (driven * driven).toDouble()

            var out = driven
            if (wet > 0.001f) {
                var combSum = 0f
                for (c in combDelays.indices) {
                    val buf = combDelays[c]
                    val idx = combIndices[c]
                    val delayed = buf[idx]
                    combFilterStore[c] = delayed * damp2 + combFilterStore[c] * damp1
                    buf[idx] = driven * 0.25f + combFilterStore[c] * fb
                    combIndices[c] = if (idx + 1 >= buf.size) 0 else idx + 1
                    combSum += delayed
                }
                var ap = combSum
                for (a in allpassDelays.indices) {
                    val buf = allpassDelays[a]
                    val idx = allpassIndices[a]
                    val delayed = buf[idx]
                    val nextVal = ap + delayed * 0.5f
                    buf[idx] = nextVal
                    ap = delayed - ap * 0.5f
                    allpassIndices[a] = if (idx + 1 >= buf.size) 0 else idx + 1
                }
                out = driven * dry + ap * wet
            }

            // Soft tanh limiter prevents digital clipping
            val limited = tanh(out.toDouble()).toFloat().coerceIn(-0.999f, 0.999f)
            pcm16[i] = (limited * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
        }

        val rms = sqrt(sumSq / count.toDouble()).toFloat()
        return rms.coerceIn(0f, 1f)
    }
}

// ==================== 3. Backing Vocal Attenuation (Mid/Side + XinranAudioProcessor) ====================

/**
 * Pure-Kotlin stereo Mid/Side vocal attenuator that suppresses center-panned lead vocals
 * while preserving low-end bass warmth (< ~180 Hz) and hard-panned stereo accompaniment.
 */
object StereoVocalAttenuator {

    fun processStereoInterleavedInPlace(
        interleavedStereo: FloatArray,
        sampleRateHz: Int = 44_100,
        attenuationStrength: Float = 0.85f
    ) {
        val strength = attenuationStrength.coerceIn(0f, 1f)
        if (strength <= 0.001f || interleavedStereo.size < 2) return

        // Simple 1-pole low-pass on Mid channel at ~180 Hz to retain kick drum & bass guitar
        val alpha = (2.0 * kotlin.math.PI * 180.0 / sampleRateHz.toDouble()).toFloat().coerceIn(0.005f, 0.35f)
        var midLp = 0f

        var i = 0
        while (i + 1 < interleavedStereo.size) {
            val l = interleavedStereo[i]
            val r = interleavedStereo[i + 1]
            val mid = 0.5f * (l + r)
            val side = 0.5f * (l - r)

            midLp += alpha * (mid - midLp)
            val midHigh = mid - midLp
            val attenuatedMid = midLp + midHigh * (1f - strength)

            interleavedStereo[i] = (attenuatedMid + side).coerceIn(-1f, 1f)
            interleavedStereo[i + 1] = (attenuatedMid - side).coerceIn(-1f, 1f)
            i += 2
        }
    }

    /**
     * Builds a [DspConfig] overlay for [XinranAudioProcessor] that attenuates the vocal presence
     * band (500 Hz – 4 kHz) while keeping bass and air intact for sing-along accompaniment.
     */
    fun buildVocalAttenuationDspConfig(base: DspConfig): DspConfig {
        val vocalCutGains = listOf(1.0, 0.5, -1.5, -5.0, -10.5, -13.0, -13.0, -10.0, -3.5, 0.5)
        val bands = ParametricEqPreset.ISO_10_FREQUENCIES_HZ.mapIndexed { idx, freq ->
            ParametricEqBand(
                frequencyHz = freq,
                q = 1.41,
                gainDb = vocalCutGains[idx],
                filterType = when (idx) {
                    0 -> ParametricFilterType.LOW_SHELF
                    9 -> ParametricFilterType.HIGH_SHELF
                    else -> ParametricFilterType.PEAKING
                },
                enabled = true
            )
        }
        return base.copy(
            enabled = true,
            eqEnabled = true,
            eqPreset = ParametricEqPreset.CUSTOM,
            bands = bands
        )
    }
}

// ==================== 4. Real-Time Autocorrelation Pitch Estimator ====================

object VocalPitchEstimator {
    private val NOTE_NAMES = arrayOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")

    /**
     * Estimates human vocal pitch (80 Hz – 1000 Hz) via normalized autocorrelation.
     * Returns null for silence or unvoiced noise.
     */
    fun estimate(samples: ShortArray, count: Int = samples.size, sampleRateHz: Int = 44_100): VocalPitchSample? {
        if (count < 512 || sampleRateHz <= 0) return null
        val n = min(count, 2048)

        var energy = 0.0
        for (i in 0 until n) {
            val s = samples[i] / 32768.0
            energy += s * s
        }
        val rms = sqrt(energy / n)
        if (rms < 0.015) return null

        val minLag = (sampleRateHz / 1000.0).roundToInt().coerceAtLeast(12)
        val maxLag = (sampleRateHz / 80.0).roundToInt().coerceAtMost(n / 2 - 1)
        if (maxLag <= minLag) return null

        var maxCorr = 0.0
        val corrValues = DoubleArray(maxLag + 1)

        for (lag in minLag..maxLag) {
            var num = 0.0
            var denA = 0.0
            var denB = 0.0
            val len = n - lag
            var i = 0
            while (i < len) {
                val a = samples[i] / 32768.0
                val b = samples[i + lag] / 32768.0
                num += a * b
                denA += a * a
                denB += b * b
                i += 2
            }
            val denom = sqrt(denA * denB)
            val corr = if (denom > 1e-9) num / denom else 0.0
            corrValues[lag] = corr
            if (corr > maxCorr) {
                maxCorr = corr
            }
        }

        if (maxCorr < 0.55) return null

        // Select the earliest local peak >= 92% of global max to avoid sub-harmonic octave errors
        val peakThreshold = max(0.55, maxCorr * 0.92)
        var bestLag = -1
        for (lag in (minLag + 1) until maxLag) {
            val c = corrValues[lag]
            if (c >= peakThreshold && c >= corrValues[lag - 1] && c >= corrValues[lag + 1]) {
                bestLag = lag
                break
            }
        }
        if (bestLag <= minLag || bestLag >= maxLag) return null

        // Parabolic interpolation around peak lag for sub-sample frequency accuracy
        val y0 = corrValues[bestLag - 1]
        val y1 = corrValues[bestLag]
        val y2 = corrValues[bestLag + 1]
        val denom = (y0 - 2.0 * y1 + y2)
        val shift = if (abs(denom) > 1e-9) 0.5 * (y0 - y2) / denom else 0.0
        val refinedLag = (bestLag + shift.coerceIn(-0.5, 0.5)).coerceAtLeast(1.0)
        val freqHz = sampleRateHz / refinedLag

        val midi = 69.0 + 12.0 * (ln(freqHz / 440.0) / ln(2.0))
        val nearestMidi = midi.roundToInt()
        val cents = (midi - nearestMidi) * 100.0
        val noteIdx = ((nearestMidi % 12) + 12) % 12
        val octave = (nearestMidi / 12) - 1
        val noteName = "${NOTE_NAMES[noteIdx]}$octave"

        return VocalPitchSample(
            frequencyHz = freqHz,
            midiNote = midi,
            noteName = noteName,
            centsOffset = cents
        )
    }

    fun stabilityScore(samples: List<VocalPitchSample>): Int {
        if (samples.isEmpty()) return 0
        val inTune = samples.count { abs(it.centsOffset) <= 28.0 }
        return ((inTune.toDouble() / samples.size.toDouble()) * 100.0).roundToInt().coerceIn(0, 100)
    }
}

// ==================== 5. Android Karaoke Sing-Along Engine ====================

/**
 * Full Karaoke Sing-Along capture, DSP, recording, backing vocal attenuation, and preview playback engine.
 *
 * Strictly checks `RECORD_AUDIO` runtime permission before touching [AudioRecord],
 * executes all audio capture and WAV disk I/O on [Dispatchers.IO], and cleanly restores
 * [XinranAudioProcessor] DSP state when closed.
 */
class KaraokeSingAlongEngine(
    private val context: Context,
    private val audioProcessor: XinranAudioProcessor? = null
) {
    companion object {
        const val SAMPLE_RATE_HZ = 44_100

        fun hasRecordAudioPermission(context: Context): Boolean =
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val dspChain = KaraokeVocalDspChain(SAMPLE_RATE_HZ)
    private val recordingsDir = File(context.filesDir, "karaoke_recordings").apply { mkdirs() }

    private val _uiState = MutableStateFlow(
        KaraokeUiState(
            hasMicPermission = hasRecordAudioPermission(context),
            recordings = scanRecordings()
        )
    )
    val uiState: StateFlow<KaraokeUiState> = _uiState.asStateFlow()

    private var captureJob: Job? = null
    private var previewPollJob: Job? = null
    private var previewPlayer: MediaPlayer? = null
    private var previousDspSnapshot: DspConfig? = null
    private val recentPitches = ArrayDeque<VocalPitchSample>()

    @Volatile
    private var writeToDiskActive = false

    @Volatile
    private var activeRecordingFile: File? = null

    fun refreshPermissionState(): Boolean {
        val granted = hasRecordAudioPermission(context)
        _uiState.value = _uiState.value.copy(
            hasMicPermission = granted,
            errorMessage = if (granted) null else _uiState.value.errorMessage
        )
        return granted
    }

    fun setMicGain(gain: Float) {
        val clamped = gain.coerceIn(0.25f, 3.0f)
        dspChain.micGain = clamped
        _uiState.value = _uiState.value.copy(micGain = clamped)
    }

    fun setReverbPreset(preset: KaraokeReverbPreset) {
        dspChain.preset = preset
        dspChain.reverbWetMix = preset.defaultWetMix
        _uiState.value = _uiState.value.copy(
            reverbPreset = preset,
            reverbWetMix = preset.defaultWetMix
        )
    }

    fun setReverbWetMix(wet: Float) {
        val clamped = wet.coerceIn(0f, 0.75f)
        dspChain.reverbWetMix = clamped
        _uiState.value = _uiState.value.copy(reverbWetMix = clamped)
    }

    /**
     * Toggles backing vocal attenuation via [XinranAudioProcessor] (snapshots & restores original DSP config).
     */
    fun setVocalAttenuationEnabled(enabled: Boolean) {
        val proc = audioProcessor
        if (proc != null) {
            if (enabled) {
                if (previousDspSnapshot == null) {
                    previousDspSnapshot = proc.config.value
                }
                proc.setConfig(StereoVocalAttenuator.buildVocalAttenuationDspConfig(proc.config.value))
            } else {
                previousDspSnapshot?.let { proc.setConfig(it) }
                previousDspSnapshot = null
            }
        }
        _uiState.value = _uiState.value.copy(vocalAttenuationEnabled = enabled)
    }

    /**
     * Starts live microphone capture (and optionally streams processed vocals into a WAV file).
     * Never crashes if `RECORD_AUDIO` permission has not been granted.
     */
    fun startSession(trackTitle: String, recordToFile: Boolean) {
        if (!refreshPermissionState()) {
            _uiState.value = _uiState.value.copy(
                errorMessage = "需要麦克风权限才能开启 K 歌跟唱与人声录制，请先授予录音权限。"
            )
            return
        }
        stopPreviewPlayback()
        if (captureJob?.isActive == true) {
            // Already capturing; only restart when upgrading from monitoring to disk recording
            if (!(recordToFile && !writeToDiskActive)) {
                return
            }
        }

        val outFile = if (recordToFile) {
            recordingsDir.mkdirs()
            val safeTitle = AudioClipExporter.sanitizeFileName(trackTitle, fallback = "ktv_vocal")
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            File(recordingsDir, "${safeTitle}_$stamp.wav")
        } else {
            null
        }

        val previousJob = captureJob
        writeToDiskActive = false

        _uiState.value = _uiState.value.copy(
            isMonitoring = true,
            isRecording = recordToFile,
            recordingElapsedMs = 0L,
            errorMessage = null
        )

        val newJob = scope.launch(Dispatchers.IO, start = CoroutineStart.LAZY) {
            previousJob?.cancelAndJoin()
            activeRecordingFile = outFile
            writeToDiskActive = recordToFile
            dspChain.reset()
            recentPitches.clear()
            runCaptureLoop(trackTitle, outFile)
        }
        captureJob = newJob
        newJob.start()
    }

    fun stopSession() {
        writeToDiskActive = false
        captureJob?.cancel()
        _uiState.value = _uiState.value.copy(
            isMonitoring = false,
            isRecording = false,
            micLevel = 0f,
            micDb = -60f
        )
    }

    fun togglePreviewPlayback(file: File? = _uiState.value.lastRecording?.file) {
        if (file == null || !file.exists()) return
        if (_uiState.value.isPlayingPreview) {
            stopPreviewPlayback()
            return
        }
        stopSession()
        scope.launch(Dispatchers.IO) {
            var mp: MediaPlayer? = null
            runCatching {
                val created = MediaPlayer()
                mp = created
                created.setDataSource(file.absolutePath)
                created.prepare()
                created.setOnCompletionListener {
                    stopPreviewPlayback()
                }
                created.start()
                previewPlayer = created
                _uiState.value = _uiState.value.copy(
                    isPlayingPreview = true,
                    previewDurationMs = created.duration.toLong().coerceAtLeast(0L),
                    previewPositionMs = 0L,
                    errorMessage = null
                )
                previewPollJob?.cancel()
                previewPollJob = scope.launch(Dispatchers.IO) {
                    while (isActive && previewPlayer?.isPlaying == true) {
                        val pos = runCatching { previewPlayer?.currentPosition?.toLong() ?: 0L }.getOrDefault(0L)
                        _uiState.value = _uiState.value.copy(previewPositionMs = pos)
                        delay(120L)
                    }
                }
            }.onFailure { err ->
                if (previewPlayer === mp) {
                    previewPlayer = null
                }
                runCatching { mp?.stop() }
                runCatching { mp?.release() }
                _uiState.value = _uiState.value.copy(
                    isPlayingPreview = false,
                    errorMessage = "录音回放失败：${err.message ?: "未知错误"}"
                )
            }
        }
    }

    fun stopPreviewPlayback() {
        previewPollJob?.cancel()
        previewPollJob = null
        val player = previewPlayer
        previewPlayer = null
        runCatching { player?.stop() }
        runCatching { player?.release() }
        _uiState.value = _uiState.value.copy(
            isPlayingPreview = false,
            previewPositionMs = 0L
        )
    }

    fun deleteRecording(item: KaraokeRecordingItem) {
        scope.launch(Dispatchers.IO) {
            if (_uiState.value.lastRecording?.file == item.file) {
                stopPreviewPlayback()
            }
            runCatching { item.file.delete() }
            val updated = scanRecordings()
            _uiState.value = _uiState.value.copy(
                recordings = updated,
                lastRecording = updated.firstOrNull()
            )
        }
    }

    fun release() {
        stopSession()
        stopPreviewPlayback()
        previousDspSnapshot?.let { snap ->
            audioProcessor?.setConfig(snap)
            previousDspSnapshot = null
        }
        scope.cancel()
    }

    @SuppressLint("MissingPermission")
    private suspend fun runCaptureLoop(trackTitle: String, outputFile: File?) {
        // Double-check permission right before AudioRecord instantiation
        if (!hasRecordAudioPermission(context)) {
            _uiState.value = _uiState.value.copy(
                hasMicPermission = false,
                isMonitoring = false,
                isRecording = false,
                errorMessage = "未获得麦克风录音权限"
            )
            return
        }

        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE_HZ,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuf <= 0) {
            _uiState.value = _uiState.value.copy(
                isMonitoring = false,
                isRecording = false,
                errorMessage = "当前设备不支持 44.1kHz 麦克风采集"
            )
            return
        }

        val bufferSize = max(minBuf * 2, 4096)
        var recorder: AudioRecord? = null
        var raf: RandomAccessFile? = null
        var totalPcmBytes = 0L
        val startMs = System.currentTimeMillis()

        try {
            recorder = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE_HZ,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                _uiState.value = _uiState.value.copy(
                    isMonitoring = false,
                    isRecording = false,
                    errorMessage = "麦克风初始化失败，可能正被其他应用占用"
                )
                return
            }

            if (outputFile != null) {
                outputFile.parentFile?.mkdirs()
                raf = RandomAccessFile(outputFile, "rw").apply {
                    setLength(0)
                    write(ByteArray(44)) // Placeholder RIFF/WAVE header
                }
            }

            recorder.startRecording()
            val frameBuf = ShortArray(2048)
            val byteBuf = ByteArray(frameBuf.size * 2)

            while (coroutineContext.isActive) {
                val read = recorder.read(frameBuf, 0, frameBuf.size)
                if (read <= 0) {
                    delay(10L)
                    continue
                }

                // Estimate vocal pitch on raw mic buffer before reverb smearing
                val pitch = VocalPitchEstimator.estimate(frameBuf, read, SAMPLE_RATE_HZ)
                if (pitch != null) {
                    recentPitches.addLast(pitch)
                    if (recentPitches.size > 120) recentPitches.removeFirst()
                }

                // Apply mic gain + vocal reverb + soft limiter
                val rms = dspChain.processBlockInPlace(frameBuf, read)
                val db = (20.0 * log10(max(rms.toDouble(), 1e-4))).toFloat().coerceIn(-60f, 0f)
                val visualLevel = ((db + 54f) / 54f).coerceIn(0f, 1f)

                if (raf != null && writeToDiskActive) {
                    val bb = ByteBuffer.wrap(byteBuf, 0, read * 2).order(ByteOrder.LITTLE_ENDIAN)
                    for (i in 0 until read) {
                        bb.putShort(frameBuf[i])
                    }
                    raf.write(byteBuf, 0, read * 2)
                    totalPcmBytes += read * 2L
                }

                val elapsed = System.currentTimeMillis() - startMs
                _uiState.value = _uiState.value.copy(
                    micLevel = visualLevel,
                    micDb = db,
                    recordingElapsedMs = if (outputFile != null) elapsed else 0L,
                    latestPitch = pitch,
                    pitchStabilityScore = VocalPitchEstimator.stabilityScore(recentPitches.toList())
                )
            }
        } catch (t: Throwable) {
            if (t !is kotlinx.coroutines.CancellationException) {
                _uiState.value = _uiState.value.copy(
                    errorMessage = "K 歌录音异常：${t.message ?: "请重试"}"
                )
            }
        } finally {
            runCatching { recorder?.stop() }
            runCatching { recorder?.release() }
            if (raf != null && outputFile != null) {
                try {
                    runCatching {
                        raf.seek(0)
                        raf.write(AudioClipExporter.buildWavHeader(totalPcmBytes, SAMPLE_RATE_HZ, 1, 16))
                    }
                } finally {
                    runCatching { raf.close() }
                }
                if (totalPcmBytes > 0L) {
                    val durationMs = (totalPcmBytes / 2L) * 1000L / SAMPLE_RATE_HZ.toLong()
                    val item = KaraokeRecordingItem(
                        file = outputFile,
                        title = trackTitle,
                        durationMs = durationMs,
                        createdAtMs = System.currentTimeMillis()
                    )
                    val refreshed = scanRecordings()
                    _uiState.value = _uiState.value.copy(
                        lastRecording = item,
                        recordings = refreshed
                    )
                } else {
                    runCatching { outputFile.delete() }
                }
            } else if (raf != null) {
                runCatching { raf.close() }
            }
            if (captureJob === coroutineContext[Job]) {
                _uiState.value = _uiState.value.copy(
                    isMonitoring = false,
                    isRecording = false,
                    micLevel = 0f,
                    micDb = -60f
                )
            }
        }
    }

    private fun scanRecordings(): List<KaraokeRecordingItem> {
        val files = recordingsDir.listFiles { f -> f.isFile && f.extension.equals("wav", ignoreCase = true) }
            ?: return emptyList()
        return files
            .sortedByDescending { it.lastModified() }
            .map { f ->
                val pcmBytes = (f.length() - 44L).coerceAtLeast(0L)
                val durMs = (pcmBytes / 2L) * 1000L / SAMPLE_RATE_HZ.toLong()
                KaraokeRecordingItem(
                    file = f,
                    title = f.nameWithoutExtension,
                    durationMs = durMs,
                    createdAtMs = f.lastModified()
                )
            }
    }
}
