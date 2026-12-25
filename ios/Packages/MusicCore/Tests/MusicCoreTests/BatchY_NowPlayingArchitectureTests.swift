import Foundation
import Testing
@testable import MusicCore

@Suite("Batch Y: Multi-Architecture NowPlaying Skin & Theme Share Code")
struct BatchY_NowPlayingArchitectureTests {

    @Test("Legacy CustomThemeConfig JSON without layoutArchitecture decodes to .xinranClassic")
    func legacyJSONBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "isEnabled": true,
          "name": "复古极光",
          "primaryHex": "#FF4D8D",
          "secondaryHex": "#00E5FF",
          "backgroundBlurRadius": 32,
          "backgroundImageOpacity": 0.42,
          "glassTintStrength": 0.28
        }
        """
        let data = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(CustomThemeConfig.self, from: data)

        #expect(decoded.isEnabled == true)
        #expect(decoded.name == "复古极光")
        #expect(decoded.primaryHex == "#FF4D8D")
        #expect(decoded.secondaryHex == "#00E5FF")
        #expect(decoded.backgroundBlurRadius == 32)
        #expect(decoded.backgroundImageOpacity == 0.42)
        #expect(decoded.glassTintStrength == 0.28)
        #expect(decoded.layoutArchitecture == .xinranClassic)
    }

    @Test("Legacy XINRAN-THEME share code without layoutArchitecture decodes cleanly")
    func legacyShareCodeBackwardCompatibility() {
        let legacyJSON = """
        {"isEnabled":true,"name":"老版本主题","primaryHex":"#112233","secondaryHex":"#445566","backgroundBlurRadius":24,"backgroundImageOpacity":0.30,"glassTintStrength":0.20}
        """
        let legacyShareCode = CustomThemeConfig.sharePrefix + Data(legacyJSON.utf8).base64EncodedString()

        let decoded = CustomThemeConfig.decodeShareCode(legacyShareCode)
        #expect(decoded != nil)
        #expect(decoded?.name == "老版本主题")
        #expect(decoded?.primaryHex == "#112233")
        #expect(decoded?.secondaryHex == "#445566")
        #expect(decoded?.layoutArchitecture == .xinranClassic)
    }

    @Test("Unknown layoutArchitecture string falls back safely to .xinranClassic")
    func unknownLayoutFallback() throws {
        let futureJSON = """
        {
          "isEnabled": true,
          "name": "未来皮肤",
          "primaryHex": "#6C7BFF",
          "secondaryHex": "#34D399",
          "backgroundBlurRadius": 28,
          "backgroundImageOpacity": 0.35,
          "glassTintStrength": 0.24,
          "layoutArchitecture": "holographicDeckV99"
        }
        """
        let decoded = try JSONDecoder().decode(CustomThemeConfig.self, from: Data(futureJSON.utf8))
        #expect(decoded.layoutArchitecture == .xinranClassic)
    }

    @Test("encodeShareCode and decodeShareCode preserve every NowPlayingArchitectureLayout")
    func shareCodeRoundTripAllArchitectures() {
        for layout in NowPlayingArchitectureLayout.allCases {
            let original = CustomThemeConfig(
                isEnabled: true,
                name: "主题-\(layout.rawValue)",
                primaryHex: "#5566FF",
                secondaryHex: "#22CCAA",
                backgroundBlurRadius: 40,
                backgroundImageOpacity: 0.50,
                glassTintStrength: 0.35,
                layoutArchitecture: layout
            )
            let code = original.encodeShareCode()
            #expect(code != nil)
            #expect(code?.hasPrefix(CustomThemeConfig.sharePrefix) == true)

            let restored = CustomThemeConfig.decodeShareCode(code!)
            #expect(restored == original)
            #expect(restored?.layoutArchitecture == layout)
        }
    }

    @Test("NowPlayingArchitectureStore persists selection and syncs from imported CustomThemeConfig")
    @MainActor
    func architectureStorePersistenceAndThemeSync() {
        let suiteName = "com.hjz101.music.tests.architecture.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storeA = NowPlayingArchitectureStore(defaults: defaults)
        #expect(storeA.layout == .xinranClassic)

        storeA.select(.classicVinylDeck)
        #expect(storeA.layout == .classicVinylDeck)
        #expect(storeA.revision == 1)

        // Fresh store instance reading same UserDefaults restores persisted architecture
        let storeB = NowPlayingArchitectureStore(defaults: defaults)
        #expect(storeB.layout == .classicVinylDeck)

        // Syncing from a shared theme updates layout & persists across reloads
        let sharedTheme = CustomThemeConfig(
            isEnabled: true,
            name: "千千复古套装",
            primaryHex: "#22FF88",
            secondaryHex: "#FFB830",
            layoutArchitecture: .retroTTPlayer
        )
        let code = sharedTheme.encodeShareCode()!
        let decodedTheme = CustomThemeConfig.decodeShareCode(code)!
        storeB.syncFromTheme(decodedTheme)
        #expect(storeB.layout == .retroTTPlayer)

        let storeC = NowPlayingArchitectureStore(defaults: defaults)
        #expect(storeC.layout == .retroTTPlayer)

        storeC.reset()
        #expect(storeC.layout == .xinranClassic)
    }
}
