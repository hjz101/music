import Foundation
import AVFoundation

public struct AudioTagMetadata: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var lyrics: String?
    public var artworkJPEGData: Data?

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        lyrics: String? = nil,
        artworkJPEGData: Data? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.lyrics = lyrics
        self.artworkJPEGData = artworkJPEGData
    }
}

public enum AudioTagWriteError: Error, LocalizedError, Sendable {
    case unsupportedFormat(String)
    case invalidSourceFile(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "暂不支持回写 .\(ext) 格式标签（支持 MP3 / FLAC / M4A / MP4）"
        case .invalidSourceFile(let msg):
            return "源文件读取或校验失败：\(msg)"
        case .writeFailed(let msg):
            return "标签写入失败：\(msg)"
        }
    }
}

/// Atomic audio metadata tag writer for MP3 (ID3v2.3), FLAC (Vorbis Comment + PICTURE),
/// and M4A/MP4 (AVAssetExportPresetPassthrough lossless remux).
/// Always writes to a sibling temporary file, verifies headers, and atomically replaces the target.
public enum AudioTagWriter {
    public static func supportedExtensions() -> Set<String> {
        ["mp3", "flac", "m4a", "mp4"]
    }

    public static func write(metadata: AudioTagMetadata, to fileURL: URL) async throws {
        let ext = fileURL.pathExtension.lowercased()
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw AudioTagWriteError.invalidSourceFile("文件不存在")
        }
        switch ext {
        case "mp3":
            try writeMP3ID3v2(metadata: metadata, to: fileURL)
        case "flac":
            try writeFLACVorbisAndPicture(metadata: metadata, to: fileURL)
        case "m4a", "mp4":
            try await writeMP4MetadataPassthrough(metadata: metadata, to: fileURL)
        default:
            throw AudioTagWriteError.unsupportedFormat(ext)
        }
    }

    // MARK: - 1. MP3 ID3v2.3 Atomic Writer

    public static func writeMP3ID3v2(metadata: AudioTagMetadata, to fileURL: URL) throws {
        let original = try Data(contentsOf: fileURL)
        guard original.count >= 4 else {
            throw AudioTagWriteError.invalidSourceFile("MP3 文件过小")
        }

        // Strip existing ID3v2 header if present
        var audioOffset = 0
        if original.count >= 10,
           original[0] == 0x49, original[1] == 0x44, original[2] == 0x33 { // "ID3"
            let flags = original[5]
            let tagSize = decodeSyncsafe(original[6], original[7], original[8], original[9])
            let footerSize = (flags & 0x10) != 0 ? 10 : 0
            let candidate = 10 + tagSize + footerSize
            if candidate <= original.count {
                audioOffset = candidate
            }
        }
        let audioPayload = original.subdata(in: audioOffset..<original.count)

        var frames = Data()
        if let title = metadata.title, !title.isEmpty {
            frames.append(makeID3TextFrame(id: "TIT2", text: title))
        }
        if let artist = metadata.artist, !artist.isEmpty {
            frames.append(makeID3TextFrame(id: "TPE1", text: artist))
        }
        if let album = metadata.album, !album.isEmpty {
            frames.append(makeID3TextFrame(id: "TALB", text: album))
        }
        if let lyrics = metadata.lyrics, !lyrics.isEmpty {
            frames.append(makeID3LyricsFrame(lyrics: lyrics))
        }
        if let cover = metadata.artworkJPEGData, !cover.isEmpty {
            frames.append(makeID3PictureFrame(imageData: cover))
        }

        var output = Data()
        // ID3v2.3 header
        output.append(contentsOf: [0x49, 0x44, 0x33, 0x03, 0x00, 0x00])
        output.append(encodeSyncsafe(frames.count))
        output.append(frames)
        output.append(audioPayload)

        try atomicReplace(originalURL: fileURL, newData: output)
    }

    private static func makeID3TextFrame(id: String, text: String) -> Data {
        var payload = Data([0x01]) // UTF-16 with BOM
        payload.append(utf16LEWithBOM(text))
        return wrapID3Frame(id: id, payload: payload)
    }

    private static func makeID3LyricsFrame(lyrics: String) -> Data {
        var payload = Data([0x01]) // UTF-16 with BOM
        payload.append(contentsOf: Array("zho".utf8)) // ISO-639-2 language
        payload.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00]) // empty description + UTF-16 null terminator
        payload.append(utf16LEWithBOM(lyrics))
        return wrapID3Frame(id: "USLT", payload: payload)
    }

    private static func makeID3PictureFrame(imageData: Data) -> Data {
        let isPNG = imageData.count >= 4 && imageData[0] == 0x89 && imageData[1] == 0x50
        let mime = isPNG ? "image/png" : "image/jpeg"
        var payload = Data([0x00]) // ISO-8859-1 description
        payload.append(contentsOf: Array(mime.utf8))
        payload.append(0x00) // MIME null terminator
        payload.append(0x03) // Picture type: Cover (front)
        payload.append(0x00) // empty description null terminator
        payload.append(imageData)
        return wrapID3Frame(id: "APIC", payload: payload)
    }

    private static func wrapID3Frame(id: String, payload: Data) -> Data {
        var out = Data(id.prefix(4).utf8)
        let size = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: size) { out.append(contentsOf: $0) }
        out.append(contentsOf: [0x00, 0x00]) // flags
        out.append(payload)
        return out
    }

    private static func utf16LEWithBOM(_ text: String) -> Data {
        var out = Data([0xFF, 0xFE])
        for unit in text.utf16 {
            let le = unit.littleEndian
            withUnsafeBytes(of: le) { out.append(contentsOf: $0) }
        }
        return out
    }

    private static func decodeSyncsafe(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Int {
        (Int(b0 & 0x7F) << 21) | (Int(b1 & 0x7F) << 14) | (Int(b2 & 0x7F) << 7) | Int(b3 & 0x7F)
    }

    private static func encodeSyncsafe(_ value: Int) -> Data {
        Data([
            UInt8((value >> 21) & 0x7F),
            UInt8((value >> 14) & 0x7F),
            UInt8((value >> 7) & 0x7F),
            UInt8(value & 0x7F)
        ])
    }

    // MARK: - 2. FLAC Vorbis Comment + PICTURE Atomic Writer

    public static func writeFLACVorbisAndPicture(metadata: AudioTagMetadata, to fileURL: URL) throws {
        let original = try Data(contentsOf: fileURL)
        guard original.count >= 42,
              original[0] == 0x66, original[1] == 0x4C, original[2] == 0x61, original[3] == 0x43 else { // "fLaC"
            throw AudioTagWriteError.invalidSourceFile("非标准 FLAC 文件头")
        }

        var preservedBlocks: [(type: UInt8, payload: Data)] = []
        var existingComments: [(String, String)] = []
        var existingPictureBlock: Data?

        var cursor = 4
        var reachedLast = false
        while !reachedLast && cursor + 4 <= original.count {
            let header = original[cursor]
            reachedLast = (header & 0x80) != 0
            let blockType = header & 0x7F
            let length = (Int(original[cursor + 1]) << 16) | (Int(original[cursor + 2]) << 8) | Int(original[cursor + 3])
            let payloadStart = cursor + 4
            let payloadEnd = payloadStart + length
            guard payloadEnd <= original.count else {
                throw AudioTagWriteError.invalidSourceFile("FLAC 元数据块长度越界")
            }
            let payload = original.subdata(in: payloadStart..<payloadEnd)
            switch blockType {
            case 4: // VORBIS_COMMENT
                existingComments = parseVorbisComments(payload)
            case 6: // PICTURE
                if existingPictureBlock == nil { existingPictureBlock = payload }
            case 1: // PADDING (drop stale padding)
                break
            default:
                preservedBlocks.append((blockType, payload))
            }
            cursor = payloadEnd
        }
        guard reachedLast, preservedBlocks.contains(where: { $0.type == 0 }) else {
            throw AudioTagWriteError.invalidSourceFile("FLAC 缺少 STREAMINFO 元数据块")
        }
        let audioFrames = original.subdata(in: cursor..<original.count)

        // Merge Vorbis Comments preserving unrelated tags (e.g. REPLAYGAIN_*, TRACKNUMBER)
        var mergedComments = existingComments
        func upsertComment(_ key: String, value: String?) {
            guard let value, !value.isEmpty else { return }
            mergedComments.removeAll { $0.0.caseInsensitiveCompare(key) == .orderedSame }
            mergedComments.append((key, value))
        }
        upsertComment("TITLE", value: metadata.title)
        upsertComment("ARTIST", value: metadata.artist)
        upsertComment("ALBUM", value: metadata.album)
        upsertComment("LYRICS", value: metadata.lyrics)

        var allBlocks = preservedBlocks
        allBlocks.append((4, buildVorbisCommentBlock(mergedComments)))
        if let cover = metadata.artworkJPEGData, !cover.isEmpty {
            allBlocks.append((6, buildFLACPictureBlock(imageData: cover)))
        } else if let existingPic = existingPictureBlock {
            allBlocks.append((6, existingPic))
        }

        var output = Data([0x66, 0x4C, 0x61, 0x43]) // "fLaC"
        for (idx, block) in allBlocks.enumerated() {
            let isLast = (idx == allBlocks.count - 1)
            let len = block.payload.count
            guard len <= 0xFFFFFF else {
                throw AudioTagWriteError.writeFailed("封面或标签超过 FLAC 单块 16MB 上限")
            }
            let headByte: UInt8 = (isLast ? 0x80 : 0x00) | (block.type & 0x7F)
            output.append(headByte)
            output.append(UInt8((len >> 16) & 0xFF))
            output.append(UInt8((len >> 8) & 0xFF))
            output.append(UInt8(len & 0xFF))
            output.append(block.payload)
        }
        output.append(audioFrames)

        try atomicReplace(originalURL: fileURL, newData: output)
    }

    private static func parseVorbisComments(_ data: Data) -> [(String, String)] {
        var pos = 0
        func readLE32() -> Int? {
            guard pos + 4 <= data.count else { return nil }
            let val = Int(data[pos])
                | (Int(data[pos + 1]) << 8)
                | (Int(data[pos + 2]) << 16)
                | (Int(data[pos + 3]) << 24)
            pos += 4
            return val
        }
        guard let vendorLen = readLE32(), vendorLen >= 0, pos + vendorLen <= data.count else { return [] }
        pos += vendorLen
        guard let count = readLE32(), count >= 0, count < 4096 else { return [] }
        var out: [(String, String)] = []
        for _ in 0..<count {
            guard let len = readLE32(), len >= 0, pos + len <= data.count else { break }
            let slice = data.subdata(in: pos..<(pos + len))
            pos += len
            if let str = String(data: slice, encoding: .utf8),
               let eq = str.firstIndex(of: "=") {
                let k = String(str[..<eq])
                let v = String(str[str.index(after: eq)...])
                out.append((k, v))
            }
        }
        return out
    }

    private static func buildVorbisCommentBlock(_ comments: [(String, String)]) -> Data {
        var out = Data()
        func appendLE32(_ v: Int) {
            let le = UInt32(v).littleEndian
            withUnsafeBytes(of: le) { out.append(contentsOf: $0) }
        }
        let vendor = Data("XinranMusic".utf8)
        appendLE32(vendor.count)
        out.append(vendor)
        appendLE32(comments.count)
        for (k, v) in comments {
            let entry = Data("\(k)=\(v)".utf8)
            appendLE32(entry.count)
            out.append(entry)
        }
        return out
    }

    private static func buildFLACPictureBlock(imageData: Data) -> Data {
        let isPNG = imageData.count >= 4 && imageData[0] == 0x89 && imageData[1] == 0x50
        let mime = Data((isPNG ? "image/png" : "image/jpeg").utf8)
        var out = Data()
        func appendBE32(_ v: Int) {
            let be = UInt32(v).bigEndian
            withUnsafeBytes(of: be) { out.append(contentsOf: $0) }
        }
        appendBE32(3) // Cover (front)
        appendBE32(mime.count)
        out.append(mime)
        appendBE32(0) // description length
        appendBE32(0) // width (optional)
        appendBE32(0) // height (optional)
        appendBE32(0) // color depth
        appendBE32(0) // indexed colors
        appendBE32(imageData.count)
        out.append(imageData)
        return out
    }

    // MARK: - 3. M4A / MP4 Lossless Passthrough Remux

    private static func writeMP4MetadataPassthrough(metadata: AudioTagMetadata, to fileURL: URL) async throws {
        let asset = AVURLAsset(url: fileURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw AudioTagWriteError.writeFailed("无法初始化 MP4 无损标签写入会话")
        }
        var items: [AVMetadataItem] = []
        if let title = metadata.title, !title.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierTitle
            item.value = title as NSString
            items.append(item)
        }
        if let artist = metadata.artist, !artist.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierArtist
            item.value = artist as NSString
            items.append(item)
        }
        if let album = metadata.album, !album.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierAlbumName
            item.value = album as NSString
            items.append(item)
        }
        if let lyrics = metadata.lyrics, !lyrics.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .iTunesMetadataLyrics
            item.value = lyrics as NSString
            items.append(item)
        }
        if let cover = metadata.artworkJPEGData, !cover.isEmpty {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierArtwork
            item.dataType = kCMMetadataBaseDataType_JPEG as String
            item.value = cover as NSData
            items.append(item)
        }
        session.metadata = items

        let tempURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".\(fileURL.lastPathComponent).tagtmp.\(UUID().uuidString.prefix(6)).m4a")
        try? FileManager.default.removeItem(at: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let fileType: AVFileType = fileURL.pathExtension.lowercased() == "mp4" ? .mp4 : .m4a
        try await session.export(to: tempURL, as: fileType)
        _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tempURL)
    }

    private static func atomicReplace(originalURL: URL, newData: Data) throws {
        let tempURL = originalURL.deletingLastPathComponent()
            .appendingPathComponent(".\(originalURL.lastPathComponent).tagtmp.\(UUID().uuidString.prefix(6))")
        try? FileManager.default.removeItem(at: tempURL)
        try newData.write(to: tempURL, options: .atomic)
        do {
            _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw AudioTagWriteError.writeFailed(error.localizedDescription)
        }
    }
}
