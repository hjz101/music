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
    private static let jaLocale = Locale(identifier: "ja_JP")
    private static let whitespaceCollapseRegex = try! NSRegularExpression(pattern: "\\s+", options: [])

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
        let totalLength = CFStringGetLength(cfStr)
        let range = CFRange(location: 0, length: totalLength)
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfStr,
            range,
            kCFStringTokenizerUnitWord,
            jaLocale as CFLocale
        ) else {
            return transliterateLatin(input, stripCombiningMarks: true)
        }

        var output = ""
        output.reserveCapacity(input.count * 2)
        var cursor = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while tokenType != CFStringTokenizerTokenType(rawValue: 0) {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if tokenRange.location != kCFNotFound {
                // Preserve skipped delimiters / punctuation between word tokens.
                if tokenRange.location > cursor {
                    let gap = CFRange(location: cursor, length: tokenRange.location - cursor)
                    if let gapStr = CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, gap) as String? {
                        output += gapStr
                    }
                }
                let rawWord = (CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, tokenRange) as String?) ?? ""
                let piece: String
                if (containsKana(rawWord) || containsCJK(rawWord)),
                   let attr = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
                   !attr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    piece = attr.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    piece = rawWord
                }
                if !output.isEmpty,
                   let last = output.last, !last.isWhitespace, !isOpeningPunctuation(last),
                   let first = piece.first, !first.isWhitespace, !isClosingPunctuation(first) {
                    output.append(" ")
                }
                output += piece
                cursor = tokenRange.location + tokenRange.length
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if cursor < totalLength {
            let tail = CFRange(location: cursor, length: totalLength - cursor)
            if let tailStr = CFStringCreateWithSubstring(kCFAllocatorDefault, cfStr, tail) as String? {
                output += tailStr
            }
        }

        let collapsed = collapseWhitespace(output)
        return collapsed.isEmpty ? transliterateLatin(input, stripCombiningMarks: true) : collapsed
    }

    private static func transliterateLatin(_ input: String, stripCombiningMarks: Bool) -> String {
        let mutable = NSMutableString(string: input) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        if stripCombiningMarks {
            CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        }
        return collapseWhitespace(mutable as String)
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        let ns = raw as NSString
        return whitespaceCollapseRegex
            .stringByReplacingMatches(in: raw, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanedIfDifferent(_ candidate: String, original: String) -> String? {
        let cleaned = collapseWhitespace(candidate)
        guard !cleaned.isEmpty, cleaned.caseInsensitiveCompare(original) != .orderedSame else {
            return nil
        }
        return cleaned
    }

    private static func isOpeningPunctuation(_ c: Character) -> Bool {
        "([（「『【\"'".contains(c)
    }

    private static func isClosingPunctuation(_ c: Character) -> Bool {
        ")]）」』】,.!?;:、。！？'".contains(c)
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
