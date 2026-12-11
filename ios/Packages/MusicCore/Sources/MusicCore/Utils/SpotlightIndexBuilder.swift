import Foundation

public enum SpotlightDomain {
    public static let tracks = "com.hjz101.music.spotlight.tracks"
    public static let playlists = "com.hjz101.music.spotlight.playlists"
    public static let all: [String] = [tracks, playlists]
}

public enum SpotlightTarget: Equatable, Sendable {
    case track(sourceId: String, trackId: String)
    case playlist(playlistId: String)
}

public struct SpotlightIndexDescriptor: Equatable, Sendable {
    public let uniqueIdentifier: String
    public let domainIdentifier: String
    public let title: String
    public let subtitle: String
    public let keywords: [String]
    public let isPlaylist: Bool

    public init(
        uniqueIdentifier: String,
        domainIdentifier: String,
        title: String,
        subtitle: String,
        keywords: [String],
        isPlaylist: Bool
    ) {
        self.uniqueIdentifier = uniqueIdentifier
        self.domainIdentifier = domainIdentifier
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.isPlaylist = isPlaylist
    }
}

public struct SpotlightPlaylistSnapshot: Equatable, Sendable {
    public let id: String
    public let name: String
    public let tracks: [Track]

    public init(id: String, name: String, tracks: [Track]) {
        self.id = id
        self.name = name
        self.tracks = tracks
    }
}

public enum SpotlightIndexBuilder {
    private static let trackPrefix = "musicapp.spotlight.track."
    private static let playlistPrefix = "musicapp.spotlight.playlist."

    public static func encodeIdentifier(for target: SpotlightTarget) -> String {
        switch target {
        case .track(let sourceId, let trackId):
            return "\(trackPrefix)\(base64URLEncode(sourceId)).\(base64URLEncode(trackId))"
        case .playlist(let playlistId):
            return "\(playlistPrefix)\(base64URLEncode(playlistId))"
        }
    }

    public static func parseIdentifier(_ identifier: String) -> SpotlightTarget? {
        if identifier.hasPrefix(trackPrefix) {
            let rest = String(identifier.dropFirst(trackPrefix.count))
            let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let sourceId = base64URLDecode(String(parts[0])),
                  let trackId = base64URLDecode(String(parts[1])),
                  !sourceId.isEmpty,
                  !trackId.isEmpty else {
                return nil
            }
            return .track(sourceId: sourceId, trackId: trackId)
        }
        if identifier.hasPrefix(playlistPrefix) {
            let encoded = String(identifier.dropFirst(playlistPrefix.count))
            guard let playlistId = base64URLDecode(encoded), !playlistId.isEmpty else {
                return nil
            }
            return .playlist(playlistId: playlistId)
        }
        return nil
    }

    public static func buildDescriptors(
        favorites: [Track],
        localTracks: [Track],
        playlists: [SpotlightPlaylistSnapshot],
        maxTracks: Int = 500,
        maxPlaylists: Int = 100
    ) -> [SpotlightIndexDescriptor] {
        var result: [SpotlightIndexDescriptor] = []
        var seenTrackKeys: Set<String> = []
        let trackCap = max(0, maxTracks)
        let playlistCap = max(0, maxPlaylists)

        var indexedTracks = 0
        let prioritized: [(Track, String)] = favorites.map { ($0, "收藏") } + localTracks.map { ($0, "本地音乐") }
        for (track, tag) in prioritized {
            guard indexedTracks < trackCap else { break }
            guard !track.sourceId.isEmpty, !track.id.isEmpty else { continue }
            let dedupKey = "\(track.sourceId)::\(track.id)"
            guard seenTrackKeys.insert(dedupKey).inserted else { continue }

            let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines)

            var subtitleParts: [String] = []
            if !artist.isEmpty { subtitleParts.append(artist) }
            if let album, !album.isEmpty { subtitleParts.append(album) }
            subtitleParts.append(tag)

            var rawKeywords = [title, artist, album ?? "", tag, "音乐"]
            if let platform = track.platformCode?.displayName {
                rawKeywords.append(platform)
            }
            let keywords = uniqueNonEmpty(rawKeywords)

            result.append(
                SpotlightIndexDescriptor(
                    uniqueIdentifier: encodeIdentifier(for: .track(sourceId: track.sourceId, trackId: track.id)),
                    domainIdentifier: SpotlightDomain.tracks,
                    title: title,
                    subtitle: subtitleParts.joined(separator: " · "),
                    keywords: keywords,
                    isPlaylist: false
                )
            )
            indexedTracks += 1
        }

        var seenPlaylistIds: Set<String> = []
        var indexedPlaylists = 0
        for playlist in playlists {
            guard indexedPlaylists < playlistCap else { break }
            guard !playlist.id.isEmpty, seenPlaylistIds.insert(playlist.id).inserted else { continue }
            let name = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            let sampleArtists = Array(
                uniqueNonEmpty(playlist.tracks.prefix(8).map(\.artist)).prefix(4)
            )
            let sampleTitles = Array(
                uniqueNonEmpty(playlist.tracks.prefix(8).map(\.title)).prefix(4)
            )
            let subtitle = "\(playlist.tracks.count) 首歌曲 · 歌单"
            let keywords = uniqueNonEmpty([name, "歌单", "音乐"] + sampleArtists + sampleTitles)

            result.append(
                SpotlightIndexDescriptor(
                    uniqueIdentifier: encodeIdentifier(for: .playlist(playlistId: playlist.id)),
                    domainIdentifier: SpotlightDomain.playlists,
                    title: name,
                    subtitle: subtitle,
                    keywords: keywords,
                    isPlaylist: true
                )
            )
            indexedPlaylists += 1
        }

        return result
    }

    // MARK: - Base64URL Helpers

    private static func base64URLEncode(_ text: String) -> String {
        Data(text.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ encoded: String) -> String? {
        guard !encoded.isEmpty else { return nil }
        var base64 = encoded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func uniqueNonEmpty(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }
}
