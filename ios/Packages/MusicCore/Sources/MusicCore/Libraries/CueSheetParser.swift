import Foundation

/// Parsed `.cue` sheet track entry with frame-accurate start/end times (1/75s CD frame precision).
public struct CueSheetTrack: Identifiable, Equatable, Hashable, Sendable {
    public let trackNumber: Int
    public let title: String
    public let performer: String
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval?

    public var id: Int { trackNumber }

    public var durationSeconds: TimeInterval? {
        guard let endSeconds, endSeconds > startSeconds else { return nil }
        return endSeconds - startSeconds
    }

    public init(
        trackNumber: Int,
        title: String,
        performer: String,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval? = nil
    ) {
        self.trackNumber = trackNumber
        self.title = title
        self.performer = performer
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = endSeconds
    }
}

public struct CueSheetDocument: Equatable, Sendable {
    public let albumTitle: String?
    public let albumPerformer: String?
    public let referencedAudioFile: String?
    public let tracks: [CueSheetTrack]

    public init(
        albumTitle: String?,
        albumPerformer: String?,
        referencedAudioFile: String?,
        tracks: [CueSheetTrack]
    ) {
        self.albumTitle = albumTitle
        self.albumPerformer = albumPerformer
        self.referencedAudioFile = referencedAudioFile
        self.tracks = tracks
    }
}

/// Pure-Swift `.cue` sheet parser supporting UTF-8 / UTF-16 / GB18030 Chinese encodings
/// and standard CD-DA `INDEX 01 mm:ss:ff` (75 frames/sec) timestamps.
public enum CueSheetParser {
    public static func decodeText(from data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gb
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        return String(data: data, encoding: .isoLatin1)
    }

    public static func parse(_ text: String, totalAudioDuration: TimeInterval? = nil) -> CueSheetDocument {
        var albumTitle: String?
        var albumPerformer: String?
        var audioFile: String?

        struct RawTrack {
            var number: Int
            var title: String?
            var performer: String?
            var index01: TimeInterval?
            var index00: TimeInterval?
        }

        var rawTracks: [RawTrack] = []
        var currentIndex: Int?

        let cleanedText = text.replacingOccurrences(of: "\u{feff}", with: "")
        for rawLine in cleanedText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let upper = line.uppercased()

            if upper.hasPrefix("FILE ") {
                if let file = extractQuotedOrToken(after: "FILE", in: line) {
                    audioFile = file
                }
            } else if upper.hasPrefix("TRACK ") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let num = Int(parts[1]) {
                    rawTracks.append(RawTrack(number: num))
                    currentIndex = rawTracks.count - 1
                }
            } else if upper.hasPrefix("TITLE ") {
                if let val = extractQuotedOrToken(after: "TITLE", in: line) {
                    if let idx = currentIndex {
                        rawTracks[idx].title = val
                    } else if albumTitle == nil {
                        albumTitle = val
                    }
                }
            } else if upper.hasPrefix("PERFORMER ") {
                if let val = extractQuotedOrToken(after: "PERFORMER", in: line) {
                    if let idx = currentIndex {
                        rawTracks[idx].performer = val
                    } else if albumPerformer == nil {
                        albumPerformer = val
                    }
                }
            } else if upper.hasPrefix("INDEX "), let idx = currentIndex {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 3, let seconds = parseCueTimestamp(String(parts[2])) {
                    if parts[1] == "01" {
                        rawTracks[idx].index01 = seconds
                    } else if parts[1] == "00", rawTracks[idx].index00 == nil {
                        rawTracks[idx].index00 = seconds
                    }
                }
            }
        }

        let timed = rawTracks.compactMap { raw -> (num: Int, title: String, performer: String, start: TimeInterval)? in
            guard let start = raw.index01 ?? raw.index00 else { return nil }
            let title = raw.title?.isEmpty == false ? raw.title! : String(format: "Track %02d", raw.number)
            let performer = raw.performer?.isEmpty == false ? raw.performer! : (albumPerformer ?? "未知歌手")
            return (raw.number, title, performer, start)
        }

        var result: [CueSheetTrack] = []
        result.reserveCapacity(timed.count)
        for i in timed.indices {
            let cur = timed[i]
            let end: TimeInterval? = (i + 1 < timed.count)
                ? timed[i + 1].start
                : totalAudioDuration
            result.append(
                CueSheetTrack(
                    trackNumber: cur.num,
                    title: cur.title,
                    performer: cur.performer,
                    startSeconds: cur.start,
                    endSeconds: end
                )
            )
        }

        return CueSheetDocument(
            albumTitle: albumTitle,
            albumPerformer: albumPerformer,
            referencedAudioFile: audioFile,
            tracks: result
        )
    }

    /// Parses `mm:ss:ff` where `ff` is CD audio frames (75 frames = 1 second).
    public static func parseCueTimestamp(_ raw: String) -> TimeInterval? {
        let parts = raw.split(separator: ":")
        guard parts.count == 3,
              let mins = Double(parts[0]),
              let secs = Double(parts[1]),
              let frames = Double(parts[2]) else {
            return nil
        }
        return mins * 60.0 + secs + (frames / 75.0)
    }

    private static func extractQuotedOrToken(after keyword: String, in line: String) -> String? {
        guard line.count > keyword.count else { return nil }
        let rest = String(line.dropFirst(keyword.count)).trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("\""), let endQuote = rest.dropFirst().firstIndex(of: "\"") {
            return String(rest[rest.index(after: rest.startIndex)..<endQuote])
        }
        if keyword.uppercased() == "FILE" {
            return rest.split(whereSeparator: \.isWhitespace).first.map(String.init)
        }
        return rest.isEmpty ? nil : rest
    }
}
