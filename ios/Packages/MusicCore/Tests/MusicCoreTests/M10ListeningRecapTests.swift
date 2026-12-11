import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M10.3 Listening Stats Period & Recap Poster")
struct M10ListeningRecapTests {
    @Test("computeListeningStats filters accurately across last7Days, last30Days, and allTime")
    @MainActor
    func periodFilteringAccuracy() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let store = LibraryStore(modelContext: ModelContext(container))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recentTrack = Track(id: "t1", sourceId: "mf-qq", sourceKind: .plugin, title: "晴天", artist: "周杰伦", duration: 240)
        let monthTrack = Track(id: "t2", sourceId: "local.single", sourceKind: .local, title: "富士山下", artist: "陈奕迅", duration: 260)
        let oldTrack = Track(id: "t3", sourceId: "dav-1", sourceKind: .webdav, title: "旧时光", artist: "李健", duration: 200)

        store.recordPlay(recentTrack, at: now.addingTimeInterval(-2 * 24 * 3600))
        store.recordPlay(recentTrack, at: now.addingTimeInterval(-1 * 24 * 3600))
        store.recordPlay(monthTrack, at: now.addingTimeInterval(-15 * 24 * 3600))
        store.recordPlay(oldTrack, at: now.addingTimeInterval(-60 * 24 * 3600))

        let stats7 = store.computeListeningStats(period: .last7Days, now: now)
        #expect(stats7.uniqueTrackCount == 1)
        #expect(stats7.totalPlays == 2)
        #expect(stats7.topTracks.first?.track.id == "t1")

        let stats30 = store.computeListeningStats(period: .last30Days, now: now)
        #expect(stats30.uniqueTrackCount == 2)
        #expect(stats30.totalPlays == 3)

        let statsAll = store.computeListeningStats(period: .allTime, now: now)
        #expect(statsAll.uniqueTrackCount == 3)
        #expect(statsAll.totalPlays == 4)
        #expect(statsAll.recapPersonaTag == "跨源探索者")
    }

    @Test("recapPersonaTag classifies local collector, repeat listener, cloud player, and empty state")
    func personaTagClassification() {
        let track = Track(id: "1", sourceId: "local.single", sourceKind: .local, title: "A", artist: "B")
        let empty = ListeningStats(totalPlays: 0, uniqueTrackCount: 0, totalListenSeconds: 0, topTracks: [], topArtists: [], sourceCounts: [:])
        #expect(empty.recapPersonaTag == "音乐旅人")

        let repeatHeavy = ListeningStats(
            totalPlays: 10,
            uniqueTrackCount: 4,
            totalListenSeconds: 1800,
            topTracks: [TopTrackStat(id: "k", track: track, playCount: 5, listenSeconds: 900)],
            topArtists: [],
            sourceCounts: [.plugin: 10]
        )
        #expect(repeatHeavy.recapPersonaTag == "单曲循环派")

        let localCollector = ListeningStats(
            totalPlays: 10,
            uniqueTrackCount: 8,
            totalListenSeconds: 1800,
            topTracks: [TopTrackStat(id: "k", track: track, playCount: 2, listenSeconds: 300)],
            topArtists: [],
            sourceCounts: [.local: 8, .plugin: 2]
        )
        #expect(localCollector.recapPersonaTag == "无损本地收藏家")

        let cloudPlayer = ListeningStats(
            totalPlays: 10,
            uniqueTrackCount: 8,
            totalListenSeconds: 1800,
            topTracks: [TopTrackStat(id: "k", track: track, playCount: 2, listenSeconds: 300)],
            topArtists: [],
            sourceCounts: [.webdav: 6, .plugin: 4]
        )
        #expect(cloudPlayer.recapPersonaTag == "私有云曲库玩家")
    }
}
