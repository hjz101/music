import AVFoundation
import Foundation
import Observation
import SwiftData

public enum LocalLibraryError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedAudioFormat
    case bookmarkStale
    case downloadingFromICloud
    case fileUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedAudioFormat:
            return "不支持的本地音频格式"
        case .bookmarkStale:
            return "本地文件授权已失效，请重新导入"
        case .downloadingFromICloud:
            return "正在从 iCloud 下载音频文件，请稍后重试"
        case .fileUnavailable:
            return "本地音频文件不可用或已被移动"
        }
    }
}

public struct LocalAudioMetadata: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String?
    public let duration: TimeInterval?
    public let artworkData: Data?

    public init(
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = nil,
        artworkData: Data? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkData = artworkData
    }
}

public protocol AudioMetadataReader: Sendable {
    func readMetadata(from url: URL) async -> LocalAudioMetadata
}

public final class AVFoundationMetadataReader: AudioMetadataReader {
    public init() {}

    public func readMetadata(from url: URL) async -> LocalAudioMetadata {
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let asset = AVURLAsset(url: url)

        var title = fallbackTitle
        var artist = "未知歌手"
        var album: String?
        var artworkData: Data?
        var duration: TimeInterval?

        if let cmDuration = try? await asset.load(.duration), cmDuration.isNumeric {
            let seconds = cmDuration.seconds
            if seconds.isFinite, seconds > 0 {
                duration = seconds
            }
        }

        if let items = try? await asset.load(.commonMetadata) {
            for item in items {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let value = try? await item.load(.stringValue),
                       !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        title = value
                    }
                case .commonKeyArtist:
                    if let value = try? await item.load(.stringValue),
                       !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        artist = value
                    }
                case .commonKeyAlbumName:
                    if let value = try? await item.load(.stringValue),
                       !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        album = value
                    }
                case .commonKeyArtwork:
                    if artworkData == nil, let data = try? await item.load(.dataValue), !data.isEmpty {
                        artworkData = data
                    }
                default:
                    break
                }
            }
        }

        if ExtendedFormatHeaderParser.isExtendedFormatExtension(url.pathExtension),
           let extMeta = ExtendedFormatHeaderParser.parse(url: url) {
            if title == fallbackTitle, let parsedTitle = extMeta.title, !parsedTitle.isEmpty {
                title = parsedTitle
            }
            if artist == "未知歌手", let parsedArtist = extMeta.artist, !parsedArtist.isEmpty {
                artist = parsedArtist
            }
            if album == nil, let parsedAlbum = extMeta.album, !parsedAlbum.isEmpty {
                album = parsedAlbum
            }
            if duration == nil, let parsedDuration = extMeta.durationSeconds, parsedDuration > 0 {
                duration = parsedDuration
            }
        }

        return LocalAudioMetadata(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkData: artworkData
        )
    }
}

public protocol UbiquitousFileChecker: Sendable {
    /// Returns `true` when the file is locally readable; triggers an iCloud download and returns `false` when evicted.
    func ensureLocalOrTriggerDownload(url: URL) throws -> Bool
    /// Non-downloading inspection used while listing/scanning folders so evicted iCloud files aren't implicitly fetched.
    func isEvictedICloudItem(url: URL) -> Bool
}

public extension UbiquitousFileChecker {
    func isEvictedICloudItem(url: URL) -> Bool { false }
}

public final class FileManagerUbiquitousChecker: UbiquitousFileChecker {
    public init() {}

    public func isEvictedICloudItem(url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]) else {
            return false
        }
        return values.isUbiquitousItem == true
            && values.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    public func ensureLocalOrTriggerDownload(url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ])
        guard values.isUbiquitousItem == true else {
            return true
        }
        if values.ubiquitousItemDownloadingStatus == .notDownloaded {
            guard !AppExperienceModesStore.isOffline else { throw LocalLibraryError.fileUnavailable }
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            return false
        }
        return true
    }
}

/// Holds security-scoped access for the active local URL so deallocation always releases it.
private final class SecurityScopeHolder: @unchecked Sendable {
    private var activeURL: URL?

    func replace(with newURL: URL?) {
        let old = activeURL
        activeURL = newURL
        if let old {
            old.stopAccessingSecurityScopedResource()
        }
    }

    deinit {
        if let old = activeURL {
            old.stopAccessingSecurityScopedResource()
        }
    }
}

@Observable
@MainActor
public final class LocalLibraryManager {
    public nonisolated static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "alac", "wav", "aiff", "aif",
        "opus", "ogg", "wv", "ape", "dsf", "dff"
    ]

    public private(set) var singleTracks: [Track] = []
    public private(set) var folders: [LocalFolderRecord] = []
    public private(set) var folderTracksById: [String: [Track]] = [:]
    public private(set) var allTracks: [Track] = []
    public var onTracksChanged: (@MainActor () -> Void)?

    private let modelContext: ModelContext
    private let artworkDirectory: URL
    private let metadataReader: AudioMetadataReader
    private let ubiquitousChecker: UbiquitousFileChecker
    private let metadataOverrideStore: LocalMetadataOverrideStore?
    private let scopeHolder = SecurityScopeHolder()
    private var trackRecordsById: [String: LocalTrackRecord] = [:]
    private var baseFolderTracksById: [String: [Track]] = [:]

    public init(
        modelContext: ModelContext,
        artworkDirectory: URL,
        metadataReader: AudioMetadataReader = AVFoundationMetadataReader(),
        ubiquitousChecker: UbiquitousFileChecker = FileManagerUbiquitousChecker(),
        metadataOverrideStore: LocalMetadataOverrideStore? = nil
    ) {
        self.modelContext = modelContext
        self.artworkDirectory = artworkDirectory
        self.metadataReader = metadataReader
        self.ubiquitousChecker = ubiquitousChecker
        self.metadataOverrideStore = metadataOverrideStore

        try? FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        reloadRecords()
    }

    /// Re-applies local metadata/cover overrides to all in-memory single & folder tracks without re-scanning disk.
    public func reapplyMetadataOverrides() {
        let singleDesc = FetchDescriptor<LocalTrackRecord>(
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        let fetchedTracks = (try? modelContext.fetch(singleDesc)) ?? []
        trackRecordsById = Dictionary(uniqueKeysWithValues: fetchedTracks.map { ($0.trackId, $0) })
        singleTracks = fetchedTracks.map { makeTrack(from: $0) }

        for (folderId, baseTracks) in baseFolderTracksById {
            folderTracksById[folderId] = baseTracks.map { applyMetadataOverride($0) }
        }
        rebuildAllTracks()
        onTracksChanged?()
    }

    /// Returns the unmodified base track metadata before any custom override is applied.
    public func baseTrack(for track: Track) -> Track {
        if track.sourceId == "local.single", let record = trackRecordsById[track.id] {
            return makeBaseSingleTrack(from: record)
        }
        if let folderId = track.rawPayload?["folderId"]?.stringValue,
           let base = baseFolderTracksById[folderId]?.first(where: { $0.id == track.id }) {
            return base
        }
        return track
    }

    /// Resolves unmodified base metadata, reading embedded audio tags transiently for unindexed folder tracks.
    public func resolveBaseTrack(for track: Track) async -> Track {
        if track.sourceId == "local.single", let record = trackRecordsById[track.id] {
            return makeBaseSingleTrack(from: record)
        }
        if let folderId = track.rawPayload?["folderId"]?.stringValue {
            if let cached = baseFolderTracksById[folderId]?.first(where: { $0.id == track.id }) {
                return cached
            }
            if let relPath = track.rawPayload?["relativePath"]?.stringValue,
               let metadata: LocalAudioMetadata = try? await withTransientLocalURL(for: track, { url in
                   await self.readMetadataSafely(from: url)
               }) {
                let rebuilt = makeFolderTrack(folderId: folderId, relativePath: relPath, metadata: metadata)
                var list = baseFolderTracksById[folderId] ?? []
                list.removeAll { $0.id == rebuilt.id }
                list.append(rebuilt)
                baseFolderTracksById[folderId] = list
                return rebuilt
            }
        }
        return track
    }

    public func importFile(url: URL) async throws -> Track {
        let ext = url.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            throw LocalLibraryError.unsupportedAudioFormat
        }

        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        let bookmark = try Self.makeBookmark(for: url)
        let rawMetadata = await metadataReader.readMetadata(from: url)
        let metadata = Self.enrichWithExtendedFormatMetadataIfNeeded(url: url, metadata: rawMetadata)

        let trackId = UUID().uuidString
        var artworkFileName: String?
        if let artData = metadata.artworkData, !artData.isEmpty {
            let fileName = "\(trackId).img"
            let dest = artworkDirectory.appendingPathComponent(fileName)
            try FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
            try artData.write(to: dest, options: .atomic)
            artworkFileName = fileName
        }

        let record = LocalTrackRecord(
            trackId: trackId,
            bookmarkData: bookmark,
            title: metadata.title,
            artist: metadata.artist,
            album: metadata.album,
            duration: metadata.duration,
            artworkFileName: artworkFileName
        )
        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            if let fileName = artworkFileName {
                try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(fileName))
            }
            throw error
        }

        reloadRecords()
        return makeTrack(from: record)
    }

    public func importFolder(url: URL) async throws -> LocalFolderRecord {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }

        let (bookmark, folderName, accessibleURL): (Data, String, URL) = try Self.coordinatedRead(at: url) { coordURL in
            let values = try? coordURL.resourceValues(forKeys: [.isDirectoryKey])
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: coordURL.path, isDirectory: &isDir)
            guard values?.isDirectory == true || (exists && isDir.boolValue) || coordURL.hasDirectoryPath else {
                throw LocalLibraryError.fileUnavailable
            }

            let data = try Self.makeBookmark(for: coordURL)
            let name = coordURL.lastPathComponent.isEmpty ? "本地文件夹" : coordURL.lastPathComponent
            return (data, name, coordURL)
        }

        let record = LocalFolderRecord(
            name: folderName,
            bookmarkData: bookmark,
            lastScannedAt: Date()
        )
        modelContext.insert(record)
        try modelContext.save()

        reloadRecords()
        let scanned = await scanFolderRecursive(folderId: record.folderId, rootURL: accessibleURL)
        baseFolderTracksById[record.folderId] = scanned
        folderTracksById[record.folderId] = scanned.map { applyMetadataOverride($0) }
        rebuildAllTracks()
        onTracksChanged?()
        return record
    }

    public func refreshFolders() async {
        reloadRecords()
        let snapshotFolders = folders
        for folder in snapshotFolders {
            guard folders.contains(where: { $0.folderId == folder.folderId }) else {
                continue
            }
            guard let resolved = try? Self.resolveBookmark(folder.bookmarkData) else {
                continue
            }
            let didStart = resolved.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolved.url.stopAccessingSecurityScopedResource() } }

            let scanned = await scanFolderRecursive(
                folderId: folder.folderId,
                rootURL: resolved.url
            )
            // Re-verify the folder was not deleted while scanning asynchronously.
            guard folders.contains(where: { $0.folderId == folder.folderId }) else {
                continue
            }
            if resolved.isStale, let refreshed = try? Self.makeBookmark(for: resolved.url) {
                folder.bookmarkData = refreshed
            }
            folder.lastScannedAt = Date()
            baseFolderTracksById[folder.folderId] = scanned
            folderTracksById[folder.folderId] = scanned.map { applyMetadataOverride($0) }
            metadataOverrideStore?.pruneOverrides(
                forSourceId: "local.folder.\(folder.folderId)",
                keepingTrackIds: Set(scanned.map(\.id))
            )
        }
        try? modelContext.save()
        rebuildAllTracks()
        onTracksChanged?()
    }

    public func browseFolder(folderId: String, subpath: String?) async throws -> [BrowseItem] {
        guard let folder = folders.first(where: { $0.folderId == folderId }) else {
            throw LocalLibraryError.fileUnavailable
        }
        let resolved: (url: URL, isStale: Bool)
        do {
            resolved = try Self.resolveBookmark(folder.bookmarkData)
        } catch {
            throw LocalLibraryError.bookmarkStale
        }

        let didStart = resolved.url.startAccessingSecurityScopedResource()
        defer { if didStart { resolved.url.stopAccessingSecurityScopedResource() } }

        if resolved.isStale, let refreshed = try? Self.makeBookmark(for: resolved.url) {
            folder.bookmarkData = refreshed
            try? modelContext.save()
        }

        let targetDir = try Self.safeDescendantURL(root: resolved.url, relativePath: subpath)
        let children: [URL]
        do {
            children = try Self.coordinatedRead(at: targetDir) { coordDir in
                try FileManager.default.contentsOfDirectory(
                    at: coordDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
            }
        } catch {
            throw LocalLibraryError.fileUnavailable
        }

        var directories: [BrowseItem] = []
        var tracks: [BrowseItem] = []

        for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let relPath = Self.relativePath(of: child, from: resolved.url)
            if isDir {
                directories.append(.directory(id: "\(folderId)::\(relPath)", name: child.lastPathComponent, path: relPath))
            } else if Self.supportedExtensions.contains(child.pathExtension.lowercased()) {
                let metadata = await readMetadataSafely(from: child)
                let base = makeFolderTrack(
                    folderId: folderId,
                    relativePath: relPath,
                    metadata: metadata
                )
                var existingBase = baseFolderTracksById[folderId] ?? []
                if let idx = existingBase.firstIndex(where: { $0.id == base.id }) {
                    existingBase[idx] = base
                } else {
                    existingBase.append(base)
                }
                baseFolderTracksById[folderId] = existingBase
                tracks.append(.track(applyMetadataOverride(base)))
            }
        }

        return directories + tracks
    }

    public func resolveLocalMediaSource(for track: Track) throws -> ResolvedMediaSource {
        guard track.sourceKind == .local else {
            throw LocalLibraryError.fileUnavailable
        }

        if let record = trackRecordsById[track.id] {
            let resolved: (url: URL, isStale: Bool)
            do {
                resolved = try Self.resolveBookmark(record.bookmarkData)
            } catch {
                scopeHolder.replace(with: nil)
                throw LocalLibraryError.bookmarkStale
            }

            let didStart = resolved.url.startAccessingSecurityScopedResource()
            do {
                if resolved.isStale, let refreshed = try? Self.makeBookmark(for: resolved.url) {
                    record.bookmarkData = refreshed
                    try? modelContext.save()
                }
                let isLocal = try ubiquitousChecker.ensureLocalOrTriggerDownload(url: resolved.url)
                guard isLocal else {
                    if didStart { resolved.url.stopAccessingSecurityScopedResource() }
                    scopeHolder.replace(with: nil)
                    throw LocalLibraryError.downloadingFromICloud
                }
                guard FileManager.default.fileExists(atPath: resolved.url.path) else {
                    if didStart { resolved.url.stopAccessingSecurityScopedResource() }
                    scopeHolder.replace(with: nil)
                    throw LocalLibraryError.fileUnavailable
                }
                let playableURL = try Self.preparePlayableLocalURL(
                    for: resolved.url,
                    dsdOptions: LosslessDecoderConfigStore.shared.currentDecodeOptions
                )
                scopeHolder.replace(with: didStart ? resolved.url : nil)
                return ResolvedMediaSource(
                    url: playableURL,
                    headers: [:],
                    quality: Self.inferredQuality(for: resolved.url),
                    isLocalFile: true,
                    resolverId: "local"
                )
            } catch let error as LocalLibraryError {
                throw error
            } catch let error as ExtendedAudioFormatError {
                if didStart { resolved.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw error
            } catch let error as NativeLosslessDecoderError {
                if didStart { resolved.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw error
            } catch {
                if didStart { resolved.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw LocalLibraryError.fileUnavailable
            }
        }

        if let folderId = track.rawPayload?["folderId"]?.stringValue,
           let relPath = track.rawPayload?["relativePath"]?.stringValue,
           let folder = folders.first(where: { $0.folderId == folderId }) {
            let resolvedFolder: (url: URL, isStale: Bool)
            do {
                resolvedFolder = try Self.resolveBookmark(folder.bookmarkData)
            } catch {
                scopeHolder.replace(with: nil)
                throw LocalLibraryError.bookmarkStale
            }

            let didStart = resolvedFolder.url.startAccessingSecurityScopedResource()
            do {
                if resolvedFolder.isStale, let refreshed = try? Self.makeBookmark(for: resolvedFolder.url) {
                    folder.bookmarkData = refreshed
                    try? modelContext.save()
                }
                let fileURL = try Self.safeDescendantURL(root: resolvedFolder.url, relativePath: relPath)
                let isLocal = try ubiquitousChecker.ensureLocalOrTriggerDownload(url: fileURL)
                guard isLocal else {
                    if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() }
                    scopeHolder.replace(with: nil)
                    throw LocalLibraryError.downloadingFromICloud
                }
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() }
                    scopeHolder.replace(with: nil)
                    throw LocalLibraryError.fileUnavailable
                }
                let playableURL = try Self.preparePlayableLocalURL(
                    for: fileURL,
                    dsdOptions: LosslessDecoderConfigStore.shared.currentDecodeOptions
                )
                scopeHolder.replace(with: didStart ? resolvedFolder.url : nil)
                return ResolvedMediaSource(
                    url: playableURL,
                    headers: [:],
                    quality: Self.inferredQuality(for: fileURL),
                    isLocalFile: true,
                    resolverId: "local"
                )
            } catch let error as LocalLibraryError {
                throw error
            } catch let error as ExtendedAudioFormatError {
                if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw error
            } catch let error as NativeLosslessDecoderError {
                if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw error
            } catch {
                if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() }
                scopeHolder.replace(with: nil)
                throw LocalLibraryError.fileUnavailable
            }
        }

        scopeHolder.replace(with: nil)
        throw LocalLibraryError.fileUnavailable
    }

    /// Resolves a local track strictly if its underlying file lives inside the app sandbox
    /// (e.g., Wi-Fi transferred or imported copies) without touching the active external security scope.
    /// Safe to invoke for background gapless preloading of the next track.
    public func resolveSandboxLocalMediaForPreload(for track: Track) -> ResolvedMediaSource? {
        guard track.sourceKind == .local else { return nil }
        let homePath = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path
        let candidateURL: URL?
        if let record = trackRecordsById[track.id],
           let resolved = try? Self.resolveBookmark(record.bookmarkData) {
            candidateURL = resolved.url
        } else if let folderId = track.rawPayload?["folderId"]?.stringValue,
                  let relPath = track.rawPayload?["relativePath"]?.stringValue,
                  let folder = folders.first(where: { $0.folderId == folderId }),
                  let resolvedFolder = try? Self.resolveBookmark(folder.bookmarkData),
                  let fileURL = try? Self.safeDescendantURL(root: resolvedFolder.url, relativePath: relPath) {
            candidateURL = fileURL
        } else {
            candidateURL = nil
        }
        guard let url = candidateURL else { return nil }
        let standardized = url.standardizedFileURL.path
        guard standardized.hasPrefix(homePath),
              FileManager.default.fileExists(atPath: standardized) else {
            return nil
        }
        // Soft-decoded or server-transcode formats should resolve through the main path rather than passing raw unplayable files to AVPlayer preload.
        let ext = url.pathExtension.lowercased()
        if NativeDSDDecoder.isDSDExtension(ext) || ext == "wv" || ext == "ape" || ext == "opus" || ext == "ogg" {
            return nil
        }
        return ResolvedMediaSource(
            url: url,
            headers: [:],
            quality: Self.inferredQuality(for: url),
            isLocalFile: true,
            resolverId: "local"
        )
    }

    /// Executes an async file mutation (such as AudioTagWriter) on a local track's real disk URL
    /// while properly balancing security-scoped resource access.
    public func withLocalFileURL(for track: Track, body: (URL) async throws -> Void) async throws {
        guard track.sourceKind == .local else {
            throw LocalLibraryError.fileUnavailable
        }
        if let record = trackRecordsById[track.id] {
            let resolved = try Self.resolveBookmark(record.bookmarkData)
            let didStart = resolved.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolved.url.stopAccessingSecurityScopedResource() } }
            try await body(resolved.url)
            return
        }
        if let folderId = track.rawPayload?["folderId"]?.stringValue,
           let relPath = track.rawPayload?["relativePath"]?.stringValue,
           let folder = folders.first(where: { $0.folderId == folderId }) {
            let resolvedFolder = try Self.resolveBookmark(folder.bookmarkData)
            let didStart = resolvedFolder.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() } }
            let fileURL = try Self.safeDescendantURL(root: resolvedFolder.url, relativePath: relPath)
            try await body(fileURL)
            return
        }
        throw LocalLibraryError.fileUnavailable
    }

    /// Safely organizes sandbox-owned local single tracks into `Organized/<Artist>/<Album>/<Filename>`
    /// and updates their bookmarks in SwiftData. External user folders outside the sandbox are left untouched.
    public func organizeSandboxFilesByArtistAlbum() -> Int {
        let homePath = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: homePath, isDirectory: true).appendingPathComponent("Documents", isDirectory: true)
        let organizedRoot = docsDir.appendingPathComponent("OrganizedMusic", isDirectory: true)
        var movedCount = 0

        func sanitize(_ raw: String, fallback: String) -> String {
            let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
            let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? fallback : String(cleaned.prefix(50))
        }

        for record in trackRecordsById.values {
            guard let resolved = try? Self.resolveBookmark(record.bookmarkData) else { continue }
            let srcURL = resolved.url
            guard srcURL.standardizedFileURL.path.hasPrefix(homePath),
                  FileManager.default.fileExists(atPath: srcURL.path) else {
                continue
            }
            let track = applyMetadataOverride(makeBaseSingleTrack(from: record))
            let artistDir = sanitize(track.artist, fallback: "未知歌手")
            let albumDir = sanitize(track.album ?? "", fallback: "单曲")
            let destDir = organizedRoot
                .appendingPathComponent(artistDir, isDirectory: true)
                .appendingPathComponent(albumDir, isDirectory: true)
            let destURL = destDir.appendingPathComponent(srcURL.lastPathComponent)
            if srcURL.standardizedFileURL == destURL.standardizedFileURL {
                continue
            }
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: destURL.path) { continue }
                try FileManager.default.moveItem(at: srcURL, to: destURL)
                if let newBookmark = try? Self.makeBookmark(for: destURL) {
                    record.bookmarkData = newBookmark
                    movedCount += 1
                }
            } catch {
                continue
            }
        }
        if movedCount > 0 {
            try? modelContext.save()
        }
        return movedCount
    }

    public func removeTrack(id: String) throws {
        guard let record = trackRecordsById[id] else { return }
        let base = makeBaseSingleTrack(from: record)
        let managedWiFiFileURL = Self.managedWiFiImportURL(forBookmark: record.bookmarkData)
        if let fileName = record.artworkFileName {
            try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(fileName))
        }
        modelContext.delete(record)
        try modelContext.save()
        metadataOverrideStore?.removeOverride(for: base)
        if let managedURL = managedWiFiFileURL {
            Self.cleanupManagedWiFiImport(fileURL: managedURL)
        }
        reloadRecords()
    }

    private static func managedWiFiImportURL(forBookmark bookmarkData: Data) -> URL? {
        guard let resolved = try? resolveBookmark(bookmarkData).url.standardizedFileURL,
              let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        for folderName in ["WiFiImports", "TranscodedAAC", "ShareImports"] {
            let root = supportDir.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL.path
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if resolved.path.hasPrefix(prefix) {
                return resolved
            }
        }
        return nil
    }

    private static func cleanupManagedWiFiImport(fileURL: URL) {
        try? FileManager.default.removeItem(at: fileURL)
        let parent = fileURL.deletingLastPathComponent()
        if parent.lastPathComponent != "WiFiImports"
            && parent.lastPathComponent != "TranscodedAAC"
            && parent.lastPathComponent != "ShareImports",
           let contents = try? FileManager.default.contentsOfDirectory(atPath: parent.path),
           contents.isEmpty {
            try? FileManager.default.removeItem(at: parent)
        }
    }

    /// Scans local tracks for lossless files off the main actor so large/iCloud libraries never block UI.
    public func losslessSingleTrackCandidatesAsync() async -> [(track: Track, fileSizeBytes: Int64, fileExtension: String)] {
        let snapshots: [(track: Track, bookmark: Data)] = singleTracks.compactMap { track in
            guard let record = trackRecordsById[track.id] else { return nil }
            return (track, record.bookmarkData)
        }
        return await Task.detached(priority: .userInitiated) {
            var result: [(Track, Int64, String)] = []
            for item in snapshots {
                if Task.isCancelled { return [] }
                guard let resolved = try? Self.resolveBookmark(item.bookmark) else { continue }
                let accessed = resolved.url.startAccessingSecurityScopedResource()
                defer { if accessed { resolved.url.stopAccessingSecurityScopedResource() } }
                let ext = resolved.url.pathExtension.lowercased()
                guard LocalAudioTranscoder.isLosslessExtension(ext) else { continue }
                let size = Int64((try? resolved.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                if size > 0 {
                    result.append((item.track, size, ext))
                }
            }
            return result.sorted { $0.1 > $1.1 }
        }.value
    }

    /// Transcodes a local lossless track into a compact AAC `.m4a`, imports it, copies metadata & custom cover overrides,
    /// and returns the effective overridden track. Caller should migrate references BEFORE removing the original track.
    public func transcodeLosslessTrackToAAC(
        _ track: Track,
        outputDirectory: URL,
        removeOriginalSingle: Bool = false
    ) async throws -> (newTrack: Track, transcodeResult: LocalTranscodeResult) {
        let transcodeResult: LocalTranscodeResult = try await withTransientLocalURL(for: track) { url in
            try await LocalAudioTranscoder.transcodeToM4A(
                sourceURL: url,
                outputDirectory: outputDirectory,
                baseFileName: track.title
            )
        }
        do {
            try Task.checkCancellation()
        } catch {
            Self.cleanupManagedWiFiImport(fileURL: transcodeResult.outputURL)
            throw error
        }
        let imported: Track
        do {
            imported = try await importFile(url: transcodeResult.outputURL)
        } catch {
            Self.cleanupManagedWiFiImport(fileURL: transcodeResult.outputURL)
            throw error
        }
        if let oldOverride = metadataOverrideStore?.override(for: track), !oldOverride.isEmpty {
            let coverData: Data?
            if let coverURL = metadataOverrideStore?.artworkURL(for: oldOverride) {
                coverData = try? Data(contentsOf: coverURL)
            } else {
                coverData = nil
            }
            _ = try? metadataOverrideStore?.saveOverride(
                title: oldOverride.title,
                artist: oldOverride.artist,
                album: oldOverride.album,
                artworkJPEGData: coverData,
                for: imported
            )
            reapplyMetadataOverrides()
        }
        let effectiveNewTrack = applyMetadataOverride(imported)
        if removeOriginalSingle && track.sourceId == "local.single" {
            try? removeTrack(id: track.id)
        }
        return (effectiveNewTrack, transcodeResult)
    }

    public func removeFolder(id: String) throws {
        guard let folder = folders.first(where: { $0.folderId == id }) else { return }
        modelContext.delete(folder)
        try modelContext.save()
        metadataOverrideStore?.removeOverrides(forSourceId: "local.folder.\(id)")
        baseFolderTracksById.removeValue(forKey: id)
        folderTracksById.removeValue(forKey: id)
        reloadRecords()
    }

    public struct LocalAuditResult: Equatable, Sendable {
        public let removedMissing: Int
        public let removedDuplicates: Int

        public init(removedMissing: Int, removedDuplicates: Int) {
            self.removedMissing = removedMissing
            self.removedDuplicates = removedDuplicates
        }
    }

    /// Scans imported single-track records, removing stale/missing files (preserving evicted iCloud items) and duplicates.
    @discardableResult
    public func auditAndCleanSingleTracks() -> LocalAuditResult {
        let descriptor = FetchDescriptor<LocalTrackRecord>(
            sortBy: [SortDescriptor(\.addedAt, order: .forward)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        guard !records.isEmpty else {
            return LocalAuditResult(removedMissing: 0, removedDuplicates: 0)
        }

        var seenPaths: Set<String> = []
        var removedMissing = 0
        var removedDuplicates = 0
        var refreshedBookmarks = false
        var artworkToClean: [String] = []
        var removedTracksForOverrideCleanup: [Track] = []

        for record in records {
            guard var resolved = try? Self.resolveBookmark(record.bookmarkData) else {
                removedTracksForOverrideCleanup.append(makeBaseSingleTrack(from: record))
                modelContext.delete(record)
                if let art = record.artworkFileName { artworkToClean.append(art) }
                removedMissing += 1
                continue
            }
            let didStart = resolved.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolved.url.stopAccessingSecurityScopedResource() } }

            resolved.url.removeAllCachedResourceValues()
            let promisedReachable = (try? resolved.url.checkPromisedItemIsReachable()) ?? false
            let isEvictedICloud = ubiquitousChecker.isEvictedICloudItem(url: resolved.url)
            let existsLocally = FileManager.default.fileExists(atPath: resolved.url.path)
            if !promisedReachable && !isEvictedICloud && !existsLocally {
                removedTracksForOverrideCleanup.append(makeBaseSingleTrack(from: record))
                modelContext.delete(record)
                if let art = record.artworkFileName { artworkToClean.append(art) }
                removedMissing += 1
                continue
            }

            if resolved.isStale, let fresh = try? Self.makeBookmark(for: resolved.url) {
                record.bookmarkData = fresh
                refreshedBookmarks = true
            }

            let canonicalPath = resolved.url.standardizedFileURL.resolvingSymlinksInPath().path
            if !seenPaths.insert(canonicalPath).inserted {
                removedTracksForOverrideCleanup.append(makeBaseSingleTrack(from: record))
                modelContext.delete(record)
                if let art = record.artworkFileName { artworkToClean.append(art) }
                removedDuplicates += 1
            }
        }

        if removedMissing > 0 || removedDuplicates > 0 || refreshedBookmarks {
            if (try? modelContext.save()) != nil {
                for art in artworkToClean {
                    try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(art))
                }
                for removedTrack in removedTracksForOverrideCleanup {
                    metadataOverrideStore?.removeOverride(for: removedTrack)
                }
                reloadRecords()
            } else {
                modelContext.rollback()
                return LocalAuditResult(removedMissing: 0, removedDuplicates: 0)
            }
        }
        return LocalAuditResult(removedMissing: removedMissing, removedDuplicates: removedDuplicates)
    }

    public func releaseActiveScopedAccess() {
        scopeHolder.replace(with: nil)
    }

    /// Resolves a local track's URL transiently without mutating `scopeHolder` (safe during active playback of another track).
    /// Only explicit user actions should request an iCloud download. Scans must remain passive.
    public func withTransientLocalURL<T>(
        for track: Track, downloadIfNeeded: Bool = false, _ body: (URL) async throws -> T
    ) async throws -> T {
        func checkAvailability(_ url: URL) throws {
            if AppExperienceModesStore.isOffline && ubiquitousChecker.isEvictedICloudItem(url: url) { throw LocalLibraryError.fileUnavailable }
            if downloadIfNeeded, try !ubiquitousChecker.ensureLocalOrTriggerDownload(url: url) {
                throw LocalLibraryError.downloadingFromICloud
            }
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw LocalLibraryError.fileUnavailable
            }
        }

        if let record = trackRecordsById[track.id] {
            let resolved: (url: URL, isStale: Bool)
            do {
                resolved = try Self.resolveBookmark(record.bookmarkData)
            } catch {
                throw LocalLibraryError.bookmarkStale
            }
            let didStart = resolved.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolved.url.stopAccessingSecurityScopedResource() } }
            try checkAvailability(resolved.url)
            return try await body(resolved.url)
        }

        if let folderId = track.rawPayload?["folderId"]?.stringValue,
           let relPath = track.rawPayload?["relativePath"]?.stringValue,
           let folder = folders.first(where: { $0.folderId == folderId }) {
            let resolvedFolder: (url: URL, isStale: Bool)
            do {
                resolvedFolder = try Self.resolveBookmark(folder.bookmarkData)
            } catch {
                throw LocalLibraryError.bookmarkStale
            }
            let didStart = resolvedFolder.url.startAccessingSecurityScopedResource()
            defer { if didStart { resolvedFolder.url.stopAccessingSecurityScopedResource() } }
            let fileURL = try Self.safeDescendantURL(root: resolvedFolder.url, relativePath: relPath)
            try checkAvailability(fileURL)
            return try await body(fileURL)
        }

        throw LocalLibraryError.fileUnavailable
    }

    public func inspectAudioInfo(for track: Track) async -> AudioTechnicalInfo? {
        try? await withTransientLocalURL(for: track) { url in
            let info = await AudioFileInfoReader.inspect(url: url)
            if info.sampleRateHz == nil {
                let ext = url.pathExtension.lowercased()
                if NativeDSDDecoder.isDSDExtension(ext),
                   let dsdMeta = NativeDSDDecoder.inspectDSD(fileURL: url) {
                    let bitrateKbps = Double(dsdMeta.sampleRate * dsdMeta.channels) / 1000.0
                    return AudioTechnicalInfo(
                        codec: dsdMeta.formatDisplayName,
                        sampleRateHz: Double(dsdMeta.sampleRate),
                        bitrateKbps: bitrateKbps,
                        channelCount: dsdMeta.channels,
                        fileSizeBytes: info.fileSizeBytes,
                        fileExtension: info.fileExtension
                    )
                }
                if ExtendedFormatHeaderParser.isExtendedFormatExtension(ext) {
                    let extMeta = ExtendedFormatHeaderParser.parse(url: url)
                        ?? (ext == "ogg" ? OggVorbisMetadataParser.inspect(fileURL: url)?.toExtendedMetadata() : nil)
                    if let extMeta {
                        let estimatedBitrate: Double? = {
                            guard let bytes = info.fileSizeBytes, bytes > 0,
                                  let dur = extMeta.durationSeconds, dur > 0 else {
                                return info.bitrateKbps
                            }
                            return (Double(bytes) * 8.0) / (dur * 1000.0)
                        }()
                        return AudioTechnicalInfo(
                            codec: extMeta.formatName,
                            sampleRateHz: extMeta.sampleRate.map(Double.init),
                            bitrateKbps: estimatedBitrate,
                            channelCount: extMeta.channels,
                            fileSizeBytes: info.fileSizeBytes,
                            fileExtension: info.fileExtension
                        )
                    }
                }
            }
            return info
        }
    }

    public func readLocalLyrics(for track: Track) async -> LyricDocument? {
        try? await withTransientLocalURL(for: track) { url in
            await Self.readEmbeddedOrSiblingLyrics(from: url)
        }
    }

    /// Reads embedded lyrics (USLT / ©lyr / Vorbis) or a sibling `.lrc` file for a local audio URL.
    public nonisolated static func readEmbeddedOrSiblingLyrics(from url: URL) async -> LyricDocument? {
        let siblingLRC = url.deletingPathExtension().appendingPathExtension("lrc")
        if let text = try? String(contentsOf: siblingLRC, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LRCParser.parse(lyric: text)
            if !parsed.lines.isEmpty { return parsed }
        }

        let asset = AVURLAsset(url: url)
        if let embedded = try? await asset.load(.lyrics),
           !embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LRCParser.parse(lyric: embedded)
            if !parsed.lines.isEmpty { return parsed }
        }

        if let metadata = try? await asset.load(.metadata) {
            for item in metadata {
                guard let id = item.identifier else { continue }
                if id == .id3MetadataUnsynchronizedLyric || id == .iTunesMetadataLyrics {
                    if let value = try? await item.load(.stringValue),
                       !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let parsed = LRCParser.parse(lyric: value)
                        if !parsed.lines.isEmpty { return parsed }
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Private

    private func reloadRecords() {
        let trackDesc = FetchDescriptor<LocalTrackRecord>(
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        let fetchedTracks = (try? modelContext.fetch(trackDesc)) ?? []
        trackRecordsById = Dictionary(uniqueKeysWithValues: fetchedTracks.map { ($0.trackId, $0) })
        singleTracks = fetchedTracks.map { makeTrack(from: $0) }

        let folderDesc = FetchDescriptor<LocalFolderRecord>(
            sortBy: [SortDescriptor(\.name, order: .forward)]
        )
        folders = (try? modelContext.fetch(folderDesc)) ?? []
        rebuildAllTracks()
        onTracksChanged?()
    }

    private func rebuildAllTracks() {
        var combined: [Track] = []
        let folderCount = folders.reduce(0) { $0 + (folderTracksById[$1.folderId]?.count ?? 0) }
        combined.reserveCapacity(singleTracks.count + folderCount)
        combined.append(contentsOf: singleTracks)
        for folder in folders {
            if let tracks = folderTracksById[folder.folderId] {
                combined.append(contentsOf: tracks)
            }
        }
        allTracks = combined
    }

    private func applyMetadataOverride(_ track: Track) -> Track {
        metadataOverrideStore?.applyOverride(to: track) ?? track
    }

    private func makeBaseSingleTrack(from record: LocalTrackRecord) -> Track {
        let artURL: URL? = record.artworkFileName.map { artworkDirectory.appendingPathComponent($0) }
        var payload: [String: JSONValue] = ["localKind": .string("single")]
        if let fileName = URL.resourceValues(forKeys: [.nameKey], fromBookmarkData: record.bookmarkData)?.name,
           !fileName.isEmpty {
            payload["fileName"] = .string(fileName)
            let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
            if !ext.isEmpty {
                payload["fileExtension"] = .string(ext)
            }
        }
        return Track(
            id: record.trackId,
            sourceId: "local.single",
            sourceKind: .local,
            platformCode: nil,
            title: record.title,
            artist: record.artist,
            album: record.album,
            artworkURL: artURL,
            duration: record.duration,
            rawPayload: payload
        )
    }

    private func makeTrack(from record: LocalTrackRecord) -> Track {
        applyMetadataOverride(makeBaseSingleTrack(from: record))
    }

    private func makeFolderTrack(
        folderId: String,
        relativePath: String,
        metadata: LocalAudioMetadata
    ) -> Track {
        Track(
            id: "\(folderId)::\(relativePath)",
            sourceId: "local.folder.\(folderId)",
            sourceKind: .local,
            platformCode: nil,
            title: metadata.title,
            artist: metadata.artist,
            album: metadata.album,
            artworkURL: nil,
            duration: metadata.duration,
            rawPayload: [
                "localKind": .string("folder"),
                "folderId": .string(folderId),
                "relativePath": .string(relativePath)
            ]
        )
    }

    private func scanFolderRecursive(folderId: String, rootURL: URL) async -> [Track] {
        let audioURLs: [URL] = (try? Self.coordinatedRead(at: rootURL) { coordRoot in
            guard let enumerator = FileManager.default.enumerator(
                at: coordRoot,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                return [URL]()
            }

            var collected: [URL] = []
            while let element = enumerator.nextObject() as? URL {
                let isDir = (try? element.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDir, Self.supportedExtensions.contains(element.pathExtension.lowercased()) {
                    collected.append(element)
                }
            }
            collected.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            return collected
        }) ?? []

        var results: [Track] = []
        for fileURL in audioURLs {
            let metadata = await readMetadataSafely(from: fileURL)
            let relPath = Self.relativePath(of: fileURL, from: rootURL)
            results.append(makeFolderTrack(folderId: folderId, relativePath: relPath, metadata: metadata))
        }
        return results
    }

    private static func coordinatedRead<T>(at url: URL, _ body: (URL) throws -> T) throws -> T {
        var coordinationError: NSError?
        var innerResult: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            innerResult = Result { try body(coordinatedURL) }
        }
        if coordinationError != nil {
            // Fallback to direct access if coordinator rejects a virtual or local temp URL.
            if let innerResult {
                return try innerResult.get()
            }
            return try body(url)
        }
        if let innerResult {
            return try innerResult.get()
        }
        return try body(url)
    }

    private func readMetadataSafely(from url: URL) async -> LocalAudioMetadata {
        if ubiquitousChecker.isEvictedICloudItem(url: url) {
            return LocalAudioMetadata(
                title: url.deletingPathExtension().lastPathComponent,
                artist: "iCloud 云端",
                album: nil,
                duration: nil,
                artworkData: nil
            )
        }
        let raw = await metadataReader.readMetadata(from: url)
        return Self.enrichWithExtendedFormatMetadataIfNeeded(url: url, metadata: raw)
    }

    private static func enrichWithExtendedFormatMetadataIfNeeded(
        url: URL,
        metadata: LocalAudioMetadata
    ) -> LocalAudioMetadata {
        let ext = url.pathExtension.lowercased()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let needsFallback = metadata.duration == nil
            || metadata.artist == "未知歌手"
            || metadata.title == fallbackTitle
            || metadata.album == nil
            || metadata.artworkData == nil

        if NativeDSDDecoder.isDSDExtension(ext) {
            guard needsFallback, let dsdMeta = NativeDSDDecoder.inspectDSD(fileURL: url) else {
                return metadata
            }
            let title = (metadata.title == fallbackTitle ? dsdMeta.title : nil) ?? metadata.title
            let artist = (metadata.artist == "未知歌手" ? dsdMeta.artist : nil) ?? metadata.artist
            let album = metadata.album ?? dsdMeta.album
            let duration = metadata.duration ?? (dsdMeta.durationSeconds > 0 ? dsdMeta.durationSeconds : nil)
            let artwork = metadata.artworkData ?? dsdMeta.artworkData
            return LocalAudioMetadata(
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                artworkData: artwork
            )
        }

        guard ExtendedFormatHeaderParser.isExtendedFormatExtension(ext) else {
            return metadata
        }
        guard needsFallback else { return metadata }
        let extMeta = ExtendedFormatHeaderParser.parse(url: url)
            ?? (ext == "ogg" ? OggVorbisMetadataParser.inspect(fileURL: url)?.toExtendedMetadata() : nil)
        guard let extMeta else {
            return metadata
        }
        let title = (metadata.title == fallbackTitle ? extMeta.title : nil) ?? metadata.title
        let artist = (metadata.artist == "未知歌手" ? extMeta.artist : nil) ?? metadata.artist
        let album = metadata.album ?? extMeta.album
        let duration = metadata.duration ?? extMeta.durationSeconds
        return LocalAudioMetadata(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            artworkData: metadata.artworkData
        )
    }

    private static func preparePlayableLocalURL(
        for fileURL: URL,
        dsdOptions: NativeDSDDecodeOptions
    ) throws -> URL {
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "dsf", "dff":
            return try NativeDSDDecoder.decodeToCachedCAFSync(sourceURL: fileURL, options: dsdOptions)
        case "opus", "ogg":
            if OggOpusDecoder.isOggOpusFile(fileURL) {
                return try OggOpusDecoder.decodeToCachedCAF(sourceURL: fileURL)
            }
            if OggVorbisMetadataParser.isOggVorbisFile(fileURL) {
                throw ExtendedAudioFormatError.requiresServerOrDesktopTranscode(formatName: "Ogg Vorbis (.ogg)")
            }
            return fileURL
        case "wv":
            throw ExtendedAudioFormatError.requiresServerOrDesktopTranscode(formatName: "WavPack (.wv)")
        case "ape":
            throw ExtendedAudioFormatError.requiresServerOrDesktopTranscode(formatName: "Monkey's Audio (.ape)")
        default:
            return fileURL
        }
    }

    private static func makeBookmark(for url: URL) throws -> Data {
        #if os(iOS)
        if let minimal = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            return minimal
        }
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    private nonisolated static func resolveBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return (url, isStale)
    }

    private static func safeDescendantURL(root: URL, relativePath: String?) throws -> URL {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        guard let raw = relativePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw != "/" else {
            return canonicalRoot
        }
        let segments = raw.split(separator: "/").map(String.init)
        if segments.contains("..") || segments.contains(".") {
            throw LocalLibraryError.fileUnavailable
        }
        var target = canonicalRoot
        for segment in segments {
            target.appendPathComponent(segment)
        }
        let canonicalTarget = target.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard canonicalTarget.path == canonicalRoot.path || canonicalTarget.path.hasPrefix(rootPrefix) else {
            throw LocalLibraryError.fileUnavailable
        }
        return canonicalTarget
    }

    private static func relativePath(of child: URL, from root: URL) -> String {
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let childPath = child.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        if childPath.hasPrefix(prefix) {
            return String(childPath.dropFirst(prefix.count))
        }
        return child.lastPathComponent
    }

    private static func inferredQuality(for url: URL) -> AudioQuality {
        switch url.pathExtension.lowercased() {
        case "dsf", "dff":
            return .hires
        case "flac", "alac", "wav", "aiff", "aif", "wv", "ape":
            return .flac
        default:
            return .q320k
        }
    }
}
