import Foundation
import Testing
@testable import MusicCore

private struct StubResolver: MediaURLResolver {
    let resolverId: String
    let displayName: String
    let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]]
    let handler: @Sendable (PlatformCode, Track, AudioQuality) async throws -> ResolvedMediaSource

    func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        try await handler(platform, track, quality)
    }
}

private struct StubProvider: MusicSourceProvider {
    let sourceId: String
    let displayName: String
    let capabilities: SourceCapabilities = [.search, .resolveMedia]
    let mediaHandler: @Sendable (Track, AudioQuality) async throws -> ResolvedMediaSource

    func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        SearchPage(tracks: [], isEnd: true)
    }

    func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        try await mediaHandler(track, quality)
    }

    func fetchLyric(track: Track) async throws -> LyricPayload? { nil }
}

private let sampleTrack = Track(
    id: "t1",
    sourceId: "mf-qq",
    sourceKind: .plugin,
    platformCode: .tx,
    title: "晴天",
    artist: "周杰伦",
    rawPayload: ["songmid": .string("mid1")]
)

@Suite("PlaybackResolver")
struct PlaybackResolverTests {
    @Test func prefersOrderedExternalResolversWhenEnabled() async throws {
        let r1 = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.q128k, .q320k, .flac]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://lx1.test/\(q.rawValue).flac")!, quality: q, resolverId: "lx-1")
        }
        let r2 = StubResolver(resolverId: "qt-2", displayName: "QT2", supportedQualitiesByPlatform: [.tx: [.q320k]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://qt2.test/\(q.rawValue).mp3")!, quality: q, resolverId: "qt-2")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let res = try await resolver.resolve(track: sampleTrack, preferredQuality: .flac, resolvers: [r1, r2], originProvider: nil)
        #expect(res.resolverId == "lx-1")
        #expect(res.quality == .flac)
    }

    @Test func downgradesQualityWithinResolverBeforeFailingOver() async throws {
        let r1 = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.q128k, .q320k]]) { _, _, q in
            if q == .q320k { throw PluginError.executionFailed("320k unavailable") }
            return ResolvedMediaSource(url: URL(string: "https://lx1.test/128.mp3")!, quality: q, resolverId: "lx-1")
        }
        let r2 = StubResolver(resolverId: "qt-2", displayName: "QT2", supportedQualitiesByPlatform: [.tx: [.q320k]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://qt2.test/320.mp3")!, quality: q, resolverId: "qt-2")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let res = try await resolver.resolve(track: sampleTrack, preferredQuality: .flac, resolvers: [r1, r2], originProvider: nil)
        #expect(res.resolverId == "lx-1")
        #expect(res.quality == .q128k)
    }

    @Test func failsOverToNextResolverOn429OrError() async throws {
        let r1 = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.q320k]]) { _, _, _ in
            throw PluginError.executionFailed("429 请求过速")
        }
        let r2 = StubResolver(resolverId: "qt-2", displayName: "QT2", supportedQualitiesByPlatform: [.tx: [.q320k]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://qt2.test/ok.mp3")!, quality: q, resolverId: "qt-2")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let res = try await resolver.resolve(track: sampleTrack, preferredQuality: .q320k, resolvers: [r1, r2], originProvider: nil)
        #expect(res.resolverId == "qt-2")
    }

    @Test func fallsBackToOriginMusicFreeProvider() async throws {
        let wyOnly = StubResolver(resolverId: "lx-wy", displayName: "WYOnly", supportedQualitiesByPlatform: [.wy: [.q320k]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://wy.test/a.mp3")!, quality: q, resolverId: "lx-wy")
        }
        let origin = StubProvider(sourceId: "mf-qq", displayName: "MF-QQ") { _, q in
            ResolvedMediaSource(url: URL(string: "https://mf.test/fallback.mp3")!, quality: q, resolverId: "mf-qq")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let res = try await resolver.resolve(track: sampleTrack, preferredQuality: .q320k, resolvers: [wyOnly], originProvider: origin)
        #expect(res.resolverId == "mf-qq")
    }

    @Test func skipsExternalResolversWhenPreferenceDisabled() async throws {
        let r1 = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.flac]]) { _, _, q in
            ResolvedMediaSource(url: URL(string: "https://lx1.test/a.flac")!, quality: q, resolverId: "lx-1")
        }
        let origin = StubProvider(sourceId: "mf-qq", displayName: "MF-QQ") { _, q in
            ResolvedMediaSource(url: URL(string: "https://mf.test/origin.flac")!, quality: q, resolverId: "mf-qq")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: false)
        let res = try await resolver.resolve(track: sampleTrack, preferredQuality: .flac, resolvers: [r1], originProvider: origin)
        #expect(res.resolverId == "mf-qq")
    }

    @Test func returnsAllAttemptsWhenEverythingFails() async throws {
        let r1 = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.q128k]]) { _, _, _ in
            throw PluginError.executionFailed("failed key=SECRET_999")
        }
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        do {
            _ = try await resolver.resolve(track: sampleTrack, preferredQuality: .q128k, resolvers: [r1], originProvider: nil)
            Issue.record("Expected allSourcesFailed")
        } catch let err as PlaybackResolutionError {
            if case .allSourcesFailed(let attempts) = err {
                #expect(attempts.count == 1)
                #expect(!attempts[0].errorDescription.contains("SECRET_999"))
            }
        }
    }

    @Test func deduplicatesOriginCR3PluginFromExternalResolversDuringFailover() async throws {
        let cr3Track = Track(
            id: "100",
            sourceId: "cr3-bundle::tx",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦",
            rawPayload: ["songmid": .string("mid_100")]
        )
        let lxResolver = StubResolver(resolverId: "lx-1", displayName: "LX1", supportedQualitiesByPlatform: [.tx: [.flac]]) { _, track, _ in
            #expect(track.resolverSongId == "mid_100")
            throw PluginError.executionFailed("LX temporary failure")
        }
        let cr3AsResolver = StubResolver(resolverId: "cr3-bundle", displayName: "CR3Bundle", supportedQualitiesByPlatform: [.tx: [.flac]]) { _, _, _ in
            Issue.record("Should not invoke origin CR3 bundle in external resolver loop before originProvider fallback")
            throw PluginError.executionFailed("duplicate")
        }
        let cr3OriginProvider = StubProvider(sourceId: "cr3-bundle::tx", displayName: "QQ音乐") { _, q in
            ResolvedMediaSource(url: URL(string: "https://cr3.test/fallback.flac")!, quality: q, resolverId: "cr3-bundle::tx")
        }

        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let res = try await resolver.resolve(
            track: cr3Track,
            preferredQuality: .flac,
            resolvers: [lxResolver, cr3AsResolver],
            originProvider: cr3OriginProvider
        )
        #expect(res.resolverId == "cr3-bundle::tx")
        #expect(res.url.absoluteString == "https://cr3.test/fallback.flac")
    }
}
