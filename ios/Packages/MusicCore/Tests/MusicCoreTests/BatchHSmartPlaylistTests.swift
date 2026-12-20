import Foundation
import Testing
@testable import MusicCore

@Suite("Batch H: Smart Prompt Playlist Engine")
struct BatchHSmartPlaylistTests {
    @Test("SmartPlaylistIntentParser parses Chinese scene/mood prompts into concrete queries")
    func parseChineseScenePrompt() {
        let plan = SmartPlaylistIntentParser.parse("深夜雨天写代码 轻音乐")
        #expect(!plan.searchQueries.isEmpty)
        #expect(plan.moodTags.contains("专注沉浸") || plan.moodTags.contains("深夜治愈"))
        #expect(plan.localKeywords.contains("piano") || plan.localKeywords.contains("雨"))
    }

    @Test("SmartPlaylistIntentParser scores matching local tracks accurately")
    func scoreLocalTracks() {
        let plan = SmartPlaylistIntentParser.parse("90年代 粤语怀旧 陈奕迅")
        let tracks = [
            Track(id: "1", sourceId: "local", sourceKind: .local, title: "富士山下", artist: "陈奕迅", album: "What's Going On"),
            Track(id: "2", sourceId: "local", sourceKind: .local, title: "Workout Beat", artist: "DJ Gym", album: "EDM")
        ]
        let matched = SmartPlaylistIntentParser.scoreLocalCandidates(tracks, plan: plan)
        #expect(matched.first?.id == "1")
    }

    @Test("SmartPlaylistIntentParser parses external AI JSON wrapped in markdown fences")
    func parseExternalAIJSON() {
        let raw = """
        ```json
        {"playlistName":"雨夜编码","moodTags":["雨夜","专注"],"queries":["坂本龙一 Merry Christmas Mr. Lawrence","久石让 Summer"]}
        ```
        """
        let plan = SmartPlaylistIntentParser.parseExternalAIJSON(raw, fallbackPrompt: "雨夜写代码")
        #expect(plan != nil)
        #expect(plan?.usedExternalAI == true)
        #expect(plan?.suggestedName == "雨夜编码")
        #expect(plan?.searchQueries.count == 2)
    }
}
