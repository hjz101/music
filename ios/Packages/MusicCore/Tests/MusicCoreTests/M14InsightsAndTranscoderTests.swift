import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("M14.3–M14.4 365-Day Heatmap, Forgotten Tracks & Lossless-to-AAC Transcoder")
struct M14InsightsAndTranscoderTests {
    @Test("365-day heatmap builds 365 cells, streaks, and intensity levels")
    func heatmapAggregation() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
        let dayMinus0 = cal.date(byAdding: .day, value: 0, to: now)!
        let dayMinus1 = cal.date(byAdding: .day, value: -1, to: now)!
        let dayMinus2 = cal.date(byAdding: .day, value: -2, to: now)!
        let dayMinus10 = cal.date(byAdding: .day, value: -10, to: now)!

        let summary = ListeningHeatmapBuilder.build365DayHeatmap(
            dailyEntries: [
                (dayMinus0, 10, 2000),
                (dayMinus1, 5, 1000),
                (dayMinus2, 2, 400),
                (dayMinus10, 1, 200)
            ],
            relativeTo: now
        )

        #expect(summary.cells.count == 365)
        #expect(summary.activeDays == 4)
        #expect(summary.currentStreakDays == 3)
        #expect(summary.longestStreakDays == 3)
        #expect(summary.totalPlays == 18)
        #expect(summary.cells.last?.level == 4)
    }

    @Test("ForgottenTracksRecommender selects dormant tracks deterministically and skips recently played")
    func forgottenTracksRecommendation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = Track(id: "r1", sourceId: "s", sourceKind: .plugin, title: "Recent", artist: "A")
        let oldFav = Track(id: "o1", sourceId: "s", sourceKind: .plugin, title: "Old Fav", artist: "B")
        let unplayed = Track(id: "u1", sourceId: "s", sourceKind: .plugin, title: "Never Played", artist: "C")

        let picks1 = ForgottenTracksRecommender.recommend(
            candidates: [recent, oldFav, unplayed],
            lastPlayedAtByKey: [
                "s::r1": now.addingTimeInterval(-3 * 86400),
                "s::o1": now.addingTimeInterval(-45 * 86400)
            ],
            playCountByKey: ["s::o1": 12, "s::r1": 20],
            ratingByKey: ["s::o1": 5],
            minDormantDays: 30,
            limit: 5,
            referenceDate: now
        )
        let picks2 = ForgottenTracksRecommender.recommend(
            candidates: [recent, oldFav, unplayed],
            lastPlayedAtByKey: [
                "s::r1": now.addingTimeInterval(-3 * 86400),
                "s::o1": now.addingTimeInterval(-45 * 86400)
            ],
            playCountByKey: ["s::o1": 12, "s::r1": 20],
            ratingByKey: ["s::o1": 5],
            minDormantDays: 30,
            limit: 5,
            referenceDate: now
        )

        #expect(picks1 == picks2)
        #expect(!picks1.map(\.track.id).contains("r1"))
        #expect(picks1.first?.track.id == "o1")
        #expect(picks1.first?.dormantDays == 45)
        #expect(picks1.map(\.track.id).contains("u1"))
    }

    @Test("LocalAudioTranscoder rejects non-lossless inputs and transcodes real PCM WAV to compact M4A")
    func wavToAACTranscode() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M14Transcode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeMP3 = dir.appendingPathComponent("song.mp3")
        try Data("not lossless".utf8).write(to: fakeMP3)
        await #expect(throws: LocalTranscodeError.unsupportedInputFormat) {
            _ = try await LocalAudioTranscoder.transcodeToM4A(sourceURL: fakeMP3, outputDirectory: dir.appendingPathComponent("out"))
        }

        // Synthesize a 1-second 44.1 kHz stereo 16-bit interleaved PCM WAV file (scoped so AVAudioFile flushes header before reading)
        let wavURL = dir.appendingPathComponent("test-tone.wav")
        do {
            let fileSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            let audioFile = try AVAudioFile(forWriting: wavURL, settings: fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            buffer.frameLength = 44100
            for ch in 0..<2 {
                let ptr = buffer.floatChannelData![ch]
                for i in 0..<44100 {
                    ptr[i] = 0.25 * sinf(2.0 * Float.pi * 440.0 * Float(i) / 44100.0)
                }
            }
            try audioFile.write(from: buffer)
        }

        let result = try await LocalAudioTranscoder.transcodeToM4A(
            sourceURL: wavURL,
            outputDirectory: dir.appendingPathComponent("out"),
            baseFileName: "My Lossless Track"
        )
        #expect(FileManager.default.fileExists(atPath: result.outputURL.path))
        #expect(result.outputURL.pathExtension == "m4a")
        #expect(result.outputBytes > 0)
        #expect(result.outputBytes < result.sourceBytes)
    }
}
