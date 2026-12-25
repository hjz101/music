@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch Z: Full-Auto Local Library Acoustic Organizer Pipeline")
struct BatchZ_AutoOrganizerPipelineTests {

    // MARK: - Mock Provider & Synthetic Audio Helpers

    private struct MockCatalogProvider: MusicSourceProvider, Sendable {
        let sourceId: String
        let displayName: String
        let capabilities: SourceCapabilities = [.search, .lyric]
        let tracksByKeyword: [String: [Track]]
        let lyricsByTrackId: [String: LyricPayload]
        let artificialDelayNs: UInt64

        init(
            sourceId: String = "mock.wy",
            displayName: String = "MockNetEase",
            tracksByKeyword: [String: [Track]] = [:],
            lyricsByTrackId: [String: LyricPayload] = [:],
            artificialDelayNs: UInt64 = 0
        ) {
            self.sourceId = sourceId
            self.displayName = displayName
            self.tracksByKeyword = tracksByKeyword
            self.lyricsByTrackId = lyricsByTrackId
            self.artificialDelayNs = artificialDelayNs
        }

        func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
            if artificialDelayNs > 0 {
                try await Task.sleep(nanoseconds: artificialDelayNs)
            }
            let lower = query.lowercased()
            for (keyword, tracks) in tracksByKeyword where lower.contains(keyword.lowercased()) {
                return SearchPage(tracks: tracks, isEnd: true)
            }
            return SearchPage(tracks: [], isEnd: true)
        }

        func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
            throw PluginError.unsupportedCapability
        }

        func fetchLyric(track: Track) async throws -> LyricPayload? {
            if artificialDelayNs > 0 {
                try await Task.sleep(nanoseconds: artificialDelayNs)
            }
            return lyricsByTrackId[track.id]
        }
    }

    private func writeTempWAV(
        name: String,
        channels: [[Float]],
        sampleRate: Double
    ) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchz-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)

        let channelCount = AVAudioChannelCount(max(1, channels.count))
        let frameCount = AVAudioFrameCount(channels.first?.count ?? 0)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channelCount),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw NSError(domain: "BatchZTests", code: 1)
        }
        buffer.frameLength = frameCount
        if let floatData = buffer.floatChannelData {
            for c in 0..<Int(channelCount) {
                channels[c].withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress else { return }
                    memcpy(floatData[c], base, Int(frameCount) * MemoryLayout<Float>.size)
                }
            }
        }
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
        return url
    }

    /// Deterministic broadband pseudo-noise at 48 kHz (spectrum extends flat to 24 kHz -> genuine Hi-Res lossless).
    private func makeBroadbandNoise(sampleRate: Double = 48_000, durationSeconds: Double = 1.2, amplitude: Float = 0.25) -> [Float] {
        let count = Int((sampleRate * durationSeconds).rounded())
        var out = [Float](repeating: 0, count: count)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0..<count {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let u = Double((state &* 2_685_821_657_736_338_717) >> 11) / Double(1 << 53)
            out[i] = amplitude * Float((u * 2.0) - 1.0)
        }
        return out
    }

    /// Multi-tone signal strictly below 12 kHz at 44.1 kHz (sharp cliff above 12 kHz -> suspected fake lossless).
    private func makeBandLimitedMultiTone(sampleRate: Double = 44_100, durationSeconds: Double = 1.2) -> [Float] {
        let count = Int((sampleRate * durationSeconds).rounded())
        var out = [Float](repeating: 0, count: count)
        let freqs = [1000.0, 2500.0, 4000.0, 6500.0, 9500.0, 12000.0]
        let amp: Float = 0.12
        for i in 0..<count {
            var sample: Float = 0
            for f in freqs {
                sample += amp * Float(sin(2.0 * Double.pi * f * Double(i) / sampleRate))
            }
            out[i] = sample
        }
        return out
    }

    // MARK: - 1. Filename Noise Cleaning

    @Test("Cleans track numbers, underscores, bitrate/format badges, and site tags into clean queries")
    func filenameNoiseCleaning() {
        let a = LocalLibraryAutoOrganizerPipeline.cleanNoisyFilename("01. Track_Name (320k).flac")
        #expect(a.title == "Track Name")
        #expect(a.artist == nil)
        #expect(a.searchQuery == "Track Name")

        let b = LocalLibraryAutoOrganizerPipeline.cleanNoisyFilename("02 - Jay Chou - Qingtian [FLAC 24bit 96kHz].flac")
        #expect(b.artist == "Jay Chou")
        #expect(b.title == "Qingtian")
        #expect(b.searchQuery == "Qingtian Jay Chou")

        let c = LocalLibraryAutoOrganizerPipeline.cleanNoisyFilename("03_周杰伦_-_夜曲_(320kbps)_[无损]_[www.music.com].mp3")
        #expect(c.artist == "周杰伦")
        #expect(c.title == "夜曲")
        #expect(c.searchQuery == "夜曲 周杰伦")

        let d = LocalLibraryAutoOrganizerPipeline.cleanNoisyFilename("CD1-05. Bohemian_Rhapsody [Hi-Res].wav")
        #expect(d.title == "Bohemian Rhapsody")
        #expect(d.searchQuery == "Bohemian Rhapsody")
    }

    // MARK: - 2. Full Dry-Run Multi-Stage Pipeline

    @Test("Dry-run pipeline executes scraping, lyrics, LUFS, spectrogram, and deduplication without modifying files")
    func dryRunMultiStagePipeline() async throws {
        // 1) Genuine lossless WAV with noisy filename
        let genuineSamples = makeBroadbandNoise(sampleRate: 48_000, durationSeconds: 1.2, amplitude: 0.22)
        let genuineWAV = try writeTempWAV(
            name: "01. Nocturne_Track (FLAC 24bit).wav",
            channels: [genuineSamples, genuineSamples],
            sampleRate: 48_000
        )
        defer { try? FileManager.default.removeItem(at: genuineWAV.deletingLastPathComponent()) }

        // 2) Suspected fake lossless WAV (band-limited <12 kHz in 44.1 kHz lossless container)
        let fakeSamples = makeBandLimitedMultiTone(sampleRate: 44_100, durationSeconds: 1.2)
        let fakeWAV = try writeTempWAV(
            name: "02. Fake_Lossless_Demo (無損).wav",
            channels: [fakeSamples, fakeSamples],
            sampleRate: 44_100
        )
        defer { try? FileManager.default.removeItem(at: fakeWAV.deletingLastPathComponent()) }

        // 3) Synthetic lower-bitrate duplicate MP3 of Track 1 (to verify duplicate detection + lossy verdict + zero file mutation)
        let dupDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchz-dup-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dupDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dupDir) }
        let dupMP3 = dupDir.appendingPathComponent("Nocturne Track (128k).mp3")
        let originalMP3Bytes = Data([0xFF, 0xFB, 0x90, 0x64, 0x11, 0x22, 0x33, 0x44, 0x55])
        try originalMP3Bytes.write(to: dupMP3)

        let genuineOriginalBytes = try Data(contentsOf: genuineWAV)

        let track1 = Track(
            id: "local-1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "01. Nocturne_Track (FLAC 24bit)",
            artist: "未知歌手",
            album: nil,
            duration: 210,
            rawPayload: ["fileName": .string(genuineWAV.lastPathComponent)]
        )
        let track2 = Track(
            id: "local-2",
            sourceId: "local.single",
            sourceKind: .local,
            title: "02. Fake_Lossless_Demo",
            artist: "Demo Artist",
            album: "Acoustic Album",
            duration: 185,
            rawPayload: ["fileName": .string(fakeWAV.lastPathComponent)]
        )
        let track3Dup = Track(
            id: "local-3",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Nocturne Track (128k)",
            artist: "Chopin Studio",
            album: "Acoustic Album",
            duration: 211,
            rawPayload: [
                "fileName": .string(dupMP3.lastPathComponent),
                "bitrateKbps": .number(128)
            ]
        )

        let remoteMatch = Track(
            id: "remote-101",
            sourceId: "mock.wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: "Nocturne Track",
            artist: "Chopin Studio",
            album: "Acoustic Album",
            artworkURL: URL(string: "https://example.com/cover.jpg"),
            duration: 210
        )
        let mockProvider = MockCatalogProvider(
            tracksByKeyword: ["nocturne": [remoteMatch]],
            lyricsByTrackId: [
                "remote-101": LyricPayload(rawLyric: "[00:01.00]First line\n[00:05.00]Second line\n[00:10.00]Third line")
            ]
        )

        // Isolated caches so test leaves zero global state behind
        let suiteName = "test.batchz.lufs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let lufsAnalyzer = LoudnessAnalyzer(cache: LoudnessGainCache(defaults: defaults))

        let lyricDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchz-lrc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: lyricDir) }
        let lyricCache = LyricCacheStore(directory: lyricDir)

        let pipeline = LocalLibraryAutoOrganizerPipeline(
            loudnessAnalyzer: lufsAnalyzer,
            lyricCacheStore: lyricCache,
            amllProvider: nil,
            lrclibProvider: nil,
            fallbackToOfficialScraperWhenProvidersEmpty: false
        )

        final class ProgressRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var snapshots: [LocalPipelineProgress] = []
            func append(_ s: LocalPipelineProgress) { lock.withLock { snapshots.append(s) } }
            func all() -> [LocalPipelineProgress] { lock.withLock { snapshots } }
        }
        let progressRecorder = ProgressRecorder()

        let summary = await pipeline.run(
            items: [
                PipelineTrackInput(track: track1, fileURL: genuineWAV),
                PipelineTrackInput(track: track2, fileURL: fakeWAV),
                PipelineTrackInput(track: track3Dup, fileURL: dupMP3)
            ],
            providers: [mockProvider],
            options: .dryRunPreview,
            onProgress: { progressRecorder.append($0) }
        )

        #expect(summary.isDryRun == true)
        #expect(summary.wasCancelled == false)
        #expect(summary.reports.count == 3)
        #expect(summary.scrapedCount >= 1)
        #expect(summary.lyricsFetchedCount >= 1)
        #expect(summary.lufsScannedCount == 2)
        #expect(summary.lufsAlbumCount >= 1)
        #expect(summary.genuineLosslessCount == 1)
        #expect(summary.fakeLosslessSuspectCount == 1)
        #expect(summary.duplicateGroupCount == 1)
        #expect(summary.duplicateRemovableCount == 1)
        #expect(summary.tagsWrittenCount == 0)
        #expect(summary.organizedFolderCount == 0)

        let report1 = try #require(summary.reports.first(where: { $0.track.id == "local-1" }))
        #expect(report1.scrapedMetadata?.matchedTitle == "Nocturne Track")
        #expect(report1.scrapedMetadata?.matchedArtist == "Chopin Studio")
        #expect(report1.fetchedLyricLineCount == 3)
        #expect(report1.integratedLUFS != nil)
        #expect(report1.albumGainDB != nil)
        #expect(report1.losslessVerdict == .genuine)
        #expect(report1.isDuplicateCandidate == false)

        let report2 = try #require(summary.reports.first(where: { $0.track.id == "local-2" }))
        #expect(report2.losslessVerdict == .suspectedFake)
        #expect(report2.integratedLUFS != nil)

        let report3 = try #require(summary.reports.first(where: { $0.track.id == "local-3" }))
        #expect(report3.losslessVerdict == .lossy)
        #expect(report3.isDuplicateCandidate == true)
        #expect(report3.duplicateKeepTitle == "Nocturne Track")

        // Verify dry-run strictly did NOT mutate any source files on disk
        #expect(try Data(contentsOf: genuineWAV) == genuineOriginalBytes)
        #expect(try Data(contentsOf: dupMP3) == originalMP3Bytes)
        #expect(!progressRecorder.all().isEmpty)
    }

    // MARK: - 3. Opt-In Atomic Tag Writeback on Synthetic FLAC

    @Test("Opt-in writeAudioTags atomically updates FLAC Vorbis comments without corrupting audio frames")
    func optInFLACWriteback() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchz-flac-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacURL = dir.appendingPathComponent("01. Qingtian_Demo (FLAC).flac")
        var flac = Data([0x66, 0x4C, 0x61, 0x43])
        flac.append(contentsOf: [0x80, 0x00, 0x00, 0x22]) // last=1, STREAMINFO, len=34
        flac.append(Data(repeating: 0xAA, count: 34))
        let audioTail = Data([0xFF, 0xF8, 0x69, 0x02, 0xCA, 0xFE, 0xBA, 0xBE])
        flac.append(audioTail)
        try flac.write(to: flacURL)

        let localTrack = Track(
            id: "flac-1",
            sourceId: "local.single",
            sourceKind: .local,
            title: "01. Qingtian_Demo (FLAC)",
            artist: "未知歌手",
            duration: 269
        )
        let remoteTrack = Track(
            id: "wy-777",
            sourceId: "mock.wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: "Qingtian Demo",
            artist: "Jay Chou",
            album: "Ye Hui Mei",
            duration: 269
        )
        let provider = MockCatalogProvider(
            tracksByKeyword: ["qingtian": [remoteTrack]],
            lyricsByTrackId: ["wy-777": LyricPayload(rawLyric: "[00:01.00]故事的小黄花")]
        )

        let pipeline = LocalLibraryAutoOrganizerPipeline(
            amllProvider: nil,
            lrclibProvider: nil,
            fallbackToOfficialScraperWhenProvidersEmpty: false
        )

        let options = LocalPipelineOptions(
            scrapeMetadata: true,
            fetchLyrics: true,
            scanLoudness: false,
            verifyLosslessSpectrum: false,
            detectDuplicates: false,
            writeAudioTags: true,
            organizeSandboxFolders: true
        )

        let summary = await pipeline.run(
            items: [PipelineTrackInput(track: localTrack, fileURL: flacURL)],
            providers: [provider],
            options: options,
            organizeSandboxHandler: { 1 }
        )

        #expect(summary.isDryRun == false)
        #expect(summary.tagsWrittenCount == 1)
        #expect(summary.organizedFolderCount == 1)
        #expect(summary.reports.first?.tagWriteSucceeded == true)

        let updatedBytes = try Data(contentsOf: flacURL)
        #expect(updatedBytes.prefix(4) == Data([0x66, 0x4C, 0x61, 0x43]))
        #expect(updatedBytes.suffix(audioTail.count) == audioTail)
        let decoded = String(decoding: updatedBytes, as: UTF8.self)
        #expect(decoded.contains("TITLE=Qingtian Demo"))
        #expect(decoded.contains("ARTIST=Jay Chou"))
        #expect(decoded.contains("LYRICS=[00:01.00]故事的小黄花"))
    }

    // MARK: - 4. Cooperative Cancellation

    @Test("Pipeline respects Task cancellation cleanly at track boundaries without writing files")
    func cooperativeCancellation() async throws {
        let tracks = (1...12).map { idx in
            Track(
                id: "cancel-\(idx)",
                sourceId: "local.single",
                sourceKind: .local,
                title: "0\(idx). Slow_Song_\(idx) (320k)",
                artist: "未知歌手",
                duration: 200
            )
        }
        let slowProvider = MockCatalogProvider(
            tracksByKeyword: [
                "slow": [
                    Track(
                        id: "r-slow",
                        sourceId: "mock.wy",
                        sourceKind: .plugin,
                        title: "Slow Song",
                        artist: "Artist",
                        duration: 200
                    )
                ]
            ],
            artificialDelayNs: 120_000_000 // 120 ms per query
        )

        let pipeline = LocalLibraryAutoOrganizerPipeline(
            amllProvider: nil,
            lrclibProvider: nil,
            fallbackToOfficialScraperWhenProvidersEmpty: false
        )

        let inputs = tracks.map { PipelineTrackInput(track: $0) }
        let task = Task {
            await pipeline.run(
                items: inputs,
                providers: [slowProvider],
                options: LocalPipelineOptions(
                    scrapeMetadata: true,
                    fetchLyrics: true,
                    scanLoudness: false,
                    verifyLosslessSpectrum: false,
                    detectDuplicates: true,
                    writeAudioTags: true,
                    organizeSandboxFolders: false
                )
            )
        }

        try await Task.sleep(nanoseconds: 180_000_000)
        task.cancel()
        let summary = await task.value

        #expect(summary.wasCancelled == true)
        #expect(summary.scrapedCount < tracks.count)
        #expect(summary.tagsWrittenCount == 0)
    }
}
