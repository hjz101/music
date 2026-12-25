import Foundation

public struct TimedSpeechWord: Equatable, Hashable, Codable, Sendable {
    public let text: String
    public let timestamp: TimeInterval
    public let duration: TimeInterval

    public init(text: String, timestamp: TimeInterval, duration: TimeInterval = 0) {
        self.text = text
        self.timestamp = max(0, timestamp.isFinite ? timestamp : 0)
        self.duration = max(0, duration.isFinite ? duration : 0)
    }

    public var endTime: TimeInterval {
        timestamp + duration
    }
}

public struct SpeechLyricFormattingOptions: Equatable, Sendable {
    /// Split into a new lyric line when silence between consecutive words exceeds this threshold.
    public var pauseThreshold: TimeInterval
    /// Soft maximum display width (in characters) before wrapping to a new lyric line.
    public var maxCharactersPerLine: Int
    /// Maximum word tokens per line.
    public var maxWordsPerLine: Int
    /// Maximum time span of a single lyric line.
    public var maxLineDuration: TimeInterval

    public init(
        pauseThreshold: TimeInterval = 0.75,
        maxCharactersPerLine: Int = 28,
        maxWordsPerLine: Int = 10,
        maxLineDuration: TimeInterval = 7.5
    ) {
        self.pauseThreshold = max(0.15, pauseThreshold)
        self.maxCharactersPerLine = max(8, maxCharactersPerLine)
        self.maxWordsPerLine = max(2, maxWordsPerLine)
        self.maxLineDuration = max(1.5, maxLineDuration)
    }
}

public struct SpeechLyricLine: Equatable, Hashable, Sendable {
    public let timestamp: TimeInterval
    public let endTime: TimeInterval
    public let text: String
    public let words: [TimedSpeechWord]

    public init(timestamp: TimeInterval, endTime: TimeInterval, text: String, words: [TimedSpeechWord]) {
        self.timestamp = max(0, timestamp)
        self.endTime = max(self.timestamp, endTime)
        self.text = text
        self.words = words
    }
}

/// Pure-Swift formatter that converts timestamped speech recognition tokens into clean `[mm:ss.xx]` `.lrc` lyrics.
public enum SpeechToLyricsFormatter {
    private static let strongPunctuation: Set<Character> = ["。", "！", "？", ".", "!", "?", "\n"]
    private static let softPunctuation: Set<Character> = ["，", ",", "；", ";", "、", "：", ":"]

    /// Groups timestamped words into readable lyric lines by splitting on pauses (> `pauseThreshold`),
    /// sentence/clause punctuation, and line length/duration limits.
    public static func groupLines(
        from words: [TimedSpeechWord],
        options: SpeechLyricFormattingOptions = .init()
    ) -> [SpeechLyricLine] {
        let cleaned: [TimedSpeechWord] = words
            .enumerated()
            .compactMap { index, word -> (Int, TimedSpeechWord)? in
                let trimmed = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return (index, TimedSpeechWord(text: trimmed, timestamp: word.timestamp, duration: word.duration))
            }
            .sorted { lhs, rhs in
                if lhs.1.timestamp != rhs.1.timestamp {
                    return lhs.1.timestamp < rhs.1.timestamp
                }
                return lhs.0 < rhs.0
            }
            .map(\.1)

        guard !cleaned.isEmpty else { return [] }

        var lines: [SpeechLyricLine] = []
        var bucket: [TimedSpeechWord] = []
        var currentText = ""

        func flushBucket() {
            guard !bucket.isEmpty else { return }
            let trimmedLine = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedLine.isEmpty, let first = bucket.first, let last = bucket.last {
                lines.append(SpeechLyricLine(
                    timestamp: first.timestamp,
                    endTime: last.endTime,
                    text: trimmedLine,
                    words: bucket
                ))
            }
            bucket.removeAll(keepingCapacity: true)
            currentText = ""
        }

        for word in cleaned {
            if let prev = bucket.last, let first = bucket.first {
                let gap = word.timestamp - prev.endTime
                let projected = joinText(currentText, with: word.text)
                let projectedDuration = word.endTime - first.timestamp
                let prevEndedStrong = prev.text.last.map { strongPunctuation.contains($0) } ?? false
                let prevEndedSoft = prev.text.last.map { softPunctuation.contains($0) } ?? false

                let shouldSplit =
                    gap > options.pauseThreshold
                    || prevEndedStrong
                    || (prevEndedSoft && (currentText.count >= 8 || bucket.count >= 4))
                    || projected.count > options.maxCharactersPerLine
                    || bucket.count >= options.maxWordsPerLine
                    || projectedDuration > options.maxLineDuration

                if shouldSplit {
                    flushBucket()
                }
            }

            // Standalone punctuation attaches to current line and triggers a split if strong.
            if word.text.count == 1, let ch = word.text.first, strongPunctuation.contains(ch) {
                if !bucket.isEmpty {
                    currentText += word.text
                    bucket.append(word)
                    flushBucket()
                }
                continue
            }

            currentText = joinText(currentText, with: word.text)
            bucket.append(word)
        }

        flushBucket()
        return lines
    }

    /// Formats a timestamp in seconds as `[mm:ss.xx]` with safe hundredths rounding.
    public static func formatTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalHundredths = Int((clamped * 100.0).rounded())
        let hundredths = totalHundredths % 100
        let totalSeconds = totalHundredths / 100
        let minutes = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "[%02d:%02d.%02d]", minutes, secs, hundredths)
    }

    public static func formatLRC(
        from words: [TimedSpeechWord],
        title: String? = nil,
        artist: String? = nil,
        options: SpeechLyricFormattingOptions = .init()
    ) -> String {
        let lines = groupLines(from: words, options: options)
        return formatLRC(from: lines, title: title, artist: artist)
    }

    public static func formatLRC(
        from lines: [SpeechLyricLine],
        title: String? = nil,
        artist: String? = nil
    ) -> String {
        var rows: [String] = []
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            rows.append("[ti:\(title)]")
        }
        if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
            rows.append("[ar:\(artist)]")
        }
        for line in lines {
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            rows.append("\(formatTimestamp(line.timestamp))\(trimmed)")
        }
        return rows.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func joinText(_ existing: String, with next: String) -> String {
        guard !existing.isEmpty else { return next }
        guard let last = existing.last, let first = next.first else { return existing + next }

        if softPunctuation.contains(first) || strongPunctuation.contains(first) {
            return existing + next
        }
        if isCJKOrKana(last) && isCJKOrKana(first) {
            return existing + next
        }
        if last.isWhitespace || first.isWhitespace {
            return existing + next
        }
        return existing + " " + next
    }

    private static func isCJKOrKana(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v)
            || (0x3040...0x30FF).contains(v)
            || (0x3400...0x4DBF).contains(v)
    }
}
