import Foundation
import Testing
@testable import MusicCore
import MusicWidgetShared

@Suite("M15.1–M15.5 OpenSubsonic Two-Way Sync, AVQueuePlayer Gapless & Share Extension Inbox")
struct M15EcosystemCoreTests {
    private final class MockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        var recordedURLs: [URL] = []
        var responder: (@Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse)?

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            recordedURLs.append(request.url)
            if let responder {
                return try responder(request)
            }
            return HTTPBridgeResponse(
                statusCode: 200,
                headers: [:],
                body: #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#
            )
        }
    }

    @Test("OpenSubsonic star/unstar, getStarred2, createPlaylist, updatePlaylist & deletePlaylist send valid Subsonic requests")
    func openSubsonicTwoWaySyncEndpoints() async throws {
        let secrets = InMemorySecretStore()
        try secrets.set("secret-pass", forKey: "remote.nav-1.password")
        let mockHTTP = MockHTTPClient()
        mockHTTP.responder = { req in
            let path = req.url.path
            if path.hasSuffix("/rest/getStarred2.view") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: [:],
                    body: #"{"subsonic-response":{"status":"ok","starred2":{"song":[{"id":"s-42","title":"Starlight","artist":"Muse","duration":240,"suffix":"flac"}]}}}"#
                )
            }
            if path.hasSuffix("/rest/createPlaylist.view") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: [:],
                    body: #"{"subsonic-response":{"status":"ok","playlist":{"id":"pl-99","name":"My Synced List","songCount":2}}}"#
                )
            }
            return HTTPBridgeResponse(
                statusCode: 200,
                headers: [:],
                body: #"{"subsonic-response":{"status":"ok"}}"#
            )
        }

        let config = RemoteSourceConfig(
            id: "nav-1",
            name: "Navidrome",
            kind: .opensubsonic,
            baseURL: URL(string: "https://music.example.com")!,
            username: "alice"
        )
        let provider = OpenSubsonicProvider(
            config: config,
            secretStore: secrets,
            httpClient: mockHTTP,
            saltGenerator: { "fixedsalt123" }
        )

        try await provider.star(songId: "s-42")
        try await provider.unstar(songId: "s-42")
        let starred = try await provider.fetchStarredTracks()
        #expect(starred.count == 1)
        #expect(starred.first?.id == "s-42")
        #expect(starred.first?.sourceKind == .opensubsonic)

        let created = try await provider.createRemotePlaylist(name: "My Synced List", songIds: ["s-1", "s-2"])
        #expect(created?.id == "pl-99")
        #expect(created?.worksNum == 2)

        try await provider.updateRemotePlaylist(
            playlistId: "pl-99",
            name: "Renamed",
            songIdsToAdd: ["s-3", "s-4"],
            songIndexesToRemove: [0, 2]
        )
        try await provider.deleteRemotePlaylist(playlistId: "pl-99")

        // Verify query encoding & descending removal order
        let updateURL = try #require(mockHTTP.recordedURLs.first { $0.path.hasSuffix("/rest/updatePlaylist.view") })
        let items = URLComponents(url: updateURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(where: { $0.name == "playlistId" && $0.value == "pl-99" }))
        #expect(items.filter { $0.name == "songIdToAdd" }.map(\.value) == ["s-3", "s-4"])
        #expect(items.filter { $0.name == "songIndexToRemove" }.map(\.value) == ["2", "0"])

        // Reject empty IDs cleanly
        await #expect(throws: OpenSubsonicError.self) {
            try await provider.star(songId: "   ")
        }
    }

    @MainActor
    @Test("AVAudioPlayerBackend enqueues preloaded item into AVQueuePlayer and clears/promotes cleanly")
    func avQueuePlayerGaplessEnqueueAndClear() {
        let backend = AVAudioPlayerBackend()
        let src1 = ResolvedMediaSource(
            url: URL(fileURLWithPath: "/tmp/nonexistent-gapless-1.mp3"),
            quality: .q320k,
            isLocalFile: true,
            resolverId: "test"
        )
        let src2 = ResolvedMediaSource(
            url: URL(fileURLWithPath: "/tmp/nonexistent-gapless-2.mp3"),
            quality: .q320k,
            isLocalFile: true,
            resolverId: "test"
        )
        backend.load(source: src1, cacheKey: "k1")
        #expect(backend.isNextItemEnqueuedForGapless == false)

        backend.preload(source: src2, cacheKey: "k2")
        #expect(backend.isNextItemEnqueuedForGapless == true)

        backend.clearPreload()
        #expect(backend.isNextItemEnqueuedForGapless == false)

        // Preload again and promote directly via load()
        backend.preload(source: src2, cacheKey: "k2")
        #expect(backend.isNextItemEnqueuedForGapless == true)
        backend.load(source: src2, cacheKey: "k2")
        #expect(backend.isNextItemEnqueuedForGapless == false)
    }

    @Test("SharedImportInbox extracts URLs, stages safe files, rejects traversal/unsafe schemes, and drains atomically")
    func shareImportInboxLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M15Share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Deep link URL round-trip & scheme guard
        let sharedURL = URL(string: "https://y.qq.com/n/ryqq/playlist/123456")!
        let deep = WidgetDeepLink.shareImportURL(sharedURL: sharedURL)
        #expect(WidgetDeepLink.parse(deep) == .shareImport)
        #expect(WidgetDeepLink.extractSharedURL(from: deep) == sharedURL)
        let badDeep = URL(string: "musicapp://action/share-import?url=javascript:alert(1)")!
        #expect(WidgetDeepLink.extractSharedURL(from: badDeep) == nil)

        // Extract link from typical Chinese music app share copy
        let extracted = SharedImportInbox.extractFirstHTTPURL(from: "分享周杰伦的单曲《晴天》https://music.163.com/#/song?id=186016 (@网易云音乐)")
        #expect(extracted?.host == "music.163.com")
        #expect(SharedImportInbox.extractFirstHTTPURL(from: "file:///etc/passwd") == nil)

        // Enqueue URL + staged .js + .lrc files
        let urlItem = SharedImportInbox.enqueueSharedURL(sharedURL, sharedText: "歌单分享", baseDirectory: dir)
        #expect(urlItem != nil)

        let jsURL = dir.appendingPathComponent("src.js")
        try Data("module.exports = { platform: 'demo' };".utf8).write(to: jsURL)
        let jsItem = SharedImportInbox.enqueueSharedFile(from: jsURL, suggestedFileName: "../../evil/demo.js", baseDirectory: dir)
        #expect(jsItem?.kind == .pluginScript)
        #expect(jsItem?.originalFileName == "demo.js")

        let badExtURL = dir.appendingPathComponent("app.exe")
        try Data("MZ".utf8).write(to: badExtURL)
        #expect(SharedImportInbox.enqueueSharedFile(from: badExtURL, baseDirectory: dir) == nil)

        let drained = SharedImportInbox.drainPendingItems(baseDirectory: dir)
        #expect(drained.count == 2)
        #expect(SharedImportInbox.drainPendingItems(baseDirectory: dir).isEmpty)

        // Verify staged file resolves inside inbox root and cleans up cleanly
        let stagedJS = try #require(drained.first { $0.kind == .pluginScript })
        let resolvedJS = try #require(SharedImportInbox.resolveFileURL(for: stagedJS, baseDirectory: dir))
        #expect(FileManager.default.fileExists(atPath: resolvedJS.path))
        SharedImportInbox.cleanupStagedFile(for: stagedJS, baseDirectory: dir)
        #expect(!FileManager.default.fileExists(atPath: resolvedJS.path))

        // Path traversal attempt on resolveFileURL returns nil
        let malicious = SharedImportItem(kind: .pluginScript, relativeFilePath: "../../etc/passwd")
        #expect(SharedImportInbox.resolveFileURL(for: malicious, baseDirectory: dir) == nil)
    }
}
