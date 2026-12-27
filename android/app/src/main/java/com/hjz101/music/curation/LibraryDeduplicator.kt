package com.hjz101.music.curation

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.Track
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlin.math.abs

@Serializable
enum class TrackQualityTier(val rank: Int, val displayName: String) {
    UNKNOWN(0, "标准音质"),
    LOSSY_128K(1, "标准 128k"),
    LOSSY_320K(2, "高品 320k"),
    LOSSLESS_FLAC(3, "无损 FLAC"),
    HI_RES(4, "Hi-Res 24bit");

    companion object {
        private val json = Json { ignoreUnknownKeys = true; isLenient = true }

        fun fromAudioQuality(quality: AudioQuality): TrackQualityTier = when (quality) {
            AudioQuality.Q128K -> LOSSY_128K
            AudioQuality.Q320K -> LOSSY_320K
            AudioQuality.FLAC -> LOSSLESS_FLAC
            AudioQuality.FLAC24 -> HI_RES
        }

        fun detect(track: Track, downloadedQuality: AudioQuality? = null): TrackQualityTier {
            var best = UNKNOWN
            fun promote(candidate: TrackQualityTier) {
                if (candidate.rank > best.rank) best = candidate
            }

            downloadedQuality?.let { promote(fromAudioQuality(it)) }

            val payload = track.rawPayloadJson?.let { raw ->
                runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull()
            }
            if (payload != null) {
                fun str(k: String) = (payload[k] as? JsonPrimitive)?.contentOrNull?.trim()
                fun dbl(k: String) = (payload[k] as? JsonPrimitive)?.doubleOrNull

                (str("quality") ?: str("audioQuality"))?.let { promote(tierFromString(it)) }
                val sr = dbl("sampleRate") ?: dbl("sampleRateHz")
                if (sr != null && sr >= 88_200.0) promote(HI_RES)
                val bitDepth = dbl("bitDepth")
                if (bitDepth != null && bitDepth >= 24.0) promote(HI_RES)
                val br = dbl("bitrate") ?: dbl("bitrateKbps")
                if (br != null && br > 0.0) {
                    val kbps = if (br > 10_000.0) br / 1000.0 else br
                    when {
                        kbps >= 1400.0 -> promote(HI_RES)
                        kbps >= 700.0 -> promote(LOSSLESS_FLAC)
                        kbps >= 256.0 -> promote(LOSSY_320K)
                        else -> promote(LOSSY_128K)
                    }
                }
                listOfNotNull(
                    str("fileExtension"),
                    str("ext"),
                    str("format"),
                    str("suffix"),
                    str("codec"),
                    str("fileName")?.substringAfterLast('.', ""),
                    str("relativePath")?.substringAfterLast('.', "")
                ).filter { it.isNotEmpty() }.forEach { promote(tierFromString(it)) }
            }

            val idExt = track.id.substringAfterLast('.', "").lowercase()
            if (idExt.isNotEmpty() && idExt.length <= 5 && idExt != track.id.lowercase()) {
                promote(tierFromString(idExt))
            }

            if (best == UNKNOWN) {
                val lowerTitle = track.title.lowercase()
                when {
                    lowerTitle.contains("hi-res") || lowerTitle.contains("hires") ||
                        lowerTitle.contains("24bit") || lowerTitle.contains("母带") -> promote(HI_RES)
                    lowerTitle.contains("flac") || lowerTitle.contains("无损") ||
                        lowerTitle.contains("sq") -> promote(LOSSLESS_FLAC)
                    lowerTitle.contains("320k") || lowerTitle.contains("hq") -> promote(LOSSY_320K)
                    lowerTitle.contains("128k") -> promote(LOSSY_128K)
                }
            }
            return best
        }

        private fun tierFromString(raw: String): TrackQualityTier {
            return when (raw.trim().lowercase()) {
                "hires", "hi-res", "flac24bit", "master", "atmos", "dsd", "dsf", "dff", "24bit" -> HI_RES
                "flac", "alac", "wav", "aiff", "aif", "ape", "lossless", "sq" -> LOSSLESS_FLAC
                "320k", "320", "exhigh", "hq", "aac", "m4a", "ogg", "opus" -> LOSSY_320K
                "128k", "128", "standard", "low", "mp3" -> LOSSY_128K
                else -> UNKNOWN
            }
        }
    }
}

data class DuplicateCandidate(
    val track: Track,
    val qualityTier: TrackQualityTier,
    val qualityScore: Int,
    val isLocal: Boolean,
    val isDownloaded: Boolean,
    val locations: List<String> = emptyList()
) {
    val stableKey: String get() = track.stableKey
}

data class DuplicateCluster(
    val id: String,
    val canonicalTitle: String,
    val canonicalArtist: String,
    val matchReason: String,
    val candidates: List<DuplicateCandidate>,
    val recommendedKeepKey: String
) {
    val removableKeys: List<String>
        get() = candidates.map { it.stableKey }.filter { it != recommendedKeepKey }
}

data class DeduplicationResult(
    val clusters: List<DuplicateCluster>,
    val keptTracks: List<Track>,
    val removedTrackKeys: Set<String>
)

/**
 * Detects duplicate tracks by normalized title + artist + duration tolerance
 * and recommends keeping the highest-quality / local / offline-downloaded copy.
 * Aligned with iOS `LibraryDeduplicator.swift`.
 */
object LibraryDeduplicator {
    private val bracketNoiseRegex = Regex(
        """[\[(（【]\s*(?:live|现场|remaster(?:ed)?|flac|hi-?res|sq|hq|320k|128k|无损|母带|伴奏|纯音乐|feat\.?[^)\]}】）]*|ft\.?[^)\]}】）]*)\s*[\])）】]""",
        RegexOption.IGNORE_CASE
    )
    private val nonWordRegex = Regex("""[^\p{L}\p{N}]+""")
    private val featTailRegex = Regex("""\s+(?:feat\.?|ft\.?)\s+.+$""", RegexOption.IGNORE_CASE)

    fun normalizeTitle(raw: String): String {
        var s = toHalfWidth(raw).trim().lowercase()
        s = bracketNoiseRegex.replace(s, " ")
        s = featTailRegex.replace(s, "")
        return nonWordRegex.replace(s, " ").trim()
    }

    fun normalizeArtist(raw: String): String {
        val cleaned = toHalfWidth(raw).trim().lowercase()
        val parts = cleaned.split('/', ',', '&', '、', ';')
            .map { nonWordRegex.replace(it, " ").trim() }
            .filter { it.isNotEmpty() }
            .sorted()
        return parts.joinToString("|").ifEmpty { nonWordRegex.replace(cleaned, " ").trim() }
    }

    fun findDuplicateClusters(
        tracks: List<Track>,
        downloadedQualityByKey: Map<String, AudioQuality> = emptyMap(),
        locationsByKey: Map<String, List<String>> = emptyMap(),
        durationToleranceSec: Double = 5.0
    ): List<DuplicateCluster> {
        // Deduplicate exact same stableKey first while preserving order
        val uniqueTracks = tracks.distinctBy { it.stableKey }
        if (uniqueTracks.size < 2) return emptyList()

        val byCanonicalKey = linkedMapOf<String, MutableList<Track>>()
        for (track in uniqueTracks) {
            val normTitle = normalizeTitle(track.title)
            val normArtist = normalizeArtist(track.artist)
            if (normTitle.isEmpty()) continue
            val groupKey = "$normTitle::$normArtist"
            byCanonicalKey.getOrPut(groupKey) { mutableListOf() }.add(track)
        }

        val clusters = mutableListOf<DuplicateCluster>()
        for ((groupKey, members) in byCanonicalKey) {
            if (members.size < 2) continue
            // Split into duration-compatible sub-clusters (so radio edit vs 10-min live jam don't collide)
            val buckets = mutableListOf<MutableList<Track>>()
            for (t in members) {
                val targetBucket = buckets.firstOrNull { bucket ->
                    bucket.all { existing -> durationsCompatible(existing.durationSec, t.durationSec, durationToleranceSec) }
                }
                if (targetBucket != null) {
                    targetBucket.add(t)
                } else {
                    buckets.add(mutableListOf(t))
                }
            }

            buckets.forEachIndexed { idx, bucket ->
                if (bucket.size < 2) return@forEachIndexed
                val candidates = bucket.map { track ->
                    val dlQuality = downloadedQualityByKey[track.stableKey]
                    val tier = TrackQualityTier.detect(track, dlQuality)
                    val isLocal = track.sourceId.equals("local", ignoreCase = true) ||
                        track.platformCode.equals("local", ignoreCase = true)
                    val isDownloaded = dlQuality != null
                    val score = computeCandidateScore(track, tier, isLocal, isDownloaded)
                    DuplicateCandidate(
                        track = track,
                        qualityTier = tier,
                        qualityScore = score,
                        isLocal = isLocal,
                        isDownloaded = isDownloaded,
                        locations = locationsByKey[track.stableKey].orEmpty()
                    )
                }.sortedByDescending { it.qualityScore }

                val keeper = candidates.first()
                val hasDurationMatch = bucket.count { (it.durationSec ?: 0.0) > 0.0 } >= 2
                val reason = if (hasDurationMatch) "标题 + 歌手 + 时长高度一致" else "标准化标题与歌手一致"
                clusters.add(
                    DuplicateCluster(
                        id = if (buckets.size == 1) groupKey else "$groupKey#$idx",
                        canonicalTitle = keeper.track.title,
                        canonicalArtist = keeper.track.artist,
                        matchReason = reason,
                        candidates = candidates,
                        recommendedKeepKey = keeper.stableKey
                    )
                )
            }
        }
        return clusters
    }

    fun deduplicate(
        tracks: List<Track>,
        downloadedQualityByKey: Map<String, AudioQuality> = emptyMap(),
        durationToleranceSec: Double = 5.0
    ): DeduplicationResult {
        val clusters = findDuplicateClusters(
            tracks = tracks,
            downloadedQualityByKey = downloadedQualityByKey,
            durationToleranceSec = durationToleranceSec
        )
        val removeSet = clusters.flatMap { it.removableKeys }.toSet()
        val kept = tracks.distinctBy { it.stableKey }.filterNot { it.stableKey in removeSet }
        return DeduplicationResult(
            clusters = clusters,
            keptTracks = kept,
            removedTrackKeys = removeSet
        )
    }

    private fun durationsCompatible(a: Double?, b: Double?, toleranceSec: Double): Boolean {
        if (a == null || b == null || a <= 0.0 || b <= 0.0) return true
        return abs(a - b) <= toleranceSec
    }

    private fun computeCandidateScore(
        track: Track,
        tier: TrackQualityTier,
        isLocal: Boolean,
        isDownloaded: Boolean
    ): Int {
        var score = tier.rank * 100
        if (isLocal) score += 60
        if (isDownloaded) score += 45
        if (!track.artworkUrl.isNullOrBlank()) score += 10
        if (!track.album.isNullOrBlank()) score += 8
        if ((track.durationSec ?: 0.0) > 0.0) score += 4
        return score
    }

    private fun toHalfWidth(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            when {
                ch == '\u3000' -> sb.append(' ')
                ch.code in 0xFF01..0xFF5E -> sb.append((ch.code - 0xFEE0).toChar())
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }
}
