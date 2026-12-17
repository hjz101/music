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
}
