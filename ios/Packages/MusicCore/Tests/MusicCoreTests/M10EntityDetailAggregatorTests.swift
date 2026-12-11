import Foundation
import Testing
@testable import MusicCore

@Suite("M10.2 Cross-Source Artist & Album Entity Aggregator")
struct M10EntityDetailAggregatorTests {
    @Test("splitArtistNames handles slashes, Chinese commas, ampersands, and feat. cleanly")
    func splitsMultiArtistNames() {
        #expect(EntityDetailAggregator.splitArtistNames("周杰伦 / 费玉清") == ["周杰伦", "费玉清"])
        #expect(EntityDetailAggregator.splitArtistNames("Adele & Ed Sheeran") == ["Adele", "Ed Sheeran"])
        #expect(EntityDetailAggregator.splitArtistNames("林俊杰、蔡卓妍") == ["林俊杰", "蔡卓妍"])
        #expect(EntityDetailAggregator.splitArtistNames("Daft Punk feat. Pharrell Williams") == ["Daft Punk", "Pharrell Williams"])
        #expect(EntityDetailAggregator.primaryArtistName(from: "周杰伦 / 梁心颐") == "周杰伦")
        #expect(!EntityDetailAggregator.isMeaningfulName("未知歌手"))
        #expect(!EntityDetailAggregator.isMeaningfulName("   "))
        #expect(EntityDetailAggregator.isMeaningfulName("周杰伦"))
    }

    @Test("matchLocalLibrary aggregates across favorites, local, playlists, and history with deduplication")
    func aggregatesLibraryAcrossCollections() {
        let fav = Track(id: "1", sourceId: "mf-qq", sourceKind: .plugin, title: "千里之外", artist: "周杰伦 / 费玉清", album: "依然范特西")
        let localDup = fav
        let localOnly = Track(id: "2", sourceId: "local.single", sourceKind: .local, title: "晴天", artist: "周杰伦", album: "叶惠美")
        let playlistTrack = Track(id: "3", sourceId: "mf-wy", sourceKind: .plugin, title: "夜曲", artist: "周杰伦", album: "十一月的萧邦")
        let otherArtist = Track(id: "4", sourceId: "mf-wy", sourceKind: .plugin, title: "富士山下", artist: "陈奕迅", album: "What's Going On...?")

        let artistQuery = MusicEntityQuery(kind: .artist, name: "周杰伦")
        let matched = EntityDetailAggregator.matchLocalLibrary(
            query: artistQuery,
            favorites: [fav],
            localTracks: [localDup, localOnly],
            playlists: [[playlistTrack, otherArtist]],
            playHistory: [fav, otherArtist]
        )

        #expect(matched.map(\.id) == ["1", "2", "3"])

        let albums = EntityDetailAggregator.extractAlbums(from: matched, artistName: "周杰伦")
        #expect(albums.map(\.name) == ["依然范特西", "叶惠美", "十一月的萧邦"])

        let albumQuery = MusicEntityQuery(kind: .album, name: "叶惠美", secondaryArtist: "周杰伦")
        let albumMatched = EntityDetailAggregator.matchLocalLibrary(
            query: albumQuery,
            favorites: [fav],
            localTracks: [localOnly],
            playlists: [[playlistTrack]],
            playHistory: []
        )
        #expect(albumMatched.map(\.id) == ["2"])
    }

    @Test("filterAndDeduplicateOnlineTracks excludes library duplicates and prioritizes exact matches")
    func filtersOnlineResults() {
        let query = MusicEntityQuery(kind: .artist, name: "周杰伦")
        let existing: Set<String> = ["mf-qq::1"]

        let dup = Track(id: "1", sourceId: "mf-qq", sourceKind: .plugin, title: "晴天", artist: "周杰伦")
        let exact = Track(id: "2", sourceId: "mf-wy", sourceKind: .plugin, title: "稻香", artist: "周杰伦")
        let collab = Track(id: "3", sourceId: "mf-wy", sourceKind: .plugin, title: "珊瑚海", artist: "周杰伦 / 梁心颐")
        let unrelated = Track(id: "4", sourceId: "mf-wy", sourceKind: .plugin, title: "随机曲", artist: "其他人")

        let result = EntityDetailAggregator.filterAndDeduplicateOnlineTracks(
            [dup, unrelated, collab, exact, exact],
            for: query,
            excluding: existing
        )
        #expect(result.map(\.id) == ["3", "2"])
    }
}
