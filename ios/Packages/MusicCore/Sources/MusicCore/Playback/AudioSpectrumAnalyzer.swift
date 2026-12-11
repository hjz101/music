import Accelerate
import AVFoundation
import Foundation
import os

/// Thread-safe, fixed-size spectrum output sink shared between the real-time audio tap and the UI layer.
public final class AudioSpectrumSink: @unchecked Sendable {
    public let bandCount: Int
    private var lock = os_unfair_lock_s()
    private let buffer: UnsafeMutablePointer<Float>
    private var lastWriteUptime: TimeInterval = 0

    public init(bandCount: Int = 24) {
        let safeCount = max(4, min(64, bandCount))
        self.bandCount = safeCount
        self.buffer = UnsafeMutablePointer<Float>.allocate(capacity: safeCount)
        self.buffer.initialize(repeating: 0, count: safeCount)
    }

    deinit {
        buffer.deinitialize(count: bandCount)
        buffer.deallocate()
    }

    /// Non-blocking write for real-time audio render threads. Drops frame cleanly if lock is contended.
    public func write(bands: UnsafePointer<Float>, count: Int) {
        let copyCount = min(bandCount, count)
        guard copyCount > 0 else { return }
        guard os_unfair_lock_trylock(&lock) else { return }
        for i in 0..<copyCount {
            let v = bands[i]
            buffer[i] = v.isFinite ? min(1.0, max(0.0, v)) : 0.0
        }
        lastWriteUptime = ProcessInfo.processInfo.systemUptime
        os_unfair_lock_unlock(&lock)
    }

    public func reset() {
        os_unfair_lock_lock(&lock)
        for i in 0..<bandCount {
            buffer[i] = 0
        }
        lastWriteUptime = 0
        os_unfair_lock_unlock(&lock)
    }

    /// Reads the latest normalized `[0, 1]` spectrum bars for UI rendering.
    /// Returns zeros automatically when no audio frame arrived within `staleThresholdSeconds`.
    public func snapshot(staleThresholdSeconds: TimeInterval = 0.25) -> [Float] {
        var out = Array(repeating: Float(0), count: bandCount)
        let now = ProcessInfo.processInfo.systemUptime
        os_unfair_lock_lock(&lock)
        let isFresh = lastWriteUptime > 0 && (now - lastWriteUptime) <= staleThresholdSeconds
        if isFresh {
            for i in 0..<bandCount {
                out[i] = buffer[i]
            }
        }
        os_unfair_lock_unlock(&lock)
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
    private weak var sink: AudioSpectrumSink?

    private let fftSetup: FFTSetup?
    private var hannWindow: [Float]
    private var monoBuffer: [Float]
    private var windowedBuffer: [Float]
    private var realBuffer: [Float]
    private var imagBuffer: [Float]
    private var magnitudes: [Float]
    private var smoothedBands: [Float]
    private var bandBinRanges: [(lower: Int, upper: Int)]

    public init(sampleRate: Double, bandCount: Int = 24, sink: AudioSpectrumSink? = nil) {
        let safeRate = sampleRate > 1000 ? sampleRate : 44100.0
        let safeBands = max(4, min(64, bandCount))
        self.sampleRate = safeRate
        self.bandCount = safeBands
        self.sink = sink
        self.fftSetup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2))

        self.hannWindow = Array(repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&self.hannWindow, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))

        self.monoBuffer = Array(repeating: 0, count: Self.fftSize)
        self.windowedBuffer = Array(repeating: 0, count: Self.fftSize)
        self.realBuffer = Array(repeating: 0, count: Self.halfSize)
        self.imagBuffer = Array(repeating: 0, count: Self.halfSize)
        self.magnitudes = Array(repeating: 0, count: Self.halfSize)
        self.smoothedBands = Array(repeating: 0, count: safeBands)
        self.bandBinRanges = Self.computeLogBandRanges(sampleRate: safeRate, bandCount: safeBands)
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
    }

    public func currentBands() -> [Float] {
        smoothedBands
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
        vDSP_vmul(monoBuffer, 1, hannWindow, 1, &windowedBuffer, 1, vDSP_Length(Self.fftSize))

        // Pack real samples into split complex format and run real-to-complex FFT
        realBuffer.withUnsafeMutableBufferPointer { realPtr in
            imagBuffer.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                windowedBuffer.withUnsafeBytes { rawBytes in
                    let complexPtr = rawBytes.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(Self.halfSize))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(Self.halfSize))
            }
        }

        // Normalize FFT magnitudes and map to log-spaced dB bars [0, 1]
        // For vDSP_fft_zrip of length N with Hann window, full-scale sine has squared magnitude ~(N/2)^2.
        let normScale: Float = 1.0 / Float(Self.halfSize * Self.halfSize)
        let minDb: Float = -56.0
        let maxDb: Float = -4.0
        let dbRange = maxDb - minDb

        for b in 0..<bandCount {
            let range = bandBinRanges[b]
            var peakMagSq: Float = 0
            for bin in range.lower...range.upper {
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

        if let sink {
            smoothedBands.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    sink.write(bands: base, count: bandCount)
                }
            }
        }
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
