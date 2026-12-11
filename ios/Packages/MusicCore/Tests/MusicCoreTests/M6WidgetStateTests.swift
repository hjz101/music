import Foundation
import MusicWidgetShared
import Testing

@Suite("M6 Widget State & Deep Links Tests")
struct M6WidgetStateTests {
    @Test("SharedNowPlayingSnapshot round-trips and clamps progress")
    func snapshotRoundTripAndProgress() throws {
        let suite = "com.hjz101.music.tests.widget.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(SharedWidgetStore.load(defaults: defaults) == .empty)
        #expect(SharedWidgetStore.load(defaults: defaults).hasTrack == false)

        let snap = SharedNowPlayingSnapshot(
            trackId: "p1::t1",
            title: "夜曲",
            artist: "周杰伦",
            album: "十一月的萧邦",
            isPlaying: true,
            qualityLabel: "LOSSLESS",
            currentTime: 60,
            duration: 240
        )
        SharedWidgetStore.save(snap, defaults: defaults)

        let loaded = SharedWidgetStore.load(defaults: defaults)
        #expect(loaded.hasTrack == true)
        #expect(loaded.title == "夜曲")
        #expect(loaded.artist == "周杰伦")
        #expect(loaded.isPlaying == true)
        #expect(abs(loaded.progress - 0.25) < 0.0001)

        let overflow = SharedNowPlayingSnapshot(
            trackId: "x",
            title: "A",
            artist: "B",
            isPlaying: false,
            qualityLabel: "320K",
            currentTime: 999,
            duration: 100
        )
        #expect(overflow.progress == 1.0)

        let zeroDur = SharedNowPlayingSnapshot(
            trackId: "x",
            title: "A",
            artist: "B",
            isPlaying: false,
            qualityLabel: "128K",
            currentTime: 10,
            duration: 0
        )
        #expect(zeroDur.progress == 0.0)

        SharedWidgetStore.clear(defaults: defaults)
        #expect(SharedWidgetStore.load(defaults: defaults) == .empty)
    }

    @Test("WidgetDeepLink generates and parses all actions cleanly")
    func deepLinkParsing() {
        for action in WidgetDeepLink.Action.allCases {
            let url = WidgetDeepLink.url(for: action)
            #expect(WidgetDeepLink.parse(url) == action)
        }
        #expect(WidgetDeepLink.parse(URL(string: "https://example.com/action/next")!) == nil)
        #expect(WidgetDeepLink.parse(URL(string: "musicapp://other/next")!) == nil)
        #expect(WidgetDeepLink.parse(URL(string: "musicapp://action/unknown")!) == nil)
    }
}
