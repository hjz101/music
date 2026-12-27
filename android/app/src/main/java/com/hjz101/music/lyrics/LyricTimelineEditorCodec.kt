package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.Locale
import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong

@Serializable
data class EditableLyricLine(
    val id: String = UUID.randomUUID().toString(),
    val timeSec: Double,
    val text: String,
    val translation: String? = null,
    val alignment: LyricAlignment = LyricAlignment.CENTER
) {
    companion object {
        fun normalizedTime(raw: Double): Double {
            if (!raw.isFinite()) return 0.0
            val clamped = max(0.0, raw)
            return (clamped * 1000.0).roundToLong() / 1000.0
        }

        fun normalizedOptionalText(raw: String?): String? =
            raw?.trim()?.takeIf { it.isNotEmpty() }
    }
}

/**
 * Interactive lyric timeline manipulation and LRC / SRT (SubRip) parse & export codec.
 * Aligned with iOS `LyricTimelineEditorCodec.swift`.
 */
object LyricTimelineEditorCodec {
    private val srtTimeLineRegex = Regex(
        """^(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})"""
    )

    fun editableLines(document: LyricDocument): List<EditableLyricLine> =
        document.lines.map { line ->
            EditableLyricLine(
                timeSec = EditableLyricLine.normalizedTime(line.timeSec),
                text = line.text,
                translation = EditableLyricLine.normalizedOptionalText(line.translation),
                alignment = line.alignment
            )
        }

    fun toLyricDocument(lines: List<EditableLyricLine>): LyricDocument {
        val sorted = sortedByTimestamp(lines)
        val lyricLines = sorted.map { item ->
            LyricLine(
                timeSec = EditableLyricLine.normalizedTime(item.timeSec),
                text = item.text,
                translation = EditableLyricLine.normalizedOptionalText(item.translation),
                alignment = item.alignment
            )
        }
        return LyricDocument(lines = lyricLines, isSynced = lyricLines.isNotEmpty())
    }

    fun sortedByTimestamp(lines: List<EditableLyricLine>): List<EditableLyricLine> =
        lines.withIndex()
            .sortedWith(compareBy<IndexedValue<EditableLyricLine>> { it.value.timeSec }.thenBy { it.index })
            .map { it.value }

    fun adjustLineTimestamp(lines: List<EditableLyricLine>, id: String, deltaSec: Double): List<EditableLyricLine> {
        if (!deltaSec.isFinite()) return lines
        return lines.map { item ->
            if (item.id == id) item.copy(timeSec = EditableLyricLine.normalizedTime(item.timeSec + deltaSec)) else item
        }
    }

    fun setLineTimestamp(lines: List<EditableLyricLine>, id: String, timeSec: Double): List<EditableLyricLine> =
        lines.map { item ->
            if (item.id == id) item.copy(timeSec = EditableLyricLine.normalizedTime(timeSec)) else item
        }

    fun batchShift(lines: List<EditableLyricLine>, selectedIds: Set<String>, deltaSec: Double): List<EditableLyricLine> {
        if (selectedIds.isEmpty() || !deltaSec.isFinite()) return lines
        return lines.map { item ->
            if (item.id in selectedIds) {
                item.copy(timeSec = EditableLyricLine.normalizedTime(item.timeSec + deltaSec))
            } else {
                item
            }
        }
    }

    fun shiftAll(lines: List<EditableLyricLine>, deltaSec: Double): List<EditableLyricLine> {
        if (!deltaSec.isFinite() || deltaSec == 0.0) return lines
        return lines.map { it.copy(timeSec = EditableLyricLine.normalizedTime(it.timeSec + deltaSec)) }
    }

    fun updateLineText(
        lines: List<EditableLyricLine>,
        id: String,
        text: String,
        translation: String?
    ): List<EditableLyricLine> = lines.map { item ->
        if (item.id == id) {
            item.copy(text = text, translation = EditableLyricLine.normalizedOptionalText(translation))
        } else {
            item
        }
    }

    fun insertLine(lines: List<EditableLyricLine>, timeSec: Double, text: String, translation: String? = null): List<EditableLyricLine> {
        val added = EditableLyricLine(
            timeSec = EditableLyricLine.normalizedTime(timeSec),
            text = text,
            translation = EditableLyricLine.normalizedOptionalText(translation)
        )
        return sortedByTimestamp(lines + added)
    }

    fun deleteLine(lines: List<EditableLyricLine>, id: String): List<EditableLyricLine> =
        lines.filterNot { it.id == id }

    // ==================== Parsing ====================

    fun parseLrc(rawLrc: String, translationLrc: String? = null): List<EditableLyricLine> =
        editableLines(LrcParser.parse(rawLrc, translationLrc))

    fun parseSrt(rawSrt: String): List<EditableLyricLine> {
        val blocks = rawSrt.replace("\uFEFF", "").replace("\r\n", "\n").split(Regex("""\n\s*\n"""))
        val out = mutableListOf<EditableLyricLine>()
        for (block in blocks) {
            val rows = block.lines().map { it.trim() }.filter { it.isNotEmpty() }
            if (rows.size < 2) continue
            val timeIdx = rows.indexOfFirst { srtTimeLineRegex.containsMatchIn(it) }
            if (timeIdx < 0 || timeIdx + 1 >= rows.size) continue
            val m = srtTimeLineRegex.find(rows[timeIdx]) ?: continue
            val h = m.groupValues[1].toIntOrNull() ?: 0
            val min = m.groupValues[2].toIntOrNull() ?: 0
            val sec = m.groupValues[3].toIntOrNull() ?: 0
            val msStr = m.groupValues[4].padEnd(3, '0').take(3)
            val ms = msStr.toIntOrNull() ?: 0
            val startSec = h * 3600.0 + min * 60.0 + sec + ms / 1000.0
            val bodyRows = rows.subList(timeIdx + 1, rows.size)
            val primary = bodyRows.firstOrNull().orEmpty()
            val translation = if (bodyRows.size > 1) bodyRows.drop(1).joinToString(" ") else null
            if (primary.isNotEmpty()) {
                out.add(
                    EditableLyricLine(
                        timeSec = EditableLyricLine.normalizedTime(startSec),
                        text = primary,
                        translation = EditableLyricLine.normalizedOptionalText(translation)
                    )
                )
            }
        }
        return sortedByTimestamp(out)
    }

    // ==================== Formatting & Export ====================

    /**
     * Formats seconds as `[mm:ss.xx]` with safe centisecond carry (never emits `[00:60.00]`).
     */
    fun formatLrcTimestamp(seconds: Double): String {
        val clamped = if (seconds.isFinite()) max(0.0, seconds) else 0.0
        val totalCs = (clamped * 100.0).roundToInt()
        val cs = totalCs % 100
        val totalSec = totalCs / 100
        val secs = totalSec % 60
        val mins = totalSec / 60
        return String.format(Locale.US, "[%02d:%02d.%02d]", mins, secs, cs)
    }

    /**
     * Formats seconds as SubRip `HH:MM:SS,mmm` with safe millisecond carry.
     */
    fun formatSrtTimestamp(seconds: Double): String {
        val clamped = if (seconds.isFinite()) max(0.0, seconds) else 0.0
        val totalMs = (clamped * 1000.0).roundToLong()
        val ms = totalMs % 1000
        val totalSec = totalMs / 1000
        val secs = totalSec % 60
        val totalMin = totalSec / 60
        val mins = totalMin % 60
        val hours = totalMin / 60
        return String.format(Locale.US, "%02d:%02d:%02d,%03d", hours, mins, secs, ms)
    }

    fun serializeLrc(
        lines: List<EditableLyricLine>,
        title: String? = null,
        artist: String? = null,
        album: String? = null,
        includeTranslationsInline: Boolean = false
    ): String {
        val rows = mutableListOf<String>()
        sanitizeTag(title)?.let { rows.add("[ti:$it]") }
        sanitizeTag(artist)?.let { rows.add("[ar:$it]") }
        sanitizeTag(album)?.let { rows.add("[al:$it]") }

        for (line in sortedByTimestamp(lines)) {
            val primary = sanitizeSingleLine(line.text)
            val trans = line.translation?.let { sanitizeSingleLine(it) }
            if (primary.isEmpty() && trans.isNullOrEmpty()) continue
            val stamp = formatLrcTimestamp(line.timeSec)
            rows.add(stamp + primary)
            if (includeTranslationsInline && !trans.isNullOrEmpty()) {
                rows.add(stamp + trans)
            }
        }
        return rows.joinToString("\n")
    }

    fun serializeSrt(
        lines: List<EditableLyricLine>,
        trackDurationSec: Double? = null,
        defaultLastLineDurationSec: Double = 4.0,
        includeTranslations: Boolean = true
    ): String {
        val filtered = sortedByTimestamp(lines).filter { item ->
            item.text.isNotBlank() || (includeTranslations && !item.translation.isNullOrBlank())
        }
        if (filtered.isEmpty()) return ""
        val fallbackSpan = if (defaultLastLineDurationSec.isFinite()) max(0.5, defaultLastLineDurationSec) else 4.0

        return filtered.mapIndexed { idx, line ->
            val start = EditableLyricLine.normalizedTime(line.timeSec)
            val end = when {
                idx + 1 < filtered.size -> {
                    val nextStart = EditableLyricLine.normalizedTime(filtered[idx + 1].timeSec)
                    if (nextStart > start + 0.05) nextStart else start + 0.5
                }
                trackDurationSec != null && trackDurationSec.isFinite() && trackDurationSec > start + 0.1 ->
                    min(trackDurationSec, start + fallbackSpan)
                else -> start + fallbackSpan
            }
            val body = buildList {
                line.text.trim().takeIf { it.isNotEmpty() }?.let(::add)
                if (includeTranslations) {
                    line.translation?.trim()?.takeIf { it.isNotEmpty() }?.let(::add)
                }
            }.joinToString("\n")
            "${idx + 1}\n${formatSrtTimestamp(start)} --> ${formatSrtTimestamp(end)}\n$body"
        }.joinToString("\n\n")
    }

    private fun sanitizeTag(raw: String?): String? =
        raw?.replace("\r", " ")?.replace("\n", " ")?.replace("[", "(")?.replace("]", ")")?.trim()?.takeIf { it.isNotEmpty() }

    private fun sanitizeSingleLine(raw: String): String =
        raw.replace("\r", " ").replace("\n", " ").trim()
}

/**
 * Persistent audio/lyric sync offset store keyed by `Track.stableKey`.
 */
class LyricSyncOffsetStore(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "lyric_sync_offsets.json")

    private val _offsetsSec = MutableStateFlow<Map<String, Double>>(emptyMap())
    val offsetsSec: StateFlow<Map<String, Double>> = _offsetsSec.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                _offsetsSec.value = json.decodeFromString<Map<String, Double>>(file.readText(Charsets.UTF_8))
            }
        }
    }

    fun offsetFor(trackKey: String): Double = _offsetsSec.value[trackKey] ?: 0.0

    suspend fun setOffset(trackKey: String, offsetSec: Double) {
        val clamped = if (offsetSec.isFinite()) offsetSec.coerceIn(-30.0, 30.0) else 0.0
        _offsetsSec.update { map ->
            if (clamped == 0.0) map - trackKey else map + (trackKey to clamped)
        }
        persist()
    }

    suspend fun nudgeOffset(trackKey: String, deltaSec: Double): Double {
        val next = (offsetFor(trackKey) + deltaSec).coerceIn(-30.0, 30.0)
        setOffset(trackKey, next)
        return next
    }

    fun applyOffset(document: LyricDocument, trackKey: String): LyricDocument {
        val offset = offsetFor(trackKey)
        if (offset == 0.0 || !document.isSynced) return document
        return document.copy(
            lines = document.lines.map { line ->
                line.copy(
                    timeSec = max(0.0, line.timeSec + offset),
                    endTimeSec = line.endTimeSec?.let { max(0.0, it + offset) },
                    words = line.words.map { w ->
                        w.copy(startSec = max(0.0, w.startSec + offset), endSec = max(0.0, w.endSec + offset))
                    }
                )
            }
        )
    }

    private suspend fun persist() = withContext(Dispatchers.IO) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(_offsetsSec.value), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }
}
