package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import com.hjz101.music.model.LyricWord
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

object LrcParser {
    private val lineTimestampRegex = Regex("""\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?]""")
    private val enhancedTagRegex = Regex("""<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>""")
    private val yrcLineRegex = Regex("""^\[(\d+),\s*(\d+)](.*)$""")
    private val yrcWordRegex = Regex("""\((\d+),(\d+),\d+\)([^(]*)""")
    private val qrcWordRegex = Regex("""([^()]+)\((\d+),(\d+)\)""")
    private val offsetRegex = Regex("""^\[offset:\s*([+-]?\d+)\s*]$""", RegexOption.IGNORE_CASE)
    private val metadataTagRegex = Regex("""^\[(ti|ar|al|by|re|ve|length|sign|qq|total|hash|id):.*]$""", RegexOption.IGNORE_CASE)

    // Non-sung credit / copyright lines commonly injected at intro/outro of synced lyrics
    private val creditLineRegex = Regex(
        """^(?:(?:作词|作曲|编曲|词曲|词|曲|填词|谱曲|制作人|制作|混音|混音师|母带|母带工程|录音|录音师|录音室|和声|和声编写|配唱制作人|监制|出品|出品人|策划|统筹|宣发|宣传|企划|吉他|贝斯|鼓|钢琴|弦乐|笛子|二胡|琵琶|古筝|缩混|人声编辑|封面设计|视觉设计|版权声明|版权|版权所有|著作权|OP|SP|Lyrics?\s*by|Composed\s*by|Arranged\s*by|Produced\s*by|Written\s*by|Mixed\s*by|Mastered\s*by|Vocal|Guitar|Bass|Drums|Piano|Arranger|Producer|Composer|Lyricist)\s*[:：/]|(?:未经(?:著作权人|书面)?许可|版权归|本歌曲|QQ音乐|网易云音乐|酷狗音乐|酷我音乐|汽水音乐|词曲版权|腾讯音乐人))""",
        RegexOption.IGNORE_CASE
    )
    private val creditSongHeaderRegex = Regex("""^.{1,30}\s*-\s*.{1,25}$""")

    // Inline duet role markers such as "男：...", "女：...", "合：...", "周杰伦：..."
    private val duetRoleRegex = Regex("""^([\u4e00-\u9fa5A-Za-z0-9·]{1,8})\s*[:：]\s*(.+)$""")
    private val chorusRoleNames = setOf("合", "合唱", "齐", "齐唱", "众", "all", "both", "chorus", "together")

    fun parse(lyric: String, translation: String? = null): LyricDocument {
        val (rawMainLines, mainOffset, mainSynced) = parseSingle(lyric, inheritedOffsetSec = 0.0)
        val mergedInline = if (mainSynced) mergeSameTimestampBilingual(rawMainLines) else rawMainLines
        val cleanedCredits = stripNonSungCreditLines(mergedInline)
        val withDuet = applyDuetAlignment(cleanedCredits)
        val withEndTimes = if (mainSynced) finalizeEndTimes(withDuet) else withDuet

        if (!translation.isNullOrBlank() && mainSynced && withEndTimes.isNotEmpty()) {
            val (transLines, _, transSynced) = parseSingle(translation, inheritedOffsetSec = mainOffset)
            if (transSynced && transLines.isNotEmpty()) {
                val usedTrans = BooleanArray(transLines.size)
                val merged = withEndTimes.map { line ->
                    if (!line.translation.isNullOrBlank()) {
                        line
                    } else {
                        var bestIdx = -1
                        var bestDiff = Double.MAX_VALUE
                        for (i in transLines.indices) {
                            if (usedTrans[i]) continue
                            val diff = abs(transLines[i].timeSec - line.timeSec)
                            if (diff <= 0.55 && diff < bestDiff) {
                                bestDiff = diff
                                bestIdx = i
                            }
                        }
                        if (bestIdx >= 0) {
                            usedTrans[bestIdx] = true
                            line.copy(translation = transLines[bestIdx].text)
                        } else {
                            line
                        }
                    }
                }
                return LyricDocument(lines = merged, isSynced = true)
            }
        }
        return LyricDocument(lines = withEndTimes, isSynced = mainSynced)
    }

    /**
     * Removes non-sung credit & copyright notices (作词/作曲/编曲/版权声明) from
     * intro/outro sections while safeguarding short or all-credit documents.
     */
    private fun stripNonSungCreditLines(lines: List<LyricLine>): List<LyricLine> {
        if (lines.size < 4) return lines
        val filtered = lines.filterIndexed { idx, line ->
            val trimmed = line.text.trim()
            val isExplicitCredit = creditLineRegex.containsMatchIn(trimmed)
            val isIntroTitleBanner = idx == 0 && line.timeSec <= 2.5 && creditSongHeaderRegex.matches(trimmed)
            !(isExplicitCredit || isIntroTitleBanner)
        }
        return if (filtered.size >= 2) filtered else lines
    }

    /**
     * Detects multi-vocalist duet role markers ("男：", "女：", "合：", or named vocalists).
     * Only activates when at least 2 distinct solo roles appear across the song.
     */
    private fun applyDuetAlignment(lines: List<LyricLine>): List<LyricLine> {
        if (lines.size < 2) return lines
        val roleOrder = mutableListOf<String>()
        val parsedRoles = lines.map { line ->
            val m = duetRoleRegex.matchEntire(line.text.trim())
            if (m != null) {
                val role = m.groupValues[1].trim()
                val lower = role.lowercase()
                if (lower !in chorusRoleNames && role !in roleOrder) {
                    roleOrder.add(role)
                }
                role
            } else {
                null
            }
        }
        // Only activate duet alignment when 2..3 distinct solo vocalists are detected
        if (roleOrder.size !in 2..3) return lines
        val primaryRole = roleOrder[0]
        val secondaryRole = roleOrder[1]

        var currentAlignment = LyricAlignment.CENTER
        return lines.mapIndexed { idx, line ->
            val role = parsedRoles[idx]
            if (role != null) {
                currentAlignment = when {
                    role.lowercase() in chorusRoleNames -> LyricAlignment.CENTER
                    role == primaryRole -> LyricAlignment.START
                    role == secondaryRole -> LyricAlignment.END
                    else -> LyricAlignment.CENTER
                }
            }
            line.copy(alignment = currentAlignment)
        }
    }

    /**
     * Returns exact word-level timestamps if present, or synthesizes natural
     * character/word karaoke timing across the line duration for standard LRC.
     */
    fun buildKaraokeWords(line: LyricLine, nextLineTimeSec: Double? = null): List<LyricWord> {
        if (line.words.isNotEmpty()) return line.words
        val text = line.text
        if (text.isBlank()) return emptyList()

        val tokens = tokenizeForKaraoke(text)
        if (tokens.isEmpty()) return emptyList()

        val rawEnd = when {
            line.endTimeSec != null && line.endTimeSec > line.timeSec + 0.05 -> line.endTimeSec
            nextLineTimeSec != null && nextLineTimeSec > line.timeSec + 0.05 -> nextLineTimeSec
            else -> line.timeSec + max(2.0, tokens.size * 0.32)
        }
        val rawSpan = (rawEnd - line.timeSec).coerceAtLeast(0.4)
        // Avoid dragging a short line across a long 15-second instrumental break
        val maxNaturalSpan = max(2.4, tokens.size * 0.45)
        val effectiveSpan = min(rawSpan * 0.94, maxNaturalSpan).coerceAtLeast(0.35)

        val weights = tokens.map { tokenWeight(it) }
        val totalWeight = weights.sum().coerceAtLeast(0.1)

        var cursor = line.timeSec
        return tokens.mapIndexed { idx, token ->
            val dur = effectiveSpan * (weights[idx] / totalWeight)
            val end = cursor + max(0.04, dur)
            val word = LyricWord(text = token, startSec = cursor, endSec = end)
            cursor = end
            word
        }
    }

    private fun tokenizeForKaraoke(text: String): List<String> {
        val tokens = mutableListOf<String>()
        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (isWordChar(ch)) {
                val start = i
                while (i < text.length && isWordChar(text[i])) i++
                while (i < text.length && (text[i] == ' ' || isTrailingPunct(text[i]))) i++
                tokens.add(text.substring(start, i))
            } else if (ch == ' ' || isTrailingPunct(ch)) {
                if (tokens.isNotEmpty()) {
                    tokens[tokens.lastIndex] = tokens.last() + ch
                } else {
                    tokens.add(ch.toString())
                }
                i++
            } else {
                var token = ch.toString()
                i++
                while (i < text.length && isTrailingPunct(text[i])) {
                    token += text[i]
                    i++
                }
                tokens.add(token)
            }
        }
        return tokens
    }

    private fun isWordChar(ch: Char): Boolean =
        ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '\'' || ch == '-'

    private fun isTrailingPunct(ch: Char): Boolean =
        ch in ",.!?;:，。！？；：、…~～)）]】》」』\"'"

    private fun tokenWeight(token: String): Double {
        val core = token.trim()
        if (core.isEmpty()) return 0.25
        val isLatin = core.all { isWordChar(it) || isTrailingPunct(it) }
        return if (isLatin) {
            0.55 + min(core.length, 10) * 0.16
        } else {
            1.0
        }
    }

    private data class ParsedSingle(
        val lines: List<LyricLine>,
        val offsetSec: Double,
        val isSynced: Boolean
    )

    private fun parseSingle(raw: String, inheritedOffsetSec: Double): ParsedSingle {
        val normalized = decodeHtmlEntities(raw).replace("\r\n", "\n").replace("\r", "\n")
        val rawLines = normalized.split("\n")

        var offsetSec = inheritedOffsetSec
        for (line in rawLines) {
            val m = offsetRegex.matchEntire(line.trim())
            if (m != null) {
                val ms = m.groupValues[1].toDoubleOrNull() ?: 0.0
                offsetSec = ms / 1000.0
                break
            }
        }

        val synced = mutableListOf<LyricLine>()
        val plain = mutableListOf<String>()

        for (rawLine in rawLines) {
            val trimmed = rawLine.trim()
            if (trimmed.isEmpty()) continue
            if (offsetRegex.matches(trimmed) || metadataTagRegex.matches(trimmed)) continue
            if (trimmed.startsWith("{") && trimmed.endsWith("}")) continue

            // 1. NetEase YRC / QQ QRC line: [startMs,durationMs]...
            val yrcMatch = yrcLineRegex.matchEntire(trimmed)
            if (yrcMatch != null) {
                val startMs = yrcMatch.groupValues[1].toDoubleOrNull() ?: 0.0
                val durMs = yrcMatch.groupValues[2].toDoubleOrNull() ?: 0.0
                val body = yrcMatch.groupValues[3]
                val lineStartSec = max(0.0, startMs / 1000.0 - offsetSec)
                val lineEndSec = if (durMs > 0) max(lineStartSec + 0.05, (startMs + durMs) / 1000.0 - offsetSec) else null

                val yrcMatches = yrcWordRegex.findAll(body).toList()
                if (yrcMatches.isNotEmpty()) {
                    val words = mutableListOf<LyricWord>()
                    val sb = StringBuilder()
                    for (wm in yrcMatches) {
                        val wStartMs = wm.groupValues[1].toDoubleOrNull() ?: startMs
                        val wDurMs = wm.groupValues[2].toDoubleOrNull() ?: 0.0
                        val wText = wm.groupValues[3]
                        if (wText.isEmpty()) continue
                        val ws = max(0.0, wStartMs / 1000.0 - offsetSec)
                        val we = max(ws + 0.04, (wStartMs + max(40.0, wDurMs)) / 1000.0 - offsetSec)
                        words.add(LyricWord(text = wText, startSec = ws, endSec = we))
                        sb.append(wText)
                    }
                    val fullText = sb.toString().trim()
                    if (fullText.isNotEmpty()) {
                        synced.add(
                            LyricLine(
                                timeSec = lineStartSec,
                                text = fullText,
                                endTimeSec = lineEndSec,
                                words = words
                            )
                        )
                    }
                    continue
                }

                // QQ Music QRC format: [startMs,durMs]word(wordStartMs,wordDurMs)
                val qrcMatches = qrcWordRegex.findAll(body).toList()
                if (qrcMatches.isNotEmpty()) {
                    val words = mutableListOf<LyricWord>()
                    val sb = StringBuilder()
                    for (qm in qrcMatches) {
                        val wText = qm.groupValues[1]
                        val rawStart = qm.groupValues[2].toDoubleOrNull() ?: startMs
                        val wDurMs = qm.groupValues[3].toDoubleOrNull() ?: 0.0
                        if (wText.isEmpty()) continue
                        val absStartMs = if (rawStart < startMs && startMs >= 1000.0) startMs + rawStart else rawStart
                        val ws = max(0.0, absStartMs / 1000.0 - offsetSec)
                        val we = max(ws + 0.04, (absStartMs + max(40.0, wDurMs)) / 1000.0 - offsetSec)
                        words.add(LyricWord(text = wText, startSec = ws, endSec = we))
                        sb.append(wText)
                    }
                    val fullText = sb.toString().trim()
                    if (fullText.isNotEmpty()) {
                        synced.add(
                            LyricLine(
                                timeSec = lineStartSec,
                                text = fullText,
                                endTimeSec = lineEndSec,
                                words = words
                            )
                        )
                    }
                    continue
                }
            }

            // 2. Standard or Enhanced LRC line
            val matches = lineTimestampRegex.findAll(trimmed).toList()
            if (matches.isNotEmpty()) {
                val bodyWithoutLineTags = lineTimestampRegex.replace(trimmed, "")
                val enhancedMatches = enhancedTagRegex.findAll(bodyWithoutLineTags).toList()
                val textBody = enhancedTagRegex.replace(bodyWithoutLineTags, "").trim()
                if (textBody.isEmpty()) continue

                val parsedWords = if (enhancedMatches.isNotEmpty() && matches.size == 1) {
                    parseEnhancedWords(bodyWithoutLineTags, enhancedMatches, offsetSec)
                } else {
                    emptyList()
                }

                for (m in matches) {
                    val t = parseTimestampSeconds(m.groupValues[1], m.groupValues[2], m.groupValues[3], offsetSec)
                    synced.add(
                        LyricLine(
                            timeSec = t,
                            text = textBody,
                            words = parsedWords
                        )
                    )
                }
            } else {
                plain.add(trimmed)
            }
        }

        return if (synced.isNotEmpty()) {
            ParsedSingle(synced.sortedBy { it.timeSec }, offsetSec, true)
        } else {
            ParsedSingle(plain.map { LyricLine(0.0, it) }, offsetSec, false)
        }
    }

    private fun parseEnhancedWords(
        body: String,
        matches: List<MatchResult>,
        offsetSec: Double
    ): List<LyricWord> {
        val rawSegments = mutableListOf<Pair<Double, String>>()
        for (i in matches.indices) {
            val m = matches[i]
            val startSec = parseTimestampSeconds(m.groupValues[1], m.groupValues[2], m.groupValues[3], offsetSec)
            val segStart = m.range.last + 1
            val segEnd = if (i + 1 < matches.size) matches[i + 1].range.first else body.length
            val segText = body.substring(segStart, segEnd)
            if (segText.isNotEmpty()) {
                rawSegments.add(startSec to segText)
            }
        }
        if (rawSegments.isEmpty()) return emptyList()
        return rawSegments.mapIndexed { idx, (start, text) ->
            val nextStart = rawSegments.getOrNull(idx + 1)?.first
            val end = if (nextStart != null && nextStart > start + 0.03) nextStart else start + 0.5
            LyricWord(text = text, startSec = start, endSec = end)
        }
    }

    private fun parseTimestampSeconds(minStr: String, secStr: String, fracStr: String, offsetSec: Double): Double {
        val mins = minStr.toDoubleOrNull() ?: 0.0
        val secs = secStr.toDoubleOrNull() ?: 0.0
        val frac = when (fracStr.length) {
            1 -> (fracStr.toDoubleOrNull() ?: 0.0) / 10.0
            2 -> (fracStr.toDoubleOrNull() ?: 0.0) / 100.0
            3 -> (fracStr.toDoubleOrNull() ?: 0.0) / 1000.0
            else -> 0.0
        }
        return max(0.0, mins * 60.0 + secs + frac - offsetSec)
    }

    private fun mergeSameTimestampBilingual(lines: List<LyricLine>): List<LyricLine> {
        if (lines.size < 2) return lines
        val result = mutableListOf<LyricLine>()
        for (line in lines) {
            val prev = result.lastOrNull()
            if (prev != null &&
                prev.translation.isNullOrBlank() &&
                abs(line.timeSec - prev.timeSec) <= 0.08 &&
                !prev.text.equals(line.text, ignoreCase = true)
            ) {
                result[result.lastIndex] = prev.copy(
                    translation = line.text,
                    words = prev.words.ifEmpty { line.words },
                    endTimeSec = prev.endTimeSec ?: line.endTimeSec
                )
            } else {
                result.add(line)
            }
        }
        return result
    }

    private fun finalizeEndTimes(lines: List<LyricLine>): List<LyricLine> {
        return lines.mapIndexed { idx, line ->
            val nextStart = lines.getOrNull(idx + 1)?.timeSec
            val resolvedEnd = when {
                line.endTimeSec != null && line.endTimeSec > line.timeSec + 0.05 -> line.endTimeSec
                nextStart != null && nextStart > line.timeSec + 0.05 -> nextStart
                else -> line.timeSec + 4.0
            }
            val fixedWords = if (line.words.isNotEmpty()) {
                line.words.mapIndexed { wIdx, w ->
                    if (wIdx == line.words.lastIndex) {
                        val end = max(w.startSec + 0.08, min(resolvedEnd, max(w.endSec, resolvedEnd)))
                        w.copy(endSec = end)
                    } else {
                        val nextWStart = line.words[wIdx + 1].startSec
                        val end = if (w.endSec <= w.startSec) max(w.startSec + 0.05, nextWStart) else w.endSec
                        w.copy(endSec = end)
                    }
                }
            } else {
                emptyList()
            }
            line.copy(endTimeSec = resolvedEnd, words = fixedWords)
        }
    }

    private fun decodeHtmlEntities(input: String): String {
        if (!input.contains('&')) return input
        return input
            .replace("&apos;", "'")
            .replace("&#39;", "'")
            .replace("&quot;", "\"")
            .replace("&amp;", "&")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&nbsp;", " ")
    }
}
