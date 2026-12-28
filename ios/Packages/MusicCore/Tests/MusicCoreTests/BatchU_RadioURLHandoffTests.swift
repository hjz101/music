import Foundation
import MusicCore
import MusicWidgetShared
import Testing

@Suite("Batch U — Auto-Queue Radio, External URL Scheme Router, and LAN Device Handoff Protocol")
struct BatchU_RadioURLHandoffTests {

    // MARK: - Feature #7: Auto-Queue Acoustic Similarity Radio

    @Test("AutoQueueRadioEngine ranks by acoustic mood + BPM (including half/double time) and deduplicates queue/history")
    func autoQueueAcousticAndBPMRanking() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BatchURadioTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let moodCache = TrackMoodProfileCache(fileURL: tempDir.appendingPathComponent("mood.json"))
        let defaultsSuite = "com.hjz101.music.tests.batchU.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let bpmCache = BPMAnalysisCache(defaults: defaults, storageKey: "bpm.test")

        let seed = Track(id: "seed", sourceId: "lib", sourceKind: .local, title: "Midnight Drive", artist: "Artist A", album: "Night")
        let closeMatch = Track(id: "close", sourceId: "lib", sourceKind: .local, title: "Neon Pulse", artist: "Artist B", album: "City")
        let halfTimeMatch = Track(id: "half", sourceId: "lib", sourceKind: .local, title: "Deep Groove", artist: "Artist C", album: "Club")
        let farOpposite = Track(id: "far", sourceId: "lib", sourceKind: .local, title: "Morning Lullaby", artist: "Artist D", album: "Calm")
        let alreadyQueued = Track(id: "queued", sourceId: "lib", sourceKind: .local, title: "Queued Twin", artist: "Artist B", album: "City")
        let recentlyPlayed = Track(id: "recent", sourceId: "lib", sourceKind: .local, title: "Recent Twin", artist: "Artist E", album: "Night")

        // Seed: high energy, slightly nocturnal, 120 BPM
        moodCache.store(TrackMoodProfile(trackKey: "lib::seed", valence: -0.35, energy: 0.82, spectralCentroidHz: 1400, rmsDB: -10, onsetFlux: 0.4, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 120, confidence: 0.9, firstBeatSeconds: 0.2, lastBeatSeconds: 180, durationSeconds: 182), forKey: "lib::seed")

        // Close acoustic + exact 122 BPM match
        moodCache.store(TrackMoodProfile(trackKey: "lib::close", valence: -0.30, energy: 0.80, spectralCentroidHz: 1450, rmsDB: -11, onsetFlux: 0.39, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 122, confidence: 0.85, firstBeatSeconds: 0.2, lastBeatSeconds: 180, durationSeconds: 185), forKey: "lib::close")

        // Half-time 60 BPM match (octave-compatible with 120 BPM!) + close mood
        moodCache.store(TrackMoodProfile(trackKey: "lib::half", valence: -0.40, energy: 0.76, spectralCentroidHz: 1350, rmsDB: -12, onsetFlux: 0.36, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 60, confidence: 0.8, firstBeatSeconds: 0.3, lastBeatSeconds: 170, durationSeconds: 175), forKey: "lib::half")

        // Far opposite: very bright + very calm + 88 BPM
        moodCache.store(TrackMoodProfile(trackKey: "lib::far", valence: 0.85, energy: 0.12, spectralCentroidHz: 4200, rmsDB: -34, onsetFlux: 0.05, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 88, confidence: 0.8, firstBeatSeconds: 0.5, lastBeatSeconds: 190, durationSeconds: 192), forKey: "lib::far")

        // Already queued & recently played (exact same profile as seed)
        moodCache.store(TrackMoodProfile(trackKey: "lib::queued", valence: -0.35, energy: 0.82, spectralCentroidHz: 1400, rmsDB: -10, onsetFlux: 0.4, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 120, confidence: 0.9, firstBeatSeconds: 0.2, lastBeatSeconds: 180, durationSeconds: 182), forKey: "lib::queued")

        moodCache.store(TrackMoodProfile(trackKey: "lib::recent", valence: -0.35, energy: 0.82, spectralCentroidHz: 1400, rmsDB: -10, onsetFlux: 0.4, isAcousticAnalysis: true), persist: false)
        bpmCache.store(TrackBPMAnalysis(bpm: 120, confidence: 0.9, firstBeatSeconds: 0.2, lastBeatSeconds: 180, durationSeconds: 182), forKey: "lib::recent")

        let results = AutoQueueRadioEngine.recommendNext(
            seed: seed,
            candidates: [seed, farOpposite, alreadyQueued, recentlyPlayed, halfTimeMatch, closeMatch, closeMatch],
            existingQueueKeys: ["lib::queued"],
            recentHistoryKeys: ["lib::recent"],
            mode: .acousticMood,
            limit: 4,
            moodCache: moodCache,
            bpmCache: bpmCache
        )

        let ids = results.map(\.track.id)
        #expect(!ids.contains("seed"))
        #expect(!ids.contains("queued"))
        #expect(ids.first == "close")
        #expect(ids.count == 4)
        #expect(ids[1] == "half")
        // Recently played receives strong penalty, ranking after fresh close/half-time matches
        #expect(results[0].score > results.last!.score)
        #expect(results[0].reason.contains("BPM"))
        #expect(results[1].reason.contains("60 BPM"))
    }

    @Test("AutoQueueRadioEngine modes differentiate same-artist vs acoustic/balanced ranking")
    func autoQueueModeDifferences() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BatchURadioMode-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let moodCache = TrackMoodProfileCache(fileURL: tempDir.appendingPathComponent("mood.json"))
        let defaultsSuite = "com.hjz101.music.tests.batchU.mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let bpmCache = BPMAnalysisCache(defaults: defaults, storageKey: "bpm.mode")

        let seed = Track(id: "s", sourceId: "lib", sourceKind: .local, title: "Song 1", artist: "Jay Chou", album: "Fantasy")
        let sameArtistDifferentMood = Track(id: "same_art", sourceId: "lib", sourceKind: .local, title: "Quiet Ballad", artist: "Jay Chou", album: "Ye Hui Mei")
        let otherArtistExactMood = Track(id: "other_art", sourceId: "lib", sourceKind: .local, title: "Exact Acoustic Twin", artist: "Other Singer", album: "Other")

        moodCache.store(TrackMoodProfile(trackKey: "lib::s", valence: 0.6, energy: 0.85, spectralCentroidHz: 3200, rmsDB: -9, onsetFlux: 0.45, isAcousticAnalysis: true), persist: false)
        moodCache.store(TrackMoodProfile(trackKey: "lib::same_art", valence: -0.4, energy: 0.25, spectralCentroidHz: 900, rmsDB: -28, onsetFlux: 0.1, isAcousticAnalysis: true), persist: false)
        moodCache.store(TrackMoodProfile(trackKey: "lib::other_art", valence: 0.58, energy: 0.84, spectralCentroidHz: 3150, rmsDB: -9.5, onsetFlux: 0.44, isAcousticAnalysis: true), persist: false)

        let acousticRanked = AutoQueueRadioEngine.recommendNext(
            seed: seed,
            candidates: [sameArtistDifferentMood, otherArtistExactMood],
            mode: .acousticMood,
            limit: 2,
            moodCache: moodCache,
            bpmCache: bpmCache
        )
        #expect(acousticRanked.first?.track.id == "other_art")

        let artistRanked = AutoQueueRadioEngine.recommendNext(
            seed: seed,
            candidates: [sameArtistDifferentMood, otherArtistExactMood],
            mode: .sameArtistAndStyle,
            limit: 2,
            moodCache: moodCache,
            bpmCache: bpmCache
        )
        #expect(artistRanked.first?.track.id == "same_art")
        #expect(artistRanked.first?.reason.contains("同歌手") == true)
    }

    @MainActor
    @Test("AutoQueueRadioStore persists enabled flag, mode, batchSize, and lastReasonSummary")
    func autoQueueStorePersistence() {
        let suite = "com.hjz101.music.tests.radioStore.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store1 = AutoQueueRadioStore(defaults: defaults, keyPrefix: "test.radio")
        #expect(store1.isEnabled == false)
        #expect(store1.batchSize == 5)

        store1.isEnabled = true
        store1.mode = .acousticMood
        store1.batchSize = 8
        store1.recordEnqueueSummary(count: 8, topReason: "相似情绪·120 BPM")

        let store2 = AutoQueueRadioStore(defaults: defaults, keyPrefix: "test.radio")
        #expect(store2.isEnabled == true)
        #expect(store2.mode == .acousticMood)
        #expect(store2.batchSize == 8)
        #expect(store2.lastReasonSummary == "已续排 8 首 · 相似情绪·120 BPM")
    }

    // MARK: - Feature #9: External URL Scheme Automation

    @Test("ExternalURLSchemeRouter parses all routes, supports xinran/musicapp, and round-trips buildURL")
    func externalURLSchemeRoutingAndRoundTrip() {
        let routes: [ExternalAutomationRoute] = [
            .search(query: "周杰伦 晴天", platform: .wy),
            .search(query: "Lo-Fi", platform: nil),
            .playURL(url: URL(string: "https://cdn.example.com/audio/demo.flac")!, title: "Demo Track", artist: "Artist"),
            .playTrack(sourceId: "plugin.wy", trackId: "186016"),
            .importPlugin(url: URL(string: "https://example.com/plugins/source.js")!),
            .importPlaylist(url: URL(string: "https://music.163.com/playlist?id=3778678")!),
            .openCommand(commandId: "auto-queue-radio")
        ]

        for route in routes {
            let xinranURL = ExternalURLSchemeRouter.buildURL(for: route, scheme: "xinran")
            #expect(xinranURL != nil)
            #expect(ExternalURLSchemeRouter.parse(xinranURL!) == route)

            let musicappURL = ExternalURLSchemeRouter.buildURL(for: route, scheme: "musicapp")
            #expect(musicappURL != nil)
            #expect(ExternalURLSchemeRouter.parse(musicappURL!) == route)
        }
    }

    @Test("ExternalURLSchemeRouter rejects dangerous schemes and never collides with NFC, Widget, or OAuth hosts")
    func externalURLSchemeSecurityAndNonCollision() {
        // Security rejections: javascript:, file:, data:, ftp:, custom scheme
        let unsafeURLs = [
            "xinran://play?url=javascript:alert(1)",
            "xinran://play?url=file:///etc/passwd",
            "xinran://import-plugin?url=javascript:fetch('https://evil.test')",
            "xinran://import-plugin?url=file:///tmp/evil.js",
            "xinran://import-playlist?url=data:text/html,<h1>x</h1>",
            "xinran://import-playlist?url=ftp://example.com/list.m3u",
            "xinran://command?name=../../etc/passwd",
            "https://xinran.app/search?q=test"
        ]
        for raw in unsafeURLs {
            let parsedURL = URL(string: raw)!
            #expect(ExternalURLSchemeRouter.parse(parsedURL) == nil, "Expected rejection for \(raw)")
        }

        // buildURL also refuses non-http/https URLs
        #expect(ExternalURLSchemeRouter.buildURL(for: .importPlugin(url: URL(string: "file:///tmp/x.js")!)) == nil)
        #expect(ExternalURLSchemeRouter.buildURL(for: .playURL(url: URL(string: "javascript:alert(1)")!, title: nil, artist: nil)) == nil)

        // Non-collision with existing NFC, Widget, and OAuth URLs
        let nfcURL = try! NFCVinylLinkCodec.encode(NFCVinylPayload(kind: .track, id: "t1", title: "Song"))
        #expect(NFCVinylLinkCodec.isNFCVinylURL(nfcURL) == true)
        #expect(ExternalURLSchemeRouter.parse(nfcURL) == nil)
        #expect(ExternalURLSchemeRouter.isReservedURL(nfcURL) == true)

        let widgetURL = WidgetDeepLink.url(for: .togglePlayPause)
        #expect(WidgetDeepLink.parse(widgetURL) == .togglePlayPause)
        #expect(ExternalURLSchemeRouter.parse(widgetURL) == nil)
        #expect(ExternalURLSchemeRouter.isReservedURL(widgetURL) == true)

        let oauthURL = URL(string: "xinran://oauth?code=abc123")!
        #expect(ExternalURLSchemeRouter.parse(oauthURL) == nil)
        #expect(ExternalURLSchemeRouter.isReservedURL(oauthURL) == true)

        let widgetHostURL = URL(string: "musicapp://widget/now-playing")!
        #expect(ExternalURLSchemeRouter.parse(widgetHostURL) == nil)
        #expect(ExternalURLSchemeRouter.isReservedURL(widgetHostURL) == true)
    }

    // MARK: - Feature #10: LAN Device Handoff Protocol

    @Test("LANDeviceHandoffProtocol round-trips envelopes, validates pairCode in constant time, and parses HTTP/length frames")
    func lanHandoffEnvelopeAndFraming() throws {
        let track = Track(
            id: "track-99",
            sourceId: "plugin.tx",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "七里香",
            artist: "周杰伦",
            album: "七里香",
            duration: 299
        )

        let commands: [HandoffCommand] = [
            .ping,
            .handoffPlay(track: track, positionSeconds: 83.25, autoplay: true),
            .togglePlayPause,
            .nextTrack,
            .previousTrack,
            .seek(seconds: 120.5),
            .setVolume(0.75),
            .requestStatus
        ]

        for command in commands {
            let envelope = HandoffEnvelope(
                senderDeviceId: "dev-iphone-1",
                senderName: "我的 iPhone",
                senderRole: .ios,
                pairCode: "4829",
                timestamp: Date(timeIntervalSince1970: 1_750_000_000),
                command: command
            )

            // Pair code constant-time verification
            #expect(envelope.verifyPairCode(expected: "4829") == true)
            #expect(envelope.verifyPairCode(expected: nil) == true)
            #expect(envelope.verifyPairCode(expected: "") == true)
            #expect(envelope.verifyPairCode(expected: "4828") == false)
            #expect(envelope.verifyPairCode(expected: "48290") == false)

            // HTTP POST request build & parse
            let httpBytes = try LANDeviceHandoffProtocol.buildHTTPPostRequest(
                envelope: envelope,
                host: "192.168.1.55",
                port: 8197
            )
            let frame = LANDeviceHandoffProtocol.parseHTTPRequestFrame(from: httpBytes)
            #expect(frame != nil)
            #expect(frame?.head.method == "POST")
            #expect(frame?.head.path == LANDeviceHandoffProtocol.apiPath)

            let decoded = try LANDeviceHandoffProtocol.decodeEnvelope(from: frame!.body)
            #expect(decoded == envelope)

            // Length-prefixed JSON framing round-trip
            let encodedJSON = try LANDeviceHandoffProtocol.encodeEnvelope(envelope)
            let lengthFramed = try LANDeviceHandoffProtocol.encodeLengthPrefixedFrame(encodedJSON)
            let unpacked = LANDeviceHandoffProtocol.decodeLengthPrefixedFrame(from: lengthFramed)
            #expect(unpacked?.consumedBytes == lengthFramed.count)
            #expect(try LANDeviceHandoffProtocol.decodeEnvelope(from: unpacked!.payload) == envelope)
        }

        // HTTP response build & parse
        let macInfo = HandoffDeviceInfo(
            deviceId: "mac-1",
            name: "MacBook Pro",
            role: .macOS,
            host: "192.168.1.55",
            port: 8197,
            nowPlayingTitle: "七里香",
            nowPlayingArtist: "周杰伦",
            isPlaying: true
        )
        let response = HandoffStatusResponse(ok: true, message: "OK", device: macInfo, positionSeconds: 83.25, durationSeconds: 299)
        let responseHTTP = try LANDeviceHandoffProtocol.buildHTTPResponse(response: response)
        let parsedResp = LANDeviceHandoffProtocol.parseHTTPResponseBody(from: responseHTTP)
        #expect(parsedResp?.status == 200)
        #expect(try LANDeviceHandoffProtocol.decodeResponse(from: parsedResp!.body) == response)

        // Manual endpoint parsing restricts to private LAN hosts only
        let validEndpoint = LANDeviceHandoffProtocol.parseManualEndpoint("192.168.1.25:8197")
        #expect(validEndpoint?.host == "192.168.1.25")
        #expect(validEndpoint?.port == 8197)

        let defaultPortEndpoint = LANDeviceHandoffProtocol.parseManualEndpoint("10.0.0.5")
        #expect(defaultPortEndpoint?.host == "10.0.0.5")
        #expect(defaultPortEndpoint?.port == LANDeviceHandoffProtocol.defaultPort)

        #expect(LANDeviceHandoffProtocol.parseManualEndpoint("8.8.8.8:8197") == nil)
        #expect(LANDeviceHandoffProtocol.parseManualEndpoint("evil.example.com:8197") == nil)
        #expect(LANDeviceHandoffProtocol.parseManualEndpoint("https://192.168.1.25:8197") == nil)
    }

    @Test("URL commands resolve to concrete tools, rejecting invalid names")
    func automationTargets() throws {
        #expect(ExternalURLSchemeRouter.command("LAN-HANDOFF") == .tool(.lanHandoff))
        #expect(ExternalURLSchemeRouter.command("wifi-transfer") == .tool(.wifiTransfer))
        #expect(ExternalURLSchemeRouter.command("lan-web-remote") == .tool(.lanWebRemote))
        #expect(ExternalURLSchemeRouter.command("toggle-offline") == .tool(.toggleOfflineMode))
        #expect(ExternalURLSchemeRouter.command("driving-mode") == .driving)
        #expect(ExternalURLSchemeRouter.command("song-recognition") == .recognition)
        #expect(ExternalURLSchemeRouter.command("auto-queue-radio") == .toggleRadio)
        #expect(ExternalURLSchemeRouter.command("does-not-exist") == nil)
        let url = try #require(URL(string: "https://example.invalid/audio?part=1"))
        #expect(ExternalURLSchemeRouter.streamID(url) == "url-a70ac8746d8453d1da1427c759b4b74a5de059b2ce6c27be58ead9ef1670ccee")
        #expect(ExternalURLSchemeRouter.streamID(url) != ExternalURLSchemeRouter.streamID(url.deletingLastPathComponent()))
    }

    @Test("LANDeviceHandoffProtocol decodes Android senderRole and fractional-second ISO-8601 timestamps")
    func lanHandoffDecodesAndroidRoleAndFractionalSeconds() throws {
        #expect(HandoffDeviceRole.android.displayName == "Android")
        #expect(HandoffDeviceRole.android.systemImage == "smartphone")

        let androidPayload = """
        {
          "version": 1,
          "senderDeviceId": "pixel-9-pro",
          "senderName": "Pixel 9 Pro",
          "senderRole": "android",
          "pairCode": "7391",
          "timestamp": "2026-12-28T03:45:12.345Z",
          "command": {
            "handoffPlay": {
              "track": {
                "id": "track-android-1",
                "sourceId": "plugin.tx",
                "sourceKind": "plugin",
                "platformCode": "tx",
                "title": "兰亭序",
                "artist": "周杰伦",
                "album": "魔杰座",
                "artworkURL": "https://cdn.example.com/cover.jpg",
                "duration": 253.5
              },
              "positionSeconds": 64.25,
              "autoplay": true
            }
          }
        }
        """

        let decoded = try LANDeviceHandoffProtocol.decodeEnvelope(from: Data(androidPayload.utf8))
        #expect(decoded.senderDeviceId == "pixel-9-pro")
        #expect(decoded.senderName == "Pixel 9 Pro")
        #expect(decoded.senderRole == .android)
        #expect(decoded.pairCode == "7391")
        #expect(abs(decoded.timestamp.timeIntervalSince1970 - 1_798_429_512.345) < 0.01)

        if case let .handoffPlay(track, pos, autoplay) = decoded.command {
            #expect(track.id == "track-android-1")
            #expect(track.sourceKind == .plugin)
            #expect(track.platformCode == .tx)
            #expect(track.title == "兰亭序")
            #expect(track.artworkURL?.absoluteString == "https://cdn.example.com/cover.jpg")
            #expect(track.duration == 253.5)
            #expect(pos == 64.25)
            #expect(autoplay == true)
        } else {
            Issue.record("Expected handoffPlay command")
        }
    }
}
