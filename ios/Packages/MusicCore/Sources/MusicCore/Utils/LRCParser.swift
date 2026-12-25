import Foundation

public struct LyricWordSegment: Equatable, Hashable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String

    public init(startTime: TimeInterval, endTime: TimeInterval, text: String) {
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.text = text
    }

    /// Returns 0...1 linear karaoke fill progress at `time`.
    public func progress(at time: TimeInterval) -> Double {
        if time <= startTime { return 0 }
        let span = endTime - startTime
        if span <= 0.001 || time >= endTime { return 1 }
        return max(0, min(1, (time - startTime) / span))
    }

    /// Non-linear reveal curve: C2 smoothstep for short syllables, and a 3-phase curve
    /// (fast 0.28s attack -> continuous sustain drift -> 0.16s release) for long tones (> 0.75s).
    public func revealProgress(at time: TimeInterval) -> Double {
        let elapsed = time - startTime
        let duration = endTime - startTime
        if elapsed <= 0 { return 0 }
        if duration <= 0.001 || elapsed >= duration { return 1 }

        if duration <= 0.75 {
            let t = max(0, min(1, elapsed / duration))
            return t * t * t * (t * (t * 6 - 15) + 10)
        }

        let attackDur = min(0.28, duration * 0.35)
        let releaseDur = min(0.16, duration * 0.20)
        let sustainDur = max(0.001, duration - attackDur - releaseDur)

        if elapsed < attackDur {
            let t = elapsed / attackDur
            let eased = 1 - pow(1 - t, 3)
            return eased * 0.70
        } else if elapsed < attackDur + sustainDur {
            let t = (elapsed - attackDur) / sustainDur
            return 0.70 + t * 0.24
        } else {
            let t = min(1, (elapsed - attackDur - sustainDur) / max(0.001, releaseDur))
            let eased = t * t * (3 - 2 * t)
            return 0.94 + eased * 0.06
        }
    }

    /// Bell-shaped glow intensity (0...1) emphasizing sustained long-tone peaks.
    public func peakGlowIntensity(at time: TimeInterval) -> Double {
        let duration = endTime - startTime
        guard duration > 0.75 else { return 0 }
        let elapsed = time - startTime
        guard elapsed > 0 && elapsed < duration else { return 0 }
        let norm = elapsed / duration
        return sin(norm * .pi)
    }
}

public enum LyricAlignment: String, Equatable, Hashable, Codable, Sendable {
    case center
    case leading
    case trailing
}

public struct LyricLine: Equatable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let time: TimeInterval
    public let text: String
    public let translation: String?
    public let segments: [LyricWordSegment]
    public let alignment: LyricAlignment

    public init(
        id: Int,
        time: TimeInterval,
        text: String,
        translation: String? = nil,
        segments: [LyricWordSegment] = [],
        alignment: LyricAlignment = .center
    ) {
        self.id = id
        self.time = time
        self.text = text
        self.translation = translation
        self.segments = segments
        self.alignment = alignment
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

    public let hasTranslation: Bool
    /// Display lines omit credits and metadata. Keep the source for editing and export.
    public let rawLyric: String?

    public var hasWordTiming: Bool {
        lines.contains { !$0.segments.isEmpty }
    }

    public init(lines: [LyricLine], offsetMilliseconds: Int = 0, isSynced: Bool = true, rawLyric: String? = nil) {
        self.rawLyric = rawLyric
        self.lines = lines
        self.offsetMilliseconds = offsetMilliseconds
        self.isSynced = isSynced
        self.hasTranslation = lines.contains { $0.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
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
    private static let yrcLineRegex = try! NSRegularExpression(
        pattern: #"^\[(\d+),(\d+)\](.+)$"#,
        options: []
    )
    private static let yrcWordRegex = try! NSRegularExpression(
        pattern: #"\((\d+),(\d+)(?:,\d+)?\)(.*?)(?=\(\d+,\d+(?:,\d+)?\)|$)"#,
        options: []
    )
    private static let offsetRegex = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#,
        options: [.caseInsensitive]
    )

    public static func parse(lyric: String, translation: String? = nil) -> LyricDocument {
        if TTMLLyricParser.looksLikeTTML(lyric) {
            return TTMLLyricParser.parse(lyric, fallbackTranslation: translation)
        }

        let mainParsed = parseRaw(lyric)
        let transParsed = translation.map { parseRaw($0) }
        let mainOffsetSeconds = TimeInterval(mainParsed.offsetMs) / 1000.0
        // If translation declares its own [offset:], use it; otherwise inherit main's timeline offset.
        let effectiveTransOffsetSeconds: TimeInterval
        if let transParsed, transParsed.hasExplicitOffset {
            effectiveTransOffsetSeconds = TimeInterval(transParsed.offsetMs) / 1000.0
        } else {
            effectiveTransOffsetSeconds = mainOffsetSeconds
        }

        let sortedMain = mainParsed.entries.enumerated().sorted { lhs, rhs in
            if lhs.element.rawTime != rhs.element.rawTime {
                return lhs.element.rawTime < rhs.element.rawTime
            }
            return lhs.offset < rhs.offset
        }.map(\.element)

        let sortedTrans: [RawEntry] = (transParsed?.entries ?? []).map { entry in
            RawEntry(
                rawTime: max(0, entry.rawTime - effectiveTransOffsetSeconds),
                text: entry.text,
                segments: entry.segments
            )
        }.sorted { $0.rawTime < $1.rawTime }
        let offsetSeconds = mainOffsetSeconds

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
                            translation: sortedMain[idx + 1].text,
                            segments: shiftSegments(entry.segments, offsetSeconds: offsetSeconds)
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
                                translation: nil,
                                segments: shiftSegments(item.segments, offsetSeconds: offsetSeconds)
                            )
                        )
                    }
                    idx = groupEnd
                }
            }
        } else {
            let hasAnyYRC = sortedMain.contains { !$0.segments.isEmpty }
            let pairTolerance: TimeInterval = hasAnyYRC ? 0.25 : 0.05
            for index in sortedMain.indices {
                let entry = sortedMain[index]
                let adjustedTime = max(0, entry.rawTime - offsetSeconds)
                let matchedTranslation = findNearestTranslation(for: adjustedTime, in: sortedTrans, tolerance: pairTolerance)
                resultLines.append(
                    LyricLine(
                        id: index,
                        time: adjustedTime,
                        text: entry.text,
                        translation: matchedTranslation,
                        segments: shiftSegments(entry.segments, offsetSeconds: offsetSeconds)
                    )
                )
            }
        }

        if resultLines.isEmpty {
            let plainLines = applyDuetAlignment(stripNonSungCreditLines(parsePlainTextLines(lyric)))
            if !plainLines.isEmpty {
                return LyricDocument(lines: plainLines, offsetMilliseconds: mainParsed.offsetMs, isSynced: false, rawLyric: lyric)
            }
        }

        let cleanedLines = applyDuetAlignment(stripNonSungCreditLines(resultLines))
        return LyricDocument(lines: cleanedLines, offsetMilliseconds: mainParsed.offsetMs, isSynced: true, rawLyric: lyric)
    }

    private static let creditLineRegex = try! NSRegularExpression(
        pattern: #"^(?:作词|作詞|作曲|编曲|編曲|制作人|製作人|监制|監製|出品|发行|發行|混音|母带|母帶|录音|錄音|吉他|贝斯|貝斯|鼓|弦乐|弦樂|和声|和聲|和音|合音|企划|企劃|统筹|統籌|版权声明|版權聲明|词|詞|曲|OP|SP|Lyricist|Composer|Arranger|Producer|Mixing|Mastering)\s*[:：]"#,
        options: [.caseInsensitive]
    )

    private static let duetRoleRegex = try! NSRegularExpression(
        pattern: #"^([\p{Han}A-Za-z0-9]{1,6})\s*[:：]\s*(.+)$"#,
        options: []
    )

    private static let chorusRoles: Set<String> = ["合", "合唱", "齐", "齊", "齐唱", "齊唱", "all", "both", "chorus"]

    /// Preserve rows hidden by playback. Never reinsert a deleted sung row (including plain text).
    static func nonDisplayRows(in document: LyricDocument) -> [String] {
        guard let raw = document.rawLyric else { return [] }
        let visible = Set(document.lines.map(\.text))
        return raw.components(separatedBy: .newlines).filter { row in
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return false }
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if metadataTagRegex.firstMatch(in: trimmed, range: range) != nil { return true }
            let parsed = parseRaw(trimmed).entries.first
            if document.isSynced && parsed == nil { return true }
            if !document.isSynced && parsePlainTextLines(trimmed).isEmpty { return true }
            let text = parsed?.text ?? trimmed
            return !visible.contains(text) && creditLineRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
    }

    private static func stripNonSungCreditLines(_ lines: [LyricLine]) -> [LyricLine] {
        guard lines.count > 1 else { return lines }
        var filtered: [LyricLine] = []
        filtered.reserveCapacity(lines.count)
        for line in lines {
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            let range = NSRange(location: 0, length: ns.length)
            if creditLineRegex.firstMatch(in: trimmed, options: [], range: range) != nil {
                continue
            }
            filtered.append(line)
        }
        guard !filtered.isEmpty else { return lines }
        return filtered.enumerated().map { idx, line in
            LyricLine(
                id: idx,
                time: line.time,
                text: line.text,
                translation: line.translation,
                segments: line.segments,
                alignment: line.alignment
            )
        }
    }

    private static func applyDuetAlignment(_ lines: [LyricLine]) -> [LyricLine] {
        var soloRoleOrder: [String] = []
        var lineRoles: [Int: String] = [:]

        for (idx, line) in lines.enumerated() {
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let ns = trimmed as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let match = duetRoleRegex.firstMatch(in: trimmed, options: [], range: range),
                  match.numberOfRanges >= 3 else {
                continue
            }
            let role = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = role.lowercased()
            lineRoles[idx] = normalized
            if !chorusRoles.contains(normalized) && !soloRoleOrder.contains(normalized) {
                soloRoleOrder.append(normalized)
            }
        }

        // Only enable duet split alignment when 2-3 distinct solo roles are detected
        guard soloRoleOrder.count >= 2 && soloRoleOrder.count <= 3 else { return lines }
        let primaryRole = soloRoleOrder[0]
        var activeAlignment: LyricAlignment = .center

        return lines.enumerated().map { idx, line in
            if let role = lineRoles[idx] {
                if chorusRoles.contains(role) {
                    activeAlignment = .center
                } else if role == primaryRole {
                    activeAlignment = .leading
                } else {
                    activeAlignment = .trailing
                }
            }
            return LyricLine(
                id: idx,
                time: line.time,
                text: line.text,
                translation: line.translation,
                segments: line.segments,
                alignment: activeAlignment
            )
        }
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
            // Skip NetEase YRC JSON metadata header lines like {"t":0,"c":[{"tx":"作词: "}...]}
            if isYRCJSONMetadataLine(trimmed) {
                continue
            }
            result.append(LyricLine(id: result.count, time: 0, text: trimmed, translation: nil))
        }
        return result
    }

    private struct RawEntry {
        let rawTime: TimeInterval
        let text: String
        let segments: [LyricWordSegment]
    }

    private static func shiftSegments(_ segments: [LyricWordSegment], offsetSeconds: TimeInterval) -> [LyricWordSegment] {
        guard offsetSeconds != 0 else { return segments }
        return segments.map { seg in
            LyricWordSegment(
                startTime: max(0, seg.startTime - offsetSeconds),
                endTime: max(0, seg.endTime - offsetSeconds),
                text: seg.text
            )
        }
    }

    private static func isYRCJSONMetadataLine(_ raw: String) -> Bool {
        let trimmed = raw
            .replacingOccurrences(of: "\u{feff}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { return false }
        if trimmed.contains("\"c\":") || trimmed.contains("\"c\" :") {
            return true
        }
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return obj["c"] is [Any] && obj["t"] != nil
    }

    private static func parseYRC(line: String) -> RawEntry? {
        let trimmed = line
            .replacingOccurrences(of: "\u{feff}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isYRCJSONMetadataLine(trimmed) else { return nil }
        let nsLine = trimmed as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)
        guard let lineMatch = yrcLineRegex.firstMatch(in: trimmed, options: [], range: fullRange),
              lineMatch.numberOfRanges >= 4,
              let lineStartMs = Double(nsLine.substring(with: lineMatch.range(at: 1))),
              let lineDurMs = Double(nsLine.substring(with: lineMatch.range(at: 2))) else {
            return nil
        }
        let body = nsLine.substring(with: lineMatch.range(at: 3))
        let nsBody = body as NSString
        let wordMatches = yrcWordRegex.matches(in: body, options: [], range: NSRange(location: 0, length: nsBody.length))
        guard !wordMatches.isEmpty else {
            let plainBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plainBody.isEmpty else { return nil }
            return RawEntry(rawTime: lineStartMs / 1000.0, text: plainBody, segments: [])
        }

        var segments: [LyricWordSegment] = []
        var fullText = ""
        for wm in wordMatches {
            guard wm.numberOfRanges >= 4,
                  let wStartMs = Double(nsBody.substring(with: wm.range(at: 1))),
                  let wDurMs = Double(nsBody.substring(with: wm.range(at: 2))) else {
                continue
            }
            let wordText = nsBody.substring(with: wm.range(at: 3))
            guard !wordText.isEmpty else { continue }
            let start = wStartMs / 1000.0
            let end = (wStartMs + max(0, wDurMs)) / 1000.0
            segments.append(LyricWordSegment(startTime: start, endTime: end, text: wordText))
            fullText += wordText
        }
        let cleanText = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return nil }
        let lineStart = lineStartMs / 1000.0
        _ = lineDurMs
        return RawEntry(rawTime: lineStart, text: cleanText, segments: segments)
    }

    private static func parseEnhancedSegments(in withoutLineTags: String, lineStart: TimeInterval) -> [LyricWordSegment] {
        let ns = withoutLineTags as NSString
        let matches = inlineWordTimestampRegex.matches(in: withoutLineTags, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var rawPairs: [(time: TimeInterval, text: String, explicitEnd: TimeInterval?)] = []
        let firstLoc = matches[0].range.location
        if firstLoc > 0 {
            let prefix = ns.substring(with: NSRange(location: 0, length: firstLoc))
            if !prefix.isEmpty {
                rawPairs.append((lineStart, prefix, nil))
            }
        }

        for idx in matches.indices {
            let m = matches[idx]
            guard let t = parseTimestampMatch(m, in: ns) else { continue }
            let textStart = m.range.location + m.range.length
            let textEnd = (idx + 1 < matches.count) ? matches[idx + 1].range.location : ns.length
            guard textEnd >= textStart else { continue }
            let chunk = ns.substring(with: NSRange(location: textStart, length: textEnd - textStart))
            if !chunk.isEmpty {
                rawPairs.append((t, chunk, nil))
            } else if !rawPairs.isEmpty {
                // Closing inline word timestamp (e.g. `<00:10.50>world<00:11.20>`) bounds the previous segment.
                rawPairs[rawPairs.count - 1].explicitEnd = max(rawPairs[rawPairs.count - 1].time, t)
            }
        }
        guard !rawPairs.isEmpty else { return [] }

        var result: [LyricWordSegment] = []
        result.reserveCapacity(rawPairs.count)
        for idx in rawPairs.indices {
            let cur = rawPairs[idx]
            let endTime: TimeInterval
            if let explicit = cur.explicitEnd {
                endTime = explicit
            } else if idx + 1 < rawPairs.count {
                endTime = max(cur.time, rawPairs[idx + 1].time)
            } else {
                // Estimate trailing syllable duration (~0.45s) when no closing inline tag is given.
                endTime = cur.time + 0.45
            }
            result.append(LyricWordSegment(startTime: cur.time, endTime: endTime, text: cur.text))
        }
        return result
    }

    private static func parseTimestampMatch(_ match: NSTextCheckingResult, in nsLine: NSString) -> TimeInterval? {
        let minStr = nsLine.substring(with: match.range(at: 1))
        let secStr = nsLine.substring(with: match.range(at: 2))
        guard let minutes = Double(minStr), let seconds = Double(secStr) else { return nil }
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
        return minutes * 60.0 + seconds + fraction
    }

    private static func parseRaw(_ input: String) -> (entries: [RawEntry], offsetMs: Int, hasExplicitOffset: Bool) {
        var entries: [RawEntry] = []
        var offsetMs = 0
        var hasExplicitOffset = false

        let lines = input.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.replacingOccurrences(of: "\u{feff}", with: "")
            if isYRCJSONMetadataLine(line) {
                continue
            }
            if let yrcEntry = parseYRC(line: line) {
                entries.append(yrcEntry)
                continue
            }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let offsetMatch = offsetRegex.firstMatch(in: line, options: [], range: fullRange),
               offsetMatch.numberOfRanges >= 2 {
                let valueStr = nsLine.substring(with: offsetMatch.range(at: 1))
                if let parsed = Int(valueStr) {
                    offsetMs = parsed
                    hasExplicitOffset = true
                }
            }

            let matches = timestampRegex.matches(in: line, options: [], range: fullRange)
            guard !matches.isEmpty else { continue }

            var times: [TimeInterval] = []
            for match in matches {
                if let parsed = parseTimestampMatch(match, in: nsLine) {
                    times.append(parsed)
                }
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
                let segments = times.count == 1
                    ? parseEnhancedSegments(in: withoutLineTags, lineStart: time)
                    : []
                entries.append(RawEntry(rawTime: time, text: text, segments: segments))
            }
        }

        return (entries, offsetMs, hasExplicitOffset)
    }

    private static func findNearestTranslation(for rawTime: TimeInterval, in sorted: [RawEntry], tolerance: TimeInterval = 0.05) -> String? {
        guard !sorted.isEmpty else { return nil }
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

    /// Generates proportional fallback word-by-word karaoke segments for standard line-level LRC lines
    /// that lack explicit YRC/QRC/enhanced word timestamps.
    public static func buildKaraokeSegments(
        for line: LyricLine,
        nextLineTime: TimeInterval?
    ) -> [LyricWordSegment] {
        if !line.segments.isEmpty {
            return line.segments
        }
        let text = line.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        let tokens = tokenizeForKaraoke(text)
        guard !tokens.isEmpty else { return [] }

        let totalWeight = tokens.reduce(0.0) { $0 + $1.weight }
        guard totalWeight > 0 else { return [] }

        let estimatedVocalDuration = min(8.0, max(1.2, totalWeight))
        let totalDuration: TimeInterval
        if let nextLineTime, nextLineTime > line.time {
            let available = max(0.35, nextLineTime - line.time)
            totalDuration = min(available, estimatedVocalDuration)
        } else {
            totalDuration = estimatedVocalDuration
        }

        var segments: [LyricWordSegment] = []
        segments.reserveCapacity(tokens.count)
        var cursor = line.time
        for (idx, token) in tokens.enumerated() {
            let isLast = idx == tokens.count - 1
            let span = totalDuration * (token.weight / totalWeight)
            let endTime = isLast ? (line.time + totalDuration) : (cursor + span)
            segments.append(LyricWordSegment(startTime: cursor, endTime: max(cursor, endTime), text: token.text))
            cursor = endTime
        }
        return segments
    }

    private struct KaraokeToken {
        let text: String
        let weight: Double
    }

    private static func tokenizeForKaraoke(_ text: String) -> [KaraokeToken] {
        var tokens: [KaraokeToken] = []
        var latinBuffer = ""

        func flushLatinBuffer() {
            guard !latinBuffer.isEmpty else { return }
            let charCount = latinBuffer.trimmingCharacters(in: .whitespaces).count
            let weight = min(0.55, max(0.20, 0.16 + Double(charCount) * 0.045))
            tokens.append(KaraokeToken(text: latinBuffer, weight: weight))
            latinBuffer = ""
        }

        for ch in text {
            if isCJKOrKanaOrHangul(ch) {
                flushLatinBuffer()
                tokens.append(KaraokeToken(text: String(ch), weight: 0.28))
            } else if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "'" || ch == "-") {
                latinBuffer.append(ch)
            } else if ch.isWhitespace {
                if !latinBuffer.isEmpty {
                    latinBuffer.append(ch)
                    flushLatinBuffer()
                } else if !tokens.isEmpty {
                    let last = tokens.removeLast()
                    tokens.append(KaraokeToken(text: last.text + String(ch), weight: last.weight))
                } else {
                    tokens.append(KaraokeToken(text: String(ch), weight: 0.08))
                }
            } else {
                // Attach punctuation directly to the preceding token so it doesn't stall the highlight.
                if !latinBuffer.isEmpty {
                    latinBuffer.append(ch)
                    flushLatinBuffer()
                } else if !tokens.isEmpty {
                    let last = tokens.removeLast()
                    tokens.append(KaraokeToken(text: last.text + String(ch), weight: last.weight + 0.04))
                } else {
                    tokens.append(KaraokeToken(text: String(ch), weight: 0.12))
                }
            }
        }
        flushLatinBuffer()
        return tokens
    }

    private static func isCJKOrKanaOrHangul(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
        }
    }
}
