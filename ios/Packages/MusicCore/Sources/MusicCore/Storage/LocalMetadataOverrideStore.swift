import CryptoKit
import Foundation

public struct LocalTrackMetadataOverride: Codable, Equatable, Sendable {
    public let title: String?
    public let artist: String?
    public let album: String?
    public let artworkFileName: String?
    public let updatedAt: Date

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        artworkFileName: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkFileName = artworkFileName
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        title == nil && artist == nil && album == nil && artworkFileName == nil
    }
}

public enum LocalMetadataOverrideError: Error, LocalizedError, Equatable, Sendable {
    case nonLocalTrack
    case invalidArtworkData

    public var errorDescription: String? {
        switch self {
        case .nonLocalTrack:
            return "仅支持为本地音频自定义标签与封面"
        case .invalidArtworkData:
            return "封面图片数据无效或过大"
        }
    }
}

/// Persists non-destructive local track title/artist/album/cover overrides without mutating original audio files.
public final class LocalMetadataOverrideStore: @unchecked Sendable {
    public static let maxCoverBytes = 2 * 1024 * 1024

    private let directory: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var overridesByKey: [String: LocalTrackMetadataOverride] = [:]

    public init(directory: URL) {
        self.directory = directory
        self.indexURL = directory.appendingPathComponent("metadata-overrides.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.overridesByKey = Self.loadIndex(from: indexURL)
    }

    public func override(for track: Track) -> LocalTrackMetadataOverride? {
        let key = Self.trackKey(track)
        return lock.withLock { overridesByKey[key] }
    }

    public func hasOverride(for track: Track) -> Bool {
        override(for: track) != nil
    }

    public func artworkURL(for override: LocalTrackMetadataOverride) -> URL? {
        guard let fileName = override.artworkFileName, Self.isSafeArtworkFileName(fileName) else {
            return nil
        }
        let url = directory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func applyOverride(to track: Track) -> Track {
        guard track.sourceKind == .local, let ov = override(for: track) else {
            return track
        }
        let resolvedTitle = ov.title ?? track.title
        let resolvedArtist = ov.artist ?? track.artist
        let resolvedAlbum = ov.album ?? track.album
        let resolvedArtwork = artworkURL(for: ov) ?? track.artworkURL

        return Track(
            id: track.id,
            sourceId: track.sourceId,
            sourceKind: track.sourceKind,
            platformCode: track.platformCode,
            title: resolvedTitle,
            artist: resolvedArtist,
            album: resolvedAlbum,
            artworkURL: resolvedArtwork,
            duration: track.duration,
            rawPayload: track.rawPayload
        )
    }

    @discardableResult
    public func saveOverride(
        title: String?,
        artist: String?,
        album: String?,
        artworkJPEGData: Data? = nil,
        clearCustomArtwork: Bool = false,
        for track: Track
    ) throws -> LocalTrackMetadataOverride {
        guard track.sourceKind == .local else {
            throw LocalMetadataOverrideError.nonLocalTrack
        }

        let key = Self.trackKey(track)
        let cleanTitle = Self.cleanField(title)
        let cleanArtist = Self.cleanField(artist)
        let cleanAlbum = Self.cleanField(album)

        if let artworkJPEGData, (artworkJPEGData.isEmpty || artworkJPEGData.count > Self.maxCoverBytes) {
            throw LocalMetadataOverrideError.invalidArtworkData
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        return try lock.withLock {
            let existing = overridesByKey[key]
            var nextArtworkFileName = existing?.artworkFileName

            if clearCustomArtwork {
                if let old = nextArtworkFileName, Self.isSafeArtworkFileName(old) {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
                }
                nextArtworkFileName = nil
            }

            if let artworkJPEGData {
                let oldFile = nextArtworkFileName
                let stamp = Int(Date().timeIntervalSince1970 * 1000)
                let fileName = "cover-\(Self.hashedPrefix(for: key))-\(stamp).jpg"
                let destURL = directory.appendingPathComponent(fileName)
                try artworkJPEGData.write(to: destURL, options: .atomic)
                if let oldFile, oldFile != fileName, Self.isSafeArtworkFileName(oldFile) {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(oldFile))
                }
                nextArtworkFileName = fileName
            }

            let record = LocalTrackMetadataOverride(
                title: cleanTitle,
                artist: cleanArtist,
                album: cleanAlbum,
                artworkFileName: nextArtworkFileName,
                updatedAt: Date()
            )

            if record.isEmpty {
                overridesByKey.removeValue(forKey: key)
            } else {
                overridesByKey[key] = record
            }
            try persistIndexLocked()
            return record
        }
    }

    public func removeOverride(for track: Track) {
        let key = Self.trackKey(track)
        lock.withLock {
            if let existing = overridesByKey.removeValue(forKey: key),
               let fileName = existing.artworkFileName,
               Self.isSafeArtworkFileName(fileName) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
            }
            try? persistIndexLocked()
        }
    }

    // MARK: - Helpers

    public static func isSafeArtworkFileName(_ fileName: String) -> Bool {
        guard !fileName.isEmpty,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              !fileName.contains(".."),
              fileName.hasPrefix("cover-"),
              fileName.hasSuffix(".jpg") else {
            return false
        }
        return true
    }

    private func persistIndexLocked() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(overridesByKey)
        try data.write(to: indexURL, options: .atomic)
    }

    private static func loadIndex(from url: URL) -> [String: LocalTrackMetadataOverride] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: LocalTrackMetadataOverride].self, from: data)) ?? [:]
    }

    private static func cleanField(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    private static func hashedPrefix(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
