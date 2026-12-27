import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class M5PolicyBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    func load(source: ResolvedMediaSource) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

private final class M5QualityRecordingResolver: MediaURLResolver, @unchecked Sendable {
    let resolverId = "qrec"
    let displayName = "Recorder"
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [
        .tx: [.q128k, .q320k, .flac, .hires]
    ]
    private let lock = NSLock()
    private var qualities: [AudioQuality] = []
    var recordedQualities: [AudioQuality] { lock.withLock { qualities } }

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        lock.withLock { qualities.append(quality) }
        return ResolvedMediaSource(url: URL(string: "https://cdn.example/\(track.id).mp3")!, quality: quality, resolverId: resolverId)
    }
}

private final class M5StubDownloadTransport: FileDownloadTransport, @unchecked Sendable {
    func download(url: URL, headers: [String: String], onProgress: @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("m5-dl-\(UUID().uuidString).mp3")
        try Data("ID3AUDIO".utf8).write(to: tmp)
        onProgress(1.0)
        return FileDownloadResult(tempFileURL: tmp, contentType: "audio/mpeg", expectedLength: 8)
    }
}

@Suite("M5 Network Policy & Data Saver Tests")
struct M5NetworkAndPolicyTests {
    @Test("Automatic offline sync reacts to Wi-Fi and playlist changes without resuming user pauses")
    @MainActor
    func automaticPlaylistWiFiTransition() throws {
        let schema = Schema([DownloadedTrackRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = DownloadManager(modelContext: container.mainContext, downloadsDirectory: dir,
            maxConcurrentDownloads: 1, transport: M5StubDownloadTransport(),
            originProviderLookup: { _ in nil }, resolversProvider: { [M5QualityRecordingResolver()] })
        let local = Track(id: "x", sourceId: "local", sourceKind: .local, title: "本地", artist: "A")
        let songs = ["a", "b", "c", "manual"].map { Track(id: $0, sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: $0, artist: "A") }
        let list = UserPlaylistRecord(name: "同步", tracksJSON: try JSONEncoder().encode([songs[0], local, songs[1]]))
        let other = UserPlaylistRecord(name: "另一张", tracksJSON: try JSONEncoder().encode([songs[1], songs[2]]))
        var enabled: Set<String> = [list.playlistId]
        func sync(_ wifi: Bool) -> Int {
            manager.synchronizeAutoOffline(playlists: [list, other], enabledIDs: enabled, wiFiAvailable: wifi, preferredQuality: .flac)
        }
        defer { manager.pauseAll() }
        #expect(sync(false) == 0)
        #expect(manager.activeTasks.isEmpty)
        #expect(sync(true) == 2)
        #expect(manager.taskStatus(for: local) == nil)
        #expect(sync(true) == 0)
        manager.pause(trackKey: DownloadManager.trackKey(songs[1]))
        #expect(sync(false) == 0)
        manager.resumeAll()
        #expect(manager.taskStatus(for: songs[0]) == .paused)
        manager.enqueue(track: songs[3], preferredQuality: .q320k)
        #expect(manager.taskStatus(for: songs[3]) == .downloading(0))
        enabled.insert(other.playlistId)
        #expect(sync(true) == 1)
        #expect(manager.taskStatus(for: songs[1]) == .paused)
        #expect(manager.taskStatus(for: songs[0]) == .queued)
        list.tracksJSON = Data("[]".utf8)
        #expect(sync(true) == 0)
        #expect(manager.taskStatus(for: songs[0]) == nil)
        enabled.removeAll()
        #expect(sync(true) == 0)
        #expect(manager.activeTasks.map(\.track.id) == ["manual"])
    }

    @Test("DataSaverSettings caps cellular quality without upgrading lower preference and leaves Wi-Fi uncapped")
    func dataSaverQualityCappingLogic() {
        let settings = DataSaverSettings(cellularQualityCap: .q320k, wifiOnlyDownloads: true)
        #expect(settings.effectiveQuality(preferred: .flac, isCellular: true) == .q320k)
        #expect(settings.effectiveQuality(preferred: .hires, isCellular: true) == .q320k)
        #expect(settings.effectiveQuality(preferred: .q128k, isCellular: true) == .q128k)
        #expect(settings.effectiveQuality(preferred: .hires, isCellular: false) == .hires)
        #expect(settings.allowsDownload(isCellular: true) == false)
        #expect(settings.allowsDownload(isCellular: false) == true)

        let unlimited = DataSaverSettings(cellularQualityCap: nil, wifiOnlyDownloads: false)
        #expect(unlimited.effectiveQuality(preferred: .master, isCellular: true) == .master)
        #expect(unlimited.allowsDownload(isCellular: true) == true)
    }

    @Test("AudioPlayerService resolves streams using effectiveQualityProvider cap")
    @MainActor
    func playerServiceUsesEffectiveQualityProvider() async throws {
        let backend = M5PolicyBackend()
        let resolver = M5QualityRecordingResolver()
        let service = AudioPlayerService(
            backend: backend,
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] },
            effectiveQualityProvider: { preferred in
                DataSaverSettings(cellularQualityCap: .q128k).effectiveQuality(preferred: preferred, isCellular: true)
            }
        )
        service.preferredQuality = .flac
        let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "T1", artist: "A")
        service.play(tracks: [track], startIndex: 0)

        await service.waitUntilLoadSettles(timeoutSeconds: 12)
        try #require(service.status == .playing)
        #expect(resolver.recordedQualities == [.q128k])
        #expect(service.preferredQuality == .flac)
    }

    @Test("DownloadManager pauses queued downloads when Wi-Fi-only policy blocks cellular and resumes on Wi-Fi")
    @MainActor
    func downloadManagerHonorsWiFiOnlyPolicy() async throws {
        let schema = Schema([DownloadedTrackRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m5-wifi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        final class BoolBox: @unchecked Sendable { var value = false }
        let allowBox = BoolBox()
        let resolver = M5QualityRecordingResolver()
        let manager = DownloadManager(
            modelContext: container.mainContext,
            downloadsDirectory: dir,
            transport: M5StubDownloadTransport(),
            playbackResolver: PlaybackResolver(preferExternalResolvers: true),
            originProviderLookup: { _ in nil },
            resolversProvider: { [resolver] },
            canDownloadNow: { allowBox.value }
        )

        let track = Track(id: "dl1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "DL", artist: "A")
        manager.enqueue(track: track, preferredQuality: .q320k)
        #expect(manager.isBlockedByNetworkPolicy == true)
        #expect(manager.taskStatus(for: track) == .paused)
        #expect(manager.isDownloaded(track) == false)

        allowBox.value = true
        manager.resumeAll()
        let deadline = ContinuousClock.now + .seconds(12)
        while !manager.isDownloaded(track), .now < deadline {
            if case .failed = manager.taskStatus(for: track) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(manager.taskStatus(for: track) == .completed)
        #expect(manager.isDownloaded(track) == true)
    }
}
