import Accelerate
@preconcurrency import AVFoundation
import Foundation

/// Detected tempo (BPM), confidence, and head/tail beat anchors for an audio track.
public struct TrackBPMAnalysis: Codable, Equatable, Sendable {
    public let bpm: Double
    public let confidence: Double
    public let firstBeatSeconds: TimeInterval
    public let lastBeatSeconds: TimeInterval
    public let durationSeconds: TimeInterval
    public let analyzedAt: Date
    fileprivate var fileRevision: String?

    public init(
        bpm: Double,
        confidence: Double,
        firstBeatSeconds: TimeInterval,
        lastBeatSeconds: TimeInterval,
        durationSeconds: TimeInterval = 0,
        analyzedAt: Date = Date()
    ) {
        self.bpm = (bpm.isFinite && bpm > 0) ? bpm : 0
        self.confidence = confidence.isFinite ? min(1.0, max(0.0, confidence)) : 0
        self.firstBeatSeconds = max(0, firstBeatSeconds.isFinite ? firstBeatSeconds : 0)
        self.lastBeatSeconds = max(self.firstBeatSeconds, lastBeatSeconds.isFinite ? lastBeatSeconds : self.firstBeatSeconds)
        self.durationSeconds = max(self.lastBeatSeconds, durationSeconds.isFinite ? durationSeconds : 0)
        self.analyzedAt = analyzedAt
    }

    public var beatDurationSeconds: TimeInterval {
        bpm > 0 ? 60.0 / bpm : 0
    }

    public var barDurationSeconds: TimeInterval {
        beatDurationSeconds * 4.0
    }

    public var isReliable: Bool {
        bpm >= BPMAndBeatMixAnalyzer.minBPM
            && bpm <= BPMAndBeatMixAnalyzer.maxBPM
            && confidence >= 0.30
    }
}

/// Thread-safe, UserDefaults-backed JSON cache for analyzed track BPM & beat positions.
public final class BPMAnalysisCache: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let maxEntries: Int
    private let lock = NSLock()
    private var entries: [String: TrackBPMAnalysis]

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.bpmAnalysisCache.v1",
        maxEntries: Int = 2000
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.maxEntries = max(32, maxEntries)
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: TrackBPMAnalysis].self, from: data) {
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

    public var allKeys: [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(entries.keys).sorted()
    }

    public func analysis(forKey key: String) -> TrackBPMAnalysis? {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return entries[clean]
    }

    public func store(_ analysis: TrackBPMAnalysis, forKey key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lock.lock()
        entries[clean] = analysis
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
        lock.unlock()
        defaults.removeObject(forKey: storageKey)
    }

    private func persist(_ snapshot: [String: TrackBPMAnalysis]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: storageKey)
        }
    }
}

/// Onset energy flux + vDSP autocorrelation BPM & beat-grid analyzer over 60–190 BPM.
public final class BPMAndBeatMixAnalyzer: Sendable {
    public static let shared = BPMAndBeatMixAnalyzer()

    public static let minBPM: Double = 60.0
    public static let maxBPM: Double = 190.0

    public let cache: BPMAnalysisCache

    public init(cache: BPMAnalysisCache = BPMAnalysisCache()) {
        self.cache = cache
    }

    /// Analyzes a local audio file on head & tail windows via `AVAudioFile` + Accelerate `vDSP`.
    public func analyze(fileURL: URL) throws -> TrackBPMAnalysis {
        let audioFile = try AVAudioFile(forReading: fileURL)
        let format = audioFile.processingFormat
        let sampleRate = max(8000.0, format.sampleRate)
        let totalFrames = Int(audioFile.length)
        let totalDuration = Double(totalFrames) / sampleRate

        guard totalFrames > Int(sampleRate * 1.5) else {
            return TrackBPMAnalysis(
                bpm: 0,
                confidence: 0,
                firstBeatSeconds: 0,
                lastBeatSeconds: totalDuration,
                durationSeconds: totalDuration
            )
        }

        let headFrames = min(totalFrames, Int((35.0 * sampleRate).rounded()))
        let headMono = try readMonoWindow(from: audioFile, startFrame: 0, frameCount: headFrames)

        var tailMono: [Float]?
        var tailOffsetSeconds: TimeInterval = 0
        if totalDuration > 45.0 {
            let tailFrames = min(totalFrames, Int((25.0 * sampleRate).rounded()))
            let tailStart = max(0, totalFrames - tailFrames)
            tailOffsetSeconds = Double(tailStart) / sampleRate
            tailMono = try readMonoWindow(from: audioFile, startFrame: tailStart, frameCount: tailFrames)
        }

        return Self.analyzeMonoSamples(
            headMono,
            sampleRate: sampleRate,
            totalDurationSeconds: totalDuration,
            tailSamples: tailMono,
            tailOffsetSeconds: tailOffsetSeconds
        )
    }

    /// Looks up cached BPM by `cacheKey` (verified by file revision); otherwise analyzes off the main actor and caches.
    public func analyzeAndCache(
        fileURL: URL,
        cacheKey: String? = nil,
        forceRescan: Bool = false
    ) async throws -> TrackBPMAnalysis {
        let resolvedKey = (cacheKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? fileURL.path
        let revision = audioFileRevision(fileURL)
        if !forceRescan, let revision, let cached = cache.analysis(forKey: resolvedKey),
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

    /// Pure in-memory onset-flux + autocorrelation BPM & beat-grid estimator (testable without disk I/O).
    public static func analyzeMonoSamples(
        _ samples: [Float],
        sampleRate: Double,
        totalDurationSeconds: TimeInterval? = nil,
        tailSamples: [Float]? = nil,
        tailOffsetSeconds: TimeInterval = 0
    ) -> TrackBPMAnalysis {
        let sr = max(8000.0, sampleRate)
        let windowDuration = Double(samples.count) / sr
        let duration = max(windowDuration, totalDurationSeconds ?? windowDuration)
        guard samples.count > Int(sr * 1.5) else {
            return TrackBPMAnalysis(
                bpm: 0,
                confidence: 0,
                firstBeatSeconds: 0,
                lastBeatSeconds: duration,
                durationSeconds: duration
            )
        }

        // ~10 ms hop -> ~100 Hz onset envelope
        let hopSize = max(128, Int((sr * 0.01).rounded()))
        let envRate = sr / Double(hopSize)
        let onset = computeOnsetEnvelope(samples: samples, hopSize: hopSize)
        guard onset.count >= 64 else {
            return TrackBPMAnalysis(
                bpm: 0,
                confidence: 0,
                firstBeatSeconds: 0,
                lastBeatSeconds: duration,
                durationSeconds: duration
            )
        }

        let minLag = max(2, Int(floor(envRate * 60.0 / maxBPM)))
        let maxLag = min(onset.count / 2 - 1, Int(ceil(envRate * 60.0 / minBPM)))
        guard minLag < maxLag else {
            return TrackBPMAnalysis(
                bpm: 0,
                confidence: 0,
                firstBeatSeconds: 0,
                lastBeatSeconds: duration,
                durationSeconds: duration
            )
        }

        var zeroLagEnergy: Float = 0
        vDSP_dotpr(onset, 1, onset, 1, &zeroLagEnergy, vDSP_Length(onset.count))
        guard zeroLagEnergy > 1e-8 else {
            return TrackBPMAnalysis(
                bpm: 0,
                confidence: 0,
                firstBeatSeconds: 0,
                lastBeatSeconds: duration,
                durationSeconds: duration
            )
        }
        let normZero = Double(zeroLagEnergy) / Double(onset.count)

        var acf = [Double](repeating: 0, count: maxLag + 2)
        onset.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for lag in 1...min(maxLag + 1, onset.count - 1) {
                let len = onset.count - lag
                var dot: Float = 0
                vDSP_dotpr(base, 1, base.advanced(by: lag), 1, &dot, vDSP_Length(len))
                acf[lag] = Double(dot) / Double(len)
            }
        }

        var bestLag = minLag
        var bestScore = -1.0
        for lag in minLag...maxLag {
            let bpm = 60.0 * envRate / Double(lag)
            // Gentle log-normal tempo prior centered around 120 BPM to resolve exact octave ambiguity (e.g. 60 vs 120).
            let octaveDist = log2(bpm / 120.0)
            let tempoPrior = exp(-0.5 * (octaveDist / 0.85) * (octaveDist / 0.85))
            var rawVal = acf[lag]
            let halfLag = lag / 2
            if halfLag >= minLag && acf[halfLag] > rawVal * 0.78 {
                // Penalize sub-harmonic (half-tempo) when double-tempo lag has equally strong onset periodicity.
                rawVal *= 0.72
            }
            let doubleLag = lag * 2
            let harmonicBoost = (doubleLag <= maxLag + 1) ? 0.25 * acf[doubleLag] : 0.0
            let score = (rawVal + harmonicBoost) * tempoPrior
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }

        // Parabolic peak interpolation around bestLag for sub-frame BPM accuracy.
        var refinedLag = Double(bestLag)
        if bestLag > minLag && bestLag < maxLag {
            let y0 = acf[bestLag - 1]
            let y1 = acf[bestLag]
            let y2 = acf[bestLag + 1]
            let denom = y0 - 2.0 * y1 + y2
            if abs(denom) > 1e-12 {
                let shift = 0.5 * (y0 - y2) / denom
                if shift.isFinite && abs(shift) <= 0.6 {
                    refinedLag += shift
                }
            }
        }

        let estimatedBPM = min(maxBPM, max(minBPM, 60.0 * envRate / refinedLag))
        let normalizedPeak = acf[bestLag] / max(1e-9, normZero)
        // Map normalized autocorrelation ratio to 0...1 confidence (click track ~0.8-1.0, noisy/beatless <0.25).
        let confidence = min(1.0, max(0.0, normalizedPeak * 1.65))

        let beatPeriodSeconds = 60.0 / estimatedBPM
        let firstBeat = estimateBeatAnchor(
            onset: onset,
            envRate: envRate,
            periodFrames: refinedLag,
            preferLast: false
        )

        let lastBeat: TimeInterval
        if let tailSamples, tailSamples.count > Int(sr * 1.5) {
            let tailOnset = computeOnsetEnvelope(samples: tailSamples, hopSize: hopSize)
            let localLast = estimateBeatAnchor(
                onset: tailOnset,
                envRate: envRate,
                periodFrames: refinedLag,
                preferLast: true
            )
            lastBeat = min(duration, max(firstBeat, tailOffsetSeconds + localLast))
        } else {
            let localLast = estimateBeatAnchor(
                onset: onset,
                envRate: envRate,
                periodFrames: refinedLag,
                preferLast: true
            )
            if duration > windowDuration + beatPeriodSeconds {
                let extraBeats = floor((duration - firstBeat) / beatPeriodSeconds)
                lastBeat = min(duration, firstBeat + max(0, extraBeats) * beatPeriodSeconds)
            } else {
                lastBeat = min(duration, max(firstBeat, localLast))
            }
        }

        return TrackBPMAnalysis(
            bpm: (estimatedBPM * 10.0).rounded() / 10.0,
            confidence: confidence,
            firstBeatSeconds: firstBeat,
            lastBeatSeconds: lastBeat,
            durationSeconds: duration
        )
    }

    private func readMonoWindow(from audioFile: AVAudioFile, startFrame: Int, frameCount: Int) throws -> [Float] {
        let format = audioFile.processingFormat
        let channelCount = max(1, Int(format.channelCount))
        audioFile.framePosition = AVAudioFramePosition(startFrame)

        var mono = [Float]()
        mono.reserveCapacity(frameCount)
        let chunkCapacity: AVAudioFrameCount = 16_384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkCapacity) else {
            return []
        }
        var tempMono = [Float](repeating: 0, count: Int(chunkCapacity))
        var scale = 1.0 / Float(channelCount)

        var remaining = frameCount
        while remaining > 0 && audioFile.framePosition < audioFile.length {
            let toRead = AVAudioFrameCount(min(Int(chunkCapacity), remaining))
            buffer.frameLength = 0
            try audioFile.read(into: buffer, frameCount: toRead)
            let framesRead = Int(buffer.frameLength)
            guard framesRead > 0, let floatData = buffer.floatChannelData else { break }

            if channelCount == 1 {
                mono.append(contentsOf: UnsafeBufferPointer(start: floatData[0], count: framesRead))
            } else {
                tempMono.withUnsafeMutableBufferPointer { dst in
                    guard let dstPtr = dst.baseAddress else { return }
                    memcpy(dstPtr, floatData[0], framesRead * MemoryLayout<Float>.size)
                    for ch in 1..<channelCount {
                        vDSP_vadd(dstPtr, 1, floatData[ch], 1, dstPtr, 1, vDSP_Length(framesRead))
                    }
                    vDSP_vsmul(dstPtr, 1, &scale, dstPtr, 1, vDSP_Length(framesRead))
                    mono.append(contentsOf: UnsafeBufferPointer(start: dstPtr, count: framesRead))
                }
            }
            remaining -= framesRead
        }
        return mono
    }

    private static func computeOnsetEnvelope(samples: [Float], hopSize: Int) -> [Float] {
        let winSize = hopSize * 2
        guard samples.count >= winSize else { return [] }
        let frameCount = (samples.count - winSize) / hopSize + 1
        var energies = [Float](repeating: 0, count: frameCount)
        let invWin = 1.0 / Float(winSize)

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<frameCount {
                var sumSq: Float = 0
                vDSP_svesq(base.advanced(by: i * hopSize), 1, &sumSq, vDSP_Length(winSize))
                energies[i] = sqrtf(max(0, sumSq * invWin))
            }
        }

        // Half-wave rectified first-order energy flux
        var flux = [Float](repeating: 0, count: frameCount)
        flux[0] = energies[0]
        for i in 1..<frameCount {
            let diff = energies[i] - energies[i - 1]
            flux[i] = diff > 0 ? diff : 0
        }

        // Adaptive local mean subtraction (~0.3s window)
        let radius = 15
        var onset = [Float](repeating: 0, count: frameCount)
        var runningSum: Float = 0
        var windowLo = 0
        var windowHi = 0
        for i in 0..<frameCount {
            let targetLo = max(0, i - radius)
            let targetHi = min(frameCount - 1, i + radius)
            while windowHi <= targetHi {
                runningSum += flux[windowHi]
                windowHi += 1
            }
            while windowLo < targetLo {
                runningSum -= flux[windowLo]
                windowLo += 1
            }
            let mean = runningSum / Float(max(1, windowHi - windowLo))
            let val = flux[i] - mean * 0.85
            onset[i] = val > 0 ? val : 0
        }
        return onset
    }

    private static func estimateBeatAnchor(
        onset: [Float],
        envRate: Double,
        periodFrames: Double,
        preferLast: Bool
    ) -> TimeInterval {
        let periodInt = max(2, Int(periodFrames.rounded()))
        guard onset.count > periodInt else { return 0 }

        var bestPhase = 0
        var bestPhaseScore: Float = -1
        for phase in 0..<periodInt {
            var score: Float = 0
            var pos = Double(phase)
            while Int(pos.rounded()) < onset.count {
                let idx = Int(pos.rounded())
                score += onset[idx]
                pos += periodFrames
            }
            if score > bestPhaseScore {
                bestPhaseScore = score
                bestPhase = phase
            }
        }

        let maxOnset = onset.max() ?? 0
        let activeThreshold = maxOnset * 0.15
        var gridPositions: [Double] = []
        var pos = Double(bestPhase)
        while Int(pos.rounded()) < onset.count {
            gridPositions.append(pos)
            pos += periodFrames
        }
        guard !gridPositions.isEmpty else { return 0 }

        if preferLast {
            for candidate in gridPositions.reversed() {
                let idx = Int(candidate.rounded())
                let lo = max(0, idx - 2)
                let hi = min(onset.count - 1, idx + 2)
                if onset[lo...hi].contains(where: { $0 >= activeThreshold }) {
                    return candidate / envRate
                }
            }
            return (gridPositions.last ?? 0) / envRate
        } else {
            for candidate in gridPositions {
                let idx = Int(candidate.rounded())
                let lo = max(0, idx - 2)
                let hi = min(onset.count - 1, idx + 2)
                if onset[lo...hi].contains(where: { $0 >= activeThreshold }) {
                    return candidate / envRate
                }
            }
            return (gridPositions.first ?? 0) / envRate
        }
    }
}

/// Calculated beat-aligned crossfade transition plan between an outgoing and incoming track.
public struct SmartDJCrossfadePlan: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let cueOutSeconds: TimeInterval
    public let cueInSeconds: TimeInterval
    public let overlapSeconds: TimeInterval
    public let alignedBeats: Int
    public let tempoRatio: Double
    public let compatibilityDescription: String

    public init(
        enabled: Bool,
        cueOutSeconds: TimeInterval,
        cueInSeconds: TimeInterval,
        overlapSeconds: TimeInterval,
        alignedBeats: Int = 0,
        tempoRatio: Double = 1.0,
        compatibilityDescription: String
    ) {
        self.enabled = enabled
        self.cueOutSeconds = max(0, cueOutSeconds.isFinite ? cueOutSeconds : 0)
        self.cueInSeconds = max(0, cueInSeconds.isFinite ? cueInSeconds : 0)
        self.overlapSeconds = max(0, overlapSeconds.isFinite ? overlapSeconds : 0)
        self.alignedBeats = max(0, alignedBeats)
        self.tempoRatio = (tempoRatio.isFinite && tempoRatio > 0) ? tempoRatio : 1.0
        self.compatibilityDescription = compatibilityDescription
    }
}

/// Computes musical bar-aligned (4-beat or 8-beat) Smart DJ crossfade transitions between consecutive tracks.
public enum SmartDJCrossfadePlanner {
    public static func plan(
        outgoing: TrackBPMAnalysis?,
        incoming: TrackBPMAnalysis?,
        defaultCrossfadeSeconds: TimeInterval = 4.0,
        enabled: Bool = true
    ) -> SmartDJCrossfadePlan {
        let safeDefault = max(0.0, min(12.0, defaultCrossfadeSeconds.isFinite ? defaultCrossfadeSeconds : 4.0))
        let outDuration = outgoing?.durationSeconds ?? 0

        guard enabled else {
            return SmartDJCrossfadePlan(
                enabled: false,
                cueOutSeconds: max(0, outDuration - safeDefault),
                cueInSeconds: 0,
                overlapSeconds: safeDefault,
                alignedBeats: 0,
                tempoRatio: 1.0,
                compatibilityDescription: "智能 DJ 混音未开启"
            )
        }

        guard let outgoing, outgoing.isReliable else {
            return SmartDJCrossfadePlan(
                enabled: true,
                cueOutSeconds: max(0, outDuration - safeDefault),
                cueInSeconds: 0,
                overlapSeconds: safeDefault,
                alignedBeats: 0,
                tempoRatio: 1.0,
                compatibilityDescription: "等待 BPM 检测完成 · 使用常规淡入淡出"
            )
        }

        let beatSec = outgoing.beatDurationSeconds
        let fourBeat = 4.0 * beatSec
        let eightBeat = 8.0 * beatSec
        let targetRef = max(2.0, safeDefault)
        let maxAllowedOverlap: TimeInterval = {
            var cap = 10.0
            if outgoing.durationSeconds > 4.0 {
                cap = min(cap, outgoing.durationSeconds * 0.35)
            }
            if let incoming, incoming.durationSeconds > 4.0 {
                cap = min(cap, incoming.durationSeconds * 0.35)
            }
            return max(1.0, cap)
        }()

        let chosenBeats: Int
        let rawOverlap: TimeInterval
        if eightBeat <= maxAllowedOverlap && abs(eightBeat - targetRef) <= abs(fourBeat - targetRef) {
            chosenBeats = 8
            rawOverlap = eightBeat
        } else if fourBeat <= maxAllowedOverlap {
            chosenBeats = 4
            rawOverlap = fourBeat
        } else {
            chosenBeats = 0
            rawOverlap = min(safeDefault, maxAllowedOverlap)
        }

        let outAnchor = outgoing.lastBeatSeconds > rawOverlap ? outgoing.lastBeatSeconds : outgoing.durationSeconds
        let cueOut = max(0, outAnchor - rawOverlap)

        guard let incoming, incoming.isReliable else {
            let barsText = chosenBeats == 8 ? "2 小节 (8 拍)" : (chosenBeats == 4 ? "1 小节 (4 拍)" : "常规")
            return SmartDJCrossfadePlan(
                enabled: true,
                cueOutSeconds: cueOut,
                cueInSeconds: 0,
                overlapSeconds: rawOverlap,
                alignedBeats: chosenBeats,
                tempoRatio: 1.0,
                compatibilityDescription: "按当前曲目 \(Int(outgoing.bpm.rounded())) BPM 对齐 \(barsText) 淡出"
            )
        }

        // Compare raw ratio plus half/double-time octave equivalents.
        let directRatio = incoming.bpm / outgoing.bpm
        let candidates: [(ratio: Double, isOctaveMatch: Bool)] = [
            (directRatio, false),
            (directRatio * 2.0, true),
            (directRatio * 0.5, true)
        ]
        let bestMatch = candidates.min(by: { abs($0.ratio - 1.0) < abs($1.ratio - 1.0) }) ?? (directRatio, false)
        let delta = abs(bestMatch.ratio - 1.0)
        let cueIn = max(0, min(incoming.firstBeatSeconds, max(0, incoming.durationSeconds - rawOverlap)))

        if delta <= 0.08 && chosenBeats > 0 {
            let pct = (bestMatch.ratio - 1.0) * 100.0
            let barsLabel = chosenBeats == 8 ? "8 拍 (2 小节)" : "4 拍 (1 小节)"
            let desc: String
            if delta <= 0.02 {
                desc = bestMatch.isOctaveMatch
                    ? "半/倍速完美合拍 · \(barsLabel) 节拍对齐"
                    : "完美合拍 · \(barsLabel) 节拍对齐"
            } else {
                let signStr = String(format: "%+.1f%%", pct)
                desc = bestMatch.isOctaveMatch
                    ? "半/倍速相近 (\(signStr)) · \(barsLabel) 混音"
                    : "节奏相近 (\(signStr)) · \(barsLabel) 混音"
            }
            return SmartDJCrossfadePlan(
                enabled: true,
                cueOutSeconds: cueOut,
                cueInSeconds: cueIn,
                overlapSeconds: rawOverlap,
                alignedBeats: chosenBeats,
                tempoRatio: bestMatch.ratio,
                compatibilityDescription: desc
            )
        } else {
            let fallbackOverlap = chosenBeats > 0 ? fourBeat : safeDefault
            let fallbackCueOut = max(0, outAnchor - fallbackOverlap)
            return SmartDJCrossfadePlan(
                enabled: true,
                cueOutSeconds: fallbackCueOut,
                cueInSeconds: cueIn,
                overlapSeconds: min(fallbackOverlap, maxAllowedOverlap),
                alignedBeats: chosenBeats > 0 ? 4 : 0,
                tempoRatio: bestMatch.ratio,
                compatibilityDescription: String(
                    format: "BPM 跨度较大 (%.0f → %.0f) · 乐句柔和过渡",
                    outgoing.bpm,
                    incoming.bpm
                )
            )
        }
    }
}
