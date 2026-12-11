import Accelerate
import AVFoundation
import Darwin
import Foundation
import os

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

/// Thread-safe, fixed-size spectrum output sink shared between the real-time audio tap and the UI layer.
public final class AudioSpectrumSink: @unchecked Sendable {
    public let bandCount: Int
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock_s>
    private let buffer: UnsafeMutablePointer<Float>
    private var lastWriteNanos: UInt64 = 0

    public init(bandCount: Int = 24) {
        let safeCount = max(4, min(64, bandCount))
        self.bandCount = safeCount
        self.lockPtr = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        self.lockPtr.initialize(to: os_unfair_lock_s())
        self.buffer = UnsafeMutablePointer<Float>.allocate(capacity: safeCount)
        self.buffer.initialize(repeating: 0, count: safeCount)
    }

    deinit {
        buffer.deinitialize(count: bandCount)
        buffer.deallocate()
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

    public func reset() {
        os_unfair_lock_lock(lockPtr)
        for i in 0..<bandCount {
            buffer[i] = 0
        }
        lastWriteNanos = 0
        os_unfair_lock_unlock(lockPtr)
    }

    /// Reads the latest normalized `[0, 1]` spectrum bars for UI rendering.
    /// Returns zeros automatically when no audio frame arrived within `staleThresholdSeconds`.
    public func snapshot(staleThresholdSeconds: TimeInterval = 0.25) -> [Float] {
        var out = Array(repeating: Float(0), count: bandCount)
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let thresholdNanos = UInt64(max(0.0, staleThresholdSeconds) * 1_000_000_000)
        os_unfair_lock_lock(lockPtr)
        let isFresh = lastWriteNanos > 0 && now >= lastWriteNanos && (now - lastWriteNanos) <= thresholdNanos
        if isFresh {
            for i in 0..<bandCount {
                out[i] = buffer[i]
            }
        }
        os_unfair_lock_unlock(lockPtr)
        return out
    }
}

/// Real-time-safe, zero-allocation `vDSP` FFT spectrum analyzer mapping PCM audio to log-spaced frequency bands.
public final class AudioSpectrumAnalyzer: @unchecked Sendable {
    public static let fftSize = 512
    private static let log2n: vDSP_Length = 9 // 2^9 = 512
    private static let halfSize = fftSize / 2 // 256 bins

    public let sampleRate: Double
    public let bandCount: Int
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
    private let bandLowerBins: UnsafeMutablePointer<Int>
    private let bandUpperBins: UnsafeMutablePointer<Int>

    public init(sampleRate: Double, bandCount: Int = 24, sink: AudioSpectrumSink? = nil) {
        let safeRate = sampleRate > 1000 ? sampleRate : 44100.0
        let safeBands = max(4, min(64, bandCount))
        self.sampleRate = safeRate
        self.bandCount = safeBands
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

        if bufferList.count >= 2, let rightRaw = bufferList[1].mData {
            let rightMax = Int(bufferList[1].mDataByteSize) / MemoryLayout<Float>.size
            let stereoFrames = min(frames, rightMax)
            let right = rightRaw.assumingMemoryBound(to: Float.self)
            for i in 0..<stereoFrames {
                let l = left[i].isFinite ? left[i] : 0
                let r = right[i].isFinite ? right[i] : 0
                monoBuffer[i] = 0.5 * (l + r)
            }
            if stereoFrames < Self.fftSize {
                for i in stereoFrames..<Self.fftSize { monoBuffer[i] = 0 }
            }
        } else {
            for i in 0..<frames {
                let s = left[i]
                monoBuffer[i] = s.isFinite ? s : 0
            }
            if frames < Self.fftSize {
                for i in frames..<Self.fftSize { monoBuffer[i] = 0 }
            }
        }

        analyzePreparedMonoBuffer()
    }

    public func processInterleaved(samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        guard frames > 0, channels > 0 else { return }
        let usableFrames = min(frames, Self.fftSize)
        if channels == 1 {
            for i in 0..<usableFrames {
                let s = samples[i]
                monoBuffer[i] = s.isFinite ? s : 0
            }
        } else {
            let inv = 1.0 / Float(channels)
            for f in 0..<usableFrames {
                var sum: Float = 0
                let base = f * channels
                for c in 0..<channels {
                    let s = samples[base + c]
                    if s.isFinite { sum += s }
                }
                monoBuffer[f] = sum * inv
            }
        }
        if usableFrames < Self.fftSize {
            for i in usableFrames..<Self.fftSize { monoBuffer[i] = 0 }
        }

        analyzePreparedMonoBuffer()
    }

    public func processMonoSamples(_ samples: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        let usable = min(count, Self.fftSize)
        for i in 0..<usable {
            let s = samples[i]
            monoBuffer[i] = s.isFinite ? s : 0
        }
        if usable < Self.fftSize {
            for i in usable..<Self.fftSize { monoBuffer[i] = 0 }
        }
        analyzePreparedMonoBuffer()
    }

    private func analyzePreparedMonoBuffer() {
        guard let fftSetup else { return }

        // Apply Hann window
        vDSP_vmul(monoBuffer, 1, hannWindow, 1, windowedBuffer, 1, vDSP_Length(Self.fftSize))

        // Rebind temporarily to DSPComplex without violating Float memory binding, then run real-to-complex FFT.
        var split = DSPSplitComplex(realp: realBuffer, imagp: imagBuffer)
        windowedBuffer.withMemoryRebound(to: DSPComplex.self, capacity: Self.halfSize) { complexPtr in
            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.halfSize))
        }
        vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, magnitudes, 1, vDSP_Length(Self.halfSize))

        // Normalize FFT magnitudes and map to log-spaced dB bars [0, 1] (bins 1...255 skip DC+Nyquist at bin 0).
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
            // Fast attack for crisp beat response, smooth decay for fluid motion
            let prev = smoothedBands[b]
            let alpha: Float = target > prev ? 0.58 : 0.22
            smoothedBands[b] = prev + alpha * (target - prev)
        }

        sink?.write(bands: smoothedBands, count: bandCount)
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
