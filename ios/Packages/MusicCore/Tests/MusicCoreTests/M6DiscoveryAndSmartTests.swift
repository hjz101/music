import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M6MockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        HTTPBridgeResponse(statusCode: 200, headers: [:], body: "{}")
    }
}

@Suite("M6 Discovery & Smart Playlists Tests")
struct M6DiscoveryAndSmartTests {
    private static let discoveryPluginCode = """
    module.exports = {
      platform: "MockDiscover",
      version: "1.0.0",
      search: async function(q, page, type) { return { isEnd: true, data: [] }; },
      getTopLists: async function() {
        return [
          {
            title: "官方榜",
            data: [
              { id: "top-hot", title: "热歌榜", description: "每日更新", coverImg: "https://cdn.example/hot.jpg" }
            ]
          }
        ];
      },
      getTopListDetail: async function(item, page) {
        return {
          isEnd: true,
          musicList: [
            { id: "tr-1", title: "Top Song " + item.id, artist: "Top Artist" }
          ]
        };
      },
      getRecommendSheetsByTag: async function(tag, page) {
        return {
          isEnd: true,
          data: [
            { id: "sh-1", title: "午后轻音", artist: "编辑精选", worksNum: 24, artwork: "https://cdn.example/sh.jpg" }
          ]
        };
      }
    };
    """

    @Test("MusicFreePluginAdapter exposes topList and recommendSheets capabilities and fetches charts/sheets")
    func musicFreeTopListsAndRecommendSheets() async throws {
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-disc",
            code: Self.discoveryPluginCode,
            httpClient: M6MockHTTPClient(),
            userVariablesProvider: { [:] }
        )

        #expect(adapter.capabilities.contains(.topList))
        #expect(adapter.capabilities.contains(.recommendSheets))

        let groups = try await adapter.fetchTopLists()
        #expect(groups.count == 1)
        #expect(groups[0].title == "官方榜")
        #expect(groups[0].lists.first?.id == "top-hot")

        let detail = try await adapter.fetchTopListDetail(list: groups[0].lists[0], page: 1)
        #expect(detail.tracks.count == 1)
        #expect(detail.tracks[0].title == "Top Song top-hot")

        let sheets = try await adapter.fetchRecommendSheets(tag: nil, page: 1)
        #expect(sheets.playlists.count == 1)
        #expect(sheets.playlists[0].title == "午后轻音")
        #expect(sheets.playlists[0].worksNum == 24)
    }

    @Test("Smart playlists filter frequent-unfavorited, recent 7 days, local lossless, and top played")
    @MainActor
    func smartPlaylistComputation() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let now = Date()
        let favTrack = Track(id: "fav", sourceId: "mf", sourceKind: .plugin, title: "Fav", artist: "A")
        let unfavFrequent = Track(id: "u1", sourceId: "mf", sourceKind: .plugin, title: "Often", artist: "B")
        let oldTrack = Track(id: "old", sourceId: "mf", sourceKind: .plugin, title: "Old", artist: "C")
        let localFlac = Track(
            id: "lf1",
            sourceId: "local",
            sourceKind: .local,
            title: "Symphony",
            artist: "Orch",
            rawPayload: ["relativePath": .string("album/symphony.flac")]
        )

        store.toggleFavorite(favTrack)
        store.recordPlay(favTrack, at: now)
        store.recordPlay(favTrack, at: now)

        store.recordPlay(unfavFrequent, at: now.addingTimeInterval(-3600))
        store.recordPlay(unfavFrequent, at: now.addingTimeInterval(-1800))

        store.recordPlay(oldTrack, at: now.addingTimeInterval(-10 * 86_400))

        let smarts = store.computeSmartPlaylists(localTracks: [localFlac], downloadedRecords: [], now: now)
        let byKind = Dictionary(uniqueKeysWithValues: smarts.map { ($0.kind, $0.tracks) })

        #expect(byKind[.frequentNotFavorited]?.map(\.id) == ["u1"])
        #expect(Set(byKind[.recentSevenDays]?.map(\.id) ?? []) == ["fav", "u1"])
        #expect(byKind[.localLossless]?.map(\.id) == ["lf1"])
        #expect(byKind[.topPlayed]?.count == 3)
    }
}
