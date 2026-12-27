package com.hjz101.music.smartplay

import com.hjz101.music.model.Track
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.sqrt

@Serializable
enum class AutoQueueRadioMode(
    val displayName: String,
    val subtitle: String
) {
    ACOUSTIC_MOOD("声学情绪", "优先匹配相近情绪象限、能量与 BPM 节拍"),
    SAME_ARTIST_AND_STYLE("同歌手与风格", "围绕当前歌手、合作者与同专辑延展"),
    BALANCED_DISCOVERY("均衡探索", "兼顾听感连贯性与新鲜曲目探索")
}

@Serializable
enum class MoodQuadrant(val displayName: String) {
    ENERGETIC_BRIGHT("高能明快"),
    INTENSE_MOODY("燃爆深沉"),
    CALM_WARM("舒缓治愈"),
    MELANCHOLY_CHILL("深夜微醺")
}

@Serializable
data class TrackAcousticProfile(
    val valence: Double, // -1.0 .. +1.0
    val energy: Double,  // -1.0 .. +1.0
    val estimatedBpm: Double? = null
) {
    val quadrant: MoodQuadrant
        get() = when {
            energy >= 0.0 && valence >= 0.0 -> MoodQuadrant.ENERGETIC_BRIGHT
            energy >= 0.0 && valence < 0.0 -> MoodQuadrant.INTENSE_MOODY
            energy < 0.0 && valence >= 0.0 -> MoodQuadrant.CALM_WARM
            else -> MoodQuadrant.MELANCHOLY_CHILL
        }
}

data class AutoQueueCandidateScore(
    val track: Track,
    val score: Double,
    val reason: String
)

/**
 * Deterministic metadata-driven mood/energy estimator used as fallback when PCM acoustic analysis isn't cached.
 */
object TrackMoodHeuristic {
    private val highEnergyKeywords = listOf("rock", "dj", "remix", "club", "dance", "edm", "rap", "hip", "metal", "燃", "电音", "舞曲", "摇滚")
    private val calmKeywords = listOf("acoustic", "piano", "lofi", "ambient", "sleep", "jazz", "ballad", "纯音乐", "钢琴", "晚安", "轻音乐", "民谣")
    private val brightKeywords = listOf("love", "sun", "happy", "summer", "smile", "party", "晴", "夏", "甜", "快乐", "阳光")
    private val moodyKeywords = listOf("night", "rain", "sad", "alone", "blue", "dark", "cry", "夜", "雨", "泪", "孤单", "遗憾", "忧伤")

    fun estimate(track: Track): TrackAcousticProfile {
        val text = "${track.title} ${track.artist} ${track.album.orEmpty()}".lowercase()
        var energy = 0.0
        var valence = 0.0
        for (kw in highEnergyKeywords) if (text.contains(kw)) energy += 0.35
        for (kw in calmKeywords) if (text.contains(kw)) energy -= 0.35
        for (kw in brightKeywords) if (text.contains(kw)) valence += 0.35
        for (kw in moodyKeywords) if (text.contains(kw)) valence -= 0.35

        // Deterministic micro-hash spread so tracks without keywords still distribute smoothly
        val h = track.stableKey.hashCode()
        val jitterE = (((h and 0xFF) / 255.0) - 0.5) * 0.36
        val jitterV = ((((h ushr 8) and 0xFF) / 255.0) - 0.5) * 0.36
        return TrackAcousticProfile(
            valence = (valence + jitterV).coerceIn(-1.0, 1.0),
            energy = (energy + jitterE).coerceIn(-1.0, 1.0)
        )
    }
}

/**
 * Acoustic / BPM / Artist / Mood similarity infinite Auto-Queue Radio engine.
 */
object AutoQueueRadioEngine {
    private val MAX_MOOD_DIST = sqrt(8.0)

    fun recommendNext(
        seed: Track,
        candidates: List<Track>,
        existingQueueKeys: Set<String> = emptySet(),
        recentHistoryKeys: Set<String> = emptySet(),
        mode: AutoQueueRadioMode = AutoQueueRadioMode.BALANCED_DISCOVERY,
        limit: Int = 5,
        acousticCache: Map<String, TrackAcousticProfile> = emptyMap(),
        bpmCache: Map<String, TrackBpmAnalysis> = emptyMap()
    ): List<AutoQueueCandidateScore> {
        if (limit <= 0 || candidates.isEmpty()) return emptyList()

        val seedKey = seed.stableKey
        val seedSig = songSignature(seed)
        val seedMood = acousticCache[seedKey] ?: TrackMoodHeuristic.estimate(seed)
        val seedBpm = bpmCache[seedKey]?.takeIf { it.isReliable }?.bpm ?: seedMood.estimatedBpm
        val seedArtists = artistTokens(seed.artist)
        val seedPrimary = seedArtists.firstOrNull().orEmpty()
        val seedAlbum = normalizeToken(seed.album)

        val seenKeys = HashSet<String>(existingQueueKeys).apply { add(seedKey) }
        val seenSigs = HashSet<String>().apply { add(seedSig) }

        data class Eval(
            val track: Track,
            val primaryArtist: String,
            val baseScore: Double,
            val reason: String
        )

        val evaluated = ArrayList<Eval>(candidates.size)
        for (cand in candidates) {
            if (!seenKeys.add(cand.stableKey)) continue
            if (!seenSigs.add(songSignature(cand))) continue

            val candMood = acousticCache[cand.stableKey] ?: TrackMoodHeuristic.estimate(cand)
            val candBpm = bpmCache[cand.stableKey]?.takeIf { it.isReliable }?.bpm ?: candMood.estimatedBpm

            // 1. Acoustic mood similarity
            val dv = candMood.valence - seedMood.valence
            val de = candMood.energy - seedMood.energy
            val moodDist = sqrt(dv * dv + de * de)
            val moodScore = ((1.0 - moodDist / MAX_MOOD_DIST).coerceIn(0.0, 1.0) +
                if (candMood.quadrant == seedMood.quadrant) 0.05 else 0.0).coerceIn(0.0, 1.0)

            // 2. BPM harmonic proximity (handles 1x, 0.5x, 2x tempo matching)
            val bpmScore = if (seedBpm != null && candBpm != null && seedBpm > 0 && candBpm > 0) {
                val minDiff = listOf(
                    abs(candBpm - seedBpm),
                    abs(candBpm * 2.0 - seedBpm),
                    abs(candBpm * 0.5 - seedBpm)
                ).min()
                (1.0 - minDiff / 45.0).coerceIn(0.0, 1.0)
            } else {
                0.5
            }

            // 3. Artist & album affinity
            val candArtists = artistTokens(cand.artist)
            val candPrimary = candArtists.firstOrNull().orEmpty()
            val overlapArtists = seedArtists.intersect(candArtists).size
            val artistScore = when {
                seedPrimary.isNotEmpty() && candPrimary == seedPrimary -> 1.0
                overlapArtists > 0 -> 0.72
                else -> 0.0
            }
            val sameAlbum = seedAlbum.isNotEmpty() && seedAlbum == normalizeToken(cand.album)
            val albumBonus = if (sameAlbum) 0.14 else 0.0

            // 4. Recent history penalty
            val historyPenalty = if (recentHistoryKeys.contains(cand.stableKey)) 0.25 else 0.0

            val weighted = when (mode) {
                AutoQueueRadioMode.ACOUSTIC_MOOD ->
                    0.52 * moodScore + 0.30 * bpmScore + 0.14 * artistScore + albumBonus * 0.4 - historyPenalty
                AutoQueueRadioMode.SAME_ARTIST_AND_STYLE ->
                    0.22 * moodScore + 0.18 * bpmScore + 0.52 * artistScore + albumBonus - historyPenalty
                AutoQueueRadioMode.BALANCED_DISCOVERY ->
                    0.38 * moodScore + 0.24 * bpmScore + 0.28 * artistScore + albumBonus * 0.6 - historyPenalty
            }.coerceIn(0.0, 1.0)

            val reason = buildString {
                when {
                    artistScore >= 0.99 && sameAlbum -> append("同专辑延续")
                    artistScore >= 0.99 -> append("同歌手风格")
                    artistScore >= 0.70 -> append("合作歌手关联")
                    bpmScore >= 0.82 && seedBpm != null && candBpm != null ->
                        append("节拍契合 (${candBpm.toInt()} BPM)")
                    moodScore >= 0.78 -> append("${candMood.quadrant.displayName}氛围相近")
                    else -> append("相似声学漫游")
                }
            }

            evaluated.add(Eval(cand, candPrimary, weighted, reason))
        }

        // Greedy diversity re-ranking so the same artist doesn't flood consecutive slots in Discovery/Mood modes
        val remaining = evaluated.sortedByDescending { it.baseScore }.toMutableList()
        val chosen = ArrayList<AutoQueueCandidateScore>(min(limit, remaining.size))
        val artistCounts = HashMap<String, Int>()
        val artistPenaltyStep = when (mode) {
            AutoQueueRadioMode.SAME_ARTIST_AND_STYLE -> 0.04
            AutoQueueRadioMode.BALANCED_DISCOVERY -> 0.14
            AutoQueueRadioMode.ACOUSTIC_MOOD -> 0.12
        }

        while (chosen.size < limit && remaining.isNotEmpty()) {
            var bestIdx = 0
            var bestAdj = Double.NEGATIVE_INFINITY
            for (i in remaining.indices) {
                val item = remaining[i]
                val seenCount = artistCounts[item.primaryArtist] ?: 0
                val adj = item.baseScore - seenCount * artistPenaltyStep
                if (adj > bestAdj) {
                    bestAdj = adj
                    bestIdx = i
                }
            }
            val picked = remaining.removeAt(bestIdx)
            if (picked.primaryArtist.isNotEmpty()) {
                artistCounts[picked.primaryArtist] = (artistCounts[picked.primaryArtist] ?: 0) + 1
            }
            chosen.add(AutoQueueCandidateScore(picked.track, bestAdj.coerceIn(0.0, 1.0), picked.reason))
        }

        return chosen
    }

    private fun songSignature(track: Track): String =
        "${normalizeToken(track.title)}|${artistTokens(track.artist).firstOrNull().orEmpty()}"

    private fun artistTokens(raw: String): Set<String> =
        raw.lowercase()
            .split("/", "&", ",", "、", " feat.", " ft.", ";")
            .map { normalizeToken(it) }
            .filter { it.isNotEmpty() }
            .toSet()

    private fun normalizeToken(raw: String?): String =
        raw.orEmpty().lowercase().trim().replace(Regex("\\s+"), " ")
}

// ==================== Persistent AutoQueueRadioStore ====================

@Serializable
data class AutoQueueRadioPrefs(
    val enabled: Boolean = false,
    val mode: AutoQueueRadioMode = AutoQueueRadioMode.BALANCED_DISCOVERY,
    val batchSize: Int = 5,
    val lastReasonSummary: String? = null
) {
    fun clamped(): AutoQueueRadioPrefs = copy(batchSize = batchSize.coerceIn(1, 20))
}

class AutoQueueRadioStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "auto_queue_radio_prefs.json")
    private val lock = Any()

    private val _prefs = MutableStateFlow(AutoQueueRadioPrefs())
    val prefs: StateFlow<AutoQueueRadioPrefs> = _prefs.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                _prefs.value = json.decodeFromString<AutoQueueRadioPrefs>(file.readText()).clamped()
            }
        }
    }

    fun update(transform: (AutoQueueRadioPrefs) -> AutoQueueRadioPrefs) {
        synchronized(lock) {
            _prefs.value = transform(_prefs.value).clamped()
            runCatching { file.writeText(json.encodeToString(_prefs.value)) }
        }
    }

    fun recordEnqueueSummary(count: Int, topReason: String?) {
        if (count <= 0) return
        val summary = if (!topReason.isNullOrBlank()) "已自动续排 $count 首 · $topReason" else "已自动续排 $count 首相似曲目"
        update { it.copy(lastReasonSummary = summary) }
    }
}
