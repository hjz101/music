import Foundation

public enum MusicEntityKind: String, Hashable, Codable, Sendable {
    case artist
    case album
}

public struct MusicEntityQuery: Hashable, Identifiable, Sendable {
    public let kind: MusicEntityKind
    public let name: String
    public let secondaryArtist: String?
    public let artworkURL: URL?

    public var id: String {
        "\(kind.rawValue)::\(name.lowercased())::\((secondaryArtist ?? "").lowercased())"
    }

    public init(
        kind: MusicEntityKind,
        name: String,
        secondaryArtist: String? = nil,
        artworkURL: URL? = nil
    ) {
        self.kind = kind
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSecondary = secondaryArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secondaryArtist = (cleanSecondary?.isEmpty == false) ? cleanSecondary : nil
        self.artworkURL = artworkURL
    }
}

public enum EntityDetailAggregator {
    private static let placeholderNames: Set<String> = [
        "", "未知歌手", "未知专辑", "unknown", "unknown artist", "unknown album"
    ]

    public static func isMeaningfulName(_ raw: String?) -> Bool {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !placeholderNames.contains(trimmed.lowercased())
    }

    /// Splits multi-artist strings (e.g. "周杰伦 / 费玉清", "A & B", "A、B", "A feat. B") into clean individual names.
    public static func splitArtistNames(_ raw: String) -> [String] {
        let normalized = raw
            .replacingOccurrences(of: " feat. ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " ft. ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: " featuring ", with: "/", options: .caseInsensitive)
            .replacingOccurrences(of: "、", with: "/")
            .replacingOccurrences(of: "＆", with: "/")
            .replacingOccurrences(of: "&", with: "/")
            .replacingOccurrences(of: "，", with: "/")
            .replacingOccurrences(of: ",", with: "/")
            .replacingOccurrences(of: ";", with: "/")

        var seen: Set<String> = []
        var result: [String] = []
        for part in normalized.split(separator: "/") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static func primaryArtistName(from raw: String) -> String {
        splitArtistNames(raw).first ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func onlineSearchQuery(for query: MusicEntityQuery) -> String {
        switch query.kind {
        case .artist:
            return query.name
        case .album:
            if let artist = query.secondaryArtist, isMeaningfulName(artist) {
                return "\(query.name) \(artist)"
            }
            return query.name
        }
    }

    public static func trackMatches(_ track: Track, query: MusicEntityQuery) -> Bool {
        let target = query.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return false }

        switch query.kind {
        case .artist:
            let fullArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if fullArtist == target { return true }
            return splitArtistNames(track.artist).contains { $0.lowercased() == target }
        case .album:
            guard let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !album.isEmpty,
                  album == target else {
                return false
            }
            if let expectedArtist = query.secondaryArtist,
               isMeaningfulName(expectedArtist),
               isMeaningfulName(track.artist) {
                let expectedLower = expectedArtist.lowercased()
                let fullLower = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return fullLower == expectedLower
                    || splitArtistNames(track.artist).contains { $0.lowercased() == expectedLower }
            }
            return true
        }
    }

    /// Aggregates matching tracks from favorites, local tracks, playlists, and play history in priority order without duplicates.
    public static func matchLocalLibrary(
        query: MusicEntityQuery,
        favorites: [Track],
        localTracks: [Track],
        playlists: [[Track]],
        playHistory: [Track]
    ) -> [Track] {
        guard isMeaningfulName(query.name) else { return [] }
        var seen: Set<String> = []
        var matched: [Track] = []

        func ingest(_ list: [Track]) {
            for track in list where trackMatches(track, query: query) {
                let key = "\(track.sourceId)::\(track.id)"
                if seen.insert(key).inserted {
                    matched.append(track)
                }
            }
        }

        ingest(favorites)
        ingest(localTracks)
        for pl in playlists {
            ingest(pl)
        }
        ingest(playHistory)

        if query.kind == .album, let expectedArtist = query.secondaryArtist, isMeaningfulName(expectedArtist) {
            let expectedLower = expectedArtist.lowercased()
            // Stable O(n) partition preserves favorites -> local -> playlists -> history priority order.
            var artistMatched: [Track] = []
            var others: [Track] = []
            for track in matched {
                if splitArtistNames(track.artist).contains(where: { $0.lowercased() == expectedLower }) {
                    artistMatched.append(track)
                } else {
                    others.append(track)
                }
            }
            matched = artistMatched + others
        }

        return matched
    }

    /// Deduplicates online plugin results, excludes library duplicates, and prioritizes exact entity matches.
    public static func filterAndDeduplicateOnlineTracks(
        _ tracks: [Track],
        for query: MusicEntityQuery,
        excluding existingKeys: Set<String>
    ) -> [Track] {
        var seen = existingKeys
        var exactMatches: [Track] = []
        var relatedMatches: [Track] = []

        let targetLower = query.name.lowercased()
        let targetCompact = targetLower.replacingOccurrences(of: " ", with: "")

        for track in tracks {
            let key = "\(track.sourceId)::\(track.id)"
            guard seen.insert(key).inserted else { continue }
            if trackMatches(track, query: query) {
                exactMatches.append(track)
            } else {
                let artistLower = track.artist.lowercased()
                let artistCompact = artistLower.replacingOccurrences(of: " ", with: "")
                let artistHit = artistLower.contains(targetLower)
                    || (!targetCompact.isEmpty && artistCompact.contains(targetCompact))
                let albumHit = track.album?.lowercased().contains(targetLower) ?? false
                let titleHit = query.kind == .album && track.title.lowercased().contains(targetLower)
                if artistHit || albumHit || titleHit {
                    relatedMatches.append(track)
                }
            }
        }

        return exactMatches + relatedMatches
    }

    /// Extracts distinct albums from tracks belonging to `artistName` for the "Related Albums" shelf.
    public static func extractAlbums(from tracks: [Track], artistName: String) -> [MusicEntityQuery] {
        let artistQuery = MusicEntityQuery(kind: .artist, name: artistName)
        var seen: Set<String> = []
        var albums: [MusicEntityQuery] = []
        for track in tracks {
            guard trackMatches(track, query: artistQuery),
                  let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines),
                  isMeaningfulName(album) else { continue }
            let key = album.lowercased()
            guard seen.insert(key).inserted else { continue }
            albums.append(
                MusicEntityQuery(
                    kind: .album,
                    name: album,
                    secondaryArtist: artistName,
                    artworkURL: track.artworkURL
                )
            )
        }
        return albums
    }
}
