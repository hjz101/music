import Accelerate
import AVFoundation
import Darwin
import Foundation
import MusicCore
import Observation
import os

/// Real-time lock-guarded peak meter storage written from audio render taps and read on MainActor.
private final class StemsMeterBridge: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var rawPeaks: [Float] = [0, 0, 0, 0]

    init() {
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func writePeak(_ value: Float, at index: Int) {
        guard (0..<4).contains(index) else { return }
        if os_unfair_lock_trylock(lockPtr) {
            rawPeaks[index] = max(rawPeaks[index] * 0.65, value)
            os_unfair_lock_unlock(lockPtr)
        }
    }

    func consumePeaks() -> [Float] {
        os_unfair_lock_lock(lockPtr)
        let snapshot = rawPeaks
        for i in 0..<4 {
            rawPeaks[i] *= 0.72
        }
        os_unfair_lock_unlock(lockPtr)
        return snapshot
    }

    func reset() {
        os_unfair_lock_lock(lockPtr)
        rawPeaks = [0, 0, 0, 0]
        os_unfair_lock_unlock(lockPtr)
    }
}

/// 4-Track sample-accurate synchronized `AVAudioEngine` stems player.
/// Attaches 4 `AVAudioPlayerNode`s to one `mainMixerNode` and schedules all 4 at the exact same `AVAudioTime`.
@Observable
@MainActor
final class FourTrackStemsPlayer {
    private(set) var loadedBundle: SeparatedStemsBundle?
    private(set) var isPlaying: Bool = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var meterLevels: [StemTrackKind: Float] = [
        .vocals: 0,
        .drums: 0,
        .bass: 0,
        .other: 0
    ]
    private(set) var lastError: String?

    var mixerState: StemsMixerState = .original {
        didSet { applyMixerState(mixerState) }
    }

    private var engine: AVAudioEngine?
    private var playerNodes: [StemTrackKind: AVAudioPlayerNode] = [:]
    private var audioFiles: [StemTrackKind: AVAudioFile] = [:]
    private let meterBridge = StemsMeterBridge()

    private var seekBaseTime: TimeInterval = 0
    private var playbackGeneration: UInt64 = 0
    private var pollTask: Task<Void, Never>?

    private static let orderedKinds: [StemTrackKind] = StemTrackKind.allCases

    func load(bundle: SeparatedStemsBundle) throws {
        stop()
        lastError = nil

        var openedFiles: [StemTrackKind: AVAudioFile] = [:]
        var maxDuration: TimeInterval = 0

        for kind in Self.orderedKinds {
            guard let url = bundle.stemFileURLs[kind] else {
                throw StemsSeparationError.missingStemDownload(kind)
            }
            let file = try AVAudioFile(forReading: url)
            openedFiles[kind] = file
            if file.processingFormat.sampleRate > 0 {
                let d = Double(file.length) / file.processingFormat.sampleRate
                maxDuration = max(maxDuration, d)
            }
        }

        let newEngine = AVAudioEngine()
        var newNodes: [StemTrackKind: AVAudioPlayerNode] = [:]
        let bridge = meterBridge

        for (index, kind) in Self.orderedKinds.enumerated() {
            guard let file = openedFiles[kind] else { continue }
            let node = AVAudioPlayerNode()
            newEngine.attach(node)
            newEngine.connect(node, to: newEngine.mainMixerNode, format: file.processingFormat)
            node.installTap(onBus: 0, bufferSize: 1024, format: file.processingFormat) { buffer, _ in
                guard let channelData = buffer.floatChannelData else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                var peakL: Float = 0
                vDSP_maxmgv(channelData[0], 1, &peakL, vDSP_Length(count))
                var peak = peakL
                if buffer.format.channelCount >= 2 {
                    var peakR: Float = 0
                    vDSP_maxmgv(channelData[1], 1, &peakR, vDSP_Length(count))
                    peak = max(peakL, peakR)
                }
                bridge.writePeak(min(1.0, peak), at: index)
            }
            newNodes[kind] = node
        }

        newEngine.prepare()
        self.engine = newEngine
        self.playerNodes = newNodes
        self.audioFiles = openedFiles
        self.loadedBundle = bundle
        self.duration = maxDuration > 0 ? maxDuration : bundle.durationSeconds
        self.currentTime = 0
        self.seekBaseTime = 0
        applyMixerState(mixerState)
    }

    func applyMixerState(_ state: StemsMixerState) {
        if mixerState != state {
            mixerState = state
            return
        }
        for kind in Self.orderedKinds {
            playerNodes[kind]?.volume = state.effectiveGain(for: kind)
        }
    }

    func play() {
        guard loadedBundle != nil else { return }
        if isPlaying { return }
        if duration > 0 && currentTime >= duration - 0.05 {
            currentTime = 0
            seekBaseTime = 0
        }
        startSynchronized(from: currentTime)
    }

    func pause() {
        guard isPlaying else { return }
        currentTime = computeLivePlaybackTime()
        seekBaseTime = currentTime
        playbackGeneration &+= 1
        for node in playerNodes.values {
            node.stop()
        }
        isPlaying = false
        stopPolling()
        zeroMeters()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func seek(to time: TimeInterval) {
        let clamped = min(max(0, time), max(0, duration))
        let shouldResume = isPlaying
        playbackGeneration &+= 1
        for node in playerNodes.values {
            node.stop()
        }
        currentTime = clamped
        seekBaseTime = clamped
        if shouldResume {
            startSynchronized(from: clamped)
        }
    }

    func stop() {
        playbackGeneration &+= 1
        stopPolling()
        for node in playerNodes.values {
            node.stop()
            node.removeTap(onBus: 0)
        }
        engine?.stop()
        engine = nil
        playerNodes.removeAll()
        audioFiles.removeAll()
        loadedBundle = nil
        duration = 0
        isPlaying = false
        currentTime = 0
        seekBaseTime = 0
        zeroMeters()
    }

    // MARK: - Sample-Accurate Scheduling

    private func startSynchronized(from time: TimeInterval) {
        guard let engine else { return }
        lastError = nil

        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            #endif

            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            lastError = "音频引擎启动失败：\(error.localizedDescription)"
            isPlaying = false
            return
        }

        playbackGeneration &+= 1
        let activeGeneration = playbackGeneration
        let clampedTime = min(max(0, time), max(0, duration))
        seekBaseTime = clampedTime
        currentTime = clampedTime

        var scheduledAny = false
        for (idx, kind) in Self.orderedKinds.enumerated() {
            guard let node = playerNodes[kind], let file = audioFiles[kind] else { continue }
            node.stop()
            node.volume = mixerState.effectiveGain(for: kind)

            let sampleRate = file.processingFormat.sampleRate
            let startFrame = min(file.length, AVAudioFramePosition((clampedTime * sampleRate).rounded()))
            let remainingFrames = file.length - startFrame
            guard remainingFrames > 0 else { continue }

            scheduledAny = true
            let isLeader = (idx == 0)
            node.scheduleSegment(
                file,
                startingFrame: startFrame,
                frameCount: AVAudioFrameCount(remainingFrames),
                at: nil
            ) { [weak self] in
                guard isLeader else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.playbackGeneration == activeGeneration else { return }
                    self.isPlaying = false
                    self.currentTime = self.duration
                    self.seekBaseTime = 0
                    self.stopPolling()
                    self.zeroMeters()
                }
            }
        }

        guard scheduledAny else {
            isPlaying = false
            return
        }

        // Lock all 4 player nodes to the exact same future AVAudioTime sample clock.
        let leadSeconds: Double = 0.045
        let sharedStartTime: AVAudioTime
        if let lastRender = engine.outputNode.lastRenderTime,
           lastRender.isSampleTimeValid,
           lastRender.sampleRate > 0 {
            let leadFrames = AVAudioFramePosition((leadSeconds * lastRender.sampleRate).rounded())
            sharedStartTime = AVAudioTime(
                sampleTime: lastRender.sampleTime + leadFrames,
                atRate: lastRender.sampleRate
            )
        } else {
            let nowSeconds = AVAudioTime.seconds(forHostTime: mach_absolute_time())
            sharedStartTime = AVAudioTime(
                hostTime: AVAudioTime.hostTime(forSeconds: nowSeconds + leadSeconds)
            )
        }

        for kind in Self.orderedKinds {
            playerNodes[kind]?.play(at: sharedStartTime)
        }

        isPlaying = true
        startPolling()
    }

    private func computeLivePlaybackTime() -> TimeInterval {
        guard let leaderNode = playerNodes[.vocals],
              let nodeTime = leaderNode.lastRenderTime,
              let playerTime = leaderNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else {
            return currentTime
        }
        let elapsed = Double(playerTime.sampleTime) / playerTime.sampleRate
        return min(duration, max(0, seekBaseTime + max(0, elapsed)))
    }

    private func startPolling() {
        stopPolling()
        pollTask = Task { @MainActor [weak self] in
            while let self, self.isPlaying, !Task.isCancelled {
                self.currentTime = self.computeLivePlaybackTime()
                let rawPeaks = self.meterBridge.consumePeaks()
                var nextMeters: [StemTrackKind: Float] = [:]
                for (idx, kind) in Self.orderedKinds.enumerated() {
                    let effectiveGain = self.mixerState.effectiveGain(for: kind)
                    let scaled = min(1.0, rawPeaks[idx] * min(1.3, effectiveGain))
                    let prev = self.meterLevels[kind] ?? 0
                    nextMeters[kind] = scaled > prev ? scaled : prev * 0.78
                }
                self.meterLevels = nextMeters
                try? await Task.sleep(for: .milliseconds(45))
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func zeroMeters() {
        meterBridge.reset()
        meterLevels = [.vocals: 0, .drums: 0, .bass: 0, .other: 0]
    }
}
