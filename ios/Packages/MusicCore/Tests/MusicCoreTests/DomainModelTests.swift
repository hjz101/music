import Foundation
import Testing
@testable import MusicCore

@Suite("Domain Models & LogRedactor")
struct DomainModelTests {
    @Test func platformCodeNormalizesChineseAndAliases() {
        #expect(PlatformCode.normalize("QQ音乐") == .tx)
        #expect(PlatformCode.normalize("tx") == .tx)
        #expect(PlatformCode.normalize("网易云音乐") == .wy)
        #expect(PlatformCode.normalize("netease") == .wy)
        #expect(PlatformCode.normalize("酷狗") == .kg)
        #expect(PlatformCode.normalize("酷我音乐") == .kw)
        #expect(PlatformCode.normalize("咪咕") == .mg)
        #expect(PlatformCode.normalize("汽水音乐") == .qs)
        #expect(PlatformCode.normalize("sd") == .qs)
        #expect(PlatformCode.normalize("bandcamp") == .custom("bandcamp"))
    }

    @Test func audioQualityMappingAndFallbackOrder() {
        #expect(AudioQuality.fromMusicFree("low") == .q128k)
        #expect(AudioQuality.fromMusicFree("standard") == .q320k)
        #expect(AudioQuality.fromMusicFree("high") == .flac)
        #expect(AudioQuality.fromMusicFree("super") == .flac24bit)
        #expect(AudioQuality.fromQTAlias("exhigh") == .q320k)
        #expect(AudioQuality.fromQTAlias("lossless+") == .flac24bit)
        #expect(AudioQuality.hires.fallbackChain() == [.hires, .flac24bit, .flac, .q320k, .q128k])
    }

    @Test func trackRoundTripsRawPayloadForLXAndMusicFree() throws {
        let track = Track(
            id: "123",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            artworkURL: URL(string: "https://example.com/a.jpg"),
            duration: 269,
            rawPayload: ["songmid": .string("0039MnYb0qxYhV"), "hash": .string("ABC")]
        )
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        #expect(decoded == track)
        #expect(decoded.rawPayload?["songmid"] == .string("0039MnYb0qxYhV"))
    }

    @Test func logRedactorScrubsQuerySecretsAndHeaders() {
        let raw = "GET https://api.example.com/url?source=tx&key=SECRET_123&token=abc&vkey=xyz X-API-Key: CERU_KEY-1111-2222"
        let scrubbed = LogRedactor.redact(raw)
        #expect(!scrubbed.contains("SECRET_123"))
        #expect(!scrubbed.contains("abc"))
        #expect(!scrubbed.contains("xyz"))
        #expect(!scrubbed.contains("CERU_KEY-1111-2222"))
        #expect(scrubbed.contains("source=tx"))

        let headers = LogRedactor.redactHeaders([
            "X-API-Key": "secret",
            "X-Request-Key": "secret2",
            "Authorization": "Bearer tok",
            "User-Agent": "MusicApp/1.0"
        ])
        #expect(headers["X-API-Key"] == "<redacted>")
        #expect(headers["X-Request-Key"] == "<redacted>")
        #expect(headers["Authorization"] == "<redacted>")
        #expect(headers["User-Agent"] == "MusicApp/1.0")
    }
}
