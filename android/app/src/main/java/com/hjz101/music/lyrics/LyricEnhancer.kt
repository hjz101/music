package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.max

@Serializable
data class LyricOverrideEntry(
    val trackKey: String,
    val offsetSec: Double = 0.0,
    val customLrc: String? = null
)

/**
 * Provides Japanese Hiragana/Katakana & Korean Hangul romanization (注音),
 * plus persistent per-track lyric time offset & custom LRC overrides.
 */
object LyricPronunciationEngine {
    private val kanaToRomaji = mapOf(
        // Digraphs
        "きゃ" to "kya", "きゅ" to "kyu", "きょ" to "kyo",
        "しゃ" to "sha", "しゅ" to "shu", "しょ" to "sho",
        "ちゃ" to "cha", "ちゅ" to "chu", "ちょ" to "cho",
        "にゃ" to "nya", "にゅ" to "nyu", "にょ" to "nyo",
        "ひゃ" to "hya", "ひゅ" to "hyu", "ひょ" to "hyo",
        "みゃ" to "mya", "みゅ" to "myu", "みょ" to "myo",
        "りゃ" to "rya", "りゅ" to "ryu", "りょ" to "ryo",
        "ぎゃ" to "gya", "ぎゅ" to "gyu", "ぎょ" to "gyo",
        "じゃ" to "ja", "じゅ" to "ju", "じょ" to "jo",
        "びゃ" to "bya", "びゅ" to "byu", "びょ" to "byo",
        "ぴゃ" to "pya", "ぴゅ" to "pyu", "ぴょ" to "pyo",
        // Basic Hiragana
        "あ" to "a", "い" to "i", "う" to "u", "え" to "e", "お" to "o",
        "か" to "ka", "き" to "ki", "く" to "ku", "け" to "ke", "こ" to "ko",
        "さ" to "sa", "し" to "shi", "す" to "su", "せ" to "se", "そ" to "so",
        "た" to "ta", "ち" to "chi", "つ" to "tsu", "て" to "te", "と" to "to",
        "な" to "na", "に" to "ni", "ぬ" to "nu", "ね" to "ne", "の" to "no",
        "は" to "ha", "ひ" to "hi", "ふ" to "fu", "へ" to "he", "ほ" to "ho",
        "ま" to "ma", "み" to "mi", "む" to "mu", "め" to "me", "も" to "mo",
        "や" to "ya", "ゆ" to "yu", "よ" to "yo",
        "ら" to "ra", "り" to "ri", "る" to "ru", "れ" to "re", "ろ" to "ro",
        "わ" to "wa", "を" to "wo", "ん" to "n",
        "が" to "ga", "ぎ" to "gi", "ぐ" to "gu", "げ" to "ge", "ご" to "go",
        "ざ" to "za", "じ" to "ji", "ず" to "zu", "ぜ" to "ze", "ぞ" to "zo",
        "だ" to "da", "ぢ" to "ji", "づ" to "zu", "で" to "de", "ど" to "do",
        "ば" to "ba", "び" to "bi", "ぶ" to "bu", "べ" to "be", "ぼ" to "bo",
        "ぱ" to "pa", "ぴ" to "pi", "ぷ" to "pu", "ぺ" to "pe", "ぽ" to "po"
    )

    private val hangulInitials = arrayOf(
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"
    )
    private val hangulVowels = arrayOf(
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo",
        "u", "wo", "we", "wi", "yu", "eu", "ui", "i"
    )
    private val hangulFinals = arrayOf(
        "", "k", "k", "k", "n", "n", "n", "t", "l", "l", "l", "l", "l", "l", "l", "l",
        "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"
    )

    fun romanize(text: String): String? {
        if (text.isBlank()) return null
        val normalized = katakanaToHiragana(text)
        var hasCjkPhonetic = false
        val out = StringBuilder()
        var i = 0
        while (i < normalized.length) {
            val ch = normalized[i]
            // Hangul syllable block U+AC00..U+D7A3
            if (ch in '\uAC00'..'\uD7A3') {
                hasCjkPhonetic = true
                val code = ch.code - 0xAC00
                val initial = code / (21 * 28)
                val vowel = (code % (21 * 28)) / 28
                val finalIdx = code % 28
                out.append(hangulInitials[initial])
                out.append(hangulVowels[vowel])
                out.append(hangulFinals[finalIdx])
                out.append(' ')
                i++
                continue
            }

            // Small tsu (gemination)
            if (ch == 'っ' && i + 1 < normalized.length) {
                hasCjkPhonetic = true
                val nextTwo = if (i + 2 < normalized.length) normalized.substring(i + 1, i + 3) else ""
                val nextRomaji = kanaToRomaji[nextTwo] ?: kanaToRomaji[normalized[i + 1].toString()]
                if (!nextRomaji.isNullOrEmpty()) {
                    out.append(nextRomaji.first())
                }
                i++
                continue
            }

            // Two-char kana digraph
            if (i + 1 < normalized.length) {
                val pair = normalized.substring(i, i + 2)
                val mapped = kanaToRomaji[pair]
                if (mapped != null) {
                    hasCjkPhonetic = true
                    out.append(mapped).append(' ')
                    i += 2
                    continue
                }
            }

            // Single kana
            val single = kanaToRomaji[ch.toString()]
            if (single != null) {
                hasCjkPhonetic = true
                out.append(single).append(' ')
            } else if (ch == 'ー') {
                out.append('-')
            } else {
                out.append(ch)
            }
            i++
        }
        return if (hasCjkPhonetic) out.toString().replace(Regex("\\s+"), " ").trim() else null
    }

    private fun katakanaToHiragana(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            if (ch in '\u30A1'..'\u30F6') {
                sb.append((ch.code - 0x60).toChar())
            } else {
                sb.append(ch)
            }
        }
        return sb.toString()
    }

    fun applyOffset(doc: LyricDocument, offsetSec: Double): LyricDocument {
        if (offsetSec == 0.0 || !doc.isSynced) return doc
        return doc.copy(
            lines = doc.lines.map { line ->
                line.copy(
                    timeSec = max(0.0, line.timeSec + offsetSec),
                    endTimeSec = line.endTimeSec?.let { max(0.0, it + offsetSec) },
                    words = line.words.map { w ->
                        val s = max(0.0, w.startSec + offsetSec)
                        val e = max(s + 0.02, w.endSec + offsetSec)
                        w.copy(startSec = s, endSec = e)
                    }
                )
            }
        )
    }
}

class LyricOverrideStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "lyric_overrides.json")

    private val _overrides = MutableStateFlow<Map<String, LyricOverrideEntry>>(emptyMap())
    val overrides: StateFlow<Map<String, LyricOverrideEntry>> = _overrides.asStateFlow()

    init {
        storageDir.mkdirs()
        loadFromDisk()
    }

    private fun loadFromDisk() {
        if (!file.exists()) return
        runCatching {
            val list = json.decodeFromString<List<LyricOverrideEntry>>(file.readText())
            _overrides.value = list.associateBy { it.trackKey }
        }
    }

    fun get(trackKey: String): LyricOverrideEntry? = _overrides.value[trackKey]

    suspend fun setOffset(trackKey: String, offsetSec: Double) = withContext(Dispatchers.IO) {
        val cur = _overrides.value[trackKey] ?: LyricOverrideEntry(trackKey)
        val updated = cur.copy(offsetSec = offsetSec.coerceIn(-15.0, 15.0))
        val map = _overrides.value.toMutableMap().apply { put(trackKey, updated) }
        _overrides.value = map
        persist(map.values.toList())
    }

    suspend fun setCustomLrc(trackKey: String, customLrc: String?) = withContext(Dispatchers.IO) {
        val cur = _overrides.value[trackKey] ?: LyricOverrideEntry(trackKey)
        val updated = cur.copy(customLrc = customLrc?.takeIf { it.isNotBlank() })
        val map = _overrides.value.toMutableMap().apply { put(trackKey, updated) }
        _overrides.value = map
        persist(map.values.toList())
    }

    fun resolveDocument(trackKey: String, baseDoc: LyricDocument?): LyricDocument? {
        val ov = _overrides.value[trackKey]
        val customLrc = ov?.customLrc
        val parsed = if (!customLrc.isNullOrBlank()) {
            LrcParser.parse(customLrc)
        } else {
            baseDoc
        } ?: return null
        return LyricPronunciationEngine.applyOffset(parsed, ov?.offsetSec ?: 0.0)
    }

    private fun persist(entries: List<LyricOverrideEntry>) {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(entries))
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText())
            tmp.delete()
        }
    }
}
