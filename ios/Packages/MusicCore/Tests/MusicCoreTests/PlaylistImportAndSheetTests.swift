import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class SheetHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try await handler(request)
    }
}

private func loadMusicFreeFixture(filePath: String = #filePath) throws -> String {
    let root = URL(fileURLWithPath: filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("shared/fixtures/mock-musicfree.js"), encoding: .utf8)
}

@Suite("M2 Playlist Search & Import")
struct PlaylistImportAndSheetTests {
    @Test func searchSheetsReturnsPaginatedRemotePlaylists() async throws {
        let code = try loadMusicFreeFixture()
        let client = SheetHTTPClient { req in
            if req.url.path == "/sheets" {
                let body = """
                {
                  "isEnd": false,
                  "items": [
                    {
                      "id": "sheet_1",
                      "title": "华语精选",
                      "artist": "编辑部",
                      "artwork": "https://img.test/s1.jpg",
                      "worksNum": 42,
                      "playCount": 12000,
                      "description": "经典合集"
                    }
                  ]
                }
                """
                return HTTPBridgeResponse(statusCode: 200, body: body)
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-qq",
            code: code,
            httpClient: client,
            userVariablesProvider: { [:] }
        )

        #expect(adapter.capabilities.contains(.sheetDetail))
        #expect(adapter.capabilities.contains(.importSheet))

        let page = try await adapter.searchSheets(query: "华语", page: 1)
        #expect(page.isEnd == false)
        #expect(page.playlists.count == 1)
        #expect(page.playlists[0].id == "sheet_1")
        #expect(page.playlists[0].title == "华语精选")
        #expect(page.playlists[0].worksNum == 42)
        #expect(page.playlists[0].platformCode == .tx)
    }

    @Test func fetchPlaylistDetailLoadsTracksAndInheritsPlatformCode() async throws {
        let code = try loadMusicFreeFixture()
        let client = SheetHTTPClient { req in
            if req.url.path == "/sheet-detail" {
                let body = """
                {
                  "isEnd": true,
                  "musicList": [
                    { "id": "s1", "songmid": "mid_s1", "title": "夜曲", "artist": "周杰伦" },
                    { "id": "s2", "title": "稻香", "artist": "周杰伦" }
                  ]
                }
                """
                return HTTPBridgeResponse(statusCode: 200, body: body)
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-qq",
            code: code,
            httpClient: client,
            userVariablesProvider: { [:] }
        )
        let sheet = RemotePlaylist(
            id: "sheet_1",
            sourceId: "mf-qq",
            platformCode: .tx,
            title: "华语精选"
        )
        let detail = try await adapter.fetchPlaylistDetail(sheet: sheet, page: 1)
        #expect(detail.isEnd == true)
        #expect(detail.tracks.count == 2)
        #expect(detail.tracks[0].platformCode == .tx)
        #expect(detail.tracks[0].resolverSongId == "mid_s1")
        #expect(detail.tracks[1].platformCode == .tx)
    }

    @Test func importMusicSheetNormalizesArrayAndObjectReturns() async throws {
        let code = try loadMusicFreeFixture()
        let client = SheetHTTPClient { req in
            if req.url.absoluteString.contains("array") {
                let body = """
                [
                  { "id": "a1", "title": "Track A1", "artist": "Art1" },
                  { "id": "a2", "title": "Track A2", "artist": "Art2" }
                ]
                """
                return HTTPBridgeResponse(statusCode: 200, body: body)
            }
            let body = """
            {
              "title": "跑步歌单",
              "musicList": [
                { "id": "b1", "songmid": "mid_b1", "title": "Track B1", "artist": "ArtB" }
              ]
            }
            """
            return HTTPBridgeResponse(statusCode: 200, body: body)
        }

        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-qq",
            code: code,
            httpClient: client,
            userVariablesProvider: { [:] }
        )

        let fromArray = try await adapter.importPlaylist(urlOrText: "https://example.com/list?mode=array")
        #expect(fromArray?.tracks.map(\.id) == ["a1", "a2"])
        #expect(fromArray?.tracks.allSatisfy { $0.platformCode == .tx } == true)

        let fromObject = try await adapter.importPlaylist(urlOrText: "https://example.com/list?mode=obj")
        #expect(fromObject?.title == "跑步歌单")
        #expect(fromObject?.tracks.map(\.resolverSongId) == ["mid_b1"])
        #expect(fromObject?.tracks[0].platformCode == .tx)
    }

    @Test @MainActor func libraryStoreImportPlaylistPersistsOrderedTracks() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: InstalledPluginRecord.self, FavoriteTrackRecord.self, UserPlaylistRecord.self, PlaybackStateRecord.self,
            configurations: config
        )
        let store = LibraryStore(modelContext: container.mainContext)
        let t1 = Track(id: "1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "One", artist: "A")
        let t2 = Track(id: "2", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Two", artist: "B")

        let record = try #require(store.importPlaylist(name: "导入歌单", tracks: [t1, t2, t1]))
        #expect(record.name == "导入歌单")
        #expect(record.decodedTracks().map(\.id) == ["1", "2"])
    }
}
