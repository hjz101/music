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
}
