import Foundation
import Testing
@testable import MusicCore

private final class ScrobbleStubHTTP: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    var failNext = false
    var capturedRequests: [HTTPBridgeRequest] = []

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        let shouldFail: Bool = lock.withLock {
            capturedRequests.append(request)
            return failNext
        }
        if shouldFail {
            return HTTPBridgeResponse(statusCode: 503, headers: [:], body: "unavailable")
        }
        return HTTPBridgeResponse(statusCode: 200, headers: [:], body: #"{"status":"ok"}"#)
    }
}

private final class ScrobbleMemorySecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: String] = [:]
    func set(_ value: String, forKey key: String) throws { lock.withLock { map[key] = value } }
    func get(forKey key: String) throws -> String? { lock.withLock { map[key] } }
    func delete(forKey key: String) throws { _ = lock.withLock { map.removeValue(forKey: key) } }
}

@Suite("ScrobbleService")
struct ScrobbleServiceTests {
    @Test func evaluatesStandardScrobbleThresholds() {
        #expect(ScrobbleService.shouldScrobble(playedSeconds: 25, duration: 25) == false) // < 30s
        #expect(ScrobbleService.shouldScrobble(playedSeconds: 90, duration: 200) == false) // < 50%
        #expect(ScrobbleService.shouldScrobble(playedSeconds: 100, duration: 200) == true) // == 50%
        #expect(ScrobbleService.shouldScrobble(playedSeconds: 240, duration: 900) == true) // >= 240s cap
    }

    @Test func generatesDeterministicLastFmMD5Signature() {
        let sig = ScrobbleService.makeLastFmSignature(
            params: [
                "method": "track.scrobble",
                "api_key": "KEY123",
                "artist": "Jay",
                "track": "QingTian",
                "format": "json"
            ],
            apiSecret: "SECRET456"
        )
        #expect(sig.count == 32)
        #expect(sig == sig.lowercased())
    }

    @Test @MainActor func queuesFailedListenBrainzScrobbleAndFlushesWhenOnline() async throws {
        let suite = "test.scrobble.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let http = ScrobbleStubHTTP()
        let secrets = ScrobbleMemorySecrets()
        let service = ScrobbleService(secretStore: secrets, httpClient: http, defaults: defaults)
        try service.saveListenBrainzToken("lb-token-xyz")
        #expect(service.listenBrainzEnabled == true)

        let track = Track(id: "1", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "晴天", artist: "周杰伦", duration: 269)

        http.failNext = true
        await service.submitScrobble(track: track, startedAt: Date(timeIntervalSince1970: 1700000000))
        #expect(service.pendingEntries.count == 1)

        http.failNext = false
        await service.flushPendingQueue()
        #expect(service.pendingEntries.isEmpty)
        #expect(http.capturedRequests.last?.headers["Authorization"] == "Token lb-token-xyz")
    }
}
