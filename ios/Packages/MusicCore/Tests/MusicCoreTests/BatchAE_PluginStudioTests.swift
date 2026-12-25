import Foundation
import Testing
@testable import MusicCore

private final class StudioMockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    typealias Handler = @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try handler(request)
    }
}

@Suite("BatchAE: Plugin Studio Engine & Debugger")
struct BatchAE_PluginStudioTests {
    // MARK: - 1. InspectingHTTPBridgeClient

    @Test func inspectingHTTPClientCapturesTracesAndRedactsSensitiveHeaders() async throws {
        let mock = StudioMockHTTPClient { request in
            if request.url.path == "/fail" {
                throw PluginError.executionFailed("upstream failed with key=super_secret_123")
            }
            return HTTPBridgeResponse(
                statusCode: 200,
                headers: [
                    "Content-Type": "application/json",
                    "Set-Cookie": "sid=top-secret-session"
                ],
                body: #"{"ok":true,"token":"secret_token_abc","title":"Hello"}"#
            )
        }

        let inspector = InspectingHTTPBridgeClient(inner: mock, maxBodyPreviewBytes: 16_384)
        let url = try #require(URL(string: "https://api.example.com/tracks?token=query_secret_999&q=test"))
        let req = HTTPBridgeRequest(
            url: url,
            method: "POST",
            headers: [
                "Authorization": "Bearer live-jwt-secret-value",
                "Cookie": "session_id=cookie-secret-value",
                "X-API-Key": "api-key-secret-value",
                "Proxy-Authorization": "Basic proxy-cred-secret",
                "User-Agent": "MusicAppStudio/1.0"
            ]
        )

        let resp = try await inspector.send(req)
        #expect(resp.statusCode == 200)

        let traces = inspector.snapshotTraces()
        #expect(traces.count == 1)
        let entry = try #require(traces.first)
        #expect(entry.method == "POST")
        #expect(entry.statusCode == 200)
        #expect(entry.latencyMs >= 0)
        #expect(entry.errorDescription == nil)
        #expect(entry.requestHeaders["Authorization"] == "<redacted>")
        #expect(entry.requestHeaders["Cookie"] == "<redacted>")
        #expect(entry.requestHeaders["X-API-Key"] == "<redacted>")
        #expect(entry.requestHeaders["Proxy-Authorization"] == "<redacted>")
        #expect(entry.requestHeaders["User-Agent"] == "MusicAppStudio/1.0")
        #expect(entry.responseHeaders["Set-Cookie"] == "<redacted>")
        #expect(!entry.urlString.contains("query_secret_999"))
        #expect(!entry.responseBodyPreview.contains("secret_token_abc"))
        #expect(entry.responseBodyPreview.contains("Hello"))
        #expect(entry.curlCommand.contains("<redacted>"))
        #expect(!entry.curlCommand.contains("live-jwt-secret-value"))

        // Error capture path
        let failURL = try #require(URL(string: "https://api.example.com/fail"))
        await #expect(throws: PluginError.self) {
            _ = try await inspector.send(HTTPBridgeRequest(url: failURL))
        }
        let afterError = inspector.snapshotTraces()
        #expect(afterError.count == 2)
        #expect(afterError[1].statusCode == nil)
        #expect(afterError[1].errorDescription != nil)
        #expect(!(afterError[1].errorDescription ?? "").contains("super_secret_123"))

        inspector.clearTraces()
        #expect(inspector.snapshotTraces().isEmpty)
    }

    @Test func inspectingHTTPClientCapsLargeResponseBodyPreview() async throws {
        let oversized = String(repeating: "A", count: 32_768)
        let mock = StudioMockHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 200, headers: [:], body: oversized)
        }
        let inspector = InspectingHTTPBridgeClient(inner: mock, maxBodyPreviewBytes: 1024)
        let url = try #require(URL(string: "https://api.example.com/big"))
        _ = try await inspector.send(HTTPBridgeRequest(url: url))

        let entry = try #require(inspector.snapshotTraces().first)
        #expect(entry.responseByteCount == 32_768)
        #expect(entry.responseBodyPreview.utf8.count < 2048)
        #expect(entry.responseBodyPreview.contains("已截断"))
    }

    // MARK: - 2. PluginProtocolValidator

    @Test func validatorPassesAllThreeStarterTemplates() {
        let mfReport = PluginProtocolValidator.validate(script: PluginStarterTemplates.musicFree.code)
        #expect(mfReport.detectedFormat == .musicFree)
        #expect(mfReport.isInstallable)
        #expect(mfReport.errorCount == 0)
        #expect(mfReport.pluginName == "示例自定义音源")
        #expect(mfReport.version == "1.0.0")
        #expect(mfReport.declaredCapabilities.contains("search"))
        #expect(mfReport.declaredCapabilities.contains("getMediaSource"))
        #expect(mfReport.declaredCapabilities.contains("getLyric"))

        let lxReport = PluginProtocolValidator.validate(script: PluginStarterTemplates.lxMusic.code)
        #expect(lxReport.detectedFormat == .lxMusic)
        #expect(lxReport.isInstallable)
        #expect(lxReport.errorCount == 0)
        #expect(lxReport.pluginName == "示例 LX 自定义音源")
        #expect(lxReport.version == "1.0.0")

        let qtReport = PluginProtocolValidator.validate(script: PluginStarterTemplates.qtPlugin.code)
        #expect(qtReport.detectedFormat == .qtPlugin)
        #expect(qtReport.isInstallable)
        #expect(qtReport.errorCount == 0)
        #expect(qtReport.pluginName == "示例 QT 音源")
        #expect(qtReport.version == "1.0.0")
    }

    @Test func validatorCatchesBrokenJSSyntaxWithLineNumber() {
        let brokenScript = """
        module.exports = {
          platform: "BrokenSource",
          version: "1.0.0",
          async search(q) {
            const x = [1, 2, ;
            return { isEnd: true, data: [] };
          }
        };
        """
        let report = PluginProtocolValidator.validate(script: brokenScript)
        #expect(!report.isInstallable)
        let syntaxDiag = report.diagnostics.first { $0.code == "JS_SYNTAX_ERROR" }
        #expect(syntaxDiag != nil)
        #expect(syntaxDiag?.severity == .error)
        #expect(syntaxDiag?.line == 5)
    }

    @Test func validatorCatchesMissingHandlersAndWarnsOnSecretsAndUnsupportedAPIs() {
        // MusicFree missing platform & handlers
        let emptyMF = """
        const fs = require('fs');
        const token = "CERU_KEY-1234567890ABCDEF";
        module.exports = { version: "1.0.0" };
        """
        let mfReport = PluginProtocolValidator.validate(script: emptyMF)
        #expect(!mfReport.isInstallable)
        #expect(mfReport.diagnostics.contains { $0.severity == .error })
        #expect(mfReport.diagnostics.contains { $0.code == "HARDCODED_SECRET" && $0.severity == .warning })
        #expect(mfReport.diagnostics.contains { $0.code == "UNSUPPORTED_API" && $0.severity == .warning })

        // LX missing request handler and inited event
        let brokenLX = """
        const { EVENT_NAMES } = globalThis.lx;
        // Forgot on(EVENT_NAMES.request) and send(EVENT_NAMES.inited)
        """
        let lxReport = PluginProtocolValidator.validate(script: brokenLX)
        #expect(lxReport.detectedFormat == .lxMusic)
        #expect(!lxReport.isInstallable)
        #expect(lxReport.diagnostics.contains { $0.code == "LX_MISSING_REQUEST_HANDLER" })
        #expect(lxReport.diagnostics.contains { $0.code == "LX_MISSING_INITED" })

        // QT missing getMusicUrl & support
        let brokenQT = """
        globalThis.MusicPlugin = {
          info: { name: "BrokenQT", version: "1.0.0", support: [] }
        };
        """
        let qtReport = PluginProtocolValidator.validate(script: brokenQT)
        #expect(qtReport.detectedFormat == .qtPlugin)
        #expect(!qtReport.isInstallable)
        #expect(qtReport.diagnostics.contains { $0.code == "QT_MISSING_GET_MUSIC_URL" })
        #expect(qtReport.diagnostics.contains { $0.code == "QT_EMPTY_SUPPORT" })
    }

    // MARK: - 3. PluginStudioRunner End-to-End

    @Test func studioRunnerExecutesMusicFreeSearchResolveAndLyricWithHTTPTraces() async throws {
        let mockPluginScript = """
        const axios = require("axios");
        module.exports = {
          platform: "StudioMockPlatform",
          version: "1.2.0",
          author: "Tester",
          async search(query, page, type) {
            const resp = await axios.get("https://mock.studio.local/search?q=" + encodeURIComponent(query) + "&page=" + page);
            return {
              isEnd: true,
              data: resp.data.songs.map((s) => ({
                id: s.id,
                title: s.title,
                artist: s.artist,
                album: s.album,
                duration: s.duration
              }))
            };
          },
          async getMediaSource(musicItem, quality) {
            const resp = await axios.get("https://mock.studio.local/url?id=" + musicItem.id + "&q=" + quality, {
              headers: {
                "Authorization": "Bearer plugin-secret-token",
                "Cookie": "uid=42; sess=hidden"
              }
            });
            return {
              url: resp.data.playUrl,
              headers: { "Referer": "https://mock.studio.local/" }
            };
          },
          async getLyric(musicItem) {
            const resp = await axios.get("https://mock.studio.local/lyric?id=" + musicItem.id);
            return {
              rawLrc: resp.data.lrc,
              translation: resp.data.tlrc
            };
          }
        };
        """

        let mockHTTP = StudioMockHTTPClient { request in
            switch request.url.path {
            case "/search":
                let json = #"{"songs":[{"id":"trk_001","title":"夜曲","artist":"周杰伦","album":"十一月的萧邦","duration":226}]}"#
                return HTTPBridgeResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: json)
            case "/url":
                let json = #"{"playUrl":"https://cdn.studio.local/audio/trk_001.flac"}"#
                return HTTPBridgeResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: json)
            case "/lyric":
                let json = #"{"lrc":"[00:01.00]一群嗜血的蚂蚁","tlrc":"[00:01.00]A swarm of ants"}"#
                return HTTPBridgeResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: json)
            default:
                return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "not found")
            }
        }

        let sharedInspector = InspectingHTTPBridgeClient(inner: mockHTTP)

        // Step 1: Search
        let searchRes = await PluginStudioRunner.testSearch(
            script: mockPluginScript,
            query: "夜曲",
            page: 1,
            httpClient: sharedInspector
        )
        #expect(searchRes.isSuccess)
        #expect(searchRes.detectedFormat == .musicFree)
        #expect(searchRes.httpTraces.count == 1)
        #expect(searchRes.httpTraces.first?.statusCode == 200)
        let track = try #require(searchRes.value?.first)
        #expect(track.id == "trk_001")
        #expect(track.title == "夜曲")
        #expect(track.artist == "周杰伦")

        // Step 2: Resolve Media
        let mediaRes = await PluginStudioRunner.testResolveMedia(
            script: mockPluginScript,
            track: track,
            quality: .flac,
            httpClient: sharedInspector
        )
        #expect(mediaRes.isSuccess)
        let resolved = try #require(mediaRes.value)
        #expect(resolved.url.absoluteString == "https://cdn.studio.local/audio/trk_001.flac")
        #expect(resolved.headers["Referer"] == "https://mock.studio.local/")
        #expect(mediaRes.httpTraces.count == 1)
        let mediaTrace = try #require(mediaRes.httpTraces.first)
        #expect(mediaTrace.requestHeaders["Authorization"] == "<redacted>")
        #expect(mediaTrace.requestHeaders["Cookie"] == "<redacted>")

        // Step 3: Fetch Lyric
        let lyricRes = await PluginStudioRunner.testLyric(
            script: mockPluginScript,
            track: track,
            httpClient: sharedInspector
        )
        #expect(lyricRes.isSuccess)
        let lyric = try #require(lyricRes.value)
        #expect(lyric.rawLyric.contains("一群嗜血的蚂蚁"))
        #expect(lyric.translation?.contains("A swarm of ants") == true)
        #expect(lyricRes.httpTraces.count == 1)

        // Shared inspector accumulated all 3 requests chronologically
        #expect(sharedInspector.snapshotTraces().count == 3)
    }

    @Test func studioRunnerExecutesLXAndQTResolversWithHTTPTraces() async throws {
        let mockHTTP = StudioMockHTTPClient { request in
            if request.url.path.contains("/lx/url") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    body: #"{"url":"https://cdn.studio.local/lx/song_99.mp3"}"#
                )
            }
            if request.url.path.contains("/qt/url") {
                return HTTPBridgeResponse(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    body: #"{"url":"https://cdn.studio.local/qt/song_99.flac"}"#
                )
            }
            return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "{}")
        }

        let sampleTrack = Track(
            id: "song_99",
            sourceId: "studio.manual",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "稻香",
            artist: "周杰伦",
            rawPayload: ["songmid": .string("song_99")]
        )

        // LX search returns helpful unsupported error; resolve succeeds with trace
        let lxSearch = await PluginStudioRunner.testSearch(
            script: PluginStarterTemplates.lxMusic.code,
            query: "稻香",
            httpClient: mockHTTP
        )
        #expect(!lxSearch.isSuccess)
        #expect(lxSearch.detectedFormat == .lxMusic)
        #expect(lxSearch.errorMessage != nil)

        let lxResolve = await PluginStudioRunner.testResolveMedia(
            script: PluginStarterTemplates.lxMusic.code,
            track: sampleTrack,
            quality: .q320k,
            httpClient: mockHTTP
        )
        #expect(lxResolve.isSuccess)
        #expect(lxResolve.value?.url.absoluteString == "https://cdn.studio.local/lx/song_99.mp3")
        #expect(lxResolve.httpTraces.count == 1)

        // QT resolve succeeds with trace
        let qtResolve = await PluginStudioRunner.testResolveMedia(
            script: PluginStarterTemplates.qtPlugin.code,
            track: sampleTrack,
            quality: .flac,
            httpClient: mockHTTP
        )
        #expect(qtResolve.isSuccess)
        #expect(qtResolve.value?.url.absoluteString == "https://cdn.studio.local/qt/song_99.flac")
        #expect(qtResolve.httpTraces.count == 1)
    }
}
