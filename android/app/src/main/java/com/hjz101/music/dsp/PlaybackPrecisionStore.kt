package com.hjz101.music.dsp

import androidx.media3.common.PlaybackParameters
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

@Serializable
data class PitchShiftConfig(
    val semitones: Int = 0, // -12..+12
    val cents: Int = 0      // -50..+50
) {
    fun clamped(): PitchShiftConfig = copy(
        semitones = semitones.coerceIn(MIN_SEMITONES, MAX_SEMITONES),
        cents = cents.coerceIn(-50, 50)
    )

    val totalSemitones: Double get() = semitones + cents / 100.0

    val pitchMultiplier: Float get() = 2.0.pow(totalSemitones / 12.0).toFloat()

    val isNeutral: Boolean get() = semitones == 0 && cents == 0

    fun toPlaybackParameters(speed: Float = 1.0f): PlaybackParameters =
        PlaybackParameters(speed.coerceIn(0.5f, 3.0f), pitchMultiplier)

    fun formattedLabel(): String {
        val sign = if (totalSemitones > 0) "+" else ""
        return if (cents == 0) "$sign$semitones 半音" else String.format("%s%.2f 半音", sign, totalSemitones)
    }

    companion object {
        const val MIN_SEMITONES = -12
        const val MAX_SEMITONES = 12
    }
}

@Serializable
enum class SilenceTrimMode(val displayName: String) {
    GATE("柔和衰减"),
    COMPRESS("智能加速压缩"),
    SKIP("跳过静音段")
}

@Serializable
data class SilenceTrimConfig(
    val enabled: Boolean = false,
    val thresholdDb: Float = -48f,
    val minSilenceMs: Int = 350,
    val mode: SilenceTrimMode = SilenceTrimMode.GATE
) {
    fun clamped(): SilenceTrimConfig = copy(
        thresholdDb = thresholdDb.coerceIn(-70f, -20f),
        minSilenceMs = minSilenceMs.coerceIn(100, 3000)
    )
}

@Serializable
data class ChorusBookmark(
    val id: String = UUID.randomUUID().toString(),
    val trackKey: String,
    val label: String,
    val startMs: Long,
    val endMs: Long? = null,
    val energyScore: Float = 0f
)

// ==================== A-B Repeat State Machine ====================

sealed class AbRepeatPhase {
    data object Idle : AbRepeatPhase()
    data class MarkASet(val startMs: Long) : AbRepeatPhase()
    data class Looping(
        val startMs: Long,
        val endMs: Long,
        val completedLoops: Int = 0,
        val maxLoops: Int? = null
    ) : AbRepeatPhase()
}

sealed class AbRepeatAction {
    data object None : AbRepeatAction()
    data class SeekTo(val positionMs: Long) : AbRepeatAction()
    data object CompletedAllLoops : AbRepeatAction()
}

class AbRepeatStateMachine(val minLoopDurationMs: Long = 500L) {
    var phase: AbRepeatPhase = AbRepeatPhase.Idle
        private set

    private var awaitingSeekReset = false

    val startMs: Long?
        get() = when (val p = phase) {
            is AbRepeatPhase.Idle -> null
            is AbRepeatPhase.MarkASet -> p.startMs
            is AbRepeatPhase.Looping -> p.startMs
        }

    val endMs: Long?
        get() = (phase as? AbRepeatPhase.Looping)?.endMs

    val isLooping: Boolean get() = phase is AbRepeatPhase.Looping

    fun markA(positionMs: Long) {
        val safe = positionMs.coerceAtLeast(0L)
        awaitingSeekReset = false
        val current = phase
        phase = if (current is AbRepeatPhase.Looping && current.endMs - safe >= minLoopDurationMs) {
            current.copy(startMs = safe, completedLoops = 0)
        } else {
            AbRepeatPhase.MarkASet(safe)
        }
    }

    fun markB(positionMs: Long, maxLoops: Int? = null): Boolean {
        val safe = positionMs.coerceAtLeast(0L)
        val a = startMs ?: return false
        if (safe - a < minLoopDurationMs) return false
        val normalizedMax = maxLoops?.takeIf { it > 0 } ?: (phase as? AbRepeatPhase.Looping)?.maxLoops
        awaitingSeekReset = false
        phase = AbRepeatPhase.Looping(startMs = a, endMs = safe, completedLoops = 0, maxLoops = normalizedMax)
        return true
    }

    fun setRange(startMs: Long, endMs: Long, maxLoops: Int? = null): Boolean {
        val lo = min(startMs.coerceAtLeast(0L), endMs.coerceAtLeast(0L))
        val hi = max(startMs.coerceAtLeast(0L), endMs.coerceAtLeast(0L))
        if (hi - lo < minLoopDurationMs) return false
        awaitingSeekReset = false
        phase = AbRepeatPhase.Looping(lo, hi, completedLoops = 0, maxLoops = maxLoops?.takeIf { it > 0 })
        return true
    }

    fun cycle(currentMs: Long): AbRepeatPhase {
        when (phase) {
            is AbRepeatPhase.Idle -> markA(currentMs)
            is AbRepeatPhase.MarkASet -> if (!markB(currentMs)) reset()
            is AbRepeatPhase.Looping -> reset()
        }
        return phase
    }

    fun nudgeA(deltaMs: Long, trackDurationMs: Long = Long.MAX_VALUE) {
        val maxBound = if (trackDurationMs > 0) trackDurationMs else Long.MAX_VALUE
        phase = when (val p = phase) {
            is AbRepeatPhase.Idle -> p
            is AbRepeatPhase.MarkASet -> AbRepeatPhase.MarkASet((p.startMs + deltaMs).coerceIn(0L, maxBound))
            is AbRepeatPhase.Looping -> {
                val nextA = (p.startMs + deltaMs).coerceIn(0L, (p.endMs - minLoopDurationMs).coerceAtLeast(0L))
                p.copy(startMs = nextA)
            }
        }
    }

    fun nudgeB(deltaMs: Long, trackDurationMs: Long = Long.MAX_VALUE) {
        val p = phase as? AbRepeatPhase.Looping ?: return
        val maxBound = if (trackDurationMs > 0) trackDurationMs else Long.MAX_VALUE
        val nextB = (p.endMs + deltaMs).coerceIn(p.startMs + minLoopDurationMs, max(p.startMs + minLoopDurationMs, maxBound))
        phase = p.copy(endMs = nextB)
    }

    fun setMaxLoops(maxLoops: Int?) {
        val p = phase as? AbRepeatPhase.Looping ?: return
        phase = p.copy(maxLoops = maxLoops?.takeIf { it > 0 })
    }

    fun reset() {
        awaitingSeekReset = false
        phase = AbRepeatPhase.Idle
    }

    fun confirmSeekCompleted() {
        awaitingSeekReset = false
    }

    fun evaluatePositionMs(currentMs: Long): AbRepeatAction {
        val p = phase as? AbRepeatPhase.Looping ?: return AbRepeatAction.None
        if (awaitingSeekReset) {
            if (currentMs < p.endMs - 150L) {
                awaitingSeekReset = false
            } else {
                return AbRepeatAction.None
            }
        }
        if (currentMs >= p.endMs) {
            val nextCount = p.completedLoops + 1
            if (p.maxLoops != null && nextCount >= p.maxLoops) {
                phase = AbRepeatPhase.Idle
                awaitingSeekReset = false
                return AbRepeatAction.CompletedAllLoops
            }
            phase = p.copy(completedLoops = nextCount)
            awaitingSeekReset = true
            return AbRepeatAction.SeekTo(p.startMs)
        }
        return AbRepeatAction.None
    }
}

/**
 * Lightweight PCM chorus / highlight segment detector based on sliding RMS energy peaks.
 */
object ChorusHighlightDetector {
    fun detectChorusRangeMs(
        monoSamples: FloatArray,
        sampleRate: Int,
        windowSec: Double = 20.0
    ): Pair<Long, Long>? {
        val sr = sampleRate.coerceAtLeast(8_000)
        val totalDurationSec = monoSamples.size.toDouble() / sr
        if (totalDurationSec < 15.0) return null
        val winSamples = (windowSec * sr).toInt().coerceIn(sr * 8, monoSamples.size)
        val hopSamples = max(sr, sr * 2)
        var bestStart = 0
        var bestEnergy = -1.0

        // Bias slightly toward 20%..75% of the track where choruses typically appear
        var pos = 0
        while (pos + winSamples <= monoSamples.size) {
            var sumSq = 0.0
            for (i in pos until pos + winSamples step 4) {
                val s = monoSamples[i]
                sumSq += s * s
            }
            val rms = sqrt(sumSq / (winSamples / 4.0))
            val frac = pos.toDouble() / monoSamples.size
            val positionalWeight = if (frac in 0.18..0.78) 1.15 else 0.90
            val score = rms * positionalWeight
            if (score > bestEnergy) {
                bestEnergy = score
                bestStart = pos
            }
            pos += hopSamples
        }
        if (bestEnergy <= 1e-6) return null
        val startMs = (bestStart * 1000L) / sr
        val endMs = ((bestStart + winSamples) * 1000L) / sr
        return startMs to endMs
    }
}

// ==================== Persistent PlaybackPrecisionStore ====================

@Serializable
private data class PlaybackPrecisionPayload(
    val pitchShift: PitchShiftConfig = PitchShiftConfig(),
    val silenceTrim: SilenceTrimConfig = SilenceTrimConfig(),
    val chorusBookmarks: Map<String, List<ChorusBookmark>> = emptyMap()
)

class PlaybackPrecisionStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "playback_precision_store.json")
    private val lock = Any()

    private val abMachine = AbRepeatStateMachine()

    private val _pitchShift = MutableStateFlow(PitchShiftConfig())
    val pitchShift: StateFlow<PitchShiftConfig> = _pitchShift.asStateFlow()

    private val _silenceTrim = MutableStateFlow(SilenceTrimConfig())
    val silenceTrim: StateFlow<SilenceTrimConfig> = _silenceTrim.asStateFlow()

    private val _abPhase = MutableStateFlow<AbRepeatPhase>(AbRepeatPhase.Idle)
    val abPhase: StateFlow<AbRepeatPhase> = _abPhase.asStateFlow()

    private val _bookmarksByTrack = MutableStateFlow<Map<String, List<ChorusBookmark>>>(emptyMap())
    val bookmarksByTrack: StateFlow<Map<String, List<ChorusBookmark>>> = _bookmarksByTrack.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val payload = json.decodeFromString<PlaybackPrecisionPayload>(file.readText())
                _pitchShift.value = payload.pitchShift.clamped()
                _silenceTrim.value = payload.silenceTrim.clamped()
                _bookmarksByTrack.value = payload.chorusBookmarks
            }
        }
    }

    fun setPitchShift(semitones: Int, cents: Int = 0) {
        synchronized(lock) {
            _pitchShift.value = PitchShiftConfig(semitones, cents).clamped()
            persistLocked()
        }
    }

    fun resetPitchShift() = setPitchShift(0, 0)

    fun updateSilenceTrim(transform: (SilenceTrimConfig) -> SilenceTrimConfig) {
        synchronized(lock) {
            _silenceTrim.value = transform(_silenceTrim.value).clamped()
            persistLocked()
        }
    }

    fun syncSilenceTrimToProcessor(processor: XinranAudioProcessor) {
        val cfg = _silenceTrim.value
        processor.updateConfig {
            it.copy(
                silenceTrimmerEnabled = cfg.enabled,
                silenceThresholdDb = cfg.thresholdDb,
                silenceHoldMs = cfg.minSilenceMs
            )
        }
    }

    // A-B Repeat operations
    fun markA(positionMs: Long) {
        abMachine.markA(positionMs)
        _abPhase.value = abMachine.phase
    }

    fun markB(positionMs: Long, maxLoops: Int? = null): Boolean {
        val ok = abMachine.markB(positionMs, maxLoops)
        _abPhase.value = abMachine.phase
        return ok
    }

    fun setAbRange(startMs: Long, endMs: Long, maxLoops: Int? = null): Boolean {
        val ok = abMachine.setRange(startMs, endMs, maxLoops)
        _abPhase.value = abMachine.phase
        return ok
    }

    fun cycleAb(currentMs: Long): AbRepeatPhase {
        val p = abMachine.cycle(currentMs)
        _abPhase.value = p
        return p
    }

    fun nudgeA(deltaMs: Long, trackDurationMs: Long = Long.MAX_VALUE) {
        abMachine.nudgeA(deltaMs, trackDurationMs)
        _abPhase.value = abMachine.phase
    }

    fun nudgeB(deltaMs: Long, trackDurationMs: Long = Long.MAX_VALUE) {
        abMachine.nudgeB(deltaMs, trackDurationMs)
        _abPhase.value = abMachine.phase
    }

    fun setAbMaxLoops(maxLoops: Int?) {
        abMachine.setMaxLoops(maxLoops)
        _abPhase.value = abMachine.phase
    }

    fun resetAb() {
        abMachine.reset()
        _abPhase.value = abMachine.phase
    }

    fun evaluateAbPlayback(currentMs: Long): AbRepeatAction {
        val action = abMachine.evaluatePositionMs(currentMs)
        _abPhase.value = abMachine.phase
        return action
    }

    // Chorus bookmarks
    fun addChorusBookmark(
        trackKey: String,
        label: String,
        startMs: Long,
        endMs: Long? = null,
        energyScore: Float = 0f
    ): ChorusBookmark {
        val bm = ChorusBookmark(
            trackKey = trackKey,
            label = label.trim().ifBlank { "副歌段落" },
            startMs = startMs.coerceAtLeast(0L),
            endMs = endMs?.takeIf { it > startMs },
            energyScore = energyScore
        )
        synchronized(lock) {
            val map = _bookmarksByTrack.value.toMutableMap()
            val list = (map[trackKey].orEmpty() + bm).sortedBy { it.startMs }
            map[trackKey] = list
            _bookmarksByTrack.value = map
            persistLocked()
        }
        return bm
    }

    fun removeChorusBookmark(trackKey: String, bookmarkId: String) {
        synchronized(lock) {
            val map = _bookmarksByTrack.value.toMutableMap()
            val updated = map[trackKey].orEmpty().filterNot { it.id == bookmarkId }
            if (updated.isEmpty()) map.remove(trackKey) else map[trackKey] = updated
            _bookmarksByTrack.value = map
            persistLocked()
        }
    }

    fun bookmarksForTrack(trackKey: String): List<ChorusBookmark> =
        _bookmarksByTrack.value[trackKey].orEmpty()

    private fun persistLocked() {
        val payload = PlaybackPrecisionPayload(
            pitchShift = _pitchShift.value,
            silenceTrim = _silenceTrim.value,
            chorusBookmarks = _bookmarksByTrack.value
        )
        runCatching { file.writeText(json.encodeToString(payload)) }
    }
}
