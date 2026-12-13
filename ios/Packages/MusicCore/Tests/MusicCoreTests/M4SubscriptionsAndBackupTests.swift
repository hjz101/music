import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M4MockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    var handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try handler(request)
    }
}

@Suite("M4 Subscriptions, Diagnostics & Backup Tests")
struct M4SubscriptionsAndBackupTests {
    private static let mfScriptV1 = """
    module.exports = {
      platform: "MockMF",
      version: "1.0.0",
      userVariables: [{ key: "apiKey", name: "API Key" }],
      search: async function(q, page, type) {
        return { isEnd: true, data: [{ id: "m1", title: "Track " + q, artist: "Singer" }] };
      }
    };
    """

    private static let mfScriptV2 = """
    module.exports = {
      platform: "MockMF",
      version: "2.0.0",
      userVariables: [{ key: "apiKey", name: "API Key" }],
      search: async function(q, page, type) {
        return { isEnd: true, data: [{ id: "m2", title: "Updated " + q, artist: "Singer" }] };
      }
    };
    """

    @MainActor
    private func makeStack(http: any HTTPBridgeClient) throws -> (ModelContainer, LibraryStore, PluginManager, RemoteLibraryManager, InMemorySecretStore, URL) {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            RemoteSourceRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m4-pm-\(UUID().uuidString)", isDirectory: true)
        let secrets = InMemorySecretStore()
        let lib = LibraryStore(modelContext: container.mainContext)
        let pm = PluginManager(modelContext: container.mainContext, pluginsDirectory: dir, secretStore: secrets, httpClient: http)
        let rm = RemoteLibraryManager(modelContext: container.mainContext, secretStore: secrets, httpClient: http)
        return (container, lib, pm, rm, secrets, dir)
    }

    @Test("Subscription import persists record and refresh updates plugin in place preserving Keychain vars")
    @MainActor
    func subscriptionRefreshUpdatesInPlace() async throws {
        final class VersionBox: @unchecked Sendable { var value = 1 }
        let versionBox = VersionBox()
        let http = M4MockHTTPClient { req in
            let urlStr = req.url.absoluteString
            if urlStr.hasSuffix("plugins.json") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: [:],
                    body: #"{"name":"Test Sub","plugins":[{"url":"https://example.com/mf.js"}]}"#
                )
            }
            return HTTPBridgeResponse(
                statusCode: 200,
                headers: [:],
                body: versionBox.value == 1 ? Self.mfScriptV1 : Self.mfScriptV2
            )
        }
        let (container, _, pm, _, _, dir) = try makeStack(http: http)
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = container

        let subURL = URL(string: "https://example.com/plugins.json")!
        let initial = try await pm.importFromURL(subURL)
        #expect(initial.count == 1)
        let originalId = initial[0].pluginId
        #expect(initial[0].version == "1.0.0")
        #expect(pm.subscriptions.count == 1)
        #expect(pm.subscriptions[0].name == "Test Sub")

        try pm.setUserVariable(pluginId: originalId, key: "apiKey", value: "my-secret-val")

        versionBox.value = 2
        let refreshedCount = try await pm.refreshSubscription(urlString: subURL.absoluteString)
        #expect(refreshedCount == 1)
        #expect(pm.installedPlugins.count == 1)
        #expect(pm.installedPlugins[0].pluginId == originalId)
        #expect(pm.installedPlugins[0].version == "2.0.0")
        #expect(pm.userVariables(forPluginId: originalId)["apiKey"] == "my-secret-val")

        let health = await pm.checkHealth(pluginId: originalId)
        #expect(health.isHealthy == true)
        #expect(health.latencyMs >= 1)
    }

    @Test(arguments: [false, true]) @MainActor
    func backupRebindsRemoteTracksToDestinationLibrary(existingSource: Bool) throws {
        let http = M4MockHTTPClient { _ in HTTPBridgeResponse(statusCode: 404, body: "{}") }
        let (container1, lib1, pm1, rm1, _, dir1) = try makeStack(http: http)
        let (container2, lib2, pm2, rm2, _, dir2) = try makeStack(http: http)
        defer {
            _ = (container1, container2)
            for dir in [dir1, dir2] { try? FileManager.default.removeItem(at: dir) }
        }
        let url = URL(string: "https://nas.example/audio")!
        let source = try rm1.addSource(name: "NAS", kind: .opensubsonic, baseURL: url, username: "alice")
        let alias = try rm1.addSource(name: "NAS copy", kind: .opensubsonic, baseURL: url, username: "alice")
        let dav = try rm1.addSource(name: "Files", kind: .webdav, baseURL: url, username: "alice")
        if existingSource {
            try rm2.addSource(name: "Home", kind: .opensubsonic, baseURL: url, username: "alice")
        }
        let song = Track(id: "27", sourceId: source.sourceId, sourceKind: .opensubsonic, title: "Song", artist: "Band")
        let copy = Track(id: "27", sourceId: alias.sourceId, sourceKind: .opensubsonic, title: "Song", artist: "Band")
        let file = Track(id: "/a::b.mp3", sourceId: dav.sourceId, sourceKind: .webdav, title: "File", artist: "Band")
        let plugin = Track(id: "27", sourceId: "official::tx", sourceKind: .plugin, title: "Other", artist: "Band")
        lib1.toggleFavorite(song)
        lib1.importPlaylist(name: "Mix", tracks: [song, file, plugin, copy])
        let curation1 = TrackCurationStore(directory: dir1)
        curation1.setTags(["Live"], for: song)
        curation1.setRating(4, for: file)
        curation1.setTrackSkippedInShuffle(true, for: file)
        let data = try LibraryBackupService.exportJSON(
            libraryStore: lib1, pluginManager: pm1, remoteLibraryManager: rm1, curationStore: curation1
        )
        let curation2 = TrackCurationStore(directory: dir2)
        let summary = try LibraryBackupService.importJSON(
            data, libraryStore: lib2, pluginManager: pm2, remoteLibraryManager: rm2, curationStore: curation2
        )
        #expect(summary.remoteSourcesAdded == (existingSource ? 1 : 2))
        let favorite = try #require(lib2.favorites.first)
        let tracks = try #require(lib2.playlists.first?.decodedTracks())
        try #require(tracks.count == 3)
        #expect(rm2.openSubsonicProvider(forSourceId: favorite.sourceId) != nil)
        #expect(tracks[0] == favorite)
        #expect(rm2.webDAVProvider(forSourceId: tracks[1].sourceId) != nil)
        #expect(tracks[2] == plugin)
        #expect(curation2.tags(for: favorite) == ["Live"])
        #expect(curation2.rating(for: tracks[1]) == 4)
        #expect(curation2.isTrackSkippedInShuffle(tracks[1]))

        let again = try LibraryBackupService.importJSON(data, libraryStore: lib2, pluginManager: pm2, remoteLibraryManager: rm2)
        #expect(again.remoteSourcesAdded == 0)
        #expect(again.playlistsAdded == 0)
        #expect(again.favoritesAdded == 0)
    }

    @Test("Backup export excludes all secrets and secret-bearing URLs, and import merges idempotently")
    @MainActor
    func backupExportAndImportZeroSecrets() async throws {
        let http = M4MockHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 200, headers: [:], body: Self.mfScriptV1)
        }
        let (container1, lib1, pm1, rm1, _, dir1) = try makeStack(http: http)
        defer { try? FileManager.default.removeItem(at: dir1) }
        _ = container1

        let favTrack = Track(
            id: "s1",
            sourceId: "sub1",
            sourceKind: .opensubsonic,
            title: "Cloud Song",
            artist: "Band",
            artworkURL: URL(string: "https://nas.example/rest/getCoverArt?id=s1&t=saltedMD5&s=salt99")
        )
        lib1.toggleFavorite(favTrack)
        lib1.importPlaylist(name: "Roadtrip", tracks: [favTrack])

        let safePlugin = try await pm1.importPlugin(code: Self.mfScriptV1, sourceURL: URL(string: "https://example.com/public.js"))
        try pm1.setUserVariable(pluginId: safePlugin.pluginId, key: "apiKey", value: "SUPER_SECRET_API_KEY")
        _ = try await pm1.importPlugin(code: Self.mfScriptV1, sourceURL: URL(string: "https://paid.example/script.js?api_key=LEAKED_URL_KEY"))
        pm1.saveSubscriptionURL(URL(string: "https://example.com/plugins.json")!, name: "Public Sub")

        try rm1.addSource(
            name: "Home NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.example/dav")!,
            basePath: "/music",
            username: "alice",
            password: "MY_NAS_PASSWORD"
        )

        let data = try LibraryBackupService.exportJSON(libraryStore: lib1, pluginManager: pm1, remoteLibraryManager: rm1)
        let jsonText = String(decoding: data, as: UTF8.self)
        #expect(!jsonText.contains("SUPER_SECRET_API_KEY"))
        #expect(!jsonText.contains("MY_NAS_PASSWORD"))
        #expect(!jsonText.contains("LEAKED_URL_KEY"))
        #expect(!jsonText.contains("saltedMD5"))
        #expect(jsonText.contains("https://example.com/public.js"))
        #expect(jsonText.contains("https://example.com/plugins.json"))

        // Import into fresh stack
        let (container2, lib2, pm2, rm2, _, dir2) = try makeStack(http: http)
        defer { try? FileManager.default.removeItem(at: dir2) }
        _ = container2

        let summary = try LibraryBackupService.importJSON(data, libraryStore: lib2, pluginManager: pm2, remoteLibraryManager: rm2)
        #expect(summary.favoritesAdded == 1)
        #expect(summary.playlistsAdded == 1)
        #expect(summary.subscriptionsAdded == 1)
        #expect(summary.remoteSourcesAdded == 1)
        #expect(summary.pluginSourceURLs == ["https://example.com/public.js"])

        // Second import is idempotent (zero duplicates)
        let second = try LibraryBackupService.importJSON(data, libraryStore: lib2, pluginManager: pm2, remoteLibraryManager: rm2)
        #expect(second.favoritesAdded == 0)
        #expect(second.playlistsAdded == 0)
        #expect(second.subscriptionsAdded == 0)
        #expect(second.remoteSourcesAdded == 0)

        // Unsupported version rejected
        let badVersion = Data(#"{"schemaVersion":99,"exportedAt":"2026-01-01T00:00:00Z","favorites":[],"playlists":[],"pluginSubscriptionURLs":[],"pluginSourceURLs":[],"remoteSources":[]}"#.utf8)
        #expect(throws: BackupError.unsupportedSchemaVersion(99)) {
            _ = try LibraryBackupService.importJSON(badVersion, libraryStore: lib2, pluginManager: pm2, remoteLibraryManager: rm2)
        }
    }
}
