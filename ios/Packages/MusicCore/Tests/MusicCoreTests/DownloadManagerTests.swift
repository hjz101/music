import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var peak = 0
    private var calls = 0
    private var capturedHeaders: [[String: String]] = []

    func enter(headers: [String: String]) {
        lock.withLock {
            current += 1
            calls += 1
            if current > peak { peak = current }
            capturedHeaders.append(headers)
        }
    }

    func exit() {
        lock.withLock { current -= 1 }
    }

    var peakConcurrency: Int { lock.withLock { peak } }
    var totalCalls: Int { lock.withLock { calls } }
    var headersList: [[String: String]] { lock.withLock { capturedHeaders } }
}

private final class StubDownloadTransport: FileDownloadTransport, @unchecked Sendable {
    let handler: @Sendable (URL, [String: String], @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult
    init(_ handler: @escaping @Sendable (URL, [String: String], @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult) {
        self.handler = handler
    }
    func download(
        url: URL,
        headers: [String: String],
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileDownloadResult {
        try await handler(url, headers, onProgress)
    }
}

private struct CountingResolver: MediaURLResolver {
    let resolverId: String = "lx"
    let displayName: String = "LX"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.q128k, .q320k, .flac]]
    let counter: CounterBox
    let urlBuilder: @Sendable (Track, Int) -> ResolvedMediaSource

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        counter.enter(headers: [:])
        let n = counter.totalCalls
        counter.exit()
        return urlBuilder(track, n)
    }
}

@MainActor
private func makeDownloadContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(
        for: InstalledPluginRecord.self,
        FavoriteTrackRecord.self,
        UserPlaylistRecord.self,
        PlaybackStateRecord.self,
        DownloadedTrackRecord.self,
        configurations: config
    )
}

private func makeTempAudioFile(_ content: String) throws -> URL {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dl-tmp-\(UUID().uuidString).bin")
    try Data(content.utf8).write(to: tmp)
    return tmp
}

@Suite("DownloadManager")
struct DownloadManagerTests {
    @Test @MainActor func downloadsTrackResolvesFreshHeadersAndMovesAtomically() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolveCounter = CounterBox()
        let transportCounter = CounterBox()
        let resolver = CountingResolver(counter: resolveCounter) { track, _ in
            ResolvedMediaSource(
                url: URL(string: "https://cdn.test/\(track.id).flac")!,
                headers: ["Referer": "https://music.test", "User-Agent": "MusicApp"],
                quality: .flac,
                resolverId: "lx"
            )
        }
        let transport = StubDownloadTransport { _, headers, onProgress in
            transportCounter.enter(headers: headers)
            defer { transportCounter.exit() }
            onProgress(0.5)
            onProgress(1.0)
            return FileDownloadResult(tempFileURL: try makeTempAudioFile("FLAC_BYTES"), contentType: "audio/flac", expectedLength: 10)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "晴天", artist: "周杰伦")
        manager.enqueue(track: track, preferredQuality: .flac)
        try await manager.requireCompletedDownload(for: track)

        #expect(manager.isDownloaded(track) == true)
        #expect(transportCounter.headersList.first?["Referer"] == "https://music.test")
        let local = try #require(manager.localMediaSource(for: track))
        #expect(local.isLocalFile == true)
        #expect(local.url.pathExtension == "flac")
        #expect(try String(contentsOf: local.url, encoding: .utf8) == "FLAC_BYTES")
    }

    @Test @MainActor func rejectsHLSUrlAndMpegURLContentType() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-hls-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let counter = CounterBox()
        let resolver = CountingResolver(counter: counter) { track, _ in
            let path = track.id == "m3u8" ? "stream.m3u8" : "stream.audio"
            return ResolvedMediaSource(url: URL(string: "https://cdn.test/\(path)")!, quality: .q320k, resolverId: "lx")
        }
        let transport = StubDownloadTransport { _, _, _ in
            return FileDownloadResult(tempFileURL: try makeTempAudioFile("#EXTM3U"), contentType: "application/vnd.apple.mpegurl", expectedLength: 7)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let t1 = Track(id: "m3u8", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "HLS1", artist: "A")
        let t2 = Track(id: "ctype", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "HLS2", artist: "A")
        manager.enqueue(track: t1, preferredQuality: .q320k)
        manager.enqueue(track: t2, preferredQuality: .q320k)
        let deadline = ContinuousClock.now + .seconds(12)
        while manager.activeTasks.filter({
            if case .failed = $0.status { return true }
            return false
        }).count < 2 && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(manager.isDownloaded(t1) == false)
        #expect(manager.isDownloaded(t2) == false)
        let failedCount = manager.activeTasks.filter {
            if case .failed(let msg) = $0.status { return msg.contains("HLS") }
            return false
        }.count
        #expect(failedCount == 2)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        #expect(files.isEmpty)
    }

    @Test @MainActor func enforcesMaxConcurrencyOfTwo() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-conc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolveCounter = CounterBox()
        let transportCounter = CounterBox()
        let resolver = CountingResolver(counter: resolveCounter) { track, _ in
            ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id).mp3")!, quality: .q320k, resolverId: "lx")
        }
        let transport = StubDownloadTransport { _, headers, _ in
            transportCounter.enter(headers: headers)
            defer { transportCounter.exit() }
            try await Task.sleep(nanoseconds: 80_000_000)
            return FileDownloadResult(tempFileURL: try makeTempAudioFile("MP3"), contentType: "audio/mpeg", expectedLength: 3)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            maxConcurrentDownloads: 2,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let tracks = (1...4).map { Track(id: "c\($0)", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "C\($0)", artist: "A") }
        for t in tracks { manager.enqueue(track: t, preferredQuality: .q320k) }
        let deadline = ContinuousClock.now + .seconds(12)
        while !tracks.allSatisfy({ manager.isDownloaded($0) }) && ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(transportCounter.peakConcurrency <= 2)
        #expect(tracks.allSatisfy { manager.isDownloaded($0) })
    }

    @Test @MainActor func pauseResumeResolvesFreshURLAndDeleteRemovesDiskFile() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-pr-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolveCounter = CounterBox()
        let transportStarted = CounterBox()
        let resolver = CountingResolver(counter: resolveCounter) { track, attempt in
            ResolvedMediaSource(url: URL(string: "https://cdn.test/\(track.id)?v=\(attempt)")!, quality: .q320k, resolverId: "lx")
        }
        let transport = StubDownloadTransport { url, _, _ in
            transportStarted.enter(headers: [:])
            defer { transportStarted.exit() }
            if url.absoluteString.contains("v=1") {
                try await Task.sleep(nanoseconds: 300_000_000)
            }
            return FileDownloadResult(tempFileURL: try makeTempAudioFile("FRESH"), contentType: "audio/mpeg", expectedLength: 5)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let track = Track(id: "pr1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "PR", artist: "A")
        let key = DownloadManager.trackKey(track)
        manager.enqueue(track: track, preferredQuality: .q320k)

        // 轮询等待首次下载真正开始，而不是固定 sleep：慢机上 40ms 内 resolve 可能尚未被调度，
        // 此时 pause 会取消一个还没解析过的任务，导致 resume 后只解析一次，断言误判为回归。
        let startDeadline = ContinuousClock.now + .seconds(12)
        while transportStarted.totalCalls == 0 && ContinuousClock.now < startDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try #require(transportStarted.totalCalls >= 1)

        manager.pause(trackKey: key)
        #expect(manager.activeTasks.first(where: { $0.id == key })?.status == .paused)

        manager.resume(trackKey: key)
        try await manager.requireCompletedDownload(for: track)

        #expect(resolveCounter.totalCalls >= 2)
        #expect(manager.isDownloaded(track) == true)
        let fileURL = try #require(manager.localMediaSource(for: track)?.url)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        try manager.deleteDownload(trackKey: key)
        #expect(manager.isDownloaded(track) == false)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test @MainActor func rejectsHTMLAndJSONErrorPayloadsFromOfflineDownloads() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-non-audio-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolveCounter = CounterBox()
        let resolver = CountingResolver(counter: resolveCounter) { track, _ in
            ResolvedMediaSource(
                url: URL(string: "https://cdn.test/\(track.id)")!,
                quality: .q320k,
                resolverId: "lx"
            )
        }
        let transport = StubDownloadTransport { _, _, _ in
            FileDownloadResult(
                tempFileURL: try makeTempAudioFile("{\"code\":500,\"msg\":\"expired\"}"),
                contentType: "application/json; charset=utf-8",
                expectedLength: 28
            )
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] }
        )

        let track = Track(id: "bad-json", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Bad", artist: "A")
        let key = DownloadManager.trackKey(track)
        manager.enqueue(track: track, preferredQuality: .q320k)
        let failDeadline = ContinuousClock.now + .seconds(12)
        while ContinuousClock.now < failDeadline {
            if case .failed? = manager.activeTasks.first(where: { $0.id == key })?.status { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(manager.isDownloaded(track) == false)
        if case .failed(let msg)? = manager.activeTasks.first(where: { $0.id == key })?.status {
            #expect(msg.contains("不是有效音频"))
        } else {
            Issue.record("Expected failed status for JSON error payload")
        }
    }

    @Test @MainActor func promotesCompleteStreamCacheEvenWhenNetworkBlocked() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cachedFile = FileManager.default.temporaryDirectory.appendingPathComponent("stream-cache-\(UUID().uuidString).flac")
        try Data("fLaC_REAL_AUDIO_BYTES".utf8).write(to: cachedFile)
        defer { try? FileManager.default.removeItem(at: cachedFile) }

        let transportCounter = CounterBox()
        let transport = StubDownloadTransport { _, headers, _ in
            transportCounter.enter(headers: headers)
            defer { transportCounter.exit() }
            throw DownloadError.httpStatus(500)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            canDownloadNow: { false },
            cachedMediaLookup: { _, _ in
                ResolvedMediaSource(
                    url: cachedFile,
                    quality: .flac,
                    contentLength: 21,
                    isLocalFile: true,
                    resolverId: "stream_cache"
                )
            }
        )

        let track = Track(id: "cached-1", sourceId: "official::kg", sourceKind: .plugin, platformCode: .kg, title: "小熊", artist: "金志文")
        manager.enqueue(track: track, preferredQuality: .flac)
        try await manager.requireCompletedDownload(for: track)

        #expect(manager.isDownloaded(track) == true)
        #expect(transportCounter.totalCalls == 0)
        let saved = try #require(manager.localMediaSource(for: track))
        #expect(saved.url.pathExtension == "flac")
        #expect(try String(contentsOf: saved.url, encoding: .utf8) == "fLaC_REAL_AUDIO_BYTES")
    }

    @Test @MainActor func fallsBackToCrossSourceLookupWhenPrimaryResolutionFails() async throws {
        let container = try makeDownloadContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dls-failover-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolveCounter = CounterBox()
        let txResolver = CountingResolver(counter: resolveCounter) { track, _ in
            ResolvedMediaSource(
                url: URL(string: "https://cdn.test/\(track.id).mp3")!,
                quality: .q320k,
                resolverId: "lx"
            )
        }
        let transport = StubDownloadTransport { _, _, onProgress in
            onProgress(1.0)
            return FileDownloadResult(tempFileURL: try makeTempAudioFile("ID3_MP3_BYTES"), contentType: "audio/mpeg", expectedLength: 13)
        }

        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: transport,
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [txResolver] }
        )
        manager.crossSourceTrackLookup = { _ in
            Track(id: "alt-tx-1", sourceId: "official::tx", sourceKind: .plugin, platformCode: .tx, title: "晴天", artist: "周杰伦")
        }

        // Primary track is on .kg which txResolver doesn't support -> must fail over to .tx alternate.
        let primaryTrack = Track(id: "kg-1", sourceId: "official::kg", sourceKind: .plugin, platformCode: .kg, title: "晴天", artist: "周杰伦")
        manager.enqueue(track: primaryTrack, preferredQuality: .q320k)
        try await manager.requireCompletedDownload(for: primaryTrack)

        #expect(manager.isDownloaded(primaryTrack) == true)
        #expect(resolveCounter.totalCalls == 1)
    }
}

@MainActor extension DownloadManager {
    func requireCompletedDownload(for track: Track, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(12)
        waiting: while .now < deadline {
            switch taskStatus(for: track) {
            case .queued, .downloading: try await Task.sleep(for: .milliseconds(20))
            default: break waiting
            }
        }
        try #require(taskStatus(for: track) == .completed, sourceLocation: sourceLocation)
        try #require(isDownloaded(track), sourceLocation: sourceLocation)
    }
}
