import Foundation
import MusicCore
import MusicMenuBarCore
import Testing

@Suite("M16.1 macOS MenuBar Companion Tests")
struct MacCompanionTests {
    @Test("MenuBarLabelFormatter renders idle, title-artist, active lyric line, and sanitizes/truncates cleanly")
    func menuBarLabelFormatting() {
        #expect(
            MenuBarLabelFormatter.statusTitle(
                track: nil,
                isPlaying: false,
                activeLyricLine: nil,
                showLyricsInMenuBar: true
            ) == ""
        )

        let track = Track(id: "m1", sourceId: "s", sourceKind: .local, title: "晴天", artist: "周杰伦")
        #expect(
            MenuBarLabelFormatter.statusTitle(
                track: track,
                isPlaying: false,
                activeLyricLine: "故事的小黄花",
                showLyricsInMenuBar: true
            ) == "晴天 - 周杰伦"
        )

        #expect(
            MenuBarLabelFormatter.statusTitle(
                track: track,
                isPlaying: true,
                activeLyricLine: "故事的小黄花\n从出生那年就飘着",
                showLyricsInMenuBar: true,
                maxLength: 10
            ) == "故事的小黄花 从出…"
        )

        #expect(MenuBarLabelFormatter.formatTime(125) == "2:05")
        #expect(MenuBarLabelFormatter.formatTime(-5) == "0:00")
    }

    @MainActor
    @Test("MacCompanionStore initializes with MusicCore in-memory store and manages favorites & lyrics")
    func macCompanionStoreBootstrapAndFavorites() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCompanionTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MacCompanionStore(inMemory: true, baseDirectory: dir)
        await store.bootstrapIfNeeded()
        #expect(store.menuBarTitle == "")

        let sample = Track(id: "t1", sourceId: "local", sourceKind: .local, title: "Demo Song", artist: "Tester")
        store.libraryStore.toggleFavorite(sample)
        #expect(store.libraryStore.isFavorite(sample))
        #expect(store.libraryStore.favorites.count == 1)

        // EQ preset mutation preserves existing M14 DSP properties
        store.playerService.equalizerSettings.stereoWidth = 1.6
        store.playerService.equalizerSettings.silenceSkipEnabled = true
        store.applyEqualizerPreset(.bassBoost)
        #expect(store.playerService.equalizerSettings.preset == .bassBoost)
        #expect(store.playerService.equalizerSettings.stereoWidth == 1.6)
        #expect(store.playerService.equalizerSettings.silenceSkipEnabled == true)

        // Empty search cancels & clears isSearching cleanly
        store.searchQuery = ""
        store.performSearch()
        #expect(store.isSearching == false)
    }

    @MainActor
    @Test("MacCompanionStore dispatches incoming LAN handoff play, transport, and pairing verification")
    func macCompanionStoreLANHandoffDispatch() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCompanionHandoffTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = MacCompanionStore(inMemory: true, baseDirectory: dir)
        await store.bootstrapIfNeeded()

        let track = Track(
            id: "handoff-42",
            sourceId: "wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: "夜曲",
            artist: "周杰伦",
            duration: 226
        )

        // Pairing code enforcement rejects mismatched token
        store.handoffBridge.pairCode = "7788"
        store.handoffBridge.requirePairCode = true
        let rejected = store.handleIncomingHandoffEnvelope(
            HandoffEnvelope(
                senderDeviceId: "iphone-1",
                senderName: "My iPhone",
                senderRole: .ios,
                pairCode: "0000",
                command: .handoffPlay(track: track, positionSeconds: 64.5, autoplay: false)
            )
        )
        #expect(rejected.ok == false)
        #expect(store.playerService.currentTrack == nil)

        // Matching pair code restores track + exact position cleanly
        let accepted = store.handleIncomingHandoffEnvelope(
            HandoffEnvelope(
                senderDeviceId: "iphone-1",
                senderName: "My iPhone",
                senderRole: .ios,
                pairCode: "7788",
                command: .handoffPlay(track: track, positionSeconds: 64.5, autoplay: false)
            )
        )
        #expect(accepted.ok == true)
        #expect(store.playerService.currentTrack?.id == "handoff-42")
        #expect(abs(store.playerService.currentTime - 64.5) < 0.01)
        #expect(accepted.device?.role == .macOS)
        #expect(accepted.device?.nowPlayingTitle == "夜曲")

        // Volume and status commands update state cleanly
        let volResp = store.handleIncomingHandoffEnvelope(
            HandoffEnvelope(
                senderDeviceId: "iphone-1",
                senderName: "My iPhone",
                senderRole: .ios,
                pairCode: "7788",
                command: .setVolume(0.65)
            )
        )
        #expect(volResp.ok == true)
        #expect(abs(store.playerService.alarmVolumeFactor - 0.65) < 0.01)

        let statusResp = store.handleIncomingHandoffEnvelope(
            HandoffEnvelope(
                senderDeviceId: "iphone-1",
                senderName: "My iPhone",
                senderRole: .ios,
                pairCode: "7788",
                command: .requestStatus
            )
        )
        #expect(statusResp.ok == true)
        #expect(statusResp.device?.nowPlayingTitle == "夜曲")
    }
}
