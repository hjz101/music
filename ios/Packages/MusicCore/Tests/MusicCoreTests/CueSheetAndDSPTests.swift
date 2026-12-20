import Foundation
import Testing
@testable import MusicCore

@Suite("CueSheetParser & Extended Audio DSP")
struct CueSheetAndDSPTests {
    @Test func parsesCueSheetWithCDFramesAndComputesDurations() {
        let cue = """
        PERFORMER "周杰伦"
        TITLE "叶惠美"
        FILE "YeHuiMei.flac" WAVE
          TRACK 01 AUDIO
            TITLE "以父之名"
            PERFORMER "周杰伦"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "晴天"
            INDEX 01 05:42:37
          TRACK 03 AUDIO
            TITLE "三年二班"
            INDEX 01 10:12:00
        """
        let doc = CueSheetParser.parse(cue, totalAudioDuration: 900.0)
        #expect(doc.albumTitle == "叶惠美")
        #expect(doc.albumPerformer == "周杰伦")
        #expect(doc.referencedAudioFile == "YeHuiMei.flac")
        #expect(doc.tracks.count == 3)

        #expect(doc.tracks[0].title == "以父之名")
        #expect(abs(doc.tracks[0].startSeconds - 0.0) < 0.001)
        #expect(abs((doc.tracks[0].endSeconds ?? 0) - (5 * 60 + 42 + 37.0 / 75.0)) < 0.002)

        #expect(doc.tracks[1].performer == "周杰伦") // inherited from album
        #expect(abs(doc.tracks[1].startSeconds - (5 * 60 + 42 + 37.0 / 75.0)) < 0.002)
        #expect(abs((doc.tracks[1].endSeconds ?? 0) - 612.0) < 0.002)

        #expect(abs((doc.tracks[2].endSeconds ?? 0) - 900.0) < 0.001)
    }

    @Test func reverbBassBoostAndVocalBoostProduceFiniteBoundedAudio() {
        let settings = EqualizerSettings(
            isEnabled: true,
            vocalBoostEnabled: true,
            bassBoostLevel: 0.8,
            reverbPreset: .concertHall
        )
        #expect(settings.isEffectivelyActive == true)

        let dsp = EqualizerDSP(sampleRate: 44100, settings: settings, channelCount: 2, maxFrames: 512)
        var interleaved = [Float](repeating: 0, count: 512 * 2)
        for i in 0..<512 {
            let s = sin(Float(i) * 2 * .pi * 440.0 / 44100.0) * 0.4
            interleaved[i * 2] = s
            interleaved[i * 2 + 1] = s * 0.8
        }
        interleaved.withUnsafeMutableBufferPointer { buf in
            dsp.processInterleaved(samples: buf.baseAddress!, frames: 512, channels: 2)
        }
        #expect(interleaved.allSatisfy { $0.isFinite && abs($0) <= 1.001 })
        #expect(interleaved.contains { abs($0) > 0.05 })
    }
}
