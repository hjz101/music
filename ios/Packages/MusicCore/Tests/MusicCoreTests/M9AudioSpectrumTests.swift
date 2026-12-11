import Foundation
import Testing
@testable import MusicCore

@Suite("M9.4 Real-Time vDSP FFT Audio Spectrum Analyzer")
struct M9AudioSpectrumTests {
    @Test("440 Hz sine wave peaks in low-mid frequency bands while treble remains near zero")
    func sine440HzPeaksInExpectedBand() {
        let sr = 44_100.0
        let sink = AudioSpectrumSink(bandCount: 24)
        let analyzer = AudioSpectrumAnalyzer(sampleRate: sr, bandCount: 24, sink: sink)

        var sine = [Float](repeating: 0, count: 512)
        for i in 0..<512 {
            sine[i] = 0.8 * sinf(Float(2.0 * Double.pi * 440.0 * Double(i) / sr))
        }
        // Run a few frames to let attack smoothing converge
        for _ in 0..<5 {
            sine.withUnsafeBufferPointer { ptr in
                analyzer.processMonoSamples(ptr.baseAddress!, count: ptr.count)
            }
        }

        let bands = sink.snapshot()
        #expect(bands.count == 24)
        #expect(bands.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
        let peakIdx = bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        #expect(peakIdx >= 4 && peakIdx <= 12)
        #expect(bands[peakIdx] > 0.5)
        // High treble bands (> 6 kHz) should stay near zero
        #expect(bands[22] < 0.15)
        #expect(bands[23] < 0.15)
    }

    @Test("6000 Hz sine wave peaks in upper-treble bands while bass remains near zero")
    func sine6000HzPeaksInTreble() {
        let sr = 44_100.0
        let sink = AudioSpectrumSink(bandCount: 24)
        let analyzer = AudioSpectrumAnalyzer(sampleRate: sr, bandCount: 24, sink: sink)

        var sine = [Float](repeating: 0, count: 512)
        for i in 0..<512 {
            sine[i] = 0.8 * sinf(Float(2.0 * Double.pi * 6000.0 * Double(i) / sr))
        }
        for _ in 0..<5 {
            sine.withUnsafeBufferPointer { ptr in
                analyzer.processMonoSamples(ptr.baseAddress!, count: ptr.count)
            }
        }

        let bands = sink.snapshot()
        let peakIdx = bands.enumerated().max(by: { $0.element < $1.element })?.offset ?? -1
        #expect(peakIdx >= 17 && peakIdx <= 23)
        #expect(bands[peakIdx] > 0.5)
        #expect(bands[0] < 0.15)
        #expect(bands[1] < 0.15)
    }

    @Test("Silence and non-finite NaN/Inf samples produce clean bounded finite bands")
    func silenceAndNonFiniteSafety() {
        let sink = AudioSpectrumSink(bandCount: 24)
        let analyzer = AudioSpectrumAnalyzer(sampleRate: 48_000, bandCount: 24, sink: sink)

        let silence = [Float](repeating: 0, count: 512)
        silence.withUnsafeBufferPointer { ptr in
            analyzer.processMonoSamples(ptr.baseAddress!, count: ptr.count)
        }
        #expect(sink.snapshot().allSatisfy { $0 == 0 })

        var corrupted = [Float](repeating: .nan, count: 512)
        corrupted[0] = .infinity
        corrupted[1] = -.infinity
        corrupted.withUnsafeBufferPointer { ptr in
            analyzer.processInterleaved(samples: ptr.baseAddress!, frames: 256, channels: 2)
        }
        let bands = sink.snapshot()
        #expect(bands.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })

        sink.reset()
        #expect(sink.snapshot().allSatisfy { $0 == 0 })
    }
}
