import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import MusicCore

// MARK: - Helpers

private func hexString(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private final class MockOpenListHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let lock = NSLock()
    var requests: [HTTPBridgeRequest] = []
    let handler: @Sendable (HTTPBridgeRequest, Int) throws -> HTTPBridgeResponse

    init(handler: @escaping @Sendable (HTTPBridgeRequest, Int) throws -> HTTPBridgeResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        let count: Int = lock.withLock {
            requests.append(request)
            return requests.count
        }
        return try handler(request, count)
    }

    var recordedRequests: [HTTPBridgeRequest] {
        lock.withLock { requests }
    }
}

private func buildFileIdBothDirectoryInfoBuffer(
    entries: [(name: String, size: Int64, attributes: UInt32)]
) -> Data {
    var buffer = Data()
    for (idx, entry) in entries.enumerated() {
        let nameBytes = SMB2Binary.utf16LE(entry.name)
        let unalignedSize = 104 + nameBytes.count
        let alignedSize = (unalignedSize + 7) & ~7
        let isLast = idx == entries.count - 1
        let nextOffset: UInt32 = isLast ? 0 : UInt32(alignedSize)

        var record = Data(repeating: 0, count: isLast ? unalignedSize : alignedSize)
        func writeUInt32(_ val: UInt32, at offset: Int) {
            record[offset] = UInt8(val & 0xFF)
            record[offset + 1] = UInt8((val >> 8) & 0xFF)
            record[offset + 2] = UInt8((val >> 16) & 0xFF)
            record[offset + 3] = UInt8((val >> 24) & 0xFF)
        }
        func writeInt64(_ val: Int64, at offset: Int) {
            let u = UInt64(bitPattern: val)
            writeUInt32(UInt32(u & 0xFFFF_FFFF), at: offset)
            writeUInt32(UInt32(u >> 32), at: offset + 4)
        }

        writeUInt32(nextOffset, at: 0)
        writeInt64(entry.size, at: 40)
        writeUInt32(entry.attributes, at: 56)
        writeUInt32(UInt32(nameBytes.count), at: 60)
        record.replaceSubrange(104..<(104 + nameBytes.count), with: nameBytes)
        buffer.append(record)
    }
    return buffer
}

private func writeSyntheticSpeechAndSilenceWAV(to url: URL) throws {
    let sampleRate = 16_000.0
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
        throw NSError(domain: "TestAudio", code: 1)
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)

    func appendSegment(duration: TimeInterval, amplitude: Float) throws {
        let frames = AVAudioFrameCount(duration * sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let samples = buf.floatChannelData?[0] else { return }
        buf.frameLength = frames
        let freq: Float = 440.0
        for i in 0..<Int(frames) {
            if amplitude > 0 {
                samples[i] = amplitude * sinf(2.0 * .pi * freq * Float(i) / Float(sampleRate))
            } else {
                samples[i] = 0
            }
        }
        try file.write(from: buf)
    }

    // 0.0 - 1.0s: speech (-6 dB)
    try appendSegment(duration: 1.0, amplitude: 0.5)
    // 1.0 - 2.2s: long silence (1.2s > 0.6s threshold)
    try appendSegment(duration: 1.2, amplitude: 0.0)
    // 2.2 - 3.2s: speech
    try appendSegment(duration: 1.0, amplitude: 0.5)
    // 3.2 - 3.5s: short pause (0.3s < 0.6s threshold -> should NOT trigger)
    try appendSegment(duration: 0.3, amplitude: 0.0)
    // 3.5 - 4.5s: speech
    try appendSegment(duration: 1.0, amplitude: 0.5)
}

// MARK: - Tests

@Suite("BatchQ: SMB2 NAS, OpenList/AList & Audiobook/Podcast Pro")
struct BatchQ_NASOpenListAudiobookTests {

    // MARK: 1. Pure-Swift MD4, HMAC-MD5, NTLMv2, SMB2 Wire Header & Directory Parser

    @Test func md4MatchesRFC1320TestVectors() {
        #expect(hexString(SMB2Crypto.md4(Data("".utf8))) == "31d6cfe0d16ae931b73c59d7e0c089c0")
        #expect(hexString(SMB2Crypto.md4(Data("a".utf8))) == "bde52cb31de33e46245e05fbdbd6fb24")
        #expect(hexString(SMB2Crypto.md4(Data("abc".utf8))) == "a448017aaf21d8525fc10ae87aa6729d")
        #expect(hexString(SMB2Crypto.md4(Data("message digest".utf8))) == "d9130a8164549fe818874806e1c7014b")
        #expect(hexString(SMB2Crypto.md4(Data("abcdefghijklmnopqrstuvwxyz".utf8))) == "d79e1c308aa5bbcdeea8ed63df412da9")
    }

    @Test func hmacMD5MatchesRFC2202TestVectors() {
        // Test Case 1: key = 16x 0x0b, data = "Hi There"
        let key1 = Data(repeating: 0x0B, count: 16)
        let msg1 = Data("Hi There".utf8)
        #expect(hexString(SMB2Crypto.hmacMD5(key: key1, message: msg1)) == "9294727a3638bb1c13f48ef8158bfc9d")

        // Test Case 2: key = "Jefe", data = "what do ya want for nothing?"
        let key2 = Data("Jefe".utf8)
        let msg2 = Data("what do ya want for nothing?".utf8)
        #expect(hexString(SMB2Crypto.hmacMD5(key: key2, message: msg2)) == "750c783e6ab0b503eaa86e310a5db738")

        // Test Case 3: key = 16x 0xaa, data = 50x 0xdd
        let key3 = Data(repeating: 0xAA, count: 16)
        let msg3 = Data(repeating: 0xDD, count: 50)
        #expect(hexString(SMB2Crypto.hmacMD5(key: key3, message: msg3)) == "56be34521d144c88dbb8c733f0e8b3f6")
    }

    @Test func ntlmv2HashDerivationAndAuthenticateMessage() {
        // MS-NLMP Section 4.2.4 reference vector:
        // User = "User", Domain = "Domain", Password = "Password"
        let ntHash = SMB2Crypto.ntHash(password: "Password")
        #expect(hexString(ntHash) == "a4f49c406510bdcab6824ee7c30fd852")

        let responseKeyNT = SMB2Crypto.ntlmv2Hash(username: "User", domain: "Domain", password: "Password")
        #expect(hexString(responseKeyNT) == "0c868a403bfd7a93a3001ef22ef02e3f")

        let serverChallenge = Data([0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF])
        let clientChallenge = Data([0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA])
        let tempBlob = NTLMSSP.buildTempBlob(
            timestampFileTime: 0,
            clientChallenge: clientChallenge,
            targetInfo: Data()
        )
        let proof = SMB2Crypto.ntProofStr(
            responseKeyNT: responseKeyNT,
            serverChallenge: serverChallenge,
            tempBlob: tempBlob
        )
        #expect(proof.count == 16)

        // Build full Type 3 authenticate message and verify NTLMSSP signature & Type 3 marker
        let challenge = NTLMChallenge(
            serverChallenge: serverChallenge,
            flags: 0x0008_8205,
            targetName: "Domain",
            targetInfo: Data()
        )
        let authMsg = NTLMSSP.buildAuthenticateMessage(
            challenge: challenge,
            username: "User",
            password: "Password",
            domain: "Domain",
            clientChallenge: clientChallenge,
            timestampFileTime: 0
        )
        #expect(authMsg.prefix(8) == Data("NTLMSSP\0".utf8))
        #expect(SMB2Binary.readUInt32LE(authMsg, at: 8) == 3)
        // NTResponse must contain our derived NTProofStr
        #expect(authMsg.range(of: proof) != nil)

        // Anonymous fallback sets NTLMSSP_ANONYMOUS flag (0x00000800)
        let anonMsg = NTLMSSP.buildAuthenticateMessage(
            challenge: challenge,
            username: "",
            password: ""
        )
        let anonFlags = SMB2Binary.readUInt32LE(anonMsg, at: 60)
        #expect((anonFlags & 0x0000_0800) != 0)
    }

    @Test func smb2HeaderEncodeDecodeAndEncryptionTransformDetection() throws {
        let header = SMB2Header(
            creditCharge: 2,
            status: SMB2Status.success,
            command: SMB2Command.read.rawValue,
            credits: 64,
            flags: 0x0000_0001,
            nextCommand: 0,
            messageId: 42,
            processId: 0xFEFF,
            treeId: 0x0000_0005,
            sessionId: 0x1122_3344_5566_7788
        )
        let encoded = header.encode()
        #expect(encoded.count == 64)
        #expect(encoded.prefix(4) == SMB2Header.protocolSignature)

        let decoded = try SMB2Header.decode(encoded)
        #expect(decoded == header)

        // NetBIOS 4-byte framing
        let framed = SMB2Header.wrapNetBIOSFrame(encoded)
        #expect(framed.count == 68)
        #expect(framed[0] == 0x00)
        #expect(framed[1] == 0x00)
        #expect(framed[2] == 0x00)
        #expect(framed[3] == 64)

        // SMB3 Transform header (0xFD 'S' 'M' 'B') must raise encryptionRequired
        var encryptedPkt = SMB2Header.transformSignature
        encryptedPkt.append(Data(repeating: 0, count: 60))
        #expect(throws: SMB2Error.encryptionRequired) {
            _ = try SMB2Header.decode(encryptedPkt)
        }
    }

    @Test func smb2FileIdBothDirectoryInfoUTF16LEParserAndRangeParser() throws {
        let buffer = buildFileIdBothDirectoryInfoBuffer(entries: [
            (name: ".", size: 0, attributes: 0x10),
            (name: "..", size: 0, attributes: 0x10),
            (name: "无损专辑", size: 0, attributes: 0x10),
            (name: "01 七里香.flac", size: 48_123_456, attributes: 0x20),
            (name: "chapter_01.m4b", size: 120_000_000, attributes: 0x20)
        ])

        let parsed = SMB2DirectoryParser.parseFileIdBothDirectoryInfo(buffer)
        #expect(parsed.count == 3)
        #expect(parsed[0].name == "无损专辑")
        #expect(parsed[0].isDirectory == true)
        #expect(parsed[1].name == "01 七里香.flac")
        #expect(parsed[1].isDirectory == false)
        #expect(parsed[1].size == 48_123_456)
        #expect(parsed[2].name == "chapter_01.m4b")
        #expect(parsed[2].size == 120_000_000)

        // SMB2Endpoint parsing
        let ep = try SMB2Endpoint.parse(baseURL: URL(string: "smb://192.168.1.10:445/music/FLAC")!, basePath: "/")
        #expect(ep.host == "192.168.1.10")
        #expect(ep.port == 445)
        #expect(ep.share == "music")
        #expect(ep.baseSubpath == "FLAC")
        #expect(ep.treeConnectUNC == "\\\\192.168.1.10\\music")

        // HTTP Range header parsing
        #expect(HTTPByteRange.parse("bytes=0-1023", totalLength: 10_000) == HTTPByteRange(start: 0, end: 1023))
        #expect(HTTPByteRange.parse("bytes=500-", totalLength: 1000) == HTTPByteRange(start: 500, end: 999))
        #expect(HTTPByteRange.parse("bytes=-200", totalLength: 1000) == HTTPByteRange(start: 800, end: 999))
        #expect(HTTPByteRange.parse("bytes=2000-3000", totalLength: 1000) == nil)
    }

    // MARK: 2. OpenList / AList Native Provider (Login, List, Get, Search & 401 Token Refresh)

    @Test func openListProviderLoginListGetSearchAndTokenRefreshOn401() async throws {
        final class State: @unchecked Sendable {
            private let lock = NSLock()
            var loginCount = 0
            var expiredOnce = false
            func nextLoginToken() -> String {
                lock.withLock {
                    loginCount += 1
                    return "jwt-token-\(loginCount)"
                }
            }
            func shouldExpireOnce() -> Bool {
                lock.withLock {
                    if !expiredOnce {
                        expiredOnce = true
                        return true
                    }
                    return false
                }
            }
        }
        let state = State()

        let mockHTTP = MockOpenListHTTPClient { req, _ in
            let path = req.url.path
            if path == "/api/public/settings" {
                return HTTPBridgeResponse(statusCode: 200, body: #"{"code":200,"message":"success","data":{"version":"v3.40.0"}}"#)
            }
            if path == "/api/auth/login" {
                let token = state.nextLoginToken()
                return HTTPBridgeResponse(statusCode: 200, body: #"{"code":200,"message":"success","data":{"token":"\#(token)"}}"#)
            }
            if path == "/api/fs/list" {
                #expect(req.headers["Authorization"]?.hasPrefix("jwt-token-") == true)
                return HTTPBridgeResponse(statusCode: 200, body: """
                {
                  "code": 200,
                  "message": "success",
                  "data": {
                    "total": 3,
                    "content": [
                      {"name": "阿里云盘", "is_dir": true, "size": 0},
                      {"name": "晴天.flac", "is_dir": false, "size": 32450112, "sign": "sig-abc", "thumb": "https://img.example.com/cover.jpg"},
                      {"name": "README.txt", "is_dir": false, "size": 120}
                    ]
                  }
                }
                """)
            }
            if path == "/api/fs/get" {
                // Force a 401 on the first /api/fs/get to verify transparent token refresh & retry
                if state.shouldExpireOnce() {
                    return HTTPBridgeResponse(statusCode: 401, body: #"{"code":401,"message":"token is expired"}"#)
                }
                #expect(req.headers["Authorization"] == "jwt-token-2")
                return HTTPBridgeResponse(statusCode: 200, body: """
                {
                  "code": 200,
                  "message": "success",
                  "data": {
                    "name": "晴天.flac",
                    "size": 32450112,
                    "raw_url": "https://cdn.aliyundrive.example.com/stream/qingtian.flac?expires=999",
                    "sign": "sig-abc",
                    "header": {
                      "Referer": "https://www.aliyundrive.com/"
                    }
                  }
                }
                """)
            }
            if path == "/api/fs/search" {
                return HTTPBridgeResponse(statusCode: 200, body: """
                {
                  "code": 200,
                  "message": "success",
                  "data": {
                    "total": 1,
                    "content": [
                      {"parent": "/阿里云盘/周杰伦", "name": "稻香.flac", "is_dir": false, "size": 28000000}
                    ]
                  }
                }
                """)
            }
            return HTTPBridgeResponse(statusCode: 404, body: "{}")
        }

        let secrets = InMemorySecretStore()
        try secrets.set("alist-pass", forKey: "remote.ol-1.password")
        let config = RemoteSourceConfig(
            id: "ol-1",
            name: "我的 OpenList",
            kind: .openlist,
            baseURL: URL(string: "https://alist.example.com")!,
            basePath: "/",
            username: "admin"
        )
        let provider = OpenListProvider(config: config, secretStore: secrets, httpClient: mockHTTP)

        // 1. testConnection
        try await provider.testConnection()

        // 2. browse filters out README.txt, keeps folder + FLAC
        let items = try await provider.browse(path: nil)
        #expect(items.count == 2)
        guard case .directory(_, let dirName, let dirPath) = items[0] else {
            Issue.record("Expected first browse item to be directory")
            return
        }
        #expect(dirName == "阿里云盘")
        #expect(dirPath == "/阿里云盘")

        guard case .track(let track) = items[1] else {
            Issue.record("Expected second browse item to be audio track")
            return
        }
        #expect(track.title == "晴天")
        #expect(track.rawPayload?["openlistPath"]?.stringValue == "/晴天.flac")

        // 3. resolveMedia triggers 401 -> refreshes token -> retries with jwt-token-2
        let resolved = try await provider.resolveMedia(track: track, quality: .flac)
        #expect(resolved.url.absoluteString == "https://cdn.aliyundrive.example.com/stream/qingtian.flac?expires=999")
        #expect(resolved.headers["Referer"] == "https://www.aliyundrive.com/")
        #expect(resolved.quality == .flac)
        #expect(resolved.contentLength == 32_450_112)

        // Verify login happened twice (initial + 401 refresh)
        let loginCalls = mockHTTP.recordedRequests.filter { $0.url.path == "/api/auth/login" }
        #expect(loginCalls.count == 2)

        // 4. search hits /api/fs/search
        let searchPage = try await provider.search(query: "稻香", page: 1, type: .music)
        #expect(searchPage.tracks.count == 1)
        #expect(searchPage.tracks[0].title == "稻香")
        #expect(searchPage.tracks[0].id == "/阿里云盘/周杰伦/稻香.flac")
        #expect(searchPage.isEnd == true)
    }

    // MARK: 3. RemoteLibraryManager with .smb and .openlist

    @Test @MainActor func remoteLibraryManagerSupportsSMBAndOpenListSchemes() throws {
        let container = try ModelContainer(
            for: RemoteSourceRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let secrets = InMemorySecretStore()
        let manager = RemoteLibraryManager(
            modelContext: container.mainContext,
            secretStore: secrets
        )

        let smbRecord = try manager.addSource(
            name: "客厅 NAS",
            kind: .smb,
            baseURL: URL(string: "smb://192.168.1.10/music")!,
            basePath: "/",
            username: "nasuser",
            password: "nas-password"
        )
        #expect(smbRecord.kind == .smb)
        #expect(manager.smbProvider(forSourceId: smbRecord.sourceId) != nil)
        #expect(manager.smbSources.count == 1)
        #expect(try secrets.get(forKey: "remote.\(smbRecord.sourceId).password") == "nas-password")

        let olRecord = try manager.addSource(
            name: "OpenList 云盘",
            kind: .openlist,
            baseURL: URL(string: "https://alist.example.com")!,
            basePath: "/阿里云盘",
            username: "admin",
            password: "ol-password"
        )
        #expect(olRecord.kind == .openlist)
        #expect(manager.openListProvider(forSourceId: olRecord.sourceId) != nil)
        #expect(manager.openListSources.count == 1)

        // Reject http:// for .smb and smb:// for .openlist
        #expect(throws: WebDAVError.invalidURL) {
            _ = try manager.addSource(
                name: "Bad SMB",
                kind: .smb,
                baseURL: URL(string: "http://192.168.1.10/music")!
            )
        }
        #expect(throws: WebDAVError.invalidURL) {
            _ = try manager.addSource(
                name: "Bad OpenList",
                kind: .openlist,
                baseURL: URL(string: "smb://alist.example.com/music")!
            )
        }
    }

    // MARK: 4. Audiobook & Podcast Pro (ChapterExtractor, ShowPlaybackProfileStore, SmartSpeedAnalyzer)

    @Test func chapterExtractorParsesShowNoteTimestamps() {
        let notes = """
        本期节目时间轴：
        00:00 Intro 开场白
        [05:30] - 核心架构拆解
        - (24:15) 听众问答
        1:02:15 Outro 总结与致谢
        """

        let chapters = ChapterExtractor.parseChapters(fromDescription: notes, totalDuration: 4200)
        #expect(chapters.count == 4)
        #expect(chapters[0].title == "Intro 开场白")
        #expect(chapters[0].startSeconds == 0)
        #expect(chapters[0].endSeconds == 330)

        #expect(chapters[1].title == "核心架构拆解")
        #expect(chapters[1].startSeconds == 330)
        #expect(chapters[1].endSeconds == 1455)

        #expect(chapters[2].title == "听众问答")
        #expect(chapters[2].startSeconds == 1455)
        #expect(chapters[2].endSeconds == 3735)

        #expect(chapters[3].title == "Outro 总结与致谢")
        #expect(chapters[3].startSeconds == 3735)
        #expect(chapters[3].endSeconds == 4200)

        #expect(ChapterExtractor.currentChapterIndex(at: 10, in: chapters) == 0)
        #expect(ChapterExtractor.currentChapterIndex(at: 335, in: chapters) == 1)
        #expect(ChapterExtractor.currentChapterIndex(at: 3800, in: chapters) == 3)
    }

    @Test @MainActor func showPlaybackProfileStorePersistsPerShowSettings() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("show-profile-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = ShowPlaybackProfileStore(directory: tempDir)
        let key = "podcast::tech-talk"
        store1.update(showKey: key) { p in
            p.playbackRate = 2.25
            p.smartSpeedEnabled = true
            p.vocalBoostEnabled = true
            p.skipIntroSeconds = 45
            p.skipOutroSeconds = 30
            p.lastTrackId = "ep-108"
            p.lastPositionSeconds = 1234.5
            p.lastChapterIndex = 3
        }

        // Reload from disk in a fresh store instance
        let store2 = ShowPlaybackProfileStore(directory: tempDir)
        let loaded = try #require(store2.existingProfile(for: key))
        #expect(loaded.playbackRate == 2.25)
        #expect(loaded.smartSpeedEnabled == true)
        #expect(loaded.vocalBoostEnabled == true)
        #expect(loaded.skipIntroSeconds == 45)
        #expect(loaded.skipOutroSeconds == 30)
        #expect(loaded.lastTrackId == "ep-108")
        #expect(loaded.lastPositionSeconds == 1234.5)
        #expect(loaded.lastChapterIndex == 3)

        // Verify clamping bounds (0.75...3.0)
        let clampedHigh = ShowPlaybackProfile(showKey: "k", playbackRate: 5.0)
        let clampedLow = ShowPlaybackProfile(showKey: "k", playbackRate: 0.2)
        #expect(clampedHigh.playbackRate == 3.0)
        #expect(clampedLow.playbackRate == 0.75)
    }

    @Test func smartSpeedAnalyzerDetectsSilenceSpansOnSyntheticAudio() throws {
        let wavURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("smart-speed-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }

        try writeSyntheticSpeechAndSilenceWAV(to: wavURL)

        let analysis = try SmartSpeedAnalyzer.analyze(
            fileURL: wavURL,
            thresholdDB: -38.0,
            minSilenceDuration: 0.6
        )

        #expect(abs(analysis.totalDurationSeconds - 4.5) < 0.05)
        // Only the 1.2s pause (1.0s..2.2s) should be detected; the 0.3s pause (3.2s..3.5s) must be ignored
        #expect(analysis.silenceSpans.count == 1)
        let span = try #require(analysis.silenceSpans.first)
        #expect(abs(span.startSeconds - 1.0) < 0.06)
        #expect(abs(span.endSeconds - 2.2) < 0.06)
        #expect(analysis.estimatedTimeSavedSeconds > 0.4)

        // Speed multiplier: 1.0x during speech, 1.65x..2.2x during silence
        #expect(analysis.speedMultiplier(at: 0.5) == 1.0)
        let silenceMult = analysis.speedMultiplier(at: 1.5)
        #expect(silenceMult >= 1.65 && silenceMult <= 2.2)
        #expect(analysis.speedMultiplier(at: 2.7) == 1.0)
    }
}
