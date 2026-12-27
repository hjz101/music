import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch AD: 4-Track AI Stems Separation & Studio Mixer")
struct BatchAD_StemsMixerTests {
    // MARK: - Studio Console Solo / Mute Math & Presets

    @Test("StemsMixerState enforces true studio console Solo/Mute math and gain clamping")
    func mixerStateSoloMuteAndClamping() {
        var mixer = StemsMixerState.original
        for kind in StemTrackKind.allCases {
            #expect(mixer.effectiveGain(for: kind) == 1.0)
        }

        // Gain clamping [0, 1.5]
        mixer.setGain(2.4, for: .vocals)
        mixer.setGain(-0.5, for: .drums)
        #expect(mixer.effectiveGain(for: .vocals) == 1.5)
        #expect(mixer.effectiveGain(for: .drums) == 0.0)

        // Mute silences only the muted channel
        mixer = .original
        mixer.toggleMute(for: .vocals)
        #expect(mixer.effectiveGain(for: .vocals) == 0.0)
        #expect(mixer.effectiveGain(for: .drums) == 1.0)
        #expect(mixer.effectiveGain(for: .bass) == 1.0)
        #expect(mixer.effectiveGain(for: .other) == 1.0)

        // Solo silences all non-soloed channels
        mixer = .original
        mixer.setGain(1.2, for: .bass)
        mixer.toggleSolo(for: .bass)
        #expect(mixer.hasAnySolo)
        #expect(mixer.effectiveGain(for: .bass) == 1.2)
        #expect(mixer.effectiveGain(for: .vocals) == 0.0)
        #expect(mixer.effectiveGain(for: .drums) == 0.0)
        #expect(mixer.effectiveGain(for: .other) == 0.0)

        // Multiple Solos pass all soloed channels simultaneously
        mixer.toggleSolo(for: .drums)
        #expect(mixer.effectiveGain(for: .bass) == 1.2)
        #expect(mixer.effectiveGain(for: .drums) == 1.0)
        #expect(mixer.effectiveGain(for: .vocals) == 0.0)
        #expect(mixer.effectiveGain(for: .other) == 0.0)

        // Mute overrides Solo on the same channel
        mixer.toggleMute(for: .bass)
        #expect(mixer.effectiveGain(for: .bass) == 0.0)
        #expect(mixer.effectiveGain(for: .drums) == 1.0)
    }

    @Test("Built-in mixer presets match expected studio routings")
    func builtInMixerPresets() {
        #expect(StemsMixerState.original.matchingPreset == .original)

        let karaoke = StemsMixerState.karaokeBacking
        #expect(karaoke.effectiveGain(for: .vocals) == 0.0)
        #expect(karaoke.effectiveGain(for: .drums) > 0.9)
        #expect(karaoke.effectiveGain(for: .bass) > 0.9)
        #expect(karaoke.effectiveGain(for: .other) > 0.9)

        let acapella = StemsMixerState.acapellaVocals
        #expect(acapella.effectiveGain(for: .vocals) > 1.0)
        #expect(acapella.effectiveGain(for: .drums) == 0.0)
        #expect(acapella.effectiveGain(for: .bass) == 0.0)
        #expect(acapella.effectiveGain(for: .other) == 0.0)

        let drums = StemsMixerState.drumsPractice
        #expect(drums.effectiveGain(for: .drums) > 1.0)
        #expect(drums.effectiveGain(for: .vocals) == 0.0)
        #expect(drums.effectiveGain(for: .bass) == 0.0)
        #expect(drums.effectiveGain(for: .other) == 0.0)

        let bass = StemsMixerState.bassTranscription
        #expect(bass.effectiveGain(for: .bass) > 1.0)
        #expect(bass.effectiveGain(for: .vocals) == 0.0)
        #expect(bass.effectiveGain(for: .drums) == 0.0)
        #expect(bass.effectiveGain(for: .other) == 0.0)
    }

    // MARK: - InstantDSPStemsSeparator Acoustic & Reconstruction Tests

    @Test("InstantDSPStemsSeparator separates synthetic stereo WAV into 4 valid CAF stems with clean sum reconstruction")
    func instantDSPStemsSeparationAndReconstruction() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("stems-dsp-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sampleRate: Double = 44_100
        let frameCount = Int(sampleRate * 1.2) // 1.2 seconds
        let sourceURL = tempRoot.appendingPathComponent("synthetic_mix.wav")

        // Generate synthetic stereo mix:
        // - 80 Hz stereo bass (L & R)
        // - 1000 Hz center-panned vocal (L == R)
        // - 3000 Hz hard-panned left instrument (L only)
        var origL = [Float](repeating: 0, count: frameCount)
        var origR = [Float](repeating: 0, count: frameCount)
        let twoPi = 2.0 * Double.pi
        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            let bass = Float(0.30 * sin(twoPi * 80.0 * t))
            let vocal = Float(0.28 * sin(twoPi * 1000.0 * t))
            let hardPannedInst = Float(0.26 * sin(twoPi * 3000.0 * t))
            origL[i] = bass + vocal + hardPannedInst
            origR[i] = bass + vocal
        }

        try writeStereoWAV(url: sourceURL, sampleRate: sampleRate, left: origL, right: origR)

        let cacheDir = tempRoot.appendingPathComponent("cache", isDirectory: true)
        let separator = InstantDSPStemsSeparator(cacheRoot: cacheDir)
        let bundle = try await separator.separate(
            sourceURL: sourceURL,
            trackKey: "synthetic-track-1"
        )

        #expect(bundle.backendMode == .instantOnDeviceDSP)
        #expect(bundle.isCompleteOnDisk)
        #expect(abs(bundle.durationSeconds - 1.2) < 0.02)

        // Read all 4 generated .caf stems back from disk
        var stemsPCM: [StemTrackKind: (l: [Float], r: [Float])] = [:]
        for kind in StemTrackKind.allCases {
            let url = try #require(bundle.stemFileURLs[kind])
            #expect(url.pathExtension == "caf")
            #expect(FileManager.default.fileExists(atPath: url.path))
            let pcm = try readStereoPCM(url: url)
            #expect(pcm.l.count == frameCount)
            #expect(pcm.r.count == frameCount)
            stemsPCM[kind] = pcm
        }

        // Skip initial 0.2s filter settling window when measuring tonal dominance
        let startIdx = Int(sampleRate * 0.2)

        // 1. Bass stem must strongly dominate at 80 Hz
        let bass80 = goertzelMagnitude(stemsPCM[.bass]!.l, start: startIdx, freqHz: 80, sampleRate: sampleRate)
        let vocal80 = goertzelMagnitude(stemsPCM[.vocals]!.l, start: startIdx, freqHz: 80, sampleRate: sampleRate)
        let drum80 = goertzelMagnitude(stemsPCM[.drums]!.l, start: startIdx, freqHz: 80, sampleRate: sampleRate)
        let other80 = goertzelMagnitude(stemsPCM[.other]!.l, start: startIdx, freqHz: 80, sampleRate: sampleRate)
        #expect(bass80 > vocal80 * 5.0)
        #expect(bass80 > drum80 * 5.0)
        #expect(bass80 > other80 * 5.0)

        // 2. Vocals stem captures the 1 kHz center vocal clearly (and much more strongly than bass)
        let vocal1k = goertzelMagnitude(stemsPCM[.vocals]!.l, start: startIdx, freqHz: 1000, sampleRate: sampleRate)
        let bass1k = goertzelMagnitude(stemsPCM[.bass]!.l, start: startIdx, freqHz: 1000, sampleRate: sampleRate)
        #expect(vocal1k > 0.12)
        #expect(vocal1k > bass1k * 5.0)

        // 3. Hard-panned 3 kHz instrument belongs predominantly in `other` (left channel)
        let other3kL = goertzelMagnitude(stemsPCM[.other]!.l, start: startIdx, freqHz: 3000, sampleRate: sampleRate)
        let vocal3kL = goertzelMagnitude(stemsPCM[.vocals]!.l, start: startIdx, freqHz: 3000, sampleRate: sampleRate)
        #expect(other3kL > vocal3kL * 1.5)

        // 4. Summing all 4 stems at 1.0x closely reconstructs the original stereo waveform
        var sqErr: Double = 0
        for i in 0..<frameCount {
            let sumL = stemsPCM[.bass]!.l[i] + stemsPCM[.vocals]!.l[i] + stemsPCM[.drums]!.l[i] + stemsPCM[.other]!.l[i]
            let sumR = stemsPCM[.bass]!.r[i] + stemsPCM[.vocals]!.r[i] + stemsPCM[.drums]!.r[i] + stemsPCM[.other]!.r[i]
            let dL = Double(sumL - origL[i])
            let dR = Double(sumR - origR[i])
            sqErr += dL * dL + dR * dR
        }
        let rmsErr = sqrt(sqErr / Double(frameCount * 2))
        #expect(rmsErr < 1e-4)

        // 5. Subsequent lookup hits on-disk cache
        let cached = separator.cachedBundle(for: "synthetic-track-1", sourceURL: sourceURL)
        #expect(cached == bundle)
    }

    @Test("Replacing audio in place invalidates the four-track mix")
    func cacheTracksSourceRevision() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture.wav")
        let separator = InstantDSPStemsSeparator(cacheRoot: root.appendingPathComponent("cache"))
        for frames in [4_410, 8_820] {
            let samples = [Float](repeating: 0, count: frames)
            try writeStereoWAV(url: source, sampleRate: 44_100, left: samples, right: samples)
            let bundle = try await separator.separate(sourceURL: source, trackKey: "same")
            #expect(abs(bundle.durationSeconds - Double(frames) / 44_100) < 0.001)
        }
    }

    @Test("Cancelling while separating preserves the old result and never publishes the new job")
    func cancelledDSPDoesNotPublish() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture.wav")
        let cache = root.appendingPathComponent("cache")
        let separator = InstantDSPStemsSeparator(cacheRoot: cache)
        let samples = [Float](repeating: 0, count: 44_100)
        try writeStereoWAV(url: source, sampleRate: 44_100, left: samples, right: samples)
        let old = try await separator.separate(sourceURL: source, trackKey: "existing")
        let oldFile = try #require(old.stemFileURLs[.vocals])
        let revision = audioFileRevision(oldFile)
        for key in ["existing", "new"] {
            let (stream, signal) = AsyncStream<Void>.makeStream()
            let job = Task {
                try await separator.separate(sourceURL: source, trackKey: key, forceRecompute: true) { _ in
                    signal.yield(())
                }
            }
            for await _ in stream { job.cancel(); signal.finish(); break }
            await #expect(throws: CancellationError.self) { _ = try await job.value }
            #expect(audioFileRevision(oldFile) == revision)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).count == 1)
    }

    // MARK: - SelfHostedDemucsClient Mock HTTP Flow

    private final class MockDemucsHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        struct RecordedRequest: Sendable {
            let method: String
            let url: URL
            let headers: [String: String]
            let body: Data?
        }

        private let lock = NSLock()
        private var _requests: [RecordedRequest] = []
        let requiredToken: String?
        let model: String
        let stemPayloadBytes: [String: Data]

        var requests: [RecordedRequest] {
            lock.withLock { _requests }
        }

        init(requiredToken: String?, stemPayloadBytes: [String: Data], model: String = "htdemucs") {
            self.model = model
            self.requiredToken = requiredToken
            self.stemPayloadBytes = stemPayloadBytes
        }

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            lock.withLock {
                _requests.append(RecordedRequest(
                    method: request.method,
                    url: request.url,
                    headers: request.headers,
                    body: request.body
                ))
            }

            if let requiredToken {
                if request.headers["Authorization"] != "Bearer \(requiredToken)" {
                    return HTTPBridgeResponse(statusCode: 401, body: #"{"detail":"Unauthorized"}"#)
                }
            }

            let path = request.url.path
            if request.method == "GET" && path == "/v1/health" {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    body: #"{"status":"ok","model":"\#(model)","auth_required":true}"#
                )
            }

            if request.method == "POST" && path == "/v1/separate" {
                let json = """
                {
                  "job_id": "abc123",
                  "model": "\(model)",
                  "duration": 3.5,
                  "stems": {
                    "vocals": "/v1/stems/abc123/vocals.wav",
                    "drums": "/v1/stems/abc123/drums.wav",
                    "bass": "/v1/stems/abc123/bass.wav",
                    "other": "/v1/stems/abc123/other.wav"
                  }
                }
                """
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    body: json
                )
            }

            if request.method == "GET", path.hasPrefix("/v1/stems/abc123/") {
                let fileName = (path as NSString).lastPathComponent
                let stemKey = (fileName as NSString).deletingPathExtension
                if let bytes = stemPayloadBytes[stemKey] {
                    return HTTPBridgeResponse(
                        statusCode: 200,
                        headers: ["Content-Type": "audio/wav"],
                        bodyData: bytes
                    )
                }
            }

            return HTTPBridgeResponse(statusCode: 404, body: #"{"detail":"Not Found"}"#)
        }
    }

    @Test("SelfHostedDemucsClient uploads multipart audio, authenticates Bearer token, and downloads 4 stems")
    func selfHostedDemucsUploadAndDownloadFlow() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("stems-demucs-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceURL = tempRoot.appendingPathComponent("song.wav")
        try Data("FAKE_WAV_SOURCE_AUDIO".utf8).write(to: sourceURL)

        let sample = tempRoot.appendingPathComponent("output.wav")
        let silence = [Float](repeating: 0, count: 28_000)
        try writeStereoWAV(url: sample, sampleRate: 8_000, left: silence, right: silence)
        let bytes = try Data(contentsOf: sample)
        let mockPayloads = Dictionary(uniqueKeysWithValues: StemTrackKind.allCases.map { ($0.rawValue, bytes) })

        let http = MockDemucsHTTPClient(requiredToken: "secret-demucs-42", stemPayloadBytes: mockPayloads)
        let client = SelfHostedDemucsClient(httpClient: http, cacheRoot: tempRoot.appendingPathComponent("cache"))
        let serverURL = try SelfHostedDemucsClient.normalizedBaseURL(from: "http://192.168.1.88:8765/")

        // Health check succeeds with valid token
        let health = try await client.checkHealth(serverURL: serverURL, bearerToken: "secret-demucs-42")
        #expect(health.status == "ok")
        #expect(health.model == "htdemucs")

        // Unauthorized call fails with HTTP 401
        await #expect(throws: StemsSeparationError.self) {
            _ = try await client.separate(
                sourceURL: sourceURL,
                trackKey: "demucs-track-unauth",
                serverURL: serverURL,
                bearerToken: "wrong-token"
            )
        }

        // Authorized separation uploads multipart body and downloads all 4 stems
        let bundle = try await client.separate(
            sourceURL: sourceURL,
            trackKey: "demucs-track-1",
            serverURL: serverURL,
            bearerToken: "secret-demucs-42"
        )

        #expect(bundle.backendMode == .selfHostedDemucs)
        #expect(bundle.durationSeconds == 3.5)
        #expect(bundle.isCompleteOnDisk)

        for kind in StemTrackKind.allCases {
            let stemURL = try #require(bundle.stemFileURLs[kind])
            let diskData = try Data(contentsOf: stemURL)
            #expect(diskData == mockPayloads[kind.rawValue])
        }

        let previousCount = http.requests.count
        _ = try await client.separate(sourceURL: sourceURL, trackKey: "demucs-track-1",
                                      serverURL: serverURL, bearerToken: "secret-demucs-42")
        #expect(http.requests.count == previousCount + 1)
        #expect(http.requests.last?.url.path == "/v1/health")
        _ = try await client.separate(sourceURL: sourceURL, trackKey: "demucs-track-1",
                                      serverURL: URL(string: "http://another.local")!, bearerToken: "secret-demucs-42")
        #expect(http.requests.count == previousCount + 6)

        // Verify multipart upload request contained boundary + filename + Bearer auth
        let uploadReq = try #require(http.requests.last(where: { $0.method == "POST" && $0.url.path == "/v1/separate" }))
        #expect(uploadReq.headers["Authorization"] == "Bearer secret-demucs-42")
        #expect(uploadReq.headers["Content-Type"]?.hasPrefix("multipart/form-data; boundary=") == true)
        let bodyString = String(data: try #require(uploadReq.body), encoding: .utf8) ?? ""
        #expect(bodyString.contains("filename=\"song.wav\""))
        #expect(bodyString.contains("FAKE_WAV_SOURCE_AUDIO"))
    }

    @Test("Demucs validates the model, playable downloads and cancellation before replacing a mix")
    @MainActor func demucsDoesNotPublishIncompleteOrObsoleteStems() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("fixture.wav")
        let samples = [Float](repeating: 0, count: 28_000)
        try writeStereoWAV(url: file, sampleRate: 8_000, left: samples, right: samples)
        let bytes = try Data(contentsOf: file)
        let stems = Dictionary(uniqueKeysWithValues: StemTrackKind.allCases.map { ($0.rawValue, bytes) })
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StemsConfigurationStore(defaults: defaults, secretStore: InMemorySecretStore(),
                                            cacheDirectory: root.appendingPathComponent("cache"))
        store.backendMode = .selfHostedDemucs
        store.demucsServerURL = "http://localhost:8765"
        let original = MockDemucsHTTPClient(requiredToken: nil, stemPayloadBytes: stems)
        let bundle = try await store.separate(sourceURL: file, trackKey: "test", httpClient: original)
        #expect(store.cachedBundle(for: "test", sourceURL: file) == bundle)
        store.demucsModel = "updated"
        #expect(store.cachedBundle(for: "test", sourceURL: file) == nil)
        let updated = MockDemucsHTTPClient(requiredToken: nil, stemPayloadBytes: stems, model: "updated")
        let replacement = try await store.separate(sourceURL: file, trackKey: "test", httpClient: updated)
        #expect(replacement.serverModel == "updated")
        #expect(updated.requests.contains { $0.method == "POST" })
        let oldFile = try #require(replacement.stemFileURLs[.vocals])
        let revision = audioFileRevision(oldFile)
        let cancelled = Task {
            try await store.separate(sourceURL: file, trackKey: "test", forceRecompute: true, httpClient: updated) { progress in
                if progress >= 0.94 && progress < 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await cancelled.value }
        #expect(revision == audioFileRevision(oldFile))
        var broken = stems
        broken["bass"] = Data("damaged".utf8)
        let invalid = MockDemucsHTTPClient(requiredToken: nil, stemPayloadBytes: broken)
        await #expect(throws: StemsSeparationError.self) {
            _ = try await store.separate(sourceURL: file, trackKey: "test", forceRecompute: true, httpClient: invalid)
        }
        #expect(revision == audioFileRevision(oldFile))
        #expect(store.cachedBundle(for: "test", sourceURL: file) == replacement)
        try Data("changed".utf8).write(to: file)
        #expect(store.cachedBundle(for: "test", sourceURL: file) == nil)
    }

    // MARK: - CoreML Slot Store & Configuration Store Persistence

    @Test("StemsCoreMLModelStore and StemsConfigurationStore persist config, tokens, and model slots")
    @MainActor
    func configurationAndCoreMLModelSlotStore() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("stems-config-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suite = "test.stems.config.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let secretStore = InMemorySecretStore()
        let modelsDir = tempRoot.appendingPathComponent("StemsModels", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("StemsCache", isDirectory: true)
        let coreMLStore = StemsCoreMLModelStore(modelsDirectory: modelsDir)

        // Create a mock .mlmodelc bundle on disk
        let sampleModelDir = tempRoot.appendingPathComponent("htdemucs_v4.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: sampleModelDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 2048).write(to: sampleModelDir.appendingPathComponent("weights.bin"))

        defaults.set("coreMLCustomModel", forKey: "stems.config.backendMode")
        let store = StemsConfigurationStore(
            defaults: defaults,
            secretStore: secretStore,
            cacheDirectory: cacheDir,
            coreMLStore: coreMLStore
        )

        #expect(store.backendMode == .instantOnDeviceDSP)
        #expect(defaults.string(forKey: "stems.config.backendMode") == StemsBackendMode.instantOnDeviceDSP.rawValue)
        #expect(StemsBackendMode.allCases.count == 2)
        store.backendMode = .selfHostedDemucs
        store.demucsServerURL = "http://10.0.0.5:8765"
        store.saveDemucsBearerToken("my-token-999")

        let imported = try store.importCoreMLModel(from: sampleModelDir)
        #expect(imported.name == "htdemucs_v4.mlmodelc")
        #expect(imported.sizeBytes == 2048)
        #expect(store.importedCoreMLModelName == "htdemucs_v4.mlmodelc")

        // Reload from persisted defaults & secretStore
        let reloaded = StemsConfigurationStore(
            defaults: defaults,
            secretStore: secretStore,
            cacheDirectory: cacheDir,
            coreMLStore: coreMLStore
        )
        #expect(reloaded.backendMode == .selfHostedDemucs)
        #expect(reloaded.demucsServerURL == "http://10.0.0.5:8765")
        #expect(reloaded.loadDemucsBearerToken() == "my-token-999")
        #expect(reloaded.importedCoreMLModelName == "htdemucs_v4.mlmodelc")
        #expect(reloaded.installedCoreMLModels.count == 1)

        try reloaded.removeCoreMLModel(named: "htdemucs_v4.mlmodelc")
        #expect(reloaded.installedCoreMLModels.isEmpty)
        #expect(reloaded.importedCoreMLModelName == nil)
    }

    // MARK: - Audio Test Helpers

    private func writeStereoWAV(url: URL, sampleRate: Double, left: [Float], right: [Float]) throws {
        let format = try #require(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ))
        var wavSettings = format.settings
        wavSettings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(
            forWriting: url,
            settings: wavSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)))
        buffer.frameLength = AVAudioFrameCount(left.count)
        let ch = try #require(buffer.floatChannelData)
        for i in 0..<left.count {
            ch[0][i] = left[i]
            ch[1][i] = right[i]
        }
        try file.write(from: buffer)
    }

    private func readStereoPCM(url: URL) throws -> (l: [Float], r: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let count = Int(file.length)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)))
        try file.read(into: buffer)
        let n = Int(buffer.frameLength)
        let ch = try #require(buffer.floatChannelData)
        var l = [Float](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: n)
        for i in 0..<n {
            l[i] = ch[0][i]
            r[i] = file.processingFormat.channelCount >= 2 ? ch[1][i] : ch[0][i]
        }
        return (l, r)
    }

    /// Computes normalized single-frequency amplitude via Goertzel DFT over `[start..<samples.count]`.
    private func goertzelMagnitude(_ samples: [Float], start: Int, freqHz: Double, sampleRate: Double) -> Double {
        let n = samples.count - start
        guard n > 0 else { return 0 }
        let omega = 2.0 * Double.pi * freqHz / sampleRate
        let coeff = 2.0 * cos(omega)
        var sPrev: Double = 0
        var sPrev2: Double = 0
        for i in start..<samples.count {
            let s = Double(samples[i]) + coeff * sPrev - sPrev2
            sPrev2 = sPrev
            sPrev = s
        }
        let real = sPrev - sPrev2 * cos(omega)
        let imag = sPrev2 * sin(omega)
        return 2.0 * sqrt(real * real + imag * imag) / Double(n)
    }
}
