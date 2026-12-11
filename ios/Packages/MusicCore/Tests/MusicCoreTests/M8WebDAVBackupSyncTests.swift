import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M8.1 WebDAV Cloud Backup Sync")
struct M8WebDAVBackupSyncTests {
    private final class MockWebDAVHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        struct RecordedRequest: Sendable {
            let method: String
            let url: URL
            let headers: [String: String]
            let body: Data?
        }

        private let lock = NSLock()
        private var _requests: [RecordedRequest] = []
        private var storage: [String: Data] = [:]
        var mkcolStatusCode: Int = 201
        var forcedGetStatusCode: Int?
        var forcedGetContentLengthHeader: String?

        var requests: [RecordedRequest] {
            lock.lock()
            defer { lock.unlock() }
            return _requests
        }

        func storedBody(forPath path: String) -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return storage[path]
        }

        func seed(path: String, data: Data) {
            lock.lock()
            storage[path] = data
            lock.unlock()
        }

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            lock.withLock {
                _requests.append(RecordedRequest(
                    method: request.method,
                    url: request.url,
                    headers: request.headers,
                    body: request.body
                ))
                let path = request.url.path
                switch request.method {
                case "MKCOL":
                    return HTTPBridgeResponse(statusCode: mkcolStatusCode, headers: [:], body: "")
                case "PUT":
                    storage[path] = request.body ?? Data()
                    return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "")
                case "GET":
                    if let forcedGetStatusCode {
                        return HTTPBridgeResponse(statusCode: forcedGetStatusCode, headers: [:], body: "")
                    }
                    guard let existing = storage[path] else {
                        return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "Not Found")
                    }
                    var headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"]
                    if let forcedGetContentLengthHeader {
                        headers["Content-Length"] = forcedGetContentLengthHeader
                    }
                    return HTTPBridgeResponse(
                        statusCode: 200,
                        headers: headers,
                        body: String(data: existing, encoding: .utf8) ?? ""
                    )
                default:
                    return HTTPBridgeResponse(statusCode: 405, headers: [:], body: "")
                }
            }
        }
    }

    @MainActor
    private func makeStack(
        httpClient: MockWebDAVHTTPClient = MockWebDAVHTTPClient()
    ) throws -> (ModelContainer, LibraryStore, PluginManager, RemoteLibraryManager, InMemorySecretStore, MockWebDAVHTTPClient) {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self,
            RemoteSourceRecord.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let secrets = InMemorySecretStore()
        let pluginsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("m8-webdav-plugins-\(UUID().uuidString)", isDirectory: true)
        let libraryStore = LibraryStore(modelContext: context)
        let pluginManager = PluginManager(
            modelContext: context,
            pluginsDirectory: pluginsDir,
            secretStore: secrets,
            httpClient: httpClient
        )
        let remoteManager = RemoteLibraryManager(modelContext: context, secretStore: secrets, httpClient: httpClient)
        return (container, libraryStore, pluginManager, remoteManager, secrets, httpClient)
    }

    @Test("Path traversal and backslash paths are rejected by resolveRelativePath")
    func rejectsTraversalPaths() throws {
        let secrets = InMemorySecretStore()
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-1",
                name: "MyNAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/music",
                username: "alice"
            ),
            secretStore: secrets,
            httpClient: MockWebDAVHTTPClient()
        )

        for bad in ["../secret.json", "music-backup/../../etc/passwd", "a\\b.json", "%2e%2e/escape.json", "   ", "/"] {
            #expect(throws: WebDAVError.invalidPath) {
                _ = try provider.resolveRelativePath(bad)
            }
        }

        let (url, normalized) = try provider.resolveRelativePath("music-backup/music-library-backup.json")
        #expect(normalized == "/music/music-backup/music-library-backup.json")
        #expect(url.absoluteString == "https://nas.example.com/music/music-backup/music-library-backup.json")
    }

    @Test("Upload creates parent folder via MKCOL, puts zero-secret JSON, and tolerates 405 already-exists")
    @MainActor
    func uploadZeroSecretAndTolerate405() async throws {
        let (_, libraryStore, pluginManager, remoteManager, secrets, httpClient) = try makeStack()
        httpClient.mkcolStatusCode = 405

        let source = try remoteManager.addSource(
            name: "家庭 NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.example.com")!,
            basePath: "/dav",
            username: "alice",
            password: "SUPER_SECRET_PASSWORD_999"
        )
        let track = Track(
            id: "t-1",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦"
        )
        libraryStore.toggleFavorite(track)
        libraryStore.importPlaylist(name: "通勤歌单", tracks: [track])
        pluginManager.saveSubscriptionURL(URL(string: "https://plugins.example.com/list.json")!)

        let provider = try #require(remoteManager.webDAVProvider(forSourceId: source.sourceId))
        let result = try await WebDAVBackupSyncService.uploadBackup(
            to: provider,
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteManager
        )

        #expect(result.remotePath == "/dav/music-backup/music-library-backup.json")
        #expect(result.byteCount > 0)

        let methods = httpClient.requests.map(\.method)
        #expect(methods == ["MKCOL", "PUT"])
        #expect(httpClient.requests[0].url.path == "/dav/music-backup")
        #expect(httpClient.requests[1].url.path == "/dav/music-backup/music-library-backup.json")
        #expect(httpClient.requests[1].headers["Authorization"]?.hasPrefix("Basic ") == true)

        let uploaded = try #require(httpClient.storedBody(forPath: "/dav/music-backup/music-library-backup.json"))
        let uploadedText = String(data: uploaded, encoding: .utf8) ?? ""
        #expect(!uploadedText.contains("SUPER_SECRET_PASSWORD_999"))
        #expect(uploadedText.contains("通勤歌单"))
        #expect(try secrets.get(forKey: "remote.\(source.sourceId).password") == "SUPER_SECRET_PASSWORD_999")
    }

    @Test("Download returns notFound on 404 and fileTooLarge when exceeding cap")
    func downloadErrorHandling() async throws {
        let httpClient = MockWebDAVHTTPClient()
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-2",
                name: "Cloud",
                kind: .webdav,
                baseURL: URL(string: "https://dav.example.com")!,
                basePath: "/",
                username: ""
            ),
            secretStore: InMemorySecretStore(),
            httpClient: httpClient
        )

        await #expect(throws: WebDAVError.notFound) {
            _ = try await provider.downloadFile(relativePath: WebDAVBackupSyncService.defaultRelativePath)
        }

        let oversized = Data(repeating: 0x41, count: 2048)
        httpClient.seed(path: "/music-backup/music-library-backup.json", data: oversized)
        await #expect(throws: WebDAVError.fileTooLarge(maxBytes: 1024)) {
            _ = try await provider.downloadFile(relativePath: WebDAVBackupSyncService.defaultRelativePath, maxBytes: 1024)
        }

        httpClient.forcedGetContentLengthHeader = "99999999"
        await #expect(throws: WebDAVError.fileTooLarge(maxBytes: 4096)) {
            _ = try await provider.downloadFile(relativePath: WebDAVBackupSyncService.defaultRelativePath, maxBytes: 4096)
        }
    }

    @Test("End-to-end upload -> fetch preview -> restore round-trip merges cleanly")
    @MainActor
    func roundTripUploadPreviewRestore() async throws {
        let httpClient = MockWebDAVHTTPClient()
        let (_, storeA, pluginsA, remoteA, _, _) = try makeStack(httpClient: httpClient)
        let sourceA = try remoteA.addSource(
            name: "主 NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.local")!,
            basePath: "/music",
            username: "bob",
            password: "pw1"
        )
        let song1 = Track(id: "1", sourceId: "mf", sourceKind: .plugin, title: "稻香", artist: "周杰伦")
        let song2 = Track(id: "2", sourceId: "mf", sourceKind: .plugin, title: "夜曲", artist: "周杰伦")
        storeA.toggleFavorite(song1)
        storeA.toggleFavorite(song2)
        storeA.importPlaylist(name: "经典华语", tracks: [song1, song2])
        pluginsA.saveSubscriptionURL(URL(string: "https://sub.example.com/plugins.json")!)

        let providerA = try #require(remoteA.webDAVProvider(forSourceId: sourceA.sourceId))
        _ = try await WebDAVBackupSyncService.uploadBackup(
            to: providerA,
            libraryStore: storeA,
            pluginManager: pluginsA,
            remoteLibraryManager: remoteA
        )

        // Restore into a completely fresh device store pointing at the same WebDAV server
        let (_, storeB, pluginsB, remoteB, _, _) = try makeStack(httpClient: httpClient)
        let sourceB = try remoteB.addSource(
            name: "主 NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.local")!,
            basePath: "/music",
            username: "bob",
            password: "pw1"
        )
        let providerB = try #require(remoteB.webDAVProvider(forSourceId: sourceB.sourceId))
        let (data, preview) = try await WebDAVBackupSyncService.fetchRemoteBackup(from: providerB)
        #expect(preview.favoritesCount == 2)
        #expect(preview.playlistsCount == 1)
        #expect(preview.subscriptionsCount == 1)
        #expect(preview.remoteSourcesCount == 1)

        let summary = try WebDAVBackupSyncService.applyRemoteBackup(
            data: data,
            libraryStore: storeB,
            pluginManager: pluginsB,
            remoteLibraryManager: remoteB
        )
        #expect(summary.favoritesAdded == 2)
        #expect(summary.playlistsAdded == 1)
        #expect(summary.subscriptionsAdded == 1)
        #expect(summary.remoteSourcesAdded == 0) // already configured on device B
        #expect(storeB.favorites.count == 2)
        #expect(storeB.playlists.first?.name == "经典华语")
    }
}
