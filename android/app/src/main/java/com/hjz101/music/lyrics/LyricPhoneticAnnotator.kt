package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricDocument
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
enum class LyricPhoneticMode(
    val displayName: String,
    val shortLabel: String,
    val subtitle: String
) {
    OFF("关闭", "关", "不显示外语或方言注音"),
    AUTO("智能识别", "自动", "自动检测日 / 韩 / 粤歌词并注音"),
    JAPANESE_ROMAJI("日语罗马音", "日·罗", "假名与常用汉字转 Hepburn 风格罗马音"),
    JAPANESE_KANA("日语假名", "日·假", "为日语歌词标注平假名读音"),
    KOREAN_ROMAJI("韩语罗马音", "韩·罗", "按韩国文观部修订罗马字及连音规则标音"),
    CANTONESE_JYUTPING("粤语粤拼", "粤拼", "基于高频粤语歌字库标注粤拼")
}

@Serializable
enum class LyricScriptKind(val displayName: String) {
    JAPANESE("日语"),
    KOREAN("韩语"),
    CANTONESE("粤语"),
    OTHER("其他语言")
}

@Serializable
data class LyricPhoneticConfig(
    val mode: LyricPhoneticMode = LyricPhoneticMode.OFF,
    val fontScale: Float = 1.0f,
    val opacity: Float = 0.78f
)

class LyricPhoneticStore(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val file = File(storageDir, "lyric_phonetic_config.json")

    private val _config = MutableStateFlow(LyricPhoneticConfig())
    val config: StateFlow<LyricPhoneticConfig> = _config.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val loaded = json.decodeFromString<LyricPhoneticConfig>(file.readText(Charsets.UTF_8))
                _config.value = loaded.copy(
                    fontScale = loaded.fontScale.coerceIn(0.7f, 1.4f),
                    opacity = loaded.opacity.coerceIn(0.35f, 1.0f)
                )
            }
        }
    }

    suspend fun update(
        mode: LyricPhoneticMode = _config.value.mode,
        fontScale: Float = _config.value.fontScale,
        opacity: Float = _config.value.opacity
    ) {
        val next = LyricPhoneticConfig(
            mode = mode,
            fontScale = fontScale.coerceIn(0.7f, 1.4f),
            opacity = opacity.coerceIn(0.35f, 1.0f)
        )
        _config.value = next
        withContext(Dispatchers.IO) {
            storageDir.mkdirs()
            val tmp = File(storageDir, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(next), Charsets.UTF_8)
            if (!tmp.renameTo(file)) {
                file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
                tmp.delete()
            }
        }
    }

    suspend fun resetDefaults() {
        update(LyricPhoneticMode.OFF, 1.0f, 0.78f)
    }
}

/**
 * Offline phonetic annotator supporting:
 * - Japanese Kana & Hepburn Romaji (digraphs, gemination, prolonged vowels, common song kanji)
 * - Korean Revised Romanization (Hangul Jamo decomposition + liaison & nasalization rules)
 * - Cantonese Jyutping (600+ high-frequency Cantopop Traditional & Simplified character table)
 * Aligned with iOS `LyricPhoneticAnnotator.swift`.
 */
object LyricPhoneticAnnotator {

    // ==================== Script Detection & Public API ====================

    fun detectScript(text: String): LyricScriptKind {
        var kanaCount = 0
        var hangulCount = 0
        var cantoneseMarkerCount = 0
        for (ch in text) {
            val code = ch.code
            when {
                code in 0x3040..0x309F || code in 0x30A0..0x30FF -> kanaCount++
                code in 0xAC00..0xD7A3 || code in 0x1100..0x11FF || code in 0x3130..0x318F -> hangulCount++
                ch in cantoneseMarkerChars -> cantoneseMarkerCount++
            }
        }
        return when {
            kanaCount > 0 -> LyricScriptKind.JAPANESE
            hangulCount > 0 -> LyricScriptKind.KOREAN
            cantoneseMarkerCount > 0 -> LyricScriptKind.CANTONESE
            else -> LyricScriptKind.OTHER
        }
    }

    fun detectScript(document: LyricDocument): LyricScriptKind {
        var kanaCount = 0
        var hangulCount = 0
        var cantoneseMarkerCount = 0
        for (line in document.lines) {
            val trimmed = line.text.trim()
            if (shouldSkipLine(trimmed)) continue
            for (ch in trimmed) {
                val code = ch.code
                when {
                    code in 0x3040..0x309F || code in 0x30A0..0x30FF -> kanaCount++
                    code in 0xAC00..0xD7A3 || code in 0x1100..0x11FF || code in 0x3130..0x318F -> hangulCount++
                    ch in cantoneseMarkerChars -> cantoneseMarkerCount++
                }
            }
        }
        return when {
            kanaCount >= 2 || (kanaCount > 0 && kanaCount >= hangulCount) -> LyricScriptKind.JAPANESE
            hangulCount > 0 -> LyricScriptKind.KOREAN
            cantoneseMarkerCount >= 2 -> LyricScriptKind.CANTONESE
            else -> LyricScriptKind.OTHER
        }
    }

    fun annotate(
        text: String,
        mode: LyricPhoneticMode,
        documentScriptHint: LyricScriptKind? = null
    ): String? {
        if (mode == LyricPhoneticMode.OFF) return null
        val trimmed = text.trim()
        if (shouldSkipLine(trimmed)) return null

        val resolvedMode = if (mode == LyricPhoneticMode.AUTO) {
            val effective = documentScriptHint?.takeIf { it != LyricScriptKind.OTHER } ?: detectScript(trimmed)
            when (effective) {
                LyricScriptKind.JAPANESE ->
                    if (containsKana(trimmed) || containsCjk(trimmed)) LyricPhoneticMode.JAPANESE_ROMAJI else return null
                LyricScriptKind.KOREAN ->
                    if (containsHangul(trimmed)) LyricPhoneticMode.KOREAN_ROMAJI else return null
                LyricScriptKind.CANTONESE ->
                    if (containsCjk(trimmed)) LyricPhoneticMode.CANTONESE_JYUTPING else return null
                LyricScriptKind.OTHER -> return null
            }
        } else {
            mode
        }

        val candidate = when (resolvedMode) {
            LyricPhoneticMode.OFF, LyricPhoneticMode.AUTO -> null
            LyricPhoneticMode.JAPANESE_ROMAJI ->
                if (containsKana(trimmed) || containsCjk(trimmed)) japaneseRomaji(trimmed) else null
            LyricPhoneticMode.JAPANESE_KANA ->
                if (containsKana(trimmed) || containsCjk(trimmed)) japaneseHiragana(trimmed) else null
            LyricPhoneticMode.KOREAN_ROMAJI ->
                if (containsHangul(trimmed)) koreanRevisedRomanization(trimmed) else null
            LyricPhoneticMode.CANTONESE_JYUTPING ->
                if (containsCjk(trimmed)) cantoneseJyutping(trimmed) else null
        } ?: return null

        val cleaned = collapseSpaces(candidate)
        if (cleaned.isEmpty() || cleaned.equals(trimmed, ignoreCase = true)) return null
        return cleaned
    }

    fun annotateDocument(document: LyricDocument, mode: LyricPhoneticMode): List<String?> {
        if (mode == LyricPhoneticMode.OFF || document.lines.isEmpty()) {
            return List(document.lines.size) { null }
        }
        val scriptHint = if (mode == LyricPhoneticMode.AUTO) detectScript(document) else null
        return document.lines.map { line -> annotate(line.text, mode, scriptHint) }
    }

    fun shouldSkipLine(rawText: String): Boolean {
        val trimmed = rawText.trim()
        if (trimmed.isEmpty()) return true
        val hasContent = trimmed.any { !it.isWhitespace() && Character.getType(it) !in punctuationTypes }
        if (!hasContent) return true

        val lower = trimmed.lowercase()
        if (lower in instrumentalMarkers) return true
        if (instrumentalPrefixes.any { lower.startsWith(it) }) return true
        if (creditPrefixes.any { lower.startsWith(it) }) return true

        val colonIdx = trimmed.indexOfFirst { it == ':' || it == '：' }
        if (colonIdx > 0) {
            val head = trimmed.substring(0, colonIdx).trim().lowercase()
            if (head in creditLabels) return true
        }
        return false
    }

    // ==================== Japanese Kana & Hepburn Romaji ====================

    fun japaneseHiragana(input: String): String {
        val sb = StringBuilder(input.length * 2)
        var i = 0
        while (i < input.length) {
            // Check 2-char kanji compound readings first
            if (i + 1 < input.length) {
                val two = input.substring(i, i + 2)
                val reading = commonJapaneseKanjiToKana[two]
                if (reading != null) {
                    sb.append(reading)
                    i += 2
                    continue
                }
            }
            val ch = input[i]
            val singleReading = commonJapaneseKanjiToKana[ch.toString()]
            when {
                singleReading != null -> sb.append(singleReading)
                ch in '\u30A1'..'\u30F6' -> sb.append((ch.code - 0x60).toChar())
                else -> sb.append(ch)
            }
            i++
        }
        return collapseSpaces(sb.toString())
    }

    fun japaneseRomaji(input: String): String {
        val hiragana = japaneseHiragana(input)
        val out = StringBuilder(hiragana.length * 2)
        var i = 0
        var lastVowel: Char? = null

        while (i < hiragana.length) {
            val ch = hiragana[i]
            if (ch == 'っ') {
                val nextDigraph = if (i + 2 < hiragana.length) hiragana.substring(i + 1, i + 3) else ""
                val nextRomaji = kanaToRomaji[nextDigraph]
                    ?: if (i + 1 < hiragana.length) kanaToRomaji[hiragana[i + 1].toString()] else null
                if (!nextRomaji.isNullOrEmpty()) {
                    val gem = if (nextRomaji.startsWith("ch")) 't' else nextRomaji.first()
                    out.append(gem)
                }
                i++
                continue
            }
            if (ch == 'ー') {
                if (lastVowel != null) out.append(lastVowel)
                i++
                continue
            }
            if (i + 1 < hiragana.length) {
                val pair = hiragana.substring(i, i + 2)
                val mapped = kanaToRomaji[pair]
                if (mapped != null) {
                    out.append(mapped)
                    lastVowel = mapped.lastOrNull()?.takeIf { it in "aeiou" }
                    i += 2
                    continue
                }
            }
            val single = kanaToRomaji[ch.toString()]
            if (single != null) {
                out.append(single)
                lastVowel = single.lastOrNull()?.takeIf { it in "aeiou" }
            } else {
                out.append(ch)
                lastVowel = null
            }
            i++
        }
        return collapseSpaces(out.toString())
    }

    // ==================== Korean Revised Romanization ====================

    private data class HangulSyllable(val initial: Int, val medial: Int, val final: Int)

    fun koreanRevisedRomanization(input: String): String {
        val out = StringBuilder(input.length * 3)
        val wordBuf = mutableListOf<HangulSyllable>()

        fun flushWord() {
            if (wordBuf.isEmpty()) return
            appendPiece(romanizeHangulWord(wordBuf), out)
            wordBuf.clear()
        }

        for (ch in input) {
            val code = ch.code
            if (code in 0xAC00..0xD7A3) {
                val offset = code - 0xAC00
                val initial = offset / (21 * 28)
                val medial = (offset % (21 * 28)) / 28
                val finalIdx = offset % 28
                wordBuf.add(HangulSyllable(initial, medial, finalIdx))
            } else {
                flushWord()
                if (ch.isWhitespace()) {
                    if (out.isNotEmpty() && out.last() != ' ') out.append(' ')
                } else {
                    out.append(ch)
                }
            }
        }
        flushWord()
        return collapseSpaces(out.toString())
    }

    private fun romanizeHangulWord(syllables: List<HangulSyllable>): String {
        val out = StringBuilder(syllables.size * 4)
        var pendingOnset: String? = null

        for (i in syllables.indices) {
            val cur = syllables[i]
            val next = syllables.getOrNull(i + 1)

            val onset = pendingOnset ?: hangulInitials[cur.initial]
            pendingOnset = null

            val vowel = hangulMedials[cur.medial]
            var coda = hangulFinals[cur.final]

            if (next != null) {
                if (cur.final != 0 && cur.final != 21 && next.initial == 11) {
                    // Intervocalic liaison across silent ㅇ
                    val pair = hangulLiaison[cur.final]
                    if (pair != null) {
                        coda = pair.first
                        pendingOnset = pair.second
                    }
                } else if ((cur.final == 8 && next.initial == 5) ||
                    (cur.final == 4 && next.initial == 5) ||
                    (cur.final == 8 && next.initial == 2)
                ) {
                    coda = "l"
                    pendingOnset = "l"
                } else if (cur.final in setOf(1, 2, 24) && next.initial in setOf(2, 6)) {
                    coda = "ng"
                } else if (cur.final in setOf(17, 26) && next.initial in setOf(2, 6)) {
                    coda = "m"
                } else if (cur.final in setOf(7, 19, 20, 22, 23, 25) && next.initial in setOf(2, 6)) {
                    coda = "n"
                }
            }

            out.append(onset).append(vowel).append(coda)
        }
        return out.toString()
    }

    // ==================== Cantonese Jyutping ====================

    fun cantoneseJyutping(input: String): String {
        val out = StringBuilder(input.length * 5)
        val latinBuf = StringBuilder()

        fun flushLatin() {
            if (latinBuf.isEmpty()) return
            appendPiece(latinBuf.toString(), out)
            latinBuf.clear()
        }

        for (ch in input) {
            val jyut = cantoneseDictionary[ch]
            when {
                jyut != null -> {
                    flushLatin()
                    appendPiece(jyut, out)
                }
                ch.code < 128 && (ch.isLetterOrDigit() || ch == '\'') -> latinBuf.append(ch)
                ch.isWhitespace() -> {
                    flushLatin()
                    if (out.isNotEmpty() && out.last() != ' ') out.append(' ')
                }
                isOpeningPunct(ch) || isClosingPunct(ch) -> {
                    flushLatin()
                    out.append(ch)
                }
                else -> {
                    flushLatin()
                    appendPiece(ch.toString(), out)
                }
            }
        }
        flushLatin()
        return collapseSpaces(out.toString())
    }

    // ==================== Helpers ====================

    private fun appendPiece(piece: String, out: StringBuilder) {
        if (piece.isEmpty()) return
        if (out.isNotEmpty()) {
            val last = out.last()
            val first = piece.first()
            if (!last.isWhitespace() && !isOpeningPunct(last) && !first.isWhitespace() && !isClosingPunct(first)) {
                out.append(' ')
            }
        }
        out.append(piece)
    }

    private fun collapseSpaces(raw: String): String {
        val sb = StringBuilder(raw.length)
        var lastWasSpace = true
        for (ch in raw) {
            if (ch.isWhitespace()) {
                if (!lastWasSpace) {
                    sb.append(' ')
                    lastWasSpace = true
                }
            } else {
                sb.append(ch)
                lastWasSpace = false
            }
        }
        if (sb.isNotEmpty() && sb.last() == ' ') sb.deleteCharAt(sb.lastIndex)
        return sb.toString()
    }

    private fun isOpeningPunct(c: Char): Boolean = c in "([（「『【\"'“‘"
    private fun isClosingPunct(c: Char): Boolean = c in ")]）」』】,.!?;:、。！？，；：'\"”’…~"
    private fun containsKana(s: String): Boolean = s.any { it.code in 0x3040..0x309F || it.code in 0x30A0..0x30FF }
    private fun containsHangul(s: String): Boolean = s.any { it.code in 0xAC00..0xD7A3 }
    private fun containsCjk(s: String): Boolean = s.any { it.code in 0x4E00..0x9FFF }

    private val punctuationTypes = setOf(
        Character.CONNECTOR_PUNCTUATION.toInt(),
        Character.DASH_PUNCTUATION.toInt(),
        Character.START_PUNCTUATION.toInt(),
        Character.END_PUNCTUATION.toInt(),
        Character.INITIAL_QUOTE_PUNCTUATION.toInt(),
        Character.FINAL_QUOTE_PUNCTUATION.toInt(),
        Character.OTHER_PUNCTUATION.toInt(),
        Character.MATH_SYMBOL.toInt(),
        Character.CURRENCY_SYMBOL.toInt(),
        Character.MODIFIER_SYMBOL.toInt(),
        Character.OTHER_SYMBOL.toInt()
    )

    private val instrumentalMarkers = setOf(
        "纯音乐", "纯音乐请欣赏", "纯音乐，请欣赏", "伴奏", "间奏", "音乐",
        "instrumental", "music", "interlude", "intro", "outro", "solo"
    )
    private val instrumentalPrefixes = listOf("纯音乐", "此歌曲为没有填词的纯音乐", "instrumental")
    private val creditPrefixes = listOf(
        "作词", "作曲", "编曲", "制作人", "监制", "混音", "母带", "录音",
        "和声", "吉他", "贝斯", "鼓", "钢琴", "弦乐", "统筹", "出品",
        "演唱", "原唱", "翻唱", "填词", "谱曲", "词曲"
    )
    private val creditLabels = setOf(
        "词", "曲", "编", "唱", "作词", "作曲", "编曲", "制作人", "混音", "母带",
        "录音", "吉他", "贝斯", "钢琴", "和声", "监制", "发行", "op", "sp",
        "lyricist", "lyrics", "composer", "arranger", "producer", "vocal", "vocals", "mixed by", "mastered by"
    )

    private val kanaToRomaji = mapOf(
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
        "ふぁ" to "fa", "ふぃ" to "fi", "ふぇ" to "fe", "ふぉ" to "fo",
        "てぃ" to "ti", "でぃ" to "di", "うぃ" to "wi", "うぇ" to "we",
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
        "ぱ" to "pa", "ぴ" to "pi", "ぷ" to "pu", "ぺ" to "pe", "ぽ" to "po",
        "ぁ" to "a", "ぃ" to "i", "ぅ" to "u", "ぇ" to "e", "ぉ" to "o",
        "ゃ" to "ya", "ゅ" to "yu", "ょ" to "yo"
    )

    private val commonJapaneseKanjiToKana = mapOf(
        "東京" to "とうきょう", "世界" to "せかい", "未来" to "みらい", "昨日" to "きのう",
        "今日" to "きょう", "明日" to "あした", "時間" to "じかん", "約束" to "やくそく",
        "季節" to "きせつ", "記憶" to "きおく", "秘密" to "ひみつ", "奇跡" to "きせき",
        "笑顔" to "えがお", "言葉" to "ことば", "気持ち" to "きもち", "星空" to "ほしぞら",
        "青空" to "あおぞら", "夜空" to "よぞら", "桜" to "さくら", "愛" to "あい",
        "恋" to "こい", "夢" to "ゆめ", "心" to "こころ", "空" to "そら",
        "海" to "うみ", "風" to "かぜ", "雨" to "あめ", "雪" to "ゆき",
        "花" to "はな", "星" to "ほし", "月" to "つき", "夜" to "よる",
        "朝" to "あさ", "光" to "ひかり", "涙" to "なみだ", "声" to "こえ",
        "歌" to "うた", "君" to "きみ", "僕" to "ぼく", "私" to "わたし",
        "人" to "ひと", "手" to "て", "目" to "め", "道" to "みち",
        "今" to "いま", "夏" to "なつ", "春" to "はる", "秋" to "あき", "冬" to "ふゆ"
    )

    private val hangulInitials = arrayOf(
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"
    )
    private val hangulMedials = arrayOf(
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo",
        "u", "wo", "we", "wi", "yu", "eu", "ui", "i"
    )
    private val hangulFinals = arrayOf(
        "", "k", "k", "k", "n", "n", "n", "t", "l", "l", "l", "l", "l", "l", "l", "l",
        "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"
    )
    private val hangulLiaison = mapOf(
        1 to ("" to "g"), 2 to ("" to "kk"), 3 to ("k" to "s"),
        4 to ("" to "n"), 5 to ("n" to "j"), 6 to ("n" to "h"),
        7 to ("" to "d"), 8 to ("" to "r"), 9 to ("l" to "g"),
        10 to ("l" to "m"), 11 to ("l" to "b"), 12 to ("l" to "s"),
        13 to ("l" to "t"), 14 to ("l" to "p"), 15 to ("l" to "h"),
        16 to ("" to "m"), 17 to ("" to "b"), 18 to ("p" to "s"),
        19 to ("" to "s"), 20 to ("" to "ss"), 22 to ("" to "j"),
        23 to ("" to "ch"), 24 to ("" to "k"), 25 to ("" to "t"),
        26 to ("" to "p"), 27 to ("" to "")
    )

    private val cantoneseMarkerChars = setOf(
        '係', '冇', '嘅', '咗', '啲', '喺', '唔', '佢', '嘢', '畀',
        '俾', '嚟', '睇', '講', '諗', '哋', '咁', '噉', '嗰', '乜',
        '咩', '㗎', '囉', '喎', '啫', '啩', '搵', '啱', '靚', '晒', '噃'
    )

    private val cantoneseDictionary = mapOf(
        '係' to "hai6", '冇' to "mou5", '嘅' to "ge3", '咗' to "zo2", '啲' to "di1",
        '喺' to "hai2", '唔' to "m4", '佢' to "keoi5", '嘢' to "je5", '畀' to "bei2",
        '俾' to "bei2", '嚟' to "lai4", '睇' to "tai2", '講' to "gong2", '讲' to "gong2",
        '諗' to "nam2", '哋' to "dei6", '咁' to "gam3", '噉' to "gam2", '嗰' to "go2",
        '邊' to "bin1", '边' to "bin1", '乜' to "mat1", '咩' to "me1", '㗎' to "gaa3",
        '喇' to "laa3", '囉' to "lo1", '啰' to "lo1", '喎' to "wo3", '嘛' to "maa3",
        '啫' to "ze1", '啩' to "gwaa3", '仲' to "zung6", '搵' to "wan2", '啱' to "ngaam1",
        '靚' to "leng3", '靓' to "leng3", '晒' to "saai3", '曬' to "saai3", '咪' to "mai5",
        '喂' to "wai3", '啦' to "laa1", '呀' to "aa3", '呢' to "ne1", '嗎' to "maa3",
        '吗' to "maa3", '吧' to "baa6", '啊' to "aa3", '哦' to "o5", '唉' to "aai1",
        '呵' to "ho1", '哈' to "haa1", '咦' to "ji2", '嗯' to "ng6", '噢' to "o1",
        '我' to "ngo5", '你' to "nei5", '妳' to "nei5", '他' to "taa1", '她' to "taa1",
        '它' to "taa1", '自' to "zi6", '己' to "gei2", '們' to "mun4", '们' to "mun4",
        '誰' to "seoi4", '谁' to "seoi4", '這' to "ze5", '这' to "ze5", '那' to "naa5",
        '此' to "ci2", '彼' to "bei2", '何' to "ho4", '哪' to "naa5", '怎' to "zam2",
        '麼' to "mo1", '么' to "mo1", '甚' to "sam6", '什' to "sam6", '的' to "dik1",
        '地' to "dei6", '得' to "dak1", '了' to "liu5", '著' to "zoek6", '着' to "zoek6",
        '過' to "gwo3", '过' to "gwo3", '在' to "zoi6", '有' to "jau5", '無' to "mou4",
        '无' to "mou4", '不' to "bat1", '沒' to "mut6", '没' to "mut6", '非' to "fei1",
        '未' to "mei6", '別' to "bit6", '别' to "bit6", '莫' to "mok6", '勿' to "mat6",
        '是' to "si6", '否' to "fau2", '為' to "wai4", '为' to "wai4", '因' to "jan1",
        '所' to "so2", '以' to "ji5", '而' to "ji4", '且' to "ce2", '但' to "daan6",
        '卻' to "koek3", '却' to "koek3", '雖' to "seoi1", '虽' to "seoi1", '然' to "jin4",
        '如' to "jyu4", '果' to "gwo2", '若' to "joek6", '假' to "gaa2", '使' to "sai2",
        '縱' to "zung3", '纵' to "zung3", '便' to "bin6", '就' to "zau6", '才' to "coi4",
        '都' to "dou1", '也' to "jaa5", '亦' to "jik6", '又' to "jau6", '再' to "zoi3",
        '還' to "waan4", '还' to "waan4", '仍' to "jing4", '只' to "zi2", '總' to "zung2",
        '总' to "zung2", '常' to "soeng4", '每' to "mui5", '各' to "gok3", '更' to "gang3",
        '最' to "zeoi3", '太' to "taai3", '很' to "han2", '極' to "gik6", '极' to "gik6",
        '真' to "zan1", '好' to "hou2", '多' to "do1", '少' to "siu2", '全' to "cyun4",
        '半' to "bun3", '和' to "wo4", '與' to "jyu5", '与' to "jyu5", '同' to "tung4",
        '跟' to "gan1", '向' to "hoeng3", '從' to "cung4", '从' to "cung4", '到' to "dou3",
        '於' to "jyu1", '于' to "jyu1", '對' to "deoi3", '对' to "deoi3", '比' to "bei2",
        '把' to "baa2", '將' to "zoeng1", '将' to "zoeng1", '被' to "bei6", '由' to "jau4",
        '讓' to "joeng6", '让' to "joeng6", '叫' to "giu3", '給' to "kap1", '给' to "kap1",
        '可' to "ho2", '能' to "nang4", '會' to "wui5", '会' to "wui5", '要' to "jiu3",
        '想' to "soeng2", '願' to "jyun6", '愿' to "jyun6", '敢' to "gam2", '肯' to "hang2",
        '該' to "goi1", '该' to "goi1", '須' to "seoi1", '须' to "seoi1", '應' to "jing1",
        '应' to "jing1", '當' to "dong1", '当' to "dong1", '曾' to "cang4", '經' to "ging1",
        '经' to "ging1", '已' to "ji5", '正' to "zing3", '天' to "tin1", '空' to "hung1",
        '星' to "sing1", '月' to "jyut6", '日' to "jat6", '陽' to "joeng4", '阳' to "joeng4",
        '光' to "gwong1", '雲' to "wan4", '云' to "wan4", '風' to "fung1", '风' to "fung1",
        '雨' to "jyu5", '雪' to "syut3", '霜' to "soeng1", '露' to "lou6", '霧' to "mou6",
        '雾' to "mou6", '山' to "saan1", '水' to "seoi2", '海' to "hoi2", '江' to "gong1",
        '河' to "ho4", '湖' to "wu4", '浪' to "long6", '潮' to "ciu4", '沙' to "saa1",
        '石' to "sek6", '火' to "fo2", '煙' to "jin1", '烟' to "jin1", '灰' to "fui1",
        '塵' to "can4", '尘' to "can4", '花' to "faa1", '草' to "cou2", '樹' to "syu6",
        '树' to "syu6", '葉' to "jip6", '叶' to "jip6", '春' to "ceon1", '夏' to "haa6",
        '秋' to "cau1", '冬' to "dung1", '年' to "nin4", '歲' to "seoi3", '岁' to "seoi3",
        '時' to "si4", '时' to "si4", '候' to "hau6", '間' to "gaan1", '间' to "gaan1",
        '分' to "fan1", '鐘' to "zung1", '钟' to "zung1", '早' to "zou2", '晚' to "maan5",
        '夜' to "je6", '今' to "gam1", '昨' to "zok6", '明' to "ming4", '永' to "wing5",
        '遠' to "jyun5", '远' to "jyun5", '久' to "gau2", '冷' to "laang5", '寒' to "hon4",
        '暖' to "nyun5", '溫' to "wan1", '温' to "wan1", '熱' to "jit6", '热' to "jit6",
        '愛' to "oi3", '爱' to "oi3", '情' to "cing4", '心' to "sam1", '夢' to "mung6",
        '梦' to "mung6", '念' to "nim6", '憶' to "jik1", '忆' to "jik1", '記' to "gei3",
        '记' to "gei3", '忘' to "mong4", '懷' to "waai4", '怀' to "waai4", '戀' to "lyun2",
        '恋' to "lyun2", '痛' to "tung3", '傷' to "soeng1", '伤' to "soeng1", '悲' to "bei1",
        '恨' to "han6", '怕' to "paa3", '亂' to "lyun6", '乱' to "lyun6", '苦' to "fu2",
        '甜' to "tim4", '喜' to "hei2", '歡' to "fun1", '欢' to "fun1", '樂' to "lok6",
        '乐' to "lok6", '笑' to "siu3", '哭' to "huk1", '淚' to "leoi6", '泪' to "leoi6",
        '寂' to "zik6", '寞' to "mok6", '孤' to "gu1", '獨' to "duk6", '独' to "duk6",
        '單' to "daan1", '单' to "daan1", '雙' to "soeng1", '双' to "soeng1", '醉' to "zeoi3",
        '醒' to "sing2", '睡' to "seoi6", '累' to "leoi6", '柔' to "jau4", '勇' to "jung5",
        '氣' to "hei3", '气' to "hei3", '希' to "hei1", '望' to "mong6", '等' to "dang2",
        '信' to "seon3", '緣' to "jyun4", '缘' to "jyun4", '命' to "ming6", '運' to "wan6",
        '运' to "wan6", '感' to "gam2", '覺' to "gok3", '觉' to "gok3", '知' to "zi1",
        '懂' to "dung2", '惜' to "sik1", '悔' to "fui3", '意' to "ji3", '思' to "si1",
        '深' to "sam1", '靜' to "zing6", '静' to "zing6", '安' to "on1", '走' to "zau2",
        '留' to "lau4", '回' to "wui4", '來' to "loi4", '来' to "loi4", '去' to "heoi3",
        '看' to "hon3", '見' to "gin3", '见' to "gin3", '聽' to "teng1", '听' to "teng1",
        '說' to "syut3", '说' to "syut3", '唱' to "coeng3", '歌' to "go1", '聲' to "seng1",
        '声' to "seng1", '音' to "jam1", '曲' to "kuk1", '舞' to "mou5", '飛' to "fei1",
        '飞' to "fei1", '飄' to "piu1", '飘' to "piu1", '吹' to "ceoi1", '流' to "lau4",
        '落' to "lok6", '起' to "hei2", '開' to "hoi1", '开' to "hoi1", '關' to "gwaan1",
        '关' to "gwaan1", '合' to "hap6", '離' to "lei4", '离' to "lei4", '散' to "saan3",
        '遇' to "jyu6", '相' to "soeng1", '伴' to "bun6", '陪' to "pui4", '守' to "sau2",
        '追' to "zeoi1", '找' to "zaau2", '失' to "sat1", '變' to "bin3", '变' to "bin3",
        '改' to "goi2", '換' to "wun6", '换' to "wun6", '轉' to "zyun3", '转' to "zyun3",
        '抱' to "pou5", '擁' to "jung2", '拥' to "jung2", '牽' to "hin1", '牵' to "hin1",
        '放' to "fong3", '吻' to "man5", '停' to "ting4", '行' to "haang4", '跑' to "paau2",
        '步' to "bou6", '穿' to "cyun1", '越' to "jyut6", '歸' to "gwai1", '归' to "gwai1",
        '出' to "ceot1", '入' to "jap6", '上' to "soeng5", '下' to "haa6", '前' to "cin4",
        '後' to "hau6", '后' to "hau6", '左' to "zo2", '右' to "jau6", '中' to "zung1",
        '裏' to "leoi5", '里' to "leoi5", '裡' to "leoi5", '問' to "man6", '问' to "man6",
        '答' to "daap3", '寫' to "se2", '写' to "se2", '畫' to "waak6", '画' to "waak6",
        '做' to "zou6", '生' to "sang1", '活' to "wut6", '死' to "sei2", '碎' to "seoi3",
        '破' to "po3", '照' to "ziu3", '藏' to "cong4", '逃' to "tou4", '送' to "sung3",
        '帶' to "daai3", '带' to "daai3", '收' to "sau1", '人' to "jan4", '世' to "sai3",
        '界' to "gaai3", '家' to "gaa1", '城' to "sing4", '街' to "gaai1", '道' to "dou6",
        '路' to "lou6", '橋' to "kiu4", '桥' to "kiu4", '船' to "syun4", '車' to "ce1",
        '车' to "ce1", '港' to "gong2", '香' to "hoeng1", '窗' to "coeng1", '門' to "mun4",
        '门' to "mun4", '燈' to "dang1", '灯' to "dang1", '影' to "jing2", '鏡' to "geng3",
        '镜' to "geng3", '字' to "zi6", '句' to "geoi3", '話' to "waa6", '话' to "waa6",
        '詩' to "si1", '诗' to "si1", '酒' to "zau2", '茶' to "caa4", '手' to "sau2",
        '眼' to "ngaan5", '睛' to "zing1", '頭' to "tau4", '头' to "tau4", '臉' to "lim5",
        '脸' to "lim5", '面' to "min6", '身' to "san1", '友' to "jau5", '朋' to "pang4",
        '紅' to "hung4", '红' to "hung4", '白' to "baak6", '黑' to "hak1", '藍' to "laam4",
        '蓝' to "laam4", '金' to "gam1", '亮' to "loeng6", '美' to "mei5", '麗' to "lai6",
        '丽' to "lai6", '新' to "san1", '舊' to "gau6", '旧' to "gau6", '長' to "coeng4",
        '长' to "coeng4", '高' to "gou1", '大' to "daai6", '小' to "siu2", '近' to "gan6",
        '輕' to "hing1", '轻' to "hing1", '重' to "cung5", '快' to "faai3", '慢' to "maan6",
        '強' to "koeng4", '强' to "koeng4", '滿' to "mun5", '满' to "mun5", '錯' to "co3",
        '错' to "co3", '難' to "naan4", '难' to "naan4", '平' to "ping4", '凡' to "faan4",
        '原' to "jyun4", '諒' to "loeng6", '谅' to "loeng6", '一' to "jat1", '二' to "ji6",
        '兩' to "loeng5", '两' to "loeng5", '三' to "saam1", '四' to "sei3", '五' to "ng5",
        '六' to "luk6", '七' to "cat1", '八' to "baat3", '九' to "gau2", '十' to "sap6",
        '百' to "baak3", '千' to "cin1", '萬' to "maan6", '万' to "maan6", '個' to "go3",
        '个' to "go3", '事' to "si6", '點' to "dim2", '点' to "dim2", '線' to "sin3",
        '线' to "sin3"
    )
}
