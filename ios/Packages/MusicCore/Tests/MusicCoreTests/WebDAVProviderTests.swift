import Foundation
import Testing
@testable import MusicCore

private final class MockWebDAVHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    var recordedRequests: [HTTPBridgeRequest] = []
    let handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        lock.withLock { recordedRequests.append(request) }
        return try handler(request)
    }
}

private func loadWebDAVFixtureXML() throws -> String {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // MusicCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // MusicCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // repo root
    let fixtureURL = repoRoot.appendingPathComponent("shared/fixtures/webdav-propfind.xml")
    return try String(contentsOf: fixtureURL, encoding: .utf8)
}

@Suite("WebDAVProvider")
struct WebDAVProviderTests {
    @Test func parsesMixedNamespacePropfindXMLAndDecodesChinesePaths() throws {
        let xml = try loadWebDAVFixtureXML()
        let entries = try WebDAVXMLParser.parse(xml: xml)

        #expect(entries.count == 4)
        #expect(entries[0].href == "/dav/music/")
        #expect(entries[0].isDirectory == true)
        #expect(entries[0].displayName == "music")

        #expect(entries[1].href == "/dav/music/%E5%91%A8%E6%9D%B0%E4%BC%A6/")
        #expect(entries[1].isDirectory == true)
        #expect(entries[1].displayName == "周杰伦")

        #expect(entries[2].href == "/dav/music/%E6%99%B4%E5%A4%A9.flac")
        #expect(entries[2].isDirectory == false)
        #expect(entries[2].displayName == "晴天.flac")
        #expect(entries[2].contentLength == 32_456_789)
        #expect(entries[2].contentType == "audio/flac")

        #expect(entries[3].href == "/dav/music/cover.jpg")
        #expect(entries[3].isDirectory == false)
    }

    @Test func browseExcludesSelfDirectoryFiltersAudioAndSendsBasicAuth() async throws {
        let xml = try loadWebDAVFixtureXML()
        let http = MockWebDAVHTTPClient { _ in
            HTTPBridgeResponse(statusCode: 207, headers: ["Content-Type": "application/xml"], body: xml)
        }
        let secrets = InMemorySecretStore()
        try secrets.set("s3cr3t!", forKey: "remote.dav-1.password")

        let config = RemoteSourceConfig(
            id: "dav-1",
            name: "NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.example.com")!,
            basePath: "/dav/music",
            username: "alice"
        )
        let provider = WebDAVProvider(config: config, secretStore: secrets, httpClient: http)

        let items = try await provider.browse(path: nil)

        let req = try #require(http.recordedRequests.first)
        #expect(req.method == "PROPFIND")
        #expect(req.headers["Depth"] == "1")
        let expectedAuth = "Basic " + Data("alice:s3cr3t!".utf8).base64EncodedString()
        #expect(req.headers["Authorization"] == expectedAuth)

        // Excludes self (/dav/music/) and cover.jpg; keeps 周杰伦 dir + 晴天.flac track
        #expect(items.count == 2)
        if case .directory(_, let name, let path) = items[0] {
            #expect(name == "周杰伦")
            #expect(path.contains("周杰伦"))
        } else {
            Issue.record("Expected first item to be directory 周杰伦")
        }

        if case .track(let track) = items[1] {
            #expect(track.sourceKind == .webdav)
            #expect(track.sourceId == "dav-1")
            #expect(track.title == "晴天")
        } else {
            Issue.record("Expected second item to be track 晴天")
        }
    }

    @Test func resolveMediaBuildsAuthenticatedStreamSourceAndRejectsPathTraversal() async throws {
        let http = MockWebDAVHTTPClient { _ in HTTPBridgeResponse(statusCode: 207, body: "") }
        let secrets = InMemorySecretStore()
        try secrets.set("pass123", forKey: "remote.dav-2.password")

        let config = RemoteSourceConfig(
            id: "dav-2",
            name: "HomeDAV",
            kind: .webdav,
            baseURL: URL(string: "https://dav.local:8443")!,
            basePath: "/dav/music",
            username: "bob"
        )
        let provider = WebDAVProvider(config: config, secretStore: secrets, httpClient: http)

        let validTrack = Track(
            id: "/dav/music/晴天.flac",
            sourceId: "dav-2",
            sourceKind: .webdav,
            title: "晴天",
            artist: "WebDAV",
            rawPayload: [
                "webdavPath": .string("/dav/music/晴天.flac"),
                "contentLength": .number(32_456_789)
            ]
        )

        let resolved = try await provider.resolveMedia(track: validTrack, quality: .flac)
        #expect(resolved.url.scheme == "https")
        #expect(resolved.url.host == "dav.local")
        #expect(resolved.url.port == 8443)
        #expect(resolved.url.path == "/dav/music/晴天.flac")
        let expectedAuth = "Basic " + Data("bob:pass123".utf8).base64EncodedString()
        #expect(resolved.headers["Authorization"] == expectedAuth)
        #expect(resolved.contentLength == 32_456_789)
        #expect(resolved.isLocalFile == false)

        let traversalTrack = Track(
            id: "/dav/music/../../etc/passwd",
            sourceId: "dav-2",
            sourceKind: .webdav,
            title: "bad",
            artist: "WebDAV",
            rawPayload: ["webdavPath": .string("/dav/music/../../etc/passwd")]
        )
        await #expect(throws: Error.self) {
            _ = try await provider.resolveMedia(track: traversalTrack, quality: .flac)
        }
    }

    @Test func testConnectionValidates207Or2xxAndFailsOn401() async throws {
        let secrets = InMemorySecretStore()
        try secrets.set("secret-pw", forKey: "remote.dav-3.password")
        let config = RemoteSourceConfig(
            id: "dav-3",
            name: "DAV",
            kind: .webdav,
            baseURL: URL(string: "https://dav.example.com")!,
            basePath: "/music",
            username: "user"
        )

        let okProvider = WebDAVProvider(
            config: config,
            secretStore: secrets,
            httpClient: MockWebDAVHTTPClient { _ in HTTPBridgeResponse(statusCode: 207, body: "<D:multistatus/>") }
        )
        try await okProvider.testConnection()

        let failProvider = WebDAVProvider(
            config: config,
            secretStore: secrets,
            httpClient: MockWebDAVHTTPClient { _ in
                HTTPBridgeResponse(statusCode: 401, body: "Unauthorized Authorization: Basic dXNlcjpzZWNyZXQtcHc=")
            }
        )
        do {
            try await failProvider.testConnection()
            Issue.record("Expected 401 to throw")
        } catch {
            let desc = error.localizedDescription
            #expect(!desc.contains("dXNlcjpzZWNyZXQtcHc="))
            #expect(!desc.contains("secret-pw"))
        }
    }
}
