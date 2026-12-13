import Foundation
import Testing
@testable import MusicCore

private struct MockCatalogHTTPClient: HTTPBridgeClient {
    let handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try handler(request)
    }
}

private struct MockFallbackPluginProvider: MusicSourceProvider {
    let sourceId: String
    let displayName: String
    let platform: PlatformCode
    var capabilities: SourceCapabilities { [.search, .topList, .recommendSheets, .sheetDetail] }

    func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let track = Track(
            id: "plugin-song-1",
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: platform,
            title: "插件回退歌曲-\(query)",
            artist: "插件歌手",
            rawPayload: ["id": .string("plugin-song-1"), "songmid": .string("plugin-song-1")]
        )
        return SearchPage(tracks: [track], isEnd: true)
    }

    func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        throw PluginError.unsupportedCapability
    }

    func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    func fetchTopLists() async throws -> [TopListGroup] {
        let summary = TopListSummary(id: "p-top-1", sourceId: sourceId, title: "插件热歌榜", description: "每天")
        return [TopListGroup(id: "plugin-group", title: "插件榜", lists: [summary])]
    }

    func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let track = Track(
            id: "plugin-top-track",
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: platform,
            title: "插件榜单曲目",
            artist: "歌手A",
            rawPayload: ["songmid": .string("plugin-top-track")]
        )
        return PlaylistDetailPage(tracks: [track], isEnd: true)
    }

    func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        let sheet = RemotePlaylist(id: "p-sheet-1", sourceId: sourceId, platformCode: platform, title: "插件推荐歌单")
        return PlaylistSearchPage(playlists: [sheet], isEnd: true)
    }

    func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let track = Track(
            id: "plugin-sheet-track",
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: platform,
            title: "插件歌单曲目",
            artist: "歌手B"
        )
        return PlaylistDetailPage(playlist: sheet, tracks: [track], isEnd: true)
    }
}

@Suite("OfficialCatalogService Tests")
struct OfficialCatalogTests {
    @Test func portalCacheFollowsEnabledProviderOrder() async {
        let service = OfficialCatalogService(httpClient: MockCatalogHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 503, body: "Unavailable")
        })
        let first = MockFallbackPluginProvider(sourceId: "one::qs", displayName: "First", platform: .qs)
        let second = MockFallbackPluginProvider(sourceId: "two::qs", displayName: "Second", platform: .qs)
        let original = await service.loadPortalSnapshot(platform: .qs, pluginProviders: [first, second])
        #expect(original.primaryOrigin == .plugin(displayName: "First"))
        let reordered = await service.loadPortalSnapshot(platform: .qs, pluginProviders: [second, first])
        #expect(reordered.primaryOrigin == .plugin(displayName: "Second"))
        let disabled = await service.loadPortalSnapshot(platform: .qs, pluginProviders: [])
        #expect(disabled.isEmpty)
    }

    @Test("Official Kugou catalog parses charts & tracks with canonical hash resolverSongId")
    func kugouOfficialPrimarySuccess() async throws {
        let client = MockCatalogHTTPClient { req in
            let path = req.url.path
            if path.contains("/rank/list") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"data":{"info":[{"rankid":8888,"rankname":"酷狗TOP500","update_frequency":"每天"}]}}"#
                )
            }
            if path.contains("/rank/song") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"data":{"total":1,"info":[{"hash":"ABCDEF123456","filename":"周太初 - 白日梦醒","duration":211,"album_id":"99"}]}}"#
                )
            }
            if path.contains("/plist/index") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"plist":{"list":{"info":[{"specialid":101,"specialname":"深夜治愈歌单","playcount":5000}]}}}"#
                )
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let service = OfficialCatalogService(httpClient: client, cacheTTL: 60)
        let fallback = MockFallbackPluginProvider(sourceId: "cr3::kg", displayName: "CR3酷狗", platform: .kg)
        let snapshot = await service.loadPortalSnapshot(platform: .kg, pluginProviders: [fallback], forceRefresh: true)

        #expect(snapshot.primaryOrigin == .official)
        #expect(snapshot.featuredCharts.first?.summary.title == "酷狗TOP500")
        #expect(snapshot.featuredCharts.first?.previewTracks.first?.title == "白日梦醒")
        #expect(snapshot.featuredCharts.first?.previewTracks.first?.artist == "周太初")
        #expect(snapshot.featuredCharts.first?.previewTracks.first?.resolverSongId == "ABCDEF123456")
        #expect(snapshot.recommendPlaylists.first?.title == "深夜治愈歌单")
    }

    @Test("Official failure automatically falls back to installed plugin providers across portal & search")
    func officialFailureFallsBackToPlugins() async throws {
        let failingClient = MockCatalogHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 503, body: "Service Unavailable")
        }
        let service = OfficialCatalogService(httpClient: failingClient, cacheTTL: 0)
        let fallback = MockFallbackPluginProvider(sourceId: "cr3::qs", displayName: "澜音汽水", platform: .qs)

        let snapshot = await service.loadPortalSnapshot(platform: .qs, pluginProviders: [fallback], forceRefresh: true)
        #expect(snapshot.primaryOrigin == .plugin(displayName: "澜音汽水"))
        #expect(snapshot.featuredCharts.first?.summary.title == "插件热歌榜")
        #expect(snapshot.daily30Tracks.first?.title == "插件榜单曲目")
        #expect(snapshot.recommendPlaylists.first?.title == "插件推荐歌单")

        let wrapper = OfficialFirstPlatformProvider(
            platform: .qs,
            httpClient: failingClient,
            pluginFallbacks: [fallback]
        )
        let searchPage = try await wrapper.search(query: "晴天", page: 1, type: .music)
        #expect(searchPage.tracks.first?.title == "插件回退歌曲-晴天")
    }

    @Test("All 6 platforms populate resolver-compatible payload keys")
    func multiPlatformTrackParsing() async throws {
        let client = MockCatalogHTTPClient { req in
            let host = req.url.host ?? ""
            if host.contains("u.y.qq.com") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"req":{"data":{"body":{"song":{"list":[{"id":1001,"mid":"0039MnYb0qxYhV","name":"晴天","interval":269,"singer":[{"name":"周杰伦"}],"album":{"mid":"000MkMni19ClKG","name":"叶惠美"}}]}}}}}"#
                )
            }
            if host.contains("music.163.com") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"result":{"songs":[{"id":186016,"name":"晴天","dt":269000,"ar":[{"name":"周杰伦"}],"al":{"id":18905,"name":"叶惠美"}}]}}"#
                )
            }
            if host.contains("search.kuwo.cn") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"abslist":[{"MUSICRID":"MUSIC_324244","SONGNAME":"晴天","ARTIST":"周杰伦","DURATION":"269"}]}"#
                )
            }
            if host.contains("migu.cn") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"songResultData":{"result":[{"copyrightId":"60054701923","contentId":"888999","name":"晴天","singers":[{"name":"周杰伦"}]}]}}"#
                )
            }
            if host.contains("snssdk.com") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    body: #"{"music_list":[{"music_info":{"id_str":"7123456","title":"我走后","author":"小咪","duration":215}}]}"#
                )
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let txTrack = try await OfficialCatalogProvider(platform: .tx, httpClient: client).search(query: "晴天").tracks.first
        #expect(txTrack?.resolverSongId == "0039MnYb0qxYhV")
        #expect(txTrack?.rawPayload?["strMediaMid"]?.stringValue == "0039MnYb0qxYhV")

        let wyTrack = try await OfficialCatalogProvider(platform: .wy, httpClient: client).search(query: "晴天").tracks.first
        #expect(wyTrack?.resolverSongId == "186016")

        let kwTrack = try await OfficialCatalogProvider(platform: .kw, httpClient: client).search(query: "晴天").tracks.first
        #expect(kwTrack?.resolverSongId == "324244")
        #expect(kwTrack?.rawPayload?["rid"]?.stringValue == "324244")

        let mgTrack = try await OfficialCatalogProvider(platform: .mg, httpClient: client).search(query: "晴天").tracks.first
        #expect(mgTrack?.resolverSongId == "60054701923")
        #expect(mgTrack?.rawPayload?["copyrightId"]?.stringValue == "60054701923")

        let qsTracks = try await OfficialCatalogProvider(platform: .qs, httpClient: client).fetchNewSongs()
        #expect(qsTracks.first?.resolverSongId == "7123456")
    }
}
