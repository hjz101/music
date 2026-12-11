import Foundation

public struct M3UEntry: Equatable, Sendable {
    public let title: String
    public let artist: String?
    public let duration: TimeInterval?
    public let location: String

    public init(title: String, artist: String? = nil, duration: TimeInterval? = nil, location: String) {
        self.title = title
        self.artist = artist
        self.duration = duration
        self.location = location
    }
}

public enum M3UPlaylistCodec {
    private static let uriSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#%")
        return set
    }()

    private static let hlsDirectives: [String] = [
        "#EXT-X-VERSION",
        "#EXT-X-STREAM-INF",
        "#EXT-X-TARGETDURATION",
        "#EXT-X-MEDIA-SEQUENCE"
    ]

    public static func export(name: String, tracks: [Track]) -> String {
        var lines: [String] = ["#EXTM3U"]
        let safeName = sanitizeLine(name)
        if !safeName.isEmpty {
            lines.append("#PLAYLIST:\(safeName)")
        }
        for track in tracks {
            let secs = Int((track.duration ?? -1).rounded())
            let artist = sanitizeLine(track.artist)
            let title = sanitizeLine(track.title)
            let display = artist.isEmpty ? title : "\(artist) - \(title)"
            lines.append("#EXTINF:\(secs),\(display)")

            if let relPath = track.rawPayload?["relativePath"]?.stringValue, !relPath.isEmpty {
                lines.append(sanitizeLine(relPath))
            } else {
                let encodedSource = track.sourceId.addingPercentEncoding(withAllowedCharacters: uriSegmentAllowed) ?? track.sourceId
                let encodedId = track.id.addingPercentEncoding(withAllowedCharacters: uriSegmentAllowed) ?? track.id
                lines.append("music://track/\(encodedSource)/\(encodedId)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func parse(_ text: String) -> (name: String?, entries: [M3UEntry]) {
        let stripped = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let rawLines = stripped
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        // Reject HLS streaming manifests so `.m3u8` live/VOD streams aren't mis-imported as track playlists.
        for rawLine in rawLines {
            let upper = rawLine.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if hlsDirectives.contains(where: { upper.hasPrefix($0) }) {
                return (nil, [])
            }
        }

        var playlistName: String?
        var entries: [M3UEntry] = []

        var pendingTitle: String?
        var pendingArtist: String?
        var pendingDuration: TimeInterval?

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#PLAYLIST:") {
                let name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { playlistName = name }
                continue
            }
            if line.hasPrefix("#EXTINF:") {
                pendingTitle = nil
                pendingArtist = nil
                pendingDuration = nil
                let body = String(line.dropFirst("#EXTINF:".count))
                if let commaIdx = body.firstIndex(of: ",") {
                    let durPart = body[..<commaIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                    if let secs = Double(durPart), secs > 0 {
                        pendingDuration = secs
                    }
                    let label = body[body.index(after: commaIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    if let sep = label.range(of: " - ") {
                        pendingArtist = String(label[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                        pendingTitle = String(label[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else if !label.isEmpty {
                        pendingTitle = label
                    }
                }
                continue
            }
            if line.hasPrefix("#") {
                continue
            }

            let normalizedLocationPath = normalizedPath(from: line)
            let fallbackTitle = URL(fileURLWithPath: normalizedLocationPath).deletingPathExtension().lastPathComponent
            let entry = M3UEntry(
                title: (pendingTitle?.isEmpty == false ? pendingTitle! : fallbackTitle),
                artist: pendingArtist,
                duration: pendingDuration,
                location: line
            )
            entries.append(entry)
            pendingTitle = nil
            pendingArtist = nil
            pendingDuration = nil
        }

        return (playlistName, entries)
    }

    /// Matches parsed M3U entries against existing library/local tracks (by URI, relative path, filename, or normalized title+artist).
    public static func resolveEntries(_ entries: [M3UEntry], matching candidates: [Track]) -> [Track] {
        var byKey: [String: Track] = [:]
        var byRelPath: [String: Track] = [:]
        var byFileName: [String: Track] = [:]
        var byTitleArtist: [String: Track] = [:]

        for track in candidates {
            let key = "\(track.sourceId)::\(track.id)"
            byKey[key] = track
            if let rel = track.rawPayload?["relativePath"]?.stringValue, !rel.isEmpty {
                let normRel = normalizeRelativePath(rel)
                if byRelPath[normRel] == nil { byRelPath[normRel] = track }
                let name = URL(fileURLWithPath: normRel).lastPathComponent.lowercased()
                if !name.isEmpty, byFileName[name] == nil { byFileName[name] = track }
            }
            if let fileName = track.rawPayload?["fileName"]?.stringValue, !fileName.isEmpty {
                let lower = fileName.lowercased()
                if byFileName[lower] == nil { byFileName[lower] = track }
            }
            let normTitle = track.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let sig = "\(normTitle)|\(normArtist)"
            if !normTitle.isEmpty && byTitleArtist[sig] == nil {
                byTitleArtist[sig] = track
            }
        }

        var matched: [Track] = []
        var seen: Set<String> = []

        for entry in entries {
            var found: Track?

            if let (sourceId, trackId) = parseMusicTrackURI(entry.location) {
                found = byKey["\(sourceId)::\(trackId)"]
            }
            if found == nil {
                let normPath = normalizedPath(from: entry.location)
                let relKey = normalizeRelativePath(normPath)
                if !relKey.isEmpty {
                    found = byRelPath[relKey]
                }
                if found == nil {
                    let fileName = URL(fileURLWithPath: normPath).lastPathComponent.lowercased()
                    if !fileName.isEmpty {
                        found = byFileName[fileName]
                    }
                }
            }
            if found == nil {
                let normTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let normArtist = (entry.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                found = byTitleArtist["\(normTitle)|\(normArtist)"]
            }

            if let track = found {
                let key = "\(track.sourceId)::\(track.id)"
                if seen.insert(key).inserted {
                    matched.append(track)
                }
            }
        }
        return matched
    }

    private static func sanitizeLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseMusicTrackURI(_ location: String) -> (sourceId: String, trackId: String)? {
        let prefix = "music://track/"
        guard location.hasPrefix(prefix) else { return nil }
        let remainder = String(location.dropFirst(prefix.count))
        guard let slashIdx = remainder.firstIndex(of: "/") else { return nil }
        let rawSource = String(remainder[..<slashIdx])
        let rawId = String(remainder[remainder.index(after: slashIdx)...])
        guard !rawSource.isEmpty, !rawId.isEmpty else { return nil }
        let sourceId = rawSource.removingPercentEncoding ?? rawSource
        let trackId = rawId.removingPercentEncoding ?? rawId
        return (sourceId, trackId)
    }

    private static func normalizedPath(from location: String) -> String {
        if location.lowercased().hasPrefix("file://"), let url = URL(string: location) {
            return url.path
        }
        return location.replacingOccurrences(of: "\\", with: "/")
    }

    private static func normalizeRelativePath(_ path: String) -> String {
        var norm = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        while norm.hasPrefix("./") { norm.removeFirst(2) }
        while norm.hasPrefix("/") { norm.removeFirst() }
        return norm
    }
}
