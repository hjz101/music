import Foundation

/// Parses Apple Music / AMLL TTML (Timed Text Markup Language) word-timed lyrics into `LyricDocument`.
public enum TTMLLyricParser: Sendable {
    /// Returns `true` when the raw string appears to be a TTML XML document.
    public static func looksLikeTTML(_ raw: String) -> Bool {
        let cleaned = raw
            .replacingOccurrences(of: "\u{feff}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.contains("<") else { return false }
        let lower = cleaned.lowercased()
        if lower.contains("http://www.w3.org/ns/ttml") || lower.contains("xmlns=\"http://www.w3.org/ns/ttml\"") {
            return true
        }
        if (lower.hasPrefix("<?xml") || lower.hasPrefix("<tt"))
            && (lower.contains("<tt ") || lower.contains("<tt>"))
            && lower.contains("<body") {
            return true
        }
        return false
    }

    /// Parses TTML timestamps (`HH:MM:SS.mmm`, `MM:SS.mmm`, `SS.mmm`, `12.34s`, `1234ms`, `1.5m`, `1h`).
    public static func parseTimestamp(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        if lower.hasSuffix("ms") {
            guard let val = Double(lower.dropLast(2)), val >= 0 else { return nil }
            return val / 1000.0
        }
        if lower.hasSuffix("s") {
            guard let val = Double(lower.dropLast(1)), val >= 0 else { return nil }
            return val
        }
        if lower.hasSuffix("m") {
            guard let val = Double(lower.dropLast(1)), val >= 0 else { return nil }
            return val * 60.0
        }
        if lower.hasSuffix("h") {
            guard let val = Double(lower.dropLast(1)), val >= 0 else { return nil }
            return val * 3600.0
        }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            guard let seconds = Double(parts[0]), seconds >= 0 else { return nil }
            return seconds
        case 2:
            guard let minutes = Double(parts[0]),
                  let seconds = Double(parts[1]),
                  minutes >= 0, seconds >= 0 else { return nil }
            return minutes * 60.0 + seconds
        case 3:
            guard let hours = Double(parts[0]),
                  let minutes = Double(parts[1]),
                  let seconds = Double(parts[2]),
                  hours >= 0, minutes >= 0, seconds >= 0 else { return nil }
            return hours * 3600.0 + minutes * 60.0 + seconds
        case 4:
            // HH:MM:SS:FF (default 30 fps fallback)
            guard let hours = Double(parts[0]),
                  let minutes = Double(parts[1]),
                  let seconds = Double(parts[2]),
                  let frames = Double(parts[3]),
                  hours >= 0, minutes >= 0, seconds >= 0, frames >= 0 else { return nil }
            return hours * 3600.0 + minutes * 60.0 + seconds + frames / 30.0
        default:
            return nil
        }
    }

    public static func parse(_ ttml: String, fallbackTranslation: String? = nil) -> LyricDocument {
        let sanitized = ttml
            .replacingOccurrences(of: "\u{feff}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = sanitized.data(using: .utf8), !data.isEmpty else {
            return LyricDocument(lines: [], offsetMilliseconds: 0, isSynced: false, rawLyric: ttml)
        }

        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()

        var builtLines = delegate.buildLines()

        // If external LRC translation was provided and TTML had no embedded translations, merge by nearest time.
        if let fallbackTranslation,
           !fallbackTranslation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !builtLines.contains(where: { $0.translation?.isEmpty == false }) {
            let fallbackDoc = LRCParser.parse(lyric: fallbackTranslation)
            let transLines = fallbackDoc.lines
            if !transLines.isEmpty {
                builtLines = builtLines.map { line in
                    let matched = nearestTranslation(for: line.time, in: transLines, tolerance: 0.25)
                    return LyricLine(
                        id: line.id,
                        time: line.time,
                        text: line.text,
                        translation: matched,
                        segments: line.segments,
                        alignment: line.alignment
                    )
                }
            }
        }

        let isSynced = !builtLines.isEmpty
        return LyricDocument(
            lines: builtLines,
            offsetMilliseconds: 0,
            isSynced: isSynced,
            rawLyric: ttml
        )
    }

    private static func nearestTranslation(
        for time: TimeInterval,
        in transLines: [LyricLine],
        tolerance: TimeInterval
    ) -> String? {
        var bestDiff = tolerance + 1
        var bestText: String?
        for item in transLines {
            let diff = abs(item.time - time)
            if diff <= tolerance && diff < bestDiff {
                bestDiff = diff
                bestText = item.text
            }
        }
        return bestText
    }
}

// MARK: - XMLParser Delegate

private final class ParserDelegate: NSObject, XMLParserDelegate {
    private struct TimedSpanDraft {
        let startTime: TimeInterval
        let endTime: TimeInterval
        var text: String
    }

    private struct TranslationEntry {
        let lang: String?
        var text: String
    }

    private struct BackgroundDraft {
        let startTime: TimeInterval?
        let endTime: TimeInterval?
        var directText: String = ""
        var spans: [TimedSpanDraft] = []
        var translations: [TranslationEntry] = []
    }

    private struct ParagraphDraft {
        let startTime: TimeInterval?
        let endTime: TimeInterval?
        let agentId: String?
        var directText: String = ""
        var spans: [TimedSpanDraft] = []
        var translations: [TranslationEntry] = []
        var backgrounds: [BackgroundDraft] = []
    }

    private enum SpanMode {
        case word(startTime: TimeInterval, endTime: TimeInterval, buffer: String)
        case background(BackgroundDraft)
        case translation(lang: String?, buffer: String, inBackground: Bool)
        case romanization
        case plain(buffer: String)
    }

    private var agentTypes: [String: String] = [:]
    private var paragraphs: [ParagraphDraft] = []
    private var currentParagraph: ParagraphDraft?
    private var spanStack: [SpanMode] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = localName(elementName)

        if local == "agent" {
            if let id = attributeValue("id", in: attributeDict)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !id.isEmpty {
                let type = attributeValue("type", in: attributeDict)?.lowercased() ?? "person"
                agentTypes[id] = type
            }
            return
        }

        if local == "p" {
            let begin = attributeValue("begin", in: attributeDict).flatMap(TTMLLyricParser.parseTimestamp)
            let end = resolveEndTime(begin: begin, attributes: attributeDict)
            let agent = attributeValue("agent", in: attributeDict)?.trimmingCharacters(in: .whitespacesAndNewlines)
            currentParagraph = ParagraphDraft(startTime: begin, endTime: end, agentId: agent)
            spanStack.removeAll(keepingCapacity: true)
            return
        }

        if local == "span", currentParagraph != nil {
            let role = attributeValue("role", in: attributeDict)?.lowercased()
            let lang = attributeValue("lang", in: attributeDict)
            let begin = attributeValue("begin", in: attributeDict).flatMap(TTMLLyricParser.parseTimestamp)
            let end = resolveEndTime(begin: begin, attributes: attributeDict)

            if role == "x-translation" {
                let inBg = isInsideBackground()
                spanStack.append(.translation(lang: lang, buffer: "", inBackground: inBg))
            } else if role == "x-roman" {
                spanStack.append(.romanization)
            } else if role == "x-bg" {
                spanStack.append(.background(BackgroundDraft(startTime: begin, endTime: end)))
            } else if let begin {
                let resolvedEnd = max(begin, end ?? begin)
                spanStack.append(.word(startTime: begin, endTime: resolvedEnd, buffer: ""))
            } else {
                spanStack.append(.plain(buffer: ""))
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentParagraph != nil, !string.isEmpty else { return }

        if var top = spanStack.popLast() {
            switch top {
            case .word(let start, let end, var buffer):
                buffer += string
                top = .word(startTime: start, endTime: end, buffer: buffer)
                spanStack.append(top)
            case .translation(let lang, var buffer, let inBg):
                buffer += string
                top = .translation(lang: lang, buffer: buffer, inBackground: inBg)
                spanStack.append(top)
            case .romanization:
                spanStack.append(.romanization)
            case .plain(var buffer):
                buffer += string
                spanStack.append(.plain(buffer: buffer))
            case .background(var bg):
                appendInterstitialText(string, toSpans: &bg.spans, directText: &bg.directText)
                spanStack.append(.background(bg))
            }
        } else if var p = currentParagraph {
            appendInterstitialText(string, toSpans: &p.spans, directText: &p.directText)
            currentParagraph = p
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = localName(elementName)

        if local == "span", currentParagraph != nil {
            guard let finished = spanStack.popLast() else { return }
            switch finished {
            case .word(let start, let end, let buffer):
                guard !buffer.isEmpty else { return }
                let draft = TimedSpanDraft(startTime: start, endTime: max(start, end), text: buffer)
                if let bgIndex = lastBackgroundIndex() {
                    if case .background(var bg) = spanStack[bgIndex] {
                        bg.spans.append(draft)
                        bg.directText += buffer
                        spanStack[bgIndex] = .background(bg)
                    }
                } else {
                    currentParagraph?.spans.append(draft)
                    currentParagraph?.directText += buffer
                }

            case .translation(let lang, let buffer, let inBg):
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let entry = TranslationEntry(lang: lang, text: trimmed)
                if inBg, let bgIndex = lastBackgroundIndex(),
                   case .background(var bg) = spanStack[bgIndex] {
                    bg.translations.append(entry)
                    spanStack[bgIndex] = .background(bg)
                } else {
                    currentParagraph?.translations.append(entry)
                }

            case .romanization:
                break

            case .plain(let buffer):
                guard !buffer.isEmpty else { return }
                if let bgIndex = lastBackgroundIndex(),
                   case .background(var bg) = spanStack[bgIndex] {
                    appendInterstitialText(buffer, toSpans: &bg.spans, directText: &bg.directText)
                    spanStack[bgIndex] = .background(bg)
                } else if var p = currentParagraph {
                    appendInterstitialText(buffer, toSpans: &p.spans, directText: &p.directText)
                    currentParagraph = p
                }

            case .background(let bg):
                currentParagraph?.backgrounds.append(bg)
            }
            return
        }

        if local == "p", let finishedParagraph = currentParagraph {
            paragraphs.append(finishedParagraph)
            currentParagraph = nil
            spanStack.removeAll(keepingCapacity: true)
        }
    }

    func buildLines() -> [LyricLine] {
        var soloAgents: [String] = []
        for p in paragraphs {
            guard let agent = p.agentId, !agent.isEmpty else { continue }
            if agentTypes[agent] != "group", !soloAgents.contains(agent) {
                soloAgents.append(agent)
            }
        }

        var rawLines: [(order: Int, line: LyricLine)] = []
        var orderCounter = 0

        for p in paragraphs {
            let alignment = resolveAlignment(agentId: p.agentId, soloAgents: soloAgents)
            let mainText = normalizeText(p.directText)
            let mainSegments = buildWordSegments(from: p.spans)
            let mainStart = p.startTime ?? mainSegments.first?.startTime

            if !mainText.isEmpty, let start = mainStart {
                let translation = pickPreferredTranslation(from: p.translations)
                rawLines.append((
                    order: orderCounter,
                    line: LyricLine(
                        id: 0,
                        time: max(0, start),
                        text: mainText,
                        translation: translation,
                        segments: mainSegments,
                        alignment: alignment
                    )
                ))
                orderCounter += 1
            }

            for bg in p.backgrounds {
                let bgRawText = normalizeText(bg.directText)
                guard !bgRawText.isEmpty else { continue }
                let bgSegments = buildWordSegments(from: bg.spans)
                let bgStart = bg.startTime
                    ?? bgSegments.first?.startTime
                    ?? (mainStart.map { $0 + 0.001 })
                    ?? 0
                let bgText = wrapParenthesesIfNeeded(bgRawText)
                let bgTranslation = pickPreferredTranslation(from: bg.translations)
                rawLines.append((
                    order: orderCounter,
                    line: LyricLine(
                        id: 0,
                        time: max(0, bgStart),
                        text: bgText,
                        translation: bgTranslation,
                        segments: bgSegments,
                        alignment: alignment
                    )
                ))
                orderCounter += 1
            }
        }

        let sorted = rawLines.sorted { lhs, rhs in
            if lhs.line.time != rhs.line.time {
                return lhs.line.time < rhs.line.time
            }
            return lhs.order < rhs.order
        }

        return sorted.enumerated().map { idx, item in
            LyricLine(
                id: idx,
                time: item.line.time,
                text: item.line.text,
                translation: item.line.translation,
                segments: item.line.segments,
                alignment: item.line.alignment
            )
        }
    }

    // MARK: - Helpers

    private func resolveAlignment(agentId: String?, soloAgents: [String]) -> LyricAlignment {
        guard let agentId, !agentId.isEmpty else { return .center }
        let lower = agentId.lowercased()
        if agentTypes[agentId] == "group" || lower == "v1000" || lower == "all" || lower == "both" {
            return .center
        }
        if lower == "v1" {
            return .leading
        }
        if lower == "v2" {
            return .trailing
        }
        if soloAgents.count >= 2 {
            return agentId == soloAgents[0] ? .leading : .trailing
        }
        return .center
    }

    private func appendInterstitialText(
        _ string: String,
        toSpans spans: inout [TimedSpanDraft],
        directText: inout String
    ) {
        let hasNewline = string.contains(where: \.isNewline)
        let isAllWhitespace = string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if isAllWhitespace {
            // Skip pure XML formatting indentation between spans, but preserve inline horizontal spaces (e.g. English word spacing).
            guard !hasNewline else { return }
            if !spans.isEmpty {
                spans[spans.count - 1].text += string
            }
            if !directText.isEmpty && !directText.hasSuffix(" ") {
                directText += " "
            }
        } else {
            // Non-whitespace text outside timed spans (e.g. plain <p> lyric or "(" / ")" around x-bg spans).
            let cleaned = string.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            directText += cleaned
        }
    }

    private func buildWordSegments(from drafts: [TimedSpanDraft]) -> [LyricWordSegment] {
        guard !drafts.isEmpty else { return [] }
        return drafts.enumerated().map { idx, item in
            var text = item.text
            if idx == drafts.count - 1 {
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return LyricWordSegment(startTime: max(0, item.startTime), endTime: max(0, item.endTime), text: text)
        }.filter { !$0.text.isEmpty }
    }

    private func pickPreferredTranslation(from entries: [TranslationEntry]) -> String? {
        guard !entries.isEmpty else { return nil }
        if let zh = entries.first(where: { ($0.lang?.lowercased().hasPrefix("zh")) == true }) {
            return zh.text
        }
        return entries.first?.text
    }

    private func wrapParenthesesIfNeeded(_ text: String) -> String {
        if (text.hasPrefix("(") && text.hasSuffix(")")) || (text.hasPrefix("（") && text.hasSuffix("）")) {
            return text
        }
        return "(\(text))"
    }

    private func normalizeText(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isInsideBackground() -> Bool {
        lastBackgroundIndex() != nil
    }

    private func lastBackgroundIndex() -> Int? {
        for idx in stride(from: spanStack.count - 1, through: 0, by: -1) {
            if case .background = spanStack[idx] {
                return idx
            }
        }
        return nil
    }

    private func resolveEndTime(begin: TimeInterval?, attributes: [String: String]) -> TimeInterval? {
        if let end = attributeValue("end", in: attributes).flatMap(TTMLLyricParser.parseTimestamp) {
            return end
        }
        if let begin,
           let dur = attributeValue("dur", in: attributes).flatMap(TTMLLyricParser.parseTimestamp) {
            return begin + dur
        }
        return nil
    }

    private func localName(_ element: String) -> String {
        if let colon = element.lastIndex(of: ":") {
            return String(element[element.index(after: colon)...]).lowercased()
        }
        return element.lowercased()
    }

    private func attributeValue(_ localKey: String, in dict: [String: String]) -> String? {
        if let exact = dict[localKey] {
            return exact
        }
        let target = localKey.lowercased()
        for (key, value) in dict {
            let suffix = key.split(separator: ":").last.map { String($0).lowercased() } ?? key.lowercased()
            if suffix == target {
                return value
            }
        }
        return nil
    }
}
