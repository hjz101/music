import Testing
@testable import MusicCore

@Suite("M7.4 Screen Keep-Awake Policy Tests")
struct M7ScreenWakePolicyTests {
    @Test("ScreenAwakePolicy disables idle timer only when foreground active and Driving Mode or NowPlaying keep-awake is active")
    func screenAwakePolicyMatrix() {
        var policy = ScreenAwakePolicy()
        #expect(policy.shouldDisableIdleTimer == false)

        // Foreground + NowPlaying without opt-in -> stays false
        policy.isSceneActive = true
        policy.isNowPlayingVisible = true
        #expect(policy.shouldDisableIdleTimer == false)

        // Foreground + NowPlaying + opt-in -> true
        policy.keepAwakeOnNowPlaying = true
        #expect(policy.shouldDisableIdleTimer == true)

        // Backgrounding MUST always restore idle timer even when Driving Mode is active
        policy.isDrivingModeActive = true
        policy.isSceneActive = false
        #expect(policy.shouldDisableIdleTimer == false)

        // Foreground + Driving Mode stays awake even when NowPlaying opt-in is off
        policy.isSceneActive = true
        policy.keepAwakeOnNowPlaying = false
        policy.isNowPlayingVisible = false
        #expect(policy.shouldDisableIdleTimer == true)

        // Dismissing Driving Mode restores idle timer
        policy.isDrivingModeActive = false
        #expect(policy.shouldDisableIdleTimer == false)
    }
}
