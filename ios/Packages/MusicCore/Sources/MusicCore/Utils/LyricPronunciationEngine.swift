import CoreFoundation
import Foundation

public enum LyricPronunciationMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case foreignOnly
    case allIncludingPinyin

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关"
        case .foreignOnly: return "日韩注音"
        case .allIncludingPinyin: return "全注音"
        }
    }

    public var next: LyricPronunciationMode {
        switch self {
        case .off: return .foreignOnly
        case .foreignOnly: return .allIncludingPinyin
        case .allIncludingPinyin: return .off
        }
    }
}

/// Offline lyric transliteration engine backed by Apple's `CFStringTokenizer` & `CFStringTransform`.
/// Generates Japanese Romaji (including Kanji readings), Korean Romanization, and Mandarin Pinyin with zero dependencies.
public enum LyricPronunciationEngine {
    public static func pronunciation(for text: String, mode: LyricPronunciationMode) -> String? {
        guard mode != .off else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hasKana = containsKana(trimmed)
        let hasHangul = containsHangul(trimmed)
        let hasCJK = containsCJK(trimmed)

        if hasKana {
            let romaji = transliterateJapanese(trimmed)
            return cleanedIfDifferent(romaji, original: trimmed)
        }
        if hasHangul {
            let romanized = transliterateLatin(trimmed, stripCombiningMarks: true)
            return cleanedIfDifferent(romanized, original: trimmed)
        }
        if mode == .allIncludingPinyin && hasCJK {
            let pinyin = transliterateLatin(trimmed, stripCombiningMarks: false)
            return cleanedIfDifferent(pinyin, original: trimmed)
        }
        return nil
    }

    private static func transliterateJapanese(_ input: String) -> String {
        let cfStr = input as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfStr))
        let locale = Locale(identifier: "ja_JP") as CFLocale
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfStr,
            range,
            kCFStringTokenizerUnitWord,
            locale
        ) else {
            return transliterateLatin(input, stripCombiningMarks: true)
        }

        var tokens: [String] = []
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while tokenType != CFStringTokenizerTokenType(rawValue: 0) {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if let attr = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) {
                let latin = (attr as! String).trimmingCharacters(in: .whitespacesAndNewlines)
                if !latin.isEmpty {
                    tokens.append(latin)
                }
            } else if tokenRange.location != kCFNotFound,
                      let sub = CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, tokenRange) as String? {
                let piece = sub.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    tokens.append(piece)
                }
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        let joined = tokens.joined(separator: " ")
        return joined.isEmpty ? transliterateLatin(input, stripCombiningMarks: true) : joined
    }

    private static func transliterateLatin(_ input: String, stripCombiningMarks: Bool) -> String {
        let mutable = NSMutableString(string: input) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        if stripCombiningMarks {
            CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        }
        return (mutable as String)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanedIfDifferent(_ candidate: String, original: String) -> String? {
        let cleaned = candidate
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.caseInsensitiveCompare(original) != .orderedSame else {
            return nil
        }
        return cleaned
    }

    private static func containsKana(_ s: String) -> Bool {
        s.unicodeScalars.contains { v in
            (0x3040...0x309F).contains(v.value) || (0x30A0...0x30FF).contains(v.value)
        }
    }

    private static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { v in
            (0xAC00...0xD7AF).contains(v.value) || (0x1100...0x11FF).contains(v.value)
        }
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }
}
