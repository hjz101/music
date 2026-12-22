import Accelerate
@preconcurrency import AVFoundation
import Foundation

/// Configuration for leading/trailing silence detection and trimming.
public struct SilenceTrimConfig: Codable, Equatable, Sendable {
    public static let defaultThresholdDB: Double = -45.0
    public static let minThresholdDB: Double = -80.0
    public static let maxThresholdDB: Double = -15.0

    public var thresholdDB: Double
    public var frameDurationSeconds: TimeInterval
    public var minimumActiveFrames: Int
    public var leadInPaddingSeconds: TimeInterval
    public var tailPaddingSeconds: TimeInterval
    public var minimumTrimSavingsSeconds: TimeInterval

    public init(
        thresholdDB: Double = SilenceTrimConfig.defaultThresholdDB,
        frameDurationSeconds: TimeInterval = 0.02,
        minimumActiveFrames: Int = 2,
        leadInPaddingSeconds: TimeInterval = 0.05,
        tailPaddingSeconds: TimeInterval = 0.15,
        minimumTrimSavingsSeconds: TimeInterval = 0.2
    ) {
        self.thresholdDB = Self.normalizedThresholdDB(thresholdDB)
        self.frameDurationSeconds = min(0.2, max(0.005, frameDurationSeconds.isFinite ? frameDurationSeconds : 0.02))
        self.minimumActiveFrames = max(1, minimumActiveFrames)
        self.leadInPaddingSeconds = min(1.0, max(0.0, leadInPaddingSeconds.isFinite ? leadInPaddingSeconds : 0.05))
        self.tailPaddingSeconds = min(2.0, max(0.0, tailPaddingSeconds.isFinite ? tailPaddingSeconds : 0.15))
        self.minimumTrimSavingsSeconds = max(0.0, minimumTrimSavingsSeconds.isFinite ? minimumTrimSavingsSeconds : 0.2)
    }

    public static func normalizedThresholdDB(_ value: Double) -> Double {
        guard value.isFinite else { return defaultThresholdDB }
        return min(maxThresholdDB, max(minThresholdDB, value))
    }
}

/// Detected leading and trailing silence boundaries for a track.
public struct SilenceTrimResult: Codable, Equatable, Sendable {
    /// Timestamp (in seconds) where playback should begin to skip leading silence.
    public let leadInSeconds: TimeInterval
    /// Timestamp (in seconds) where audible audio ends so playback can advance early.
    public let trimEndSeconds: TimeInterval
    public let trackDurationSeconds: TimeInterval
    public let thresholdDB: Double
    public let analyzedAt: Date
    fileprivate var fileRevision: String?
    fileprivate var analysisConfig: SilenceTrimConfig?

    public init(
        leadInSeconds: TimeInterval,
        trimEndSeconds: TimeInterval,
        trackDurationSeconds: TimeInterval,
        thresholdDB: Double,
        analyzedAt: Date = Date()
    ) {
        let safeDuration = max(0, trackDurationSeconds.isFinite ? trackDurationSeconds : 0)
        let safeLead = min(safeDuration, max(0, leadInSeconds.isFinite ? leadInSeconds : 0))
        let safeEnd = min(safeDuration, max(safeLead, trimEndSeconds.isFinite ? trimEndSeconds : safeDuration))
        self.leadInSeconds = safeLead
        self.trimEndSeconds = safeEnd
        self.trackDurationSeconds = safeDuration
        self.thresholdDB = thresholdDB
        self.analyzedAt = analyzedAt
    }

    public var trimmedLeadingSeconds: TimeInterval { leadInSeconds }
    public var trimmedTrailingSeconds: TimeInterval { max(0, trackDurationSeconds - trimEndSeconds) }
    public var effectiveDurationSeconds: TimeInterval { max(0, trimEndSeconds - leadInSeconds) }

    public func hasSignificantLeadingTrim(minSavings: TimeInterval = 0.2) -> Bool {
        trimmedLeadingSeconds >= minSavings
    }

    public func hasSignificantTrailingTrim(minSavings: TimeInterval = 0.2) -> Bool {
        trimmedTrailingSeconds >= minSavings
    }
}

/// Thread-safe, UserDefaults-backed cache for `(leadInSeconds, trimEndSeconds)` silence trim boundaries.
public final class SilenceTrimCache: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let maxEntries: Int
    private let lock = NSLock()
    private var entries: [String: SilenceTrimResult]

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.silenceTrimCache.v1",
        maxEntries: Int = 2000
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.maxEntries = max(32, maxEntries)
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: SilenceTrimResult].self, from: data) {
            self.entries = decoded
        } else {
            self.entries = [:]
        }
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public func result(forKey key: String, thresholdDB: Double? = nil) -> SilenceTrimResult? {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        lock.lock()
        let entry = entries[clean]
        lock.unlock()
        guard let entry else { return nil }
        if let thresholdDB, abs(entry.thresholdDB - thresholdDB) > 0.5 {
            return nil
        }
        return entry
    }

    public func store(_ result: SilenceTrimResult, forKey key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lock.lock()
        entries[clean] = result
        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            let oldest = entries
                .sorted { $0.value.analyzedAt < $1.value.analyzedAt }
                .prefix(overflow)
                .map(\.key)
            for k in oldest {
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
        lock.unlock()
        defaults.removeObject(forKey: storageKey)
    }

    private func persist(_ snapshot: [String: SilenceTrimResult]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

/// Scans leading and trailing silence below a configurable dBFS threshold using `AVAudioFile` + Accelerate `vDSP`.
public final class SilenceTrimAnalyzer: Sendable {
    public static let shared = SilenceTrimAnalyzer()

    public let cache: SilenceTrimCache

    public init(cache: SilenceTrimCache = SilenceTrimCache()) {
        self.cache = cache
    }

    /// Streams an `AVAudioFile` in chunks to locate `(leadInSeconds, trimEndSeconds)` with low memory usage.
    public func analyze(
        fileURL: URL,
        config: SilenceTrimConfig = .init()
    ) throws -> SilenceTrimResult {
        let audioFile = try AVAudioFile(forReading: fileURL)
        let format = audioFile.processingFormat
        let sr = max(8000.0, format.sampleRate)
        let channelCount = max(1, Int(format.channelCount))
        let totalFrames = Int(audioFile.length)
        let totalDuration = Double(totalFrames) / sr

        guard totalFrames > 0, totalDuration > 0.25 else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: totalDuration,
                trackDurationSeconds: totalDuration,
                thresholdDB: config.thresholdDB
            )
        }

        let frameSamples = max(32, Int((config.frameDurationSeconds * sr).rounded()))
        let thresholdLinear = Float(pow(10.0, config.thresholdDB / 20.0))
        let chunkFrames: AVAudioFrameCount = 16_384
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: totalDuration,
                trackDurationSeconds: totalDuration,
                thresholdDB: config.thresholdDB
            )
        }

        var frameActiveFlags: [Bool] = []
        frameActiveFlags.reserveCapacity(max(1, totalFrames / frameSamples + 1))

        var accumSqPerChannel = [Double](repeating: 0, count: channelCount)
        var accumCount = 0

        while audioFile.framePosition < audioFile.length {
            pcmBuffer.frameLength = 0
            try audioFile.read(into: pcmBuffer, frameCount: chunkFrames)
            let framesRead = Int(pcmBuffer.frameLength)
            guard framesRead > 0, let channelData = pcmBuffer.floatChannelData else { break }

            var cursor = 0
            while cursor < framesRead {
                let take = min(frameSamples - accumCount, framesRead - cursor)
                for c in 0..<channelCount {
                    var sqSum: Float = 0
                    vDSP_svesq(channelData[c].advanced(by: cursor), 1, &sqSum, vDSP_Length(take))
                    accumSqPerChannel[c] += Double(sqSum)
                }
                accumCount += take
                cursor += take

                if accumCount >= frameSamples {
                    var maxChannelRMS: Float = 0
                    for c in 0..<channelCount {
                        let rms = Float(sqrt(accumSqPerChannel[c] / Double(accumCount)))
                        if rms > maxChannelRMS { maxChannelRMS = rms }
                        accumSqPerChannel[c] = 0
                    }
                    frameActiveFlags.append(maxChannelRMS >= thresholdLinear)
                    accumCount = 0
                }
            }
        }

        if accumCount > 0 {
            var maxChannelRMS: Float = 0
            for c in 0..<channelCount {
                let rms = Float(sqrt(accumSqPerChannel[c] / Double(accumCount)))
                if rms > maxChannelRMS { maxChannelRMS = rms }
            }
            frameActiveFlags.append(maxChannelRMS >= thresholdLinear)
        }

        return Self.resolveBoundaries(
            frameActiveFlags: frameActiveFlags,
            frameDurationSeconds: Double(frameSamples) / sr,
            trackDuration: totalDuration,
            config: config
        )
    }

    /// Checks cache first; on miss, analyzes the file off the main actor and persists `(leadInSeconds, trimEndSeconds)`.
    public func analyzeAndCache(
        fileURL: URL,
        cacheKey: String? = nil,
        config: SilenceTrimConfig = .init(),
        forceRescan: Bool = false
    ) async throws -> SilenceTrimResult {
        let resolvedKey = (cacheKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? fileURL.path
        let revision = audioFileRevision(fileURL)
        if !forceRescan, let revision, let cached = cache.result(forKey: resolvedKey, thresholdDB: config.thresholdDB),
           cached.fileRevision == revision, cached.analysisConfig == config {
            return cached
        }
        var measured = try await Task.detached(priority: .utility) { [self] in
            try self.analyze(fileURL: fileURL, config: config)
        }.value
        guard let revision, audioFileRevision(fileURL) == revision else { return measured }
        measured.fileRevision = revision
        measured.analysisConfig = config
        cache.store(measured, forKey: resolvedKey)
        return measured
    }

    /// Pure in-memory silence boundary detector for Float32 mono PCM buffers.
    public static func analyze(
        samples: [Float],
        sampleRate: Double,
        config: SilenceTrimConfig = .init()
    ) -> SilenceTrimResult {
        let sr = max(8000.0, sampleRate)
        let totalDuration = Double(samples.count) / sr
        guard !samples.isEmpty, totalDuration > 0.25 else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: totalDuration,
                trackDurationSeconds: totalDuration,
                thresholdDB: config.thresholdDB
            )
        }

        let frameSamples = max(32, Int((config.frameDurationSeconds * sr).rounded()))
        let thresholdLinear = Float(pow(10.0, config.thresholdDB / 20.0))
        let totalFullFrames = samples.count / frameSamples
        let hasRemainder = (samples.count % frameSamples) > 0
        var flags: [Bool] = []
        flags.reserveCapacity(totalFullFrames + (hasRemainder ? 1 : 0))

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<totalFullFrames {
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: i * frameSamples), 1, &rms, vDSP_Length(frameSamples))
                flags.append(rms >= thresholdLinear)
            }
            if hasRemainder {
                let offset = totalFullFrames * frameSamples
                let rem = samples.count - offset
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: offset), 1, &rms, vDSP_Length(rem))
                flags.append(rms >= thresholdLinear)
            }
        }

        return resolveBoundaries(
            frameActiveFlags: flags,
            frameDurationSeconds: Double(frameSamples) / sr,
            trackDuration: totalDuration,
            config: config
        )
    }

    private static func resolveBoundaries(
        frameActiveFlags: [Bool],
        frameDurationSeconds: TimeInterval,
        trackDuration: TimeInterval,
        config: SilenceTrimConfig
    ) -> SilenceTrimResult {
        guard !frameActiveFlags.isEmpty else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: trackDuration,
                trackDurationSeconds: trackDuration,
                thresholdDB: config.thresholdDB
            )
        }

        let required = min(config.minimumActiveFrames, frameActiveFlags.count)

        // Forward scan for first sustained non-silent run.
        var firstActiveFrame: Int?
        var run = 0
        for i in 0..<frameActiveFlags.count {
            if frameActiveFlags[i] {
                run += 1
                if run >= required {
                    firstActiveFrame = i - required + 1
                    break
                }
            } else {
                run = 0
            }
        }

        // Backward scan for last sustained non-silent run.
        var lastActiveFrame: Int?
        run = 0
        for i in stride(from: frameActiveFlags.count - 1, through: 0, by: -1) {
            if frameActiveFlags[i] {
                run += 1
                if run >= required {
                    lastActiveFrame = i + required - 1
                    break
                }
            } else {
                run = 0
            }
        }

        // All-silent safety fallback: never collapse track to zero duration.
        guard let first = firstActiveFrame, let last = lastActiveFrame, first <= last else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: trackDuration,
                trackDurationSeconds: trackDuration,
                thresholdDB: config.thresholdDB
            )
        }

        let rawLeadIn = max(0, Double(first) * frameDurationSeconds - config.leadInPaddingSeconds)
        let rawTrimEnd = min(trackDuration, Double(last + 1) * frameDurationSeconds + config.tailPaddingSeconds)

        let leadIn = rawLeadIn >= config.minimumTrimSavingsSeconds ? rawLeadIn : 0
        let trimEnd = (trackDuration - rawTrimEnd) >= config.minimumTrimSavingsSeconds ? rawTrimEnd : trackDuration

        guard trimEnd > leadIn + 0.1 else {
            return SilenceTrimResult(
                leadInSeconds: 0,
                trimEndSeconds: trackDuration,
                trackDurationSeconds: trackDuration,
                thresholdDB: config.thresholdDB
            )
        }

        return SilenceTrimResult(
            leadInSeconds: leadIn,
            trimEndSeconds: trimEnd,
            trackDurationSeconds: trackDuration,
            thresholdDB: config.thresholdDB
        )
    }
}
