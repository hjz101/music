import Foundation
import Testing
@testable import MusicCore

@Suite("M8.3 Home Screen Quick Actions")
struct M8QuickActionTests {
    @Test("Static and dynamic quick actions are strictly disjoint and stay within iOS 4-item limit")
    func disjointAndWithinLimit() {
        let staticSet = Set(HomeQuickAction.staticActions)
        let dynamicSet = Set(HomeQuickAction.dynamicActions)
        #expect(staticSet.isDisjoint(with: dynamicSet))
        #expect(staticSet.count + dynamicSet.count == 4)
        #expect(staticSet.union(dynamicSet) == Set(HomeQuickAction.allCases))

        for action in HomeQuickAction.allCases {
            #expect(HomeQuickAction(rawValue: action.rawValue) == action)
        }
    }

    @Test("Dynamic quick action descriptors reflect active track, playback state, and favorites count")
    func dynamicDescriptorContent() {
        let playing = HomeQuickActionBuilder.buildDynamicDescriptors(
            currentTrackTitle: "晴天",
            currentTrackArtist: "周杰伦",
            isPlaying: true,
            favoritesCount: 42
        )
        #expect(playing.count == 2)
        #expect(playing[0].action == .resumePlayback)
        #expect(playing[0].title == "暂停播放")
        #expect(playing[0].subtitle == "晴天 · 周杰伦")
        #expect(playing[0].systemImageName == "pause.fill")
        #expect(playing[1].action == .shuffleFavorites)
        #expect(playing[1].subtitle == "共 42 首收藏")

        let idle = HomeQuickActionBuilder.buildDynamicDescriptors(
            currentTrackTitle: nil,
            currentTrackArtist: nil,
            isPlaying: false,
            favoritesCount: 0
        )
        #expect(idle[0].title == "继续播放")
        #expect(idle[0].subtitle == nil)
        #expect(idle[0].systemImageName == "play.fill")
        #expect(idle[1].subtitle == "随机播放曲库")
    }
}
