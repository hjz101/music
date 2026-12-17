import Foundation
import Testing
@testable import MusicCore

@Suite("HeartbeatUpgrades")
struct HeartbeatUpgradeTests {
    @Test func stripsNonSungCreditLinesAndDetectsDuetAlignment() {
        let raw = """
        [00:00.00]作词：方文山
        [00:01.00]作曲：周杰伦
        [00:02.00]编曲：林迈可
        [00:03.00]版权声明：未经许可不得翻唱
        [00:10.00]男：故事的小黄花
        [00:14.00]女：从出生那年就飘着
        [00:18.00]合：童年的荡秋千
        """
        let doc = LRCParser.parse(lyric: raw)
        #expect(doc.lines.count == 3)
        #expect(doc.lines[0].alignment == .leading)
        #expect(doc.lines[1].alignment == .trailing)
        #expect(doc.lines[2].alignment == .center)
    }

    @Test func longToneRevealCurveRisesFastThenDriftsSmoothly() {
        let seg = LyricWordSegment(startTime: 10.0, endTime: 12.0, text: "爱")
        let attack = seg.revealProgress(at: 10.28)
        let mid = seg.revealProgress(at: 11.0)
        let end = seg.revealProgress(at: 12.0)

        #expect(attack >= 0.65 && attack <= 0.75)
        #expect(mid > attack && mid < 1.0)
        #expect(abs(end - 1.0) < 0.001)
        #expect(seg.peakGlowIntensity(at: 11.0) > 0.5)
        #expect(seg.peakGlowIntensity(at: 10.0) == 0.0)
    }

    @Test func audioQualityProbeDetectsHiResFlac24Flac16AndHonestMp3() {
        func makeFlacHeader(sampleRate: Int, bitDepth: Int) -> Data {
            var bytes = [UInt8](repeating: 0, count: 42)
            bytes[0] = 0x66; bytes[1] = 0x4C; bytes[2] = 0x61; bytes[3] = 0x43
            bytes[4] = 0; bytes[5] = 0; bytes[6] = 0; bytes[7] = 34
            let info = (UInt64(sampleRate) << 44) | ((UInt64(bitDepth - 1) & 0x1F) << 36)
            for i in 0..<8 {
                bytes[18 + i] = UInt8((info >> (56 - i * 8)) & 0xFF)
            }
            return Data(bytes)
        }

        let hiRes = AudioQualityProbe.inspectHeader(makeFlacHeader(sampleRate: 96_000, bitDepth: 24), claimedQuality: .flac)
        #expect(hiRes?.detectedQuality == .hires)
        #expect(hiRes?.formattedDetail == "96kHz/24bit")

        let flac24 = AudioQualityProbe.inspectHeader(makeFlacHeader(sampleRate: 48_000, bitDepth: 24), claimedQuality: .flac)
        #expect(flac24?.detectedQuality == .flac24bit)
        #expect(flac24?.formattedDetail == "48kHz/24bit")

        let cdFlac = AudioQualityProbe.inspectHeader(makeFlacHeader(sampleRate: 44_100, bitDepth: 16), claimedQuality: .hires)
        #expect(cdFlac?.detectedQuality == .flac)
        #expect(cdFlac?.formattedDetail == "44.1kHz/16bit")

        let fakeFlacMp3 = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00])
        let mp3 = AudioQualityProbe.inspectHeader(fakeFlacMp3, contentType: "audio/mpeg", claimedQuality: .flac)
        #expect(mp3?.detectedQuality == .q320k)
    }

    @Test func concurrentPlaybackResolverPreservesStrictPriorityOrder() async throws {
        struct DelayedResolver: MediaURLResolver {
            let resolverId: String
            let displayName: String
            let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]]
            let delayNs: UInt64
            let shouldFail: Bool

            func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
                if delayNs > 0 {
                    try await Task.sleep(nanoseconds: delayNs)
                }
                if shouldFail {
                    throw PluginError.executionFailed("resolver \(resolverId) failed")
                }
                return ResolvedMediaSource(
                    url: URL(string: "https://\(resolverId).test/track.flac")!,
                    quality: quality,
                    resolverId: resolverId
                )
            }
        }

        let track = Track(
            id: "t1",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦"
        )
        let primarySlowSuccess = DelayedResolver(
            resolverId: "lx-primary",
            displayName: "Primary",
            supportedQualitiesByPlatform: [.tx: [.flac]],
            delayNs: 80_000_000,
            shouldFail: false
        )
        let secondaryFastSuccess = DelayedResolver(
            resolverId: "qt-secondary",
            displayName: "Secondary",
            supportedQualitiesByPlatform: [.tx: [.flac]],
            delayNs: 10_000_000,
            shouldFail: false
        )
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let hit = try await resolver.resolve(
            track: track,
            preferredQuality: .flac,
            resolvers: [primarySlowSuccess, secondaryFastSuccess],
            originProvider: nil
        )
        #expect(hit.resolverId == "lx-primary")
    }

    @Test func lyricMatcherNormalizesTraditionalAndPenalizesWrongVersionOrArtist() {
        let target = Track(
            id: "orig-1",
            sourceId: "src-a",
            sourceKind: .plugin,
            title: "晴天",
            artist: "周杰伦",
            duration: 269
        )
        let traditionalExact = Track(
            id: "cand-1",
            sourceId: "src-b",
            sourceKind: .plugin,
            title: "晴天 (專輯版)",
            artist: "周杰倫",
            duration: 271
        )
        let liveMismatch = Track(
            id: "cand-2",
            sourceId: "src-b",
            sourceKind: .plugin,
            title: "晴天 (Live 演唱会)",
            artist: "周杰伦",
            duration: 270
        )
        let wrongArtist = Track(
            id: "cand-3",
            sourceId: "src-b",
            sourceKind: .plugin,
            title: "晴天",
            artist: "林俊杰",
            duration: 269
        )

        #expect(LyricMatcher.toSimplified("周杰倫") == "周杰伦")
        #expect(LyricMatcher.buildSearchQuery(for: traditionalExact) == "晴天 周杰伦")

        let exactScore = LyricMatcher.scoreCandidateTrack(target: target, candidate: traditionalExact)
        let liveScore = LyricMatcher.scoreCandidateTrack(target: target, candidate: liveMismatch)
        let wrongArtistScore = LyricMatcher.scoreCandidateTrack(target: target, candidate: wrongArtist)

        #expect(exactScore >= 85.0)
        #expect(exactScore - liveScore >= 30.0)
        #expect(exactScore - wrongArtistScore >= 55.0)
    }

    @Test func lyricMatcherScoresDocumentsAndRescuesCrossSourceLyrics() async {
        struct MockLyricProvider: MusicSourceProvider {
            let sourceId: String
            let displayName: String
            let capabilities: SourceCapabilities = [.search, .lyric]
            let tracks: [Track]
            let lyricById: [String: LyricPayload]

            func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
                SearchPage(tracks: tracks, isEnd: true)
            }

            func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
                throw PluginError.unsupportedCapability
            }

            func fetchLyric(track: Track) async throws -> LyricPayload? {
                lyricById[track.id]
            }
        }

        let target = Track(
            id: "t-origin",
            sourceId: "src-origin",
            sourceKind: .plugin,
            title: "晴天",
            artist: "周杰伦",
            duration: 269
        )
        let plainDoc = LRCParser.parse(lyric: "故事的小黄花\n从出生那年就飘着")
        let syncedDoc = LRCParser.parse(lyric: """
        [00:10.00]故事的小黄花
        [00:14.00]从出生那年就飘着
        [00:18.00]童年的荡秋千
        [00:22.00]随记忆一直晃到现在
        """)
        let wordTimedDoc = LRCParser.parse(lyric: """
        [10000,3000](10000,500)故(10500,500)事(11000,500)的(11500,500)小(12000,500)黄(12500,500)花
        [14000,3000](14000,500)从(14500,500)出(15000,500)生(15500,500)那(16000,500)年(16500,500)就
        [18000,3000](18000,500)童(18500,500)年(19000,500)的(19500,500)荡(20000,500)秋(20500,500)千
        [22000,3000](22000,500)随(22500,500)记(23000,500)忆(23500,500)一(24000,500)直(24500,500)晃
        """)

        #expect(LyricMatcher.scoreLyricDocument(nil) == 0)
        #expect(LyricMatcher.scoreLyricDocument(plainDoc) < 80)
        #expect(LyricMatcher.scoreLyricDocument(syncedDoc) >= 80)
        #expect(LyricMatcher.scoreLyricDocument(wordTimedDoc) >= 115)

        let candGood = Track(id: "c-good", sourceId: "src-b", sourceKind: .plugin, title: "晴天", artist: "周杰倫", duration: 270)
        let candBad = Track(id: "c-bad", sourceId: "src-b", sourceKind: .plugin, title: "晴天 (DJ版)", artist: "周杰伦", duration: 270)
        let provider = MockLyricProvider(
            sourceId: "src-b",
            displayName: "Backup",
            tracks: [candBad, candGood],
            lyricById: [
                "c-good": LyricPayload(rawLyric: """
                [00:10.00]故事的小黄花
                [00:14.00]从出生那年就飘着
                [00:18.00]童年的荡秋千
                [00:22.00]随记忆一直晃到现在
                """),
                "c-bad": LyricPayload(rawLyric: "[00:01.00]DJ remix")
            ]
        )

        let rescued = await LyricMatcher.findBestCrossSourceLyric(
            for: target,
            providers: [provider],
            currentBestScore: LyricMatcher.scoreLyricDocument(plainDoc)
        )
        #expect(rescued != nil)
        #expect(rescued?.sourceId == "src-b")
        #expect((rescued?.lyricScore ?? 0) >= 80)
        #expect(rescued?.document.lines.count == 4)
    }

    @Test func buildKaraokeSegmentsTokenizesCJKAndEnglishMonotonically() {
        let line = LyricLine(id: 0, time: 10.0, text: "故事的小黄花 Hello world!")
        let segments = LRCParser.buildKaraokeSegments(for: line, nextLineTime: 14.0)

        #expect(segments.count == 8)
        #expect(segments.map(\.text).joined() == line.text)
        #expect(abs((segments.first?.startTime ?? 0) - 10.0) < 0.001)
        #expect((segments.last?.endTime ?? 0) <= 14.001)
        for idx in 1..<segments.count {
            #expect(segments[idx].startTime >= segments[idx - 1].endTime - 0.0001)
            #expect(segments[idx].endTime >= segments[idx].startTime)
        }
    }

    @Test func resolverHealthTrackerDemotesFailingResolversAndRecoversOnSuccess() {
        struct StubResolver: MediaURLResolver {
            let resolverId: String
            let displayName: String
            let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [.tx: [.flac]]
            func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
                ResolvedMediaSource(url: URL(string: "https://\(resolverId).test/a.flac")!, quality: quality, resolverId: resolverId)
            }
        }

        let tracker = ResolverHealthTracker(failureThreshold: 3, cooldownDuration: 180)
        let r1 = StubResolver(resolverId: "r1", displayName: "R1")
        let r2 = StubResolver(resolverId: "r2", displayName: "R2")
        let now = Date()

        tracker.recordFailure(resolverId: "r1", now: now)
        tracker.recordFailure(resolverId: "r1", now: now)
        #expect(!tracker.isCoolingDown(resolverId: "r1", now: now))

        tracker.recordFailure(resolverId: "r1", now: now)
        #expect(tracker.isCoolingDown(resolverId: "r1", now: now))

        let ordered = tracker.prioritize([r1, r2], now: now)
        #expect(ordered.map(\.resolverId) == ["r2", "r1"])

        tracker.recordSuccess(resolverId: "r1", latencyMs: 120)
        #expect(!tracker.isCoolingDown(resolverId: "r1", now: now))
        #expect(tracker.prioritize([r1, r2], now: now).map(\.resolverId) == ["r1", "r2"])
    }
}
