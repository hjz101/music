import Foundation
import Testing
@testable import MusicCore

@Suite("M13.1 Karaoke LRC/YRC, Pronunciation Engine & Offline Lyric Cache")
struct M13LyricsTests {
    @Test("Enhanced LRC preserves word-level segments and clean line text")
    func enhancedLRCWordSegments() {
        let raw = """
        [00:10.00]<00:10.00>天<00:10.40>青<00:10.80>色<00:11.20>等烟雨
        [00:15.00]普通行歌词
        """
        let doc = LRCParser.parse(lyric: raw)
        #expect(doc.hasWordTiming)
        #expect(doc.lines.count == 2)
        #expect(doc.lines[0].text == "天青色等烟雨")
        #expect(doc.lines[0].segments.count == 4)
        #expect(doc.lines[0].segments[0].text == "天")
        #expect(abs(doc.lines[0].segments[0].startTime - 10.0) < 0.01)
        #expect(abs(doc.lines[0].segments[0].endTime - 10.4) < 0.01)
        #expect(doc.lines[0].segments[0].progress(at: 10.2) > 0.4)
        #expect(doc.lines[1].segments.isEmpty)
    }

    @Test("NetEase YRC line and word timing parses accurately")
    func yrcParsing() {
        let yrc = """
        [12000,3000](12000,500,0)素(12500,500,0)胚(13000,1000,0)勾勒(14000,1000,0)出青花
        [16000,2000](16000,1000,0)笔锋(17000,1000,0)浓转淡
        """
        let doc = LRCParser.parse(lyric: yrc)
        #expect(doc.isSynced)
        #expect(doc.hasWordTiming)
        #expect(doc.lines.count == 2)
        #expect(doc.lines[0].text == "素胚勾勒出青花")
        #expect(abs(doc.lines[0].time - 12.0) < 0.01)
        #expect(doc.lines[0].segments.count == 4)
        #expect(doc.lines[0].segments[2].text == "勾勒")
        #expect(abs(doc.lines[0].segments[2].startTime - 13.0) < 0.01)
        #expect(abs(doc.lines[0].segments[2].endTime - 14.0) < 0.01)
    }

    @Test("Pronunciation engine transliterates Japanese, Korean, and optional Chinese Pinyin")
    func pronunciationEngine() {
        let jp = LyricPronunciationEngine.pronunciation(for: "ありがとう世界", mode: .foreignOnly)
        #expect(jp != nil)
        #expect(jp?.lowercased().contains("arigat") == true)

        let kr = LyricPronunciationEngine.pronunciation(for: "사랑해요", mode: .foreignOnly)
        #expect(kr != nil)
        #expect(kr?.lowercased().contains("salang") == true || kr?.lowercased().contains("sarang") == true)

        // Foreign-only skips pure Chinese; allIncludingPinyin adds Pinyin
        #expect(LyricPronunciationEngine.pronunciation(for: "天青色等烟雨", mode: .foreignOnly) == nil)
        let zh = LyricPronunciationEngine.pronunciation(for: "天青色等烟雨", mode: .allIncludingPinyin)
        #expect(zh != nil)
        #expect(zh?.lowercased().contains("tiān") == true || zh?.lowercased().contains("tian") == true)

        // Off mode always nil
        #expect(LyricPronunciationEngine.pronunciation(for: "ありがとう", mode: .off) == nil)
    }

    @Test("LyricCacheStore caches payloads, enforces LRU limit, and serves offline fallback")
    func lyricCacheStoreLRU() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusicCore-M13LyricCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = LyricCacheStore(directory: dir, maxEntries: 10)
        let t1 = Track(id: "1", sourceId: "s1", sourceKind: .plugin, title: "A", artist: "X")
        cache.save(
            payload: LyricPayload(rawLyric: "[00:01.00]Hello", translation: "[00:01.00]你好"),
            for: t1
        )
        let loaded = cache.loadDocument(for: t1)
        #expect(loaded?.lines.count == 1)
        #expect(loaded?.lines.first?.translation == "你好")

        for i in 2...15 {
            let t = Track(id: "\(i)", sourceId: "s1", sourceKind: .plugin, title: "T\(i)", artist: "X")
            cache.save(payload: LyricPayload(rawLyric: "[00:01.00]Line \(i)", translation: nil), for: t)
        }
        #expect(cache.cachedCount() <= 10)
    }
}
