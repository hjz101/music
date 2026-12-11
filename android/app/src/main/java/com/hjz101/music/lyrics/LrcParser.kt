package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import kotlin.math.abs
import kotlin.math.max

object LrcParser {
    private val lineTimestampRegex = Regex("""\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?]""")
    private val enhancedTagRegex = Regex("""<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>""")
    private val yrcLineRegex = Regex("""^\[(\d+),\s*(\d+)](.*)$""")
    private val yrcWordRegex = Regex("""\((\d+),(\d+),\d+\)([^(]*)""")
    private val offsetRegex = Regex("""^\[offset:\s*([+-]?\d+)\s*]$""", RegexOption.IGNORE_CASE)
    private val metadataTagRegex = Regex("""^\[(ti|ar|al|by|re|ve|length|sign|qq|total|hash):.*]$""", RegexOption.IGNORE_CASE)

    fun parse(lyric: String, translation: String? = null): LyricDocument {
        val (mainLines, mainOffset, mainSynced) = parseSingle(lyric, inheritedOffsetSec = 0.0)
        if (!translation.isNullOrBlank() && mainSynced && mainLines.isNotEmpty()) {
            val (transLines, _, transSynced) = parseSingle(translation, inheritedOffsetSec = mainOffset)
            if (transSynced && transLines.isNotEmpty()) {
                val merged = mainLines.map { line ->
                    val match = transLines.minByOrNull { abs(it.timeSec - line.timeSec) }
                    if (match != null && abs(match.timeSec - line.timeSec) <= 0.6) {
                        line.copy(translation = match.text)
                    } else {
                        line
                    }
                }
                return LyricDocument(lines = merged, isSynced = true)
            }
        }
        return LyricDocument(lines = mainLines, isSynced = mainSynced)
    }

    private data class ParsedSingle(
        val lines: List<LyricLine>,
        val offsetSec: Double,
        val isSynced: Boolean
    )

    private fun parseSingle(raw: String, inheritedOffsetSec: Double): ParsedSingle {
        val normalized = raw.replace("\r\n", "\n").replace("\r", "\n")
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
            if (trimmed.startsWith("{") && trimmed.endsWith("}")) continue // skip NetEase JSON metadata lines

            // NetEase YRC line: [startMs,durationMs](wordStartMs,wordDurMs,0)word
            val yrcMatch = yrcLineRegex.matchEntire(trimmed)
            if (yrcMatch != null) {
                val startMs = yrcMatch.groupValues[1].toDoubleOrNull() ?: 0.0
                val body = yrcMatch.groupValues[3]
                val words = yrcWordRegex.findAll(body).joinToString("") { it.groupValues[3] }.trim()
                if (words.isNotEmpty()) {
                    synced.add(LyricLine(timeSec = max(0.0, startMs / 1000.0 - offsetSec), text = words))
                }
                continue
            }

            // Standard or Enhanced LRC line
            val matches = lineTimestampRegex.findAll(trimmed).toList()
            if (matches.isNotEmpty()) {
                val textBody = lineTimestampRegex.replace(trimmed, "")
                    .let { enhancedTagRegex.replace(it, "") }
                    .trim()
                if (textBody.isEmpty()) continue
                for (m in matches) {
                    val mins = m.groupValues[1].toDoubleOrNull() ?: 0.0
                    val secs = m.groupValues[2].toDoubleOrNull() ?: 0.0
                    val fracStr = m.groupValues[3]
                    val frac = when (fracStr.length) {
                        1 -> (fracStr.toDoubleOrNull() ?: 0.0) / 10.0
                        2 -> (fracStr.toDoubleOrNull() ?: 0.0) / 100.0
                        3 -> (fracStr.toDoubleOrNull() ?: 0.0) / 1000.0
                        else -> 0.0
                    }
                    val t = max(0.0, mins * 60.0 + secs + frac - offsetSec)
                    synced.add(LyricLine(timeSec = t, text = textBody))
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
}
