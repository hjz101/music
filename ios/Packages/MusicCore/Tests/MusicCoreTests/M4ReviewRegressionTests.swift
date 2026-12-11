import CoreAudio
import CoreMedia
import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class ReviewSleepBackend: AudioPlayerBackend {
    var onTimeUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDurationUpdate: (@MainActor (TimeInterval) -> Void)?
    var onDidPlayToEnd: (@MainActor () -> Void)?
    var onPlaybackFailed: (@MainActor (String) -> Void)?
    var onRemoteCommand: (@MainActor (RemotePlaybackCommand) -> Void)?

    var loadedCount = 0
    var lastSeek: TimeInterval?

    func load(source: ResolvedMediaSource) { loadedCount += 1 }
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) { lastSeek = time }
    func updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float) {}
}

private final class ReviewHTTPStub: HTTPBridgeClient, @unchecked Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        HTTPBridgeResponse(statusCode: 200, headers: [:], body: "{}")
    }
}

@Suite("M4 Review Regression Tests")
struct M4ReviewRegressionTests {
    @Test("Overlapping EqualizerTapInstance unprepare on item A does not disable item B")
    func overlappingTapLifecycleIsIsolated() {
        let controller = EqualizerTapController()
        controller.update(settings: EqualizerSettings(isEnabled: true, preset: .custom, bandGainsDB: [10, 0, 0, 0, 0]))

        let asbd = AudioStreamBasicDescription(
            mSampleRate: 44100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )

        let tapA = EqualizerTapInstance(controller: controller)
        let tapB = EqualizerTapInstance(controller: controller)

        tapA.prepare(maxFrames: 4096, format: asbd)
        tapB.prepare(maxFrames: 4096, format: asbd)
        // Old item's tap unprepares AFTER new item's tap prepared
        tapA.unprepare()

        // Tap B must still actively boost 60 Hz!
        var samples = (0..<4096).map { i in
            0.15 * sin(Float(2.0 * Double.pi * 60.0 * Double(i) / 44100.0))
        }
        let rmsBefore = sqrt(samples.dropFirst(1024).reduce(0.0) { $0 + Double($1) * Double($1) } / 3072.0)

        samples.withUnsafeMutableBytes { raw in
            var abl = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(raw.count),
                    mData: raw.baseAddress
                )
            )
            withUnsafeMutablePointer(to: &abl) { ablPtr in
                tapB.process(bufferList: UnsafeMutableAudioBufferListPointer(ablPtr), frameCount: 4096)
            }
        }

        let rmsAfter = sqrt(samples.dropFirst(1024).reduce(0.0) { $0 + Double($1) * Double($1) } / 3072.0)
        let gainDB = 20.0 * log10(rmsAfter / rmsBefore)
        #expect(gainDB > 7.0)

        tapB.unprepare()
    }

    @Test("EqualizerSettings decoding clamps out-of-range gains and interleaved processing works across chunks")
    func equalizerDecodingClampsAndInterleavedChunkingWorks() throws {
        let json = Data(#"{"isEnabled":true,"preset":"custom","bandGainsDB":[99,-50,3]}"#.utf8)
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: json)
        #expect(decoded.bandGainsDB == [12, -12, 3, 0, 0])

        let dsp = EqualizerDSP(
            sampleRate: 44100,
            settings: EqualizerSettings(isEnabled: true, preset: .custom, bandGainsDB: [10, 0, 0, 0, 0]),
            channelCount: 2,
            maxFrames: 256
        )
        let frames = 2048
        var interleaved = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let s = 0.15 * sin(Float(2.0 * Double.pi * 60.0 * Double(f) / 44100.0))
            interleaved[f * 2] = s
            interleaved[f * 2 + 1] = s
        }
        let before = interleaved
        interleaved.withUnsafeMutableBufferPointer { buf in
            dsp.processInterleaved(samples: buf.baseAddress!, frames: frames, channels: 2)
        }
        #expect(interleaved != before)
    }

    @Test("End-of-track sleep timer resets position to 0 so tapping play resumes cleanly")
    @MainActor
    func endOfTrackResetsPositionForCleanResume() {
        let backend = ReviewSleepBackend()
        let service = AudioPlayerService(
            backend: backend,
            originProviderLookup: { _ in nil },
            resolversProvider: { [] },
            localMediaLookup: { track, quality in
                ResolvedMediaSource(url: URL(fileURLWithPath: "/tmp/\(track.id).mp3"), quality: quality, resolverId: "local")
            }
        )
        let t1 = Track(id: "t1", sourceId: "local", sourceKind: .local, title: "S1", artist: "A")
        service.play(tracks: [t1], startIndex: 0)
        backend.onTimeUpdate?(180)
        service.setSleepTimer(.endOfTrack)
        backend.onDidPlayToEnd?()

        #expect(service.status == .paused)
        #expect(service.currentTime == 0)
        #expect(backend.lastSeek == 0)

        let loadsBefore = backend.loadedCount
        service.togglePlayPause()
        #expect(service.status == .playing)
        #expect(backend.loadedCount == loadsBefore + 1)
    }

    @Test("Track.sanitizedForPersistence recursively strips secrets in rawPayload while keeping safe IDs")
    func trackSanitizationStripsRawPayloadSecrets() {
        let dirty = Track(
            id: "100",
            sourceId: "mf",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "Song",
            artist: "Singer",
            artworkURL: URL(string: "https://cdn.example/cover.jpg?vkey=SECRET_VKEY"),
            rawPayload: [
                "songmid": .string("0039MnYb0qxYhV"),
                "hash": .string("ABCDEF123456"),
                "vkey": .string("SECRET_VKEY"),
                "cookie": .string("uin=123; qm_keyst=SECRET"),
                "url": .string("https://cdn.example/a.mp3?token=LEAKED"),
                "nested": .object([
                    "safeId": .string("ok-123"),
                    "secretLink": .string("https://cdn.example/stream?api_key=LEAKED_NESTED")
                ])
            ]
        )

        let clean = dirty.sanitizedForPersistence()
        #expect(clean.artworkURL == nil)
        #expect(clean.rawPayload?["songmid"]?.stringValue == "0039MnYb0qxYhV")
        #expect(clean.rawPayload?["hash"]?.stringValue == "ABCDEF123456")
        #expect(clean.rawPayload?["vkey"] == nil)
        #expect(clean.rawPayload?["cookie"] == nil)
        #expect(clean.rawPayload?["url"] == nil)
        if case .object(let nested) = clean.rawPayload?["nested"] {
            #expect(nested["safeId"]?.stringValue == "ok-123")
            #expect(nested["secretLink"] == nil)
        } else {
            Issue.record("Expected nested object to survive sanitization")
        }
    }

    @Test("Backup deduplicates intra-file entries and PluginManager rejects credentialed URLs")
    @MainActor
    func backupIntraFileDedupAndPluginURLValidation() async throws {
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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m4-rev-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let secrets = InMemorySecretStore()
        let lib = LibraryStore(modelContext: container.mainContext)
        let pm = PluginManager(modelContext: container.mainContext, pluginsDirectory: dir, secretStore: secrets, httpClient: ReviewHTTPStub())
        let rm = RemoteLibraryManager(modelContext: container.mainContext, secretStore: secrets, httpClient: ReviewHTTPStub())

        // Credentialed URL must be rejected
        await #expect(throws: PluginError.self) {
            _ = try await pm.importFromURL(URL(string: "https://user:secret@example.com/plugin.js")!)
        }

        // Duplicate playlists, subscriptions, and remote sources inside one backup file must insert once
        let track = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, title: "A", artist: "B")
        let dupPayload = MusicBackupPayload(
            favorites: [track, track],
            playlists: [
                BackupPlaylist(name: "Mix", tracks: [track]),
                BackupPlaylist(name: "Mix", tracks: [track])
            ],
            pluginSubscriptionURLs: [
                "https://example.com/sub.json",
                "https://example.com/sub.json"
            ],
            pluginSourceURLs: [],
            remoteSources: [
                BackupRemoteSource(name: "NAS", kind: .webdav, baseURLString: "https://nas.example/dav", basePath: "/", username: "u"),
                BackupRemoteSource(name: "NAS", kind: .webdav, baseURLString: "https://nas.example/dav", basePath: "/", username: "u")
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(dupPayload)

        let summary = try LibraryBackupService.importJSON(data, libraryStore: lib, pluginManager: pm, remoteLibraryManager: rm)
        #expect(summary.favoritesAdded == 1)
        #expect(summary.playlistsAdded == 1)
        #expect(summary.subscriptionsAdded == 1)
        #expect(summary.remoteSourcesAdded == 1)
        #expect(lib.playlists.count == 1)
        #expect(pm.subscriptions.count == 1)
        #expect(rm.sources.count == 1)
    }
}
