import Foundation
import Testing
@testable import MusicCore

private actor MockAMLLHTTPClient: HTTPBridgeClient {
    let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    private(set) var requestedURLs: [URL] = []

    init(handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        requestedURLs.append(request.url)
        return try await handler(request)
    }

    func recordedURLs() -> [URL] {
        requestedURLs
    }
}

@Suite("Batch S: UX Command Palette, TTML/YRC/AMLL Lyrics, and Playlist Folders")
struct BatchS_UXLyricsFoldersTests {

    // MARK: - 1. QuickCommandCatalog + AppExperienceModesStore

    @Test("QuickCommandCatalog covers 24+ actions and searches Chinese/English keywords accurately")
    func quickCommandCatalogSearch() {
        #expect(QuickCommandID.allCases.count >= 28)
        #expect(QuickCommandCatalog.all.count == QuickCommandID.allCases.count)

        #expect(QuickCommandCatalog.search("PEQ").first?.id == .parametricEQ)
        #expect(QuickCommandCatalog.search("SMB").contains { $0.id == .addRemoteSource })
        #expect(QuickCommandCatalog.search("LUFS").first?.id == .batchLUFS)
        #expect(QuickCommandCatalog.search("BPM").contains { $0.id == .smartDJ })
        #expect(QuickCommandCatalog.search("代理").contains { $0.id == .networkProxy })
        #expect(QuickCommandCatalog.search("离线").contains { $0.id == .toggleOfflineMode })
        #expect(QuickCommandCatalog.search("歌单").contains { $0.id == .playlistFolders })
        #expect(QuickCommandCatalog.search("歌词").contains { $0.id == .speechToLyrics })
        #expect(QuickCommandCatalog.search("定时").contains { $0.id == .sleepEnhancement })
        #expect(QuickCommandCatalog.search("闹钟").contains { $0.id == .musicAlarm })
        #expect(QuickCommandCatalog.search("Mac").contains { $0.id == .lanHandoff })

        // Empty query returns full catalog
        #expect(QuickCommandCatalog.search("   ").count == QuickCommandCatalog.all.count)
        // Unknown token returns empty
        #expect(QuickCommandCatalog.search("zzzzzz-nonexistent").isEmpty)
    }

    @Test("AppExperienceModesStore persists offline mode, animated artwork preferences, and recent commands")
    @MainActor
    func experienceModesPersistence() throws {
        let suiteName = "com.hjz101.music.tests.experienceModes.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppExperienceModesStore(defaults: defaults, keyPrefix: "test.modes")
        #expect(store.pureOfflineModeEnabled == false)
        #expect(store.animatedArtworkEnabled == true)
        #expect(store.disableAnimatedArtworkInLowPower == true)
        #expect(store.shouldRenderAnimatedArtwork(isLowPowerMode: false) == true)
        #expect(store.shouldRenderAnimatedArtwork(isLowPowerMode: true) == false)

        store.pureOfflineModeEnabled = true
        store.animatedArtworkEnabled = false
        store.disableAnimatedArtworkInLowPower = false
        store.recordRecentCommand(.parametricEQ)
        store.recordRecentCommand(.playlistFolders)
        store.recordRecentCommand(.parametricEQ) // moves to front

        let reloaded = AppExperienceModesStore(defaults: defaults, keyPrefix: "test.modes")
        #expect(reloaded.pureOfflineModeEnabled == true)
        #expect(reloaded.animatedArtworkEnabled == false)
        #expect(reloaded.disableAnimatedArtworkInLowPower == false)
        #expect(reloaded.recentCommandIDs == [.parametricEQ, .playlistFolders])
        #expect(reloaded.shouldRenderAnimatedArtwork(isLowPowerMode: false) == false)
    }

    // MARK: - 2. TTMLLyricParser + LRCParser auto-detection

    @Test("TTMLLyricParser parses word spans, duet v1/v2 alignment, x-translation, x-bg, and auto-detects via LRCParser")
    func ttmlParsingAndAutoDetection() throws {
        #expect(abs((TTMLLyricParser.parseTimestamp("01:02:03.500") ?? -1) - 3723.5) < 0.001)
        #expect(abs((TTMLLyricParser.parseTimestamp("01:05.250") ?? -1) - 65.25) < 0.001)
        #expect(abs((TTMLLyricParser.parseTimestamp("12.34s") ?? -1) - 12.34) < 0.001)
        #expect(abs((TTMLLyricParser.parseTimestamp("1234ms") ?? -1) - 1.234) < 0.001)

        let ttml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <head>
            <metadata>
              <ttm:agent type="person" xml:id="v1"/>
              <ttm:agent type="person" xml:id="v2"/>
            </metadata>
          </head>
          <body>
            <div>
              <p begin="00:01.000" end="00:04.000" ttm:agent="v1">
                <span begin="00:01.000" end="00:01.800">Hello</span> <span begin="00:01.800" end="00:03.000">world</span>
                <span ttm:role="x-translation" xml:lang="zh-CN">你好世界</span>
                <span ttm:role="x-bg" begin="00:03.100" end="00:04.000">(<span begin="00:03.100" end="00:03.500">ooh</span> <span begin="00:03.500" end="00:04.000">yeah</span>)</span>
              </p>
              <p begin="5.5s" end="8.0s" ttm:agent="v2">
                <span begin="5500ms" end="6500ms">星</span><span begin="6500ms" end="8000ms">光</span>
                <span ttm:role="x-translation">Starlight</span>
              </p>
            </div>
          </body>
        </tt>
        """

        // Auto-detected through LRCParser.parse
        let doc = LRCParser.parse(lyric: ttml)
        #expect(doc.isSynced == true)
        #expect(doc.hasWordTiming == true)
        #expect(doc.hasTranslation == true)
        try #require(doc.lines.count == 3)

        let line0 = doc.lines[0]
        #expect(abs(line0.time - 1.0) < 0.001)
        #expect(line0.text == "Hello world")
        #expect(line0.translation == "你好世界")
        #expect(line0.alignment == .leading)
        try #require(line0.segments.count == 2)
        #expect(line0.segments[0].text == "Hello ")
        #expect(abs(line0.segments[0].startTime - 1.0) < 0.001)
        #expect(abs(line0.segments[0].endTime - 1.8) < 0.001)
        #expect(line0.segments[1].text == "world")

        let bgLine = doc.lines[1]
        #expect(abs(bgLine.time - 3.1) < 0.001)
        #expect(bgLine.text == "(ooh yeah)")
        #expect(bgLine.alignment == .leading)
        #expect(bgLine.segments.count == 2)

        let line2 = doc.lines[2]
        #expect(abs(line2.time - 5.5) < 0.001)
        #expect(line2.text == "星光")
        #expect(line2.translation == "Starlight")
        #expect(line2.alignment == .trailing)
        #expect(line2.segments.count == 2)
    }

    // MARK: - 3. NetEase YRC JSON metadata header stripping + karaoke segments

    @Test("LRCParser strips NetEase YRC JSON metadata lines while keeping word-timed karaoke segments")
    func neteaseYRCStripsJSONMetadataAndKeepsSegments() throws {
        let yrc = """
        \u{feff}{"t":0,"c":[{"tx":"作词: "},{"tx":"林夕"}]}
        {"t":1000,"c":[{"tx":"作曲: "},{"tx":"陈奕迅"}]}
        [12000,3500](12000,500,0)夜(12500,800,0)空(13300,1200,0)最亮
        [16000,2000](16000,700,0)星(16700,1300,0)辰
        """
        let doc = LRCParser.parse(lyric: yrc)
        #expect(doc.isSynced == true)
        #expect(doc.hasWordTiming == true)
        try #require(doc.lines.count == 2)

        #expect(doc.lines[0].text == "夜空最亮")
        #expect(abs(doc.lines[0].time - 12.0) < 0.001)
        try #require(doc.lines[0].segments.count == 3)
        #expect(doc.lines[0].segments[0].text == "夜")
        #expect(abs(doc.lines[0].segments[0].startTime - 12.0) < 0.001)
        #expect(abs(doc.lines[0].segments[0].endTime - 12.5) < 0.001)
        #expect(doc.lines[0].segments[2].text == "最亮")

        #expect(doc.lines[1].text == "星辰")
        #expect(doc.lines[1].segments.count == 2)
    }

    // MARK: - 4. AMLLLyricProvider mock HTTP TTML fetch + 404 fallback

    @Test("AMLLLyricProvider fetches TTML with mirror fallback and returns nil cleanly on 404")
    func amllProviderFetchAnd404Fallback() async throws {
        let sampleTTML = """
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1.0s" end="3.0s"><span begin="1.0s" end="2.0s">海</span><span begin="2.0s" end="3.0s">风</span></p></div></body></tt>
        """

        // Mirror 1 returns 503, Mirror 2 returns 200 TTML
        let fallbackClient = MockAMLLHTTPClient { request in
            if request.url.host == "cdn.jsdelivr.net" {
                return HTTPBridgeResponse(statusCode: 503, body: "upstream error")
            }
            if request.url.path.hasSuffix("/ncm-lyrics/186016.ttml") {
                return HTTPBridgeResponse(statusCode: 200, body: sampleTTML)
            }
            return HTTPBridgeResponse(statusCode: 404, body: "Not Found")
        }

        let provider = AMLLLyricProvider(httpClient: fallbackClient, timeoutSeconds: 3)
        let wyTrack = Track(
            id: "186016",
            sourceId: "official::wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: "晴天",
            artist: "周杰伦"
        )
        let payload = await provider.fetchLyric(for: wyTrack)
        let unwrapped = try #require(payload)
        let parsed = LRCParser.parse(lyric: unwrapped.rawLyric)
        #expect(parsed.lines.count == 1)
        #expect(parsed.lines[0].text == "海风")
        #expect(parsed.hasWordTiming == true)

        let urls = await fallbackClient.recordedURLs()
        #expect(urls.count == 2)
        #expect(urls[0].absoluteString.contains("cdn.jsdelivr.net"))
        #expect(urls[1].absoluteString.contains("raw.githubusercontent.com"))

        // 404 on all mirrors returns nil cleanly
        let notFoundClient = MockAMLLHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 404, body: "Not Found")
        }
        let notFoundProvider = AMLLLyricProvider(httpClient: notFoundClient, timeoutSeconds: 3)
        let qqTrack = Track(
            id: "999999",
            sourceId: "official::tx",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "Unknown",
            artist: "Nobody"
        )
        let missing = await notFoundProvider.fetchLyric(for: qqTrack)
        #expect(missing == nil)
    }

    // MARK: - 5. PlaylistFolderStore CRUD, Move, Persistence, Deduplicated Aggregation

    @Test("PlaylistFolderStore supports CRUD, moving playlists, JSON reload persistence, and deduplicated aggregation")
    @MainActor
    func playlistFolderStoreCRUDAndAggregation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PlaylistFolderStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("folders.json")

        let store = PlaylistFolderStore(storageURL: fileURL)
        let night = store.createFolder(name: "深夜歌单", icon: "moon.stars.fill", accentHex: "#737AF5", playlistIds: ["p1", "p2"])
        let workout = store.createFolder(name: "运动节奏", icon: "figure.run", accentHex: "#FA5E80", playlistIds: ["p3"])

        #expect(store.folders.count == 2)
        #expect(store.folder(containingPlaylistId: "p1")?.id == night.id)
        #expect(store.folder(containingPlaylistId: "p3")?.id == workout.id)

        // Move playlist p2 from night -> workout
        store.movePlaylist("p2", toFolder: workout.id)
        #expect(store.folder(containingPlaylistId: "p2")?.id == workout.id)
        #expect(store.folders.first(where: { $0.id == night.id })?.playlistIds == ["p1"])
        #expect(store.folders.first(where: { $0.id == workout.id })?.playlistIds == ["p3", "p2"])

        // Rename & reorder
        store.renameFolder(id: night.id, newName: "午夜爵士")
        store.moveFolder(id: workout.id, toIndex: 0)
        #expect(store.folders[0].id == workout.id)
        #expect(store.folders[1].name == "午夜爵士")

        // JSON reload persistence
        let reloaded = PlaylistFolderStore(storageURL: fileURL)
        #expect(reloaded.folders.count == 2)
        #expect(reloaded.folders[0].id == workout.id)
        #expect(reloaded.folders[0].playlistIds == ["p3", "p2"])
        #expect(reloaded.folders[1].name == "午夜爵士")

        // Deduplicated folder track aggregation
        let t1 = Track(id: "t1", sourceId: "local", sourceKind: .local, title: "Song A", artist: "Artist 1")
        let t2 = Track(id: "t2", sourceId: "local", sourceKind: .local, title: "Song B", artist: "Artist 2")
        let t3 = Track(id: "t3", sourceId: "wy", sourceKind: .plugin, title: "Song C", artist: "Artist 3")
        let aggregated = reloaded.aggregatedTracks(
            forFolderId: workout.id,
            tracksByPlaylistId: [
                "p3": [t1, t2],
                "p2": [t2, t3] // t2 is duplicated across p3 and p2
            ]
        )
        #expect(aggregated.map(\.id) == ["t1", "t2", "t3"])

        // Delete folder
        reloaded.deleteFolder(id: night.id)
        #expect(reloaded.folders.count == 1)
        #expect(reloaded.folder(containingPlaylistId: "p1") == nil)
    }
}
