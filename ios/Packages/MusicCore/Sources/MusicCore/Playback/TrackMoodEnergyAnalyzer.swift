import Accelerate
import AVFoundation
import Foundation

public enum MoodQuadrant: String, CaseIterable, Codable, Identifiable, Sendable {
    case energeticRhythm = "燃炸律动"
    case brightBreezy = "明朗轻快"
    case healingCalm = "治愈静谧"
    case lateNightGroove = "深夜微醺"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .energeticRhythm: return "高能明朗 · 强节拍与清亮高频"
        case .brightBreezy: return "清透舒缓 · 轻盈愉悦的日常声景"
        case .healingCalm: return "温柔静谧 · 柔和低频与松弛氛围"
        case .lateNightGroove: return "深沉律动 · 暗涌低音与微醺节拍"
        }
    }

    public var systemImage: String {
        switch self {
        case .energeticRhythm: return "flame.fill"
        case .brightBreezy: return "sun.max.fill"
        case .healingCalm: return "leaf.fill"
        case .lateNightGroove: return "moon.stars.fill"
        }
    }

    /// Canonical quadrant center in `(valence: -1...1, energy: 0...1)`.
    public var anchorCoordinate: (valence: Double, energy: Double) {
        switch self {
        case .energeticRhythm: return (0.55, 0.80)
        case .brightBreezy: return (0.55, 0.25)
        case .healingCalm: return (-0.55, 0.22)
        case .lateNightGroove: return (-0.55, 0.78)
        }
    }
}

public struct TrackMoodProfile: Codable, Equatable, Hashable, Sendable {
    public let trackKey: String
    /// Brightness / positivity coordinate in `-1.0 ... 1.0`.
    public let valence: Double
    /// Arousal / loudness / rhythm drive coordinate in `0.0 ... 1.0`.
    public let energy: Double
    public let spectralCentroidHz: Double
    public let rmsDB: Double
    public let onsetFlux: Double
    public let quadrant: MoodQuadrant
    public let isAcousticAnalysis: Bool
    public let analyzedAt: Date

    public init(
        trackKey: String,
        valence: Double,
        energy: Double,
        spectralCentroidHz: Double,
        rmsDB: Double,
        onsetFlux: Double,
        quadrant: MoodQuadrant? = nil,
        isAcousticAnalysis: Bool,
        analyzedAt: Date = Date()
    ) {
        let clampedValence = max(-1.0, min(1.0, valence.isFinite ? valence : 0))
        let clampedEnergy = max(0.0, min(1.0, energy.isFinite ? energy : 0.5))
        self.trackKey = trackKey
        self.valence = clampedValence
        self.energy = clampedEnergy
        self.spectralCentroidHz = max(0, spectralCentroidHz.isFinite ? spectralCentroidHz : 0)
        self.rmsDB = rmsDB.isFinite ? rmsDB : -60
        self.onsetFlux = max(0, onsetFlux.isFinite ? onsetFlux : 0)
        self.quadrant = quadrant ?? TrackMoodEnergyAnalyzer.classify(valence: clampedValence, energy: clampedEnergy)
        self.isAcousticAnalysis = isAcousticAnalysis
        self.analyzedAt = analyzedAt
    }

    /// Compass X coordinate in `-1 ... 1` (Left = 舒缓, Right = 律动).
    public var compassX: Double {
        energy * 2.0 - 1.0
    }

    /// Compass Y coordinate in `-1 ... 1` (Top = 明朗 `-1`, Bottom = 深夜 `+1`).
    public var compassY: Double {
        -valence
    }
}

/// Extracts acoustic mood/energy features from local audio files via `Accelerate` (`vDSP`)
/// and provides a deterministic metadata/play-history fallback for uncached online tracks.
public enum TrackMoodEnergyAnalyzer {
    public static func trackKey(for track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    public static func classify(valence: Double, energy: Double) -> MoodQuadrant {
        switch (valence >= 0, energy >= 0.5) {
        case (true, true): return .energeticRhythm
        case (true, false): return .brightBreezy
        case (false, false): return .healingCalm
        case (false, true): return .lateNightGroove
        }
    }

    /// Analyzes a local `AVAudioFile` using `vDSP` spectral centroid (valence/brightness)
    /// and RMS energy + spectral onset flux (arousal/energy).
    public static func analyzeAudioFile(
        at fileURL: URL,
        trackKey: String,
        sampleSlices: Int = 24
    ) throws -> TrackMoodProfile {
        let file = try AVAudioFile(forReading: fileURL)
        let sr = file.processingFormat.sampleRate
        let totalFrames = file.length
        let fftSize = 2048
        let hopSize = 1024
        let windowChunkFrames = fftSize + hopSize * 2 // 3 overlapping frames per slice for onset flux

        guard sr >= 8000, totalFrames >= AVAudioFramePosition(fftSize) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let effectiveChunk = min(Int(totalFrames), windowChunkFrames)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat,
            frameCapacity: AVAudioFrameCount(effectiveChunk)
        ) else {
            throw CocoaError(.fileReadUnknown)
        }

        // For very short clips (< 4s), sample across the whole file; for full tracks, skip silent intro/outro.
        let isShortClip = Double(totalFrames) / sr < 4.0
        let startFrame: AVAudioFramePosition = isShortClip ? 0 : AVAudioFramePosition(Double(totalFrames) * 0.08)
        let endFrame: AVAudioFramePosition = isShortClip
            ? totalFrames
            : max(startFrame + AVAudioFramePosition(effectiveChunk), AVAudioFramePosition(Double(totalFrames) * 0.92))
        let maxStart = max(0, endFrame - AVAudioFramePosition(effectiveChunk))
        let span = max(0, maxStart - startFrame)
        let slices = max(1, min(36, isShortClip ? max(1, Int(totalFrames) / fftSize) : sampleSlices))

        var weightedCentroidSum = 0.0
        var energyWeightSum = 0.0
        var rmsAccum = 0.0
        var fluxAccum = 0.0
        var fluxCount = 0
        var validSlices = 0

        for s in 0..<slices {
            let fraction = slices > 1 ? Double(s) / Double(slices - 1) : 0.0
            let pos = startFrame + AVAudioFramePosition(Double(span) * fraction)
            file.framePosition = max(0, min(totalFrames - AVAudioFramePosition(effectiveChunk), pos))
            buffer.frameLength = 0
            do {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(effectiveChunk))
            } catch {
                continue
            }
            let frameCount = Int(buffer.frameLength)
            guard frameCount >= fftSize, let chData = buffer.floatChannelData else { continue }

            let channels = Int(file.processingFormat.channelCount)
            var mono = [Float](repeating: 0, count: frameCount)
            if channels >= 2 {
                let left = chData[0]
                let right = chData[1]
                for i in 0..<frameCount {
                    mono[i] = 0.5 * (left[i] + right[i])
                }
            } else {
                let left = chData[0]
                for i in 0..<frameCount {
                    mono[i] = left[i]
                }
            }

            var sliceRMS: Float = 0
            vDSP_rmsqv(mono, 1, &sliceRMS, vDSP_Length(frameCount))
            let rmsValue = Double(sliceRMS)
            rmsAccum += rmsValue
            validSlices += 1

            var prevMag: [Float]?
            var offset = 0
            while offset + fftSize <= frameCount {
                let frameSlice = Array(mono[offset..<(offset + fftSize)])
                let magnitudes = computeMagnitudeSpectrum(
                    samples: frameSlice,
                    window: hannWindow,
                    fftSetup: fftSetup,
                    log2n: log2n
                )

                let (centroid, magSum) = spectralCentroidHz(magnitudes: magnitudes, sampleRate: sr, fftSize: fftSize)
                if magSum > 1e-6 {
                    weightedCentroidSum += centroid * magSum
                    energyWeightSum += magSum
                }

                if let previous = prevMag {
                    // Normalized positive half-wave rectified spectral flux
                    var positiveDiff: Double = 0
                    var denom: Double = 1e-6
                    for k in 1..<magnitudes.count {
                        let d = Double(magnitudes[k] - previous[k])
                        if d > 0 { positiveDiff += d }
                        denom += Double(magnitudes[k])
                    }
                    fluxAccum += min(1.5, positiveDiff / denom)
                    fluxCount += 1
                }

                prevMag = magnitudes
                offset += hopSize
            }
        }

        guard validSlices > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let meanRMS = rmsAccum / Double(validSlices)
        let rmsDB = 20.0 * log10(max(meanRMS, 1e-6))
        let centroidHz = energyWeightSum > 1e-6 ? (weightedCentroidSum / energyWeightSum) : 1200.0
        let meanFlux = fluxCount > 0 ? (fluxAccum / Double(fluxCount)) : 0.0

        // Map RMS dB [-42 dB ... -6 dB] -> [0 ... 1] and blend with spectral onset flux.
        let rmsScore = clamp01((rmsDB + 42.0) / 36.0)
        let fluxScore = clamp01(meanFlux / 0.55)
        let energy = clamp01(rmsScore * 0.72 + fluxScore * 0.28)

        // Log-scaled spectral centroid mapping: ~400 Hz -> -1.0 (warm/deep), ~1600 Hz -> 0.0, ~5500 Hz -> +1.0 (bright).
        let logCentroid = log2(max(120.0, centroidHz))
        let normBrightness = (logCentroid - log2(1600.0)) / 1.85
        let valence = max(-1.0, min(1.0, normBrightness))

        return TrackMoodProfile(
            trackKey: trackKey,
            valence: valence,
            energy: energy,
            spectralCentroidHz: centroidHz,
            rmsDB: rmsDB,
            onsetFlux: meanFlux,
            isAcousticAnalysis: true
        )
    }

    /// Deterministic metadata + play-history heuristic fallback for online / uncached tracks.
    public static func heuristicProfile(
        for track: Track,
        playCount: Int = 0,
        lastPlayedAt: Date? = nil
    ) -> TrackMoodProfile {
        let key = trackKey(for: track)
        let searchable = "\(track.title) \(track.artist) \(track.album ?? "")".lowercased()

        // Base deterministic spread from FNV-1a hash
        let h1 = fnv1a64(key + "|valence")
        let h2 = fnv1a64(key + "|energy")
        let baseValence = (Double(h1 % 10_000) / 5_000.0) - 1.0 // -1 ... +1
        let baseEnergy = Double(h2 % 10_000) / 10_000.0         // 0 ... 1

        var valence = baseValence * 0.65
        var energy = 0.2 + baseEnergy * 0.6

        // Energy keyword signals
        let highEnergyWords = ["dj", "remix", "rock", "edm", "club", "dance", "beat", "hip-hop", "rap", "trap", "live", "燃", "电音", "舞", "摇滚", "炸", "狂"]
        let calmWords = ["piano", "acoustic", "lullaby", "ambient", "sleep", "lo-fi", "lofi", "calm", "soft", "纯音乐", "钢琴", "轻音乐", "治愈", "晚安", "睡眠", "静", "民谣", "舒缓"]
        for word in highEnergyWords where searchable.contains(word) {
            energy += 0.24
        }
        for word in calmWords where searchable.contains(word) {
            energy -= 0.25
        }

        // Valence keyword signals
        let brightWords = ["sun", "summer", "happy", "bright", "smile", "spring", "love", "sweet", "晴", "阳光", "夏", "甜", "笑", "春", "明", "快乐", "喜"]
        let nocturnalWords = ["night", "midnight", "rain", "sad", "blue", "blues", "lonely", "dark", "moon", "深夜", "夜", "雨", "寂寞", "孤", "泪", "伤", "失眠", "微醺", "愁", "月"]
        for word in brightWords where searchable.contains(word) {
            valence += 0.34
        }
        for word in nocturnalWords where searchable.contains(word) {
            valence -= 0.34
        }

        // Play-history modulation
        if let lastPlayedAt {
            let hour = Calendar.current.component(.hour, from: lastPlayedAt)
            if hour >= 22 || hour <= 4 {
                valence -= 0.14
            } else if (8...16).contains(hour) {
                valence += 0.10
            }
        }
        if playCount > 0 {
            energy += min(0.08, Double(playCount) * 0.012)
        }

        let clampedValence = max(-0.94, min(0.94, valence))
        let clampedEnergy = max(0.06, min(0.94, energy))
        let syntheticCentroid = 1600.0 * pow(2.0, clampedValence * 1.45)
        let syntheticRMSDB = -36.0 + clampedEnergy * 26.0

        return TrackMoodProfile(
            trackKey: key,
            valence: clampedValence,
            energy: clampedEnergy,
            spectralCentroidHz: syntheticCentroid,
            rmsDB: syntheticRMSDB,
            onsetFlux: clampedEnergy * 0.35,
            isAcousticAnalysis: false
        )
    }

    /// Nearest-neighbor "Play This Mood Radio" queue builder sorted by 2D Euclidean distance
    /// in `(valence: -1...1, energyAxis: -1...1)` mood space.
    public static func buildMoodRadioQueue(
        targetValence: Double,
        targetEnergy: Double,
        tracks: [Track],
        profilesByKey: [String: TrackMoodProfile],
        limit: Int = 20
    ) -> [Track] {
        guard !tracks.isEmpty, limit > 0 else { return [] }
        let clampedV = max(-1.0, min(1.0, targetValence))
        let clampedEAxis = max(0.0, min(1.0, targetEnergy)) * 2.0 - 1.0

        var seen = Set<String>()
        var scored: [(track: Track, distanceSq: Double, key: String)] = []
        scored.reserveCapacity(tracks.count)

        for track in tracks {
            let key = trackKey(for: track)
            guard seen.insert(key).inserted else { continue }
            let profile = profilesByKey[key] ?? heuristicProfile(for: track)
            let dv = profile.valence - clampedV
            let de = profile.compassX - clampedEAxis
            scored.append((track, dv * dv + de * de, key))
        }

        scored.sort { lhs, rhs in
            if abs(lhs.distanceSq - rhs.distanceSq) > 1e-9 {
                return lhs.distanceSq < rhs.distanceSq
            }
            return lhs.key < rhs.key
        }

        return Array(scored.prefix(limit).map(\.track))
    }

    // MARK: - vDSP FFT Helpers

    private static func computeMagnitudeSpectrum(
        samples: [Float],
        window: [Float],
        fftSetup: FFTSetup,
        log2n: vDSP_Length
    ) -> [Float] {
        let n = samples.count
        let halfN = n / 2

        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(n))

        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)

        windowed.withUnsafeBufferPointer { srcPtr in
            real.withUnsafeMutableBufferPointer { realPtr in
                imag.withUnsafeMutableBufferPointer { imagPtr in
                    var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                    srcPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }
        }

        var magSq = [Float](repeating: 0, count: halfN)
        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                vDSP_zvmags(&split, 1, &magSq, 1, vDSP_Length(halfN))
            }
        }

        var magnitudes = [Float](repeating: 0, count: halfN)
        var count = Int32(halfN)
        vvsqrtf(&magnitudes, &magSq, &count)
        return magnitudes
    }

    private static func spectralCentroidHz(
        magnitudes: [Float],
        sampleRate: Double,
        fftSize: Int
    ) -> (centroidHz: Double, magnitudeSum: Double) {
        let binHz = sampleRate / Double(fftSize)
        var weightedSum = 0.0
        var totalMag = 0.0
        for k in 1..<magnitudes.count {
            let m = Double(magnitudes[k])
            weightedSum += Double(k) * binHz * m
            totalMag += m
        }
        guard totalMag > 1e-6 else { return (1200.0, 0) }
        return (weightedSum / totalMag, totalMag)
    }

    private static func clamp01(_ value: Double) -> Double {
        max(0.0, min(1.0, value.isFinite ? value : 0.0))
    }

    private static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
    }
}

/// Thread-safe JSON cache persisting analyzed `TrackMoodProfile` entries across launches.
public final class TrackMoodProfileCache: @unchecked Sendable {
    public static let shared = TrackMoodProfileCache()

    private let fileURL: URL
    private let lock = NSLock()
    private var profiles: [String: TrackMoodProfile] = [:]

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let baseDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = baseDir.appendingPathComponent("track_mood_profiles.json")
        }
        loadFromDisk()
    }

    public func profile(for trackKey: String) -> TrackMoodProfile? {
        lock.lock()
        defer { lock.unlock() }
        return profiles[trackKey]
    }

    public func allProfiles() -> [String: TrackMoodProfile] {
        lock.lock()
        defer { lock.unlock() }
        return profiles
    }

    public func store(_ profile: TrackMoodProfile, persist: Bool = true) {
        lock.lock()
        profiles[profile.trackKey] = profile
        let snapshot = profiles
        lock.unlock()

        if persist {
            saveSnapshot(snapshot)
        }
    }

    public func storeBatch(_ newProfiles: [TrackMoodProfile], persist: Bool = true) {
        guard !newProfiles.isEmpty else { return }
        lock.lock()
        for profile in newProfiles {
            profiles[profile.trackKey] = profile
        }
        let snapshot = profiles
        lock.unlock()

        if persist {
            saveSnapshot(snapshot)
        }
    }

    public func clear() {
        lock.lock()
        profiles.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([String: TrackMoodProfile].self, from: data) {
            lock.lock()
            profiles = decoded
            lock.unlock()
        }
    }

    private func saveSnapshot(_ snapshot: [String: TrackMoodProfile]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
