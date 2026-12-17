import Foundation
import Testing
@testable import MusicCore

@Suite("M9.2 Bilingual Lyrics & Enhanced LRC")
struct M9BilingualLyricsTests {
    @Test("Empty translations do not enable translation controls and lyric timing follows backward seeks")
    func translationAndSeekBoundaries() {
        let first = LyricLine(id: 30, time: 2, text: "First", translation: " \n\t ")
        let last = LyricLine(id: 40, time: 6, text: "Last", translation: "末行")
        #expect(!LyricDocument(lines: [first]).hasTranslation)
        let document = LyricDocument(lines: [first, last])
        #expect(document.hasTranslation)
        #expect(document.activeLineIndex(at: 6) == 1)
        #expect(document.activeLineIndex(at: 5.9) == 0)
        #expect(document.activeLineIndex(at: 2, extraOffsetSeconds: -0.5) == nil)
    }

    @Test("Single-file dual-timestamp bilingual LRC merges pairs, keeps 3+ same-timestamp lines separate, and strips credit headers")
    func inlineDualTimestampBilingualMerge() throws {
        let lrc = """
        [00:00.00]作词：A
        [00:00.00]作曲：B
        [00:00.00]编曲：C
        [00:01.00]Intro line 1
        [00:01.00]Intro line 2
        [00:01.00]Intro line 3
        [00:12.34]Hello from the other side
        [00:12.34]来自彼岸的问候
        [00:18.50]I must have called a thousand times
        [00:18.51]我一定打过上千次电话
        [00:25.00]Instrumental solo
        """
        let doc = LRCParser.parse(lyric: lrc)
        #expect(doc.hasTranslation == true)
        try #require(doc.lines.count == 6)
        // Non-sung credit headers are stripped while 3+ same-timestamp sung lines stay separate
        #expect(doc.lines[0].text == "Intro line 1")
        #expect(doc.lines[0].translation == nil)
        #expect(doc.lines[1].text == "Intro line 2")
        #expect(doc.lines[2].text == "Intro line 3")
        // Dual-timestamp lines merge into text + translation
        #expect(doc.lines[3].text == "Hello from the other side")
        #expect(doc.lines[3].translation == "来自彼岸的问候")
        #expect(doc.lines[4].text == "I must have called a thousand times")
        #expect(doc.lines[4].translation == "我一定打过上千次电话")
        #expect(doc.lines[5].text == "Instrumental solo")
        #expect(doc.lines[5].translation == nil)
    }

    @Test("Enhanced LRC inline word-level timestamps are stripped cleanly")
    func stripsInlineWordTimestamps() {
        let enhanced = "[00:05.10]<00:05.10>Hello <00:05.50>world <00:06.000>today"
        let doc = LRCParser.parse(lyric: enhanced)
        #expect(doc.lines.count == 1)
        #expect(doc.lines[0].text == "Hello world today")
        #expect(doc.hasTranslation == false)
    }

    @Test("LyricDisplayMode formats bilingual, originalOnly, and translationOnly with fallback")
    func displayModeFormatting() {
        let bilingualLine = LyricLine(id: 0, time: 10, text: "Hello", translation: "你好")
        let plainLine = LyricLine(id: 1, time: 20, text: "Solo", translation: nil)

        #expect(LyricDisplayMode.bilingual.formattedLines(for: bilingualLine) == ("Hello", "你好"))
        #expect(LyricDisplayMode.originalOnly.formattedLines(for: bilingualLine) == ("Hello", nil))
        #expect(LyricDisplayMode.translationOnly.formattedLines(for: bilingualLine) == ("你好", nil))
        // Fallback to original when translation is missing
        #expect(LyricDisplayMode.translationOnly.formattedLines(for: plainLine) == ("Solo", nil))

        #expect(LyricDisplayMode.bilingual.next == .originalOnly)
        #expect(LyricDisplayMode.originalOnly.next == .translationOnly)
        #expect(LyricDisplayMode.translationOnly.next == .bilingual)
    }
}
