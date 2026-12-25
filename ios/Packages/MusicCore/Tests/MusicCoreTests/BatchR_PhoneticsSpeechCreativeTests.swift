import AVFoundation
import Foundation
import Testing
@testable import MusicCore

@Suite("Batch R: Foreign Lyric Phonetics, Speech-to-Lyrics & Acoustic Mood/Energy")
struct BatchR_PhoneticsSpeechCreativeTests {
    // MARK: - Feature #9: Foreign Lyric Phonetics

    @Test("Japanese Kanji and Kana annotate to both Romaji and Hiragana without leftover Kanji")
    func japaneseRomajiAndKana() {
        let line = "桜が咲く夜に"
        let romaji = LyricPhoneticAnnotator.annotateLine(line, mode: .japaneseRomaji)
        let kana = LyricPhoneticAnnotator.annotateLine(line, mode: .japaneseKana)

        #expect(romaji != nil)
        #expect(kana != nil)

        if let romaji {
            let lower = romaji.lowercased()
            #expect(lower.contains("sakura"))
            #expect(lower.contains("yoru"))
            // Should be ASCII Latin letters/spaces
            #expect(!romaji.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) })
        }

        if let kana {
            #expect(kana.contains("さくら"))
            #expect(kana.contains("よる"))
            // No Kanji or Latin leftovers
            #expect(!kana.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) })
            #expect(!kana.unicodeScalars.contains { $0.isASCII && Character($0).isLetter })
        }
    }

    @Test("Korean Hangul decomposes via Revised Romanization with liaison and assimilation")
    func koreanRevisedRomanization() {
        let sarang = LyricPhoneticAnnotator.koreanRevisedRomanization(for: "사랑해")
        #expect(sarang == "saranghae")

        // Liaison across silent ㅇ: 음악 -> eumak, 한국어 -> hangugeo
        let music = LyricPhoneticAnnotator.koreanRevisedRomanization(for: "음악")
        #expect(music == "eumak")
        let korean = LyricPhoneticAnnotator.koreanRevisedRomanization(for: "한국어")
        #expect(korean == "hangugeo")

        // ㄹ + ㄹ -> ll: 몰라 -> molla
        let molla = LyricPhoneticAnnotator.koreanRevisedRomanization(for: "몰라")
        #expect(molla == "molla")
    }

    @Test("Cantonese lyrics annotate into Jyutping syllables with tone numbers")
    func cantoneseJyutpingAnnotation() {
        let line = "我係真係好鍾意你，冇你嘅深夜"
        let jyutping = LyricPhoneticAnnotator.annotateLine(line, mode: .cantoneseJyutping)
        #expect(jyutping != nil)
        if let jyutping {
            #expect(jyutping.contains("ngo5"))
            #expect(jyutping.contains("hai6"))
            #expect(jyutping.contains("nei5"))
            #expect(jyutping.contains("mou5"))
            #expect(jyutping.contains("ge3"))
            #expect(jyutping.contains("je6"))
        }
    }

    @Test("Auto script detection identifies Japanese, Korean, Cantonese and skips non-lyrical lines")
    func autoScriptDetectionAndDocumentAnnotation() {
        let jpDoc = LyricDocument(lines: [
            LyricLine(id: 0, time: 0, text: "作词：测试"),
            LyricLine(id: 1, time: 5, text: "纯音乐，请欣赏"),
            LyricLine(id: 2, time: 10, text: "東京の空を見上げて"),
            LyricLine(id: 3, time: 15, text: "♪ ♫")
        ])
        #expect(LyricPhoneticAnnotator.detectScript(in: jpDoc) == .japanese)
        let jpMap = LyricPhoneticAnnotator.annotate(document: jpDoc, mode: .auto)
        #expect(jpMap[0] == nil)
        #expect(jpMap[1] == nil)
        #expect(jpMap[2] != nil)
        #expect(jpMap[3] == nil)

        let krDoc = LyricDocument(lines: [
            LyricLine(id: 0, time: 0, text: "사랑해 너를 기다려")
        ])
        #expect(LyricPhoneticAnnotator.detectScript(in: krDoc) == .korean)
        let krMap = LyricPhoneticAnnotator.annotate(document: krDoc, mode: .auto)
        #expect(krMap[0]?.contains("saranghae") == true)

        let cantoDoc = LyricDocument(lines: [
            LyricLine(id: 0, time: 0, text: "我係喺呢度等你"),
            LyricLine(id: 1, time: 6, text: "冷雨夜風吹過海")
        ])
        #expect(LyricPhoneticAnnotator.detectScript(in: cantoDoc) == .cantonese)
        let cantoMap = LyricPhoneticAnnotator.annotate(document: cantoDoc, mode: .auto)
        // Both lines receive Jyutping because document script is detected as Cantonese
        #expect(cantoMap[0]?.contains("ngo5") == true)
        #expect(cantoMap[1]?.contains("laang5") == true)
    }

    @Test("LyricPhoneticStore persists mode, fontScale, and opacity in UserDefaults")
    @MainActor
    func phoneticStorePersistence() {
        let suite = "test.lyricPhonetics.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LyricPhoneticStore(defaults: defaults)
        store.mode = .japaneseKana
        store.fontScale = 1.25
        store.opacity = 0.65

        let reloaded = LyricPhoneticStore(defaults: defaults)
        #expect(reloaded.mode == .japaneseKana)
        #expect(abs(reloaded.fontScale - 1.25) < 0.001)
        #expect(abs(reloaded.opacity - 0.65) < 0.001)
    }

    // MARK: - Feature #10: Speech-to-Lyrics Formatter

    @Test("SpeechToLyricsFormatter splits lines on pauses > 0.75s and punctuation and produces valid LRC")
    func speechToLyricsPausePunctuationAndLRC() {
        let words: [TimedSpeechWord] = [
            TimedSpeechWord(text: "Hello", timestamp: 1.20, duration: 0.30),
            TimedSpeechWord(text: "world!", timestamp: 1.55, duration: 0.35),
            // Punctuation split here even with small gap (0.10s)
            TimedSpeechWord(text: "The", timestamp: 2.00, duration: 0.15),
            TimedSpeechWord(text: "night", timestamp: 2.20, duration: 0.30),
            // Pause > 0.75s (4.10 - 2.50 = 1.60s)
            TimedSpeechWord(text: "is", timestamp: 4.10, duration: 0.20),
            TimedSpeechWord(text: "bright", timestamp: 4.35, duration: 0.40)
        ]

        let lines = SpeechToLyricsFormatter.groupLines(from: words)
        #expect(lines.count == 3)
        #expect(lines[0].text == "Hello world!")
        #expect(lines[1].text == "The night")
        #expect(lines[2].text == "is bright")

        let lrc = SpeechToLyricsFormatter.formatLRC(from: words, title: "Demo", artist: "Singer")
        #expect(lrc.contains("[ti:Demo]"))
        #expect(lrc.contains("[ar:Singer]"))
        #expect(lrc.contains("[00:01.20]Hello world!"))
        #expect(lrc.contains("[00:02.00]The night"))
        #expect(lrc.contains("[00:04.10]is bright"))

        // Round-trip through LRCParser
        let parsed = LRCParser.parse(lyric: lrc)
        #expect(parsed.isSynced)
        #expect(parsed.lines.count == 3)
        #expect(parsed.lines[0].text == "Hello world!")
        #expect(abs(parsed.lines[2].time - 4.10) < 0.02)
    }

    @Test("SpeechToLyricsFormatter formats edge-case timestamps without hundredths overflow")
    func speechTimestampEdgeCases() {
        #expect(SpeechToLyricsFormatter.formatTimestamp(-2.5) == "[00:00.00]")
        #expect(SpeechToLyricsFormatter.formatTimestamp(0.0) == "[00:00.00]")
        #expect(SpeechToLyricsFormatter.formatTimestamp(65.999) == "[01:06.00]")
        #expect(SpeechToLyricsFormatter.formatTimestamp(125.34) == "[02:05.34]")
    }

    // MARK: - Feature #12: Track Mood & Energy Analyzer

    @Test("TrackMoodEnergyAnalyzer separates bright/loud synthetic audio from warm/quiet audio")
    func syntheticAcousticMoodExtraction() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mood-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let brightURL = tmpDir.appendingPathComponent("bright_loud.wav")
        let calmURL = tmpDir.appendingPathComponent("warm_quiet.wav")

        // Bright & loud percussive high-frequency signal (3800 Hz + 6200 Hz bursts at high amplitude)
        try writeSyntheticWav(to: brightURL, durationSeconds: 2.0, sampleRate: 44100) { t in
            let pulse = (sin(2.0 * .pi * 4.0 * t) > 0) ? 0.85 : 0.25
            let s1 = sin(2.0 * .pi * 3800.0 * t)
            let s2 = sin(2.0 * .pi * 6200.0 * t)
            return Float(pulse * 0.55 * (0.65 * s1 + 0.35 * s2))
        }

        // Warm & quiet steady low-frequency sine wave (220 Hz at low amplitude)
        try writeSyntheticWav(to: calmURL, durationSeconds: 2.0, sampleRate: 44100) { t in
            return Float(0.03 * sin(2.0 * .pi * 220.0 * t))
        }

        let brightProfile = try TrackMoodEnergyAnalyzer.analyzeAudioFile(at: brightURL, trackKey: "local::bright")
        let calmProfile = try TrackMoodEnergyAnalyzer.analyzeAudioFile(at: calmURL, trackKey: "local::calm")

        #expect(brightProfile.isAcousticAnalysis)
        #expect(calmProfile.isAcousticAnalysis)
        #expect(brightProfile.spectralCentroidHz > calmProfile.spectralCentroidHz * 4.0)
        #expect(brightProfile.valence > calmProfile.valence)
        #expect(brightProfile.energy > calmProfile.energy)
        #expect(brightProfile.quadrant == .energeticRhythm)
        #expect(calmProfile.quadrant == .healingCalm)
    }

    @Test("Mood radio nearest-neighbor builder orders tracks by proximity and cache persists JSON")
    func moodRadioSortingAndCachePersistence() throws {
        let tracks = [
            Track(id: "t1", sourceId: "s", sourceKind: .plugin, title: "Energetic Hit", artist: "A"),
            Track(id: "t2", sourceId: "s", sourceKind: .plugin, title: "Quiet Piano", artist: "B"),
            Track(id: "t3", sourceId: "s", sourceKind: .plugin, title: "Night Groove", artist: "C"),
            Track(id: "t4", sourceId: "s", sourceKind: .plugin, title: "Sunny Breeze", artist: "D")
        ]

        let profiles: [String: TrackMoodProfile] = [
            "s::t1": TrackMoodProfile(trackKey: "s::t1", valence: 0.85, energy: 0.90, spectralCentroidHz: 4200, rmsDB: -9, onsetFlux: 0.45, isAcousticAnalysis: true),
            "s::t2": TrackMoodProfile(trackKey: "s::t2", valence: -0.75, energy: 0.15, spectralCentroidHz: 450, rmsDB: -32, onsetFlux: 0.05, isAcousticAnalysis: true),
            "s::t3": TrackMoodProfile(trackKey: "s::t3", valence: -0.60, energy: 0.82, spectralCentroidHz: 720, rmsDB: -12, onsetFlux: 0.38, isAcousticAnalysis: true),
            "s::t4": TrackMoodProfile(trackKey: "s::t4", valence: 0.70, energy: 0.28, spectralCentroidHz: 2900, rmsDB: -24, onsetFlux: 0.12, isAcousticAnalysis: true)
        ]

        #expect(profiles["s::t1"]?.quadrant == .energeticRhythm)
        #expect(profiles["s::t2"]?.quadrant == .healingCalm)
        #expect(profiles["s::t3"]?.quadrant == .lateNightGroove)
        #expect(profiles["s::t4"]?.quadrant == .brightBreezy)

        let calmRadio = TrackMoodEnergyAnalyzer.buildMoodRadioQueue(
            targetValence: -0.8,
            targetEnergy: 0.1,
            tracks: tracks,
            profilesByKey: profiles,
            limit: 4
        )
        #expect(calmRadio.first?.id == "t2")
        #expect(calmRadio.last?.id == "t1")

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mood-cache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let cache = TrackMoodProfileCache(fileURL: cacheURL)
        cache.storeBatch(Array(profiles.values), persist: true)

        let reloaded = TrackMoodProfileCache(fileURL: cacheURL)
        #expect(reloaded.profile(for: "s::t1")?.quadrant == .energeticRhythm)
        #expect(reloaded.profile(for: "s::t2")?.quadrant == .healingCalm)
    }

    // MARK: - Synthetic WAV Helper

    private func writeSyntheticWav(
        to url: URL,
        durationSeconds: Double,
        sampleRate: Double,
        generator: (Double) -> Float
    ) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let frameCount = AVAudioFrameCount(durationSeconds * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            throw CocoaError(.fileWriteUnknown)
        }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) {
            channel[i] = generator(Double(i) / sampleRate)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
