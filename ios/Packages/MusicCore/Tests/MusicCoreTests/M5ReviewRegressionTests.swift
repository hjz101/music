import CoreFoundation
import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M5RevBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var lastVolume: Float = 1.0
    var lastSeek: TimeInterval?

    func load(source: ResolvedMediaSource) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) { lastSeek = time }
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    func setVolume(_ volume: Float) { lastVolume = volume }
}

private final class M5RevTransport: FileDownloadTransport, @unchecked Sendable {
    func download(url: URL, headers: [String: String], onProgress: @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult {
        try await Task.sleep(nanoseconds: 50_000_000)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("m5-rev-\(UUID().uuidString).mp3")
        try Data("ID3AUDIO".utf8).write(to: tmp)
        onProgress(1.0)
        return FileDownloadResult(tempFileURL: tmp, contentType: "audio/mpeg", expectedLength: 8)
    }
}

private final class M5RevResolver: MediaURLResolver, @unchecked Sendable {
    let resolverId = "rev"
    let displayName = "Rev"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.q128k, .q320k, .flac]]

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        ResolvedMediaSource(url: URL(string: "https://cdn.example/\(track.id).mp3")!, quality: quality, resolverId: resolverId)
    }
}

@Suite("M5 Review Regression Tests")
struct M5ReviewRegressionTests {
    @Test("Sequential end-of-queue and playback failure restore crossfade volume to 1.0 and reset EOF")
    @MainActor
    func crossfadeVolumeAlwaysRestoresOnEndAndFailure() {
        let backend = M5RevBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        let t1 = Track(id: "t1", sourceId: "local", sourceKind: .local, title: "One", artist: "A")
        service.playMode = .sequential
        service.crossfadeDuration = 3.0
        service.play(tracks: [t1], startIndex: 0)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(99.0)
        #expect(backend.lastVolume < 0.5)

        backend.onDidPlayToEnd?()
        #expect(service.status == .paused)
        #expect(backend.lastVolume == 1.0)
        #expect(service.currentTime == 0)
        #expect(backend.lastSeek == 0)

        // Mid-fade shortening crossfade restores volume to 1.0
        service.play(tracks: [t1], startIndex: 0)
        backend.onDurationUpdate?(100)
        backend.onTimeUpdate?(97.5) // remaining 2.5 <= 3.0
        #expect(backend.lastVolume < 0.95)
        service.crossfadeDuration = 1.5
        #expect(backend.lastVolume == 1.0)

        // Failure during fade-out restores volume to 1.0
        backend.onTimeUpdate?(99.0)
        #expect(backend.lastVolume < 0.95)
        backend.onPlaybackFailed?("Network drop")
        #expect(backend.lastVolume == 1.0)
    }

    @Test("Queue entry UUIDs stay aligned with queue across enqueue, reorder, remove, and clear")
    @MainActor
    func queueEntryIdsStayAligned() {
        let backend = M5RevBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, q in ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).mp3"), quality: q, resolverId: "local") }
        )
        let t1 = Track(id: "1", sourceId: "local", sourceKind: .local, title: "A", artist: "X")
        let t2 = Track(id: "2", sourceId: "local", sourceKind: .local, title: "B", artist: "X")
        let t3 = Track(id: "3", sourceId: "local", sourceKind: .local, title: "C", artist: "X")

        service.play(tracks: [t1, t2], startIndex: 0)
        let id1 = service.queueEntryIds[0]
        let id2 = service.queueEntryIds[1]

        service.enqueueNext(t3)
        #expect(service.queueEntryIds.count == 3)
        let id3 = service.queueEntryIds[1]

        service.moveQueueItem(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(service.queueEntryIds == [id2, id1, id3])

        service.removeFromQueue(at: 0)
        #expect(service.queueEntryIds == [id1, id3])

        service.clearQueue()
        #expect(service.queueEntryIds.isEmpty)
    }

    @Test("DownloadManager.resumeAll preserves user-paused tasks while resuming policy-paused tasks")
    @MainActor
    func userPausedDownloadNotResumedByResumeAll() async throws {
        let schema = Schema([DownloadedTrackRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m5-userpause-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        final class BoolBox: @unchecked Sendable { var value = false }
        let allowBox = BoolBox()
        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: M5RevTransport(),
            playbackResolver: PlaybackResolver(),
            originProviderLookup: { _ in nil },
            resolversProvider: { [M5RevResolver()] },
            canDownloadNow: { allowBox.value }
        )

        let tUser = Track(id: "u1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "UserPaused", artist: "A")
        let tPolicy = Track(id: "p1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "PolicyPaused", artist: "A")

        manager.enqueue(track: tUser, preferredQuality: .q320k)
        manager.enqueue(track: tPolicy, preferredQuality: .q320k)
        manager.pause(trackKey: DownloadManager.trackKey(tUser))

        allowBox.value = true
        manager.resumeAll()

        let deadline = Date().addingTimeInterval(2.0)
        while !manager.isDownloaded(tPolicy) && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(manager.isDownloaded(tPolicy) == true)
        #expect(manager.isDownloaded(tUser) == false)
        #expect(manager.taskStatus(for: tUser) == .paused)
    }

    @Test("StreamCacheManager matches cached higher quality under cellular cap to avoid redownload")
    func streamCacheMatchesHigherCachedQualityUnderCap() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m5-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = StreamCacheManager(directory: dir, maxBytes: 10_000_000)
        let track = Track(id: "c1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "FlacHit", artist: "A")
        let flacKey = cache.cacheKey(for: track, quality: .flac)
        try cache.storeComplete(
            data: Data("FLACDATA".utf8),
            forKey: flacKey,
            fileExtension: "flac",
            contentType: "audio/flac",
            quality: .flac,
            resolverId: "lx"
        )

        // Cellular cap asks for .q320k -> must hit already-cached .flac!
        let hit = cache.completeCachedSource(for: track, quality: .q320k)
        #expect(hit != nil)
        #expect(hit?.quality == .flac)
    }

    @Test("LyricOverrideStore decodes GB18030 Chinese .lrc, rejects metadata-only and >1MB files")
    func lyricOverrideStoreHandlesGBKAndLimits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m5-lrc-rev-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LyricOverrideStore(directory: dir)
        let track = Track(id: "g1", sourceId: "local", sourceKind: .local, title: "中文歌", artist: "歌手")

        // GB18030 encoded file
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let gbkURL = dir.appendingPathComponent("gbk.lrc")
        let gbkData = "[00:08.00]你好世界".data(using: gbEncoding)!
        try gbkData.write(to: gbkURL)

        let doc = try store.saveLyric(fromFileURL: gbkURL, for: track)
        #expect(doc.lines.first?.text == "你好世界")

        // Metadata-only file rejected without leaving hasCustomLyric == true
        let track2 = Track(id: "g2", sourceId: "local", sourceKind: .local, title: "Empty", artist: "A")
        #expect(throws: LyricImportError.emptyOrUnusableLyrics) {
            _ = try store.saveLyric("[ti:Only Header]\n[ar:Nobody]", for: track2)
        }
        #expect(store.hasCustomLyric(for: track2) == false)

        // > 1 MB file rejected
        let bigURL = dir.appendingPathComponent("huge.lrc")
        try Data(repeating: 0x41, count: LyricOverrideStore.maxFileBytes + 128).write(to: bigURL)
        #expect(throws: LyricImportError.fileTooLarge(1024)) {
            _ = try store.saveLyric(fromFileURL: bigURL, for: track2)
        }
    }
}
