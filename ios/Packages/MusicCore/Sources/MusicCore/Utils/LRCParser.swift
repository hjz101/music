import Foundation

public struct LyricLine: Equatable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let time: TimeInterval
    public let text: String
    public let translation: String?

    public init(id: Int, time: TimeInterval, text: String, translation: String? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.translation = translation
    }
}

public enum LyricDisplayMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case bilingual
    case originalOnly
    case translationOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bilingual: return "双语"
        case .originalOnly: return "原文"
        case .translationOnly: return "仅译"
        }
    }

    public var next: LyricDisplayMode {
        switch self {
        case .bilingual: return .originalOnly
        case .originalOnly: return .translationOnly
        case .translationOnly: return .bilingual
        }
    }

    public func formattedLines(for line: LyricLine) -> (primary: String, secondary: String?) {
        let trimmedTrans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validTrans = (trimmedTrans?.isEmpty == false) ? trimmedTrans : nil
        switch self {
        case .bilingual:
            return (line.text, validTrans)
        case .originalOnly:
            return (line.text, nil)
        case .translationOnly:
            if let validTrans {
                return (validTrans, nil)
            }
            return (line.text, nil)
        }
    }
}

public struct LyricDocument: Equatable, Sendable {
    public let lines: [LyricLine]
    public let offsetMilliseconds: Int
    public let isSynced: Bool

    public var hasTranslation: Bool {
        lines.contains { ($0.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }
    }

    public init(lines: [LyricLine], offsetMilliseconds: Int = 0, isSynced: Bool = true) {
        self.lines = lines
        self.offsetMilliseconds = offsetMilliseconds
        self.isSynced = isSynced
    }

    public func activeLineIndex(at time: TimeInterval, extraOffsetSeconds: TimeInterval = 0) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        let effectiveTime = time + extraOffsetSeconds
        if effectiveTime < lines[0].time {
            return nil
        }
        var low = 0
        var high = lines.count - 1
        var answer = 0
        while low <= high {
            let mid = low + (high - low) / 2
            if lines[mid].time <= effectiveTime {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }
}

public enum LRCParser {
    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#,
        options: []
    )
    private static let inlineWordTimestampRegex = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#,
        options: []
    )
    private static let offsetRegex = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#,
        options: [.caseInsensitive]
    )

    public static func parse(lyric: String, translation: String? = nil) -> LyricDocument {
        let mainParsed = parseRaw(lyric)
        let transEntries = translation.map { parseRaw($0).entries } ?? []
        let offsetSeconds = TimeInterval(mainParsed.offsetMs) / 1000.0

        let sortedMain = mainParsed.entries.enumerated().sorted { lhs, rhs in
            if lhs.element.rawTime != rhs.element.rawTime {
                return lhs.element.rawTime < rhs.element.rawTime
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let sortedTrans = transEntries.sorted { $0.rawTime < $1.rawTime }

        var resultLines: [LyricLine] = []
        resultLines.reserveCapacity(sortedMain.count)

        if sortedTrans.isEmpty {
            // Require document-level bilingual evidence before auto-merging inline dual-timestamp pairs
            // so 2-line [00:00] monolingual credit blocks or single duet overlaps aren't misclassified as translations.
            let shouldAutoMerge = hasInlineBilingualEvidence(in: sortedMain)
            var idx = 0
            while idx < sortedMain.count {
                let entry = sortedMain[idx]
                var groupEnd = idx + 1
                while groupEnd < sortedMain.count && abs(sortedMain[groupEnd].rawTime - entry.rawTime) <= 0.02 {
                    groupEnd += 1
                }
                let groupCount = groupEnd - idx
                let adjustedTime = max(0, entry.rawTime - offsetSeconds)
                if shouldAutoMerge,
                   groupCount == 2,
                   entry.rawTime > 0.05 || hasScriptDivergence(entry.text, sortedMain[idx + 1].text),
                   sortedMain[idx + 1].text != entry.text {
                    resultLines.append(
                        LyricLine(
                            id: resultLines.count,
                            time: adjustedTime,
                            text: entry.text,
                            translation: sortedMain[idx + 1].text
                        )
                    )
                    idx += 2
                } else {
                    for g in idx..<groupEnd {
                        let item = sortedMain[g]
                        resultLines.append(
                            LyricLine(
                                id: resultLines.count,
                                time: max(0, item.rawTime - offsetSeconds),
                                text: item.text,
                                translation: nil
                            )
                        )
                    }
                    idx = groupEnd
                }
            }
        } else {
            for index in sortedMain.indices {
                let entry = sortedMain[index]
                let matchedTranslation = findNearestTranslation(for: entry.rawTime, in: sortedTrans)
                let adjustedTime = max(0, entry.rawTime - offsetSeconds)
                resultLines.append(
                    LyricLine(
                        id: index,
                        time: adjustedTime,
                        text: entry.text,
                        translation: matchedTranslation
                    )
                )
            }
        }

        if resultLines.isEmpty {
            let plainLines = parsePlainTextLines(lyric)
            if !plainLines.isEmpty {
                return LyricDocument(lines: plainLines, offsetMilliseconds: mainParsed.offsetMs, isSynced: false)
            }
        }

        return LyricDocument(lines: resultLines, offsetMilliseconds: mainParsed.offsetMs, isSynced: true)
    }

    private static func hasInlineBilingualEvidence(in sortedMain: [RawEntry]) -> Bool {
        var bodyDualPairs = 0
        var divergentPairs = 0
        var idx = 0
        while idx < sortedMain.count {
            let entry = sortedMain[idx]
            var groupEnd = idx + 1
            while groupEnd < sortedMain.count && abs(sortedMain[groupEnd].rawTime - entry.rawTime) <= 0.02 {
                groupEnd += 1
            }
            if groupEnd - idx == 2 && sortedMain[idx + 1].text != entry.text {
                if entry.rawTime > 0.05 {
                    bodyDualPairs += 1
                }
                if hasScriptDivergence(entry.text, sortedMain[idx + 1].text) {
                    divergentPairs += 1
                }
            }
            idx = groupEnd
        }
        return bodyDualPairs >= 2 || divergentPairs >= 1
    }

    private static func hasScriptDivergence(_ lhs: String, _ rhs: String) -> Bool {
        let lhsHasCJK = containsCJK(lhs)
        let rhsHasCJK = containsCJK(rhs)
        let lhsHasLatinOrKanaOrHangul = containsNonCJKScript(lhs)
        let rhsHasLatinOrKanaOrHangul = containsNonCJKScript(rhs)
        return (lhsHasLatinOrKanaOrHangul && !lhsHasCJK && rhsHasCJK)
            || (rhsHasLatinOrKanaOrHangul && !rhsHasCJK && lhsHasCJK)
    }

    private static func containsCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func containsNonCJKScript(_ s: String) -> Bool {
        s.unicodeScalars.contains { v in
            let x = v.value
            return (0x0041...0x005A).contains(x)
                || (0x0061...0x007A).contains(x)
                || (0x3040...0x30FF).contains(x) // Hiragana & Katakana
                || (0xAC00...0xD7AF).contains(x) // Hangul
        }
    }

    private static let metadataTagRegex = try! NSRegularExpression(
        pattern: #"^\[[a-zA-Z]+:.*\]$"#,
        options: []
    )

    private static func parsePlainTextLines(_ input: String) -> [LyricLine] {
        var result: [LyricLine] = []
        for rawLine in input.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let ns = trimmed as NSString
            let range = NSRange(location: 0, length: ns.length)
            if metadataTagRegex.firstMatch(in: trimmed, options: [], range: range) != nil {
                continue
            }
            result.append(LyricLine(id: result.count, time: 0, text: trimmed, translation: nil))
        }
        return result
    }

    private struct RawEntry {
        let rawTime: TimeInterval
        let text: String
    }

    private static func parseRaw(_ input: String) -> (entries: [RawEntry], offsetMs: Int) {
        var entries: [RawEntry] = []
        var offsetMs = 0

        let lines = input.components(separatedBy: .newlines)
        for line in lines {
            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let offsetMatch = offsetRegex.firstMatch(in: line, options: [], range: fullRange),
               offsetMatch.numberOfRanges >= 2 {
                let valueStr = nsLine.substring(with: offsetMatch.range(at: 1))
                if let parsed = Int(valueStr) {
                    offsetMs = parsed
                }
            }

            let matches = timestampRegex.matches(in: line, options: [], range: fullRange)
            guard !matches.isEmpty else { continue }

            var times: [TimeInterval] = []
            for match in matches {
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                guard let minutes = Double(minStr), let seconds = Double(secStr) else { continue }
                var fraction: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    if let fracVal = Double(fracStr) {
                        switch fracStr.count {
                        case 1: fraction = fracVal / 10.0
                        case 2: fraction = fracVal / 100.0
                        default: fraction = fracVal / 1000.0
                        }
                    }
                }
                times.append(minutes * 60.0 + seconds + fraction)
            }

            let withoutLineTags = timestampRegex
                .stringByReplacingMatches(in: line, options: [], range: fullRange, withTemplate: "")
            let nsWithoutLineTags = withoutLineTags as NSString
            let text = inlineWordTimestampRegex
                .stringByReplacingMatches(
                    in: withoutLineTags,
                    options: [],
                    range: NSRange(location: 0, length: nsWithoutLineTags.length),
                    withTemplate: ""
                )
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else { continue }
            for time in times {
                entries.append(RawEntry(rawTime: time, text: text))
            }
        }

        return (entries, offsetMs)
    }

    private static func findNearestTranslation(for rawTime: TimeInterval, in sorted: [RawEntry]) -> String? {
        guard !sorted.isEmpty else { return nil }
        let tolerance: TimeInterval = 0.05
        var bestDiff = tolerance + 1
        var bestText: String?

        var low = 0
        var high = sorted.count - 1
        while low <= high {
            let mid = low + (high - low) / 2
            let diff = abs(sorted[mid].rawTime - rawTime)
            if diff <= tolerance && diff < bestDiff {
                bestDiff = diff
                bestText = sorted[mid].text
            }
            if sorted[mid].rawTime < rawTime {
                low = mid + 1
            } else if sorted[mid].rawTime > rawTime {
                high = mid - 1
            } else {
                break
            }
        }

        // Check immediate neighbors around binary search landing index
        for idx in max(0, low - 1)...min(sorted.count - 1, low + 1) {
            let diff = abs(sorted[idx].rawTime - rawTime)
            if diff <= tolerance && diff < bestDiff {
                bestDiff = diff
                bestText = sorted[idx].text
            }
        }
        return bestText
    }
}
