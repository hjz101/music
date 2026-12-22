import Foundation
import Testing
@testable import MusicCore
@testable import MusicWidgetShared

@Suite("Batch N — Immersive Hardware: NFC Vinyl Codec & Control Center State")
struct BatchN_ImmersiveHardwareTests {
    @Test("Vinyl links retain complete source identifiers even for folder tracks")
    func longSourceIdentity() throws {
        let source = "local.folder.658649DD-B881-4687-846E-D621F9F00B23"
        let track = Track(id: "42", sourceId: source, sourceKind: .local, title: "夜曲", artist: "歌手")
        let url = try NFCVinylLinkCodec.encode(.init(kind: .track, id: track.id, sourceId: source))
        let decoded = try NFCVinylLinkCodec.decode(url)
        #expect(decoded.sourceId == source)
        let other = Track(id: "42", sourceId: source + "-other", sourceKind: .local, title: "Other", artist: "")
        #expect(decoded.matchingTrack(in: [other, track]) == track)
        #expect(decoded.matchingTrack(in: [other]) == nil)
        let old = NFCVinylPayload(kind: .track, id: track.id, sourceId: String(source.prefix(32)))
        #expect(old.matchingTrack(in: [track, track]) == track)
        #expect(old.matchingTrack(in: [track, other]) == nil)
        let shortURL = try NFCVinylLinkCodec.encode(NFCVinylLinkCodec.payload(for: track).identityOnly)
        #expect(try NFCVinylLinkCodec.decode(shortURL).matchingTrack(in: [other, track]) == track)
    }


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

    @Test("A favorite request is idempotent and belongs to the exact source and song shown")
    func controlCenterSharedStateTransitions() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let snapshot = SharedNowPlayingSnapshot(trackId: "providerA::1", title: "晴天", artist: "歌手", isPlaying: true, qualityLabel: "FLAC")
        SharedWidgetStore.save(snapshot, defaults: defaults)
        let renderedKey = SharedWidgetStore.load(defaults: defaults).trackId
        let current = Track(id: "1", sourceId: "providerA", sourceKind: .plugin, title: "晴天", artist: "歌手")
        let next = Track(id: "1", sourceId: "providerB", sourceKind: .plugin, title: "晴天", artist: "歌手")
        func changeNeeded(_ track: Track, _ isFavorite: Bool, _ desired: Bool) -> Bool {
            let state = MusicControlState(trackID: "\(track.sourceId)::\(track.id)", isFavorite: isFavorite, sleepLabel: "剩余 3 首")
            state.saveIfChanged(defaults: defaults)
            let saved = MusicControlState.load(defaults: defaults)
            #expect(saved.sleepLabel == "剩余 3 首")
            #expect(!state.saveIfChanged(defaults: defaults))
            return saved.shouldSetFavorite(desired, for: renderedKey)
        }
        #expect(changeNeeded(current, false, true))
        #expect(!changeNeeded(current, true, true))
        #expect(!changeNeeded(current, false, false))
        #expect(changeNeeded(current, true, false))
        #expect(!changeNeeded(next, false, true))
        #expect(!changeNeeded(next, true, false))
        SharedWidgetStore.clear(defaults: defaults)
        #expect(!SharedWidgetStore.load(defaults: defaults).hasTrack)
    }
}
