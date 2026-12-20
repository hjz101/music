import Foundation
import Testing
@testable import MusicCore

@Suite("Batch K: Custom Theme, Wrapped Report & Karaoke Pitch")
struct BatchKThemeWrappedKaraokeTests {
    @Test("CustomThemeConfig encodes and decodes share codes cleanly")
    func themeShareCodeRoundtrip() {
        let original = CustomThemeConfig(
            isEnabled: true,
            name: "暗夜霓虹",
            primaryHex: "#FF4D8D",
            secondaryHex: "#00E5FF",
            backgroundBlurRadius: 36,
            backgroundImageOpacity: 0.45,
            glassTintStrength: 0.30
        )
        let code = original.encodeShareCode()
        #expect(code != nil)
        #expect(code?.hasPrefix(CustomThemeConfig.sharePrefix) == true)

        let decoded = CustomThemeConfig.decodeShareCode(code!)
        #expect(decoded == original)
        #expect(CustomThemeConfig.decodeShareCode("invalid-code") == nil)
    }

    @Test("ListeningWrappedBuilder derives hourly peak and late-night persona")
    func wrappedReportBuilder() {
        let track = Track(id: "t1", sourceId: "wy", sourceKind: .plugin, title: "夜曲", artist: "周杰伦")
        let stats = ListeningStats(
            totalPlays: 25,
            uniqueTrackCount: 12,
            totalListenSeconds: 36000,
            topTracks: [TopTrackStat(id: "wy::t1", track: track, playCount: 8, listenSeconds: 2000)],
            topArtists: [TopArtistStat(artist: "周杰伦", playCount: 15, listenSeconds: 18000)],
            sourceCounts: [.plugin: 25]
        )
        var comps = DateComponents(year: 2026, month: 12, day: 20, hour: 23, minute: 30)
        let nightDate = Calendar.current.date(from: comps)!
        comps.hour = 14
        let noonDate = Calendar.current.date(from: comps)!

        let report = ListeningWrappedBuilder.build(
            periodLabel: "2026 年度",
            stats: stats,
            playDates: [nightDate, nightDate, nightDate, noonDate]
        )
        #expect(report.peakHour == 23)
        #expect(report.totalMinutes == 600)
        #expect(report.personaTitle == "深夜微光巡航者")
        #expect(report.hourlyPlays[23] == 3)
    }

    @Test("KaraokePitchEstimator accurately detects A4 (440Hz) and C4 (261.63Hz) sine tones")
    func pitchEstimatorAccuracy() {
        let sr = 44100.0
        let count = 2048

        func makeSine(freq: Double) -> [Float] {
            (0..<count).map { i in
                Float(0.4 * sin(2.0 * Double.pi * freq * Double(i) / sr))
            }
        }

        let a4 = KaraokePitchEstimator.estimate(samples: makeSine(freq: 440.0), sampleRate: sr)
        #expect(a4 != nil)
        #expect(abs((a4?.frequencyHz ?? 0) - 440.0) < 3.0)
        #expect(a4?.noteName == "A4")

        let c4 = KaraokePitchEstimator.estimate(samples: makeSine(freq: 261.63), sampleRate: sr)
        #expect(c4 != nil)
        #expect(abs((c4?.frequencyHz ?? 0) - 261.63) < 3.0)
        #expect(c4?.noteName == "C4")

        // Silence must return nil
        let silence = [Float](repeating: 0, count: count)
        #expect(KaraokePitchEstimator.estimate(samples: silence, sampleRate: sr) == nil)
    }
}
