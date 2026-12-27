import AudioToolbox
import CryptoKit
import Foundation

// MARK: - Extended Audio Format Types

public enum ExtendedAudioFormatError: Error, LocalizedError, Equatable, Sendable {
    case invalidOggStream(String)
    case missingOpusHeader
    case audioToolboxError(OSStatus, String)
    case requiresServerOrDesktopTranscode(formatName: String)

    public var errorDescription: String? {
        switch self {
        case .invalidOggStream(let detail):
            return "Ogg/Opus 音频流解析失败：\(detail)"
        case .missingOpusHeader:
            return "未检测到有效的 OpusHead 头信息（该 Ogg 文件可能不是 Opus 编码）"
        case .audioToolboxError(let status, let detail):
            return "系统 Opus 解码失败（\(status)）：\(detail)"
        case .requiresServerOrDesktopTranscode(let formatName):
            return "\(formatName) 已成功导入元数据与时长，但 iOS 系统解码器不原生支持直接播放。请通过 Navidrome/Jellyfin 服务端转码播放，或在桌面端转换为 FLAC/ALAC 后导入。"
        }
    }
}

public struct ExtendedAudioFormatMetadata: Equatable, Sendable {
    public let formatName: String
    public let sampleRate: Int?
    public let channels: Int?
    public let bitDepth: Int?
    public let durationSeconds: Double?
    public let title: String?
    public let artist: String?
    public let album: String?
    public let year: String?
    public let trackNumber: Int?
    public let isNativeHardwareDecodable: Bool

    public init(
        formatName: String,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        bitDepth: Int? = nil,
        durationSeconds: Double? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        isNativeHardwareDecodable: Bool
    ) {
        self.formatName = formatName
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitDepth = bitDepth
        self.durationSeconds = durationSeconds
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.isNativeHardwareDecodable = isNativeHardwareDecodable
    }
}

// MARK: - Ogg-Opus Models & Demuxer + AudioToolbox Decoder

public struct OpusHead: Equatable, Sendable {
    public let version: UInt8
    public let channels: Int
    public let preSkip: Int
    public let inputSampleRate: Int
    public let outputGainQ78: Int16
    public let channelMappingFamily: UInt8

    public init(
        version: UInt8,
        channels: Int,
        preSkip: Int,
        inputSampleRate: Int,
        outputGainQ78: Int16,
        channelMappingFamily: UInt8
    ) {
        self.version = version
        self.channels = channels
        self.preSkip = preSkip
        self.inputSampleRate = inputSampleRate
        self.outputGainQ78 = outputGainQ78
        self.channelMappingFamily = channelMappingFamily
    }

    public var outputGainLinear: Double {
        guard outputGainQ78 != 0 else { return 1.0 }
        return pow(10.0, Double(outputGainQ78) / (256.0 * 20.0))
    }
}

public struct OpusTags: Equatable, Sendable {
    public let vendor: String
    public let comments: [String: String]

    public init(vendor: String, comments: [String: String]) {
        self.vendor = vendor
        self.comments = comments
    }

    public var title: String? { nonEmpty(comments["TITLE"]) }
    public var artist: String? { nonEmpty(comments["ARTIST"]) ?? nonEmpty(comments["ALBUMARTIST"]) }
    public var album: String? { nonEmpty(comments["ALBUM"]) }
    public var year: String? { nonEmpty(comments["DATE"]) ?? nonEmpty(comments["YEAR"]) }
    public var trackNumber: Int? {
        guard let raw = nonEmpty(comments["TRACKNUMBER"]) else { return nil }
        let firstPart = raw.split(separator: "/").first.map(String.init) ?? raw
        return Int(firstPart.trimmingCharacters(in: .whitespaces))
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
        return v
    }
}

public struct OggOpusParsedStream: Sendable {
    public let head: OpusHead
    public let tags: OpusTags?
    public let audioPackets: [Data]
    public let lastGranulePosition: UInt64
    public let durationSeconds: Double?

    public init(
        head: OpusHead,
        tags: OpusTags?,
        audioPackets: [Data],
        lastGranulePosition: UInt64,
        durationSeconds: Double?
    ) {
        self.head = head
        self.tags = tags
        self.audioPackets = audioPackets
        self.lastGranulePosition = lastGranulePosition
        self.durationSeconds = durationSeconds
    }
}

/// Temporary and final files share a directory. Publish the closed file in one atomic rename.
func publishDecodedAudio(_ temporary: URL, to destination: URL) throws {
    try Task.checkCancellation()
    if rename(temporary.path, destination.path) != 0 {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

public enum OggOpusDecoder {
    private static let oggMagic = Data("OggS".utf8)
    private static let opusHeadMagic = Data("OpusHead".utf8)
    private static let opusTagsMagic = Data("OpusTags".utf8)
    private static let opusDecodeSampleRate: Double = 48_000.0

    public static func isOggOpusFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let headerChunk = try? handle.read(upToCount: 4096), headerChunk.count >= 47 else {
            return false
        }
        guard headerChunk.starts(with: oggMagic) else { return false }
        return headerChunk.range(of: opusHeadMagic) != nil
    }

    /// Parses OggS pages, reassembles packets across page boundaries, and extracts OpusHead, OpusTags, and audio packets.
    public static func parse(data: Data) throws -> OggOpusParsedStream {
        guard data.count >= 27 else {
            throw ExtendedAudioFormatError.invalidOggStream("文件长度不足")
        }

        var offset = 0
        var packets: [Data] = []
        var currentPacket = Data()
        var hasPendingPacket = false
        var primarySerial: UInt32?
        var lastValidGranule: UInt64 = 0

        while offset + 27 <= data.count {
            try Task.checkCancellation()
            guard data[offset] == 0x4F,     // 'O'
                  data[offset + 1] == 0x67, // 'g'
                  data[offset + 2] == 0x67, // 'g'
                  data[offset + 3] == 0x53  // 'S'
            else {
                // Resync to next OggS page if possible; otherwise stop cleanly if we already collected packets.
                if let nextRange = data.range(of: oggMagic, in: (offset + 1)..<data.count) {
                    offset = nextRange.lowerBound
                    continue
                }
                break
            }

            let version = data[offset + 4]
            guard version == 0 else {
                throw ExtendedAudioFormatError.invalidOggStream("不支持的 Ogg 版本 \(version)")
            }

            let headerType = data[offset + 5]
            let isContinuation = (headerType & 0x01) != 0
            let granule = readUInt64LE(data, at: offset + 6)
            let serial = readUInt32LE(data, at: offset + 14)
            let segmentCount = Int(data[offset + 26])

            let segTableStart = offset + 27
            let payloadStart = segTableStart + segmentCount
            guard payloadStart <= data.count else {
                throw ExtendedAudioFormatError.invalidOggStream("Ogg 分段表越界")
            }

            var pagePayloadLength = 0
            for i in 0..<segmentCount {
                pagePayloadLength += Int(data[segTableStart + i])
            }
            let pageEnd = payloadStart + pagePayloadLength
            guard pageEnd <= data.count else {
                throw ExtendedAudioFormatError.invalidOggStream("Ogg 页面数据截断")
            }

            // Follow the first logical bitstream (RFC 7845 single Opus stream)
            if primarySerial == nil {
                primarySerial = serial
            }
            if serial == primarySerial {
                if !isContinuation && hasPendingPacket {
                    // Previous page ended mid-packet unexpectedly; flush cleanly.
                    if !currentPacket.isEmpty {
                        packets.append(currentPacket)
                    }
                    currentPacket.removeAll(keepingCapacity: true)
                    hasPendingPacket = false
                }

                var cursor = payloadStart
                for i in 0..<segmentCount {
                    let segLen = Int(data[segTableStart + i])
                    if segLen > 0 {
                        currentPacket.append(data[cursor..<(cursor + segLen)])
                        cursor += segLen
                    }
                    if segLen < 255 {
                        packets.append(currentPacket)
                        currentPacket = Data()
                        hasPendingPacket = false
                    } else {
                        hasPendingPacket = true
                    }
                }

                if granule != UInt64.max && granule > lastValidGranule {
                    lastValidGranule = granule
                }
            }

            offset = pageEnd
        }

        if hasPendingPacket && !currentPacket.isEmpty {
            packets.append(currentPacket)
        }

        guard let firstPacket = packets.first,
              let head = parseOpusHead(firstPacket) else {
            throw ExtendedAudioFormatError.missingOpusHeader
        }

        var tags: OpusTags?
        var audioStartIndex = 1
        if packets.count > 1, let parsedTags = parseOpusTags(packets[1]) {
            tags = parsedTags
            audioStartIndex = 2
        }

        let audioPackets = audioStartIndex < packets.count ? Array(packets[audioStartIndex...]) : []
        let durationSeconds: Double?
        if lastValidGranule > UInt64(head.preSkip) {
            durationSeconds = Double(lastValidGranule - UInt64(head.preSkip)) / opusDecodeSampleRate
        } else {
            durationSeconds = nil
        }

        return OggOpusParsedStream(
            head: head,
            tags: tags,
            audioPackets: audioPackets,
            lastGranulePosition: lastValidGranule,
            durationSeconds: durationSeconds
        )
    }

    public static func parseOpusHead(_ packet: Data) -> OpusHead? {
        guard packet.count >= 19, packet.starts(with: opusHeadMagic) else {
            return nil
        }
        let version = packet[8]
        guard (version & 0xF0) == 0 else { return nil }
        let channels = Int(packet[9])
        guard channels >= 1 else { return nil }
        let preSkip = Int(readUInt16LE(packet, at: 10))
        let inputSampleRate = Int(readUInt32LE(packet, at: 12))
        let outputGain = Int16(bitPattern: readUInt16LE(packet, at: 16))
        let mappingFamily = packet[18]
        return OpusHead(
            version: version,
            channels: channels,
            preSkip: preSkip,
            inputSampleRate: inputSampleRate,
            outputGainQ78: outputGain,
            channelMappingFamily: mappingFamily
        )
    }

    public static func parseOpusTags(_ packet: Data) -> OpusTags? {
        guard packet.count >= 16, packet.starts(with: opusTagsMagic) else {
            return nil
        }
        let vendorLen = Int(readUInt32LE(packet, at: 8))
        let vendorStart = 12
        let vendorEnd = vendorStart + vendorLen
        guard vendorLen >= 0, vendorEnd + 4 <= packet.count else {
            return nil
        }
        let vendor = String(data: packet[vendorStart..<vendorEnd], encoding: .utf8) ?? ""
        let commentCount = Int(readUInt32LE(packet, at: vendorEnd))
        guard commentCount >= 0, commentCount <= 10_000 else {
            return OpusTags(vendor: vendor, comments: [:])
        }

        var cursor = vendorEnd + 4
        var comments: [String: String] = [:]
        for _ in 0..<commentCount {
            guard cursor + 4 <= packet.count else { break }
            let len = Int(readUInt32LE(packet, at: cursor))
            cursor += 4
            guard len >= 0, cursor + len <= packet.count else { break }
            if let entry = String(data: packet[cursor..<(cursor + len)], encoding: .utf8),
               let eqIndex = entry.firstIndex(of: "=") {
                let key = String(entry[..<eqIndex]).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let value = String(entry[entry.index(after: eqIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty && !value.isEmpty {
                    if let existing = comments[key] {
                        comments[key] = "\(existing) / \(value)"
                    } else {
                        comments[key] = value
                    }
                }
            }
            cursor += len
        }
        return OpusTags(vendor: vendor, comments: comments)
    }

    public static func parseMetadata(from url: URL) -> ExtendedAudioFormatMetadata? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return parseMetadata(from: data)
    }

    public static func parseMetadata(from data: Data) -> ExtendedAudioFormatMetadata? {
        guard let stream = try? parse(data: data) else { return nil }
        let sampleRate = stream.head.inputSampleRate > 0 ? stream.head.inputSampleRate : 48_000
        return ExtendedAudioFormatMetadata(
            formatName: "Opus",
            sampleRate: sampleRate,
            channels: stream.head.channels,
            bitDepth: nil,
            durationSeconds: stream.durationSeconds,
            title: stream.tags?.title,
            artist: stream.tags?.artist,
            album: stream.tags?.album,
            year: stream.tags?.year,
            trackNumber: stream.tags?.trackNumber,
            isNativeHardwareDecodable: true
        )
    }

    /// Decodes an Ogg/Opus file using Apple's built-in AudioToolbox (`kAudioFormatOpus`) to a cached 48 kHz 16-bit PCM `.caf` file.
    @concurrent
    public static func decodeToCachedCAF(sourceURL: URL, cacheDirectory: URL? = nil) async throws -> URL {
        try Task.checkCancellation()
        let baseCacheDir: URL
        if let cacheDirectory {
            baseCacheDir = cacheDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseCacheDir = caches.appendingPathComponent("OggOpusDecodedCAF", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: baseCacheDir, withIntermediateDirectories: true)

        let cacheKey = makeCacheKey(for: sourceURL)
        let destinationURL = baseCacheDir.appendingPathComponent("\(cacheKey).caf")
        if FileManager.default.fileExists(atPath: destinationURL.path),
           let size = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           size > 4096 {
            return destinationURL
        }

        let sourceData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
        let stream = try parse(data: sourceData)
        guard !stream.audioPackets.isEmpty else {
            throw ExtendedAudioFormatError.invalidOggStream("音频流中不包含任何 Opus 数据包")
        }

        let channels = UInt32(max(1, min(stream.head.channels, 2)))
        var inputASBD = AudioStreamBasicDescription(
            mSampleRate: opusDecodeSampleRate,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 960,
            mBytesPerFrame: 0,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 0,
            mReserved: 0
        )

        let bytesPerFrame = channels * UInt32(MemoryLayout<Int16>.size)
        var outputASBD = AudioStreamBasicDescription(
            mSampleRate: opusDecodeSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 16,
            mReserved: 0
        )

        var converterRef: AudioConverterRef?
        let createStatus = AudioConverterNew(&inputASBD, &outputASBD, &converterRef)
        guard createStatus == noErr, let converter = converterRef else {
            throw ExtendedAudioFormatError.audioToolboxError(createStatus, "无法初始化 AudioConverter (kAudioFormatOpus)")
        }
        defer { AudioConverterDispose(converter) }

        let tempURL = baseCacheDir.appendingPathComponent("\(cacheKey)-\(UUID().uuidString).tmp.caf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var extFileRef: ExtAudioFileRef?
        let fileStatus = ExtAudioFileCreateWithURL(
            tempURL as CFURL,
            kAudioFileCAFType,
            &outputASBD,
            nil,
            AudioFileFlags.eraseFile.rawValue,
            &extFileRef
        )
        guard fileStatus == noErr, let extFile = extFileRef else {
            throw ExtendedAudioFormatError.audioToolboxError(fileStatus, "无法创建缓存 CAF 文件")
        }
        defer { if let extFileRef { ExtAudioFileDispose(extFileRef) } }

        let context = OpusPacketFeedContext(packets: stream.audioPackets)
        let framesPerChunk: UInt32 = 5760 // Up to 120ms max Opus packet duration at 48 kHz
        let pcmBufferByteCount = Int(framesPerChunk * bytesPerFrame)
        let pcmRawBuffer = UnsafeMutableRawPointer.allocate(byteCount: pcmBufferByteCount, alignment: 4)
        defer { pcmRawBuffer.deallocate() }

        // At 48 kHz AudioToolbox already trims the 2.5 ms Opus decoder delay.
        // Drop only the remaining Ogg pre-skip and respect the final page's end trim.
        var remainingPreSkip = max(0, stream.head.preSkip - 120)
        let originalSkip = UInt64(stream.head.preSkip)
        var remainingFrames = stream.lastGranulePosition > originalSkip
            ? Int(clamping: stream.lastGranulePosition - originalSkip) : Int.max
        var writtenFrames = 0
        let gainScale = stream.head.outputGainLinear
        let shouldApplyGain = abs(gainScale - 1.0) > 0.0005

        while remainingFrames > 0 {
            try Task.checkCancellation()
            let previousPacket = context.nextIndex
            var ioOutputDataPacketSize = framesPerChunk
            var outputBufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: channels,
                    mDataByteSize: UInt32(pcmBufferByteCount),
                    mData: pcmRawBuffer
                )
            )

            let convertStatus = AudioConverterFillComplexBuffer(
                converter,
                opusAudioConverterInputCallback,
                Unmanaged.passUnretained(context).toOpaque(),
                &ioOutputDataPacketSize,
                &outputBufferList,
                nil
            )

            guard convertStatus == noErr else {
                throw ExtendedAudioFormatError.audioToolboxError(convertStatus, "Opus 音频帧解码失败")
            }
            let producedFrames = Int(ioOutputDataPacketSize)
            if producedFrames == 0 {
                if context.isExhausted { break }
                guard context.nextIndex > previousPacket else {
                    throw ExtendedAudioFormatError.invalidOggStream("Opus 解码器未能继续读取数据包")
                }
                continue
            }

            var frameStartOffset = 0
            if remainingPreSkip > 0 {
                let toDrop = min(remainingPreSkip, producedFrames)
                remainingPreSkip -= toDrop
                frameStartOffset = toDrop
            }

            let framesToWrite = min(remainingFrames, producedFrames - frameStartOffset)
            guard framesToWrite > 0 else { continue }

            let byteOffset = frameStartOffset * Int(bytesPerFrame)
            let writePtr = pcmRawBuffer.advanced(by: byteOffset)

            if shouldApplyGain {
                let sampleCount = framesToWrite * Int(channels)
                let samples = writePtr.assumingMemoryBound(to: Int16.self)
                for idx in 0..<sampleCount {
                    let scaled = Double(samples[idx]) * gainScale
                    let clamped = max(Double(Int16.min), min(Double(Int16.max), scaled))
                    samples[idx] = Int16(clamped)
                }
            }

            var writeBufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: channels,
                    mDataByteSize: UInt32(framesToWrite) * bytesPerFrame,
                    mData: writePtr
                )
            )

            let writeStatus = ExtAudioFileWrite(extFile, UInt32(framesToWrite), &writeBufferList)
            guard writeStatus == noErr else {
                throw ExtendedAudioFormatError.audioToolboxError(writeStatus, "写入解码 PCM 失败")
            }
            remainingFrames -= framesToWrite
            writtenFrames += framesToWrite
        }

        let closeStatus = ExtAudioFileDispose(extFile)
        extFileRef = nil
        guard closeStatus == noErr else {
            throw ExtendedAudioFormatError.audioToolboxError(closeStatus, "无法完成缓存 CAF 文件写入")
        }
        guard writtenFrames > 0 else {
            throw ExtendedAudioFormatError.invalidOggStream("Opus 音频流没有可播放的帧")
        }
        try publishDecodedAudio(tempURL, to: destinationURL)
        return destinationURL
    }

    private static func makeCacheKey(for url: URL) -> String {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = vals?.fileSize ?? 0
        let mtime = Int64((vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let input = "opus-caf-v2|\(url.standardizedFileURL.path)|\(size)|\(mtime)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

private final class OpusPacketFeedContext {
    let packets: [Data]
    var nextIndex: Int = 0
    // AudioToolbox consumes both pointers after the input callback returns.
    let scratchBytes: UnsafeMutablePointer<UInt8>
    let packetDesc = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)

    var isExhausted: Bool { nextIndex >= packets.count }

    init(packets: [Data]) {
        self.packets = packets
        scratchBytes = .allocate(capacity: max(1, packets.lazy.map(\.count).max() ?? 0))
        packetDesc.initialize(to: AudioStreamPacketDescription())
    }

    deinit {
        packetDesc.deinitialize(count: 1)
        packetDesc.deallocate()
        scratchBytes.deallocate()
    }
}

private let opusAudioConverterInputCallback: AudioConverterComplexInputDataProc = {
    _, ioNumberDataPackets, ioData, outDataPacketDescription, inUserData in
    guard let inUserData else { return kAudio_ParamError }
    let context = Unmanaged<OpusPacketFeedContext>.fromOpaque(inUserData).takeUnretainedValue()
    guard !context.isExhausted else {
        ioNumberDataPackets.pointee = 0
        ioData.pointee.mBuffers.mDataByteSize = 0
        return noErr // End of file. Let AudioToolbox drain the remaining decoded PCM.
    }
    let packet = context.packets[context.nextIndex]
    context.nextIndex += 1
    packet.copyBytes(to: context.scratchBytes, count: packet.count)
    let byteCount = UInt32(packet.count)
    ioNumberDataPackets.pointee = 1
    ioData.pointee.mNumberBuffers = 1
    ioData.pointee.mBuffers.mNumberChannels = 0
    ioData.pointee.mBuffers.mDataByteSize = byteCount
    ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(context.scratchBytes)
    if let outDataPacketDescription {
        context.packetDesc.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: byteCount
        )
        outDataPacketDescription.pointee = context.packetDesc
    }
    return noErr
}

// MARK: - APEv2 Tag Reader

public struct APEv2Tags: Equatable, Sendable {
    public let title: String?
    public let artist: String?
    public let album: String?
    public let year: String?
    public let trackNumber: Int?
    public let rawFields: [String: String]

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        rawFields: [String: String] = [:]
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.rawFields = rawFields
    }
}

public enum APEv2TagReader {
    private static let preamble = Data("APETAGEX".utf8)
    private static let id3v1Preamble = Data("TAG".utf8)

    public static func parse(url: URL) -> APEv2Tags? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize >= 32 else { return nil }

        // Check footer (at EOF or right before 128-byte ID3v1 tag)
        let tailReadLength = min(fileSize, 65_536)
        try? handle.seek(toOffset: fileSize - tailReadLength)
        if let tailData = try? handle.readToEnd(), let tags = parse(data: tailData) {
            return tags
        }

        // Fallback: check APEv2 header at beginning of file
        try? handle.seek(toOffset: 0)
        let headReadLength = Int(min(fileSize, 65_536))
        if let headData = try? handle.read(upToCount: headReadLength),
           let tags = parseHeaderAtStart(data: headData) {
            return tags
        }
        return nil
    }

    public static func parse(data: Data) -> APEv2Tags? {
        guard data.count >= 32 else { return nil }

        // 1. Try APEv2 footer at EOF
        if let tags = parseFooter(in: data, footerOffset: data.count - 32) {
            return tags
        }

        // 2. Try APEv2 footer immediately before a trailing 128-byte ID3v1 tag
        if data.count >= 160 {
            let id3Start = data.count - 128
            if data[id3Start..<(id3Start + 3)] == id3v1Preamble,
               let tags = parseFooter(in: data, footerOffset: id3Start - 32) {
                return tags
            }
        }

        // 3. Try APEv2 header at start of buffer
        return parseHeaderAtStart(data: data)
    }

    private static func parseFooter(in data: Data, footerOffset: Int) -> APEv2Tags? {
        guard footerOffset >= 0, footerOffset + 32 <= data.count else { return nil }
        guard data[footerOffset..<(footerOffset + 8)] == preamble else { return nil }

        let version = readUInt32LE(data, at: footerOffset + 8)
        guard version == 1000 || version == 2000 else { return nil }
        let tagSize = Int(readUInt32LE(data, at: footerOffset + 12))
        let itemCount = Int(readUInt32LE(data, at: footerOffset + 16))
        guard tagSize >= 32, itemCount >= 0, itemCount <= 2048 else { return nil }

        let itemsByteLength = tagSize - 32
        let itemsStart = footerOffset - itemsByteLength
        guard itemsStart >= 0 else { return nil }

        return parseItems(in: data, start: itemsStart, end: footerOffset, itemCount: itemCount)
    }

    private static func parseHeaderAtStart(data: Data) -> APEv2Tags? {
        guard data.count >= 32, data[0..<8] == preamble else { return nil }
        let version = readUInt32LE(data, at: 8)
        guard version == 1000 || version == 2000 else { return nil }
        let tagSize = Int(readUInt32LE(data, at: 12))
        let itemCount = Int(readUInt32LE(data, at: 16))
        let flags = readUInt32LE(data, at: 20)
        let isHeader = (flags & (1 << 29)) != 0
        guard isHeader, tagSize >= 32, itemCount >= 0, itemCount <= 2048 else { return nil }

        let itemsEnd = min(data.count, 32 + max(0, tagSize - 32))
        return parseItems(in: data, start: 32, end: itemsEnd, itemCount: itemCount)
    }

    private static func parseItems(in data: Data, start: Int, end: Int, itemCount: Int) -> APEv2Tags? {
        var cursor = start
        var fields: [String: String] = [:]

        for _ in 0..<itemCount {
            guard cursor + 8 <= end else { break }
            let valueSize = Int(readUInt32LE(data, at: cursor))
            let itemFlags = readUInt32LE(data, at: cursor + 4)
            cursor += 8

            // Locate null-terminated key
            var keyEnd = cursor
            while keyEnd < end && data[keyEnd] != 0 {
                keyEnd += 1
            }
            guard keyEnd < end else { break }
            let key = String(data: data[cursor..<keyEnd], encoding: .ascii)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            cursor = keyEnd + 1

            guard valueSize >= 0, cursor + valueSize <= end else { break }
            let valueType = (itemFlags >> 1) & 0x3
            // valueType == 0: UTF-8 text; 2: external locator. Skip binary (1).
            if valueType != 1, !key.isEmpty {
                let rawValueSlice = data[cursor..<(cursor + valueSize)]
                let parts = rawValueSlice.split(separator: 0).compactMap {
                    String(data: Data($0), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
                if !parts.isEmpty {
                    fields[key.uppercased()] = parts.joined(separator: " / ")
                }
            }
            cursor += valueSize
        }

        guard !fields.isEmpty else { return nil }
        let trackNum: Int? = {
            guard let raw = fields["TRACK"] ?? fields["TRACKNUMBER"] else { return nil }
            let first = raw.split(separator: "/").first.map(String.init) ?? raw
            return Int(first.trimmingCharacters(in: .whitespaces))
        }()

        return APEv2Tags(
            title: fields["TITLE"],
            artist: fields["ARTIST"] ?? fields["ALBUM ARTIST"] ?? fields["ALBUMARTIST"],
            album: fields["ALBUM"],
            year: fields["YEAR"] ?? fields["DATE"],
            trackNumber: trackNum,
            rawFields: fields
        )
    }
}

// MARK: - WavPack (.wv) & Monkey's Audio (.ape) Header Parser

public enum ExtendedFormatHeaderParser {
    public static let extendedExtensions: Set<String> = ["opus", "ogg", "wv", "ape"]

    private static let wavPackSampleRates: [Int] = [
        6000, 8000, 9600, 11025, 12000, 16000, 22050, 24000,
        32000, 44100, 48000, 64000, 88200, 96000, 192000
    ]

    public static func isExtendedFormatExtension(_ ext: String) -> Bool {
        extendedExtensions.contains(ext.lowercased())
    }

    public static func parse(url: URL) -> ExtendedAudioFormatMetadata? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "opus", "ogg":
            return OggOpusDecoder.parseMetadata(from: url)
        case "wv":
            guard let head = readHeaderBytes(url: url, maxBytes: 128) else { return nil }
            let apeTags = APEv2TagReader.parse(url: url)
            return parseWavPack(headerData: head, apeTags: apeTags)
        case "ape":
            guard let head = readHeaderBytes(url: url, maxBytes: 256) else { return nil }
            let apeTags = APEv2TagReader.parse(url: url)
            return parseMonkeysAudio(headerData: head, apeTags: apeTags)
        default:
            return nil
        }
    }

    public static func parse(data: Data, fileExtension: String) -> ExtendedAudioFormatMetadata? {
        let ext = fileExtension.lowercased()
        switch ext {
        case "opus", "ogg":
            return OggOpusDecoder.parseMetadata(from: data)
        case "wv":
            let apeTags = APEv2TagReader.parse(data: data)
            return parseWavPack(headerData: data, apeTags: apeTags)
        case "ape":
            let apeTags = APEv2TagReader.parse(data: data)
            return parseMonkeysAudio(headerData: data, apeTags: apeTags)
        default:
            return nil
        }
    }

    /// Parses a WavPack (`wvpk`) binary block header and merges APEv2 tags if present.
    public static func parseWavPack(headerData data: Data, apeTags: APEv2Tags? = nil) -> ExtendedAudioFormatMetadata? {
        guard data.count >= 32,
              data[0] == 0x77, // 'w'
              data[1] == 0x76, // 'v'
              data[2] == 0x70, // 'p'
              data[3] == 0x6B  // 'k'
        else {
            return nil
        }

        let totalSamples = readUInt32LE(data, at: 12)
        let flags = readUInt32LE(data, at: 24)
        let bytesPerSample = Int(flags & 0x3) + 1
        let bitDepth = bytesPerSample * 8
        let isMono = (flags & 0x4) != 0
        let channels = isMono ? 1 : 2
        let srIndex = Int((flags >> 23) & 0xF)
        let sampleRate = srIndex < wavPackSampleRates.count ? wavPackSampleRates[srIndex] : nil

        let durationSeconds: Double?
        if totalSamples != UInt32.max, totalSamples > 0, let sampleRate, sampleRate > 0 {
            durationSeconds = Double(totalSamples) / Double(sampleRate)
        } else {
            durationSeconds = nil
        }

        return ExtendedAudioFormatMetadata(
            formatName: "WavPack",
            sampleRate: sampleRate,
            channels: channels,
            bitDepth: bitDepth,
            durationSeconds: durationSeconds,
            title: apeTags?.title,
            artist: apeTags?.artist,
            album: apeTags?.album,
            year: apeTags?.year,
            trackNumber: apeTags?.trackNumber,
            isNativeHardwareDecodable: false
        )
    }

    /// Parses a Monkey's Audio (`MAC `) binary header (both v3.98+ descriptor/header and legacy <=v3.97) and merges APEv2 tags.
    public static func parseMonkeysAudio(headerData data: Data, apeTags: APEv2Tags? = nil) -> ExtendedAudioFormatMetadata? {
        guard data.count >= 32,
              data[0] == 0x4D, // 'M'
              data[1] == 0x41, // 'A'
              data[2] == 0x43, // 'C'
              data[3] == 0x20  // ' '
        else {
            return nil
        }

        let version = Int(readUInt16LE(data, at: 4))
        let sampleRate: Int
        let channels: Int
        let bitDepth: Int
        let totalSamples: UInt64

        if version >= 3980 {
            guard data.count >= 52 else { return nil }
            let descriptorBytes = Int(readUInt32LE(data, at: 8))
            let headerStart = descriptorBytes >= 52 ? descriptorBytes : 52
            guard headerStart + 24 <= data.count else { return nil }

            let blocksPerFrame = UInt64(readUInt32LE(data, at: headerStart + 4))
            let finalFrameBlocks = UInt64(readUInt32LE(data, at: headerStart + 8))
            let totalFrames = UInt64(readUInt32LE(data, at: headerStart + 12))
            bitDepth = Int(readUInt16LE(data, at: headerStart + 16))
            channels = Int(readUInt16LE(data, at: headerStart + 18))
            sampleRate = Int(readUInt32LE(data, at: headerStart + 20))

            if totalFrames > 0 {
                totalSamples = (totalFrames - 1) * blocksPerFrame + finalFrameBlocks
            } else {
                totalSamples = 0
            }
        } else {
            let compressionLevel = Int(readUInt16LE(data, at: 6))
            let formatFlags = Int(readUInt16LE(data, at: 8))
            channels = Int(readUInt16LE(data, at: 10))
            sampleRate = Int(readUInt32LE(data, at: 12))
            let totalFrames = UInt64(readUInt32LE(data, at: 24))
            let finalFrameBlocks = UInt64(readUInt32LE(data, at: 28))

            if (formatFlags & 1) != 0 {
                bitDepth = 8
            } else if (formatFlags & 8) != 0 {
                bitDepth = 24
            } else {
                bitDepth = 16
            }

            let blocksPerFrame: UInt64
            if version >= 3950 {
                blocksPerFrame = 73_728 * 4
            } else if version >= 3900 || (version >= 3800 && compressionLevel == 4000) {
                blocksPerFrame = 73_728
            } else {
                blocksPerFrame = 9_216
            }

            if totalFrames > 0 {
                totalSamples = (totalFrames - 1) * blocksPerFrame + finalFrameBlocks
            } else {
                totalSamples = 0
            }
        }

        let durationSeconds: Double? = (sampleRate > 0 && totalSamples > 0)
            ? Double(totalSamples) / Double(sampleRate)
            : nil

        return ExtendedAudioFormatMetadata(
            formatName: "Monkey's Audio",
            sampleRate: sampleRate > 0 ? sampleRate : nil,
            channels: channels > 0 ? channels : nil,
            bitDepth: bitDepth > 0 ? bitDepth : nil,
            durationSeconds: durationSeconds,
            title: apeTags?.title,
            artist: apeTags?.artist,
            album: apeTags?.album,
            year: apeTags?.year,
            trackNumber: apeTags?.trackNumber,
            isNativeHardwareDecodable: false
        )
    }

    private static func readHeaderBytes(url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }
}

// MARK: - Little-Endian Binary Helpers

private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    let b0 = UInt16(data[offset])
    let b1 = UInt16(data[offset + 1]) << 8
    return b0 | b1
}

private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    let b0 = UInt32(data[offset])
    let b1 = UInt32(data[offset + 1]) << 8
    let b2 = UInt32(data[offset + 2]) << 16
    let b3 = UInt32(data[offset + 3]) << 24
    return b0 | b1 | b2 | b3
}

private func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
    let lo = UInt64(readUInt32LE(data, at: offset))
    let hi = UInt64(readUInt32LE(data, at: offset + 4)) << 32
    return lo | hi
}
