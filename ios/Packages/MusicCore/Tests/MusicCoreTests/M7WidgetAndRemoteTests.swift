import Foundation
import MusicWidgetShared
import Testing
@testable import MusicCore

@MainActor
private final class M7LikeMockBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor @Sendable (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor @Sendable () -> Void)?
    var onPlaybackFailed: (@MainActor @Sendable (String) -> Void)?
    var onRemoteCommand: (@MainActor @Sendable (RemotePlaybackCommand) -> Void)?

    var likeStates: [(enabled: Bool, active: Bool)] = []

    func load(source: ResolvedMediaSource) {}
    func load(source: ResolvedMediaSource, cacheKey: String?) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
    func setLikeCommandState(isEnabled: Bool, isActive: Bool) { likeStates.append((isEnabled, isActive)) }
}

@Suite("M7.1 Widget Artwork & Lock Screen Like Tests")
struct M7WidgetAndRemoteTests {
    @Test("SharedWidgetStore saves/loads artwork safely, rejects path traversal, and prunes old files")
    func widgetArtworkCacheSafetyAndPruning() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("m7-art-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let fileName = SharedWidgetStore.saveArtworkData(jpeg, forTrackKey: "p1::t1", baseDirectory: tmpDir)
        #expect(fileName != nil)
        #expect(SharedWidgetStore.loadArtworkData(fileName: fileName, baseDirectory: tmpDir) == jpeg)

        // Path traversal must be rejected
        #expect(SharedWidgetStore.loadArtworkData(fileName: "../secret.jpg", baseDirectory: tmpDir) == nil)
        #expect(SharedWidgetStore.loadArtworkData(fileName: "sub/art-123.jpg", baseDirectory: tmpDir) == nil)
        #expect(SharedWidgetStore.loadArtworkData(fileName: "not-prefixed.jpg", baseDirectory: tmpDir) == nil)

        // Oversized payload (>512KB) rejected
        let huge = Data(repeating: 0xAB, count: 600 * 1024)
        #expect(SharedWidgetStore.saveArtworkData(huge, forTrackKey: "p1::huge", baseDirectory: tmpDir) == nil)

        // Pruning keeps <= 10 cached files
        for idx in 0..<14 {
            _ = SharedWidgetStore.saveArtworkData(jpeg, forTrackKey: "p1::track-\(idx)", baseDirectory: tmpDir)
        }
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: tmpDir.path)) ?? []
        #expect(remaining.count <= 10)
    }

    @Test("AudioPlayerService syncs Lock Screen like state and handles remote toggleLike command")
    @MainActor
    func lockScreenLikeCommandSync() {
        let backend = M7LikeMockBackend()
        let t1 = Track(id: "t1", sourceId: "local.single", sourceKind: .local, title: "Song 1", artist: "A", duration: 120)
        var favorites: Set<String> = []

        let player = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { t, _ in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(t.id).flac"), quality: .flac, resolverId: "local")
            }
        )
        player.isTrackFavoriteProvider = { favorites.contains($0.id) }
        player.onToggleTrackFavorite = { track in
            if favorites.contains(track.id) {
                favorites.remove(track.id)
            } else {
                favorites.insert(track.id)
            }
        }

        player.play(tracks: [t1], startIndex: 0)
        #expect(backend.likeStates.last?.enabled == true)
        #expect(backend.likeStates.last?.active == false)

        // Remote Lock Screen tap on Like button
        backend.onRemoteCommand?(.toggleLike)
        #expect(favorites.contains("t1"))
        #expect(backend.likeStates.last?.enabled == true)
        #expect(backend.likeStates.last?.active == true)

        // External in-app unfavorite updates Lock Screen state via refreshFavoriteCommandState
        favorites.remove("t1")
        player.refreshFavoriteCommandState()
        #expect(backend.likeStates.last?.enabled == true)
        #expect(backend.likeStates.last?.active == false)

        // Clearing queue disables Lock Screen like command
        player.clearQueue()
        #expect(backend.likeStates.last?.enabled == false)
        #expect(backend.likeStates.last?.active == false)
    }
}
