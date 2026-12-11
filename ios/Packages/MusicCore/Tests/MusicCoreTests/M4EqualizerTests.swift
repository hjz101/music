import Foundation
import Testing
@testable import MusicCore

@Suite("M4 Equalizer DSP Tests")
struct M4EqualizerTests {
    private func sineWave(frequency: Double, sampleRate: Double, count: Int, amplitude: Float = 0.2) -> [Float] {
        (0..<count).map { i in
            amplitude * sin(Float(2.0 * Double.pi * frequency * Double(i) / sampleRate))
        }
    }

    private func rms(_ samples: [Float], skipPrefix: Int = 512) -> Double {
        let slice = samples.dropFirst(min(skipPrefix, samples.count / 2))
        guard !slice.isEmpty else { return 0 }
        let sumSq = slice.reduce(0.0) { $0 + Double($1) * Double($1) }
        return sqrt(sumSq / Double(slice.count))
    }

    @Test("Settings clamp band gains to [-12, +12] dB and detect flat/disabled bypass")
    func settingsClampingAndBypass() {
        let clamped = EqualizerSettings(isEnabled: true, preset: .custom, bandGainsDB: [-30, 25, .nan, 3.0])
        #expect(clamped.bandGainsDB == [-12, 12, 0, 3.0, 0])
        #expect(clamped.isEffectivelyActive == true)

        let flatEnabled = EqualizerSettings(isEnabled: true, preset: .flat, bandGainsDB: [0, 0, 0, 0, 0])
        #expect(flatEnabled.isEffectivelyActive == false)

        let disabled = EqualizerSettings(isEnabled: false, preset: .rock, bandGainsDB: EqualizerPreset.rock.defaultGainsDB)
        #expect(disabled.isEffectivelyActive == false)
    }

    @Test("Disabled or flat EqualizerDSP passes audio samples through bit-identically")
    func bypassIsBitExact() {
        let input = sineWave(frequency: 440, sampleRate: 44100, count: 2048)
        var output = input
        let dsp = EqualizerDSP(sampleRate: 44100, settings: EqualizerSettings(isEnabled: false, preset: .rock, bandGainsDB: [6, 4, 0, 3, 5]))
        output.withUnsafeMutableBufferPointer { buf in
            dsp.process(channel: 0, samples: buf.baseAddress!, count: buf.count)
        }
        #expect(output == input)
    }

    @Test("60 Hz boost amplifies 60 Hz sine significantly without disturbing 3.6 kHz sine")
    func peakingBoostIsFrequencySelective() {
        let sr = 44100.0
        let settings = EqualizerSettings(isEnabled: true, preset: .custom, bandGainsDB: [10.0, 0, 0, 0, 0])

        var lowBuf = sineWave(frequency: 60, sampleRate: sr, count: 8192, amplitude: 0.15)
        let lowBefore = rms(lowBuf, skipPrefix: 2048)
        let dspLow = EqualizerDSP(sampleRate: sr, settings: settings)
        lowBuf.withUnsafeMutableBufferPointer { buf in
            dspLow.process(channel: 0, samples: buf.baseAddress!, count: buf.count)
        }
        let lowAfter = rms(lowBuf, skipPrefix: 2048)
        let lowGainDB = 20.0 * log10(lowAfter / lowBefore)
        #expect(lowGainDB > 7.5 && lowGainDB < 12.0)

        var highBuf = sineWave(frequency: 3600, sampleRate: sr, count: 8192, amplitude: 0.15)
        let highBefore = rms(highBuf, skipPrefix: 2048)
        let dspHigh = EqualizerDSP(sampleRate: sr, settings: settings)
        highBuf.withUnsafeMutableBufferPointer { buf in
            dspHigh.process(channel: 0, samples: buf.baseAddress!, count: buf.count)
        }
        let highAfter = rms(highBuf, skipPrefix: 2048)
        let highDriftDB = abs(20.0 * log10(highAfter / highBefore))
        #expect(highDriftDB < 0.8)
    }

    @Test("3.6 kHz cut attenuates 3.6 kHz sine across stereo channels")
    func stereoCutAttenuatesTargetBand() {
        let sr = 44100.0
        let settings = EqualizerSettings(isEnabled: true, preset: .custom, bandGainsDB: [0, 0, 0, -10.0, 0])
        let dsp = EqualizerDSP(sampleRate: sr, settings: settings)

        var left = sineWave(frequency: 3600, sampleRate: sr, count: 4096, amplitude: 0.25)
        var right = sineWave(frequency: 3600, sampleRate: sr, count: 4096, amplitude: 0.25)
        let before = rms(left, skipPrefix: 1024)

        left.withUnsafeMutableBufferPointer { dsp.process(channel: 0, samples: $0.baseAddress!, count: $0.count) }
        right.withUnsafeMutableBufferPointer { dsp.process(channel: 1, samples: $0.baseAddress!, count: $0.count) }

        let leftDB = 20.0 * log10(rms(left, skipPrefix: 1024) / before)
        let rightDB = 20.0 * log10(rms(right, skipPrefix: 1024) / before)
        #expect(leftDB < -7.5)
        #expect(abs(leftDB - rightDB) < 0.01)
    }
}
