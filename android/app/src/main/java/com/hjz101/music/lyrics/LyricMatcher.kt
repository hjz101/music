package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.Track
import kotlin.math.abs
import kotlin.math.min

/**
 * Improves lyric matching accuracy across installed plugins:
 * - Normalizes titles/artists (strips brackets/suffixes/feat tags, full-width -> half-width)
 * - Penalizes version mismatches (DJ / Remix / Live / Cover / 伴奏 / 翻唱)
 * - Scores duration proximity & lyric document richness (word-level > synced > unsynced)
 */
object LyricMatcher {
    private val bracketRegex = Regex("""[\(\[（【《<].*?[\)\]）】》>]""")
    private val featRegex = Regex("""(?i)\b(feat|ft|featuring)\.?\s+.*$""")
    private val artistSplitRegex = Regex("""(?i)\s*(/|&|,|、|;| feat\.? | ft\.? | x |×)\s*""")
    private val nonWordRegex = Regex("""[\s\-_—·.,!?，。！？：:;；"'`~]+""")

    private val variantKeywords = listOf(
        "dj", "remix", "live", "cover", "instrumental", "karaoke", "acapella", "speed up", "sped up", "slowed",
        "翻唱", "伴奏", "现场", "纯音乐", "铃声", "片段", "加速", "降调", "吉他版", "钢琴版", "女生版", "男生版", "戏腔版"
    )

    private val instrumentalPlaceholders = listOf(
        "纯音乐，请欣赏", "纯音乐,请欣赏", "纯音乐", "此歌曲为没有填词的纯音乐", "instrumental"
    )

    fun cleanTitle(raw: String): String {
        val noBrackets = bracketRegex.replace(raw, " ")
        val noFeat = featRegex.replace(noBrackets, " ")
        val beforeDash = noFeat.substringBefore(" - ").ifBlank { noFeat }
        return normalizeCompact(beforeDash)
    }

    fun buildSearchQuery(track: Track): String {
        val clean = bracketRegex.replace(track.title, " ")
            .let { featRegex.replace(it, " ") }
            .replace(Regex("\\s+"), " ")
            .trim()
            .ifBlank { track.title.trim() }
        val artist = track.artist.split(artistSplitRegex).firstOrNull()?.trim().orEmpty()
        return if (artist.isNotBlank() && artist != "未知歌手" && artist != "Unknown") {
            "$clean $artist"
        } else {
            clean
        }
    }

    /**
     * Scores how well [candidate] matches [target] track for lyric fetching.
     * Higher is better; scores below 38 should be rejected as likely wrong songs.
     */
    fun scoreCandidateTrack(target: Track, candidate: Track): Double {
        var score = 0.0

        val tTitle = cleanTitle(target.title)
        val cTitle = cleanTitle(candidate.title)
        val tRaw = normalizeCompact(target.title)
        val cRaw = normalizeCompact(candidate.title)

        score += when {
            tTitle.isNotEmpty() && tTitle == cTitle -> 52.0
            tRaw.isNotEmpty() && tRaw == cRaw -> 50.0
            tTitle.isNotEmpty() && cTitle.isNotEmpty() && (tTitle.contains(cTitle) || cTitle.contains(tTitle)) -> {
                val ratio = min(tTitle.length, cTitle.length).toDouble() / maxOf(tTitle.length, cTitle.length).coerceAtLeast(1)
                22.0 + 20.0 * ratio
            }
            else -> 32.0 * charJaccard(tTitle, cTitle)
        }

        val tArtists = splitArtists(target.artist)
        val cArtists = splitArtists(candidate.artist)
        if (tArtists.isNotEmpty() && cArtists.isNotEmpty()) {
            val exactOverlap = tArtists.any { ta -> cArtists.any { ca -> ta == ca } }
            val partialOverlap = tArtists.any { ta -> cArtists.any { ca -> ta.contains(ca) || ca.contains(ta) } }
            score += when {
                exactOverlap -> 30.0
                partialOverlap -> 20.0
                else -> -12.0
            }
        }

        val tDur = target.durationSec?.takeIf { it > 10.0 }
        val cDur = candidate.durationSec?.takeIf { it > 10.0 }
        if (tDur != null && cDur != null) {
            val diff = abs(tDur - cDur)
            score += when {
                diff <= 2.0 -> 20.0
                diff <= 5.0 -> 14.0
                diff <= 10.0 -> 6.0
                diff <= 18.0 -> -4.0
                else -> -18.0
            }
        }

        // Penalize DJ/Live/Remix/Cover/伴奏 mismatch unless target itself has that keyword
        val targetLower = target.title.lowercase()
        val candLower = candidate.title.lowercase()
        for (kw in variantKeywords) {
            val targetHas = targetLower.contains(kw)
            val candHas = candLower.contains(kw)
            if (candHas && !targetHas) {
                score -= 26.0
                break
            } else if (targetHas && candHas) {
                score += 6.0
                break
            }
        }

        return score
    }

    /**
     * Scores a parsed [LyricDocument] by quality & completeness.
     */
    fun scoreLyricDocument(doc: LyricDocument?): Int {
        if (doc == null || doc.lines.isEmpty()) return 0
        if (doc.lines.size <= 2) {
            val combined = doc.lines.joinToString(" ") { it.text }.lowercase()
            if (instrumentalPlaceholders.any { combined.contains(it) }) return 5
        }
        val base = when {
            doc.isSynced && doc.hasWordTiming -> 115
            doc.isSynced -> 65
            else -> 20
        }
        val lineBonus = min(doc.lines.size, 30)
        val transBonus = if (doc.lines.any { !it.translation.isNullOrBlank() }) 10 else 0
        return base + lineBonus + transBonus
    }

    private fun splitArtists(raw: String): List<String> =
        raw.split(artistSplitRegex)
            .map { normalizeCompact(it) }
            .filter { it.isNotEmpty() && it != "未知歌手" && it != "unknown" }

    private fun normalizeCompact(input: String): String =
        nonWordRegex.replace(toHalfWidth(input).lowercase(), "")

    private fun toHalfWidth(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            when {
                ch == '\u3000' -> sb.append(' ')
                ch in '\uFF01'..'\uFF5E' -> sb.append((ch.code - 0xFEE0).toChar())
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    private fun charJaccard(a: String, b: String): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        val setA = a.toSet()
        val setB = b.toSet()
        val inter = setA.intersect(setB).size
        val union = setA.union(setB).size
        return if (union == 0) 0.0 else inter.toDouble() / union.toDouble()
    }
}
