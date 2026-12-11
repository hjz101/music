import Foundation
import Testing
@testable import MusicWidgetShared

@Suite("M8.4 Control Center ControlWidget Shared State & Intents")
struct M8ControlWidgetTests {
    @Test("WidgetDeepLink round-trips play, pause, and driving mode actions")
    func deepLinkControlActionsRoundTrip() {
        let actions: [WidgetDeepLink.Action] = [.open, .togglePlayPause, .play, .pause, .next, .previous, .openDrivingMode]
        for action in actions {
            let url = WidgetDeepLink.url(for: action)
            #expect(WidgetDeepLink.parse(url) == action)
        }
        #expect(WidgetDeepLink.url(for: .openDrivingMode).absoluteString == "musicapp://action/driving")
        #expect(WidgetDeepLink.parse(URL(string: "musicapp://action/DRIVING")!) == .openDrivingMode)
        #expect(WidgetDeepLink.parse(URL(string: "musicapp://action/unknown")!) == nil)
    }

    @Test("WidgetPlaybackBridge dispatches play, pause, and driving mode actions")
    @MainActor
    func bridgeDispatchesControlActions() async {
        let previous = WidgetPlaybackBridge.handler
        defer { WidgetPlaybackBridge.handler = previous }

        var received: [WidgetDeepLink.Action] = []
        WidgetPlaybackBridge.handler = { action in
            received.append(action)
        }

        await WidgetPlaybackBridge.handler?(.play)
        await WidgetPlaybackBridge.handler?(.pause)
        await WidgetPlaybackBridge.handler?(.openDrivingMode)

        #expect(received == [.play, .pause, .openDrivingMode])
    }
}
