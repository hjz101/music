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
    public static func export(name: String, tracks: [Track]) -> String {
        var lines: [String] = ["#EXTM3U"]
        let safeName = name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !safeName.isEmpty {
            lines.append("#PLAYLIST:\(safeName)")
        }
        for track in tracks {
            let secs = Int((track.duration ?? -1).rounded())
            let artist = track.artist.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = track.title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let display = artist.isEmpty ? title : "\(artist) - \(title)"
            lines.append("#EXTINF:\(secs),\(display)")

            if let relPath = track.rawPayload?["relativePath"]?.stringValue, !relPath.isEmpty {
                lines.append(relPath)
            } else {
                let encodedSource = track.sourceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? track.sourceId
                let encodedId = track.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? track.id
                lines.append("music://track/\(encodedSource)/\(encodedId)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func parse(_ text: String) -> (name: String?, entries: [M3UEntry]) {
        var playlistName: String?
        var entries: [M3UEntry] = []

        var pendingTitle: String?
        var pendingArtist: String?
        var pendingDuration: TimeInterval?

        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("#PLAYLIST:") {
                let name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { playlistName = name }
                continue
            }
            if line.hasPrefix("#EXTINF:") {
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
                        pendingArtist = nil
                    }
                }
                continue
            }
            if line.hasPrefix("#") {
                continue
            }

            let fallbackTitle = URL(fileURLWithPath: line).deletingPathExtension().lastPathComponent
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

    /// Matches parsed M3U entries against existing library/local tracks (by URI, filename, or normalized title+artist).
    public static func resolveEntries(_ entries: [M3UEntry], matching candidates: [Track]) -> [Track] {
        var byKey: [String: Track] = [:]
        var byFileName: [String: Track] = [:]
        var byTitleArtist: [String: Track] = [:]

        for track in candidates {
            let key = "\(track.sourceId)::\(track.id)"
            byKey[key] = track
            if let rel = track.rawPayload?["relativePath"]?.stringValue, !rel.isEmpty {
                let name = URL(fileURLWithPath: rel).lastPathComponent.lowercased()
                if byFileName[name] == nil { byFileName[name] = track }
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

            if entry.location.hasPrefix("music://track/"),
               let url = URL(string: entry.location) {
                let comps = url.pathComponents.filter { $0 != "/" }
                if comps.count >= 2 {
                    let key = "\(comps[0])::\(comps[1])"
                    found = byKey[key]
                }
            }
            if found == nil {
                let fileName = URL(fileURLWithPath: entry.location).lastPathComponent.lowercased()
                if !fileName.isEmpty {
                    found = byFileName[fileName]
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
}
