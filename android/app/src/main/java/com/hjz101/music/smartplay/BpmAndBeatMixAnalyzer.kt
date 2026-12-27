package com.hjz101.music.smartplay

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

@Serializable
data class TrackBpmAnalysis(
    val bpm: Double,
    val confidence: Double,
    val firstBeatSec: Double,
    val lastBeatSec: Double,
    val durationSec: Double,
    val analyzedAtMs: Long = System.currentTimeMillis()
) {
    val beatDurationSec: Double get() = if (bpm > 0.0) 60.0 / bpm else 0.0
    val barDurationSec: Double get() = beatDurationSec * 4.0
    val isReliable: Boolean
        get() = bpm in BpmAndBeatMixAnalyzer.MIN_BPM..BpmAndBeatMixAnalyzer.MAX_BPM && confidence >= 0.30
}

@Serializable
data class SmartDjCrossfadeConfig(
    val enabled: Boolean = false,
    val barAligned: Boolean = true,
    val crossfadeBars: Int = 2, // 1, 2, or 4 bars
    val fallbackCrossfadeSec: Double = 4.0,
    val tempoSyncEnabled: Boolean = true,
    val maxTempoStretchPercent: Double = 6.0
)

data class SmartDjCrossfadePlan(
    val outgoingFadeStartSec: Double,
    val incomingCueInSec: Double,
    val crossfadeDurationSec: Double,
    val barAligned: Boolean,
    val effectiveBpm: Double?,
    val tempoStretchRatio: Float,
    val isHarmonicTempoMatch: Boolean,
    val summary: String
)

/**
 * Persistent JSON cache for detected track BPM & beat-grid anchors.
 */
class BpmAnalysisCache(storageDir: File, private val maxEntries: Int = 2000) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "bpm_analysis_cache.json")
    private val lock = Any()
    private val entries = LinkedHashMap<String, TrackBpmAnalysis>()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                entries.putAll(json.decodeFromString<Map<String, TrackBpmAnalysis>>(file.readText()))
            }
        }
    }

    fun get(trackKey: String): TrackBpmAnalysis? = synchronized(lock) { entries[trackKey] }

    fun put(trackKey: String, analysis: TrackBpmAnalysis) {
        if (trackKey.isBlank()) return
        synchronized(lock) {
            entries[trackKey] = analysis
            if (entries.size > maxEntries) {
                val oldest = entries.entries.sortedBy { it.value.analyzedAtMs }.take(entries.size - maxEntries)
                oldest.forEach { entries.remove(it.key) }
            }
            runCatching { file.writeText(json.encodeToString(entries.toMap())) }
        }
    }

    fun all(): Map<String, TrackBpmAnalysis> = synchronized(lock) { entries.toMap() }

    fun clear() = synchronized(lock) {
        entries.clear()
        runCatching { file.delete() }
    }
}

/**
 * Pure-Kotlin onset energy flux + autocorrelation BPM detector (60–190 BPM)
 * and bar-aligned Smart DJ Crossfade calculator.
 */
object BpmAndBeatMixAnalyzer {
    const val MIN_BPM = 60.0
    const val MAX_BPM = 190.0

    /**
     * Detects BPM, confidence, first beat, and last beat from mono float PCM samples.
     */
    fun analyzeMonoSamples(
        samples: FloatArray,
        sampleRate: Int,
        totalDurationSec: Double = samples.size.toDouble() / sampleRate.coerceAtLeast(8_000)
    ): TrackBpmAnalysis {
        val sr = sampleRate.coerceAtLeast(8_000)
        if (samples.size < (sr * 1.5).roundToInt()) {
            return TrackBpmAnalysis(0.0, 0.0, 0.0, totalDurationSec, totalDurationSec)
        }

        // Compute ~10 ms onset energy envelope frames (frameRate ~ 100 Hz)
        val hopSize = max(64, (sr * 0.01).roundToInt())
        val winSize = hopSize * 2
        val numFrames = max(0, (samples.size - winSize) / hopSize + 1)
        if (numFrames < 64) {
            return TrackBpmAnalysis(0.0, 0.0, 0.0, totalDurationSec, totalDurationSec)
        }
        val frameRate = sr.toDouble() / hopSize

        val energies = DoubleArray(numFrames)
        for (f in 0 until numFrames) {
            val offset = f * hopSize
            var sumSq = 0.0
            for (i in 0 until winSize) {
                val s = samples[offset + i].toDouble()
                sumSq += s * s
            }
            energies[f] = sqrt(sumSq / winSize)
        }

        // Half-wave rectified onset flux (positive energy derivative) with local mean subtraction
        val onset = DoubleArray(numFrames)
        for (f in 1 until numFrames) {
            val diff = energies[f] - energies[f - 1]
            onset[f] = if (diff > 0.0) diff else 0.0
        }

        // Adaptive local threshold over ±8 frames (~160 ms) to suppress sustained noise floor
        val flux = DoubleArray(numFrames)
        var maxFlux = 0.0
        for (f in 0 until numFrames) {
            val lo = max(0, f - 8)
            val hi = min(numFrames - 1, f + 8)
            var sum = 0.0
            for (k in lo..hi) sum += onset[k]
            val localMean = sum / (hi - lo + 1)
            val v = max(0.0, onset[f] - localMean * 0.85)
            flux[f] = v
            if (v > maxFlux) maxFlux = v
        }
        if (maxFlux < 1e-6) {
            return TrackBpmAnalysis(0.0, 0.0, 0.0, totalDurationSec, totalDurationSec)
        }
        for (f in 0 until numFrames) flux[f] /= maxFlux

        // Autocorrelation across lag range corresponding to [MIN_BPM, MAX_BPM]
        val minLag = max(1, (60.0 * frameRate / MAX_BPM).roundToInt())
        val maxLag = min(numFrames / 2, (60.0 * frameRate / MIN_BPM).roundToInt())
        if (minLag >= maxLag) {
            return TrackBpmAnalysis(0.0, 0.0, 0.0, totalDurationSec, totalDurationSec)
        }

        val rawCorr = DoubleArray(maxLag + 1)
        var zeroLagEnergy = 0.0
        for (f in 0 until numFrames) zeroLagEnergy += flux[f] * flux[f]
        if (zeroLagEnergy < 1e-9) {
            return TrackBpmAnalysis(0.0, 0.0, 0.0, totalDurationSec, totalDurationSec)
        }

        for (lag in minLag..maxLag) {
            var acc = 0.0
            val limit = numFrames - lag
            for (i in 0 until limit) {
                acc += flux[i] * flux[i + lag]
            }
            rawCorr[lag] = acc / zeroLagEnergy
        }

        // Combine fundamental lag with 2x beat-period reinforcement and gentle perceptual tempo prior around 120 BPM
        var bestLag = minLag
        var bestScore = -1.0
        var sumScores = 0.0
        var scoreCount = 0
        for (lag in minLag..maxLag) {
            val candidateBpm = 60.0 * frameRate / lag
            val logDist = ln(candidateBpm / 120.0)
            val tempoPrior = exp(-0.5 * (logDist / 0.55) * (logDist / 0.55))
            val harmonic2 = if (lag * 2 <= maxLag) rawCorr[lag * 2] * 0.35 else 0.0
            val score = (rawCorr[lag] + harmonic2) * (0.75 + 0.25 * tempoPrior)
            sumScores += score
            scoreCount++
            if (score > bestScore) {
                bestScore = score
                bestLag = lag
            }
        }

        // Parabolic peak interpolation around bestLag for sub-frame BPM precision
        val refinedLag = if (bestLag in (minLag + 1) until maxLag) {
            val y0 = rawCorr[bestLag - 1]
            val y1 = rawCorr[bestLag]
            val y2 = rawCorr[bestLag + 1]
            val denom = (y0 - 2.0 * y1 + y2)
            if (abs(denom) > 1e-9) {
                val delta = (0.5 * (y0 - y2) / denom).coerceIn(-0.5, 0.5)
                bestLag + delta
            } else bestLag.toDouble()
        } else {
            bestLag.toDouble()
        }

        var detectedBpm = (60.0 * frameRate / refinedLag).coerceIn(MIN_BPM, MAX_BPM)
        // Fold half/double-time if an octave harmonic is clearly stronger within 75..170 BPM
        if (detectedBpm < 72.0 && detectedBpm * 2.0 <= MAX_BPM) {
            val halfLag = (refinedLag * 0.5).roundToInt()
            if (halfLag in minLag..maxLag && rawCorr[halfLag] > rawCorr[bestLag] * 0.85) {
                detectedBpm *= 2.0
            }
        }

        val meanScore = if (scoreCount > 0) sumScores / scoreCount else 0.0
        val peakSharpness = if (meanScore > 1e-6) (bestScore / meanScore) else 0.0
        val confidence = ((peakSharpness - 1.0) / 3.0).coerceIn(0.0, 1.0)

        // Phase-align first beat by finding best beat-grid phase within one beat period
        val beatPeriodFrames = (60.0 * frameRate / detectedBpm).coerceAtLeast(1.0)
        val phaseSteps = max(1, beatPeriodFrames.roundToInt())
        var bestPhase = 0
        var bestPhaseEnergy = -1.0
        for (p in 0 until phaseSteps) {
            var gridSum = 0.0
            var pos = p.toDouble()
            while (pos < numFrames) {
                gridSum += flux[pos.roundToInt().coerceIn(0, numFrames - 1)]
                pos += beatPeriodFrames
            }
            if (gridSum > bestPhaseEnergy) {
                bestPhaseEnergy = gridSum
                bestPhase = p
            }
        }

        val firstBeatSec = (bestPhase / frameRate).coerceIn(0.0, totalDurationSec)
        val beatSec = 60.0 / detectedBpm
        val beatsCount = max(0, ((totalDurationSec - firstBeatSec) / beatSec).toInt())
        val lastBeatSec = (firstBeatSec + beatsCount * beatSec).coerceIn(firstBeatSec, totalDurationSec)

        return TrackBpmAnalysis(
            bpm = (detectedBpm * 10.0).roundToInt() / 10.0,
            confidence = confidence,
            firstBeatSec = firstBeatSec,
            lastBeatSec = lastBeatSec,
            durationSec = totalDurationSec
        )
    }

    /**
     * Computes a bar-aligned Smart DJ Crossfade plan between [outgoing] and [incoming] tracks.
     */
    fun planSmartCrossfade(
        outgoing: TrackBpmAnalysis?,
        incoming: TrackBpmAnalysis?,
        outgoingDurationSec: Double,
        config: SmartDjCrossfadeConfig = SmartDjCrossfadeConfig()
    ): SmartDjCrossfadePlan {
        val safeOutDur = outgoingDurationSec.coerceAtLeast(1.0)
        val fallbackDur = config.fallbackCrossfadeSec.coerceIn(1.0, min(12.0, safeOutDur * 0.4))

        if (!config.barAligned || outgoing == null || !outgoing.isReliable) {
            val fadeStart = (safeOutDur - fallbackDur).coerceAtLeast(0.0)
            return SmartDjCrossfadePlan(
                outgoingFadeStartSec = fadeStart,
                incomingCueInSec = incoming?.firstBeatSec?.coerceAtMost(8.0) ?: 0.0,
                crossfadeDurationSec = fallbackDur,
                barAligned = false,
                effectiveBpm = outgoing?.bpm?.takeIf { it > 0 },
                tempoStretchRatio = 1.0f,
                isHarmonicTempoMatch = false,
                summary = String.format("标准平滑交叉淡入淡出 %.1f 秒", fallbackDur)
            )
        }

        val bars = config.crossfadeBars.coerceIn(1, 8)
        val barSec = outgoing.barDurationSec
        val desiredFade = (bars * barSec).coerceIn(1.5, min(16.0, safeOutDur * 0.35))

        // Align fade-out start to the outgoing beat grid near the tail
        val rawFadeStart = (outgoing.lastBeatSec - desiredFade).coerceAtLeast(0.0)
        val beatsFromFirst = ((rawFadeStart - outgoing.firstBeatSec) / outgoing.beatDurationSec).roundToInt().coerceAtLeast(0)
        val alignedFadeStart = (outgoing.firstBeatSec + beatsFromFirst * outgoing.beatDurationSec)
            .coerceIn(0.0, (safeOutDur - 1.0).coerceAtLeast(0.0))
        val actualFadeDur = (safeOutDur - alignedFadeStart).coerceIn(1.0, desiredFade)

        // Tempo matching with harmonic 0.5x / 1x / 2x detection
        var stretchRatio = 1.0f
        var harmonicMatch = false
        if (incoming != null && incoming.isReliable) {
            val ratios = listOf(
                outgoing.bpm / incoming.bpm,
                outgoing.bpm / (incoming.bpm * 2.0),
                outgoing.bpm / (incoming.bpm * 0.5)
            )
            val bestRatio = ratios.minByOrNull { abs(it - 1.0) } ?: 1.0
            val diffPct = abs(bestRatio - 1.0) * 100.0
            harmonicMatch = diffPct <= config.maxTempoStretchPercent
            if (config.tempoSyncEnabled && harmonicMatch) {
                stretchRatio = bestRatio.toFloat().coerceIn(0.90f, 1.10f)
            }
        }

        val cueIn = incoming?.firstBeatSec?.coerceIn(0.0, 6.0) ?: 0.0
        val bpmInt = outgoing.bpm.roundToInt()
        val summary = if (harmonicMatch) {
            "节拍对齐 · ${bars} 小节 (${String.format("%.1f", actualFadeDur)}s) · ${bpmInt} BPM 谐波同步"
        } else {
            "节拍对齐 · ${bars} 小节 (${String.format("%.1f", actualFadeDur)}s) · ${bpmInt} BPM"
        }

        return SmartDjCrossfadePlan(
            outgoingFadeStartSec = alignedFadeStart,
            incomingCueInSec = cueIn,
            crossfadeDurationSec = actualFadeDur,
            barAligned = true,
            effectiveBpm = outgoing.bpm,
            tempoStretchRatio = stretchRatio,
            isHarmonicTempoMatch = harmonicMatch,
            summary = summary
        )
    }
}
