import Foundation

// MARK: - Pure-Swift ZIP Writer (STORE + IEEE 802.3 CRC32)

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

    public var errorDescription: String? {
        switch self {
        case .emptyPath:
            return "ZIP 条目路径不能为空"
        case .duplicatePath(let path):
            return "ZIP 内存在重复路径：\(path)"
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

    private static let crc32Table: [UInt32] = {
        (0..<256).map { index in
            var c = UInt32(index)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB8_8320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()

    /// Standard IEEE 802.3 CRC-32 checksum.
    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<rawBuffer.count {
                let lookupIdx = Int((crc ^ UInt32(bytes[i])) & 0xFF)
                crc = crc32Table[lookupIdx] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    public static func buildArchive(entries: [ZIPArchiveEntry]) throws -> Data {
        struct CentralDirRecord {
            let nameData: Data
            let crc: UInt32
            let size: UInt32
            let dosTime: UInt16
            let dosDate: UInt16
            let localHeaderOffset: UInt32
        }

        var archive = Data()
        var records: [CentralDirRecord] = []
        records.reserveCapacity(entries.count)
        var seenPaths: Set<String> = []

        for entry in entries {
            let normalizedPath = entry.path
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !normalizedPath.isEmpty else {
                throw ZIPArchiveError.emptyPath
            }
            guard seenPaths.insert(normalizedPath).inserted else {
                throw ZIPArchiveError.duplicatePath(normalizedPath)
            }

            let nameData = Data(normalizedPath.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(truncatingIfNeeded: entry.data.count)
            let (dosTime, dosDate) = dosDateTime(from: entry.modifiedAt)
            let localOffset = UInt32(truncatingIfNeeded: archive.count)

            archive.appendUInt32LE(localFileHeaderSignature)
            archive.appendUInt16LE(20)
            archive.appendUInt16LE(utf8FlagBit)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(dosTime)
            archive.appendUInt16LE(dosDate)
            archive.appendUInt32LE(crc)
            archive.appendUInt32LE(size)
            archive.appendUInt32LE(size)
            archive.appendUInt16LE(UInt16(truncatingIfNeeded: nameData.count))
            archive.appendUInt16LE(0)
            archive.append(nameData)
            archive.append(entry.data)

            records.append(
                CentralDirRecord(
                    nameData: nameData,
                    crc: crc,
                    size: size,
                    dosTime: dosTime,
                    dosDate: dosDate,
                    localHeaderOffset: localOffset
                )
            )
        }

        let centralDirOffset = UInt32(truncatingIfNeeded: archive.count)
        for rec in records {
            archive.appendUInt32LE(centralDirHeaderSignature)
            archive.appendUInt16LE(0x0314)
            archive.appendUInt16LE(20)
            archive.appendUInt16LE(utf8FlagBit)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(rec.dosTime)
            archive.appendUInt16LE(rec.dosDate)
            archive.appendUInt32LE(rec.crc)
            archive.appendUInt32LE(rec.size)
            archive.appendUInt32LE(rec.size)
            archive.appendUInt16LE(UInt16(truncatingIfNeeded: rec.nameData.count))
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt16LE(0)
            archive.appendUInt32LE(0x81A4_0000)
            archive.appendUInt32LE(rec.localHeaderOffset)
            archive.append(rec.nameData)
        }
        let centralDirSize = UInt32(truncatingIfNeeded: archive.count) - centralDirOffset

        let entryCount = UInt16(truncatingIfNeeded: records.count)
        archive.appendUInt32LE(endOfCentralDirSignature)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(entryCount)
        archive.appendUInt16LE(entryCount)
        archive.appendUInt32LE(centralDirSize)
        archive.appendUInt32LE(centralDirOffset)
        archive.appendUInt16LE(0)

        return archive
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
        var lines: [String] = [
            "[ti:\(sanitizeLine(track.title))]",
            "[ar:\(sanitizeLine(track.artist))]"
        ]
        if let album = track.album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("[al:\(sanitizeLine(album))]")
        }
        if document.offsetMilliseconds != 0 {
            lines.append("[offset:\(document.offsetMilliseconds)]")
        }
        for line in document.lines {
            let tag = formatLRCTimestamp(line.time)
            lines.append("\(tag)\(line.text)")
            if let trans = line.translation?.trimmingCharacters(in: .whitespacesAndNewlines), !trans.isEmpty {
                lines.append("\(tag)\(trans)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportBundle(
        items: [OfflineBundleTrackInput],
        options: OfflineBundleOptions,
        outputDirectory: URL? = nil,
        bundleCoverData: Data? = nil,
        bundleCoverExtension: String = "jpg",
        now: Date = Date()
    ) throws -> OfflineBundleExportResult {
        guard !items.isEmpty else {
            throw OfflineBundleExportError.emptyTrackList
        }

        let safeBundleName = sanitizeFilename(options.bundleName, maxLength: 60)
        var entries: [ZIPArchiveEntry] = []
        var m3uItems: [(track: Track, relativeAudioPath: String)] = []
        var skippedTracks: [String] = []
        var usedBaseNames: Set<String> = []
        var nextSuffix: [String: Int] = [:]

        var exportedAudioCount = 0
        var exportedLyricCount = 0
        var exportedCoverCount = 0
        var fallbackCover: (data: Data, ext: String)? = bundleCoverData.map { ($0, bundleCoverExtension) }

        let digitWidth = max(2, String(items.count).count)

        for (index, item) in items.enumerated() {
            let audioBytes: Data?
            if let inline = item.audioData, !inline.isEmpty {
                audioBytes = inline
            } else if let url = item.audioFileURL {
                audioBytes = try? Data(contentsOf: url)
            } else {
                audioBytes = nil
            }

            guard let resolvedAudio = audioBytes, !resolvedAudio.isEmpty else {
                skippedTracks.append("\(item.track.artist) - \(item.track.title)")
                continue
            }

            let rawBase = "\(item.track.artist) - \(item.track.title)"
            let numberedPrefix = options.zeroPadTrackNumbers
                ? String(format: "%0\(digitWidth)d - ", index + 1)
                : ""
            let stem = sanitizeFilename("\(numberedPrefix)\(rawBase)", maxLength: 72)
            let key = stem.lowercased()
            var baseName = stem
            if !usedBaseNames.insert(key).inserted {
                var number = nextSuffix[key] ?? 2
                repeat {
                    // Reserve space before truncating, so each collision produces a distinct candidate.
                    let suffix = " (\(number))"
                    baseName = String(stem.prefix(72 - suffix.count)) + suffix
                    number += 1
                } while !usedBaseNames.insert(baseName.lowercased()).inserted
                nextSuffix[key] = number
            }

            let relativeAudioPath = "Tracks/\(baseName).\(item.audioFileExtension)"
            let zipAudioPath = "\(safeBundleName)/\(relativeAudioPath)"
            entries.append(ZIPArchiveEntry(path: zipAudioPath, data: resolvedAudio, modifiedAt: now))
            exportedAudioCount += 1
            m3uItems.append((track: item.track, relativeAudioPath: relativeAudioPath))

            if options.includeLyrics,
               let rawLRC = item.lrcText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawLRC.isEmpty {
                let zipLRCPath = "\(safeBundleName)/Tracks/\(baseName).lrc"
                entries.append(ZIPArchiveEntry(path: zipLRCPath, data: Data(rawLRC.utf8), modifiedAt: now))
                exportedLyricCount += 1
            }

            if options.includeCoverArt, let cover = item.coverData, !cover.isEmpty {
                if fallbackCover == nil {
                    fallbackCover = (cover, item.coverFileExtension)
                }
                let zipCoverPath = "\(safeBundleName)/Covers/\(baseName).\(item.coverFileExtension)"
                entries.append(ZIPArchiveEntry(path: zipCoverPath, data: cover, modifiedAt: now))
                exportedCoverCount += 1
            }
        }

        guard exportedAudioCount > 0 else {
            throw OfflineBundleExportError.noExportableAudioFiles
        }

        if options.includeCoverArt, let mainCover = fallbackCover {
            let ext = mainCover.ext.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
            let safeExt = ext.isEmpty ? "jpg" : ext
            entries.append(
                ZIPArchiveEntry(
                    path: "\(safeBundleName)/cover.\(safeExt)",
                    data: mainCover.data,
                    modifiedAt: now
                )
            )
            if exportedCoverCount == 0 {
                exportedCoverCount = 1
            }
        }

        var m3uRelativePath: String?
        if options.includeM3U8 {
            let m3uText = buildM3U8(playlistName: options.bundleName, items: m3uItems)
            let relPath = "\(safeBundleName)/\(safeBundleName).m3u8"
            entries.insert(
                ZIPArchiveEntry(path: relPath, data: Data(m3uText.utf8), modifiedAt: now),
                at: 0
            )
            m3uRelativePath = relPath
        }

        let zipData = try PureSwiftZIPWriter.buildArchive(entries: entries)
        let targetDir = outputDirectory ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let zipFileName = "\(safeBundleName)-\(formatter.string(from: now)).zip"
        let zipURL = targetDir.appendingPathComponent(zipFileName)
        try zipData.write(to: zipURL, options: .atomic)

        return OfflineBundleExportResult(
            zipURL: zipURL,
            zipByteCount: zipData.count,
            exportedAudioCount: exportedAudioCount,
            exportedLyricCount: exportedLyricCount,
            exportedCoverCount: exportedCoverCount,
            skippedTracks: skippedTracks,
            m3u8RelativePath: m3uRelativePath,
            archiveEntryPaths: entries.map(\.path)
        )
    }

    private static func formatLRCTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "[%02d:%05.2f]", mins, secs)
    }

    private static func sanitizeLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
