import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class MockSubsonicHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    var recordedRequests: [HTTPBridgeRequest] = []
    let handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        lock.withLock { recordedRequests.append(request) }
        return try handler(request)
    }
}

private func loadSharedFixture(_ name: String) throws -> String {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // MusicCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // MusicCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // repo root
    let fixtureURL = repoRoot.appendingPathComponent("shared/fixtures/\(name)")
    return try String(contentsOf: fixtureURL, encoding: .utf8)
}

private func md5Hex(_ input: String) -> String {
    let digest = Insecure.MD5.hash(data: Data(input.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
}

private func queryMap(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    var result: [String: String] = [:]
    for item in items {
        result[item.name] = item.value ?? ""
    }
    return result
}

@Suite("OpenSubsonic & RemoteLibraryManager")
struct OpenSubsonicAndRemoteManagerTests {
    @Test func openSubsonicUsesSaltedMD5NeverPlaintextPassword() async throws {
        let searchJSON = try loadSharedFixture("opensubsonic-search3.json")
        let pingJSON = #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#
        let http = MockSubsonicHTTPClient { req in
            if req.url.path.hasSuffix("/rest/ping.view") {
                return HTTPBridgeResponse(statusCode: 200, body: pingJSON)
            }
            return HTTPBridgeResponse(statusCode: 200, body: searchJSON)
        }

        let secrets = InMemorySecretStore()
        try secrets.set("mySecretPass", forKey: "remote.sub-1.password")

        let config = RemoteSourceConfig(
            id: "sub-1",
            name: "Navidrome",
            kind: .opensubsonic,
            baseURL: URL(string: "https://music.example.com")!,
            basePath: "/",
            username: "admin"
        )
        let provider = OpenSubsonicProvider(
            config: config,
            secretStore: secrets,
            httpClient: http,
            saltGenerator: { "a1b2c3d4" }
        )

        let expectedToken = md5Hex("mySecretPassa1b2c3d4")

        try await provider.testConnection()
        let page = try await provider.search(query: "七里香", page: 1, type: .music)
        let track = try #require(page.tracks.first)
        let stream = try await provider.resolveMedia(track: track, quality: .flac)

        var urlsToCheck = http.recordedRequests.map(\.url)
        urlsToCheck.append(stream.url)
        if let artURL = track.artworkURL {
            urlsToCheck.append(artURL)
        }

        for url in urlsToCheck {
            let params = queryMap(url)
            #expect(params["u"] == "admin")
            #expect(params["t"] == expectedToken)
            #expect(params["s"] == "a1b2c3d4")
            #expect(params["v"] == "1.16.1")
            #expect(params["f"] == "json")
            #expect(params["p"] == nil)
            #expect(!url.absoluteString.contains("mySecretPass"))
        }
    }

    @Test func openSubsonicSearchPlaylistsLyricsAndStreamResolution() async throws {
        let searchJSON = try loadSharedFixture("opensubsonic-search3.json")
        let playlistsJSON = try loadSharedFixture("opensubsonic-playlists.json")
        let lyricsJSON = try loadSharedFixture("opensubsonic-lyrics.json")
        let playlistDetailJSON = """
        {
          "subsonic-response": {
            "status": "ok",
            "version": "1.16.1",
            "playlist": {
              "id": "pl-1",
              "name": "自建无损精选",
              "owner": "admin",
              "entry": [
                {
                  "id": "sub-song-1",
                  "title": "七里香",
                  "artist": "周杰伦",
                  "album": "七里香",
                  "duration": 299,
                  "coverArt": "al-100",
                  "suffix": "flac"
                }
              ]
            }
          }
        }
        """
        let albumListJSON = """
        {
          "subsonic-response": {
            "status": "ok",
            "version": "1.16.1",
            "albumList2": {
              "album": [
                { "id": "al-100", "name": "七里香", "artist": "周杰伦" }
              ]
            }
          }
        }
        """
        let albumDetailJSON = """
        {
          "subsonic-response": {
            "status": "ok",
            "version": "1.16.1",
            "album": {
              "id": "al-100",
              "name": "七里香",
              "song": [
                { "id": "sub-song-1", "title": "七里香", "artist": "周杰伦", "album": "七里香", "duration": 299, "suffix": "flac" }
              ]
            }
          }
        }
        """

        let http = MockSubsonicHTTPClient { req in
            let path = req.url.path
            if path.hasSuffix("/rest/search3.view") {
                return HTTPBridgeResponse(statusCode: 200, body: searchJSON)
            } else if path.hasSuffix("/rest/getPlaylists.view") {
                return HTTPBridgeResponse(statusCode: 200, body: playlistsJSON)
            } else if path.hasSuffix("/rest/getPlaylist.view") {
                return HTTPBridgeResponse(statusCode: 200, body: playlistDetailJSON)
            } else if path.hasSuffix("/rest/getLyricsBySongId.view") {
                return HTTPBridgeResponse(statusCode: 200, body: lyricsJSON)
            } else if path.hasSuffix("/rest/getAlbumList2.view") {
                return HTTPBridgeResponse(statusCode: 200, body: albumListJSON)
            } else if path.hasSuffix("/rest/getAlbum.view") {
                return HTTPBridgeResponse(statusCode: 200, body: albumDetailJSON)
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let secrets = InMemorySecretStore()
        try secrets.set("pw", forKey: "remote.sub-2.password")
        let config = RemoteSourceConfig(
            id: "sub-2",
            name: "Subsonic",
            kind: .opensubsonic,
            baseURL: URL(string: "https://nav.local/sub")!,
            basePath: "/",
            username: "u"
        )
        let provider = OpenSubsonicProvider(
            config: config,
            secretStore: secrets,
            httpClient: http,
            saltGenerator: { "salt9999" }
        )

        let searchPage = try await provider.search(query: "七里香", page: 1, type: .music)
        #expect(searchPage.tracks.count == 1)
        let track = searchPage.tracks[0]
        #expect(track.sourceKind == .opensubsonic)
        #expect(track.title == "七里香")
        #expect(track.artworkURL?.path.hasSuffix("/sub/rest/getCoverArt.view") == true)

        let sheetPage = try await provider.searchSheets(query: "无损", page: 1)
        #expect(sheetPage.playlists.count == 1)
        let detail = try await provider.fetchPlaylistDetail(sheet: sheetPage.playlists[0], page: 1)
        #expect(detail.tracks.count == 1)
        #expect(detail.tracks[0].id == "sub-song-1")

        let rootBrowse = try await provider.browse(path: nil)
        #expect(rootBrowse.contains { if case .playlist = $0 { return true }; return false })
        #expect(rootBrowse.contains { if case .directory(_, _, let p) = $0 { return p == "album:al-100" }; return false })

        let albumBrowse = try await provider.browse(path: "album:al-100")
        #expect(albumBrowse.count == 1)

        let lyric = try await provider.fetchLyric(track: track)
        let rawLrc = try #require(lyric?.rawLyric)
        let parsed = LRCParser.parse(lyric: rawLrc).lines
        #expect(parsed.count == 2)
        #expect(abs(parsed[0].time - 1.2) < 0.01)
        #expect(parsed[0].text == "窗外的麻雀 在电线杆上多嘴")
        #expect(abs(parsed[1].time - 5.5) < 0.01)

        let resolved = try await provider.resolveMedia(track: track, quality: .flac)
        #expect(resolved.url.path.hasSuffix("/sub/rest/stream.view"))
        #expect(queryMap(resolved.url)["id"] == "sub-song-1")
        #expect(queryMap(resolved.url)["p"] == nil)
    }

    @Test @MainActor func remoteLibraryManagerPersistsConfigAndStoresPasswordInSecretStoreOnly() throws {
        let container = try ModelContainer(
            for: RemoteSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let secrets = InMemorySecretStore()
        let manager = RemoteLibraryManager(
            modelContext: container.mainContext,
            secretStore: secrets
        )

        let dav = try manager.addSource(
            name: "Home WebDAV",
            kind: .webdav,
            baseURL: URL(string: "https://nas.local")!,
            basePath: "/music",
            username: "davuser",
            password: "dav-secret-password"
        )
        let sub = try manager.addSource(
            name: "Navidrome",
            kind: .opensubsonic,
            baseURL: URL(string: "https://nav.local")!,
            basePath: "/",
            username: "subuser",
            password: "sub-secret-password"
        )

        #expect(manager.sources.count == 2)
        #expect(try secrets.get(forKey: "remote.\(dav.sourceId).password") == "dav-secret-password")
        #expect(try secrets.get(forKey: "remote.\(sub.sourceId).password") == "sub-secret-password")

        #expect(manager.provider(forSourceId: dav.sourceId) != nil)
        #expect(manager.provider(forSourceId: sub.sourceId) != nil)

        let searchProviders = manager.enabledSearchProviders()
        #expect(searchProviders.count == 1)
        #expect(searchProviders[0].sourceId == sub.sourceId)

        try manager.deleteSource(id: sub.sourceId)
        #expect(manager.sources.count == 1)
        #expect(try secrets.get(forKey: "remote.\(sub.sourceId).password") == nil)
        #expect(manager.provider(forSourceId: sub.sourceId) == nil)
    }
}
