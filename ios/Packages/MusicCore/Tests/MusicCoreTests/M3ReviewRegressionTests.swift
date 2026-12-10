import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M3MockHTTP: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    var recorded: [HTTPBridgeRequest] = []
    let handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        lock.withLock { recorded.append(request) }
        return try handler(request)
    }
}

private final class CountingMetadataReader: AudioMetadataReader, @unchecked Sendable {
    private let lock = NSLock()
    private var _calledURLs: [URL] = []
    let delayNanos: UInt64

    init(delayNanos: UInt64 = 0) {
        self.delayNanos = delayNanos
    }

    var calledURLs: [URL] {
        lock.withLock { _calledURLs }
    }

    func readMetadata(from url: URL) async -> LocalAudioMetadata {
        if delayNanos > 0 {
            try? await Task.sleep(nanoseconds: delayNanos)
        }
        lock.withLock { _calledURLs.append(url) }
        return LocalAudioMetadata(
            title: url.deletingPathExtension().lastPathComponent,
            artist: "Artist",
            album: nil,
            duration: 120,
            artworkData: nil
        )
    }
}

private struct EvictedChecker: UbiquitousFileChecker {
    let evictedNames: Set<String>
    func ensureLocalOrTriggerDownload(url: URL) throws -> Bool {
        !evictedNames.contains(url.lastPathComponent)
    }
    func isEvictedICloudItem(url: URL) -> Bool {
        evictedNames.contains(url.lastPathComponent)
    }
}

@Suite("M3 Review Regression Tests")
struct M3ReviewRegressionTests {
    @Test func webdavPreservesBaseURLPathPrefixAndExcludesSelf() async throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/remote.php/dav/files/alice/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
          <D:response>
            <D:href>/remote.php/dav/files/alice/song.flac</D:href>
            <D:propstat><D:prop><D:resourcetype/></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
        </D:multistatus>
        """
        let http = M3MockHTTP { _ in HTTPBridgeResponse(statusCode: 207, body: xml) }
        let secrets = InMemorySecretStore()
        let config = RemoteSourceConfig(
            id: "nextcloud",
            name: "Nextcloud",
            kind: .webdav,
            baseURL: URL(string: "https://cloud.example.com/remote.php/dav/files/alice")!,
            basePath: "/",
            username: "alice"
        )
        let provider = WebDAVProvider(config: config, secretStore: secrets, httpClient: http)

        let items = try await provider.browse(path: nil)
        let req = try #require(http.recorded.first)
        #expect(req.url.path == "/remote.php/dav/files/alice")
        #expect(items.count == 1)
        if case .track(let track) = items[0] {
            let media = try await provider.resolveMedia(track: track, quality: .flac)
            #expect(media.url.path == "/remote.php/dav/files/alice/song.flac")
        } else {
            Issue.record("Expected track")
        }

        // Also verify baseURL path + non-root basePath join
        let joinedHTTP = M3MockHTTP { _ in HTTPBridgeResponse(statusCode: 207, body: "<D:multistatus xmlns:D=\"DAV:\"/>") }
        let joinedConfig = RemoteSourceConfig(
            id: "joined",
            name: "NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.example.com/dav")!,
            basePath: "/music",
            username: "u"
        )
        let joinedProvider = WebDAVProvider(config: joinedConfig, secretStore: secrets, httpClient: joinedHTTP)
        _ = try await joinedProvider.browse(path: nil)
        #expect(joinedHTTP.recorded.first?.url.path == "/dav/music")
    }

    @Test func webdavHandlesNestedHrefPropstat404CDataDotsAndLiteralPercent() async throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/dav/music/mr-brightside.flac</D:href>
            <D:propstat>
              <D:prop>
                <D:displayname><![CDATA[Mr. Brightside]]></D:displayname>
                <D:resourcetype/>
                <D:lockdiscovery>
                  <D:activelock>
                    <D:owner><D:href>mailto:alice@example.com</D:href></D:owner>
                  </D:activelock>
                </D:lockdiscovery>
              </D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
            <D:propstat>
              <D:prop>
                <D:resourcetype><D:collection/></D:resourcetype>
                <D:displayname>WRONG_404_NAME</D:displayname>
              </D:prop>
              <D:status>HTTP/1.1 404 Not Found</D:status>
            </D:propstat>
          </D:response>
          <D:response>
            <D:href>/dav/music/50%2520off.mp3</D:href>
            <D:propstat>
              <D:prop><D:resourcetype/></D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
          </D:response>
          <D:response>
            <D:href>https://nas.example.com/dav/music/my song.mp3</D:href>
            <D:propstat>
              <D:prop><D:resourcetype/></D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
          </D:response>
        </D:multistatus>
        """
        let http = M3MockHTTP { _ in HTTPBridgeResponse(statusCode: 207, body: xml) }
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-edge",
                name: "DAV",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/dav/music"
            ),
            secretStore: InMemorySecretStore(),
            httpClient: http
        )

        let items = try await provider.browse(path: nil)
        let tracks: [Track] = items.compactMap { if case .track(let t) = $0 { return t }; return nil }
        #expect(tracks.count == 3)

        let brightside = try #require(tracks.first(where: { $0.id == "/dav/music/mr-brightside.flac" }))
        #expect(brightside.title == "Mr. Brightside")

        let literalPercent = try #require(tracks.first(where: { $0.id == "/dav/music/50%20off.mp3" }))
        let media = try await provider.resolveMedia(track: literalPercent, quality: .q320k)
        #expect(media.url.absoluteString.hasSuffix("/dav/music/50%2520off.mp3"))

        let spaceTrack = try #require(tracks.first(where: { $0.id == "/dav/music/my song.mp3" }))
        #expect(spaceTrack.title == "my song")
    }

    @Test func webdavTestConnectionRejects200HTMLCaptivePortal() async throws {
        let http = M3MockHTTP { _ in
            HTTPBridgeResponse(statusCode: 200, body: "<html><body>Please sign in</body></html>")
        }
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-html",
                name: "DAV",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/music"
            ),
            secretStore: InMemorySecretStore(),
            httpClient: http
        )

        await #expect(throws: Error.self) {
            try await provider.testConnection()
        }
    }

    @Test @MainActor func openSubsonicBrowsePropagatesErrorAndPersistenceStripsSaltedTokens() async throws {
        let errorJSON = #"{"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}"#
        let http = M3MockHTTP { _ in HTTPBridgeResponse(statusCode: 200, body: errorJSON) }
        let secrets = InMemorySecretStore()
        try secrets.set("pw", forKey: "remote.sub-err.password")
        let provider = OpenSubsonicProvider(
            config: RemoteSourceConfig(
                id: "sub-err",
                name: "Sub",
                kind: .opensubsonic,
                baseURL: URL(string: "https://sub.example.com")!,
                username: "u"
            ),
            secretStore: secrets,
            httpClient: http
        )

        await #expect(throws: Error.self) {
            _ = try await provider.browse(path: nil)
        }

        // Persistence must strip salted t=/s= tokens from Track.artworkURL
        let container = try ModelContainer(
            for: FavoriteTrackRecord.self, UserPlaylistRecord.self, PlaybackStateRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = LibraryStore(modelContext: container.mainContext)
        let signedTrack = Track(
            id: "s1",
            sourceId: "sub-err",
            sourceKind: .opensubsonic,
            title: "七里香",
            artist: "周杰伦",
            artworkURL: URL(string: "https://sub.example.com/rest/getCoverArt.view?u=u&t=deadbeef123456&s=salt999&id=al-1")!,
            rawPayload: ["coverArt": .string("al-1")]
        )
        store.toggleFavorite(signedTrack)
        _ = store.importPlaylist(name: "PL", tracks: [signedTrack])
        store.savePlaybackSnapshot(
            PlaybackSnapshot(queue: [signedTrack], currentIndex: 0, playMode: .loopAll, positionSeconds: 0, preferredQuality: .flac)
        )

        let favs = try container.mainContext.fetch(FetchDescriptor<FavoriteTrackRecord>())
        let favStr = String(data: favs[0].trackJSON, encoding: .utf8) ?? ""
        #expect(!favStr.contains("deadbeef123456"))
        #expect(!favStr.contains("salt999"))

        let pls = try container.mainContext.fetch(FetchDescriptor<UserPlaylistRecord>())
        let plStr = String(data: pls[0].tracksJSON, encoding: .utf8) ?? ""
        #expect(!plStr.contains("deadbeef123456"))

        let snaps = try container.mainContext.fetch(FetchDescriptor<PlaybackStateRecord>())
        let snapStr = String(data: snaps[0].snapshotJSON, encoding: .utf8) ?? ""
        #expect(!snapStr.contains("deadbeef123456"))
    }

    @Test @MainActor func remoteLibraryManagerRejectsEmptyHostAndUserinfoAndLogRedactorScrubsUserinfo() async throws {
        let container = try ModelContainer(
            for: RemoteSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let manager = RemoteLibraryManager(
            modelContext: container.mainContext,
            secretStore: InMemorySecretStore()
        )

        let emptyHostURL = URL(string: "https:///music")!
        let userinfoURL = URL(string: "https://alice:topsecret@nas.example.com/dav")!

        #expect(throws: Error.self) {
            _ = try manager.addSource(name: "Bad1", kind: .webdav, baseURL: emptyHostURL)
        }
        #expect(throws: Error.self) {
            _ = try manager.addSource(name: "Bad2", kind: .webdav, baseURL: userinfoURL)
        }
        await #expect(throws: Error.self) {
            try await manager.testConnection(kind: .webdav, baseURL: userinfoURL)
        }

        let redacted = LogRedactor.redact("Failed connecting to https://alice:topsecret@nas.example.com/dav")
        #expect(!redacted.contains("topsecret"))
        #expect(!redacted.contains("alice:topsecret"))
    }

    @Test @MainActor func localFolderSkipsEvictedICloudMetadataReadAndRefreshRespectsRemoval() async throws {
        let container = try ModelContainer(
            for: LocalTrackRecord.self, LocalFolderRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("m3-reg-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("CloudFolder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let evicted = folder.appendingPathComponent("cloud-only.flac")
        let local = folder.appendingPathComponent("local.mp3")
        try Data("".utf8).write(to: evicted)
        try Data("MP3".utf8).write(to: local)

        let reader = CountingMetadataReader(delayNanos: 30_000_000)
        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: root.appendingPathComponent("art"),
            metadataReader: reader,
            ubiquitousChecker: EvictedChecker(evictedNames: ["cloud-only.flac"])
        )

        let record = try await manager.importFolder(url: folder)
        let calledNames = reader.calledURLs.map(\.lastPathComponent)
        #expect(calledNames.contains("local.mp3"))
        #expect(!calledNames.contains("cloud-only.flac"))

        // Start refreshFolders, immediately remove folder while scan is awaiting
        let refreshTask = Task { await manager.refreshFolders() }
        try await Task.sleep(nanoseconds: 5_000_000)
        try manager.removeFolder(id: record.folderId)
        await refreshTask.value

        #expect(manager.folders.isEmpty)
        #expect(manager.folderTracksById[record.folderId] == nil)
    }

    @Test func streamCacheKeyIsQualityIndependentForWebDAVAndOpenSubsonic() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m3-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = StreamCacheManager(directory: dir)

        let davTrack = Track(id: "/dav/song.mp3", sourceId: "dav-1", sourceKind: .webdav, title: "A", artist: "B")
        let subTrack = Track(id: "sub-1", sourceId: "sub-1", sourceKind: .opensubsonic, title: "A", artist: "B")
        let pluginTrack = Track(id: "p-1", sourceId: "plug-1", sourceKind: .plugin, title: "A", artist: "B")

        #expect(cache.cacheKey(for: davTrack, quality: .flac) == cache.cacheKey(for: davTrack, quality: .q320k))
        #expect(cache.cacheKey(for: subTrack, quality: .flac) == cache.cacheKey(for: subTrack, quality: .q128k))
        #expect(cache.cacheKey(for: pluginTrack, quality: .flac) != cache.cacheKey(for: pluginTrack, quality: .q320k))
    }
}
