import Accelerate
import AVFoundation
import Darwin
import Foundation
import os

public struct AudioVisualizerSnapshot: Equatable, Sendable {
    public let bands: [Float]
    public let waveform: [Float]
    public let leftLevel: Float
    public let rightLevel: Float
    public let leftPeak: Float
    public let rightPeak: Float
    public let isSilent: Bool
    public let hasFreshSignal: Bool

    public init(
        bands: [Float],
        waveform: [Float],
        leftLevel: Float,
        rightLevel: Float,
        leftPeak: Float,
        rightPeak: Float,
        isSilent: Bool,
        hasFreshSignal: Bool = false
    ) {
        self.bands = bands
        self.waveform = waveform
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
        self.leftPeak = leftPeak
        self.rightPeak = rightPeak
        self.isSilent = isSilent
        self.hasFreshSignal = hasFreshSignal
    }

    public static func silent(bandCount: Int = 24, waveformCount: Int = 48) -> AudioVisualizerSnapshot {
        AudioVisualizerSnapshot(
            bands: Array(repeating: 0, count: bandCount),
            waveform: Array(repeating: 0, count: waveformCount),
            leftLevel: 0,
            rightLevel: 0,
            leftPeak: 0,
            rightPeak: 0,
            isSilent: true,
            hasFreshSignal: false
        )
    }
}

/// Real-time-safe boolean flag backed by a heap-allocated `os_unfair_lock_s` with guaranteed address stability.
final class RealtimeBoolFlag: @unchecked Sendable {
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private var flag: Bool

    init(_ initialValue: Bool = false) {
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
        self.flag = initialValue
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    func set(_ value: Bool) {
        os_unfair_lock_lock(lockPtr)
        flag = value
        os_unfair_lock_unlock(lockPtr)
    }

    func get() -> Bool {
        os_unfair_lock_lock(lockPtr)
        let v = flag
        os_unfair_lock_unlock(lockPtr)
        return v
    }

    /// Non-blocking read for audio render threads; returns `false` if contended.
    func tryGet() -> Bool {
        guard os_unfair_lock_trylock(lockPtr) else { return false }
        let v = flag
        os_unfair_lock_unlock(lockPtr)
        return v
    }
}

/// Thread-safe, fixed-size output sink shared between the real-time audio tap and the UI/silence-skip layer.
/// Stores 24-band FFT spectrum, 48-point oscilloscope waveform, stereo VU RMS/Peak levels, and silence state with zero RT allocations.
public final class AudioSpectrumSink: @unchecked Sendable {
    public let bandCount: Int
    public let waveformCount: Int
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private let buffer: UnsafeMutablePointer<Float>
    private let waveformBuffer: UnsafeMutablePointer<Float>
    private var leftLevel: Float = 0
    private var rightLevel: Float = 0
    private var leftPeak: Float = 0
    private var rightPeak: Float = 0
    private var isSilentFlag: Bool = true
    private var lastWriteNanos: UInt64 = 0

    public init(bandCount: Int = 24, waveformCount: Int = 48) {
        let safeCount = max(4, min(64, bandCount))
        let safeWave = max(16, min(128, waveformCount))
        self.bandCount = safeCount
        self.waveformCount = safeWave
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
        self.buffer = UnsafeMutablePointer<Float>.allocate(capacity: safeCount)
        self.buffer.initialize(repeating: 0, count: safeCount)
        self.waveformBuffer = UnsafeMutablePointer<Float>.allocate(capacity: safeWave)
        self.waveformBuffer.initialize(repeating: 0, count: safeWave)
    }

    deinit {
        buffer.deinitialize(count: bandCount)
        buffer.deallocate()
        waveformBuffer.deinitialize(count: waveformCount)
        waveformBuffer.deallocate()
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    /// Non-blocking write for real-time audio render threads (zero ObjC dispatch, zero heap allocation).
    public func write(bands: UnsafePointer<Float>, count: Int) {
        let copyCount = min(bandCount, count)
        guard copyCount > 0 else { return }
        guard os_unfair_lock_trylock(lockPtr) else { return }
        for i in 0..<copyCount {
            let v = bands[i]
            buffer[i] = v.isFinite ? min(1.0, max(0.0, v)) : 0.0
        }
        lastWriteNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        os_unfair_lock_unlock(lockPtr)
    }

    public func writeFull(
        bands: UnsafePointer<Float>,
        bandCount incomingBands: Int,
        waveform: UnsafePointer<Float>,
        waveformCount incomingWave: Int,
        leftLevel: Float,
        rightLevel: Float,
        leftPeak: Float,
        rightPeak: Float,
        isSilent: Bool
    ) {
        guard os_unfair_lock_trylock(lockPtr) else { return }
        let bCopy = min(bandCount, incomingBands)
        for i in 0..<bCopy {
            let v = bands[i]
            buffer[i] = v.isFinite ? min(1.0, max(0.0, v)) : 0.0
        }
        let wCopy = min(waveformCount, incomingWave)
        for i in 0..<wCopy {
            let v = waveform[i]
            waveformBuffer[i] = v.isFinite ? min(1.0, max(-1.0, v)) : 0.0
        }
        self.leftLevel = leftLevel.isFinite ? min(1.0, max(0.0, leftLevel)) : 0.0
        self.rightLevel = rightLevel.isFinite ? min(1.0, max(0.0, rightLevel)) : 0.0
        self.leftPeak = leftPeak.isFinite ? min(1.0, max(0.0, leftPeak)) : 0.0
        self.rightPeak = rightPeak.isFinite ? min(1.0, max(0.0, rightPeak)) : 0.0
        self.isSilentFlag = isSilent
        lastWriteNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        os_unfair_lock_unlock(lockPtr)
    }

    public func reset() {
        os_unfair_lock_lock(lockPtr)
        for i in 0..<bandCount { buffer[i] = 0 }
        for i in 0..<waveformCount { waveformBuffer[i] = 0 }
        leftLevel = 0
        rightLevel = 0
        leftPeak = 0
        rightPeak = 0
        isSilentFlag = true
        lastWriteNanos = 0
        os_unfair_lock_unlock(lockPtr)
    }

    /// Reads the latest normalized `[0, 1]` spectrum bars for UI rendering.
    public func snapshot(staleThresholdSeconds: TimeInterval = 0.25) -> [Float] {
        snapshotFull(staleThresholdSeconds: staleThresholdSeconds).bands
    }

    /// Reads spectrum bars, time-domain waveform, stereo VU levels, and silence state.
    public func snapshotFull(staleThresholdSeconds: TimeInterval = 0.25) -> AudioVisualizerSnapshot {
        var bandsOut = Array(repeating: Float(0), count: bandCount)
        var waveOut = Array(repeating: Float(0), count: waveformCount)
        var lLvl: Float = 0
        var rLvl: Float = 0
        var lPeak: Float = 0
        var rPeak: Float = 0
        var silent = true

        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let thresholdNanos = UInt64(max(0.0, staleThresholdSeconds) * 1_000_000_000)
        os_unfair_lock_lock(lockPtr)
        let isFresh = lastWriteNanos > 0 && now >= lastWriteNanos && (now - lastWriteNanos) <= thresholdNanos
        if isFresh {
            for i in 0..<bandCount { bandsOut[i] = buffer[i] }
            for i in 0..<waveformCount { waveOut[i] = waveformBuffer[i] }
            lLvl = leftLevel
            rLvl = rightLevel
            lPeak = leftPeak
            rPeak = rightPeak
            silent = isSilentFlag
        }
        os_unfair_lock_unlock(lockPtr)

        return AudioVisualizerSnapshot(
            bands: bandsOut,
            waveform: waveOut,
            leftLevel: lLvl,
            rightLevel: rLvl,
            leftPeak: lPeak,
            rightPeak: rPeak,
            isSilent: silent,
            hasFreshSignal: isFresh
        )
    }
}

/// Real-time-safe, zero-allocation `vDSP` FFT spectrum, oscilloscope waveform, stereo VU meter, and silence analyzer.
public final class AudioSpectrumAnalyzer: @unchecked Sendable {
    public static let fftSize = 512
    private static let log2n: vDSP_Length = 9 // 2^9 = 512
    private static let halfSize = fftSize / 2 // 256 bins
    private static let silenceRMSThreshold: Float = 0.0045 // ~ -47 dBFS

    public let sampleRate: Double
    public let bandCount: Int
    public let waveformCount: Int
    // Strong reference avoids weak-load ARC traffic and prevents deallocation on the audio render thread.
    private let sink: AudioSpectrumSink?

    private let fftSetup: FFTSetup?
    private let hannWindow: UnsafeMutablePointer<Float>
    private let monoBuffer: UnsafeMutablePointer<Float>
    private let windowedBuffer: UnsafeMutablePointer<Float>
    private let realBuffer: UnsafeMutablePointer<Float>
    private let imagBuffer: UnsafeMutablePointer<Float>
    private let magnitudes: UnsafeMutablePointer<Float>
    private let smoothedBands: UnsafeMutablePointer<Float>
    private let waveformOut: UnsafeMutablePointer<Float>
    private let bandLowerBins: UnsafeMutablePointer<Int>
    private let bandUpperBins: UnsafeMutablePointer<Int>
    private var smoothedLeftLevel: Float = 0
    private var smoothedRightLevel: Float = 0
    private var smoothedLeftPeak: Float = 0
    private var smoothedRightPeak: Float = 0

    public init(sampleRate: Double, bandCount: Int = 24, waveformCount: Int = 48, sink: AudioSpectrumSink? = nil) {
        let safeRate = sampleRate > 1000 ? sampleRate : 44100.0
        let safeBands = max(4, min(64, bandCount))
        let safeWave = max(16, min(128, sink?.waveformCount ?? waveformCount))
        self.sampleRate = safeRate
        self.bandCount = safeBands
        self.waveformCount = safeWave
        self.sink = sink
        self.fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))

        self.hannWindow = .allocate(capacity: Self.fftSize)
        self.hannWindow.initialize(repeating: 0, count: Self.fftSize)
        vDSP_hann_window(self.hannWindow, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))

        self.monoBuffer = .allocate(capacity: Self.fftSize)
        self.monoBuffer.initialize(repeating: 0, count: Self.fftSize)

        self.windowedBuffer = .allocate(capacity: Self.fftSize)
        self.windowedBuffer.initialize(repeating: 0, count: Self.fftSize)

        self.realBuffer = .allocate(capacity: Self.halfSize)
        self.realBuffer.initialize(repeating: 0, count: Self.halfSize)

        self.imagBuffer = .allocate(capacity: Self.halfSize)
        self.imagBuffer.initialize(repeating: 0, count: Self.halfSize)

        self.magnitudes = .allocate(capacity: Self.halfSize)
        self.magnitudes.initialize(repeating: 0, count: Self.halfSize)

        self.smoothedBands = .allocate(capacity: safeBands)
        self.smoothedBands.initialize(repeating: 0, count: safeBands)

        self.waveformOut = .allocate(capacity: safeWave)
        self.waveformOut.initialize(repeating: 0, count: safeWave)

        let ranges = Self.computeLogBandRanges(sampleRate: safeRate, bandCount: safeBands)
        self.bandLowerBins = .allocate(capacity: safeBands)
        self.bandUpperBins = .allocate(capacity: safeBands)
        for i in 0..<safeBands {
            self.bandLowerBins.advanced(by: i).initialize(to: ranges[i].lower)
            self.bandUpperBins.advanced(by: i).initialize(to: ranges[i].upper)
        }
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
        hannWindow.deinitialize(count: Self.fftSize)
        hannWindow.deallocate()
        monoBuffer.deinitialize(count: Self.fftSize)
        monoBuffer.deallocate()
        windowedBuffer.deinitialize(count: Self.fftSize)
        windowedBuffer.deallocate()
        realBuffer.deinitialize(count: Self.halfSize)
        realBuffer.deallocate()
        imagBuffer.deinitialize(count: Self.halfSize)
        imagBuffer.deallocate()
        magnitudes.deinitialize(count: Self.halfSize)
        magnitudes.deallocate()
        smoothedBands.deinitialize(count: bandCount)
        smoothedBands.deallocate()
        waveformOut.deinitialize(count: waveformCount)
        waveformOut.deallocate()
        bandLowerBins.deinitialize(count: bandCount)
        bandLowerBins.deallocate()
        bandUpperBins.deinitialize(count: bandCount)
        bandUpperBins.deallocate()
    }

    public func processNonInterleaved(bufferList: UnsafeMutableAudioBufferListPointer, frameCount: Int) {
        guard frameCount > 0, !bufferList.isEmpty else { return }
        let usableFrames = min(frameCount, Self.fftSize)

        let leftBuf = bufferList[0]
        guard let leftRaw = leftBuf.mData else { return }
        let leftMax = Int(leftBuf.mDataByteSize) / MemoryLayout<Float>.size
        let frames = min(usableFrames, leftMax)
        guard frames > 0 else { return }
        let left = leftRaw.assumingMemoryBound(to: Float.self)

        var sumSqL: Float = 0
        var sumSqR: Float = 0
        var peakL: Float = 0
        var peakR: Float = 0
        let countUsed: Int

        if bufferList.count >= 2, let rightRaw = bufferList[1].mData {
            let rightMax = Int(bufferList[1].mDataByteSize) / MemoryLayout<Float>.size
            let stereoFrames = min(frames, rightMax)
            countUsed = stereoFrames
            let right = rightRaw.assumingMemoryBound(to: Float.self)
            for i in 0..<stereoFrames {
                let l = left[i].isFinite ? left[i] : 0
                let r = right[i].isFinite ? right[i] : 0
                sumSqL += l * l
                sumSqR += r * r
                let absL = abs(l)
                let absR = abs(r)
                if absL > peakL { peakL = absL }
                if absR > peakR { peakR = absR }
                monoBuffer[i] = 0.5 * (l + r)
            }
            if stereoFrames < Self.fftSize {
                for i in stereoFrames..<Self.fftSize { monoBuffer[i] = 0 }
            }
        } else {
            countUsed = frames
            for i in 0..<frames {
                let s = left[i].isFinite ? left[i] : 0
                sumSqL += s * s
                let absS = abs(s)
                if absS > peakL { peakL = absS }
                monoBuffer[i] = s
            }
            sumSqR = sumSqL
            peakR = peakL
            if frames < Self.fftSize {
                for i in frames..<Self.fftSize { monoBuffer[i] = 0 }
            }
        }

        let invN = 1.0 / Float(max(1, countUsed))
        analyzePreparedMonoBuffer(
            usableFrames: countUsed,
            rmsL: sqrtf(sumSqL * invN),
            rmsR: sqrtf(sumSqR * invN),
            peakL: peakL,
            peakR: peakR
        )
    }

    public func processInterleaved(samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard frames > 0, channels > 0 else { return }
        let usableFrames = min(frames, Self.fftSize)
        var sumSqL: Float = 0
        var sumSqR: Float = 0
        var peakL: Float = 0
        var peakR: Float = 0

        if channels == 1 {
            for i in 0..<usableFrames {
                let s = samples[i].isFinite ? samples[i] : 0
                sumSqL += s * s
                let absS = abs(s)
                if absS > peakL { peakL = absS }
                monoBuffer[i] = s
            }
            sumSqR = sumSqL
            peakR = peakL
        } else {
            let inv = 1.0 / Float(channels)
            for f in 0..<usableFrames {
                let base = f * channels
                let l = samples[base].isFinite ? samples[base] : 0
                let r = samples[base + 1].isFinite ? samples[base + 1] : 0
                sumSqL += l * l
                sumSqR += r * r
                let absL = abs(l)
                let absR = abs(r)
                if absL > peakL { peakL = absL }
                if absR > peakR { peakR = absR }

                var sum: Float = l + r
                if channels > 2 {
                    for c in 2..<channels {
                        let s = samples[base + c]
                        if s.isFinite { sum += s }
                    }
                }
                monoBuffer[f] = sum * inv
            }
        }
        if usableFrames < Self.fftSize {
            for i in usableFrames..<Self.fftSize { monoBuffer[i] = 0 }
        }

        let invN = 1.0 / Float(max(1, usableFrames))
        analyzePreparedMonoBuffer(
            usableFrames: usableFrames,
            rmsL: sqrtf(sumSqL * invN),
            rmsR: sqrtf(sumSqR * invN),
            peakL: peakL,
            peakR: peakR
        )
    }

    public func processMonoSamples(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        let usable = min(count, Self.fftSize)
        var sumSq: Float = 0
        var peak: Float = 0
        for i in 0..<usable {
            let s = samples[i].isFinite ? samples[i] : 0
            sumSq += s * s
            let absS = abs(s)
            if absS > peak { peak = absS }
            monoBuffer[i] = s
        }
        if usable < Self.fftSize {
            for i in usable..<Self.fftSize { monoBuffer[i] = 0 }
        }
        let rms = sqrtf(sumSq / Float(max(1, usable)))
        analyzePreparedMonoBuffer(usableFrames: usable, rmsL: rms, rmsR: rms, peakL: peak, peakR: peak)
    }

    private func analyzePreparedMonoBuffer(
        usableFrames: Int,
        rmsL: Float,
        rmsR: Float,
        peakL: Float,
        peakR: Float
    ) {
        guard let fftSetup else { return }

        // Downsample time-domain waveform (zero allocation) before windowing modifies it.
        let srcFrames = max(1, usableFrames)
        for i in 0..<waveformCount {
            let idx = min(srcFrames - 1, (i * srcFrames) / waveformCount)
            waveformOut[i] = min(1.0, max(-1.0, monoBuffer[idx]))
        }

        // Convert L/R RMS & Peak to perceptual [0, 1] VU meter deflection (-48 dBFS .. 0 dBFS).
        let normL = Self.dbNormalized(rmsL)
        let normR = Self.dbNormalized(rmsR)
        let normPeakL = Self.dbNormalized(peakL)
        let normPeakR = Self.dbNormalized(peakR)

        smoothedLeftLevel += (normL > smoothedLeftLevel ? 0.55 : 0.18) * (normL - smoothedLeftLevel)
        smoothedRightLevel += (normR > smoothedRightLevel ? 0.55 : 0.18) * (normR - smoothedRightLevel)
        smoothedLeftPeak = max(normPeakL, smoothedLeftPeak * 0.94)
        smoothedRightPeak = max(normPeakR, smoothedRightPeak * 0.94)
        let isSilent = max(rmsL, rmsR) < Self.silenceRMSThreshold

        // Apply Hann window & real-to-complex FFT
        vDSP_vmul(monoBuffer, 1, hannWindow, 1, windowedBuffer, 1, vDSP_Length(Self.fftSize))
        var split = DSPSplitComplex(realp: realBuffer, imagp: imagBuffer)
        windowedBuffer.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { complexPtr in
            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfSize))
        }
        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, magnitudes, 1, vDSP_Length(Self.halfSize))

        let normScale: Float = 1.0 / Float(Self.halfSize * Self.halfSize)
        let minDb: Float = -56.0
        let maxDb: Float = -4.0
        let dbRange = maxDb - minDb

        for b in 0..<bandCount {
            let low = bandLowerBins[b]
            let high = bandUpperBins[b]
            var peakMagSq: Float = 0
            for bin in low...high {
                let m = magnitudes[bin]
                if m.isFinite && m > peakMagSq {
                    peakMagSq = m
                }
            }
            let power = peakMagSq * normScale
            let target: Float
            if power > 1e-12 {
                let db = 10.0 * log10f(power)
                target = min(1.0, max(0.0, (db - minDb) / dbRange))
            } else {
                target = 0.0
            }
            let prev = smoothedBands[b]
            let alpha: Float = target > prev ? 0.58 : 0.22
            smoothedBands[b] = prev + alpha * (target - prev)
        }

        sink?.writeFull(
            bands: smoothedBands,
            bandCount: bandCount,
            waveform: waveformOut,
            waveformCount: waveformCount,
            leftLevel: smoothedLeftLevel,
            rightLevel: smoothedRightLevel,
            leftPeak: smoothedLeftPeak,
            rightPeak: smoothedRightPeak,
            isSilent: isSilent
        )
    }

    private static func dbNormalized(_ linear: Float) -> Float {
        guard linear > 1e-6 else { return 0 }
        let db = 20.0 * log10f(linear)
        return min(1.0, max(0.0, (db + 48.0) / 48.0))
    }

    private static func computeLogBandRanges(sampleRate: Double, bandCount: Int) -> [(lower: Int, upper: Int)] {
        let nyquist = sampleRate / 2.0
        let minFreq = 60.0
        let maxFreq = min(14_000.0, nyquist * 0.92)
        let binHz = sampleRate / Double(Self.fftSize)
        let maxBin = Self.halfSize - 1

        var ranges: [(Int, Int)] = []
        ranges.reserveCapacity(bandCount)
        let logMin = log10(minFreq)
        let logMax = log10(max(minFreq * 1.5, maxFreq))

        for i in 0..<bandCount {
            let t0 = Double(i) / Double(bandCount)
            let t1 = Double(i + 1) / Double(bandCount)
            let f0 = pow(10.0, logMin + (logMax - logMin) * t0)
            let f1 = pow(10.0, logMin + (logMax - logMin) * t1)
            let lowBin = max(1, min(maxBin, Int(floor(f0 / binHz))))
            let highBin = max(lowBin, min(maxBin, Int(ceil(f1 / binHz))))
            ranges.append((lowBin, highBin))
        }
        return ranges
    }
}
