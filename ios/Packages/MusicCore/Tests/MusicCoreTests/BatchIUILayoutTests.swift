import Foundation
import Testing
@testable import MusicCore

@Suite("Batch I: UI Layout Customization")
struct BatchIUILayoutTests {
    @Test("UILayoutCustomizationStore persists section visibility, reorder, and reset")
    @MainActor
    func persistAndReorder() {
        let suiteName = "test.uilayout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UILayoutCustomizationStore(defaults: defaults)
        #expect(store.visibleDiscoverSections.count == DiscoverSectionKind.allCases.count)

        store.setDiscoverSection(.hotSearch, visible: false)
        store.setPlayerTool(.dlna, visible: false)
        store.moveDiscoverSections(fromOffsets: IndexSet(integer: 0), toOffset: 3)

        let reloaded = UILayoutCustomizationStore(defaults: defaults)
        #expect(!reloaded.isDiscoverSectionVisible(.hotSearch))
        #expect(!reloaded.isPlayerToolVisible(.dlna))
        #expect(reloaded.preferences.discoverOrder[2] == .featuredCharts)

        reloaded.applyMinimalistPreset()
        #expect(!reloaded.isDiscoverSectionVisible(.hotArtists))
        #expect(!reloaded.isPlayerToolVisible(.driving))

        reloaded.resetDefaults()
        #expect(reloaded.visibleDiscoverSections.count == DiscoverSectionKind.allCases.count)
        #expect(reloaded.isPlayerToolVisible(.dlna))
    }
}
