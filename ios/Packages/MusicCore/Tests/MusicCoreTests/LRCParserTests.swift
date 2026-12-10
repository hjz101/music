import Testing
@testable import MusicCore

@Suite("LRCParser")
struct LRCParserTests {
    @Test func parsesMultiTimestampOffsetAndTranslation() {
        let lrc = """
        [ti:Test]
        [offset:500]
        [00:01.00][00:10.500]First chorus
        [00:05.25]Second line
        [invalid]Ignored timestamp
        """
        let tlyric = """
        [00:01.03]第一段副歌
        [00:05.25]第二行
        [00:10.50]第一段副歌
        """
        let doc = LRCParser.parse(lyric: lrc, translation: tlyric)
        #expect(doc.offsetMilliseconds == 500)
        #expect(doc.lines.count == 3)
        #expect(abs(doc.lines[0].time - 0.5) < 0.001)
        #expect(doc.lines[0].text == "First chorus")
        #expect(doc.lines[0].translation == "第一段副歌")
        #expect(abs(doc.lines[1].time - 4.75) < 0.001)
        #expect(doc.lines[1].translation == "第二行")
        #expect(abs(doc.lines[2].time - 10.0) < 0.001)
    }

    @Test func activeLineIndexBinarySearchHandlesBoundaries() {
        let doc = LRCParser.parse(lyric: "[00:02.00]A\n[00:05.00]B\n[00:09.00]C")
        #expect(doc.activeLineIndex(at: 0.0) == nil)
        #expect(doc.activeLineIndex(at: 1.99) == nil)
        #expect(doc.activeLineIndex(at: 2.0) == 0)
        #expect(doc.activeLineIndex(at: 4.99) == 0)
        #expect(doc.activeLineIndex(at: 5.0) == 1)
        #expect(doc.activeLineIndex(at: 99.0) == 2)
        #expect(LRCParser.parse(lyric: "").activeLineIndex(at: 1.0) == nil)
    }
}
