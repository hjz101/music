import Foundation
import Testing
@testable import MusicCore

@Suite("M14.1–M14.2 10-Band EQ, AutoEQ, Mid/Side, Vocal Removal, ReplayGain & Waveform/VU")
struct M14AudioDSPTests {
    private func makeSine(frequency: Double, sampleRate: Double, count: Int, amplitude: Float = 0.4) -> [Float] {
        (0..<count).map { i in
            amplitude * Float(sin(2.0 * Double.pi * frequency * Double(i) / sampleRate))
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sumSq = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sumSq / Float(samples.count))
    }

    @Test("10-band EQ + AutoEQ boosts targeted octave band without breaking legacy 5-band JSON")
    func tenBandAndAutoEQ() throws {
        let legacyJSON = Data(#"{"isEnabled":true,"preset":"rock","bandGainsDB":[4,2,-1,3,4]}"#.utf8)
        let decoded = try JSONDecoder().decode(EqualizerSettings.self, from: legacyJSON)
        #expect(decoded.use10BandMode == false)
        #expect(decoded.headphoneProfile == .none)
        #expect(decoded.stereoWidth == 1.0)

        var ten = EqualizerSettings(isEnabled: true, preset: .custom, use10BandMode: true)
        ten.tenBandGainsDB = [0, 0, 0, 0, 0, 9.0, 0, 0, 0, 0] // +9 dB at 1 kHz
        ten.headphoneProfile = .airPodsPro2
        let dsp = EqualizerDSP(sampleRate: 44100, settings: ten)

        var samples = makeSine(frequency: 1000, sampleRate: 44100, count: 4096, amplitude: 0.15)
        let before = rms(samples)
        samples.withUnsafeMutableBufferPointer { buf in
            dsp.process(channel: 0, samples: buf.baseAddress!, count: buf.count)
        }
        let after = rms(Array(samples.dropFirst(512)))
        #expect(after > before * 2.0)
    }

    @Test("Mid/Side stereo width collapses to mono at 0.0 and widens L-R difference at 1.8")
    func midSideStereoWidth() {
        let n = 1024
        let leftOrig = makeSine(frequency: 440, sampleRate: 44100, count: n, amplitude: 0.4)
        let rightOrig = [Float](repeating: 0, count: n)

        // Width 0.0 -> L and R become identical mono (0.5 * L)
        let monoDSP = EqualizerDSP(sampleRate: 44100, settings: EqualizerSettings(isEnabled: true, stereoWidth: 0.0))
        var lMono = leftOrig
        var rMono = rightOrig
        lMono.withUnsafeMutableBufferPointer { lb in
            rMono.withUnsafeMutableBufferPointer { rb in
                monoDSP.processStereoPair(left: lb.baseAddress!, right: rb.baseAddress!, count: n)
            }
        }
        let maxDiffMono = zip(lMono, rMono).map { abs($0 - $1) }.max() ?? 1
        #expect(maxDiffMono < 1e-4)

        // Width 1.8 -> side difference grows compared to original
        let wideDSP = EqualizerDSP(sampleRate: 44100, settings: EqualizerSettings(isEnabled: true, stereoWidth: 1.8))
        var lWide = leftOrig
        var rWide = rightOrig
        lWide.withUnsafeMutableBufferPointer { lb in
            rWide.withUnsafeMutableBufferPointer { rb in
                wideDSP.processStereoPair(left: lb.baseAddress!, right: rb.baseAddress!, count: n)
            }
        }
        let origSideRMS = rms(zip(leftOrig, rightOrig).map { $0 - $1 })
        let wideSideRMS = rms(zip(lWide, rWide).map { $0 - $1 })
        #expect(wideSideRMS > origSideRMS * 1.5)
    }

    @Test("Vocal removal attenuates centered 1kHz vocals while preserving 80Hz centered bass")
    func vocalRemovalPreservesBass() {
        let n = 4096
        let dsp = EqualizerDSP(sampleRate: 44100, settings: EqualizerSettings(isEnabled: true, vocalRemovalEnabled: true))

        var vocalL = makeSine(frequency: 1000, sampleRate: 44100, count: n, amplitude: 0.5)
        var vocalR = vocalL
        let vocalBefore = rms(vocalL)
        vocalL.withUnsafeMutableBufferPointer { lb in
            vocalR.withUnsafeMutableBufferPointer { rb in
                dsp.processStereoPair(left: lb.baseAddress!, right: rb.baseAddress!, count: n)
            }
        }
        let vocalAfter = rms(Array(vocalL.dropFirst(512)))
        #expect(vocalAfter < vocalBefore * 0.25)

        var bassL = makeSine(frequency: 80, sampleRate: 44100, count: n, amplitude: 0.5)
        var bassR = bassL
        let bassBefore = rms(bassL)
        bassL.withUnsafeMutableBufferPointer { lb in
            bassR.withUnsafeMutableBufferPointer { rb in
                dsp.processStereoPair(left: lb.baseAddress!, right: rb.baseAddress!, count: n)
            }
        }
        let bassAfter = rms(Array(bassL.dropFirst(512)))
        #expect(bassAfter > bassBefore * 0.7)
    }

    @Test("ReplayGainReader parses track gain/peak with clipping guard, R128, and iTunNORM")
    func replayGainParsing() {
        let rg = ReplayGainReader.parse(tags: [
            "REPLAYGAIN_TRACK_GAIN": "+4.5 dB",
            "REPLAYGAIN_TRACK_PEAK": "0.95"
        ])
        #expect(rg != nil)
        // Peak 0.95 allows at most ~0.445 dB before clipping
        #expect((rg?.effectiveSafeGainDB ?? 99) < 0.6)

        let r128 = ReplayGainReader.parse(tags: ["R128_TRACK_GAIN": "-1280"]) // -5 dB + 5 dB = 0 dB
        #expect(abs((r128?.trackGainDB ?? 99)) < 0.05)

        let itun = ReplayGainReader.parse(tags: ["iTunNORM": "000003E8 000003E8 000003E8"]) // 0x3E8 = 1000 -> 0 dB
        #expect(abs((itun?.trackGainDB ?? 99)) < 0.05)
    }

    @Test("AudioSpectrumAnalyzer emits waveform, stereo VU levels, and silence detection")
    func waveformVUAndSilenceDetection() {
        let sink = AudioSpectrumSink(bandCount: 24, waveformCount: 48)
        let analyzer = AudioSpectrumAnalyzer(sampleRate: 44100, bandCount: 24, waveformCount: 48, sink: sink)

        let silence = [Float](repeating: 0, count: 512)
        silence.withUnsafeBufferPointer { analyzer.processMonoSamples($0.baseAddress!, count: $0.count) }
        let silentSnap = sink.snapshotFull()
        #expect(silentSnap.isSilent)
        #expect(silentSnap.leftLevel == 0)

        let loud = makeSine(frequency: 440, sampleRate: 44100, count: 512, amplitude: 0.6)
        loud.withUnsafeBufferPointer {
            analyzer.processMonoSamples($0.baseAddress!, count: $0.count)
            analyzer.processMonoSamples($0.baseAddress!, count: $0.count)
        }
        let loudSnap = sink.snapshotFull()
        #expect(!loudSnap.isSilent)
        #expect(loudSnap.leftLevel > 0.6)
        #expect(loudSnap.leftPeak > 0.7)
        #expect(loudSnap.waveform.count == 48)
        #expect(loudSnap.waveform.contains { abs($0) > 0.2 })
    }
}
