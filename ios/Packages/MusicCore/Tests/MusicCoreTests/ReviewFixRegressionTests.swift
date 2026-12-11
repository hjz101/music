import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class ReviewStubHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try await handler(request)
    }
}

@MainActor
private final class ReviewMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var loadedSources: [ResolvedMediaSource] = []
    var pauseCount = 0
    var playCount = 0
    var isPlaying = false

    func load(source: ResolvedMediaSource) { loadedSources.append(source) }
    func play() { playCount += 1; isPlaying = true }
    func pause() { pauseCount += 1; isPlaying = false }
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

private struct ReviewDelayedResolver: MediaURLResolver {
    let resolverId: String = "lx"
    let displayName: String = "LX"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.q320k]]
    let delayNs: UInt64

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        try await Task.sleep(nanoseconds: delayNs)
        return ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id).mp3")!, quality: quality, resolverId: resolverId)
    }
}

@Suite("Final Review Regression Tests")
struct ReviewFixRegressionTests {
    @Test func logRedactorScrubsJSONAndQuotedSecrets() {
        let jsonLog = #"{"headers":{"X-API-Key":"SECRET_A","Authorization":"Bearer SECRET_B"},"apiKey":"SECRET_C","token":"SECRET_D"}"#
        let scrubbed = LogRedactor.redact(jsonLog)
        #expect(!scrubbed.contains("SECRET_A"))
        #expect(!scrubbed.contains("SECRET_B"))
        #expect(!scrubbed.contains("SECRET_C"))
        #expect(!scrubbed.contains("SECRET_D"))

        let quotedHeader = #"X-API-Key: "SECRET_E" cookie="SECRET_F""#
        let scrubbedHeader = LogRedactor.redact(quotedHeader)
        #expect(!scrubbedHeader.contains("SECRET_E"))
        #expect(!scrubbedHeader.contains("SECRET_F"))
    }

    @Test @MainActor func pauseAndEmptyQueueCancelInFlightLoadAndIgnoreLoadingEvents() async throws {
        let backend = ReviewMockBackend()
        let resolver = ReviewDelayedResolver(delayNs: 150_000_000)
        var snapshots: [PlaybackSnapshot] = []
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] },
            onSnapshotChanged: { snapshots.append($0) }
        )

        let t1 = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "1", artist: "A")
        let t2 = Track(id: "t2", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "2", artist: "A")

        service.play(tracks: [t1, t2], startIndex: 0)
        // Old backend ticks & EOF during .loading must be ignored
        backend.onTimeUpdate?(99.0)
        backend.onDidPlayToEnd?()
        #expect(service.currentTime == 0)
        #expect(service.currentIndex == 0)

        // Pause while loading must cancel in-flight resolve so it never auto-plays
        service.pause()
        try await Task.sleep(nanoseconds: 220_000_000)
        #expect(service.status == .paused)
        #expect(backend.playCount == 0)

        // Emptying queue while loading must cancel in-flight resolve
        service.play(tracks: [t1], startIndex: 0)
        service.removeFromQueue(at: 0)
        try await Task.sleep(nanoseconds: 220_000_000)
        #expect(service.status == .idle)
        #expect(backend.playCount == 0)
    }

    @Test @MainActor func seekPersistsUpdatedPositionInSnapshot() {
        let backend = ReviewMockBackend()
        var lastSnapshot: PlaybackSnapshot?
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            onSnapshotChanged: { lastSnapshot = $0 }
        )
        let t1 = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "1", artist: "A", duration: 200)
        service.restore(snapshot: PlaybackSnapshot(queue: [t1], currentIndex: 0, playMode: .loopAll, positionSeconds: 0, preferredQuality: .flac))
        service.seek(to: 75.0)
        #expect(lastSnapshot != nil)
        #expect(abs((lastSnapshot?.positionSeconds ?? 0) - 75.0) < 0.01)
    }

    @Test func musicFreeRejectsFileSchemeMediaURL() async throws {
        let script = """
        module.exports = {
          platform: "BadMedia",
          version: "1.0.0",
          async getMediaSource() {
            return { url: "file:///etc/passwd" };
          }
        };
        """
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "bad-media",
            code: script,
            httpClient: ReviewStubHTTPClient { _ in HTTPBridgeResponse(statusCode: 200, body: "{}") },
            userVariablesProvider: { [:] }
        )
        let track = Track(id: "1", sourceId: "bad-media", sourceKind: .plugin, platformCode: .tx, title: "T", artist: "A")
        await #expect(throws: PluginError.disallowedURLScheme("file")) {
            _ = try await adapter.resolveMedia(track: track, quality: .q320k)
        }
    }

    @Test func lxPreservesDeclaredPlatformKeyAndDoesNotOverwriteSongmidWithEmptyPayload() async throws {
        let script = """
        /*!
         * @name SDSource
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, async ({ source, info }) => {
          return "https://cdn.test/" + source + "/" + info.musicInfo.songmid + ".mp3";
        });
        send(EVENT_NAMES.inited, {
          status: true,
          sources: {
            sd: { name: "sd", type: "music", actions: ["musicUrl"], qualitys: ["320k"] }
          }
        });
        """
        let resolver = try await LXPluginResolver(
            pluginId: "lx-sd",
            code: script,
            httpClient: ReviewStubHTTPClient { _ in HTTPBridgeResponse(statusCode: 200, body: "{}") }
        )
        let track = Track(
            id: "real_id_99",
            sourceId: "mf",
            sourceKind: .plugin,
            platformCode: .qs,
            title: "Song",
            artist: "Artist",
            rawPayload: ["songmid": .string(""), "extra": .string("ok")]
        )
        let res = try await resolver.resolveURL(platform: .qs, track: track, quality: .q320k)
        #expect(res.url.absoluteString == "https://cdn.test/sd/real_id_99.mp3")
    }

    @Test func jsContextStringifiesNumericHeadersAndCancelsInFlightHttpOnTimeout() async throws {
        let state = CancelTracker()
        let script = """
        const axios = require("axios");
        module.exports = {
          platform: "HdrTest",
          version: "1.0.0",
          async search(q) {
            const res = await axios.get("https://hdr.test/" + q, {
              headers: { "X-Num": 12345, "X-Str": "ok" }
            });
            return { isEnd: true, data: res.data.items || [] };
          }
        };
        """
        let client = ReviewStubHTTPClient { req in
            if req.url.path == "/slow" {
                do {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                } catch {
                    state.markCancelled()
                    throw error
                }
            }
            #expect(req.headers["X-Num"] == "12345")
            #expect(req.headers["X-Str"] == "ok")
            return HTTPBridgeResponse(statusCode: 200, body: #"{"items":[]}"#)
        }

        let adapter = try await MusicFreePluginAdapter(
            pluginId: "hdr",
            code: script,
            httpClient: client,
            userVariablesProvider: { [:] },
            timeoutSeconds: 0.15
        )
        _ = try await adapter.search(query: "fast", page: 1, type: .music)

        await #expect(throws: PluginError.timeout) {
            _ = try await adapter.search(query: "slow", page: 1, type: .music)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(state.wasCancelled == true)
    }

    @Test func detectorDoesNotMisclassifyMusicFreeWithCustomFetchHelper() throws {
        let code = """
        function customFetch(u) { return u; }
        module.exports = { platform: "MyMF", version: "1.0.0", async search() { return { isEnd: true, data: [] }; } };
        """
        #expect(try PluginFormatDetector.detect(code: code) == .musicFree)
    }

    @Test @MainActor func moveResolverDownwardPlacesItemAtExpectedIndex() async throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: InstalledPluginRecord.self, PluginSubscriptionRecord.self, FavoriteTrackRecord.self, PlayHistoryRecord.self, UserPlaylistRecord.self, PlaybackStateRecord.self,
            configurations: config
        )
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = PluginManager(
            modelContext: container.mainContext,
            pluginsDirectory: tempDir,
            secretStore: InMemorySecretStore(),
            httpClient: ReviewStubHTTPClient { _ in HTTPBridgeResponse(statusCode: 200, body: "{}") }
        )

        func qtScript(_ name: String) -> String {
            """
            globalThis.MusicPlugin = {
              info: JSON.stringify({ name: "\(name)", version: "1.0.0", support: ["tx"] }),
              async getMusicUrl() { return "https://cdn.test/a.mp3"; }
            };
            """
        }

        _ = try await manager.importPlugin(code: qtScript("A"))
        _ = try await manager.importPlugin(code: qtScript("B"))
        _ = try await manager.importPlugin(code: qtScript("C"))

        // SwiftUI onMove dragging index 0 past index 1 supplies toOffset = 2
        manager.moveResolver(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        let names = manager.enabledMediaResolvers().map(\.displayName)
        #expect(names == ["B", "A", "C"])
    }
}

private final class CancelTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func markCancelled() { lock.withLock { cancelled = true } }
    var wasCancelled: Bool { lock.withLock { cancelled } }
}
