import Foundation

public struct EditableLyricLine: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var time: TimeInterval
    public var text: String
    public var translation: String?
    public var alignment: LyricAlignment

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
        document.lines.map { line in
            EditableLyricLine(
                time: line.time,
                text: line.text,
                translation: line.translation,
                alignment: line.alignment
            )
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

    /// Serializes editable lines to standard `.lrc` text.
    /// When `includeTranslationsInline` is true, each translated line emits a duplicate-timestamp second line.
    public static func serializeLRC(
        _ lines: [EditableLyricLine],
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        includeTranslationsInline: Bool = false
    ) -> String {
        var output: [String] = []
        if let cleanTitle = sanitizeLRCTagValue(title) {
            output.append("[ti:\(cleanTitle)]")
        }
        if let cleanArtist = sanitizeLRCTagValue(artist) {
            output.append("[ar:\(cleanArtist)]")
        }
        if let cleanAlbum = sanitizeLRCTagValue(album) {
            output.append("[al:\(cleanAlbum)]")
        }

        let sorted = sortedByTimestamp(lines)
        for line in sorted {
            let primary = sanitizeSingleLine(line.text)
            let translation = line.translation.map(sanitizeSingleLine)
            if primary.isEmpty && (translation?.isEmpty ?? true) {
                continue
            }
            let stamp = formatLRCTimestamp(line.time)
            output.append("\(stamp)\(primary)")
            if includeTranslationsInline, let translation, !translation.isEmpty {
                output.append("\(stamp)\(translation)")
            }
        }
        return output.joined(separator: "\n")
    }

    /// Serializes into a `LyricPayload` (`rawLyric` + optional separate `translation` LRC) ready for `LyricOverrideStore.saveLyric(payload:for:)`.
    public static func serializePayload(
        _ lines: [EditableLyricLine],
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil
    ) -> LyricPayload {
        let sorted = sortedByTimestamp(lines)
        let rawLRC = serializeLRC(
            sorted,
            title: title,
            artist: artist,
            album: album,
            includeTranslationsInline: false
        )

        var translationLines: [String] = []
        for line in sorted {
            guard let translation = line.translation.map(sanitizeSingleLine), !translation.isEmpty else {
                continue
            }
            translationLines.append("\(formatLRCTimestamp(line.time))\(translation)")
        }

        return LyricPayload(
            rawLyric: rawLRC,
            translation: translationLines.isEmpty ? nil : translationLines.joined(separator: "\n")
        )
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
