import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation

/// Phase of the A-B repeat loop state machine.
public enum ABRepeatPhase: Equatable, Sendable {
    case idle
    case markASet(start: TimeInterval)
    case looping(start: TimeInterval, end: TimeInterval, completedLoops: Int, maxLoops: Int?)
}

/// Snapshot of the A-B repeat state.
public struct ABRepeatState: Equatable, Sendable {
    public var phase: ABRepeatPhase
    public var minLoopDuration: TimeInterval

    public init(phase: ABRepeatPhase = .idle, minLoopDuration: TimeInterval = 0.5) {
        self.phase = phase
        self.minLoopDuration = max(0.1, minLoopDuration)
    }

    public var isActive: Bool {
        if case .idle = phase { return false }
        return true
    }

    public var isLooping: Bool {
        if case .looping = phase { return true }
        return false
    }

    public var startTime: TimeInterval? {
        switch phase {
        case .idle: return nil
        case .markASet(let start): return start
        case .looping(let start, _, _, _): return start
        }
    }

    public var endTime: TimeInterval? {
        switch phase {
        case .looping(_, let end, _, _): return end
        default: return nil
        }
    }

    public var completedLoops: Int {
        switch phase {
        case .looping(_, _, let count, _): return count
        default: return 0
        }
    }

    public var maxLoops: Int? {
        switch phase {
        case .looping(_, _, _, let maxLoops): return maxLoops
        default: return nil
        }
    }

    /// Bridges cleanly into `AudioPlayerService.abLoop` (`ABLoopRange`).
    public var asABLoopRange: ABLoopRange? {
        switch phase {
        case .idle:
            return nil
        case .markASet(let start):
            return ABLoopRange(start: start, end: nil)
        case .looping(let start, let end, _, _):
            return ABLoopRange(start: start, end: end)
        }
    }
}

/// Playback action emitted by `ABRepeatStateMachine.evaluatePlaybackTime(_:)`.
public enum ABRepeatAction: Equatable, Sendable {
    case none
    case seekTo(TimeInterval)
    case completedAllLoops
}

/// Deterministic, value-type A-B repeat state machine with loop counting, micro-nudging, and seek hysteresis.
public struct ABRepeatStateMachine: Equatable, Sendable {
    public private(set) var state: ABRepeatState
    private var awaitingLoopSeekReset: Bool = false

    public init(minLoopDuration: TimeInterval = 0.5) {
        self.state = ABRepeatState(phase: .idle, minLoopDuration: minLoopDuration)
    }

    public mutating func markA(at time: TimeInterval) {
        let clamped = max(0, time.isFinite ? time : 0)
        awaitingLoopSeekReset = false
        if case .looping(_, let end, _, let maxLoops) = state.phase,
           end - clamped >= state.minLoopDuration {
            state.phase = .looping(start: clamped, end: end, completedLoops: 0, maxLoops: maxLoops)
        } else {
            state.phase = .markASet(start: clamped)
        }
    }

    @discardableResult
    public mutating func markB(at time: TimeInterval, maxLoops: Int? = nil) -> Bool {
        let clamped = max(0, time.isFinite ? time : 0)
        guard let start = state.startTime else { return false }
        guard clamped - start >= state.minLoopDuration else { return false }
        let normalizedMax = maxLoops.flatMap { $0 > 0 ? $0 : nil }
        let existingMax = state.maxLoops
        awaitingLoopSeekReset = false
        state.phase = .looping(
            start: start,
            end: clamped,
            completedLoops: 0,
            maxLoops: normalizedMax ?? existingMax
        )
        return true
    }

    @discardableResult
    public mutating func setRange(
        start: TimeInterval,
        end: TimeInterval,
        maxLoops: Int? = nil
    ) -> Bool {
        let s = max(0, start.isFinite ? start : 0)
        let e = max(0, end.isFinite ? end : 0)
        let lo = min(s, e)
        let hi = max(s, e)
        guard hi - lo >= state.minLoopDuration else { return false }
        let normalizedMax = maxLoops.flatMap { $0 > 0 ? $0 : nil }
        awaitingLoopSeekReset = false
        state.phase = .looping(start: lo, end: hi, completedLoops: 0, maxLoops: normalizedMax)
        return true
    }

    /// Single-button cycle: idle -> mark A -> mark B (looping) -> idle.
    @discardableResult
    public mutating func cycle(at currentTime: TimeInterval) -> ABRepeatPhase {
        let t = max(0, currentTime.isFinite ? currentTime : 0)
        switch state.phase {
        case .idle:
            markA(at: t)
        case .markASet:
            if !markB(at: t) {
                reset()
            }
        case .looping:
            reset()
        }
        return state.phase
    }

    public mutating func nudgeA(by delta: TimeInterval, trackDuration: TimeInterval) {
        let maxBound = trackDuration > 0 ? trackDuration : .greatestFiniteMagnitude
        switch state.phase {
        case .idle:
            break
        case .markASet(let start):
            let next = min(maxBound, max(0, start + delta))
            state.phase = .markASet(start: next)
        case .looping(let start, let end, let count, let maxLoops):
            let next = min(end - state.minLoopDuration, max(0, start + delta))
            state.phase = .looping(start: next, end: end, completedLoops: count, maxLoops: maxLoops)
        }
    }

    public mutating func nudgeB(by delta: TimeInterval, trackDuration: TimeInterval) {
        let maxBound = trackDuration > 0 ? trackDuration : .greatestFiniteMagnitude
        guard case .looping(let start, let end, let count, let maxLoops) = state.phase else { return }
        let next = min(maxBound, max(start + state.minLoopDuration, end + delta))
        state.phase = .looping(start: start, end: next, completedLoops: count, maxLoops: maxLoops)
    }

    public mutating func setMaxLoops(_ maxLoops: Int?) {
        guard case .looping(let start, let end, let count, _) = state.phase else { return }
        let normalized = maxLoops.flatMap { $0 > 0 ? $0 : nil }
        state.phase = .looping(start: start, end: end, completedLoops: count, maxLoops: normalized)
    }

    public mutating func reset() {
        awaitingLoopSeekReset = false
        state.phase = .idle
    }

    public mutating func confirmSeekCompleted() {
        awaitingLoopSeekReset = false
    }

    /// Evaluates current playback timestamp against the active loop range and returns the action to take.
    public mutating func evaluatePlaybackTime(_ currentTime: TimeInterval) -> ABRepeatAction {
        guard case .looping(let start, let end, let completed, let maxLoops) = state.phase else {
            return .none
        }
        guard currentTime.isFinite else { return .none }

        if awaitingLoopSeekReset {
            if currentTime < end - 0.15 {
                awaitingLoopSeekReset = false
            } else {
                return .none
            }
        }

        if currentTime >= end {
            let nextCount = completed + 1
            if let maxLoops, nextCount >= maxLoops {
                reset()
                return .completedAllLoops
            }
            awaitingLoopSeekReset = true
            state.phase = .looping(start: start, end: end, completedLoops: nextCount, maxLoops: maxLoops)
            return .seekTo(start)
        }
        return .none
    }
}

// MARK: - Chorus Peak Detection (`vDSP` RMS Sliding-Window Energy Envelope)

/// Configuration parameters for energy-envelope chorus peak detection.
public struct ChorusDetectorConfig: Equatable, Sendable {
    public var frameWindowSeconds: TimeInterval
    public var hopSeconds: TimeInterval
    public var chorusWindowSeconds: TimeInterval
    public var introSkipFraction: Double
    public var outroSkipFraction: Double
    public var envelopePointCount: Int

    public init(
        frameWindowSeconds: TimeInterval = 0.5,
        hopSeconds: TimeInterval = 0.25,
        chorusWindowSeconds: TimeInterval = 18.0,
        introSkipFraction: Double = 0.10,
        outroSkipFraction: Double = 0.08,
        envelopePointCount: Int = 96
    ) {
        self.frameWindowSeconds = max(0.1, frameWindowSeconds)
        self.hopSeconds = max(0.05, hopSeconds)
        self.chorusWindowSeconds = max(2.0, chorusWindowSeconds)
        self.introSkipFraction = min(0.35, max(0.0, introSkipFraction))
        self.outroSkipFraction = min(0.35, max(0.0, outroSkipFraction))
        self.envelopePointCount = max(16, min(256, envelopePointCount))
    }
}

/// Detected highest-energy chorus/climax segment of a track, plus downsampled RMS envelope for UI plotting.
public struct ChorusSection: Codable, Equatable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let peakTime: TimeInterval
    public let peakEnergyDB: Double
    public let averageEnergyDB: Double
    public let confidence: Double
    public let trackDurationSeconds: TimeInterval
    public let envelopeNormalized: [Float]

    public init(
        startTime: TimeInterval,
        endTime: TimeInterval,
        peakTime: TimeInterval,
        peakEnergyDB: Double,
        averageEnergyDB: Double,
        confidence: Double,
        trackDurationSeconds: TimeInterval,
        envelopeNormalized: [Float]
    ) {
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime, endTime)
        self.peakTime = min(self.endTime, max(self.startTime, peakTime))
        self.peakEnergyDB = peakEnergyDB
        self.averageEnergyDB = averageEnergyDB
        self.confidence = min(1.0, max(0.0, confidence))
        self.trackDurationSeconds = max(0, trackDurationSeconds)
        self.envelopeNormalized = envelopeNormalized
    }

    public var duration: TimeInterval {
        max(0, endTime - startTime)
    }
}

/// Detects the musical chorus / climax peak using `vDSP` RMS sliding-window energy envelopes.
public enum ChorusPeakDetector: Sendable {
    /// Analyzes mono Float32 PCM samples in memory using `vDSP_rmsqv` + sliding window accumulation.
    public static func detect(
        samples: [Float],
        sampleRate: Double,
        config: ChorusDetectorConfig = .init()
    ) -> ChorusSection? {
        let sr = max(8000.0, sampleRate)
        guard !samples.isEmpty else { return nil }
        let totalDuration = Double(samples.count) / sr
        guard totalDuration >= 1.0 else { return nil }

        let windowSamples = max(64, Int((config.frameWindowSeconds * sr).rounded()))
        let hopSamples = max(32, Int((config.hopSeconds * sr).rounded()))
        guard samples.count >= windowSamples else { return nil }

        let frameCount = 1 + (samples.count - windowSamples) / hopSamples
        var frameRMS = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for i in 0..<frameCount {
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: i * hopSamples), 1, &rms, vDSP_Length(windowSamples))
                frameRMS[i] = rms
            }
        }

        return evaluateEnvelope(
            frameRMS: frameRMS,
            hopSeconds: Double(hopSamples) / sr,
            frameWindowSeconds: Double(windowSamples) / sr,
            trackDuration: totalDuration,
            config: config
        )
    }

    /// Streams an `AVAudioFile` in chunks to compute its mono RMS envelope without loading the full waveform into RAM.
    public static func detect(
        fileURL: URL,
        config: ChorusDetectorConfig = .init()
    ) throws -> ChorusSection? {
        let audioFile = try AVAudioFile(forReading: fileURL)
        let format = audioFile.processingFormat
        let sr = max(8000.0, format.sampleRate)
        let channelCount = max(1, Int(format.channelCount))
        let totalFrames = Int(audioFile.length)
        let totalDuration = Double(totalFrames) / sr
        guard totalFrames > 0, totalDuration >= 1.0 else { return nil }

        let hopSamples = max(32, Int((config.hopSeconds * sr).rounded()))
        let chunkFrames: AVAudioFrameCount = 16_384
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else {
            return nil
        }

        // Accumulate non-overlapping hop RMS energies on the fly, then smooth into frameWindowSeconds.
        var hopEnergies: [Float] = []
        hopEnergies.reserveCapacity(max(1, totalFrames / hopSamples + 1))
        var monoChunk = [Float](repeating: 0, count: Int(chunkFrames))
        var currentHopSqSum: Double = 0
        var currentHopFrames: Int = 0

        while audioFile.framePosition < audioFile.length {
            pcmBuffer.frameLength = 0
            try audioFile.read(into: pcmBuffer, frameCount: chunkFrames)
            let framesRead = Int(pcmBuffer.frameLength)
            guard framesRead > 0, let channelData = pcmBuffer.floatChannelData else { break }

            // Downmix channels to mono using vDSP.
            if channelCount == 1 {
                memcpy(&monoChunk, channelData[0], framesRead * MemoryLayout<Float>.size)
            } else {
                vDSP_vadd(channelData[0], 1, channelData[1], 1, &monoChunk, 1, vDSP_Length(framesRead))
                var scale: Float = 0.5
                if channelCount > 2 {
                    for c in 2..<channelCount {
                        vDSP_vadd(monoChunk, 1, channelData[c], 1, &monoChunk, 1, vDSP_Length(framesRead))
                    }
                    scale = 1.0 / Float(channelCount)
                }
                vDSP_vsmul(monoChunk, 1, &scale, &monoChunk, 1, vDSP_Length(framesRead))
            }

            var cursor = 0
            while cursor < framesRead {
                let remaining = hopSamples - currentHopFrames
                let take = min(remaining, framesRead - cursor)
                var sqSum: Float = 0
                monoChunk.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    vDSP_svesq(base.advanced(by: cursor), 1, &sqSum, vDSP_Length(take))
                }
                currentHopSqSum += Double(sqSum)
                currentHopFrames += take
                cursor += take

                if currentHopFrames >= hopSamples {
                    hopEnergies.append(Float(sqrt(currentHopSqSum / Double(currentHopFrames))))
                    currentHopSqSum = 0
                    currentHopFrames = 0
                }
            }
        }
        if currentHopFrames >= hopSamples / 2 {
            hopEnergies.append(Float(sqrt(currentHopSqSum / Double(currentHopFrames))))
        }

        // Smooth consecutive hops to match frameWindowSeconds.
        let smoothSpan = max(1, Int((config.frameWindowSeconds / config.hopSeconds).rounded()))
        let frameRMS: [Float]
        if smoothSpan > 1 && hopEnergies.count >= smoothSpan {
            var smoothed = [Float](repeating: 0, count: hopEnergies.count - smoothSpan + 1)
            vDSP_vswsum(hopEnergies, 1, &smoothed, 1, vDSP_Length(smoothed.count), vDSP_Length(smoothSpan))
            var invSpan = 1.0 / Float(smoothSpan)
            vDSP_vsmul(smoothed, 1, &invSpan, &smoothed, 1, vDSP_Length(smoothed.count))
            frameRMS = smoothed
        } else {
            frameRMS = hopEnergies
        }

        return evaluateEnvelope(
            frameRMS: frameRMS,
            hopSeconds: Double(hopSamples) / sr,
            frameWindowSeconds: Double(smoothSpan * hopSamples) / sr,
            trackDuration: totalDuration,
            config: config
        )
    }

    /// Runs `AVAudioFile` chorus detection asynchronously off the main actor.
    public static func detectAsync(
        fileURL: URL,
        config: ChorusDetectorConfig = .init()
    ) async throws -> ChorusSection? {
        try await Task.detached(priority: .userInitiated) {
            try detect(fileURL: fileURL, config: config)
        }.value
    }

    // MARK: - Envelope Evaluation

    private static func evaluateEnvelope(
        frameRMS: [Float],
        hopSeconds: TimeInterval,
        frameWindowSeconds: TimeInterval,
        trackDuration: TimeInterval,
        config: ChorusDetectorConfig
    ) -> ChorusSection? {
        guard !frameRMS.isEmpty else { return nil }

        var maxRMS: Float = 0
        vDSP_maxv(frameRMS, 1, &maxRMS, vDSP_Length(frameRMS.count))
        guard maxRMS > 1e-5 else { return nil }

        // Adaptive chorus window for shorter clips.
        let effectiveChorusDuration = min(
            config.chorusWindowSeconds,
            max(2.0, trackDuration * 0.35)
        )
        let chorusFrames = max(1, min(frameRMS.count, Int((effectiveChorusDuration / hopSeconds).rounded())))

        // Compute sliding-window sum of RMS energy via Accelerate vDSP_vswsum.
        let candidateCount = max(1, frameRMS.count - chorusFrames + 1)
        var windowSums = [Float](repeating: 0, count: candidateCount)
        vDSP_vswsum(frameRMS, 1, &windowSums, 1, vDSP_Length(candidateCount), vDSP_Length(chorusFrames))
        var invWindow = 1.0 / Float(chorusFrames)
        vDSP_vsmul(windowSums, 1, &invWindow, &windowSums, 1, vDSP_Length(candidateCount))

        // Skip intro/outro edges on full-length tracks (>= 25s) to avoid intro transients or final fadeouts.
        let applyEdgeMargins = trackDuration >= 25.0 && candidateCount > 10
        let startIdx = applyEdgeMargins ? min(candidateCount - 1, Int(Double(candidateCount) * config.introSkipFraction)) : 0
        let endIdx = applyEdgeMargins ? max(startIdx, candidateCount - 1 - Int(Double(candidateCount) * config.outroSkipFraction)) : (candidateCount - 1)

        var bestIdx = startIdx
        var bestScore: Float = -1
        for i in startIdx...endIdx {
            if windowSums[i] > bestScore {
                bestScore = windowSums[i]
                bestIdx = i
            }
        }

        // Find exact local energy peak inside the winning chorus plateau.
        let windowEndFrame = min(frameRMS.count, bestIdx + chorusFrames)
        var localPeakFrame = bestIdx
        var localPeakRMS: Float = 0
        for f in bestIdx..<windowEndFrame {
            if frameRMS[f] > localPeakRMS {
                localPeakRMS = frameRMS[f]
                localPeakFrame = f
            }
        }

        let startTime = Double(bestIdx) * hopSeconds
        let endTime = min(trackDuration, startTime + effectiveChorusDuration)
        let peakTime = min(endTime, max(startTime, Double(localPeakFrame) * hopSeconds + frameWindowSeconds * 0.5))

        // Confidence: how distinctly the chorus energy rises above the median track energy.
        let sortedRMS = frameRMS.sorted()
        let medianRMS = max(1e-5, sortedRMS[sortedRMS.count / 2])
        let contrastRatio = Double(bestScore / medianRMS)
        // Contrast 1.0 -> 0.11 confidence; contrast >= 2.2 -> ~1.0 confidence.
        let confidence = min(1.0, max(0.0, (contrastRatio - 0.85) / 1.35))

        let peakDB = 20.0 * log10(Double(max(localPeakRMS, 1e-6)))
        let avgDB = 20.0 * log10(Double(max(bestScore, 1e-6)))
        let downsampled = downsampleNormalized(frameRMS, maxRMS: maxRMS, targetCount: config.envelopePointCount)

        return ChorusSection(
            startTime: startTime,
            endTime: endTime,
            peakTime: peakTime,
            peakEnergyDB: peakDB,
            averageEnergyDB: avgDB,
            confidence: confidence,
            trackDurationSeconds: trackDuration,
            envelopeNormalized: downsampled
        )
    }

    private static func downsampleNormalized(_ values: [Float], maxRMS: Float, targetCount: Int) -> [Float] {
        guard !values.isEmpty, maxRMS > 0 else { return [] }
        let count = max(1, targetCount)
        if values.count <= count {
            return values.map { min(1.0, max(0.0, $0 / maxRMS)) }
        }
        var result = [Float](repeating: 0, count: count)
        let stride = Double(values.count) / Double(count)
        for i in 0..<count {
            let lo = Int(Double(i) * stride)
            let hi = max(lo + 1, min(values.count, Int(Double(i + 1) * stride)))
            var peak: Float = 0
            for j in lo..<hi {
                if values[j] > peak { peak = values[j] }
            }
            result[i] = min(1.0, max(0.0, peak / maxRMS))
        }
        return result
    }
}

// MARK: - Observable Coordinator for SwiftUI & Player Integration

@Observable
@MainActor
public final class ABRepeatAndChorusEngine {
    public private(set) var abMachine = ABRepeatStateMachine()
    public private(set) var detectedChorus: ChorusSection?
    public private(set) var isAnalyzingChorus: Bool = false
    public private(set) var analysisError: String?
    public private(set) var analyzedTrackKey: String?

    private var chorusTask: Task<Void, Never>?

    public init() {}

    public var abState: ABRepeatState { abMachine.state }

    public func markA(at time: TimeInterval) {
        abMachine.markA(at: time)
    }

    @discardableResult
    public func markB(at time: TimeInterval, maxLoops: Int? = nil) -> Bool {
        abMachine.markB(at: time, maxLoops: maxLoops)
    }

    @discardableResult
    public func setABRange(start: TimeInterval, end: TimeInterval, maxLoops: Int? = nil) -> Bool {
        abMachine.setRange(start: start, end: end, maxLoops: maxLoops)
    }

    @discardableResult
    public func cycleAB(at currentTime: TimeInterval) -> ABRepeatPhase {
        abMachine.cycle(at: currentTime)
    }

    public func nudgeA(by delta: TimeInterval, trackDuration: TimeInterval) {
        abMachine.nudgeA(by: delta, trackDuration: trackDuration)
    }

    public func nudgeB(by delta: TimeInterval, trackDuration: TimeInterval) {
        abMachine.nudgeB(by: delta, trackDuration: trackDuration)
    }

    public func setMaxLoops(_ maxLoops: Int?) {
        abMachine.setMaxLoops(maxLoops)
    }

    public func clearAB() {
        abMachine.reset()
    }

    func confirmSeekCompleted() {
        abMachine.confirmSeekCompleted()
    }

    public func onPlaybackTick(_ currentTime: TimeInterval) -> ABRepeatAction {
        abMachine.evaluatePlaybackTime(currentTime)
    }

    public func resetForNewTrack() {
        chorusTask?.cancel()
        chorusTask = nil
        abMachine.reset()
        detectedChorus = nil
        isAnalyzingChorus = false
        analysisError = nil
        analyzedTrackKey = nil
    }

    public func analyzeChorus(
        fileURL: URL,
        trackKey: String? = nil,
        config: ChorusDetectorConfig = .init()
    ) async {
        chorusTask?.cancel()
        isAnalyzingChorus = true
        analysisError = nil
        let key = trackKey ?? fileURL.path
        let task = Task<ChorusSection?, Error> {
            try await ChorusPeakDetector.detectAsync(fileURL: fileURL, config: config)
        }
        chorusTask = Task {
            do {
                let result = try await task.value
                guard !Task.isCancelled else { return }
                self.detectedChorus = result
                self.analyzedTrackKey = key
                if result == nil {
                    self.analysisError = "音频过短或能量过低，未能定位副歌片段"
                }
            } catch is CancellationError {
                return
            } catch {
                self.analysisError = error.localizedDescription
            }
            self.isAnalyzingChorus = false
        }
        await chorusTask?.value
    }

    @discardableResult
    public func applyDetectedChorusAsABLoop(maxLoops: Int? = nil) -> Bool {
        guard let chorus = detectedChorus else { return false }
        return abMachine.setRange(start: chorus.startTime, end: chorus.endTime, maxLoops: maxLoops)
    }
}
