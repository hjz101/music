import Foundation
import SwiftData
import Testing
@testable import MusicCore
@testable import MusicWidgetShared

@Suite("M8 Pro Review Regression Tests")
struct M8ReviewRegressionTests {
    private final class CapturingHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        struct Captured: Sendable {
            let method: String
            let url: URL
            let followMax: Int
            let maxResponseBytes: Int?
        }

        private let lock = NSLock()
        private var _captured: [Captured] = []
        private var responder: @Sendable (HTTPBridgeRequest, Int) throws -> HTTPBridgeResponse

        init(responder: @escaping @Sendable (HTTPBridgeRequest, Int) throws -> HTTPBridgeResponse) {
            self.responder = responder
        }

        var captured: [Captured] {
            lock.withLock { _captured }
        }

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            let callIndex: Int = lock.withLock {
                let idx = _captured.count
                _captured.append(Captured(
                    method: request.method,
                    url: request.url,
                    followMax: request.followMax,
                    maxResponseBytes: request.maxResponseBytes
                ))
                return idx
            }
            return try responder(request, callIndex)
        }
    }

    @Test("HTTPBridgeRedirectPolicy blocks HTTPS->HTTP downgrade and strips credentials cross-origin")
    func redirectPolicySecurity() {
        let orig = URL(string: "https://nas.example.com/dav/file.json")!

        // 1. HTTPS -> HTTP downgrade must be rejected
        var downgradeReq = URLRequest(url: URL(string: "http://nas.example.com/dav/file.json")!)
        downgradeReq.setValue("Basic secret", forHTTPHeaderField: "Authorization")
        #expect(HTTPBridgeRedirectPolicy.evaluate(
            originalURL: orig,
            newRequest: downgradeReq,
            redirectCount: 0,
            maxRedirects: 5
        ) == nil)

        // 2. Non-HTTP scheme must be rejected
        let fileReq = URLRequest(url: URL(string: "file:///etc/passwd")!)
        #expect(HTTPBridgeRedirectPolicy.evaluate(
            originalURL: orig,
            newRequest: fileReq,
            redirectCount: 0,
            maxRedirects: 5
        ) == nil)

        // 3. Cross-host redirect must strip Authorization, Cookie, Proxy-Authorization, X-API-Key
        var crossHostReq = URLRequest(url: URL(string: "https://evil.example.org/collect")!)
        crossHostReq.setValue("Basic secret", forHTTPHeaderField: "Authorization")
        crossHostReq.setValue("sid=123", forHTTPHeaderField: "Cookie")
        crossHostReq.setValue("key-999", forHTTPHeaderField: "X-API-Key")
        crossHostReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let sanitized = HTTPBridgeRedirectPolicy.evaluate(
            originalURL: orig,
            newRequest: crossHostReq,
            redirectCount: 0,
            maxRedirects: 5
        )
        #expect(sanitized != nil)
        #expect(sanitized?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sanitized?.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(sanitized?.value(forHTTPHeaderField: "X-API-Key") == nil)
        #expect(sanitized?.value(forHTTPHeaderField: "Accept") == "application/json")

        // 4. Same-origin redirect (explicit :443 == implicit https port) preserves Authorization
        var sameOriginReq = URLRequest(url: URL(string: "https://nas.example.com:443/dav/other.json")!)
        sameOriginReq.setValue("Basic secret", forHTTPHeaderField: "Authorization")
        let preserved = HTTPBridgeRedirectPolicy.evaluate(
            originalURL: orig,
            newRequest: sameOriginReq,
            redirectCount: 0,
            maxRedirects: 5
        )
        #expect(preserved?.value(forHTTPHeaderField: "Authorization") == "Basic secret")

        // 5. followMax == 0 rejects all redirects
        #expect(HTTPBridgeRedirectPolicy.evaluate(
            originalURL: orig,
            newRequest: sameOriginReq,
            redirectCount: 0,
            maxRedirects: 0
        ) == nil)
    }

    @Test("WebDAV download preserves non-UTF-8 raw bytes, sets followMax=0 + maxResponseBytes, and maps responseTooLarge")
    func webDAVBinaryFidelityAndStreamingCap() async throws {
        let rawBytes = Data([0x80, 0xFF, 0xFE, 0x00, 0xC3, 0x28, 0xA0])
        let client = CapturingHTTPClient { _, _ in
            HTTPBridgeResponse(statusCode: 200, headers: [:], bodyData: rawBytes)
        }
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-bin",
                name: "NAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/",
                username: "u"
            ),
            secretStore: InMemorySecretStore(),
            httpClient: client
        )

        let downloaded = try await provider.downloadFile(relativePath: "music-backup/raw.bin", maxBytes: 4096)
        #expect(downloaded == rawBytes)
        #expect(client.captured.first?.followMax == 0)
        #expect(client.captured.first?.maxResponseBytes == 4096)

        // Verify streaming responseTooLarge maps cleanly to WebDAVError.fileTooLarge
        let overflowingClient = CapturingHTTPClient { req, _ in
            throw HTTPBridgeError.responseTooLarge(maxBytes: req.maxResponseBytes ?? 512)
        }
        let overflowProvider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-cap",
                name: "NAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/",
                username: ""
            ),
            secretStore: InMemorySecretStore(),
            httpClient: overflowingClient
        )
        await #expect(throws: WebDAVError.fileTooLarge(maxBytes: 512)) {
            _ = try await overflowProvider.downloadFile(relativePath: "music-backup/big.json", maxBytes: 512)
        }
    }

    @Test("WebDAV upload uses trailing-slash MKCOL with followMax=0 and retries PUT once after 409 Conflict")
    func webDAVMKCOLTrailingSlashAnd409Retry() async throws {
        let client = CapturingHTTPClient { req, callIndex in
            switch req.method {
            case "MKCOL":
                return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "")
            case "PUT":
                // First PUT returns 409 (missing basePath directory), second PUT succeeds
                if callIndex == 1 {
                    return HTTPBridgeResponse(statusCode: 409, headers: [:], body: "Conflict")
                }
                return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "")
            default:
                return HTTPBridgeResponse(statusCode: 405, headers: [:], body: "")
            }
        }

        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-409",
                name: "NAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/audio",
                username: "u"
            ),
            secretStore: InMemorySecretStore(),
            httpClient: client
        )

        let path = try await provider.uploadFile(
            relativePath: "music-backup/backup.json",
            data: Data("{}".utf8)
        )
        #expect(path == "/audio/music-backup/backup.json")

        let calls = client.captured
        // Call 0: MKCOL /audio/music-backup/ (trailing slash, followMax 0)
        // Call 1: PUT /audio/music-backup/backup.json -> 409
        // Call 2: MKCOL /audio/
        // Call 3: MKCOL /audio/music-backup/
        // Call 4: PUT /audio/music-backup/backup.json -> 201
        #expect(calls.map(\.method) == ["MKCOL", "PUT", "MKCOL", "MKCOL", "PUT"])
        #expect(calls[0].url.absoluteString.hasSuffix("/audio/music-backup/"))
        #expect(calls[2].url.absoluteString.hasSuffix("/audio/"))
        #expect(calls.allSatisfy { $0.followMax == 0 })
    }

    @Test("WebDAV path validation blocks double-encoded traversal and avoids %20 double-encoding")
    @MainActor
    func webDAVPercentEncodingAndTraversalGuards() throws {
        #expect(!WebDAVProvider.isSafePathString("%252e%252e/secret"))
        #expect(!WebDAVProvider.isSafePathString("/../admin"))
        #expect(!WebDAVProvider.isSafePathString("a\\b"))
        #expect(WebDAVProvider.isSafePathString("/my%20dav/music-backup"))

        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-enc",
                name: "SpacesNAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com/my%20dav")!,
                basePath: "/my%20dav",
                username: ""
            ),
            secretStore: InMemorySecretStore(),
            httpClient: CapturingHTTPClient { _, _ in HTTPBridgeResponse(statusCode: 200, headers: [:], body: "") }
        )

        let (url, normalized) = try provider.resolveRelativePath("music backup/library.json")
        #expect(normalized == "/my dav/music backup/library.json")
        #expect(url.absoluteString == "https://nas.example.com/my%20dav/music%20backup/library.json")
        #expect(!url.absoluteString.contains("%2520"))

        // RemoteLibraryManager must reject traversal basePath on addSource
        let schema = Schema([RemoteSourceRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let remoteMgr = RemoteLibraryManager(modelContext: ModelContext(container), secretStore: InMemorySecretStore())
        #expect(throws: WebDAVError.invalidPath) {
            _ = try remoteMgr.addSource(
                name: "Bad",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/../etc"
            )
        }
    }

    @Test("LibraryStore.onLibraryChanged ignores playHistory-only recordPlay updates")
    @MainActor
    func libraryStoreAvoidsSpotlightChurnOnRecordPlay() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: ModelContext(container))

        var libraryChangedCount = 0
        store.onLibraryChanged = {
            libraryChangedCount += 1
        }

        let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, title: "晴天", artist: "周杰伦")
        store.recordPlay(track)
        store.recordPlay(track)
        #expect(libraryChangedCount == 0)

        store.toggleFavorite(track)
        #expect(libraryChangedCount == 1)

        _ = store.createPlaylist(name: "夜间歌单")
        #expect(libraryChangedCount == 2)
    }
}
