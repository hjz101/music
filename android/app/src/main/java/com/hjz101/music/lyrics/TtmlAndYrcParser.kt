package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import com.hjz101.music.model.LyricWord
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.ByteArrayOutputStream
import java.io.StringReader
import java.util.Base64
import java.util.zip.Inflater
import javax.xml.parsers.SAXParserFactory
import kotlin.math.abs
import kotlin.math.max

/**
 * Apple Music / AMLL TTML (Timed Text Markup Language) word-timed lyric parser
 * producing existing [LyricDocument] / [LyricLine] / [LyricWord] / [LyricAlignment].
 * Aligned with iOS `TTMLLyricParser.swift`.
 */
object TtmlLyricParser {
    private val whitespaceRegex = Regex("""\s+""")

    fun looksLikeTtml(raw: String): Boolean {
        val cleaned = raw.replace("\uFEFF", "").trim()
        if (cleaned.isEmpty() || !cleaned.contains('<')) return false
        val lower = cleaned.lowercase()
        if (lower.contains("http://www.w3.org/ns/ttml") || lower.contains("xmlns=\"http://www.w3.org/ns/ttml\"")) {
            return true
        }
        return (lower.startsWith("<?xml") || lower.startsWith("<tt")) &&
            (lower.contains("<tt ") || lower.contains("<tt>")) &&
            lower.contains("<body")
    }

    /**
     * Parses TTML timestamps (`HH:MM:SS.mmm`, `MM:SS.mmm`, `SS.mmm`, `12.34s`, `1234ms`, `1.5m`, `1h`).
     */
    fun parseTimestamp(raw: String): Double? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        val lower = trimmed.lowercase()
        when {
            lower.endsWith("ms") -> {
                val v = lower.dropLast(2).toDoubleOrNull() ?: return null
                return v.takeIf { it >= 0.0 }?.div(1000.0)
            }
            lower.endsWith("s") -> {
                val v = lower.dropLast(1).toDoubleOrNull() ?: return null
                return v.takeIf { it >= 0.0 }
            }
            lower.endsWith("m") -> {
                val v = lower.dropLast(1).toDoubleOrNull() ?: return null
                return v.takeIf { it >= 0.0 }?.times(60.0)
            }
            lower.endsWith("h") -> {
                val v = lower.dropLast(1).toDoubleOrNull() ?: return null
                return v.takeIf { it >= 0.0 }?.times(3600.0)
            }
        }
        val parts = trimmed.split(':')
        return when (parts.size) {
            1 -> parts[0].toDoubleOrNull()?.takeIf { it >= 0.0 }
            2 -> {
                val m = parts[0].toDoubleOrNull() ?: return null
                val s = parts[1].toDoubleOrNull() ?: return null
                if (m < 0.0 || s < 0.0) null else m * 60.0 + s
            }
            3 -> {
                val h = parts[0].toDoubleOrNull() ?: return null
                val m = parts[1].toDoubleOrNull() ?: return null
                val s = parts[2].toDoubleOrNull() ?: return null
                if (h < 0.0 || m < 0.0 || s < 0.0) null else h * 3600.0 + m * 60.0 + s
            }
            4 -> {
                val h = parts[0].toDoubleOrNull() ?: return null
                val m = parts[1].toDoubleOrNull() ?: return null
                val s = parts[2].toDoubleOrNull() ?: return null
                val f = parts[3].toDoubleOrNull() ?: return null
                if (h < 0.0 || m < 0.0 || s < 0.0 || f < 0.0) null else h * 3600.0 + m * 60.0 + s + f / 30.0
            }
            else -> null
        }
    }

    fun parse(ttml: String, fallbackTranslation: String? = null): LyricDocument {
        val sanitized = ttml.replace("\uFEFF", "").trim()
        if (sanitized.isEmpty()) return LyricDocument(emptyList(), isSynced = false)

        val handler = TtmlSaxHandler()
        runCatching {
            val factory = SAXParserFactory.newInstance().apply {
                isNamespaceAware = false
                isValidating = false
                runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
                runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
                runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
                runCatching { setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false) }
            }
            val parser = factory.newSAXParser()
            parser.parse(InputSource(StringReader(sanitized)), handler)
        }

        var lines = handler.buildLines()
        if (!fallbackTranslation.isNullOrBlank() && lines.isNotEmpty() && lines.none { !it.translation.isNullOrBlank() }) {
            val transDoc = LrcParser.parse(fallbackTranslation)
            if (transDoc.lines.isNotEmpty()) {
                lines = lines.map { line ->
                    val matched = nearestTranslation(line.timeSec, transDoc.lines, toleranceSec = 0.25)
                    if (matched != null) line.copy(translation = matched) else line
                }
            }
        }
        return LyricDocument(lines = lines, isSynced = lines.isNotEmpty())
    }

    private fun nearestTranslation(timeSec: Double, transLines: List<LyricLine>, toleranceSec: Double): String? {
        var bestDiff = toleranceSec + 1.0
        var bestText: String? = null
        for (item in transLines) {
            val diff = abs(item.timeSec - timeSec)
            if (diff <= toleranceSec && diff < bestDiff) {
                bestDiff = diff
                bestText = item.text
            }
        }
        return bestText
    }

    private data class TimedSpanDraft(val startSec: Double, val endSec: Double, var text: String)
    private data class TranslationEntry(val lang: String?, val text: String)
    private data class BackgroundDraft(
        val startSec: Double?,
        val endSec: Double?,
        val directText: StringBuilder = StringBuilder(),
        val spans: MutableList<TimedSpanDraft> = mutableListOf(),
        val translations: MutableList<TranslationEntry> = mutableListOf()
    )
    private data class ParagraphDraft(
        val startSec: Double?,
        val endSec: Double?,
        val agentId: String?,
        val directText: StringBuilder = StringBuilder(),
        val spans: MutableList<TimedSpanDraft> = mutableListOf(),
        val translations: MutableList<TranslationEntry> = mutableListOf(),
        val backgrounds: MutableList<BackgroundDraft> = mutableListOf()
    )

    private sealed class SpanMode {
        data class Word(val startSec: Double, val endSec: Double, val buffer: StringBuilder = StringBuilder()) : SpanMode()
        data class Background(val draft: BackgroundDraft) : SpanMode()
        data class Translation(val lang: String?, val inBackground: Boolean, val buffer: StringBuilder = StringBuilder()) : SpanMode()
        data object Romanization : SpanMode()
        data class Plain(val buffer: StringBuilder = StringBuilder()) : SpanMode()
    }

    private class TtmlSaxHandler : DefaultHandler() {
        private val agentTypes = mutableMapOf<String, String>()
        private val paragraphs = mutableListOf<ParagraphDraft>()
        private var currentParagraph: ParagraphDraft? = null
        private val spanStack = ArrayDeque<SpanMode>()

        override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes?) {
            val name = localElementName(qName ?: localName.orEmpty())
            val attrs = attributes ?: return
            when (name) {
                "agent" -> {
                    val id = attr(attrs, "id")?.trim().orEmpty()
                    if (id.isNotEmpty()) {
                        agentTypes[id] = attr(attrs, "type")?.lowercase() ?: "person"
                    }
                }
                "p" -> {
                    val begin = attr(attrs, "begin")?.let { parseTimestamp(it) }
                    val end = resolveEndTime(begin, attrs)
                    val agent = attr(attrs, "agent")?.trim()?.takeIf { it.isNotEmpty() }
                    currentParagraph = ParagraphDraft(startSec = begin, endSec = end, agentId = agent)
                    spanStack.clear()
                }
                "span" -> {
                    if (currentParagraph == null) return
                    val role = attr(attrs, "role")?.lowercase()
                    val lang = attr(attrs, "lang")
                    val begin = attr(attrs, "begin")?.let { parseTimestamp(it) }
                    val end = resolveEndTime(begin, attrs)
                    when {
                        role == "x-translation" -> spanStack.addLast(
                            SpanMode.Translation(lang = lang, inBackground = lastBackground() != null)
                        )
                        role == "x-roman" -> spanStack.addLast(SpanMode.Romanization)
                        role == "x-bg" -> spanStack.addLast(
                            SpanMode.Background(BackgroundDraft(startSec = begin, endSec = end))
                        )
                        begin != null -> spanStack.addLast(
                            SpanMode.Word(startSec = begin, endSec = max(begin, end ?: begin))
                        )
                        else -> spanStack.addLast(SpanMode.Plain())
                    }
                }
            }
        }

        override fun characters(ch: CharArray?, start: Int, length: Int) {
            if (currentParagraph == null || ch == null || length <= 0) return
            val str = String(ch, start, length)
            if (str.isEmpty()) return
            val top = spanStack.lastOrNull()
            if (top != null) {
                when (top) {
                    is SpanMode.Word -> top.buffer.append(str)
                    is SpanMode.Translation -> top.buffer.append(str)
                    is SpanMode.Romanization -> Unit
                    is SpanMode.Plain -> top.buffer.append(str)
                    is SpanMode.Background -> appendInterstitialText(str, top.draft.spans, top.draft.directText)
                }
            } else {
                val p = currentParagraph ?: return
                appendInterstitialText(str, p.spans, p.directText)
            }
        }

        override fun endElement(uri: String?, localName: String?, qName: String?) {
            val name = localElementName(qName ?: localName.orEmpty())
            val p = currentParagraph ?: return
            if (name == "span") {
                val finished = spanStack.removeLastOrNull() ?: return
                when (finished) {
                    is SpanMode.Word -> {
                        val txt = finished.buffer.toString()
                        if (txt.isEmpty()) return
                        val draft = TimedSpanDraft(finished.startSec, max(finished.startSec, finished.endSec), txt)
                        val bg = lastBackground()
                        if (bg != null) {
                            bg.spans.add(draft)
                            bg.directText.append(txt)
                        } else {
                            p.spans.add(draft)
                            p.directText.append(txt)
                        }
                    }
                    is SpanMode.Translation -> {
                        val trimmed = finished.buffer.toString().trim()
                        if (trimmed.isEmpty()) return
                        val entry = TranslationEntry(finished.lang, trimmed)
                        val bg = if (finished.inBackground) lastBackground() else null
                        if (bg != null) bg.translations.add(entry) else p.translations.add(entry)
                    }
                    is SpanMode.Romanization -> Unit
                    is SpanMode.Plain -> {
                        val txt = finished.buffer.toString()
                        if (txt.isEmpty()) return
                        val bg = lastBackground()
                        if (bg != null) {
                            appendInterstitialText(txt, bg.spans, bg.directText)
                        } else {
                            appendInterstitialText(txt, p.spans, p.directText)
                        }
                    }
                    is SpanMode.Background -> p.backgrounds.add(finished.draft)
                }
                return
            }
            if (name == "p") {
                paragraphs.add(p)
                currentParagraph = null
                spanStack.clear()
            }
        }

        fun buildLines(): List<LyricLine> {
            val soloAgents = mutableListOf<String>()
            for (p in paragraphs) {
                val ag = p.agentId ?: continue
                if (agentTypes[ag] != "group" && ag !in soloAgents) {
                    soloAgents.add(ag)
                }
            }

            val indexed = mutableListOf<Pair<Int, LyricLine>>()
            var seq = 0

            for (p in paragraphs) {
                val alignment = resolveAlignment(p.agentId, soloAgents)
                val mainText = normalizeText(p.directText.toString())
                val mainWords = buildWords(p.spans)
                val mainStart = p.startSec ?: mainWords.firstOrNull()?.startSec
                val mainEnd = p.endSec ?: mainWords.lastOrNull()?.endSec

                if (mainText.isNotEmpty() && mainStart != null) {
                    indexed.add(
                        seq++ to LyricLine(
                            timeSec = max(0.0, mainStart),
                            text = mainText,
                            translation = pickPreferredTranslation(p.translations),
                            endTimeSec = mainEnd?.takeIf { it > mainStart },
                            words = mainWords,
                            alignment = alignment
                        )
                    )
                }

                for (bg in p.backgrounds) {
                    val bgRaw = normalizeText(bg.directText.toString())
                    if (bgRaw.isEmpty()) continue
                    val bgWords = buildWords(bg.spans)
                    val bgStart = bg.startSec ?: bgWords.firstOrNull()?.startSec ?: mainStart?.plus(0.001) ?: 0.0
                    val bgEnd = bg.endSec ?: bgWords.lastOrNull()?.endSec
                    indexed.add(
                        seq++ to LyricLine(
                            timeSec = max(0.0, bgStart),
                            text = wrapParensIfNeeded(bgRaw),
                            translation = pickPreferredTranslation(bg.translations),
                            endTimeSec = bgEnd?.takeIf { it > bgStart },
                            words = bgWords,
                            alignment = alignment
                        )
                    )
                }
            }

            return indexed
                .sortedWith(compareBy<Pair<Int, LyricLine>> { it.second.timeSec }.thenBy { it.first })
                .map { it.second }
        }

        private fun resolveAlignment(agentId: String?, soloAgents: List<String>): LyricAlignment {
            if (agentId.isNullOrBlank()) return LyricAlignment.CENTER
            val lower = agentId.lowercase()
            if (agentTypes[agentId] == "group" || lower == "v1000" || lower == "all" || lower == "both") {
                return LyricAlignment.CENTER
            }
            if (lower == "v1") return LyricAlignment.START
            if (lower == "v2") return LyricAlignment.END
            if (soloAgents.size >= 2) {
                return if (agentId == soloAgents[0]) LyricAlignment.START else LyricAlignment.END
            }
            return LyricAlignment.CENTER
        }

        private fun appendInterstitialText(str: String, spans: MutableList<TimedSpanDraft>, directText: StringBuilder) {
            val hasNewline = str.any { it == '\n' || it == '\r' }
            val allWs = str.isBlank()
            if (allWs) {
                if (hasNewline) return
                if (spans.isNotEmpty()) {
                    spans[spans.lastIndex].text += str
                }
                if (directText.isNotEmpty() && directText.last() != ' ') {
                    directText.append(' ')
                }
            } else {
                directText.append(whitespaceRegex.replace(str, " "))
            }
        }

        private fun buildWords(drafts: List<TimedSpanDraft>): List<LyricWord> {
            if (drafts.isEmpty()) return emptyList()
            return drafts.mapIndexedNotNull { idx, item ->
                val txt = if (idx == drafts.lastIndex) item.text.trim() else item.text
                if (txt.isEmpty()) null else LyricWord(
                    text = txt,
                    startSec = max(0.0, item.startSec),
                    endSec = max(max(0.0, item.startSec), item.endSec)
                )
            }
        }

        private fun pickPreferredTranslation(entries: List<TranslationEntry>): String? {
            if (entries.isEmpty()) return null
            return entries.firstOrNull { it.lang?.lowercase()?.startsWith("zh") == true }?.text
                ?: entries.first().text
        }

        private fun wrapParensIfNeeded(text: String): String {
            if ((text.startsWith("(") && text.endsWith(")")) || (text.startsWith("（") && text.endsWith("）"))) {
                return text
            }
            return "($text)"
        }

        private fun normalizeText(raw: String): String =
            whitespaceRegex.replace(raw, " ").trim()

        private fun lastBackground(): BackgroundDraft? {
            for (i in spanStack.lastIndex downTo 0) {
                val entry = spanStack[i]
                if (entry is SpanMode.Background) return entry.draft
            }
            return null
        }

        private fun resolveEndTime(begin: Double?, attrs: Attributes): Double? {
            attr(attrs, "end")?.let { parseTimestamp(it) }?.let { return it }
            if (begin != null) {
                attr(attrs, "dur")?.let { parseTimestamp(it) }?.let { return begin + it }
            }
            return null
        }

        private fun localElementName(raw: String): String =
            raw.substringAfterLast(':').lowercase()

        private fun attr(attrs: Attributes, localKey: String): String? {
            val target = localKey.lowercase()
            for (i in 0 until attrs.length) {
                val q = attrs.getQName(i)
                val suffix = q.substringAfterLast(':').lowercase()
                if (suffix == target) return attrs.getValue(i)
            }
            return null
        }
    }
}

/**
 * NetEase YRC and Kugou KRC (plain text and Base64 XOR+zlib binary) word-by-word lyric decoders.
 */
object YrcAndKrcParser {
    private val krcMagic = byteArrayOf(0x6b, 0x72, 0x63, 0x31) // "krc1"
    private val krcXorKey = intArrayOf(
        0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
        0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69
    )

    private val offsetRegex = Regex("""^\[offset:\s*([+-]?\d+)\s*]$""", RegexOption.IGNORE_CASE)
    private val lineHeadRegex = Regex("""^\[(\d+),\s*(\d+)](.*)$""")
    private val yrcWordRegex = Regex("""\((\d+),(\d+),\d+\)([^(]*)""")
    private val krcWordRegex = Regex("""<(\d+),(\d+),\d+>([^<]*)""")
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    fun looksLikeYrc(raw: String): Boolean {
        val lines = raw.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.take(20)
        return lines.any { lineHeadRegex.matches(it) && yrcWordRegex.containsMatchIn(it) }
    }

    fun looksLikeKrcText(raw: String): Boolean {
        val lines = raw.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.take(20)
        return lines.any { lineHeadRegex.matches(it) && krcWordRegex.containsMatchIn(it) }
    }

    fun parseYrc(yrc: String, translation: String? = null): LyricDocument {
        val lines = mutableListOf<LyricLine>()
        var offsetSec = 0.0

        for (rawLine in yrc.replace("\r\n", "\n").split('\n')) {
            val trimmed = rawLine.replace("\uFEFF", "").trim()
            if (trimmed.isEmpty() || trimmed.startsWith("{")) continue

            offsetRegex.matchEntire(trimmed)?.let { m ->
                offsetSec = (m.groupValues[1].toDoubleOrNull() ?: 0.0) / 1000.0
                continue
            }

            val head = lineHeadRegex.matchEntire(trimmed) ?: continue
            val lineStartMs = head.groupValues[1].toLongOrNull() ?: continue
            val lineDurMs = head.groupValues[2].toLongOrNull() ?: 0L
            val body = head.groupValues[3]

            val words = mutableListOf<LyricWord>()
            val textBuilder = StringBuilder()
            for (wm in yrcWordRegex.findAll(body)) {
                val wStartMs = wm.groupValues[1].toLongOrNull() ?: continue
                val wDurMs = wm.groupValues[2].toLongOrNull() ?: 0L
                val token = wm.groupValues[3]
                if (token.isEmpty()) continue
                val startSec = max(0.0, wStartMs / 1000.0 - offsetSec)
                val endSec = max(startSec, (wStartMs + wDurMs) / 1000.0 - offsetSec)
                words.add(LyricWord(text = token, startSec = startSec, endSec = endSec))
                textBuilder.append(token)
            }

            val lineText = textBuilder.toString().trim()
            if (lineText.isEmpty()) continue
            val startSec = max(0.0, lineStartMs / 1000.0 - offsetSec)
            val endSec = max(startSec, (lineStartMs + lineDurMs) / 1000.0 - offsetSec)
            lines.add(
                LyricLine(
                    timeSec = startSec,
                    text = lineText,
                    endTimeSec = endSec.takeIf { it > startSec },
                    words = words
                )
            )
        }

        val sorted = lines.sortedBy { it.timeSec }
        val merged = mergeOptionalTranslation(sorted, translation)
        return LyricDocument(lines = merged, isSynced = merged.isNotEmpty())
    }

    /**
     * Decodes a Base64-encoded Kugou KRC payload (`krc1` header + XOR + zlib) into a [LyricDocument].
     */
    fun decodeKrcBase64(base64Content: String): LyricDocument? {
        val rawBytes = runCatching { Base64.getDecoder().decode(base64Content.trim()) }.getOrNull() ?: return null
        if (rawBytes.size <= 4) return null
        for (i in 0 until 4) {
            if (rawBytes[i] != krcMagic[i]) return null
        }
        val xored = ByteArray(rawBytes.size - 4) { idx ->
            ((rawBytes[idx + 4].toInt() and 0xFF) xor krcXorKey[idx % krcXorKey.size]).toByte()
        }
        val inflated = inflateZlib(xored) ?: return null
        val text = inflated.toString(Charsets.UTF_8)
        if (text.isBlank()) return null
        return parseKrcText(text)
    }

    /**
     * Parses plain KRC text (`[lineStartMs,lineDurMs]<offsetMs,wordDurMs,0>word...`)
     * plus optional `[language:<base64-json>]` translations.
     */
    fun parseKrcText(krcText: String): LyricDocument {
        val translations = extractKrcTranslations(krcText)
        val lines = mutableListOf<LyricLine>()
        var offsetSec = 0.0
        var lineIndex = 0

        for (rawLine in krcText.replace("\r\n", "\n").split('\n')) {
            val trimmed = rawLine.replace("\uFEFF", "").trim()
            if (trimmed.isEmpty()) continue

            offsetRegex.matchEntire(trimmed)?.let { m ->
                offsetSec = (m.groupValues[1].toDoubleOrNull() ?: 0.0) / 1000.0
                continue
            }

            val head = lineHeadRegex.matchEntire(trimmed) ?: continue
            val lineStartMs = head.groupValues[1].toLongOrNull() ?: continue
            val lineDurMs = head.groupValues[2].toLongOrNull() ?: 0L
            val body = head.groupValues[3]

            val words = mutableListOf<LyricWord>()
            val textBuilder = StringBuilder()
            for (wm in krcWordRegex.findAll(body)) {
                val wordOffsetMs = wm.groupValues[1].toLongOrNull() ?: continue
                val wordDurMs = wm.groupValues[2].toLongOrNull() ?: 0L
                val token = wm.groupValues[3]
                if (token.isEmpty()) continue
                val absStartMs = lineStartMs + wordOffsetMs
                val startSec = max(0.0, absStartMs / 1000.0 - offsetSec)
                val endSec = max(startSec, (absStartMs + wordDurMs) / 1000.0 - offsetSec)
                words.add(LyricWord(text = token, startSec = startSec, endSec = endSec))
                textBuilder.append(token)
            }

            val lineText = textBuilder.toString().trim()
            val trans = translations.getOrNull(lineIndex)?.takeIf { it.isNotBlank() && it != "//" }
            lineIndex++
            if (lineText.isEmpty()) continue

            val startSec = max(0.0, lineStartMs / 1000.0 - offsetSec)
            val endSec = max(startSec, (lineStartMs + lineDurMs) / 1000.0 - offsetSec)
            lines.add(
                LyricLine(
                    timeSec = startSec,
                    text = lineText,
                    translation = trans,
                    endTimeSec = endSec.takeIf { it > startSec },
                    words = words
                )
            )
        }

        val sorted = lines.sortedBy { it.timeSec }
        return LyricDocument(lines = sorted, isSynced = sorted.isNotEmpty())
    }

    /**
     * Unified parser auto-detecting TTML, YRC, plain KRC, Base64 KRC, or falling back to standard LRC.
     */
    fun parseAny(raw: String, translation: String? = null): LyricDocument {
        val cleaned = raw.replace("\uFEFF", "").trim()
        if (cleaned.isEmpty()) return LyricDocument(emptyList(), isSynced = false)
        if (TtmlLyricParser.looksLikeTtml(cleaned)) {
            return TtmlLyricParser.parse(cleaned, fallbackTranslation = translation)
        }
        if (looksLikeYrc(cleaned)) {
            return parseYrc(cleaned, translation)
        }
        if (looksLikeKrcText(cleaned)) {
            return parseKrcText(cleaned)
        }
        if (!cleaned.contains('\n') && cleaned.length > 16) {
            decodeKrcBase64(cleaned)?.let { return it }
        }
        return LrcParser.parse(cleaned, translation)
    }

    private fun extractKrcTranslations(krcText: String): List<String?> {
        val marker = "[language:"
        val start = krcText.indexOf(marker)
        if (start < 0) return emptyList()
        val end = krcText.indexOf(']', start + marker.length)
        if (end < 0) return emptyList()
        val b64 = krcText.substring(start + marker.length, end).trim()
        val decoded = runCatching { Base64.getDecoder().decode(b64).toString(Charsets.UTF_8) }.getOrNull()
            ?: return emptyList()
        val root = runCatching { json.parseToJsonElement(decoded) as? JsonObject }.getOrNull() ?: return emptyList()
        val contentArr = root["content"] as? JsonArray ?: return emptyList()
        val transItem = contentArr
            .mapNotNull { it as? JsonObject }
            .firstOrNull { (it["type"] as? JsonPrimitive)?.contentOrNull == "1" }
            ?: return emptyList()
        val lyricContent = transItem["lyricContent"] as? JsonArray ?: return emptyList()
        return lyricContent.map { row ->
            (row as? JsonArray)
                ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
                ?.joinToString("")
                ?.trim()
        }
    }

    private fun mergeOptionalTranslation(lines: List<LyricLine>, translation: String?): List<LyricLine> {
        if (translation.isNullOrBlank() || lines.isEmpty()) return lines
        val transDoc = LrcParser.parse(translation)
        if (!transDoc.isSynced || transDoc.lines.isEmpty()) return lines
        val used = BooleanArray(transDoc.lines.size)
        return lines.map { line ->
            if (!line.translation.isNullOrBlank()) return@map line
            var bestIdx = -1
            var bestDiff = Double.MAX_VALUE
            for (i in transDoc.lines.indices) {
                if (used[i]) continue
                val diff = abs(transDoc.lines[i].timeSec - line.timeSec)
                if (diff <= 0.55 && diff < bestDiff) {
                    bestDiff = diff
                    bestIdx = i
                }
            }
            if (bestIdx >= 0) {
                used[bestIdx] = true
                line.copy(translation = transDoc.lines[bestIdx].text)
            } else {
                line
            }
        }
    }

    private const val MAX_KRC_DECOMPRESSED_BYTES = 4 * 1024 * 1024 // 4 MiB cap against zip bombs

    private fun inflateZlib(input: ByteArray): ByteArray? {
        if (input.isEmpty()) return null
        val inflater = Inflater()
        return try {
            inflater.setInput(input)
            val out = ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            var totalWritten = 0
            while (!inflater.finished()) {
                val n = inflater.inflate(buf)
                if (n > 0) {
                    totalWritten += n
                    if (totalWritten > MAX_KRC_DECOMPRESSED_BYTES) {
                        return null
                    }
                    out.write(buf, 0, n)
                } else if (inflater.needsInput() || inflater.needsDictionary()) {
                    break
                }
            }
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            inflater.end()
        }
    }
}

/**
 * Fetches community word-timed TTML lyrics from `amll-ttml-db` CDN/GitHub mirrors
 * (jsDelivr CDN + GitHub raw fallback). Aligned with iOS `AMLLLyricProvider.swift`.
 */
class AmllLyricProvider(
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient(),
    private val mirrorBaseUrls: List<String> = DEFAULT_MIRRORS,
    private val timeoutMs: Long = 5_000L
) {
    enum class AmllPlatform(val folder: String) {
        NETEASE("ncm-lyrics"),
        QQ("qq-lyrics")
    }

    companion object {
        val DEFAULT_MIRRORS = listOf(
            "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main",
            "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main"
        )
        private val safeIdRegex = Regex("""^[A-Za-z0-9_-]{1,64}$""")
        private val json = Json { ignoreUnknownKeys = true; isLenient = true }

        fun sanitizeTrackId(raw: String): String? {
            val trimmed = raw.trim()
            return trimmed.takeIf { safeIdRegex.matches(it) }
        }
    }

    suspend fun fetchTtmlRaw(platform: AmllPlatform, trackId: String): String? {
        val safeId = sanitizeTrackId(trackId) ?: return null
        val mirrors = mirrorBaseUrls.ifEmpty { DEFAULT_MIRRORS }
        for (base in mirrors) {
            val url = "${base.trimEnd('/')}/${platform.folder}/$safeId.ttml"
            val resp = try {
                httpClient.send(
                    BridgeHttpRequest(
                        url = url,
                        method = "GET",
                        headers = mapOf(
                            "User-Agent" to "XinranMusic/1.0 (Android)",
                            "Accept" to "application/ttml+xml, application/xml, text/xml, text/plain"
                        ),
                        timeoutMs = timeoutMs.coerceAtLeast(1_000L)
                    )
                )
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                continue
            }
            if (resp.statusCode in 200..299) {
                val trimmed = resp.body.trim()
                if (TtmlLyricParser.looksLikeTtml(trimmed)) return trimmed
            }
        }
        return null
    }

    suspend fun fetchLyricDocument(track: Track): LyricDocument? {
        val (platform, candidateIds) = resolvePlatformAndIds(track) ?: return null
        for (id in candidateIds) {
            val ttml = fetchTtmlRaw(platform, id)
            if (ttml != null) {
                val doc = TtmlLyricParser.parse(ttml)
                if (doc.lines.isNotEmpty()) return doc
            }
        }
        return null
    }

    private fun resolvePlatformAndIds(track: Track): Pair<AmllPlatform, List<String>>? {
        val normalized = PlatformCode.normalize(track.platformCode)
        val platform = when {
            normalized == "wy" -> AmllPlatform.NETEASE
            normalized == "tx" -> AmllPlatform.QQ
            track.sourceId.lowercase().let { it.contains("wy") || it.contains("netease") || it.contains("163") } ->
                AmllPlatform.NETEASE
            track.sourceId.lowercase().let { it.contains("tx") || it.contains("qq") } ->
                AmllPlatform.QQ
            else -> null
        } ?: return null

        val payloadObj = track.rawPayloadJson?.let { raw ->
            runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull()
        }
        fun payloadStr(key: String): String? =
            (payloadObj?.get(key) as? JsonPrimitive)?.contentOrNull

        val candidates = buildList {
            when (platform) {
                AmllPlatform.NETEASE -> {
                    payloadStr("songId")?.let(::add)
                    payloadStr("id")?.let(::add)
                    add(track.id)
                }
                AmllPlatform.QQ -> {
                    payloadStr("songid")?.let(::add)
                    payloadStr("songId")?.let(::add)
                    payloadStr("songmid")?.let(::add)
                    payloadStr("mid")?.let(::add)
                    add(track.id)
                }
            }
        }.mapNotNull { sanitizeTrackId(it) }.distinct()

        return if (candidates.isEmpty()) null else platform to candidates
    }
}
