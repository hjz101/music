import Foundation
import Testing
@testable import MusicCore

private final class StubHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    let handler: @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse
    init(_ handler: @escaping @Sendable (HTTPBridgeRequest) async throws -> HTTPBridgeResponse) {
        self.handler = handler
    }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try await handler(request)
    }
}

private final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func set(_ value: String, forKey key: String) throws {
        lock.withLock { storage[key] = value }
    }
    func get(forKey key: String) throws -> String? {
        lock.withLock { storage[key] }
    }
    func delete(forKey key: String) throws {
        _ = lock.withLock { storage.removeValue(forKey: key) }
    }
}

@Suite("PlatformPlaylistImporter & OfficialAccountService")
struct PlatformAccountAndPlaylistImportTests {
    @Test func parsesShareLinksAcrossAllSixPlatforms() {
        let wy = PlatformPlaylistImporter.parseDirectLink("分享歌单「深夜单曲循环」https://music.163.com/#/playlist?id=24381616 (@网易云音乐)")
        #expect(wy?.platform == .wy)
        #expect(wy?.playlistId == "24381616")
        #expect(PlatformPlaylistImporter.extractTitleFromShareCopy("分享歌单「深夜单曲循环」https://music.163.com") == "深夜单曲循环")

        let tx = PlatformPlaylistImporter.parseDirectLink("https://y.qq.com/n/ryqq/playlist/7654321098")
        #expect(tx?.platform == .tx)
        #expect(tx?.playlistId == "7654321098")

        let kg = PlatformPlaylistImporter.parseDirectLink("https://www.kugou.com/yy/special/single/512345.html")
        #expect(kg?.platform == .kg)
        #expect(kg?.playlistId == "512345")

        let kw = PlatformPlaylistImporter.parseDirectLink("https://www.kuwo.cn/playlist_detail/1082685104")
        #expect(kw?.platform == .kw)
        #expect(kw?.playlistId == "1082685104")

        let mg = PlatformPlaylistImporter.parseDirectLink("https://music.migu.cn/v3/music/playlist/192837465")
        #expect(mg?.platform == .mg)
        #expect(mg?.playlistId == "192837465")

        let qs = PlatformPlaylistImporter.parseDirectLink("https://qishui.douyin.com/s/playlist?playlist_id=712345678901")
        #expect(qs?.platform == .qs)
        #expect(qs?.playlistId == "712345678901")

        let raw = PlatformPlaylistImporter.parseDirectLink("987654321", hintPlatform: .tx)
        #expect(raw?.platform == .tx)
        #expect(raw?.playlistId == "987654321")
    }

    @Test func resolvesShortLinkRedirectsBeforeParsing() async {
        let importer = PlatformPlaylistImporter { shortURL in
            if shortURL.host == "163cn.tv" {
                return URL(string: "https://y.music.163.com/m/playlist?id=55667788&userid=1")
            }
            return nil
        }
        let parsed = await importer.resolveAndParse("听听这个歌单 https://163cn.tv/abcXYZ")
        #expect(parsed?.platform == .wy)
        #expect(parsed?.playlistId == "55667788")
    }

    @Test @MainActor func accountStorePersistsSessionAndIsolatesCookieInSecretStore() throws {
        let suiteName = "test.account.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let secrets = InMemorySecretStore()
        let vault = PlatformCookieVault()
        let store = PlatformAccountStore(secretStore: secrets, vault: vault, defaults: defaults)

        let session = PlatformAccountSession(platform: .wy, userId: "12345", nickname: "测试用户", isVIPHint: true)
        try store.saveAccount(session: session, cookieHeader: "MUSIC_U=secret_token_123; __csrf=abc")

        #expect(store.session(for: .wy)?.nickname == "测试用户")
        #expect(vault.cookieValue(named: "MUSIC_U", for: .wy) == "secret_token_123")
        #expect(try secrets.get(forKey: PlatformAccountStore.cookieSecretKey(for: .wy)) == "MUSIC_U=secret_token_123; __csrf=abc")

        // Reload in fresh instance to verify persistence + vault re-hydration
        let vault2 = PlatformCookieVault()
        let reloaded = PlatformAccountStore(secretStore: secrets, vault: vault2, defaults: defaults)
        #expect(reloaded.session(for: .wy)?.userId == "12345")
        #expect(vault2.hasCookie(for: .wy) == true)

        reloaded.logout(platform: .wy)
        #expect(reloaded.session(for: .wy) == nil)
        #expect(vault2.hasCookie(for: .wy) == false)
        #expect(try secrets.get(forKey: PlatformAccountStore.cookieSecretKey(for: .wy)) == nil)
    }

    @Test func officialAccountResolverRejectsNeteaseTrialAndResolvesFullTrack() async throws {
        let vault = PlatformCookieVault()
        vault.setCookie("MUSIC_U=valid_vip_cookie", for: .wy)

        let trialClient = StubHTTPClient { _ in
            let json = #"{"code":200,"data":[{"id":1001,"url":"https://m7.music.126.net/trial.mp3","level":"standard","freeTrialInfo":{"start":0,"end":30}}]}"#
            return HTTPBridgeResponse(statusCode: 200, headers: [:], body: json)
        }
        let trialResolver = OfficialAccountMediaResolver(httpClient: trialClient, vault: vault)
        let track = Track(id: "1001", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "Test", artist: "Artist")

        var trialRejected = false
        do {
            _ = try await trialResolver.resolveURL(platform: .wy, track: track, quality: .flac)
        } catch {
            trialRejected = true
        }
        #expect(trialRejected == true)

        let fullClient = StubHTTPClient { req in
            #expect(req.headers["Cookie"]?.contains("MUSIC_U=valid_vip_cookie") == true)
            let json = #"{"code":200,"data":[{"id":1001,"url":"http://m8.music.126.net/full.flac","level":"lossless","freeTrialInfo":null}]}"#
            return HTTPBridgeResponse(statusCode: 200, headers: [:], body: json)
        }
        let fullResolver = OfficialAccountMediaResolver(httpClient: fullClient, vault: vault)
        let resolved = try await fullResolver.resolveURL(platform: .wy, track: track, quality: .flac)
        #expect(resolved.url.absoluteString == "https://m8.music.126.net/full.flac")
        #expect(resolved.quality == .flac)
        #expect(resolved.resolverId == "official_account::wy")
    }

    @Test func distinguishesAuthenticatedCookiesFromVisitorCookies() {
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "NMTID=visitor_only", for: .wy) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "MUSIC_U=token123; __csrf=abc", for: .wy) == true)

        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "pgv_pvid=12345; ts_uid=999", for: .tx) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "uin=o123456; qqmusic_key=Q_H_L_63abc", for: .tx) == true)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "wxuin=987654; qm_keyst=W_X_63xyz", for: .tx) == true)

        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "kg_mid=anon_id", for: .kg) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "kg_mid=anon; KugooID=10086; t=abcdef", for: .kg) == true)

        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "kw_token=csrf_only", for: .kw) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "kw_token=csrf; userid=889900; websid=xyz", for: .kw) == true)

        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "mg_anon=1", for: .mg) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "migu_music_status=true; SESSION=abc", for: .mg) == true)

        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "ttwid=anon_visitor", for: .qs) == false)
        #expect(PlatformCookieVault.hasAuthenticatedCookie(in: "sessionid=abc123; uid_tt=999", for: .qs) == true)
        #expect(PlatformCookieVault.cookieDomains(for: .qs).contains("qishui.com"))
    }

    @Test func preferredResolverIdOverridesHealthPriorityAndFallsBackOnFailure() async throws {
        struct MockResolver: MediaURLResolver {
            let resolverId: String
            let displayName: String
            let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.wy: [.q320k, .flac]]
            let shouldFail: Bool
            func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
                if shouldFail {
                    throw PluginError.executionFailed("mock failure")
                }
                return ResolvedMediaSource(
                    url: URL(string: "https://example.com/\(resolverId).flac")!,
                    quality: quality,
                    resolverId: resolverId
                )
            }
        }

        let health = ResolverHealthTracker()
        health.recordFailure(resolverId: "plugin_b")
        health.recordSuccess(resolverId: "plugin_a", latencyMs: 50)
        let resolverEngine = PlaybackResolver(preferExternalResolvers: true, healthTracker: health)
        let track = Track(id: "42", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "Song", artist: "Artist")

        // Without preference, healthy plugin_a wins
        let autoHit = try await resolverEngine.resolve(
            track: track,
            preferredQuality: .flac,
            resolvers: [
                MockResolver(resolverId: "plugin_a", displayName: "A", shouldFail: false),
                MockResolver(resolverId: "plugin_b", displayName: "B", shouldFail: false)
            ],
            originProvider: nil
        )
        #expect(autoHit.resolverId == "plugin_a")

        // With explicit preference for plugin_b, plugin_b overrides health ranking and wins
        let preferredHit = try await resolverEngine.resolve(
            track: track,
            preferredQuality: .flac,
            resolvers: [
                MockResolver(resolverId: "plugin_a", displayName: "A", shouldFail: false),
                MockResolver(resolverId: "plugin_b", displayName: "B", shouldFail: false)
            ],
            originProvider: nil,
            preferredResolverId: "plugin_b"
        )
        #expect(preferredHit.resolverId == "plugin_b")

        // If preferred resolver fails, seamlessly falls back to remaining resolver
        let fallbackHit = try await resolverEngine.resolve(
            track: track,
            preferredQuality: .flac,
            resolvers: [
                MockResolver(resolverId: "plugin_a", displayName: "A", shouldFail: false),
                MockResolver(resolverId: "plugin_b", displayName: "B", shouldFail: true)
            ],
            originProvider: nil,
            preferredResolverId: "plugin_b"
        )
        #expect(fallbackHit.resolverId == "plugin_a")
    }

    @Test func qqSessionProvidesFallbackAvatarURLFromNumericUin() async {
        let failingClient = StubHTTPClient { _ in
            throw OfficialCatalogError.httpError(statusCode: 500, platform: .tx)
        }
        let service = OfficialAccountService(httpClient: failingClient, vault: PlatformCookieVault())
        let session = await service.verifySession(platform: .tx, cookieHeader: "uin=o10086123; qqmusic_key=abc")
        #expect(session.userId == "10086123")
        #expect(session.avatarURL?.absoluteString == "https://q1.qlogo.cn/g?b=qq&nk=10086123&s=140")
    }
}
