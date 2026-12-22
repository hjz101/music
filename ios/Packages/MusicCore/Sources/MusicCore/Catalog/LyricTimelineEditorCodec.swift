import Foundation

public struct EditableLyricLine: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var time: TimeInterval
    public var text: String
    public var translation: String?
    public var alignment: LyricAlignment
    fileprivate var sourceIndex: Int?

    public init(
        id: UUID = UUID(),
        time: TimeInterval,
        text: String,
        translation: String? = nil,
        alignment: LyricAlignment = .center
    ) {
        self.id = id
        self.time = Self.normalizedTime(time)
        self.text = text
        self.translation = Self.normalizedOptionalText(translation)
        self.alignment = alignment
    }

    public static func normalizedTime(_ raw: TimeInterval) -> TimeInterval {
        guard raw.isFinite else { return 0 }
        let clamped = max(0, raw)
        return (clamped * 1000.0).rounded() / 1000.0
    }

    public static func normalizedOptionalText(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Interactive lyric timeline manipulation and standard `.lrc` / `.srt` (SubRip) serialization codec.
public enum LyricTimelineEditorCodec {
    public static func editableLines(from document: LyricDocument) -> [EditableLyricLine] {
        document.lines.enumerated().map { index, line in
            var editable = EditableLyricLine(
                time: line.time,
                text: line.text,
                translation: line.translation,
                alignment: line.alignment
            )
            editable.sourceIndex = index
            return editable
        }
    }

    public static func toLyricDocument(
        _ lines: [EditableLyricLine],
        offsetMilliseconds: Int = 0
    ) -> LyricDocument {
        let sorted = sortedByTimestamp(lines)
        let lyricLines = sorted.enumerated().map { index, item in
            LyricLine(
                id: index,
                time: EditableLyricLine.normalizedTime(item.time),
                text: item.text,
                translation: EditableLyricLine.normalizedOptionalText(item.translation),
                segments: [],
                alignment: item.alignment
            )
        }
        return LyricDocument(
            lines: lyricLines,
            offsetMilliseconds: offsetMilliseconds,
            isSynced: !lyricLines.isEmpty
        )
    }

    public static func sortedByTimestamp(_ lines: [EditableLyricLine]) -> [EditableLyricLine] {
        lines.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.time != rhs.element.time {
                    return lhs.element.time < rhs.element.time
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public static func adjustLineTimestamp(
        _ lines: [EditableLyricLine],
        id: UUID,
        deltaSeconds: TimeInterval
    ) -> [EditableLyricLine] {
        guard deltaSeconds.isFinite else { return lines }
        return lines.map { item in
            guard item.id == id else { return item }
            var copy = item
            copy.time = EditableLyricLine.normalizedTime(item.time + deltaSeconds)
            return copy
        }
    }

    public static func setLineTimestamp(
        _ lines: [EditableLyricLine],
        id: UUID,
        time: TimeInterval
    ) -> [EditableLyricLine] {
        return lines.map { item in
            guard item.id == id else { return item }
            var copy = item
            copy.time = EditableLyricLine.normalizedTime(time)
            return copy
        }
    }

    public static func batchShift(
        _ lines: [EditableLyricLine],
        selectedIds: Set<UUID>,
        deltaSeconds: TimeInterval
    ) -> [EditableLyricLine] {
        guard !selectedIds.isEmpty, deltaSeconds.isFinite else { return lines }
        return lines.map { item in
            guard selectedIds.contains(item.id) else { return item }
            var copy = item
            copy.time = EditableLyricLine.normalizedTime(item.time + deltaSeconds)
            return copy
        }
    }

    public static func updateLineText(
        _ lines: [EditableLyricLine],
        id: UUID,
        text: String,
        translation: String?
    ) -> [EditableLyricLine] {
        lines.map { item in
            guard item.id == id else { return item }
            var copy = item
            copy.text = text
            copy.translation = EditableLyricLine.normalizedOptionalText(translation)
            return copy
        }
    }

    // MARK: - Formatting & Export

    /// Formats seconds as `[mm:ss.xx]` with proper centisecond carry (never emits `[00:60.00]`).
    public static func formatLRCTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalCentiseconds = Int((clamped * 100.0).rounded())
        let centiseconds = totalCentiseconds % 100
        let totalSeconds = totalCentiseconds / 100
        let secs = totalSeconds % 60
        let mins = totalSeconds / 60
        return String(format: "[%02d:%02d.%02d]", mins, secs, centiseconds)
    }

    /// Formats seconds as SubRip `HH:MM:SS,mmm` with proper millisecond carry.
    public static func formatSRTTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalMilliseconds = Int((clamped * 1000.0).rounded())
        let millis = totalMilliseconds % 1000
        let totalSeconds = totalMilliseconds / 1000
        let secs = totalSeconds % 60
        let totalMinutes = totalSeconds / 60
        let mins = totalMinutes % 60
        let hours = totalMinutes / 60
        return String(format: "%02d:%02d:%02d,%03d", hours, mins, secs, millis)
    }

    // Parsed times already include the LRC offset. Restore it only when writing the original tag.
    private static func exportOffset(_ source: LyricDocument?, lines: [EditableLyricLine]) -> Int {
        let offset = source?.offsetMilliseconds ?? 0
        if offset < 0, lines.contains(where: { $0.time + Double(offset) / 1000 < 0 }) { return 0 }
        return offset
    }

    private static func stamp(_ time: TimeInterval) -> String {
        let ms = Int((max(0, time) * 1000).rounded())
        if ms % 10 == 0 { return formatLRCTimestamp(time) }
        return String(format: "[%02d:%02d.%03d]", ms / 60_000, (ms / 1000) % 60, ms % 1000)
    }

    private static func timedText(_ line: EditableLyricLine, source: LyricDocument?, offset: Double) -> String {
        guard let source, let index = line.sourceIndex, source.lines.indices.contains(index) else {
            return sanitizeSingleLine(line.text)
        }
        let original = source.lines[index]
        guard original.text == line.text, !original.segments.isEmpty else { return sanitizeSingleLine(line.text) }
        let shift = line.time - original.time + offset
        func tag(_ time: TimeInterval) -> String { "<" + stamp(time + shift).dropFirst().dropLast() + ">" }
        var text = ""
        for segment in original.segments {
            text += tag(segment.startTime) + segment.text + tag(segment.endTime)
        }
        return text
    }

    /// A source document preserves non-display rows and word timing for unmodified text.
    public static func serializeLRC(
        _ lines: [EditableLyricLine],
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        includeTranslationsInline: Bool = false,
        preserving source: LyricDocument? = nil
    ) -> String {
        let offset = exportOffset(source, lines: lines)
        let seconds = Double(offset) / 1000
        var output = source.map(LRCParser.nonDisplayRows) ?? []
        if offset != source?.offsetMilliseconds {
            output.removeAll { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("[offset:") }
        }
        for (key, value) in [("ti", title), ("ar", artist), ("al", album), ("offset", offset == 0 ? nil : String(offset))] {
            let tag = "[\(key):"
            if let value = sanitizeLRCTagValue(value),
               !output.contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(tag) }) {
                output.append("\(tag)\(value)]")
            }
        }
        for line in sortedByTimestamp(lines) {
            let primary = timedText(line, source: source, offset: seconds)
            let translation = line.translation.map(sanitizeSingleLine)
            if primary.isEmpty && (translation?.isEmpty ?? true) { continue }
            let timestamp = stamp(line.time + seconds)
            output.append(timestamp + primary)
            if includeTranslationsInline, let translation, !translation.isEmpty {
                output.append(timestamp + translation)
            }
        }
        return output.joined(separator: "\n")
    }

    public static func serializePayload(
        _ lines: [EditableLyricLine],
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        preserving source: LyricDocument? = nil
    ) -> LyricPayload {
        let rawLRC = serializeLRC(lines, title: title, artist: artist, album: album, preserving: source)
        let offset = Double(exportOffset(source, lines: lines)) / 1000
        let translations = sortedByTimestamp(lines).compactMap { line -> String? in
            guard let translation = line.translation.map(sanitizeSingleLine), !translation.isEmpty else { return nil }
            return stamp(line.time + offset) + translation
        }
        return LyricPayload(rawLyric: rawLRC, translation: translations.isEmpty ? nil : translations.joined(separator: "\n"))
    }

    /// Serializes editable lines to standard `.srt` (SubRip) subtitle format.
    public static func serializeSRT(
        _ lines: [EditableLyricLine],
        trackDuration: TimeInterval? = nil,
        defaultLastLineDuration: TimeInterval = 4.0,
        includeTranslations: Bool = true
    ) -> String {
        let filtered = sortedByTimestamp(lines).filter { item in
            let textEmpty = item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let transEmpty = item.translation?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
            return !textEmpty || (includeTranslations && !transEmpty)
        }
        guard !filtered.isEmpty else { return "" }

        let fallbackSpan = max(0.5, defaultLastLineDuration.isFinite ? defaultLastLineDuration : 4.0)
        var blocks: [String] = []
        blocks.reserveCapacity(filtered.count)

        for (index, line) in filtered.enumerated() {
            let start = EditableLyricLine.normalizedTime(line.time)
            let end: TimeInterval
            if index + 1 < filtered.count {
                let nextStart = EditableLyricLine.normalizedTime(filtered[index + 1].time)
                end = nextStart > start + 0.05 ? nextStart : start + 0.5
            } else if let trackDuration, trackDuration.isFinite, trackDuration > start + 0.1 {
                end = min(trackDuration, start + fallbackSpan)
            } else {
                end = start + fallbackSpan
            }

            var bodyLines: [String] = []
            let primary = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !primary.isEmpty {
                bodyLines.append(primary)
            }
            if includeTranslations,
               let trans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trans.isEmpty {
                bodyLines.append(trans)
            }

            let cue = """
            \(index + 1)
            \(formatSRTTimestamp(start)) --> \(formatSRTTimestamp(end))
            \(bodyLines.joined(separator: "\n"))
            """
            blocks.append(cue)
        }

        return blocks.joined(separator: "\n\n")
    }

    private static func sanitizeLRCTagValue(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func sanitizeSingleLine(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
