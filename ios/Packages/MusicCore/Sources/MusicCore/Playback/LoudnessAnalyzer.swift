import Accelerate
import CryptoKit
@preconcurrency import AVFoundation
import Foundation

/// IDs can be reused across sources and a file can be replaced in place.
/// Avoid storing absolute local paths in the persistent analysis metadata.
func audioFileRevision(_ fileURL: URL) -> String? {
    let url = fileURL.standardizedFileURL
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          let modified = attrs[.modificationDate] as? Date else { return nil }
    let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    let revision = "\(url.path)|\(inode)|\(size)|\(modified.timeIntervalSince1970.bitPattern)"
    return Data(SHA256.hash(data: Data(revision.utf8))).base64EncodedString()
}

/// User-facing loudness normalization preferences (target LUFS, track/album mode, peak clipping guard).
public struct LoudnessSettings: Codable, Equatable, Sendable {
    public static let defaultTargetLUFS: Double = -14.0
    public static let minTargetLUFS: Double = -24.0
    public static let maxTargetLUFS: Double = -6.0
    public static let supportedTargetPresets: [Double] = [-23.0, -18.0, -16.0, -14.0, -12.0, -11.0]

    public var mode: ReplayGainMode
    public var targetLUFS: Double
    public var preventClipping: Bool
    public var preampWithoutReplayGainDB: Double

    public init(
        mode: ReplayGainMode = .track,
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        preventClipping: Bool = true,
        preampWithoutReplayGainDB: Double = 0.0
    ) {
        self.mode = mode
        self.targetLUFS = Self.normalizedTargetLUFS(targetLUFS)
        self.preventClipping = preventClipping
        self.preampWithoutReplayGainDB = Self.normalizedPreamp(preampWithoutReplayGainDB)
    }

    public static func normalizedTargetLUFS(_ value: Double) -> Double {
        guard value.isFinite else { return defaultTargetLUFS }
        return min(maxTargetLUFS, max(minTargetLUFS, value))
    }

    public static func normalizedPreamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(6.0, max(-6.0, value))
    }
}

/// Measured integrated loudness (ITU-R BS.1770-4 K-weighted LUFS), RMS, and peak for an audio file or album.
public struct LoudnessMeasurement: Codable, Equatable, Sendable {
    public let integratedLUFS: Double
    public let rmsDBFS: Double
    public let truePeakLinear: Double
    public let truePeakDBTP: Double
    public let durationSeconds: TimeInterval
    public let analyzedAt: Date
    fileprivate var fileRevision: String?

    public init(
        integratedLUFS: Double,
        rmsDBFS: Double,
        truePeakLinear: Double,
        durationSeconds: TimeInterval,
        analyzedAt: Date = Date()
    ) {
        self.integratedLUFS = integratedLUFS.isFinite ? integratedLUFS : -70.0
        self.rmsDBFS = rmsDBFS.isFinite ? rmsDBFS : -96.0
        let safePeak = (truePeakLinear.isFinite && truePeakLinear > 0) ? truePeakLinear : 0.0
        self.truePeakLinear = safePeak
        self.truePeakDBTP = safePeak > 1e-9 ? 20.0 * log10(safePeak) : -120.0
        self.durationSeconds = max(0, durationSeconds.isFinite ? durationSeconds : 0)
        self.analyzedAt = analyzedAt
    }

    /// Computes playback gain in dB needed to align this track to `targetLUFS` (e.g. -14 LUFS),
    /// optionally capped to keep peak sample amplitude <= 0 dBFS.
    public func gainDB(
        forTargetLUFS targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        preventClipping: Bool = true
    ) -> Double {
        guard integratedLUFS > -69.5 else { return 0 }
        let safeTarget = LoudnessSettings.normalizedTargetLUFS(targetLUFS)
        var gain = safeTarget - integratedLUFS
        if preventClipping && truePeakLinear > 0 {
            let maxSafeGain = -20.0 * log10(truePeakLinear)
            if maxSafeGain.isFinite {
                gain = min(gain, maxSafeGain)
            }
        }
        return max(-12.0, min(12.0, gain.isFinite ? gain : 0))
    }

    /// Converts this measurement into a `ReplayGainInfo` aligned to `targetLUFS`.
    public func toReplayGainInfo(
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        albumMeasurement: LoudnessMeasurement? = nil
    ) -> ReplayGainInfo {
        let trackGainAtRef = ReplayGainInfo.standardReferenceLUFS - integratedLUFS
        let albumGainAtRef = albumMeasurement.map { ReplayGainInfo.standardReferenceLUFS - $0.integratedLUFS }
        let effectiveTrackGain = targetLUFS - integratedLUFS
        return ReplayGainInfo(
            trackGainDB: effectiveTrackGain.isFinite ? effectiveTrackGain : trackGainAtRef,
            trackPeak: truePeakLinear > 0 ? truePeakLinear : nil,
            albumGainDB: albumGainAtRef,
            albumPeak: albumMeasurement.flatMap { $0.truePeakLinear > 0 ? $0.truePeakLinear : nil },
            integratedLUFS: integratedLUFS
        )
    }
}

/// Thread-safe, UserDefaults-backed cache for analyzed LUFS loudness measurements (per-track & per-album).
public final class LoudnessGainCache: @unchecked Sendable {
    private struct AlbumCachePayload: Codable {
        var albums: [String: LoudnessMeasurement]
        var trackToAlbum: [String: String]
    }

    private let defaults: UserDefaults
    private let storageKey: String
    private let albumStorageKey: String
    private let maxEntries: Int
    private let lock = NSLock()
    private var entries: [String: LoudnessMeasurement]
    private var albumEntries: [String: LoudnessMeasurement]
    private var trackToAlbum: [String: String]

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.loudnessGainCache.v1",
        maxEntries: Int = 2000
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.albumStorageKey = "\(storageKey).albums"
        self.maxEntries = max(32, maxEntries)
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: LoudnessMeasurement].self, from: data) {
            self.entries = decoded
        } else {
            self.entries = [:]
        }
        if let albumData = defaults.data(forKey: "\(storageKey).albums"),
           let decodedAlbums = try? JSONDecoder().decode(AlbumCachePayload.self, from: albumData) {
            self.albumEntries = decodedAlbums.albums
            self.trackToAlbum = decodedAlbums.trackToAlbum
        } else {
            self.albumEntries = [:]
            self.trackToAlbum = [:]
        }
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var albumCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return albumEntries.count
    }

    public var allKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entries.keys).sorted()
    }

    public var allAlbumKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(albumEntries.keys).sorted()
    }

    public func measurement(forKey key: String) -> LoudnessMeasurement? {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return entries[clean]
    }

    public func store(_ measurement: LoudnessMeasurement, forKey key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lock.lock()
        entries[clean] = measurement
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let oldestKeys = entries
                .sorted { $0.value.analyzedAt < $1.value.analyzedAt }
                .prefix(overflow)
                .map(\.key)
            for k in oldestKeys {
                entries.removeValue(forKey: k)
            }
        }
        let snapshot = entries
        lock.unlock()
        persist(snapshot)
    }

    public func remove(forKey key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lock.lock()
        let removed = entries.removeValue(forKey: clean) != nil
        let snapshot = entries
        lock.unlock()
        if removed {
            persist(snapshot)
        }
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        albumEntries.removeAll()
        trackToAlbum.removeAll()
        lock.unlock()
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: albumStorageKey)
    }

    /// Persists an energy-averaged album loudness measurement and maps each constituent track key to `albumKey`.
    public func storeAlbumMeasurement(
        _ measurement: LoudnessMeasurement,
        forAlbumKey albumKey: String,
        trackKeys: [String] = []
    ) {
        let cleanAlbum = albumKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAlbum.isEmpty else { return }
        lock.lock()
        albumEntries[cleanAlbum] = measurement
        for rawKey in trackKeys {
            let cleanTrack = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanTrack.isEmpty {
                trackToAlbum[cleanTrack] = cleanAlbum
            }
        }
        if albumEntries.count > maxEntries {
            let overflow = albumEntries.count - maxEntries
            let oldestAlbums = albumEntries
                .sorted { $0.value.analyzedAt < $1.value.analyzedAt }
                .prefix(overflow)
                .map(\.key)
            let removedSet = Set(oldestAlbums)
            for k in oldestAlbums {
                albumEntries.removeValue(forKey: k)
            }
            trackToAlbum = trackToAlbum.filter { !removedSet.contains($0.value) }
        }
        let payload = AlbumCachePayload(albums: albumEntries, trackToAlbum: trackToAlbum)
        lock.unlock()
        persistAlbums(payload)
    }

    public func albumMeasurement(forAlbumKey albumKey: String) -> LoudnessMeasurement? {
        let clean = albumKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return albumEntries[clean]
    }

    public func albumMeasurement(forTrackKey trackKey: String) -> LoudnessMeasurement? {
        let clean = trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let albumKey = trackToAlbum[clean] else { return nil }
        return albumEntries[albumKey]
    }

    /// Computes energy-averaged album loudness from cached track keys.
    public func albumMeasurement(forTrackKeys keys: [String]) -> LoudnessMeasurement? {
        lock.lock()
        let list = keys.compactMap { entries[$0.trimmingCharacters(in: .whitespacesAndNewlines)] }
        lock.unlock()
        return LoudnessAnalyzer.computeAlbumMeasurement(trackMeasurements: list)
    }

    private func persist(_ snapshot: [String: LoudnessMeasurement]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func persistAlbums(_ payload: AlbumCachePayload) {
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: albumStorageKey)
        }
    }
}

/// ITU-R BS.1770-4 K-weighted integrated LUFS & RMS loudness scanner with `AVAudioFile` streaming and caching.
public final class LoudnessAnalyzer: Sendable {
    public static let shared = LoudnessAnalyzer()

    public let cache: LoudnessGainCache

    public init(cache: LoudnessGainCache = LoudnessGainCache()) {
        self.cache = cache
    }

    /// Scans a local audio file via `AVAudioFile` in streaming chunks (low memory footprint) and computes BS.1770 LUFS.
    public func analyze(fileURL: URL) throws -> LoudnessMeasurement {
        let audioFile = try AVAudioFile(forReading: fileURL)
        let format = audioFile.processingFormat
        let sampleRate = max(8000.0, format.sampleRate)
        let channelCount = max(1, Int(format.channelCount))
        let totalFrames = Int(audioFile.length)
        let durationSeconds = Double(totalFrames) / sampleRate

        guard totalFrames > 0 else {
            return LoudnessMeasurement(
                integratedLUFS: -70.0,
                rmsDBFS: -96.0,
                truePeakLinear: 0,
                durationSeconds: 0
            )
        }

        var accumulator = BS1770Accumulator(sampleRate: sampleRate, channelCount: channelCount)
        let chunkFrames: AVAudioFrameCount = 16_384
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return LoudnessMeasurement(
                integratedLUFS: -70.0,
                rmsDBFS: -96.0,
                truePeakLinear: 0,
                durationSeconds: durationSeconds
            )
        }

        while audioFile.framePosition < audioFile.length {
            pcmBuffer.frameLength = 0
            try audioFile.read(into: pcmBuffer, frameCount: chunkFrames)
            let framesRead = Int(pcmBuffer.frameLength)
            guard framesRead > 0 else { break }

            if let channelData = pcmBuffer.floatChannelData {
                let pointers = (0..<channelCount).map { UnsafePointer(channelData[$0]) }
                accumulator.processNonInterleaved(channelPointers: pointers, frameCount: framesRead)
            } else {
                break
            }
        }

        return accumulator.finalize(durationSeconds: durationSeconds)
    }

    /// Looks up `cacheKey` (or file path) in `cache`; if missing, scans off the main actor and persists the result.
    public func analyzeAndCache(
        fileURL: URL,
        cacheKey: String? = nil,
        forceRescan: Bool = false
    ) async throws -> LoudnessMeasurement {
        let resolvedKey = (cacheKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? fileURL.path
        let revision = audioFileRevision(fileURL)
        if !forceRescan, let revision, let cached = cache.measurement(forKey: resolvedKey),
           cached.fileRevision == revision {
            return cached
        }
        var measured = try await Task.detached(priority: .utility) { [self] in
            try self.analyze(fileURL: fileURL)
        }.value
        guard let revision, audioFileRevision(fileURL) == revision else { return measured }
        measured.fileRevision = revision
        cache.store(measured, forKey: resolvedKey)
        return measured
    }

    /// Pure in-memory ITU-R BS.1770-4 LUFS & RMS analyzer on non-interleaved Float32 channel buffers.
    public static func measure(channels: [[Float]], sampleRate: Double) -> LoudnessMeasurement {
        let validChannels = channels.filter { !$0.isEmpty }
        guard let first = validChannels.first else {
            return LoudnessMeasurement(integratedLUFS: -70.0, rmsDBFS: -96.0, truePeakLinear: 0, durationSeconds: 0)
        }
        let frameCount = validChannels.map(\.count).min() ?? first.count
        guard frameCount > 0 else {
            return LoudnessMeasurement(integratedLUFS: -70.0, rmsDBFS: -96.0, truePeakLinear: 0, durationSeconds: 0)
        }
        let sr = max(8000.0, sampleRate)
        var accumulator = BS1770Accumulator(sampleRate: sr, channelCount: validChannels.count)
        accumulator.processArrays(channels: validChannels, frameCount: frameCount)
        return accumulator.finalize(durationSeconds: Double(frameCount) / sr)
    }

    /// Combines per-track measurements into an energy-weighted album integrated LUFS and maximum peak.
    public static func computeAlbumMeasurement(trackMeasurements: [LoudnessMeasurement]) -> LoudnessMeasurement? {
        let valid = trackMeasurements.filter { $0.integratedLUFS > -69.5 }
        guard !valid.isEmpty else { return nil }
        var weightedEnergy = 0.0
        var totalWeight = 0.0
        var weightedRMS = 0.0
        var maxPeak = 0.0
        var totalDuration = 0.0

        for m in valid {
            let weight = m.durationSeconds > 0 ? m.durationSeconds : 1.0
            let linearLoudness = pow(10.0, (m.integratedLUFS + 0.691) / 10.0)
            let linearRMS = pow(10.0, m.rmsDBFS / 10.0)
            weightedEnergy += linearLoudness * weight
            weightedRMS += linearRMS * weight
            totalWeight += weight
            maxPeak = max(maxPeak, m.truePeakLinear)
            totalDuration += m.durationSeconds
        }
        guard totalWeight > 0, weightedEnergy > 0 else { return nil }
        let albumLUFS = -0.691 + 10.0 * log10(weightedEnergy / totalWeight)
        let albumRMSDB = weightedRMS > 0 ? 10.0 * log10(weightedRMS / totalWeight) : -96.0
        return LoudnessMeasurement(
            integratedLUFS: albumLUFS,
            rmsDBFS: albumRMSDB,
            truePeakLinear: maxPeak,
            durationSeconds: totalDuration
        )
    }
}

// MARK: - ITU-R BS.1770-4 K-Weighting + Gated Block Accumulator

private struct BS1770Biquad {
    let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    var z1: Double = 0
    var z2: Double = 0

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    /// Stage 1: Acoustic head-effect high-shelf (+4 dB above ~1681.97 Hz), sample-rate adapted per BS.1770-4.
    static func preFilter(sampleRate: Double) -> BS1770Biquad {
        if abs(sampleRate - 48_000.0) < 1.0 {
            return BS1770Biquad(
                b0: 1.53512485958697,
                b1: -2.69169618940638,
                b2: 1.19839281085285,
                a1: -1.69065929318241,
                a2: 0.73248077421585
            )
        }
        let db = 3.999843853973347
        let f0 = 1681.974450955533
        let q = 0.7071752369554196
        let k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10.0, db / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1.0 + k / q + k * k
        let b0 = (vh + vb * k / q + k * k) / a0
        let b1 = 2.0 * (k * k - vh) / a0
        let b2 = (vh - vb * k / q + k * k) / a0
        let a1 = 2.0 * (k * k - 1.0) / a0
        let a2 = (1.0 - k / q + k * k) / a0
        return BS1770Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }

    /// Stage 2: RLB high-pass weighting filter (~38.135 Hz), sample-rate adapted per BS.1770-4.
    static func rlbHighPass(sampleRate: Double) -> BS1770Biquad {
        if abs(sampleRate - 48_000.0) < 1.0 {
            return BS1770Biquad(
                b0: 1.0,
                b1: -2.0,
                b2: 1.0,
                a1: -1.99004745483398,
                a2: 0.99007225036621
            )
        }
        let f0 = 38.13547087602444
        let q = 0.5003270373238773
        let k = tan(Double.pi * f0 / sampleRate)
        let a0 = 1.0 + k / q + k * k
        let b0 = 1.0 / a0
        let b1 = -2.0 / a0
        let b2 = 1.0 / a0
        let a1 = 2.0 * (k * k - 1.0) / a0
        let a2 = (1.0 - k / q + k * k) / a0
        return BS1770Biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2)
    }
}

private struct BS1770Accumulator {
    let sampleRate: Double
    let channelCount: Int
    let channelWeights: [Double]
    let hopSamples: Int

    private var stage1: [BS1770Biquad]
    private var stage2: [BS1770Biquad]

    // 100 ms sub-block sums (4 consecutive 100 ms sub-blocks = 400 ms gating block with 75% overlap).
    private var currentHopWeightedEnergy: Double = 0
    private var currentHopCount: Int = 0
    private var subBlockWeightedEnergies: [Double] = []

    private var totalWeightedKFilteredEnergy: Double = 0
    private var totalRawSquareSum: Double = 0
    private var totalFramesProcessed: Int = 0
    private var maxPeakLinear: Float = 0

    init(sampleRate: Double, channelCount: Int) {
        let sr = max(8000.0, sampleRate)
        let ch = max(1, channelCount)
        self.sampleRate = sr
        self.channelCount = ch
        self.hopSamples = max(1, Int((sr * 0.1).rounded())) // 100 ms
        self.channelWeights = Self.bs1770Weights(for: ch)
        self.stage1 = (0..<ch).map { _ in BS1770Biquad.preFilter(sampleRate: sr) }
        self.stage2 = (0..<ch).map { _ in BS1770Biquad.rlbHighPass(sampleRate: sr) }
    }

    private static func bs1770Weights(for channels: Int) -> [Double] {
        switch channels {
        case 1: return [1.0]
        case 2: return [1.0, 1.0]
        case 3: return [1.0, 1.0, 1.0]
        case 4: return [1.0, 1.0, 1.41, 1.41]
        case 5: return [1.0, 1.0, 1.0, 1.41, 1.41]
        case 6: return [1.0, 1.0, 1.0, 0.0, 1.41, 1.41] // L, R, C, LFE (0.0), Ls, Rs
        default: return Array(repeating: 1.0, count: channels)
        }
    }

    mutating func processArrays(channels: [[Float]], frameCount: Int) {
        let count = min(channelCount, channels.count)
        guard count > 0, frameCount > 0 else { return }
        for c in 0..<count {
            var peak: Float = 0
            var sqSum: Float = 0
            channels[c].withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                vDSP_maxmgv(base, 1, &peak, vDSP_Length(frameCount))
                vDSP_svesq(base, 1, &sqSum, vDSP_Length(frameCount))
            }
            if peak > maxPeakLinear { maxPeakLinear = peak }
            totalRawSquareSum += Double(sqSum)
        }
        for i in 0..<frameCount {
            var frameWeightedSq = 0.0
            for c in 0..<count {
                let w = channelWeights[c]
                guard w > 0 else { continue }
                let x = Double(channels[c][i])
                let y1 = stage1[c].process(x)
                let y2 = stage2[c].process(y1)
                frameWeightedSq += w * y2 * y2
            }
            accumulateFilteredFrame(frameWeightedSq)
        }
        totalFramesProcessed += frameCount
    }

    mutating func processNonInterleaved(channelPointers: [UnsafePointer<Float>], frameCount: Int) {
        let count = min(channelCount, channelPointers.count)
        guard count > 0, frameCount > 0 else { return }
        for c in 0..<count {
            var peak: Float = 0
            var sqSum: Float = 0
            vDSP_maxmgv(channelPointers[c], 1, &peak, vDSP_Length(frameCount))
            vDSP_svesq(channelPointers[c], 1, &sqSum, vDSP_Length(frameCount))
            if peak > maxPeakLinear { maxPeakLinear = peak }
            totalRawSquareSum += Double(sqSum)
        }
        for i in 0..<frameCount {
            var frameWeightedSq = 0.0
            for c in 0..<count {
                let w = channelWeights[c]
                guard w > 0 else { continue }
                let x = Double(channelPointers[c][i])
                let y1 = stage1[c].process(x)
                let y2 = stage2[c].process(y1)
                frameWeightedSq += w * y2 * y2
            }
            accumulateFilteredFrame(frameWeightedSq)
        }
        totalFramesProcessed += frameCount
    }

    @inline(__always)
    private mutating func accumulateFilteredFrame(_ weightedSquare: Double) {
        totalWeightedKFilteredEnergy += weightedSquare
        currentHopWeightedEnergy += weightedSquare
        currentHopCount += 1
        if currentHopCount >= hopSamples {
            subBlockWeightedEnergies.append(currentHopWeightedEnergy / Double(currentHopCount))
            currentHopWeightedEnergy = 0
            currentHopCount = 0
        }
    }

    func finalize(durationSeconds: TimeInterval) -> LoudnessMeasurement {
        guard totalFramesProcessed > 0 else {
            return LoudnessMeasurement(
                integratedLUFS: -70.0,
                rmsDBFS: -96.0,
                truePeakLinear: Double(maxPeakLinear),
                durationSeconds: durationSeconds
            )
        }

        let meanRawSq = totalRawSquareSum / Double(totalFramesProcessed * channelCount)
        let rmsDBFS = meanRawSq > 1e-12 ? 10.0 * log10(meanRawSq) : -96.0

        // Build 400 ms gating blocks (each block = average of 4 consecutive 100 ms sub-blocks).
        var blockEnergies: [Double] = []
        if subBlockWeightedEnergies.count >= 4 {
            blockEnergies.reserveCapacity(subBlockWeightedEnergies.count - 3)
            for i in 0...(subBlockWeightedEnergies.count - 4) {
                let blockMean = 0.25 * (
                    subBlockWeightedEnergies[i]
                    + subBlockWeightedEnergies[i + 1]
                    + subBlockWeightedEnergies[i + 2]
                    + subBlockWeightedEnergies[i + 3]
                )
                blockEnergies.append(blockMean)
            }
        } else {
            // Clip shorter than 400 ms: evaluate as single ungated block.
            blockEnergies.append(totalWeightedKFilteredEnergy / Double(totalFramesProcessed))
        }

        // BS.1770-4 Step 1: Absolute gate at -70 LUFS -> energy threshold = 10^((-70 + 0.691) / 10).
        let absGateThreshold = pow(10.0, (-70.0 + 0.691) / 10.0)
        let aboveAbsGate = blockEnergies.filter { $0 > absGateThreshold }
        guard !aboveAbsGate.isEmpty else {
            return LoudnessMeasurement(
                integratedLUFS: -70.0,
                rmsDBFS: rmsDBFS,
                truePeakLinear: Double(maxPeakLinear),
                durationSeconds: durationSeconds
            )
        }

        // BS.1770-4 Step 2: Relative gate at -10 LU below ungated mean.
        let ungatedMean = aboveAbsGate.reduce(0.0, +) / Double(aboveAbsGate.count)
        let relGateThreshold = ungatedMean * 0.1 // -10 dB in power
        let aboveRelGate = aboveAbsGate.filter { $0 > relGateThreshold }
        let gatedMean = aboveRelGate.isEmpty
            ? ungatedMean
            : (aboveRelGate.reduce(0.0, +) / Double(aboveRelGate.count))

        let integratedLUFS = gatedMean > 1e-12 ? (-0.691 + 10.0 * log10(gatedMean)) : -70.0
        return LoudnessMeasurement(
            integratedLUFS: integratedLUFS,
            rmsDBFS: rmsDBFS,
            truePeakLinear: Double(maxPeakLinear),
            durationSeconds: durationSeconds
        )
    }
}
