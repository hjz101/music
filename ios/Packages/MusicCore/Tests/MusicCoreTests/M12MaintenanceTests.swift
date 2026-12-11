import Foundation
import Testing
@testable import MusicCore

@Suite("M12.3 Duplicates, Playlist Set Ops, Filename Tags & Source Migration")
struct M12MaintenanceTests {
    private func makeTrack(
        id: String,
        sourceId: String = "src.a",
        kind: SourceKind = .plugin,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = 240,
        artwork: URL? = nil
    ) -> Track {
        Track(
            id: id,
            sourceId: sourceId,
            sourceKind: kind,
            platformCode: kind == .plugin ? .tx : nil,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artwork,
            duration: duration
        )
    }

    private final class StubSearchProvider: MusicSourceProvider, @unchecked Sendable {
        let sourceId: String
        let displayName: String
        let capabilities: SourceCapabilities = [.search]
        let results: [Track]

        init(sourceId: String, displayName: String, results: [Track]) {
            self.sourceId = sourceId
            self.displayName = displayName
            self.results = results
        }

        func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
            SearchPage(tracks: results, isEnd: true)
        }

        func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
            throw URLError(.unsupportedURL)
        }

        func fetchLyric(track: Track) async throws -> LyricPayload? {
            nil
        }
    }

    @Test("Duplicate scanner groups cross-source matches, respects duration tolerance, and prefers local/downloaded primary")
    func duplicateScannerBehavior() {
        let online = makeTrack(id: "1", sourceId: "plugin.a", title: "晴天 (Live)", artist: "周杰伦", duration: 269)
        let local = makeTrack(id: "loc1", sourceId: "local.single", kind: .local, title: "晴天", artist: "周杰伦", album: "叶惠美", duration: 270)
        let shortIntro = makeTrack(id: "2", sourceId: "plugin.b", title: "晴天", artist: "周杰伦", duration: 45)
        let other = makeTrack(id: "3", sourceId: "plugin.a", title: "稻香", artist: "周杰伦", duration: 223)

        let groups = LibraryDuplicateScanner.scan(
            favorites: [online, shortIntro, other],
            playlists: [(name: "华语经典", tracks: [online])],
            localTracks: [local]
        )

        #expect(groups.count == 1)
        let group = try! #require(groups.first)
        #expect(group.items.count == 2)
        #expect(group.recommendedPrimaryId == "local.single::loc1")
        #expect(!group.items.map(\.track.id).contains("2"))
    }

    @Test("Playlist set operations compute union, intersection, and difference across sources")
    func playlistSetOperations() {
        let a1 = makeTrack(id: "1", sourceId: "p1", title: "青花瓷", artist: "周杰伦")
        let a2 = makeTrack(id: "2", sourceId: "p1", title: "夜曲", artist: "周杰伦")
        let b1 = makeTrack(id: "99", sourceId: "p2", title: "青花瓷 (Remastered)", artist: "周杰伦")
        let b3 = makeTrack(id: "3", sourceId: "p2", title: "七里香", artist: "周杰伦")

        let union = PlaylistSetOperations.compute(operation: .union, playlists: [[a1, a2], [b1, b3]])
        #expect(union.map(\.title) == ["青花瓷", "夜曲", "七里香"])

        let inter = PlaylistSetOperations.compute(operation: .intersection, playlists: [[a1, a2], [b1, b3]])
        #expect(inter.map(\.id) == ["1"])

        let diff = PlaylistSetOperations.compute(operation: .difference, playlists: [[a1, a2], [b1, b3]])
        #expect(diff.map(\.id) == ["2"])

        let exactInter = PlaylistSetOperations.compute(
            operation: .intersection,
            playlists: [[a1, a2], [b1, b3]],
            matchMode: .exactTrackKey
        )
        #expect(exactInter.isEmpty)
    }

    @Test("Filename metadata parser handles track numbers, quality badges, 2/3-part dashes, and swap mode")
    func filenameMetadataParser() {
        let p1 = FilenameMetadataParser.parse(filename: "01. 周杰伦 - 晴天 [FLAC].flac")
        #expect(p1 == ParsedFilenameMetadata(title: "晴天", artist: "周杰伦", album: nil))

        let p2 = FilenameMetadataParser.parse(filename: "03 - Jay Chou - Fantasy - 爱在西元前 (320kbps).mp3")
        #expect(p2 == ParsedFilenameMetadata(title: "爱在西元前", artist: "Jay Chou", album: "Fantasy"))

        let p3 = FilenameMetadataParser.parse(filename: "晴天 - 周杰伦.m4a", swapArtistTitle: true)
        #expect(p3 == ParsedFilenameMetadata(title: "晴天", artist: "周杰伦", album: nil))

        let p4 = FilenameMetadataParser.parse(filename: "05_TaylorSwift_Style.flac")
        #expect(p4 == ParsedFilenameMetadata(title: "Style", artist: "TaylorSwift", album: nil))
    }

    @Test("Source migrator detects unavailable tracks and ranks high-confidence cross-source alternatives")
    func sourceMigratorRanking() async {
        let dead = makeTrack(id: "old1", sourceId: "dead.plugin", title: "晴天", artist: "周杰伦", duration: 269)
        #expect(TrackSourceMigrator.isTrackSourceUnavailable(dead, enabledPluginIds: ["live.a"], remoteSourceIds: []))
        #expect(!TrackSourceMigrator.isTrackSourceUnavailable(dead, enabledPluginIds: ["dead.plugin"], remoteSourceIds: []))

        let exactMatch = makeTrack(id: "new1", sourceId: "live.a", title: "晴天", artist: "周杰伦", duration: 270)
        let coverMatch = makeTrack(id: "new2", sourceId: "live.b", title: "晴天 (翻唱)", artist: "路人甲", duration: 268)
        let unrelated = makeTrack(id: "new3", sourceId: "live.b", title: "稻香", artist: "周杰伦", duration: 223)

        let pA = StubSearchProvider(sourceId: "live.a", displayName: "源A", results: [exactMatch])
        let pB = StubSearchProvider(sourceId: "live.b", displayName: "源B", results: [coverMatch, unrelated])

        let candidates = await TrackSourceMigrator.findAlternatives(for: dead, providers: [pA, pB])
        #expect(candidates.count == 2)
        #expect(candidates.first?.track.id == "new1")
        #expect((candidates.first?.confidenceScore ?? 0) >= 95)
    }
}
