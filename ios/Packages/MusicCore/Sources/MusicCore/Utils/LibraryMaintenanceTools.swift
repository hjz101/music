import Foundation

// MARK: - Shared Normalization

public enum TrackNormalization {
    public static func normalizeTitle(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Strip bracketed version/feat/quality suffixes commonly appended across platforms.
        let patterns = [
            "\\s*[\\(（\\[【][^\\)）\\]】]*(?:live|remix|feat\\.?|ft\\.?|featuring|remaster(?:ed)?|acoustic|demo|ver\\.?|version|纯音乐|伴奏|dj|explicit|clean|hq|sq|flac|hi-?res)[^\\)）\\]】]*[\\)）\\]】]",
            "\\s+-\\s+(?:live|remix|remaster(?:ed)?|single|radio edit).*$"
        ]
        for pattern in patterns {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return stripPunctuationAndWhitespace(s)
    }

    public static func normalizePrimaryArtist(_ raw: String) -> String {
        let primary = EntityDetailAggregator.primaryArtistName(from: raw)
        guard EntityDetailAggregator.isMeaningfulName(primary) else { return "" }
        return stripPunctuationAndWhitespace(primary.lowercased())
    }

    public static func contentSignature(for track: Track) -> String? {
        let title = normalizeTitle(track.title)
        let artist = normalizePrimaryArtist(track.artist)
        guard !title.isEmpty, !artist.isEmpty else { return nil }
        return "\(title)::\(artist)"
    }

    public static func stripPunctuationAndWhitespace(_ raw: String) -> String {
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

// MARK: - Duplicate Scanner

public struct DuplicateTrackOccurrence: Identifiable, Equatable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let locations: [String]
    public let qualityScore: Int

    public init(track: Track, locations: [String], qualityScore: Int) {
        self.track = track
        self.locations = locations
        self.qualityScore = qualityScore
    }
}

public struct DuplicateTrackGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayTitle: String
    public let displayArtist: String
    public let items: [DuplicateTrackOccurrence]
    public let recommendedPrimaryId: String

    public init(
        id: String,
        displayTitle: String,
        displayArtist: String,
        items: [DuplicateTrackOccurrence],
        recommendedPrimaryId: String
    ) {
        self.id = id
        self.displayTitle = displayTitle
        self.displayArtist = displayArtist
        self.items = items
        self.recommendedPrimaryId = recommendedPrimaryId
    }
}

public enum LibraryDuplicateScanner {
    public static func scan(
        favorites: [Track],
        playlists: [(name: String, tracks: [Track])],
        localTracks: [Track] = [],
        downloadedKeys: Set<String> = [],
        durationToleranceSeconds: TimeInterval = 12.0
    ) -> [DuplicateTrackGroup] {
        struct TrackBucket {
            let track: Track
            var locations: [String]
        }

        var byTrackKey: [String: TrackBucket] = [:]
        func register(_ track: Track, location: String) {
            let key = "\(track.sourceId)::\(track.id)"
            if var existing = byTrackKey[key] {
                if !existing.locations.contains(location) {
                    existing.locations.append(location)
                }
                byTrackKey[key] = existing
            } else {
                byTrackKey[key] = TrackBucket(track: track, locations: [location])
            }
        }

        for t in favorites { register(t, location: "我喜欢") }
        for pl in playlists {
            for t in pl.tracks { register(t, location: "歌单：\(pl.name)") }
        }
        for t in localTracks { register(t, location: "本地音乐") }

        var bySignature: [String: [TrackBucket]] = [:]
        for bucket in byTrackKey.values {
            guard let sig = TrackNormalization.contentSignature(for: bucket.track) else { continue }
            bySignature[sig, default: []].append(bucket)
        }

        var groups: [DuplicateTrackGroup] = []
        for (sig, rawBuckets) in bySignature where rawBuckets.count >= 2 {
            // Sort deterministically (known durations first, then track key) so clustering never depends on Dictionary hash seed.
            let buckets = rawBuckets.sorted { lhs, rhs in
                let lHasDur = (lhs.track.duration ?? 0) > 0
                let rHasDur = (rhs.track.duration ?? 0) > 0
                if lHasDur != rHasDur { return lHasDur }
                return "\(lhs.track.sourceId)::\(lhs.track.id)" < "\(rhs.track.sourceId)::\(rhs.track.id)"
            }
            // Sub-cluster by duration tolerance when durations are known, avoiding intro/full-song collisions.
            var clusters: [[TrackBucket]] = []
            for bucket in buckets {
                let dur = bucket.track.duration
                if let idx = clusters.firstIndex(where: { cluster in
                    cluster.allSatisfy { other in
                        guard let d1 = dur, d1 > 0, let d2 = other.track.duration, d2 > 0 else {
                            return true
                        }
                        return abs(d1 - d2) <= durationToleranceSeconds
                    }
                }) {
                    clusters[idx].append(bucket)
                } else {
                    clusters.append([bucket])
                }
            }

            for (clusterIdx, cluster) in clusters.enumerated() where cluster.count >= 2 {
                let occurrences: [DuplicateTrackOccurrence] = cluster.map { bucket in
                    let key = "\(bucket.track.sourceId)::\(bucket.track.id)"
                    let score = qualityScore(
                        for: bucket.track,
                        trackKey: key,
                        locationsCount: bucket.locations.count,
                        downloadedKeys: downloadedKeys
                    )
                    return DuplicateTrackOccurrence(
                        track: bucket.track,
                        locations: bucket.locations,
                        qualityScore: score
                    )
                }.sorted { lhs, rhs in
                    if lhs.qualityScore != rhs.qualityScore {
                        return lhs.qualityScore > rhs.qualityScore
                    }
                    return lhs.id < rhs.id
                }

                guard let primary = occurrences.first else { continue }
                groups.append(DuplicateTrackGroup(
                    id: "\(sig)#\(clusterIdx)",
                    displayTitle: primary.track.title,
                    displayArtist: primary.track.artist,
                    items: occurrences,
                    recommendedPrimaryId: primary.id
                ))
            }
        }

        return groups.sorted { lhs, rhs in
            if lhs.items.count != rhs.items.count { return lhs.items.count > rhs.items.count }
            return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
        }
    }

    private static func qualityScore(
        for track: Track,
        trackKey: String,
        locationsCount: Int,
        downloadedKeys: Set<String>
    ) -> Int {
        var score = locationsCount * 3
        if track.sourceKind == .local { score += 40 }
        if downloadedKeys.contains(trackKey) { score += 30 }
        if track.artworkURL != nil { score += 12 }
        if let album = track.album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            score += 8
        }
        if let dur = track.duration, dur > 0 { score += 5 }
        return score
    }
}

// MARK: - Playlist Set Operations

public enum PlaylistSetOperation: String, CaseIterable, Identifiable, Sendable {
    case union
    case intersection
    case difference

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .union: return "合并（并集）"
        case .intersection: return "交集（共有）"
        case .difference: return "差集（排除）"
        }
    }
}

public enum PlaylistMatchMode: String, CaseIterable, Identifiable, Sendable {
    case normalizedTitleArtist
    case exactTrackKey

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .normalizedTitleArtist: return "按歌名与歌手（跨源识别）"
        case .exactTrackKey: return "仅同源同 ID 精确匹配"
        }
    }
}

public enum PlaylistSetOperations {
    public static func compute(
        operation: PlaylistSetOperation,
        playlists: [[Track]],
        matchMode: PlaylistMatchMode = .normalizedTitleArtist
    ) -> [Track] {
        guard !playlists.isEmpty else { return [] }

        switch operation {
        case .union:
            var seen = Set<String>()
            var result: [Track] = []
            for list in playlists {
                for track in list {
                    let key = matchKey(for: track, mode: matchMode)
                    if seen.insert(key).inserted {
                        result.append(track)
                    }
                }
            }
            return result

        case .intersection:
            guard let first = playlists.first else { return [] }
            let otherSets: [Set<String>] = playlists.dropFirst().map { list in
                Set(list.map { matchKey(for: $0, mode: matchMode) })
            }
            var seen = Set<String>()
            var result: [Track] = []
            for track in first {
                let key = matchKey(for: track, mode: matchMode)
                guard seen.insert(key).inserted else { continue }
                if otherSets.allSatisfy({ $0.contains(key) }) {
                    result.append(track)
                }
            }
            return result

        case .difference:
            guard let base = playlists.first else { return [] }
            var excluded = Set<String>()
            for list in playlists.dropFirst() {
                for track in list {
                    excluded.insert(matchKey(for: track, mode: matchMode))
                }
            }
            var seen = Set<String>()
            var result: [Track] = []
            for track in base {
                let key = matchKey(for: track, mode: matchMode)
                if !excluded.contains(key) && seen.insert(key).inserted {
                    result.append(track)
                }
            }
            return result
        }
    }

    private static func matchKey(for track: Track, mode: PlaylistMatchMode) -> String {
        switch mode {
        case .exactTrackKey:
            return "\(track.sourceId)::\(track.id)"
        case .normalizedTitleArtist:
            return TrackNormalization.contentSignature(for: track) ?? "\(track.sourceId)::\(track.id)"
        }
    }
}

// MARK: - Filename Smart Tag Parser

public struct ParsedFilenameMetadata: Equatable, Sendable {
    public let title: String
    public let artist: String?
    public let album: String?

    public init(title: String, artist: String?, album: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
    }
}

public enum FilenameMetadataParser {
    private static let strippableExtensions: Set<String> = LocalLibraryManager.supportedExtensions
        .union(["lrc", "ogg", "opus", "wma", "ape", "dsf", "dff"])

    public static func parse(filename: String, swapArtistTitle: Bool = false) -> ParsedFilenameMetadata? {
        let lastComponent = (filename as NSString).lastPathComponent
        let ext = (lastComponent as NSString).pathExtension.lowercased()
        var stem: String
        if !ext.isEmpty && strippableExtensions.contains(ext) {
            stem = (lastComponent as NSString).deletingPathExtension
        } else {
            stem = lastComponent
        }
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return nil }

        // Strip trailing audio quality / format badges.
        let noisePattern = "\\s*[\\[【\\(（][^\\]】\\)）]*(?:flac|alac|wav|mp3|aac|hi-?res|sq|hq|320k(?:bps)?|128k(?:bps)?|24bit|16bit|44\\.1khz|48khz|96khz|无损)[^\\]】\\)）]*[\\]】\\)）]"
        stem = stem.replacingOccurrences(of: noisePattern, with: "", options: [.regularExpression, .caseInsensitive])

        // Strip leading track numbers like "01. ", "01 - ", "01_", "(01) ".
        let trackNumPattern = "^(?:\\(?\\d{1,3}\\)?\\s*[\\._\\-、]\\s*|\\d{1,2}\\s+)"
        stem = stem.replacingOccurrences(of: trackNumPattern, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !stem.isEmpty else { return nil }

        // Normalize dash separators surrounded by whitespace.
        let normalized = stem.replacingOccurrences(of: "\\s+[—–-]\\s+", with: " | ", options: .regularExpression)
        let parts = normalized
            .components(separatedBy: " | ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if parts.count >= 3 {
            let first = parts[0]
            let second = parts[1]
            let rest = parts.dropFirst(2).joined(separator: " - ")
            if swapArtistTitle {
                return ParsedFilenameMetadata(title: first, artist: rest, album: second)
            }
            return ParsedFilenameMetadata(title: rest, artist: first, album: second)
        } else if parts.count == 2 {
            if swapArtistTitle {
                return ParsedFilenameMetadata(title: parts[0], artist: parts[1], album: nil)
            }
            return ParsedFilenameMetadata(title: parts[1], artist: parts[0], album: nil)
        } else {
            // Fallback: underscore-separated "Artist_Title" when no spaces exist.
            if !stem.contains(" "), stem.contains("_") {
                let uParts = stem.split(separator: "_", maxSplits: 1).map(String.init)
                if uParts.count == 2, !uParts[0].isEmpty, !uParts[1].isEmpty {
                    return swapArtistTitle
                        ? ParsedFilenameMetadata(title: uParts[0], artist: uParts[1], album: nil)
                        : ParsedFilenameMetadata(title: uParts[1], artist: uParts[0], album: nil)
                }
            }
            return ParsedFilenameMetadata(title: stem, artist: nil, album: nil)
        }
    }

    public static func sourceFilename(for track: Track) -> String {
        if let rel = track.rawPayload?["relativePath"]?.stringValue, !rel.isEmpty {
            return (rel as NSString).lastPathComponent
        }
        if let name = track.rawPayload?["fileName"]?.stringValue, !name.isEmpty {
            return (name as NSString).lastPathComponent
        }
        return track.title
    }
}

// MARK: - Cross-Source Track Migration

public struct TrackMigrationCandidate: Identifiable, Equatable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let providerName: String
    public let confidenceScore: Double

    public init(track: Track, providerName: String, confidenceScore: Double) {
        self.track = track
        self.providerName = providerName
        self.confidenceScore = confidenceScore
    }
}

public enum TrackSourceMigrator {
    public static func isTrackSourceUnavailable(
        _ track: Track,
        enabledPluginIds: Set<String>,
        remoteSourceIds: Set<String>
    ) -> Bool {
        switch track.sourceKind {
        case .local, .podcast:
            return false
        case .webdav, .opensubsonic, .jellyfin, .plex:
            return !remoteSourceIds.contains(track.sourceId)
        case .plugin:
            return !enabledPluginIds.contains(track.sourceId)
        }
    }

    public static func scoreCandidate(_ candidate: Track, for original: Track) -> Double {
        if candidate.sourceId == original.sourceId && candidate.id == original.id {
            return -1
        }
        let origTitle = TrackNormalization.normalizeTitle(original.title)
        let candTitle = TrackNormalization.normalizeTitle(candidate.title)
        guard !origTitle.isEmpty, !candTitle.isEmpty else { return 0 }

        var score: Double = 0
        if origTitle == candTitle {
            score += 50
        } else if candTitle.contains(origTitle) || origTitle.contains(candTitle) {
            score += 28
        } else {
            return 0
        }

        let origArtist = TrackNormalization.normalizePrimaryArtist(original.artist)
        let candArtist = TrackNormalization.normalizePrimaryArtist(candidate.artist)
        if !origArtist.isEmpty && !candArtist.isEmpty {
            if origArtist == candArtist {
                score += 35
            } else if candArtist.contains(origArtist) || origArtist.contains(candArtist) {
                score += 20
            }
        }

        if let d1 = original.duration, d1 > 0, let d2 = candidate.duration, d2 > 0 {
            let diff = abs(d1 - d2)
            if diff <= 3 {
                score += 15
            } else if diff <= 8 {
                score += 8
            } else if diff > 25 {
                score -= 20
            }
        }
        return max(0, min(100, score))
    }

    public static func findAlternatives(
        for track: Track,
        providers: [any MusicSourceProvider],
        maxPerProvider: Int = 6
    ) async -> [TrackMigrationCandidate] {
        let queryArtist = EntityDetailAggregator.isMeaningfulName(track.artist)
            ? EntityDetailAggregator.primaryArtistName(from: track.artist)
            : ""
        let query = [track.title, queryArtist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !query.isEmpty, !providers.isEmpty else { return [] }

        let allCandidates: [TrackMigrationCandidate] = await withTaskGroup(of: [TrackMigrationCandidate].self) { group in
            for provider in providers {
                let providerName = provider.displayName
                group.addTask {
                    guard let page = try? await provider.search(query: query, page: 1, type: .music) else {
                        return []
                    }
                    return page.tracks.prefix(maxPerProvider).compactMap { candidate in
                        let score = scoreCandidate(candidate, for: track)
                        guard score >= 35 else { return nil }
                        return TrackMigrationCandidate(
                            track: candidate,
                            providerName: providerName,
                            confidenceScore: score
                        )
                    }
                }
            }
            var collected: [TrackMigrationCandidate] = []
            for await batch in group {
                collected.append(contentsOf: batch)
            }
            return collected
        }

        var bestById: [String: TrackMigrationCandidate] = [:]
        for item in allCandidates {
            if let existing = bestById[item.id] {
                if item.confidenceScore > existing.confidenceScore {
                    bestById[item.id] = item
                }
            } else {
                bestById[item.id] = item
            }
        }
        return bestById.values
            .sorted { lhs, rhs in
                if lhs.confidenceScore != rhs.confidenceScore {
                    return lhs.confidenceScore > rhs.confidenceScore
                }
                return lhs.id < rhs.id
            }
            .prefix(12)
            .map { $0 }
    }
}
