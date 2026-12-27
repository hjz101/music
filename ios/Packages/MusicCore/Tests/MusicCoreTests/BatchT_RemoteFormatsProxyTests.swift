import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class BatchTMockHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [HTTPBridgeRequest] = []
    let handler: @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    var recordedRequests: [HTTPBridgeRequest] {
        lock.withLock { requests }
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        lock.withLock { requests.append(request) }
        return try handler(request)
    }
}

private func queryItemsMap(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    var result: [String: String] = [:]
    for item in items {
        result[item.name] = item.value ?? ""
    }
    return result
}

private func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt64LE(_ data: inout Data, _ value: UInt64) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func makeOggPage(
    headerType: UInt8,
    granule: UInt64,
    serial: UInt32,
    sequence: UInt32,
    packets: [Data],
    continueLastPacket: Bool = false
) -> Data {
    var segments: [UInt8] = []
    var payload = Data()
    for (idx, packet) in packets.enumerated() {
        payload.append(packet)
        var remaining = packet.count
        while remaining >= 255 {
            segments.append(255)
            remaining -= 255
        }
        let isLast = (idx == packets.count - 1)
        if !(isLast && continueLastPacket) {
            segments.append(UInt8(remaining))
        }
    }

    var page = Data("OggS".utf8)
    page.append(0) // version
    page.append(headerType)
    appendUInt64LE(&page, granule)
    appendUInt32LE(&page, serial)
    appendUInt32LE(&page, sequence)
    appendUInt32LE(&page, 0) // CRC placeholder
    page.append(UInt8(segments.count))
    page.append(contentsOf: segments)
    page.append(payload)
    return page
}

private func makeAPEv2Footer(fields: [(String, String)]) -> Data {
    var itemsData = Data()
    for (key, value) in fields {
        let valBytes = Data(value.utf8)
        appendUInt32LE(&itemsData, UInt32(valBytes.count))
        appendUInt32LE(&itemsData, 0) // UTF-8 text item
        itemsData.append(Data(key.utf8))
        itemsData.append(0) // null terminator
        itemsData.append(valBytes)
    }
    let tagSize = UInt32(itemsData.count + 32)
    var footer = Data("APETAGEX".utf8)
    appendUInt32LE(&footer, 2000) // APEv2
    appendUInt32LE(&footer, tagSize)
    appendUInt32LE(&footer, UInt32(fields.count))
    appendUInt32LE(&footer, 0) // footer flags
    appendUInt64LE(&footer, 0) // reserved
    return itemsData + footer
}

@Suite("Batch T: Remote Transcode & Sync, Ogg/Opus/WV/APE, Proxy/Mirror Routing")
struct BatchT_RemoteFormatsProxyTests {

    // MARK: - 1. RemoteTranscodeURLBuilder & Provider Resolution

    @Test("RemoteTranscodeURLBuilder constructs Subsonic, Jellyfin/Emby, and Plex transcode & direct URLs")
    func transcodeURLBuilderAllServers() throws {
        // OpenSubsonic / Navidrome
        let subBase = URL(string: "https://nav.example.com/music")!
        let subAuth = [URLQueryItem(name: "u", value: "alice"), URLQueryItem(name: "t", value: "tok"), URLQueryItem(name: "s", value: "salt")]
        let subTranscoded = try RemoteTranscodeURLBuilder.buildSubsonicStreamURL(
            baseURL: subBase,
            authQueryItems: subAuth,
            songId: "song-42",
            codec: .opus,
            bitrateKbps: 128
        )
        #expect(subTranscoded.path == "/music/rest/stream.view")
        let subQ = queryItemsMap(subTranscoded)
        #expect(subQ["id"] == "song-42")
        #expect(subQ["format"] == "opus")
        #expect(subQ["maxBitRate"] == "128")

        let subDirect = try RemoteTranscodeURLBuilder.buildSubsonicStreamURL(
            baseURL: subBase,
            authQueryItems: subAuth,
            songId: "song-42",
            codec: .original,
            bitrateKbps: 320
        )
        let subDirectQ = queryItemsMap(subDirect)
        #expect(subDirectQ["format"] == nil)
        #expect(subDirectQ["maxBitRate"] == nil)

        // Jellyfin / Emby
        let jfBase = URL(string: "https://jf.example.com:8920")!
        let jfTranscoded = try RemoteTranscodeURLBuilder.buildJellyfinUniversalURL(
            baseURL: jfBase,
            itemId: "item-99",
            userId: "user-7",
            token: "jf-tok",
            deviceId: "dev-1",
            codec: .aac,
            bitrateKbps: 192
        )
        #expect(jfTranscoded.path == "/Audio/item-99/universal")
        let jfQ = queryItemsMap(jfTranscoded)
        #expect(jfQ["audioCodec"] == "aac")
        #expect(jfQ["maxStreamingBitrate"] == "192000")
        #expect(jfQ["transcodingProtocol"] == "http")
        #expect(jfQ["userId"] == "user-7")
        #expect(jfQ["api_key"] == "jf-tok")

        let jfDirect = try RemoteTranscodeURLBuilder.buildJellyfinUniversalURL(
            baseURL: jfBase,
            itemId: "item-99",
            userId: "user-7",
            token: "jf-tok",
            deviceId: "dev-1",
            codec: .original,
            bitrateKbps: 320
        )
        #expect(jfDirect.path == "/Audio/item-99/stream")
        #expect(queryItemsMap(jfDirect)["static"] == "true")

        // Plex
        let plexBase = URL(string: "http://192.168.1.50:32400")!
        let plexTranscoded = try RemoteTranscodeURLBuilder.buildPlexTranscodeURL(
            baseURL: plexBase,
            ratingKey: "5512",
            partKey: "/library/parts/77/file.flac",
            token: "plex-tok",
            clientIdentifier: "Xinran-px1",
            codec: .mp3,
            bitrateKbps: 160
        )
        #expect(plexTranscoded.path == "/music/:/transcode/universal/start.mp3")
        let plexQ = queryItemsMap(plexTranscoded)
        #expect(plexQ["musicBitrate"] == "160")
        #expect(plexQ["path"] == "/library/metadata/5512")
        #expect(plexQ["X-Plex-Token"] == "plex-tok")

        let plexDirect = try RemoteTranscodeURLBuilder.buildPlexTranscodeURL(
            baseURL: plexBase,
            ratingKey: "5512",
            partKey: "/library/parts/77/file.flac",
            token: "plex-tok",
            clientIdentifier: "Xinran-px1",
            codec: .original,
            bitrateKbps: 320
        )
        #expect(plexDirect.path == "/library/parts/77/file.flac")
    }

    @Test("RemoteTranscodePolicy selects Wi-Fi vs Cellular transcoding settings cleanly")
    @MainActor
    func transcodePolicyStorePersistenceAndNetworkSwitch() {
        let suiteName = "BatchT.TranscodePolicy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = RemoteTranscodePolicyStore(userDefaults: defaults, storageKey: "policy.test")
        #expect(store.activeTranscodeSetting(isCellularOverride: true) == nil)

        store.policy = RemoteTranscodePolicy(
            enabled: true,
            wifiCodec: .original,
            wifiBitrateKbps: 320,
            cellularCodec: .opus,
            cellularBitrateKbps: 128
        )
        store.updateNetworkState(isCellular: true)
        #expect(store.activeTranscodeSetting()?.codec == .opus)
        #expect(store.activeTranscodeSetting()?.bitrateKbps == 128)
        #expect(store.activeTranscodeSetting(isCellularOverride: false) == nil)

        // Verify persistence
        let reloaded = RemoteTranscodePolicyStore(userDefaults: defaults, storageKey: "policy.test")
        #expect(reloaded.policy.enabled == true)
        #expect(reloaded.policy.cellularCodec == .opus)
        #expect(reloaded.policy.cellularBitrateKbps == 128)
    }

    // MARK: - 2. RemoteOfflineSyncQueue Persistence, Retry & Provider Flush

    @Test("RemoteOfflineSyncQueue persists events, retries failures, and flushes Subsonic, Jellyfin, and Plex providers")
    @MainActor
    func offlineSyncQueueFlushAcrossAllProviders() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("batcht-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let queueFile = tempDir.appendingPathComponent("queue.json")

        let http = BatchTMockHTTPClient { req in
            let path = req.url.path
            if path.hasSuffix("/rest/star.view") || path.hasSuffix("/rest/unstar.view") || path.hasSuffix("/rest/scrobble.view") {
                return HTTPBridgeResponse(statusCode: 200, body: #"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#)
            }
            if path.hasSuffix("/Users/AuthenticateByName") {
                return HTTPBridgeResponse(statusCode: 200, body: #"{"AccessToken":"jf-access","User":{"Id":"jf-uid-1"}}"#)
            }
            if path.contains("/FavoriteItems/") || path.hasSuffix("/Sessions/Playing/Stopped") {
                return HTTPBridgeResponse(statusCode: 204, body: "")
            }
            if path == "/:/scrobble" || path == "/:/rate" || path == "/:/timeline" {
                return HTTPBridgeResponse(statusCode: 200, body: "")
            }
            return HTTPBridgeResponse(statusCode: 500, body: "unexpected \(path)")
        }

        let container = try ModelContainer(
            for: RemoteSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let secrets = InMemorySecretStore()
        let manager = RemoteLibraryManager(modelContext: container.mainContext, secretStore: secrets, httpClient: http)

        let subRec = try manager.addSource(
            name: "Nav",
            kind: .opensubsonic,
            baseURL: URL(string: "https://nav.local")!,
            username: "u",
            password: "pw"
        )
        let jfRec = try manager.addSource(
            name: "JF",
            kind: .jellyfin,
            baseURL: URL(string: "https://jf.local")!,
            username: "admin",
            password: "pw"
        )
        let plexRec = try manager.addSource(
            name: "Plex",
            kind: .plex,
            baseURL: URL(string: "https://plex.local")!,
            username: "",
            password: "plex-secret-token"
        )

        let queue = RemoteOfflineSyncQueue(storageURL: queueFile, maxRetries: 2)
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: subRec.sourceId, serverKind: .opensubsonic, trackId: "s1", action: .favorite))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: subRec.sourceId, serverKind: .opensubsonic, trackId: "s2", action: .scrobblePlay))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: jfRec.sourceId, serverKind: .jellyfin, trackId: "j1", action: .favorite))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: jfRec.sourceId, serverKind: .jellyfin, trackId: "j2", action: .progress(seconds: 45)))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: plexRec.sourceId, serverKind: .plex, trackId: "p1", action: .scrobblePlay))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: plexRec.sourceId, serverKind: .plex, trackId: "p2", action: .unfavorite))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId: "missing-source", serverKind: .plex, trackId: "p3", action: .scrobblePlay))

        // Verify persistence across instances
        let reloaded = RemoteOfflineSyncQueue(storageURL: queueFile, maxRetries: 2)
        #expect(reloaded.pendingCount == 7)

        // First flush: 6 succeed, 1 fails with retryCount=1
        let summary1 = await reloaded.flush(using: manager)
        #expect(summary1.attempted == 7)
        #expect(summary1.succeeded == 6)
        #expect(summary1.failed == 1)
        #expect(summary1.dropped == 0)
        #expect(reloaded.pendingCount == 1)
        #expect(reloaded.events.first?.retryCount == 1)

        // Second flush hits maxRetries (2) and drops the failing event
        let summary2 = await reloaded.flush(using: manager)
        #expect(summary2.attempted == 1)
        #expect(summary2.dropped == 1)
        #expect(reloaded.pendingCount == 0)

        let paths = http.recordedRequests.map(\.url.path)
        #expect(paths.contains("/rest/star.view"))
        #expect(paths.contains("/rest/scrobble.view"))
        #expect(paths.contains("/Users/jf-uid-1/FavoriteItems/j1"))
        #expect(paths.contains("/Sessions/Playing/Stopped"))
        #expect(paths.contains("/:/scrobble"))
        #expect(paths.contains("/:/rate"))
    }

    // MARK: - 3. OggOpusDecoder Binary Parsing

    @Test("OggOpusDecoder parses multi-page OggS stream with OpusHead, OpusTags, and long laced packets")
    func oggOpusBinaryParsing() throws {
        // Build OpusHead (19 bytes)
        var headPacket = Data("OpusHead".utf8)
        headPacket.append(1) // version
        headPacket.append(2) // stereo
        appendUInt16LE(&headPacket, 312) // pre-skip
        appendUInt32LE(&headPacket, 44_100) // original input sample rate
        appendUInt16LE(&headPacket, UInt16(bitPattern: Int16(-256))) // -1.0 dB output gain
        headPacket.append(0) // mapping family 0

        // Build OpusTags with vendor + Vorbis comments (padded > 255 bytes to test lacing)
        var tagsPacket = Data("OpusTags".utf8)
        let vendor = Data("libopus 1.5".utf8)
        appendUInt32LE(&tagsPacket, UInt32(vendor.count))
        tagsPacket.append(vendor)
        let comments = [
            "TITLE=夜曲",
            "ARTIST=周杰伦",
            "ALBUM=十一月的萧邦",
            "DATE=2005",
            "TRACKNUMBER=01/12",
            "COMMENT=" + String(repeating: "A", count: 300)
        ]
        appendUInt32LE(&tagsPacket, UInt32(comments.count))
        for c in comments {
            let bytes = Data(c.utf8)
            appendUInt32LE(&tagsPacket, UInt32(bytes.count))
            tagsPacket.append(bytes)
        }

        // Audio packets (2 synthetic frames) + granule position = 312 + 48000 * 120 = 120.0s
        let audio1 = Data([0xFC, 0x01, 0x02, 0x03])
        let audio2 = Data([0xFC, 0x04, 0x05, 0x06, 0x07])
        let granule: UInt64 = 312 + 48_000 * 120

        let page0 = makeOggPage(headerType: 0x02, granule: 0, serial: 0x1234, sequence: 0, packets: [headPacket])
        let page1 = makeOggPage(headerType: 0x00, granule: 0, serial: 0x1234, sequence: 1, packets: [tagsPacket])
        let page2 = makeOggPage(headerType: 0x04, granule: granule, serial: 0x1234, sequence: 2, packets: [audio1, audio2])
        let fullStream = page0 + page1 + page2

        let parsed = try OggOpusDecoder.parse(data: fullStream)
        #expect(parsed.head.version == 1)
        #expect(parsed.head.channels == 2)
        #expect(parsed.head.preSkip == 312)
        #expect(parsed.head.inputSampleRate == 44_100)
        #expect(parsed.head.outputGainQ78 == -256)
        #expect(parsed.tags?.vendor == "libopus 1.5")
        #expect(parsed.tags?.title == "夜曲")
        #expect(parsed.tags?.artist == "周杰伦")
        #expect(parsed.tags?.album == "十一月的萧邦")
        #expect(parsed.tags?.year == "2005")
        #expect(parsed.tags?.trackNumber == 1)
        #expect(parsed.audioPackets.count == 2)
        #expect(parsed.audioPackets[0] == audio1)
        #expect(parsed.audioPackets[1] == audio2)
        #expect(abs((parsed.durationSeconds ?? 0) - 120.0) < 0.001)

        let meta = ExtendedFormatHeaderParser.parse(data: fullStream, fileExtension: "opus")
        #expect(meta?.formatName == "Opus")
        #expect(meta?.isNativeHardwareDecodable == true)
        #expect(meta?.title == "夜曲")
        #expect(meta?.sampleRate == 44_100)
    }

    @Test("Ogg Opus silence produces a closed and readable PCM file", arguments: [19_200, 19_000])
    func decodeOpusSilenceToCAF(granule: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var head = Data("OpusHead".utf8)
        head.append(contentsOf: [1, 1])
        appendUInt16LE(&head, 312)
        appendUInt32LE(&head, 48_000)
        head.append(contentsOf: [0, 0, 0])
        var tags = Data("OpusTags".utf8)
        tags.append(Data(repeating: 0, count: 8))
        let packets = Array(repeating: Data([0xF8, 0xFF, 0xFE]), count: 20) // 20 ms silence
        var stream = makeOggPage(headerType: 2, granule: 0, serial: 1, sequence: 0, packets: [head])
        stream.append(makeOggPage(headerType: 0, granule: 0, serial: 1, sequence: 1, packets: [tags]))
        stream.append(makeOggPage(headerType: 4, granule: UInt64(granule), serial: 1, sequence: 2, packets: packets))
        let url = root.appendingPathComponent("silence.opus")
        try stream.write(to: url)
        let dest = try await OggOpusDecoder.decodeToCachedCAF(sourceURL: url, cacheDirectory: root)
        let file = try AVAudioFile(forReading: dest)
        #expect(file.processingFormat.sampleRate == 48_000)
        #expect(file.length == granule - 312)
        let cached = try await OggOpusDecoder.decodeToCachedCAF(sourceURL: url, cacheDirectory: root)
        #expect(dest == cached)
    }

    // MARK: - 4. WavPack (.wv), Monkey's Audio (.ape) & APEv2 Parsing

    @Test("ExtendedFormatHeaderParser parses synthetic WavPack, Monkey's Audio, and APEv2 tags")
    func wavPackAndMonkeysAudioParsing() throws {
        // Synthetic WavPack: 24-bit (bytesPerSample=3 -> bits 0..1 = 2), stereo (bit 2 = 0), 96 kHz (index 13), 96_000 * 185 samples
        var wv = Data("wvpk".utf8)
        appendUInt32LE(&wv, 24) // blockSize
        appendUInt16LE(&wv, 0x0410) // version
        wv.append(contentsOf: [0, 0]) // trackNo, indexNo
        appendUInt32LE(&wv, 96_000 * 185) // totalSamples = 185s
        appendUInt32LE(&wv, 0) // blockIndex
        appendUInt32LE(&wv, 4096) // blockSamples
        let wvFlags: UInt32 = 2 | (13 << 23) // 24-bit, stereo, 96000 Hz
        appendUInt32LE(&wv, wvFlags)
        appendUInt32LE(&wv, 0) // crc
        wv.append(makeAPEv2Footer(fields: [
            ("Title", "晴天 (Hi-Res)"),
            ("Artist", "周杰伦"),
            ("Album", "叶惠美"),
            ("Year", "2003"),
            ("Track", "3/11")
        ]))

        let wvMeta = try #require(ExtendedFormatHeaderParser.parse(data: wv, fileExtension: "wv"))
        #expect(wvMeta.formatName == "WavPack")
        #expect(wvMeta.sampleRate == 96_000)
        #expect(wvMeta.bitDepth == 24)
        #expect(wvMeta.channels == 2)
        #expect(abs((wvMeta.durationSeconds ?? 0) - 185.0) < 0.001)
        #expect(wvMeta.title == "晴天 (Hi-Res)")
        #expect(wvMeta.artist == "周杰伦")
        #expect(wvMeta.album == "叶惠美")
        #expect(wvMeta.year == "2003")
        #expect(wvMeta.trackNumber == 3)
        #expect(wvMeta.isNativeHardwareDecodable == false)

        // Synthetic Monkey's Audio v3.99 (descriptor=52 bytes + header=24 bytes) + APEv2 + trailing 128-byte ID3v1
        var ape = Data("MAC ".utf8)
        appendUInt16LE(&ape, 3990) // version 3.99
        appendUInt16LE(&ape, 0) // padding
        appendUInt32LE(&ape, 52) // descriptorBytes
        appendUInt32LE(&ape, 24) // headerBytes
        ape.append(Data(repeating: 0, count: 36)) // rest of 52-byte descriptor

        // APE_HEADER (24 bytes)
        appendUInt16LE(&ape, 2000) // compression normal
        appendUInt16LE(&ape, 0) // formatFlags
        appendUInt32LE(&ape, 44_100) // blocksPerFrame (1 sec per frame)
        appendUInt32LE(&ape, 22_050) // finalFrameBlocks (0.5 sec)
        appendUInt32LE(&ape, 200) // totalFrames -> 199.5 sec
        appendUInt16LE(&ape, 16) // bitsPerSample
        appendUInt16LE(&ape, 2) // channels
        appendUInt32LE(&ape, 44_100) // sampleRate

        ape.append(makeAPEv2Footer(fields: [
            ("TITLE", "稻香"),
            ("ARTIST", "周杰伦"),
            ("ALBUM", "魔杰座"),
            ("DATE", "2008"),
            ("TRACK", "11")
        ]))
        var id3v1 = Data("TAG".utf8)
        id3v1.append(Data(repeating: 0, count: 125))
        ape.append(id3v1)

        let apeMeta = try #require(ExtendedFormatHeaderParser.parse(data: ape, fileExtension: "ape"))
        #expect(apeMeta.formatName == "Monkey's Audio")
        #expect(apeMeta.sampleRate == 44_100)
        #expect(apeMeta.bitDepth == 16)
        #expect(apeMeta.channels == 2)
        #expect(abs((apeMeta.durationSeconds ?? 0) - 199.5) < 0.001)
        #expect(apeMeta.title == "稻香")
        #expect(apeMeta.artist == "周杰伦")
        #expect(apeMeta.album == "魔杰座")
        #expect(apeMeta.year == "2008")
        #expect(apeMeta.trackNumber == 11)
        #expect(apeMeta.isNativeHardwareDecodable == false)

        // Verify LocalLibraryManager supports .opus/.ogg/.wv/.ape and emits actionable error on .wv playback
        #expect(LocalLibraryManager.supportedExtensions.contains("opus"))
        #expect(LocalLibraryManager.supportedExtensions.contains("ogg"))
        #expect(LocalLibraryManager.supportedExtensions.contains("wv"))
        #expect(LocalLibraryManager.supportedExtensions.contains("ape"))
    }

    @Test("LocalLibraryManager imports .wv with APEv2 fallback metadata and returns actionable error on direct local playback")
    @MainActor
    func localLibraryImportsWavPackAndExplainsPlaybackRequirement() async throws {
        let container = try ModelContainer(
            for: LocalTrackRecord.self, LocalFolderRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batcht-wv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var wv = Data("wvpk".utf8)
        appendUInt32LE(&wv, 24)
        appendUInt16LE(&wv, 0x0410)
        wv.append(contentsOf: [0, 0])
        appendUInt32LE(&wv, 44_100 * 60)
        appendUInt32LE(&wv, 0)
        appendUInt32LE(&wv, 4096)
        appendUInt32LE(&wv, 1 | (9 << 23)) // 16-bit, stereo, 44100 Hz
        appendUInt32LE(&wv, 0)
        wv.append(makeAPEv2Footer(fields: [("Title", "兰亭序"), ("Artist", "周杰伦"), ("Album", "魔杰座")]))

        let wvURL = root.appendingPathComponent("raw-name.wv")
        try wv.write(to: wvURL)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: root.appendingPathComponent("art")
        )
        let track = try await manager.importFile(url: wvURL)
        #expect(track.title == "兰亭序")
        #expect(track.artist == "周杰伦")
        #expect(track.album == "魔杰座")
        #expect(abs((track.duration ?? 0) - 60.0) < 0.01)

        await #expect(throws: ExtendedAudioFormatError.requiresServerOrDesktopTranscode(formatName: "WavPack (.wv)")) {
            _ = try await manager.resolveLocalMediaSource(for: track)
        }
    }

    // MARK: - 5. NetworkProxyRoutingStore

    @Test("NetworkProxyRoutingStore matches host/scope, rewrites mirror URLs, and builds HTTP/SOCKS5 proxy dictionaries")
    @MainActor
    func proxyRoutingRulesMatchingMirrorAndDictionaries() throws {
        let suiteName = "BatchT.ProxyRouting.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = NetworkProxyRoutingStore(userDefaults: defaults, storageKey: "proxy.test")

        store.addRule(NetworkRoutingRule(
            name: "GitHub Mirror",
            enabled: true,
            scope: .jsPlugins,
            hostPattern: "raw.githubusercontent.com",
            proxyKind: .mirrorDomain,
            mirrorBaseURL: "https://mirror.example.com/gh"
        ))
        store.addRule(NetworkRoutingRule(
            name: "Scrobble HTTP Proxy",
            enabled: true,
            scope: .scrobble,
            hostPattern: "",
            proxyKind: .http,
            proxyHost: "127.0.0.1",
            proxyPort: 7890,
            username: "u1",
            password: "p1"
        ))
        store.addRule(NetworkRoutingRule(
            name: "NAS SOCKS5",
            enabled: true,
            scope: .remoteNAS,
            hostPattern: "*.nas.home, 192.168.*",
            proxyKind: .socks5,
            proxyHost: "10.0.0.2",
            proxyPort: 1080,
            username: "socksuser",
            password: "sockspass"
        ))

        // Mirror rewrite preserves path, query, and fragment
        let ghURL = URL(string: "https://raw.githubusercontent.com/org/repo/main/plugin.js?v=2#top")!
        let ghDecision = store.resolve(for: ghURL)
        #expect(ghDecision.proxyKind == .mirrorDomain)
        #expect(ghDecision.effectiveURL.absoluteString == "https://mirror.example.com/gh/org/repo/main/plugin.js?v=2#top")
        #expect(ghDecision.makeConnectionProxyDictionary() == nil)

        // Scope-only match for Last.fm scrobble -> HTTP proxy dictionary + Basic auth header
        let lastfmURL = URL(string: "https://ws.audioscrobbler.com/2.0/?method=track.scrobble")!
        let lastfmDecision = store.resolve(for: lastfmURL)
        #expect(lastfmDecision.proxyKind == .http)
        #expect(lastfmDecision.proxyHost == "127.0.0.1")
        #expect(lastfmDecision.proxyPort == 7890)
        let httpDict = try #require(lastfmDecision.makeConnectionProxyDictionary())
        #expect((httpDict["HTTPEnable"] as? Int) == 1)
        #expect((httpDict["HTTPProxy"] as? String) == "127.0.0.1")
        #expect((httpDict["HTTPPort"] as? Int) == 7890)
        #expect((httpDict["HTTPSEnable"] as? Int) == 1)
        #expect(lastfmDecision.proxyAuthorizationHeaderValue() == "Basic dTE6cDE=")

        // Wildcard match for NAS -> SOCKS5 proxy dictionary
        let nasURL = URL(string: "http://music.nas.home:4533/rest/ping.view")!
        let nasDecision = store.resolve(for: nasURL)
        #expect(nasDecision.proxyKind == .socks5)
        let socksDict = try #require(nasDecision.makeConnectionProxyDictionary())
        #expect((socksDict["SOCKSEnable"] as? Int) == 1)
        #expect((socksDict["SOCKSProxy"] as? String) == "10.0.0.2")
        #expect((socksDict["SOCKSPort"] as? Int) == 1080)
        #expect((socksDict["SOCKSUser"] as? String) == "socksuser")
        #expect((socksDict["SOCKSPassword"] as? String) == "sockspass")

        // Unmatched host stays direct
        let directURL = URL(string: "https://example.org/test")!
        let directDecision = store.resolve(for: directURL)
        #expect(directDecision.isDirect == true)
        #expect(directDecision.effectiveURL == directURL)

        // Invalid mirror scheme rejected cleanly
        #expect(NetworkProxyRoutingStore.rewriteMirrorURL(original: ghURL, mirrorBaseURLString: "file:///etc/passwd") == nil)

        // Persistence verified
        let reloaded = NetworkProxyRoutingStore(userDefaults: defaults, storageKey: "proxy.test")
        #expect(reloaded.rules.count == 3)
        #expect(reloaded.resolve(for: ghURL).effectiveURL.host == "mirror.example.com")
    }
}
