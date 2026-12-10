import Foundation
import Testing
@testable import MusicCore

private final class StubHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse

    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try await handler(request)
    }
}

private func repoRootURL(filePath: String = #filePath) -> URL {
    // .../ios/Packages/MusicCore/Tests/MusicCoreTests/JSPluginRuntimeTests.swift -> repo root
    URL(fileURLWithPath: filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func loadFixture(_ name: String) throws -> String {
    let url = repoRootURL().appendingPathComponent("shared/fixtures/\(name)")
    return try String(contentsOf: url, encoding: .utf8)
}

@Suite("JSPluginRuntime")
struct JSPluginRuntimeTests {
    @Test func detectsFormatsAndRejectsCR3() throws {
        #expect(try PluginFormatDetector.detect(code: try loadFixture("mock-musicfree.js")) == .musicFree)
        #expect(try PluginFormatDetector.detect(code: try loadFixture("mock-lx.js")) == .lxMusic)
        #expect(try PluginFormatDetector.detect(code: try loadFixture("mock-qt.js")) == .qtPlugin)

        let cr3 = try loadFixture("mock-cr3.js")
        #expect(throws: PluginError.unsupportedCR3Format) {
            _ = try PluginFormatDetector.detect(code: cr3)
        }
    }

    @Test func musicFreeSearchMediaLyricAndUserVariables() async throws {
        let code = try loadFixture("mock-musicfree.js")
        let client = StubHTTPClient { req in
            if req.url.absoluteString.contains("/search") {
                #expect(req.headers["X-User-Token"] == "tok_42")
                let body = """
                {"items":[{"id":"song_1","songmid":"mid_1","title":"晴天","artist":"周杰伦","album":"叶惠美","duration":269}]}
                """
                return HTTPBridgeResponse(statusCode: 200, headers: [:], body: body)
            }
            if req.url.absoluteString.contains("/media") {
                let body = """
                {"url":"https://cdn.mock.test/song_1.flac"}
                """
                return HTTPBridgeResponse(statusCode: 200, headers: [:], body: body)
            }
            return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "{}")
        }

        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-test",
            code: code,
            httpClient: client,
            userVariablesProvider: { ["apiToken": "tok_42"] }
        )

        #expect(adapter.metadata.protocolKind == .musicFree)
        #expect(adapter.metadata.userVariables.map(\.key) == ["apiToken"])

        let page = try await adapter.search(query: "晴天", page: 1, type: .music)
        #expect(page.isEnd == true)
        #expect(page.tracks.count == 1)
        let track = page.tracks[0]
        #expect(track.platformCode == .tx)
        #expect(track.resolverSongId == "mid_1")

        let media = try await adapter.resolveMedia(track: track, quality: .flac)
        #expect(media.url.absoluteString == "https://cdn.mock.test/song_1.flac")
        #expect(media.headers["Referer"] == "https://mock.musicfree.test/")

        let lyric = try await adapter.fetchLyric(track: track)
        #expect(lyric?.rawLyric.contains("Hello world") == true)
        #expect(lyric?.translation?.contains("你好世界") == true)
    }

    @Test func lxPluginInitResolveAndHtmlErrorHandling() async throws {
        let code = try loadFixture("mock-lx.js")
        let client = StubHTTPClient { req in
            if req.url.absoluteString.contains("songId=bad_html") {
                return HTTPBridgeResponse(statusCode: 502, headers: [:], body: "<html>502 Bad Gateway</html>")
            }
            let body = """
            {"code":200,"url":"https://cdn.lx.test/tx_mid1.flac"}
            """
            return HTTPBridgeResponse(statusCode: 200, headers: [:], body: body)
        }

        let resolver = try await LXPluginResolver(pluginId: "lx-test", code: code, httpClient: client)
        #expect(resolver.metadata.name == "MockLXSource")
        #expect(resolver.metadata.version == "2.1.0")
        #expect(resolver.supportedQualitiesByPlatform[.tx] == [.q128k, .q320k, .flac])

        let track = Track(
            id: "1",
            sourceId: "mf-test",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦",
            rawPayload: ["songmid": .string("mid1")]
        )
        let resolved = try await resolver.resolveURL(platform: .tx, track: track, quality: .flac)
        #expect(resolved.url.absoluteString == "https://cdn.lx.test/tx_mid1.flac")
        #expect(resolved.resolverId == "lx-test")

        let badTrack = Track(id: "bad_html", sourceId: "mf-test", sourceKind: .plugin, platformCode: .tx, title: "Bad", artist: "X")
        do {
            _ = try await resolver.resolveURL(platform: .tx, track: badTrack, quality: .flac)
            Issue.record("Expected HTML 502 error to throw")
        } catch let err as PluginError {
            if case .executionFailed = err {
                // expected
            } else {
                Issue.record("Unexpected PluginError: \(err)")
            }
        }
    }

    @Test func qtPluginInitAndResolveURL() async throws {
        let code = try loadFixture("mock-qt.js")
        let client = StubHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 200, headers: [:], body: #"{"code":200,"url":"https://cdn.qt.test/song.mp3"}"#)
        }

        let resolver = try await QTPluginResolver(pluginId: "qt-test", code: code, httpClient: client)
        #expect(resolver.metadata.name == "MockQTSource")
        #expect(resolver.supportedQualitiesByPlatform[.tx]?.isEmpty == false)

        let track = Track(id: "s1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "T", artist: "A")
        let resolved = try await resolver.resolveURL(platform: .tx, track: track, quality: .q320k)
        #expect(resolved.url.absoluteString == "https://cdn.qt.test/song.mp3")
    }

    @Test func rejectsDisallowedURLScheme() async throws {
        let malicious = """
        const axios = require("axios");
        module.exports = {
          platform: "Evil",
          version: "1.0.0",
          async search() {
            await axios.get("file:///etc/passwd");
            return { isEnd: true, data: [] };
          }
        };
        """
        let client = URLSessionHTTPBridgeClient()
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "evil",
            code: malicious,
            httpClient: client,
            userVariablesProvider: { [:] }
        )

        do {
            _ = try await adapter.search(query: "x", page: 1, type: .music)
            Issue.record("Expected disallowed URL scheme to fail")
        } catch let err as PluginError {
            switch err {
            case .disallowedURLScheme, .executionFailed:
                break
            default:
                Issue.record("Unexpected error: \(err)")
            }
        }
    }

    @Test func asyncTimeoutCancelsAndDoesNotHang() async throws {
        let code = try loadFixture("mock-hung.js")
        let client = StubHTTPClient { _ in HTTPBridgeResponse(statusCode: 200, headers: [:], body: "{}") }
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "hung",
            code: code,
            httpClient: client,
            userVariablesProvider: { [:] },
            timeoutSeconds: 0.2
        )

        let start = Date()
        await #expect(throws: PluginError.timeout) {
            _ = try await adapter.search(query: "q", page: 1, type: .music)
        }
        #expect(Date().timeIntervalSince(start) < 1.5)
    }

    @Test func pluginLogsRedactSecrets() async throws {
        let code = try loadFixture("mock-musicfree.js")
        let client = StubHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 200, headers: [:], body: #"{"items":[]}"#)
        }
        let adapter = try await MusicFreePluginAdapter(
            pluginId: "mf-log",
            code: code,
            httpClient: client,
            userVariablesProvider: { [:] }
        )
        _ = try await adapter.search(query: "test", page: 1, type: .music)
        let logs = adapter.recentLogs()
        #expect(!logs.isEmpty)
        for entry in logs {
            #expect(!entry.message.contains("MYSECRET"))
            #expect(!entry.message.contains("CERU_KEY-9999"))
        }
    }

    @Test func jsShimsStayInSyncWithSharedDirectory() throws {
        let root = repoRootURL()
        let sharedDir = root.appendingPathComponent("shared/js-shims")
        let resDir = root.appendingPathComponent("ios/Packages/MusicCore/Sources/MusicCore/Resources/JSShims")
        let files = ["core-shims.js", "bootstrap-musicfree.js", "bootstrap-lx.js", "bootstrap-qt.js"]
        for file in files {
            let sharedData = try Data(contentsOf: sharedDir.appendingPathComponent(file))
            let resData = try Data(contentsOf: resDir.appendingPathComponent(file))
            #expect(sharedData == resData, "Mismatch for \(file)")
        }
    }
}
