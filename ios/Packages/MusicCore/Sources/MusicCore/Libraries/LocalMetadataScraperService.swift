import Foundation

public struct ScrapedTrackMetadata: Identifiable, Equatable, Sendable {
    public let id: String
    public let localTrack: Track
    public let matchedTitle: String
    public let matchedArtist: String
    public let matchedAlbum: String?
    public let artworkURL: URL?
    public let matchedPlatform: PlatformCode
    public let matchedRemoteTrack: Track
    public let confidenceScore: Double

    public init(
        localTrack: Track,
        matchedTitle: String,
        matchedArtist: String,
        matchedAlbum: String?,
        artworkURL: URL?,
        matchedPlatform: PlatformCode,
        matchedRemoteTrack: Track,
        confidenceScore: Double
    ) {
        self.id = "\(localTrack.sourceId)::\(localTrack.id)"
        self.localTrack = localTrack
        self.matchedTitle = matchedTitle
        self.matchedArtist = matchedArtist
        self.matchedAlbum = matchedAlbum
        self.artworkURL = artworkURL
        self.matchedPlatform = matchedPlatform
        self.matchedRemoteTrack = matchedRemoteTrack
        self.confidenceScore = confidenceScore
    }
}

/// Automatically matches local audio tracks against official online catalogs (NetEase / QQ / Kugou)
/// to scrape clean titles, artists, albums, high-res cover artwork, and synced lyrics.
public struct LocalMetadataScraperService: Sendable {
    public init() {}

    public func scrapeMetadata(
        for localTrack: Track,
        platforms: [PlatformCode] = [.wy, .tx, .kg]
    ) async -> ScrapedTrackMetadata? {
        let query = buildQuery(for: localTrack)
        guard !query.isEmpty else { return nil }

        var allCandidates: [(platform: PlatformCode, track: Track, score: Double)] = []
        await withTaskGroup(of: [(PlatformCode, Track)].self) { group in
            for plat in platforms {
                group.addTask {
                    let provider = OfficialCatalogProvider(platform: plat)
                    guard let page = try? await provider.search(query: query, page: 1) else {
                        return []
                    }
                    return page.tracks.prefix(6).map { (plat, $0) }
                }
            }
            for await batch in group {
                for (plat, candidate) in batch {
                    var score = LyricMatcher.scoreCandidateTrack(target: localTrack, candidate: candidate)
                    if candidate.artworkURL != nil { score += 10 }
                    if let alb = candidate.album, EntityDetailAggregator.isMeaningfulName(alb) { score += 5 }
                    allCandidates.append((plat, candidate, score))
                }
            }
        }

        guard let best = allCandidates.max(by: { $0.score < $1.score }), best.score >= 45 else {
            return nil
        }
        return ScrapedTrackMetadata(
            localTrack: localTrack,
            matchedTitle: best.track.title,
            matchedArtist: best.track.artist,
            matchedAlbum: best.track.album,
            artworkURL: best.track.artworkURL,
            matchedPlatform: best.platform,
            matchedRemoteTrack: best.track,
            confidenceScore: min(100, max(0, best.score))
        )
    }

    public func fetchLyricPayload(for scraped: ScrapedTrackMetadata) async -> LyricPayload? {
        let provider = OfficialCatalogProvider(platform: scraped.matchedPlatform)
        return try? await provider.fetchLyric(track: scraped.matchedRemoteTrack)
    }

    private func buildQuery(for track: Track) -> String {
        let rawFilename = FilenameMetadataParser.sourceFilename(for: track)
        if !EntityDetailAggregator.isMeaningfulName(track.artist),
           let inferred = FilenameMetadataParser.parse(filename: rawFilename) {
            if let artist = inferred.artist, !artist.isEmpty {
                return "\(inferred.title) \(artist)"
            }
            return inferred.title
        }
        return LyricMatcher.buildSearchQuery(for: track)
    }
}
