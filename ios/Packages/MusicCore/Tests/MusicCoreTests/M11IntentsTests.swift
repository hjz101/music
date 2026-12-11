import Foundation
import Testing
@testable import MusicCore

@Suite("M11.4 Shortcuts Playlist Intent Matcher")
struct M11IntentsTests {
    @Test("bestMatch prefers exact > shortest prefix > shortest substring and handles empty queries")
    func matchesPlaylistsDeterministically() {
        let candidates = [
            PlaylistMatchCandidate(id: "1", name: "通勤歌单 2026"),
            PlaylistMatchCandidate(id: "2", name: "通勤"),
            PlaylistMatchCandidate(id: "3", name: "深夜助眠纯音乐"),
            PlaylistMatchCandidate(id: "4", name: "Morning Jazz Vibes")
        ]

        #expect(PlaylistIntentMatcher.bestMatch(named: "通勤", in: candidates)?.id == "2")
        #expect(PlaylistIntentMatcher.bestMatch(named: "通勤歌", in: candidates)?.id == "1")
        #expect(PlaylistIntentMatcher.bestMatch(named: "助眠", in: candidates)?.id == "3")
        #expect(PlaylistIntentMatcher.bestMatch(named: "jazz", in: candidates)?.id == "4")
        #expect(PlaylistIntentMatcher.bestMatch(named: "   ", in: candidates) == nil)
        #expect(PlaylistIntentMatcher.bestMatch(named: "不存在的歌单", in: candidates) == nil)
    }
}
