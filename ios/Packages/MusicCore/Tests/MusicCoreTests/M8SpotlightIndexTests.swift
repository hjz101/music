import Foundation
import Testing
@testable import MusicCore

@Suite("M8.2 CoreSpotlight Index Builder")
struct M8SpotlightIndexTests {
    @Test("Track and playlist identifiers round-trip with Unicode, slashes, and colons")
    func identifierRoundTrip() {
        let targets: [SpotlightTarget] = [
            .track(sourceId: "mf-qq", trackId: "123456"),
            .track(sourceId: "webdav-nas-1", trackId: "/音乐/周杰伦/晴天 (Live).flac"),
            .track(sourceId: "local::folder", trackId: "a::b::c?x=1&y=2"),
            .playlist(playlistId: "pl-中文-001/test")
        ]

        for target in targets {
            let encoded = SpotlightIndexBuilder.encodeIdentifier(for: target)
            #expect(SpotlightIndexBuilder.parseIdentifier(encoded) == target)
        }

        // Malformed / unknown identifiers return nil cleanly
        #expect(SpotlightIndexBuilder.parseIdentifier("") == nil)
        #expect(SpotlightIndexBuilder.parseIdentifier("musicapp.spotlight.track.") == nil)
        #expect(SpotlightIndexBuilder.parseIdentifier("musicapp.spotlight.track.onlyone") == nil)
        #expect(SpotlightIndexBuilder.parseIdentifier("musicapp.spotlight.track.a.b.c") == nil)
        #expect(SpotlightIndexBuilder.parseIdentifier("musicapp.spotlight.playlist.") == nil)
        #expect(SpotlightIndexBuilder.parseIdentifier("unknown.prefix.abc") == nil)
    }

    @Test("buildDescriptors deduplicates favorites over local tracks and enforces caps")
    func deduplicationAndCaps() {
        let shared = Track(
            id: "local-1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "七里香",
            artist: "周杰伦",
            album: "七里香"
        )
        let localOnly = Track(
            id: "local-2",
            sourceId: "local.single",
            sourceKind: .local,
            title: "夜曲",
            artist: "周杰伦",
            album: "十一月的萧邦"
        )
        let extraLocal = Track(
            id: "local-3",
            sourceId: "local.single",
            sourceKind: .local,
            title: "青花瓷",
            artist: "周杰伦"
        )
        let playlists = [
            SpotlightPlaylistSnapshot(id: "p1", name: "开车必听", tracks: [shared, localOnly]),
            SpotlightPlaylistSnapshot(id: "p1", name: "重复ID应忽略", tracks: []),
            SpotlightPlaylistSnapshot(id: "p2", name: "深夜民谣", tracks: [extraLocal])
        ]

        let descriptors = SpotlightIndexBuilder.buildDescriptors(
            favorites: [shared],
            localTracks: [shared, localOnly, extraLocal],
            playlists: playlists,
            maxTracks: 2,
            maxPlaylists: 1
        )

        let trackDescs = descriptors.filter { !$0.isPlaylist }
        let playlistDescs = descriptors.filter { $0.isPlaylist }

        #expect(trackDescs.count == 2)
        #expect(trackDescs[0].title == "七里香")
        #expect(trackDescs[0].subtitle.contains("收藏"))
        #expect(trackDescs[1].title == "夜曲")
        #expect(trackDescs[1].subtitle.contains("本地音乐"))

        #expect(playlistDescs.count == 1)
        #expect(playlistDescs[0].title == "开车必听")
        #expect(playlistDescs[0].keywords.contains("周杰伦"))
        #expect(playlistDescs[0].keywords.contains("七里香"))
        #expect(SpotlightIndexBuilder.parseIdentifier(playlistDescs[0].uniqueIdentifier) == .playlist(playlistId: "p1"))
    }
}
