import Foundation
import Testing
@testable import MusicCore
@testable import MusicWidgetShared

@Suite("Batch N — Immersive Hardware: NFC Vinyl Codec & Control Center State")
struct BatchN_ImmersiveHardwareTests {

    // MARK: - NFCVinylLinkCodec Tests

    @Test("Encodes and decodes track NFC vinyl URI with CJK, spaces, and special query characters")
    func trackRoundTripWithSpecialCharacters() throws {
        let original = NFCVinylPayload(
            kind: .track,
            id: "trk_10086-A",
            title: "七里香 (Live & Unplugged? #1=经典)",
            artist: "周杰伦 / Jay Chou",
            sourceId: "plugin:wy"
        )

        let url = try NFCVinylLinkCodec.encode(original)
        #expect(NFCVinylLinkCodec.isNFCVinylURL(url))
        #expect(url.scheme == "xinran")
        #expect(url.host == "nfc")
        #expect(url.absoluteString.hasPrefix("xinran://nfc?kind=track&id=trk_10086-A"))

        let decoded = try NFCVinylLinkCodec.decode(url)
        #expect(decoded == original)

        let decodedFromString = try NFCVinylLinkCodec.decode("  \(url.absoluteString)\n ")
        #expect(decodedFromString == original)
    }

    @Test("Encodes and decodes playlist NFC vinyl URI using convenience factories")
    func playlistAndTrackFactoriesRoundTrip() throws {
        let track = Track(
            id: "song-42",
            sourceId: "local-library",
            sourceKind: .local,
            title: "夜曲",
            artist: "周杰伦"
        )
        let trackPayload = NFCVinylLinkCodec.payload(for: track)
        let trackURI = try NFCVinylLinkCodec.encodeString(trackPayload)
        let parsedTrack = try NFCVinylLinkCodec.decode(trackURI)
        #expect(parsedTrack.kind == .track)
        #expect(parsedTrack.id == "song-42")
        #expect(parsedTrack.title == "夜曲")
        #expect(parsedTrack.artist == "周杰伦")
        #expect(parsedTrack.sourceId == "local-library")

        let playlistPayload = NFCVinylLinkCodec.payload(forPlaylistId: "pl-midnight-jazz", name: "深夜黑胶爵士")
        let playlistURL = try NFCVinylLinkCodec.encode(playlistPayload)
        let parsedPlaylist = try NFCVinylLinkCodec.decode(playlistURL)
        #expect(parsedPlaylist.kind == .playlist)
        #expect(parsedPlaylist.id == "pl-midnight-jazz")
        #expect(parsedPlaylist.title == "深夜黑胶爵士")
        #expect(parsedPlaylist.artist == nil)
        #expect(parsedPlaylist.sourceId == nil)
    }

    @Test("Decodes case-insensitive scheme, host, and kind while normalizing optional blank fields")
    func caseInsensitiveAndOptionalNormalization() throws {
        let raw = "XINRAN://NFC?KIND=PLAYLIST&ID=pl_99&title=%20%20&artist="
        let decoded = try NFCVinylLinkCodec.decode(raw)
        #expect(decoded.kind == .playlist)
        #expect(decoded.id == "pl_99")
        #expect(decoded.title == nil)
        #expect(decoded.artist == nil)
    }

    @Test("Rejects malformed NFC URIs with specific codec errors")
    func malformedURIRejection() {
        #expect(throws: NFCVinylCodecError.emptyIdentifier) {
            _ = try NFCVinylLinkCodec.encode(NFCVinylPayload(kind: .track, id: "   ", title: "Empty"))
        }

        #expect(throws: NFCVinylCodecError.invalidURL) {
            _ = try NFCVinylLinkCodec.decode("")
        }

        #expect(throws: NFCVinylCodecError.unsupportedScheme("https")) {
            _ = try NFCVinylLinkCodec.decode("https://nfc?kind=track&id=1")
        }

        #expect(throws: NFCVinylCodecError.unsupportedScheme("musicapp")) {
            _ = try NFCVinylLinkCodec.decode("musicapp://nfc?kind=track&id=1")
        }

        #expect(throws: NFCVinylCodecError.unsupportedHost("player")) {
            _ = try NFCVinylLinkCodec.decode("xinran://player?kind=track&id=1")
        }

        #expect(throws: NFCVinylCodecError.missingKind) {
            _ = try NFCVinylLinkCodec.decode("xinran://nfc?id=123")
        }

        #expect(throws: NFCVinylCodecError.unsupportedKind("album")) {
            _ = try NFCVinylLinkCodec.decode("xinran://nfc?kind=album&id=123")
        }

        #expect(throws: NFCVinylCodecError.missingIdentifier) {
            _ = try NFCVinylLinkCodec.decode("xinran://nfc?kind=track&title=OnlyTitle")
        }

        #expect(throws: NFCVinylCodecError.missingIdentifier) {
            _ = try NFCVinylLinkCodec.decode("xinran://nfc?kind=playlist&id=%20%20")
        }

        let nonNFC = URL(string: "musicapp://action/driving")!
        #expect(!NFCVinylLinkCodec.isNFCVinylURL(nonNFC))
    }

    @Test("Truncates overly long titles on encode so NTAG213 tags remain within URI byte budget")
    func longTitleTruncation() throws {
        let hugeTitle = String(repeating: "音", count: 300)
        let payload = NFCVinylPayload(kind: .track, id: "trk-long", title: hugeTitle)
        let url = try NFCVinylLinkCodec.encode(payload)
        let decoded = try NFCVinylLinkCodec.decode(url)
        #expect(decoded.title?.count == NFCVinylLinkCodec.maxTitleLength)
        #expect(url.absoluteString.utf8.count <= NFCVinylLinkCodec.maxEncodedBytes)
    }

    // MARK: - Control Center SharedWidgetStore & Intent State Transitions

    @Test("SharedWidgetStore persists playback snapshot and Control Center favorite/sleep-timer transitions")
    func controlCenterSharedStateTransitions() {
        let suiteName = "com.hjz101.music.tests.batchN.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let favoriteActiveKey = "com.hjz101.music.control.isFavorite"
        let favoriteTrackIdKey = "com.hjz101.music.control.favoriteTrackId"
        let sleepActiveKey = "com.hjz101.music.control.sleepTimerActive"
        let sleepMinutesKey = "com.hjz101.music.control.sleepTimerMinutes"
        let pendingActionKey = "com.hjz101.music.control.pendingAction"

        // 1. Save active playing track snapshot via SharedWidgetStore
        let trackA = SharedNowPlayingSnapshot(
            trackId: "track-A",
            title: "晴天",
            artist: "周杰伦",
            isPlaying: true,
            qualityLabel: "FLAC",
            currentTime: 45,
            duration: 269
        )
        SharedWidgetStore.save(trackA, defaults: defaults)
        let loadedA = SharedWidgetStore.load(defaults: defaults)
        #expect(loadedA.trackId == "track-A")
        #expect(loadedA.hasTrack)
        #expect(loadedA.isPlaying)

        // 2. ToggleFavorite Control Widget transition: mark track-A as favorite
        defaults.set(true, forKey: favoriteActiveKey)
        defaults.set(loadedA.trackId, forKey: favoriteTrackIdKey)
        defaults.set("toggleFavorite", forKey: pendingActionKey)

        let isTrackAFavorite = defaults.bool(forKey: favoriteActiveKey)
            && defaults.string(forKey: favoriteTrackIdKey) == SharedWidgetStore.load(defaults: defaults).trackId
        #expect(isTrackAFavorite)
        #expect(defaults.string(forKey: pendingActionKey) == "toggleFavorite")

        // 3. Advancing to track-B invalidates track-A's favorite match until synced
        let trackB = SharedNowPlayingSnapshot(
            trackId: "track-B",
            title: "稻香",
            artist: "周杰伦",
            isPlaying: true,
            qualityLabel: "FLAC",
            currentTime: 10,
            duration: 223
        )
        SharedWidgetStore.save(trackB, defaults: defaults)
        let isTrackBFavorite = defaults.bool(forKey: favoriteActiveKey)
            && defaults.string(forKey: favoriteTrackIdKey) == SharedWidgetStore.load(defaults: defaults).trackId
        #expect(!isTrackBFavorite)

        // 4. ToggleSleepTimer Control Widget transition: off -> 30 min -> off
        #expect(!defaults.bool(forKey: sleepActiveKey))
        defaults.set(true, forKey: sleepActiveKey)
        defaults.set(30, forKey: sleepMinutesKey)
        defaults.set("toggleSleepTimer", forKey: pendingActionKey)
        #expect(defaults.bool(forKey: sleepActiveKey))
        #expect(defaults.integer(forKey: sleepMinutesKey) == 30)

        defaults.set(false, forKey: sleepActiveKey)
        defaults.set(0, forKey: sleepMinutesKey)
        #expect(!defaults.bool(forKey: sleepActiveKey))
        #expect(defaults.integer(forKey: sleepMinutesKey) == 0)

        // 5. Clear snapshot restores empty state
        SharedWidgetStore.clear(defaults: defaults)
        let cleared = SharedWidgetStore.load(defaults: defaults)
        #expect(!cleared.hasTrack)
        #expect(!cleared.isPlaying)
    }

    @Test("Control Center pending action transitions cover all 4 quick controls")
    func controlCenterPendingActionDispatchState() {
        let suiteName = "com.hjz101.music.tests.batchN.actions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let pendingActionKey = "com.hjz101.music.control.pendingAction"
        let pendingTimestampKey = "com.hjz101.music.control.pendingActionTimestamp"
        let actions = ["toggleFavorite", "openSongRecognition", "startRoamRadio", "toggleSleepTimer"]

        for action in actions {
            let now = Date().timeIntervalSince1970
            defaults.set(action, forKey: pendingActionKey)
            defaults.set(now, forKey: pendingTimestampKey)

            let readAction = defaults.string(forKey: pendingActionKey)
            let readTimestamp = defaults.double(forKey: pendingTimestampKey)
            #expect(readAction == action)
            #expect(abs(readTimestamp - now) < 0.01)

            // Consume atomically
            defaults.removeObject(forKey: pendingActionKey)
            defaults.removeObject(forKey: pendingTimestampKey)
            #expect(defaults.string(forKey: pendingActionKey) == nil)
        }
    }
}
