import CoreFoundation
import Foundation
import Observation

public enum LyricPhoneticMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case auto
    case japaneseRomaji
    case japaneseKana
    case koreanRomaji
    case cantoneseJyutping

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .auto: return "智能识别"
        case .japaneseRomaji: return "日语罗马音"
        case .japaneseKana: return "日语假名"
        case .koreanRomaji: return "韩语罗马音"
        case .cantoneseJyutping: return "粤语粤拼"
        }
    }

    public var shortLabel: String {
        switch self {
        case .off: return "关"
        case .auto: return "自动"
        case .japaneseRomaji: return "日·罗"
        case .japaneseKana: return "日·假"
        case .koreanRomaji: return "韩·罗"
        case .cantoneseJyutping: return "粤拼"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: return "不显示外语或方言注音"
        case .auto: return "自动检测日 / 韩 / 粤歌词并注音"
        case .japaneseRomaji: return "汉字与假名转 Hepburn 风格罗马音"
        case .japaneseKana: return "为日语汉字标注平假名读音"
        case .koreanRomaji: return "按韩国文观部修订罗马字标音"
        case .cantoneseJyutping: return "基于高频粤语歌字库标注粤拼"
        }
    }
}

public enum LyricScriptKind: String, Codable, Equatable, Sendable {
    case japanese
    case korean
    case cantonese
    case other

    public var displayName: String {
        switch self {
        case .japanese: return "日语"
        case .korean: return "韩语"
        case .cantonese: return "粤语"
        case .other: return "其他语言"
        }
    }
}

@Observable
@MainActor
public final class LyricPhoneticStore {
    public static let shared = LyricPhoneticStore()

    public var mode: LyricPhoneticMode {
        didSet { persist() }
    }

    /// Relative scale for phonetic annotation font size (0.7 ... 1.4).
    public var fontScale: Double {
        didSet {
            let clamped = Self.clamp(fontScale, min: 0.7, max: 1.4)
            if fontScale != clamped {
                fontScale = clamped
                return
            }
            persist()
        }
    }

    /// Opacity for phonetic annotation lines (0.35 ... 1.0).
    public var opacity: Double {
        didSet {
            let clamped = Self.clamp(opacity, min: 0.35, max: 1.0)
            if opacity != clamped {
                opacity = clamped
                return
            }
            persist()
        }
    }

    private let defaults: UserDefaults
    private let modeKey: String
    private let fontScaleKey: String
    private let opacityKey: String

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "com.hjz101.music.lyricPhonetic"
    ) {
        self.defaults = defaults
        self.modeKey = "\(keyPrefix).mode"
        self.fontScaleKey = "\(keyPrefix).fontScale"
        self.opacityKey = "\(keyPrefix).opacity"

        if let raw = defaults.string(forKey: modeKey),
           let parsed = LyricPhoneticMode(rawValue: raw) {
            self.mode = parsed
        } else {
            self.mode = .off
        }

        if defaults.object(forKey: fontScaleKey) != nil {
            self.fontScale = Self.clamp(defaults.double(forKey: fontScaleKey), min: 0.7, max: 1.4)
        } else {
            self.fontScale = 1.0
        }

        if defaults.object(forKey: opacityKey) != nil {
            self.opacity = Self.clamp(defaults.double(forKey: opacityKey), min: 0.35, max: 1.0)
        } else {
            self.opacity = 0.78
        }
    }

    public func resetDefaults() {
        mode = .off
        fontScale = 1.0
        opacity = 0.78
    }

    private func persist() {
        defaults.set(mode.rawValue, forKey: modeKey)
        defaults.set(fontScale, forKey: fontScaleKey)
        defaults.set(opacity, forKey: opacityKey)
    }

    private static func clamp(_ value: Double, min lo: Double, max hi: Double) -> Double {
        guard value.isFinite else { return lo }
        return Swift.max(lo, Swift.min(hi, value))
    }
}

/// Pure-Swift offline phonetic annotator supporting Japanese (Romaji & Kana via CFStringTokenizer),
/// Korean (Revised Romanization via Hangul Jamo decomposition + liaison rules), and Cantonese Jyutping.
public enum LyricPhoneticAnnotator {
    private static let jaLocale = Locale(identifier: "ja_JP")

    // MARK: - Document & Line API

    public static func detectScript(in text: String) -> LyricScriptKind {
        var kanaCount = 0
        var hangulCount = 0
        var cantoneseMarkerCount = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                kanaCount += 1
            } else if (0xAC00...0xD7A3).contains(v) || (0x1100...0x11FF).contains(v) || (0x3130...0x318F).contains(v) {
                hangulCount += 1
            }
        }
        if kanaCount > 0 { return .japanese }
        if hangulCount > 0 { return .korean }

        for ch in text where cantoneseMarkerChars.contains(ch) {
            cantoneseMarkerCount += 1
        }
        if cantoneseMarkerCount > 0 { return .cantonese }
        return .other
    }

    public static func detectScript(in document: LyricDocument) -> LyricScriptKind {
        var kanaCount = 0
        var hangulCount = 0
        var cantoneseMarkerCount = 0

        for line in document.lines {
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shouldSkipLine(trimmed) else { continue }
            for scalar in trimmed.unicodeScalars {
                let v = scalar.value
                if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                    kanaCount += 1
                } else if (0xAC00...0xD7A3).contains(v) {
                    hangulCount += 1
                }
            }
            for ch in trimmed where cantoneseMarkerChars.contains(ch) {
                cantoneseMarkerCount += 1
            }
        }

        if kanaCount >= 2 || (kanaCount > 0 && hangulCount == 0) {
            return .japanese
        }
        if hangulCount >= 2 || hangulCount > kanaCount {
            return .korean
        }
        if cantoneseMarkerCount >= 2 {
            return .cantonese
        }
        return .other
    }

    /// Annotates each lyrical line in `document` keyed by line index (`0..<document.lines.count`).
    /// Skips empty, instrumental, and credit-only lines.
    public static func annotate(document: LyricDocument, mode: LyricPhoneticMode) -> [Int: String] {
        guard mode != .off else { return [:] }
        let docScript: LyricScriptKind? = (mode == .auto) ? detectScript(in: document) : nil

        var result: [Int: String] = [:]
        result.reserveCapacity(document.lines.count)

        for (index, line) in document.lines.enumerated() {
            if let annotated = annotateLine(line.text, mode: mode, documentScript: docScript) {
                result[index] = annotated
            }
        }
        return result
    }

    public static func annotateLine(
        _ rawText: String,
        mode: LyricPhoneticMode,
        documentScript: LyricScriptKind? = nil
    ) -> String? {
        guard mode != .off else { return nil }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shouldSkipLine(trimmed) else { return nil }

        let resolvedMode: LyricPhoneticMode
        if mode == .auto {
            let lineScript = detectScript(in: trimmed)
            let effectiveScript: LyricScriptKind
            if lineScript != .other {
                effectiveScript = lineScript
            } else if let documentScript, documentScript != .other {
                effectiveScript = documentScript
            } else {
                effectiveScript = .other
            }
            switch effectiveScript {
            case .japanese:
                guard containsKana(trimmed) || containsCJK(trimmed) else { return nil }
                resolvedMode = .japaneseRomaji
            case .korean:
                guard containsHangul(trimmed) else { return nil }
                resolvedMode = .koreanRomaji
            case .cantonese:
                guard containsCJK(trimmed) else { return nil }
                resolvedMode = .cantoneseJyutping
            case .other:
                return nil
            }
        } else {
            resolvedMode = mode
        }

        let candidate: String?
        switch resolvedMode {
        case .off, .auto:
            return nil
        case .japaneseRomaji:
            guard containsKana(trimmed) || containsCJK(trimmed) else { return nil }
            candidate = japaneseRomaji(for: trimmed)
        case .japaneseKana:
            guard containsKana(trimmed) || containsCJK(trimmed) else { return nil }
            candidate = japaneseHiragana(for: trimmed)
        case .koreanRomaji:
            guard containsHangul(trimmed) else { return nil }
            candidate = koreanRevisedRomanization(for: trimmed)
        case .cantoneseJyutping:
            guard containsCJK(trimmed) else { return nil }
            candidate = cantoneseJyutping(for: trimmed)
        }

        guard let candidate else { return nil }
        let cleaned = collapseSpaces(candidate)
        guard !cleaned.isEmpty, cleaned.caseInsensitiveCompare(trimmed) != .orderedSame else {
            return nil
        }
        return cleaned
    }

    // MARK: - Line Filtering

    public static func shouldSkipLine(_ rawText: String) -> Bool {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }

        // Pure punctuation / musical symbols / instrumental placeholders.
        let strippedSymbols = trimmed.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
        }
        if strippedSymbols.isEmpty { return true }

        let lower = trimmed.lowercased()
        if instrumentalMarkers.contains(lower) { return true }
        for prefix in instrumentalPrefixes where lower.hasPrefix(prefix) {
            return true
        }
        for prefix in creditPrefixes where lower.hasPrefix(prefix) {
            return true
        }
        // Pattern like "词：xxx" / "Lyricist: xxx"
        if let colonIndex = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) {
            let head = trimmed[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            if creditLabels.contains(head) {
                return true
            }
        }
        return false
    }

    private static let instrumentalMarkers: Set<String> = [
        "纯音乐", "纯音乐请欣赏", "纯音乐，请欣赏", "伴奏", "间奏", "音乐",
        "instrumental", "music", "interlude", "intro", "outro", "solo"
    ]

    private static let instrumentalPrefixes: [String] = [
        "纯音乐", "此歌曲为没有填词的纯音乐", "instrumental"
    ]

    private static let creditPrefixes: [String] = [
        "作词", "作曲", "编曲", "制作人", "监制", "混音", "母带", "录音",
        "和声", "吉他", "贝斯", "鼓", "钢琴", "弦乐", "统筹", "出品",
        "演唱", "原唱", "翻唱", "填词", "谱曲", "词曲"
    ]

    private static let creditLabels: Set<String> = [
        "词", "曲", "编", "唱", "作词", "作曲", "编曲", "制作人", "混音", "母带",
        "录音", "吉他", "贝斯", "钢琴", "和声", "监制", "发行", "op", "sp",
        "lyricist", "lyrics", "composer", "arranger", "producer", "vocal", "vocals", "mixed by", "mastered by"
    ]

    // MARK: - Japanese (CFStringTokenizer -> Romaji & Hiragana)

    public static func japaneseRomaji(for input: String) -> String {
        let tokens = tokenizeJapanese(input)
        var out = ""
        out.reserveCapacity(input.count * 2)

        for token in tokens {
            let piece: String
            if let latin = token.latinTranscription, (containsKana(token.surface) || containsCJK(token.surface)) {
                piece = normalizeJapaneseLatin(latin, forHiragana: false)
            } else {
                piece = token.surface
            }
            appendPiece(piece, to: &out)
        }
        return collapseSpaces(out)
    }

    public static func japaneseHiragana(for input: String) -> String {
        let tokens = tokenizeJapanese(input)
        var out = ""
        out.reserveCapacity(input.count * 2)

        for token in tokens {
            let surface = token.surface
            if isPureHiragana(surface) {
                out += surface
            } else if containsCJK(surface) || containsKatakana(surface) {
                if let latin = token.latinTranscription {
                    let normalized = normalizeJapaneseLatin(latin, forHiragana: true)
                    let converted = normalized.applyingTransform(.latinToHiragana, reverse: false) ?? normalized
                    out += converted
                } else {
                    let converted = surface.applyingTransform(.hiraganaToKatakana, reverse: true) ?? surface
                    out += converted
                }
            } else {
                out += surface
            }
        }
        return collapseSpaces(out)
    }

    private struct JapaneseToken {
        let surface: String
        let latinTranscription: String?
    }

    private static func tokenizeJapanese(_ input: String) -> [JapaneseToken] {
        let cfStr = input as CFString
        let totalLen = CFStringGetLength(cfStr)
        let fullRange = CFRange(location: 0, length: totalLen)

        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfStr,
            fullRange,
            kCFStringTokenizerUnitWord,
            jaLocale as CFLocale
        ) else {
            return [JapaneseToken(surface: input, latinTranscription: nil)]
        }

        var tokens: [JapaneseToken] = []
        var cursor = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while tokenType != CFStringTokenizerTokenType(rawValue: 0) {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location != kCFNotFound {
                if range.location > cursor {
                    let gapRange = CFRange(location: cursor, length: range.location - cursor)
                    if let gap = CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, gapRange) as String? {
                        tokens.append(JapaneseToken(surface: gap, latinTranscription: nil))
                    }
                }
                let surface = (CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, range) as String?) ?? ""
                let rawLatin = CFStringTokenizerCopyCurrentTokenAttribute(
                    tokenizer,
                    kCFStringTokenizerAttributeLatinTranscription
                ) as? String
                let trimmedLatin = rawLatin?.trimmingCharacters(in: .whitespacesAndNewlines)
                tokens.append(JapaneseToken(
                    surface: surface,
                    latinTranscription: (trimmedLatin?.isEmpty == false) ? trimmedLatin : nil
                ))
                cursor = range.location + range.length
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if cursor < totalLen {
            let tailRange = CFRange(location: cursor, length: totalLen - cursor)
            if let tail = CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, tailRange) as String? {
                tokens.append(JapaneseToken(surface: tail, latinTranscription: nil))
            }
        }
        return tokens
    }

    private static func normalizeJapaneseLatin(_ raw: String, forHiragana: Bool) -> String {
        var s = raw.lowercased()
        if forHiragana {
            // Expand macrons so latinToHiragana produces clean long vowels (e.g. tōkyō -> とうきょう).
            let replacements: [(String, String)] = [
                ("ā", "aa"), ("ī", "ii"), ("ū", "uu"), ("ē", "ee"), ("ō", "ou"),
                ("â", "aa"), ("î", "ii"), ("û", "uu"), ("ê", "ee"), ("ô", "ou")
            ]
            for (src, dst) in replacements {
                s = s.replacingOccurrences(of: src, with: dst)
            }
        } else {
            let mutable = NSMutableString(string: s) as CFMutableString
            CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
            s = mutable as String
        }
        return s
    }

    // MARK: - Korean Revised Romanization (Hangul Decomposition + Liaison)

    private static let hangulInitials = [
        "g", "kk", "n", "d", "tt", "r", "m", "b", "pp",
        "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"
    ]

    private static let hangulMedials = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye",
        "o", "wa", "wae", "oe", "yo", "u", "wo", "we",
        "wi", "yu", "eu", "ui", "i"
    ]

    // Coda pronunciation at word end / before regular consonant
    private static let hangulFinals = [
        "", "k", "k", "k", "n", "n", "n", "t",
        "l", "k", "m", "l", "l", "l", "l", "l",
        "m", "p", "p", "t", "t", "ng", "t", "t",
        "k", "t", "p", "t"
    ]

    // Liaison carry-over when next syllable begins with silent ㅇ (choseong == 11)
    private static let hangulLiaison: [Int: (coda: String, onset: String)] = [
        1: ("", "g"),     // ㄱ
        2: ("", "kk"),    // ㄲ
        3: ("k", "s"),    // ㄳ
        4: ("", "n"),     // ㄴ
        5: ("n", "j"),    // ㄵ
        6: ("", "n"),     // ㄶ (ㅎ silent before vowel)
        7: ("", "d"),     // ㄷ
        8: ("", "r"),     // ㄹ
        9: ("l", "g"),    // ㄺ
        10: ("l", "m"),   // ㄻ
        11: ("l", "b"),   // ㄼ
        12: ("l", "s"),   // ㄽ
        13: ("l", "t"),   // ㄾ
        14: ("l", "p"),   // ㄿ
        15: ("", "r"),    // ㅀ (ㅎ silent before vowel)
        16: ("", "m"),    // ㅁ
        17: ("", "b"),    // ㅂ
        18: ("p", "s"),   // ㅄ
        19: ("", "s"),    // ㅅ
        20: ("", "ss"),   // ㅆ
        22: ("", "j"),    // ㅈ
        23: ("", "ch"),   // ㅊ
        24: ("", "k"),    // ㅋ
        25: ("", "t"),    // ㅌ
        26: ("", "p"),    // ㅍ
        27: ("", "")      // ㅎ silent before vowel
    ]

    private struct HangulSyllable {
        let initial: Int
        let medial: Int
        let final: Int
    }

    public static func koreanRevisedRomanization(for input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count * 3)

        var run: [HangulSyllable] = []

        func flushRun() {
            guard !run.isEmpty else { return }
            result += romanizeHangulWord(run)
            run.removeAll(keepingCapacity: true)
        }

        for scalar in input.unicodeScalars {
            let v = scalar.value
            if (0xAC00...0xD7A3).contains(v) {
                let sIndex = Int(v - 0xAC00)
                let initial = sIndex / 588
                let medial = (sIndex % 588) / 28
                let final = sIndex % 28
                run.append(HangulSyllable(initial: initial, medial: medial, final: final))
            } else {
                flushRun()
                result.unicodeScalars.append(scalar)
            }
        }
        flushRun()
        return collapseSpaces(result)
    }

    private static func romanizeHangulWord(_ syllables: [HangulSyllable]) -> String {
        var out = ""
        out.reserveCapacity(syllables.count * 4)

        var pendingOnset: String?

        for i in 0..<syllables.count {
            let cur = syllables[i]
            let next: HangulSyllable? = (i + 1 < syllables.count) ? syllables[i + 1] : nil

            let onset: String
            if let carried = pendingOnset {
                onset = carried
                pendingOnset = nil
            } else {
                onset = hangulInitials[cur.initial]
            }

            let vowel = hangulMedials[cur.medial]
            var coda = hangulFinals[cur.final]

            if let next {
                if cur.final != 0 && cur.final != 21 && next.initial == 11 {
                    // Intervocalic liaison across silent ㅇ
                    if let pair = hangulLiaison[cur.final] {
                        coda = pair.coda
                        pendingOnset = pair.onset
                    }
                } else if cur.final == 8 && next.initial == 5 {
                    // ㄹ + ㄹ -> l + l
                    coda = "l"
                    pendingOnset = "l"
                } else if cur.final == 4 && next.initial == 5 {
                    // ㄴ + ㄹ -> l + l
                    coda = "l"
                    pendingOnset = "l"
                } else if cur.final == 8 && next.initial == 2 {
                    // ㄹ + ㄴ -> l + l
                    coda = "l"
                    pendingOnset = "l"
                } else if (cur.final == 1 || cur.final == 2 || cur.final == 24) && (next.initial == 2 || next.initial == 6) {
                    // Nasalization: k before n/m -> ng
                    coda = "ng"
                } else if (cur.final == 17 || cur.final == 26) && (next.initial == 2 || next.initial == 6) {
                    // Nasalization: p before n/m -> m
                    coda = "m"
                } else if (cur.final == 7 || cur.final == 19 || cur.final == 20 || cur.final == 22 || cur.final == 23 || cur.final == 25) && (next.initial == 2 || next.initial == 6) {
                    // Nasalization: t before n/m -> n
                    coda = "n"
                }
            }

            out += onset
            out += vowel
            out += coda
        }

        return out
    }

    // MARK: - Cantonese Jyutping

    public static func cantoneseJyutping(for input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count * 5)
        var latinBuffer = ""

        func flushLatin() {
            guard !latinBuffer.isEmpty else { return }
            appendPiece(latinBuffer, to: &out)
            latinBuffer.removeAll(keepingCapacity: true)
        }

        for ch in input {
            if let jyut = cantoneseDictionary[ch] {
                flushLatin()
                appendPiece(jyut, to: &out)
            } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "'") {
                latinBuffer.append(ch)
            } else if ch.isWhitespace {
                flushLatin()
                if !out.isEmpty, out.last != " " {
                    out.append(" ")
                }
            } else if isOpeningPunctuation(ch) || isClosingPunctuation(ch) {
                flushLatin()
                out.append(ch)
            } else {
                flushLatin()
                appendPiece(String(ch), to: &out)
            }
        }
        flushLatin()
        return collapseSpaces(out)
    }

    // MARK: - Helpers

    private static func appendPiece(_ piece: String, to out: inout String) {
        guard !piece.isEmpty else { return }
        if !out.isEmpty,
           let last = out.last, !last.isWhitespace, !isOpeningPunctuation(last),
           let first = piece.first, !first.isWhitespace, !isClosingPunctuation(first) {
            out.append(" ")
        }
        out += piece
    }

    private static func collapseSpaces(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        var lastWasSpace = true
        for ch in raw {
            if ch.isWhitespace {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(ch)
                lastWasSpace = false
            }
        }
        if result.last == " " {
            result.removeLast()
        }
        return result
    }

    private static func isOpeningPunctuation(_ c: Character) -> Bool {
        "([（「『【\"'“‘".contains(c)
    }

    private static func isClosingPunctuation(_ c: Character) -> Bool {
        ")]）」』】,.!?;:、。！？，；：'\"”’…~".contains(c)
    }

    private static func containsKana(_ s: String) -> Bool {
        s.unicodeScalars.contains { v in
            (0x3040...0x309F).contains(v.value) || (0x30A0...0x30FF).contains(v.value)
        }
    }

    private static func containsKatakana(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x30A0...0x30FF).contains($0.value) }
    }

    private static func isPureHiragana(_ s: String) -> Bool {
        var hasHiragana = false
        for scalar in s.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v) || v == 0x30FC {
                hasHiragana = true
            } else if !CharacterSet.whitespacesAndNewlines.contains(scalar)
                        && !CharacterSet.punctuationCharacters.contains(scalar) {
                return false
            }
        }
        return hasHiragana
    }

    private static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    // Distinctive Cantonese vernacular characters used for auto script detection.
    private static let cantoneseMarkerChars: Set<Character> = [
        "係", "冇", "嘅", "咗", "啲", "喺", "唔", "佢", "嘢", "畀",
        "俾", "嚟", "睇", "講", "諗", "哋", "咁", "噉", "嗰", "乜",
        "咩", "㗎", "囉", "喎", "啫", "啩", "搵", "啱", "靚", "晒",
        "噃"
    ]

    // High-frequency Cantopop lyric character -> Jyutping dictionary (~620 Traditional & Simplified entries).
    private static let cantoneseDictionary: [Character: String] = [
        "係": "hai6", "冇": "mou5", "嘅": "ge3", "咗": "zo2", "啲": "di1",
        "喺": "hai2", "唔": "m4", "佢": "keoi5", "嘢": "je5", "畀": "bei2",
        "俾": "bei2", "嚟": "lai4", "睇": "tai2", "講": "gong2", "讲": "gong2",
        "諗": "nam2", "哋": "dei6", "咁": "gam3", "噉": "gam2", "嗰": "go2",
        "邊": "bin1", "边": "bin1", "乜": "mat1", "咩": "me1", "㗎": "gaa3",
        "喇": "laa3", "囉": "lo1", "啰": "lo1", "喎": "wo3", "嘛": "maa3",
        "啫": "ze1", "啩": "gwaa3", "仲": "zung6", "搵": "wan2", "啱": "ngaam1",
        "靚": "leng3", "靓": "leng3", "晒": "saai3", "曬": "saai3", "咪": "mai5",
        "喂": "wai3", "啦": "laa1", "呀": "aa3", "呢": "ne1", "嗎": "maa3",
        "吗": "maa3", "吧": "baa6", "啊": "aa3", "哦": "o5", "唉": "aai1",
        "呵": "ho1", "哈": "haa1", "咦": "ji2", "嗯": "ng6", "噢": "o1",
        "我": "ngo5", "你": "nei5", "妳": "nei5", "他": "taa1", "她": "taa1",
        "它": "taa1", "自": "zi6", "己": "gei2", "們": "mun4", "们": "mun4",
        "誰": "seoi4", "谁": "seoi4", "這": "ze5", "这": "ze5", "那": "naa5",
        "此": "ci2", "彼": "bei2", "何": "ho4", "哪": "naa5", "怎": "zam2",
        "麼": "mo1", "么": "mo1", "甚": "sam6", "什": "sam6", "的": "dik1",
        "地": "dei6", "得": "dak1", "了": "liu5", "著": "zoek6", "着": "zoek6",
        "過": "gwo3", "过": "gwo3", "在": "zoi6", "有": "jau5", "無": "mou4",
        "无": "mou4", "不": "bat1", "沒": "mut6", "没": "mut6", "非": "fei1",
        "未": "mei6", "別": "bit6", "别": "bit6", "莫": "mok6", "勿": "mat6",
        "是": "si6", "否": "fau2", "為": "wai4", "为": "wai4", "因": "jan1",
        "所": "so2", "以": "ji5", "而": "ji4", "且": "ce2", "但": "daan6",
        "卻": "koek3", "却": "koek3", "雖": "seoi1", "虽": "seoi1", "然": "jin4",
        "如": "jyu4", "果": "gwo2", "若": "joek6", "假": "gaa2", "使": "sai2",
        "縱": "zung3", "纵": "zung3", "便": "bin6", "就": "zau6", "才": "coi4",
        "纔": "coi4", "都": "dou1", "也": "jaa5", "亦": "jik6", "又": "jau6",
        "再": "zoi3", "還": "waan4", "还": "waan4", "仍": "jing4", "只": "zi2",
        "祇": "zi2", "總": "zung2", "总": "zung2", "常": "soeng4", "每": "mui5",
        "各": "gok3", "更": "gang3", "最": "zeoi3", "太": "taai3", "很": "han2",
        "極": "gik6", "极": "gik6", "真": "zan1", "好": "hou2", "多": "do1",
        "少": "siu2", "全": "cyun4", "半": "bun3", "和": "wo4", "與": "jyu5",
        "与": "jyu5", "同": "tung4", "跟": "gan1", "向": "hoeng3", "從": "cung4",
        "从": "cung4", "到": "dou3", "於": "jyu1", "于": "jyu1", "對": "deoi3",
        "对": "deoi3", "比": "bei2", "把": "baa2", "將": "zoeng1", "将": "zoeng1",
        "被": "bei6", "由": "jau4", "讓": "joeng6", "让": "joeng6", "叫": "giu3",
        "給": "kap1", "给": "kap1", "可": "ho2", "能": "nang4", "會": "wui5",
        "会": "wui5", "要": "jiu3", "想": "soeng2", "願": "jyun6", "愿": "jyun6",
        "敢": "gam2", "肯": "hang2", "該": "goi1", "该": "goi1", "須": "seoi1",
        "须": "seoi1", "應": "jing1", "应": "jing1", "當": "dong1", "当": "dong1",
        "曾": "cang4", "經": "ging1", "经": "ging1", "已": "ji5", "正": "zing3",
        "天": "tin1", "空": "hung1", "星": "sing1", "月": "jyut6", "日": "jat6",
        "陽": "joeng4", "阳": "joeng4", "光": "gwong1", "雲": "wan4", "云": "wan4",
        "風": "fung1", "风": "fung1", "雨": "jyu5", "雪": "syut3", "霜": "soeng1",
        "露": "lou6", "霧": "mou6", "雾": "mou6", "霞": "haa4", "虹": "hung4",
        "雷": "leoi4", "電": "din6", "电": "din6", "閃": "sim2", "闪": "sim2",
        "山": "saan1", "水": "seoi2", "海": "hoi2", "江": "gong1", "河": "ho4",
        "湖": "wu4", "溪": "kai1", "泉": "cyun4", "浪": "long6", "潮": "ciu4",
        "岸": "ngon6", "沙": "saa1", "石": "sek6", "火": "fo2", "煙": "jin1",
        "烟": "jin1", "灰": "fui1", "塵": "can4", "尘": "can4", "土": "tou2",
        "花": "faa1", "草": "cou2", "樹": "syu6", "树": "syu6", "葉": "jip6",
        "叶": "jip6", "林": "lam4", "森": "sam1", "木": "muk6", "枝": "zi1",
        "春": "ceon1", "夏": "haa6", "秋": "cau1", "冬": "dung1", "年": "nin4",
        "歲": "seoi3", "岁": "seoi3", "時": "si4", "时": "si4", "候": "hau6",
        "間": "gaan1", "间": "gaan1", "刻": "hak1", "秒": "miu5", "分": "fan1",
        "鐘": "zung1", "钟": "zung1", "晨": "san4", "曉": "hiu2", "晓": "hiu2",
        "早": "zou2", "午": "ng5", "晚": "maan5", "昏": "fan1", "暮": "mou6",
        "夜": "je6", "宵": "siu1", "今": "gam1", "昨": "zok6", "明": "ming4",
        "永": "wing5", "遠": "jyun5", "远": "jyun5", "久": "gau2", "恆": "hang4",
        "恒": "hang4", "瞬": "seon3", "初": "co1", "終": "zung1", "终": "zung1",
        "始": "ci2", "末": "mut6", "盡": "zeon6", "尽": "zeon6", "止": "zi2",
        "夕": "zik6", "朝": "ziu1", "晝": "zau3", "昼": "zau3", "晴": "cing4",
        "陰": "jam1", "阴": "jam1", "冷": "laang5", "寒": "hon4", "暖": "nyun5",
        "溫": "wan1", "温": "wan1", "熱": "jit6", "热": "jit6", "冰": "bing1",
        "愛": "oi3", "爱": "oi3", "情": "cing4", "心": "sam1", "夢": "mung6",
        "梦": "mung6", "念": "nim6", "憶": "jik1", "忆": "jik1", "記": "gei3",
        "记": "gei3", "忘": "mong4", "懷": "waai4", "怀": "waai4", "戀": "lyun2",
        "恋": "lyun2", "癡": "ci1", "痴": "ci1", "愁": "sau4", "痛": "tung3",
        "傷": "soeng1", "伤": "soeng1", "悲": "bei1", "哀": "oi1", "怨": "jyun3",
        "恨": "han6", "怒": "nou6", "驚": "ging1", "惊": "ging1", "怕": "paa3",
        "慌": "fong1", "亂": "lyun6", "乱": "lyun6", "苦": "fu2", "甜": "tim4",
        "酸": "syun1", "甘": "gam1", "喜": "hei2", "歡": "fun1", "欢": "fun1",
        "樂": "lok6", "乐": "lok6", "笑": "siu3", "哭": "huk1", "淚": "leoi6",
        "泪": "leoi6", "寂": "zik6", "寞": "mok6", "孤": "gu1", "獨": "duk6",
        "独": "duk6", "單": "daan1", "单": "daan1", "雙": "soeng1", "双": "soeng1",
        "迷": "mai4", "茫": "mong4", "醉": "zeoi3", "醒": "sing2", "睡": "seoi6",
        "眠": "min4", "倦": "gyun6", "累": "leoi6", "柔": "jau4", "軟": "jyun5",
        "软": "jyun5", "勇": "jung5", "氣": "hei3", "气": "hei3", "希": "hei1",
        "望": "mong6", "盼": "paan3", "待": "doi6", "等": "dang2", "信": "seon3",
        "仰": "joeng5", "緣": "jyun4", "缘": "jyun4", "份": "fan6", "命": "ming6",
        "運": "wan6", "运": "wan6", "感": "gam2", "覺": "gok3", "觉": "gok3",
        "受": "sau6", "知": "zi1", "懂": "dung2", "悟": "ng6", "惜": "sik1",
        "憐": "lin4", "怜": "lin4", "悔": "fui3", "愧": "kwai5", "意": "ji3",
        "思": "si1", "緒": "seoi5", "绪": "seoi5", "魂": "wan4", "靈": "ling4",
        "灵": "ling4", "神": "san4", "鍾": "zung1", "狂": "kwong4", "烈": "lit6",
        "淡": "daam6", "濃": "nung4", "浓": "nung4", "深": "sam1", "淺": "cin2",
        "浅": "cin2", "純": "seon4", "纯": "seon4", "潔": "git3", "洁": "git3",
        "清": "cing1", "靜": "zing6", "静": "zing6", "寧": "ning4", "宁": "ning4",
        "安": "on1", "走": "zau2", "留": "lau4", "回": "wui4", "來": "loi4",
        "来": "loi4", "去": "heoi3", "看": "hon3", "見": "gin3", "见": "gin3",
        "聽": "teng1", "听": "teng1", "說": "syut3", "说": "syut3", "唱": "coeng3",
        "歌": "go1", "聲": "seng1", "声": "seng1", "音": "jam1", "曲": "kuk1",
        "調": "diu6", "调": "diu6", "舞": "mou5", "跳": "tiu3", "飛": "fei1",
        "飞": "fei1", "飄": "piu1", "飘": "piu1", "吹": "ceoi1", "流": "lau4",
        "淌": "tong2", "落": "lok6", "掉": "diu6", "跌": "dit3", "起": "hei2",
        "升": "sing1", "降": "gong3", "沉": "cam4", "浮": "fau4", "開": "hoi1",
        "开": "hoi1", "關": "gwaan1", "关": "gwaan1", "合": "hap6", "離": "lei4",
        "离": "lei4", "散": "saan3", "聚": "zeoi6", "遇": "jyu6", "逢": "fung4",
        "相": "soeng1", "依": "ji1", "伴": "bun6", "陪": "pui4", "守": "sau2",
        "護": "wu6", "护": "wu6", "追": "zeoi1", "尋": "cam4", "寻": "cam4",
        "找": "zaau2", "失": "sat1", "成": "sing4", "敗": "baai6", "败": "baai6",
        "變": "bin3", "变": "bin3", "改": "goi2", "換": "wun6", "换": "wun6",
        "轉": "zyun3", "转": "zyun3", "抱": "pou5", "擁": "jung2", "拥": "jung2",
        "牽": "hin1", "牵": "hin1", "放": "fong3", "握": "aak1", "吻": "man5",
        "觸": "zuk1", "触": "zuk1", "碰": "pung3", "抓": "zaa1", "拉": "laai1",
        "推": "teoi1", "停": "ting4", "歇": "hit3", "行": "haang4", "跑": "paau2",
        "奔": "ban1", "步": "bou6", "跨": "kwaa1", "踏": "daap6", "穿": "cyun1",
        "越": "jyut6", "渡": "dou6", "歸": "gwai1", "归": "gwai1", "返": "faan2",
        "進": "zeon3", "进": "zeon3", "退": "teoi3", "出": "ceot1", "入": "jap6",
        "上": "soeng5", "下": "haa6", "前": "cin4", "後": "hau6", "后": "hau6",
        "左": "zo2", "右": "jau6", "內": "noi6", "内": "noi6", "外": "ngoi6",
        "中": "zung1", "裏": "leoi5", "里": "leoi5", "裡": "leoi5", "旁": "pong4",
        "問": "man6", "问": "man6", "答": "daap3", "呼": "fu1", "喊": "haam3",
        "喚": "wun6", "唤": "wun6", "嘆": "taan3", "叹": "taan3", "息": "sik1",
        "寫": "se2", "写": "se2", "畫": "waak6", "画": "waak6", "讀": "duk6",
        "读": "duk6", "數": "sou2", "数": "sou2", "算": "syun3", "做": "zou6",
        "作": "zok3", "生": "sang1", "活": "wut6", "死": "sei2", "滅": "mit6",
        "灭": "mit6", "存": "cyun4", "亡": "mong4", "碎": "seoi3", "破": "po3",
        "裂": "lit6", "殘": "caan4", "残": "caan4", "缺": "kyut3", "補": "bou2",
        "补": "bou2", "修": "sau1", "燃": "jin4", "燒": "siu1", "烧": "siu1",
        "照": "ziu3", "映": "jing2", "藏": "cong4", "躲": "do2", "避": "bei6",
        "逃": "tou4", "捨": "se2", "舍": "se2", "棄": "hei3", "弃": "hei3",
        "拋": "paau1", "抛": "paau1", "送": "sung3", "帶": "daai3", "带": "daai3",
        "拿": "naa4", "取": "ceoi2", "拾": "sap6", "收": "sau1", "贈": "zang6",
        "赠": "zang6", "借": "ze3", "欠": "him3", "償": "soeng4", "偿": "soeng4",
        "買": "maai5", "买": "maai5", "賣": "maai6", "卖": "maai6", "戴": "daai3",
        "脫": "tyut3", "脱": "tyut3", "飲": "jam2", "饮": "jam2", "喝": "hot3",
        "吃": "hek3", "食": "sik6", "人": "jan4", "世": "sai3", "界": "gaai3",
        "家": "gaa1", "國": "gwok3", "国": "gwok3", "城": "sing4", "市": "si5",
        "街": "gaai1", "道": "dou6", "路": "lou6", "途": "tou4", "橋": "kiu4",
        "桥": "kiu4", "船": "syun4", "帆": "faan4", "車": "ce1", "车": "ce1",
        "站": "zaam6", "港": "gong2", "香": "hoeng1", "島": "dou2", "岛": "dou2",
        "村": "cyun1", "鄉": "hoeng1", "乡": "hoeng1", "旅": "leoi5", "窗": "coeng1",
        "門": "mun4", "门": "mun4", "房": "fong4", "屋": "uk1", "樓": "lau4",
        "楼": "lau4", "牆": "coeng4", "墙": "coeng4", "床": "cong4", "燈": "dang1",
        "灯": "dang1", "影": "jing2", "鏡": "geng3", "镜": "geng3", "紙": "zi2",
        "纸": "zi2", "筆": "bat1", "笔": "bat1", "書": "syu1", "书": "syu1",
        "字": "zi6", "句": "geoi3", "話": "waa6", "话": "waa6", "詞": "ci4",
        "词": "ci4", "詩": "si1", "诗": "si1", "酒": "zau2", "茶": "caa4",
        "杯": "bui1", "瓶": "ping4", "衣": "ji1", "裳": "soeng4", "袖": "zau6",
        "鞋": "haai4", "傘": "saan3", "伞": "saan3", "琴": "kam4", "弦": "jin4",
        "鼓": "gu2", "鈴": "ling4", "铃": "ling4", "手": "sau2", "指": "zi2",
        "掌": "zoeng2", "臂": "bei3", "肩": "gin1", "背": "bui3", "胸": "hung1",
        "眼": "ngaan5", "睛": "zing1", "眸": "mau4", "眉": "mei4", "頭": "tau4",
        "头": "tau4", "髮": "faat3", "发": "faat3", "臉": "lim5", "脸": "lim5",
        "面": "min6", "唇": "seon4", "口": "hau2", "耳": "ji5", "鼻": "bei6",
        "身": "san1", "體": "tai2", "体": "tai2", "血": "hyut3", "骨": "gwat1",
        "腳": "goek3", "脚": "goek3", "足": "zuk1", "友": "jau5", "朋": "pang4",
        "侶": "leoi5", "侣": "leoi5", "妻": "cai1", "夫": "fu1", "父": "fu6",
        "母": "mou5", "兒": "ji4", "儿": "ji4", "女": "neoi5", "男": "naam4",
        "子": "zi2", "孩": "haai4", "童": "tung4", "青": "cing1", "老": "lou5",
        "君": "gwan1", "王": "wong4", "仙": "sin1", "鬼": "gwai2", "魔": "mo1",
        "客": "haak3", "主": "zyu2", "英": "jing1", "雄": "hung4", "名": "ming4",
        "紅": "hung4", "红": "hung4", "白": "baak6", "黑": "hak1", "藍": "laam4",
        "蓝": "laam4", "綠": "luk6", "绿": "luk6", "黃": "wong4", "黄": "wong4",
        "紫": "zi2", "金": "gam1", "銀": "ngan4", "银": "ngan4", "彩": "coi2",
        "色": "sik1", "暗": "am3", "亮": "loeng6", "輝": "fai1", "辉": "fai1",
        "煌": "wong4", "燦": "caan3", "灿": "caan3", "爛": "laan6", "烂": "laan6",
        "耀": "jiu6", "榮": "wing4", "荣": "wing4", "華": "waa4", "华": "waa4",
        "美": "mei5", "麗": "lai6", "丽": "lai6", "新": "san1", "舊": "gau6",
        "旧": "gau6", "長": "coeng4", "长": "coeng4", "短": "dyun2", "高": "gou1",
        "低": "dai1", "大": "daai6", "小": "siu2", "寬": "fun1", "宽": "fun1",
        "闊": "fut3", "阔": "fut3", "窄": "zaak3", "近": "gan6", "輕": "hing1",
        "轻": "hing1", "重": "cung5", "快": "faai3", "慢": "maan6", "急": "gap1",
        "緩": "wun6", "缓": "wun6", "強": "koeng4", "强": "koeng4", "弱": "joek6",
        "硬": "ngaang6", "堅": "gin1", "坚": "gin1", "固": "gu3", "完": "jyun4",
        "整": "zing2", "滿": "mun5", "满": "mun5", "虛": "heoi1", "虚": "heoi1",
        "實": "sat6", "实": "sat6", "幻": "waan6", "錯": "co3", "错": "co3",
        "壞": "waai6", "坏": "waai6", "善": "sin6", "惡": "ok3", "恶": "ok3",
        "難": "naan4", "难": "naan4", "易": "ji6", "貴": "gwai3", "贵": "gwai3",
        "平": "ping4", "凡": "faan4", "俗": "zuk6", "奇": "kei4", "妙": "miu6",
        "怪": "gwaai3", "瘋": "fung1", "疯": "fung1", "傻": "so4", "笨": "ban6",
        "聰": "cung1", "聪": "cung1", "慧": "wai6", "偏": "pin1", "誇": "kwaa1",
        "夸": "kwaa1", "滄": "cong1", "沧": "cong1", "桑": "song1", "闋": "kyut3",
        "阙": "kyut3", "箏": "zang1", "筝": "zang1", "富": "fu3", "士": "si6",
        "原": "jyun4", "諒": "loeng6", "谅": "loeng6", "羈": "gei1", "羁": "gei1",
        "一": "jat1", "二": "ji6", "兩": "loeng5", "两": "loeng5", "三": "saam1",
        "四": "sei3", "五": "ng5", "六": "luk6", "七": "cat1", "八": "baat3",
        "九": "gau2", "十": "sap6", "百": "baak3", "千": "cin1", "萬": "maan6",
        "万": "maan6", "億": "jik1", "亿": "jik1", "零": "ling4", "第": "dai6",
        "次": "ci3", "番": "faan1", "遍": "pin3", "段": "dyun6", "場": "coeng4",
        "场": "coeng4", "幕": "mok6", "頁": "jip6", "页": "jip6", "篇": "pin1",
        "首": "sau2", "隻": "zek3", "個": "go3", "个": "go3", "位": "wai2",
        "條": "tiu4", "条": "tiu4", "張": "zoeng1", "张": "zoeng1", "件": "gin6",
        "種": "zung2", "种": "zung2", "樣": "joeng6", "样": "joeng6", "事": "si6",
        "物": "mat6", "理": "lei5", "義": "ji6", "义": "ji6", "法": "faat3",
        "度": "dou6", "力": "lik6", "量": "loeng6", "權": "kyun4", "权": "kyun4",
        "勢": "sai3", "势": "sai3", "局": "guk6", "景": "ging2", "象": "zoeng6",
        "形": "jing4", "狀": "zong6", "状": "zong6", "態": "taai3", "态": "taai3",
        "格": "gaak3", "味": "mei6", "臭": "cau3", "泡": "pou5", "沫": "mut3",
        "燼": "zeon6", "烬": "zeon6", "焰": "jim6", "谷": "guk1", "川": "cyun1",
        "野": "je5", "根": "gan1", "苗": "miu4", "蝶": "dip6", "鳥": "niu5",
        "鸟": "niu5", "燕": "jin3", "鷹": "jing1", "鹰": "jing1", "魚": "jyu4",
        "鱼": "jyu4", "龍": "lung4", "龙": "lung4", "鳳": "fung6", "凤": "fung6",
        "馬": "maa5", "马": "maa5", "羊": "joeng4", "犬": "hyun2", "貓": "maau1",
        "猫": "maau1", "狗": "gau2", "堂": "tong4", "獄": "juk6", "狱": "juk6",
        "刹": "saat3", "剎": "saat3", "頃": "king2", "顷": "king2", "致": "zi3",
        "透": "tau3", "徹": "cit3", "彻": "cit3", "澈": "cit3", "薄": "bok6",
        "厚": "hau5", "密": "mat6", "疏": "so1", "緊": "gan2", "紧": "gan2",
        "鬆": "sung1", "松": "sung1", "直": "zik6", "彎": "waan1", "弯": "waan1",
        "圓": "jyun4", "圆": "jyun4", "方": "fong1", "角": "gok3", "點": "dim2",
        "点": "dim2", "線": "sin3", "线": "sin3", "圈": "hyun1", "環": "waan4",
        "环": "waan4"
    ]
}
