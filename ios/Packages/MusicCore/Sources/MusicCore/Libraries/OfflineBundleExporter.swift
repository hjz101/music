import Foundation
import zlib

// MARK: - ZIP Writer (STORE + IEEE 802.3 CRC32)

public struct ZIPArchiveEntry: Sendable {
    public let path: String
    public let data: Data
    public let modifiedAt: Date

    public init(path: String, data: Data, modifiedAt: Date = Date()) {
        self.path = path
        self.data = data
        self.modifiedAt = modifiedAt
    }
}

public enum ZIPArchiveError: Error, LocalizedError, Equatable, Sendable {
    case emptyPath
    case duplicatePath(String)
    case invalidArchive
    case sizeLimit

    public var errorDescription: String? {
        switch self {
        case .emptyPath:
            return "ZIP 条目路径不能为空"
        case .duplicatePath(let path):
            return "ZIP 内存在重复路径：\(path)"
        case .sizeLimit:
            return "超出普通 ZIP 限制（总大小须小于 4 GiB、条目少于 65,535 个），请分批导出或缩短文件名。"
        case .invalidArchive:
            return "ZIP 归档格式无效或已损坏"
        }
    }
}

public enum PureSwiftZIPWriter {
    private static let localFileHeaderSignature: UInt32 = 0x0403_4B50
    private static let centralDirHeaderSignature: UInt32 = 0x0201_4B50
    private static let endOfCentralDirSignature: UInt32 = 0x0605_4B50
    private static let utf8FlagBit: UInt16 = 0x0800

    /// Standard IEEE CRC-32. zlib ships with iOS and supports incremental checksums.
    public static func crc32(_ data: Data) -> UInt32 { checksum(data, startingAt: 0) }

    private static func checksum(_ data: Data, startingAt seed: UInt32) -> UInt32 {
        data.withUnsafeBytes { bytes in
            UInt32(zlib.crc32_z(uLong(seed), bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
        }
    }

    /// Compatibility API for callers that explicitly want the archive in memory.
    public static func buildArchive(entries: [ZIPArchiveEntry]) throws -> Data {
        let stream = try Stream(directory: FileManager.default.temporaryDirectory)
        for entry in entries {
            try stream.append(path: entry.path, date: entry.modifiedAt, data: entry.data)
        }
        _ = try stream.finish()
        return try Data(contentsOf: stream.temporaryURL)
    }

    /// Single-owner, seekable STORE writer. Retains the central directory, never the audio files.
    fileprivate final class Stream {
        let temporaryURL: URL
        private let output: FileHandle
        private var directory = Data()
        private var seen = Set<String>()
        private(set) var paths: [String] = []

        init(directory: URL) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(".\(UUID().uuidString).partial")
            try Data().write(to: url, options: .withoutOverwriting)
            do {
                output = try FileHandle(forWritingTo: url)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
            temporaryURL = url
        }

        deinit {
            try? output.close()
            try? FileManager.default.removeItem(at: temporaryURL)
        }

        func append(path: String, date: Date, data: Data) throws {
            try append(path: path, date: date, size: UInt64(data.count)) {
                try output.write(contentsOf: data)
                return crc32(data)
            }
        }

        func appendFile(path: String, date: Date, url: URL) throws -> Bool {
            guard url.isFileURL, let input = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? input.close() }
            let size = try input.seekToEnd()
            guard size > 0 else { return false }
            try input.seek(toOffset: 0)
            try append(path: path, date: date, size: size) {
                var crc: UInt32 = 0
                var remaining = size
                while remaining > 0 {
                    try Task.checkCancellation()
                    // Release Foundation's autoreleased read buffers even inside a long actor turn.
                    try autoreleasepool {
                        let count = Int(min(remaining, 256 * 1024))
                        guard let chunk = try input.read(upToCount: count), !chunk.isEmpty else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        crc = checksum(chunk, startingAt: crc)
                        try output.write(contentsOf: chunk)
                        remaining -= UInt64(chunk.count)
                    }
                }
                return crc
            }
            return true
        }

        private func append(path: String, date: Date, size: UInt64, writePayload: () throws -> UInt32) throws {
            try Task.checkCancellation()
            let path = path.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !path.isEmpty else { throw ZIPArchiveError.emptyPath }
            guard !path.split(separator: "/").contains(".."), !path.utf8.contains(0) else { throw ZIPArchiveError.invalidArchive }
            guard seen.insert(path).inserted else { throw ZIPArchiveError.duplicatePath(path) }
            let name = Data(path.utf8)
            let start = try output.offset()
            let metadataBytes = UInt64(30 + 46 + 2 * name.count + directory.count + 22)
            // Reserve the classic ZIP sentinel values for ZIP64, which this writer doesn't emit.
            guard size < UInt32.max, start < UInt32.max, paths.count + 1 < UInt16.max,
                  let nameLength = UInt16(exactly: name.count),
                  start + size + metadataBytes < UInt32.max else { throw ZIPArchiveError.sizeLimit }
            let (time, day) = dosDateTime(from: date)
            var header = Data()
            header.appendUInt32LE(localFileHeaderSignature)
            header.appendUInt16LE(20)
            header.appendUInt16LE(utf8FlagBit)
            header.appendUInt16LE(0)
            header.appendUInt16LE(time)
            header.appendUInt16LE(day)
            header.appendUInt32LE(0) // Backfilled after streaming the payload.
            header.appendUInt32LE(UInt32(size))
            header.appendUInt32LE(UInt32(size))
            header.appendUInt16LE(nameLength)
            header.appendUInt16LE(0)
            try output.write(contentsOf: header)
            try output.write(contentsOf: name)
            let crc = try writePayload()
            try output.seek(toOffset: start + 14)
            var checksumBytes = Data()
            checksumBytes.appendUInt32LE(crc)
            try output.write(contentsOf: checksumBytes)
            try output.seek(toOffset: start + UInt64(header.count + name.count) + size)

            directory.appendUInt32LE(centralDirHeaderSignature)
            directory.appendUInt16LE(0x0314)
            directory.append(header[4..<14])
            directory.append(checksumBytes)
            directory.append(header[18...])
            directory.appendUInt16LE(0) // Comment length.
            directory.appendUInt16LE(0) // Disk number.
            directory.appendUInt16LE(0) // Internal attributes.
            directory.appendUInt32LE(0x81A4_0000)
            directory.appendUInt32LE(UInt32(start))
            directory.append(name)
            paths.append(path)
        }

        func finish() throws -> Int {
            try Task.checkCancellation()
            let offset = try output.offset()
            let directorySize = directory.count
            directory.appendUInt32LE(endOfCentralDirSignature)
            directory.appendUInt16LE(0)
            directory.appendUInt16LE(0)
            directory.appendUInt16LE(UInt16(paths.count))
            directory.appendUInt16LE(UInt16(paths.count))
            directory.appendUInt32LE(UInt32(directorySize))
            directory.appendUInt32LE(UInt32(offset))
            directory.appendUInt16LE(0)
            try output.write(contentsOf: directory)
            try output.close()
            return Int(offset) + directory.count
        }
    }

    public static func inspectArchive(_ zipData: Data) throws -> [(path: String, crc32: UInt32, size: UInt32, data: Data)] {
        guard zipData.count >= 22 else {
            throw ZIPArchiveError.invalidArchive
        }
        let bytes = Array(zipData)
        let minSearch = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var pos = bytes.count - 22
        while pos >= minSearch {
            if readUInt32LE(bytes, at: pos) == endOfCentralDirSignature {
                eocdOffset = pos
                break
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZIPArchiveError.invalidArchive
        }

        let totalEntries = Int(readUInt16LE(bytes, at: eocd + 10))
        let cdOffset = Int(readUInt32LE(bytes, at: eocd + 16))
        guard cdOffset >= 0, cdOffset <= eocd else {
            throw ZIPArchiveError.invalidArchive
        }

        var cursor = cdOffset
        var result: [(path: String, crc32: UInt32, size: UInt32, data: Data)] = []
        result.reserveCapacity(totalEntries)

        for _ in 0..<totalEntries {
            guard cursor + 46 <= eocd,
                  readUInt32LE(bytes, at: cursor) == centralDirHeaderSignature else {
                throw ZIPArchiveError.invalidArchive
            }
            let expectedCRC = readUInt32LE(bytes, at: cursor + 16)
            let compSize = readUInt32LE(bytes, at: cursor + 20)
            let nameLen = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, at: cursor + 32))
            let localOffset = Int(readUInt32LE(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= eocd,
                  let path = String(bytes: bytes[nameStart..<nameEnd], encoding: .utf8) else {
                throw ZIPArchiveError.invalidArchive
            }

            guard localOffset + 30 <= bytes.count,
                  readUInt32LE(bytes, at: localOffset) == localFileHeaderSignature else {
                throw ZIPArchiveError.invalidArchive
            }
            let localNameLen = Int(readUInt16LE(bytes, at: localOffset + 26))
            let localExtraLen = Int(readUInt16LE(bytes, at: localOffset + 28))
            let payloadStart = localOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + Int(compSize)
            guard payloadEnd <= bytes.count else {
                throw ZIPArchiveError.invalidArchive
            }
            let payload = Data(bytes[payloadStart..<payloadEnd])
            guard crc32(payload) == expectedCRC else {
                throw ZIPArchiveError.invalidArchive
            }
            result.append((path: path, crc32: expectedCRC, size: compSize, data: payload))
            cursor = nameEnd + extraLen + commentLen
        }

        return result
    }

    private static func dosDateTime(from date: Date) -> (UInt16, UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, comps.year ?? 2026))
        let month = max(1, min(12, comps.month ?? 1))
        let day = max(1, min(31, comps.day ?? 1))
        let hour = max(0, min(23, comps.hour ?? 0))
        let minute = max(0, min(59, comps.minute ?? 0))
        let second = max(0, min(59, comps.second ?? 0)) / 2

        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

// MARK: - Offline Car / DAP Bundle Exporter

public struct OfflineBundleTrackInput: Sendable {
    public let track: Track
    public let audioData: Data?
    public let audioFileURL: URL?
    public let audioFileExtension: String
    public let lrcText: String?
    public let coverData: Data?
    public let coverFileExtension: String

    public init(
        track: Track,
        audioData: Data? = nil,
        audioFileURL: URL? = nil,
        audioFileExtension: String? = nil,
        lrcText: String? = nil,
        coverData: Data? = nil,
        coverFileExtension: String = "jpg"
    ) {
        self.track = track
        self.audioData = audioData
        self.audioFileURL = audioFileURL
        let inferredExt = audioFileExtension
            ?? audioFileURL?.pathExtension
            ?? (track.rawPayload?["fileExtension"]?.stringValue)
            ?? "mp3"
        let cleanExt = inferredExt.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        self.audioFileExtension = cleanExt.isEmpty ? "mp3" : cleanExt
        self.lrcText = lrcText
        self.coverData = coverData
        let cleanCoverExt = coverFileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        self.coverFileExtension = cleanCoverExt.isEmpty ? "jpg" : cleanCoverExt
    }
}

public struct OfflineBundleOptions: Equatable, Sendable {
    public var bundleName: String
    public var includeLyrics: Bool
    public var includeCoverArt: Bool
    public var includeM3U8: Bool
    public var zeroPadTrackNumbers: Bool

    public init(
        bundleName: String,
        includeLyrics: Bool = true,
        includeCoverArt: Bool = true,
        includeM3U8: Bool = true,
        zeroPadTrackNumbers: Bool = true
    ) {
        self.bundleName = bundleName
        self.includeLyrics = includeLyrics
        self.includeCoverArt = includeCoverArt
        self.includeM3U8 = includeM3U8
        self.zeroPadTrackNumbers = zeroPadTrackNumbers
    }
}

public struct OfflineBundleExportResult: Equatable, Sendable {
    public let zipURL: URL
    public let zipByteCount: Int
    public let exportedAudioCount: Int
    public let exportedLyricCount: Int
    public let exportedCoverCount: Int
    public let skippedTracks: [String]
    public let m3u8RelativePath: String?
    public let archiveEntryPaths: [String]

    public init(
        zipURL: URL,
        zipByteCount: Int,
        exportedAudioCount: Int,
        exportedLyricCount: Int,
        exportedCoverCount: Int,
        skippedTracks: [String],
        m3u8RelativePath: String?,
        archiveEntryPaths: [String]
    ) {
        self.zipURL = zipURL
        self.zipByteCount = zipByteCount
        self.exportedAudioCount = exportedAudioCount
        self.exportedLyricCount = exportedLyricCount
        self.exportedCoverCount = exportedCoverCount
        self.skippedTracks = skippedTracks
        self.m3u8RelativePath = m3u8RelativePath
        self.archiveEntryPaths = archiveEntryPaths
    }
}

public enum OfflineBundleExportError: Error, LocalizedError, Equatable, Sendable {
    case emptyTrackList
    case noExportableAudioFiles

    public var errorDescription: String? {
        switch self {
        case .emptyTrackList:
            return "没有可导出的曲目"
        case .noExportableAudioFiles:
            return "所选曲目中没有可用的本地或已下载音频文件，请先离线下载后再导出车载/DAP 离线包"
        }
    }
}

public enum OfflineBundleExporter {
    private static let illegalFilenameChars = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")

    /// Produces a FAT32 / exFAT / DAP / car-head-unit safe filename.
    public static func sanitizeFilename(_ raw: String, maxLength: Int = 80) -> String {
        let components = raw.components(separatedBy: illegalFilenameChars)
        let joined = components
            .joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard !joined.isEmpty else { return "Untitled" }
        if joined.count <= maxLength { return joined }
        return String(joined.prefix(maxLength)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    public static func buildM3U8(
        playlistName: String,
        items: [(track: Track, relativeAudioPath: String)]
    ) -> String {
        var lines: [String] = ["#EXTM3U"]
        let safePlaylist = sanitizeLine(playlistName)
        if !safePlaylist.isEmpty {
            lines.append("#PLAYLIST:\(safePlaylist)")
        }
        for item in items {
            let secs = Int((item.track.duration ?? -1).rounded())
            let artist = sanitizeLine(item.track.artist)
            let title = sanitizeLine(item.track.title)
            let display = artist.isEmpty ? title : "\(artist) - \(title)"
            lines.append("#EXTINF:\(secs),\(display)")
            lines.append(item.relativeAudioPath)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func serializeLRC(from document: LyricDocument, track: Track) -> String {
        if let raw = document.rawLyric, !document.hasTranslation { return raw }
        return LyricTimelineEditorCodec.serializeLRC(
            LyricTimelineEditorCodec.editableLines(from: document), title: track.title, artist: track.artist,
            album: track.album, includeTranslationsInline: true, preserving: document
        )
    }

    public static func exportBundle(
        items: [OfflineBundleTrackInput],
        options: OfflineBundleOptions,
        outputDirectory: URL? = nil,
        bundleCoverData: Data? = nil,
        bundleCoverExtension: String = "jpg",
        now: Date = Date()
    ) throws -> OfflineBundleExportResult {
        let writer = try Writer(count: items.count, options: options, outputDirectory: outputDirectory,
                                bundleCoverData: bundleCoverData, bundleCoverExtension: bundleCoverExtension, now: now)
        for item in items { try writer.append(item) }
        return try writer.finish()
    }

    /// The UI awaits each write while the source file's security-scoped access is still valid.
    public actor Session {
        private var writer: Writer?

        public init(count: Int, options: OfflineBundleOptions, outputDirectory: URL? = nil) throws {
            writer = try Writer(count: count, options: options, outputDirectory: outputDirectory)
        }

        public func append(_ item: OfflineBundleTrackInput) throws {
            guard let writer else { throw ZIPArchiveError.invalidArchive }
            do { try writer.append(item) } catch {
                self.writer = nil
                throw error
            }
        }

        public func finish() throws -> OfflineBundleExportResult {
            guard let writer else { throw ZIPArchiveError.invalidArchive }
            self.writer = nil
            return try writer.finish()
        }

        public func cancel() { writer = nil }
    }

    private final class Writer {
        let options: OfflineBundleOptions
        let now: Date
        let safeBundleName: String
        let digitWidth: Int
        let stream: PureSwiftZIPWriter.Stream
        var m3uItems: [(track: Track, relativeAudioPath: String)] = []
        var skippedTracks: [String] = []
        var usedBaseNames: Set<String> = []
        var nextSuffix: [String: Int] = [:]
        var exportedLyricCount = 0
        var exportedCoverCount = 0
        var fallbackCover: (data: Data, ext: String)?

        init(count: Int, options: OfflineBundleOptions, outputDirectory: URL?,
             bundleCoverData: Data? = nil, bundleCoverExtension: String = "jpg", now: Date = Date()) throws {
            guard count > 0 else { throw OfflineBundleExportError.emptyTrackList }
            self.options = options
            self.now = now
            safeBundleName = sanitizeFilename(options.bundleName, maxLength: 60)
            digitWidth = max(2, String(count).count)
            fallbackCover = bundleCoverData.map { ($0, bundleCoverExtension) }
            stream = try PureSwiftZIPWriter.Stream(directory: outputDirectory ?? FileManager.default.temporaryDirectory)
        }

        func append(_ item: OfflineBundleTrackInput) throws {
            try Task.checkCancellation()
            let index = m3uItems.count + skippedTracks.count
            let rawBase = "\(item.track.artist) - \(item.track.title)"
            let numberedPrefix = options.zeroPadTrackNumbers
                ? String(format: "%0\(digitWidth)d - ", index + 1)
                : ""
            let stem = sanitizeFilename("\(numberedPrefix)\(rawBase)", maxLength: 72)
            let key = stem.lowercased()
            var baseName = stem
            if usedBaseNames.contains(key) {
                var number = nextSuffix[key] ?? 2
                repeat {
                    let suffix = " (\(number))"
                    baseName = String(stem.prefix(72 - suffix.count)) + suffix
                    number += 1
                } while usedBaseNames.contains(baseName.lowercased())
                nextSuffix[key] = number
            }

            let relativeAudioPath = "Tracks/\(baseName).\(item.audioFileExtension)"
            let zipAudioPath = "\(safeBundleName)/\(relativeAudioPath)"
            if let data = item.audioData, !data.isEmpty {
                try stream.append(path: zipAudioPath, date: now, data: data)
            } else {
                guard let url = item.audioFileURL,
                      try stream.appendFile(path: zipAudioPath, date: now, url: url) else {
                    skippedTracks.append(rawBase)
                    return
                }
            }
            usedBaseNames.insert(baseName.lowercased())
            m3uItems.append((track: item.track, relativeAudioPath: relativeAudioPath))

            if options.includeLyrics,
               let rawLRC = item.lrcText?.trimmingCharacters(in: .whitespacesAndNewlines), !rawLRC.isEmpty {
                try stream.append(path: "\(safeBundleName)/Tracks/\(baseName).lrc", date: now, data: Data(rawLRC.utf8))
                exportedLyricCount += 1
            }
            if options.includeCoverArt, let cover = item.coverData, !cover.isEmpty {
                if fallbackCover == nil { fallbackCover = (cover, item.coverFileExtension) }
                try stream.append(path: "\(safeBundleName)/Covers/\(baseName).\(item.coverFileExtension)", date: now, data: cover)
                exportedCoverCount += 1
            }
        }

        func finish() throws -> OfflineBundleExportResult {
            guard !m3uItems.isEmpty else { throw OfflineBundleExportError.noExportableAudioFiles }
            if options.includeCoverArt, let mainCover = fallbackCover {
                let ext = mainCover.ext.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
                let safeExt = ext.isEmpty ? "jpg" : ext
                try stream.append(path: "\(safeBundleName)/cover.\(safeExt)", date: now, data: mainCover.data)
                exportedCoverCount = max(1, exportedCoverCount)
            }
            var m3uRelativePath: String?
            if options.includeM3U8 {
                let text = buildM3U8(playlistName: options.bundleName, items: m3uItems)
                let path = "\(safeBundleName)/\(safeBundleName).m3u8"
                try stream.append(path: path, date: now, data: Data(text.utf8))
                m3uRelativePath = path
            }

            let size = try stream.finish()
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let directory = stream.temporaryURL.deletingLastPathComponent()
            let stem = "\(safeBundleName)-\(formatter.string(from: now))"
            var url = directory.appendingPathComponent(stem + ".zip")
            if FileManager.default.fileExists(atPath: url.path) {
                url = directory.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8)).zip")
            }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: stream.temporaryURL, to: url)
            return OfflineBundleExportResult(
                zipURL: url, zipByteCount: size, exportedAudioCount: m3uItems.count,
                exportedLyricCount: exportedLyricCount, exportedCoverCount: exportedCoverCount,
                skippedTracks: skippedTracks, m3u8RelativePath: m3uRelativePath, archiveEntryPaths: stream.paths
            )
        }
    }

    private static func sanitizeLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
