import Foundation

public enum StorageBucketKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case streamCache
    case downloads
    case transcodedCAF
    case artworkThumbnails
    case temporaryExports

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .streamCache:
            return "流媒体播放缓存"
        case .downloads:
            return "离线下载曲库"
        case .transcodedCAF:
            return "Ogg / Opus 解码缓存"
        case .artworkThumbnails:
            return "封面缩略图与图片缓存"
        case .temporaryExports:
            return "临时导出与残留文件"
        }
    }

    public var subtitle: String {
        switch self {
        case .streamCache:
            return "边听边存产生的在线流媒体缓存，可随时安全清理"
        case .downloads:
            return "用户主动下载的离线音乐，受保护不会被一键清理删除"
        case .transcodedCAF:
            return "Ogg / Opus 软解生成的 .caf 临时音频与孤儿文件"
        case .artworkThumbnails:
            return "封面下载缓存与本地提取的缩略图，可自动重建"
        case .temporaryExports:
            return "车载 ZIP 导出、备份快照与未完成传输残留文件"
        }
    }

    public var systemImage: String {
        switch self {
        case .streamCache:
            return "waveform.badge.magnifyingglass"
        case .downloads:
            return "arrow.down.circle.fill"
        case .transcodedCAF:
            return "doc.badge.gearshape"
        case .artworkThumbnails:
            return "photo.stack.fill"
        case .temporaryExports:
            return "archivebox.fill"
        }
    }

    /// Only cache / orphan transcode / temporary export buckets are reclaimable.
    /// User offline downloads, databases, playlists, and imported originals are NEVER reclaimed.
    public var isReclaimable: Bool {
        switch self {
        case .streamCache, .transcodedCAF, .artworkThumbnails, .temporaryExports:
            return true
        case .downloads:
            return false
        }
    }
}

public struct StorageBucketStat: Identifiable, Equatable, Codable, Sendable {
    public let kind: StorageBucketKind
    public let bytes: Int64
    public let fileCount: Int
    public let isReclaimable: Bool

    public var id: StorageBucketKind { kind }

    public init(
        kind: StorageBucketKind,
        bytes: Int64,
        fileCount: Int,
        isReclaimable: Bool? = nil
    ) {
        self.kind = kind
        self.bytes = max(0, bytes)
        self.fileCount = max(0, fileCount)
        self.isReclaimable = isReclaimable ?? kind.isReclaimable
    }
}

public struct StorageHealthReport: Equatable, Codable, Sendable {
    public let buckets: [StorageBucketStat]
    public let totalBytes: Int64
    public let reclaimableBytes: Int64
    public let scannedAt: Date

    public init(
        buckets: [StorageBucketStat],
        totalBytes: Int64,
        reclaimableBytes: Int64,
        scannedAt: Date = Date()
    ) {
        self.buckets = buckets
        self.totalBytes = max(0, totalBytes)
        self.reclaimableBytes = max(0, reclaimableBytes)
        self.scannedAt = scannedAt
    }

    public func stat(for kind: StorageBucketKind) -> StorageBucketStat? {
        buckets.first(where: { $0.kind == kind })
    }
}

public struct StorageCleanResult: Equatable, Sendable {
    public let kind: StorageBucketKind
    public let freedBytes: Int64
    public let removedFileCount: Int

    public init(kind: StorageBucketKind, freedBytes: Int64, removedFileCount: Int) {
        self.kind = kind
        self.freedBytes = max(0, freedBytes)
        self.removedFileCount = max(0, removedFileCount)
    }
}

public struct StorageBulkCleanResult: Equatable, Sendable {
    public let freedBytes: Int64
    public let removedFileCount: Int
    public let report: StorageHealthReport

    public init(freedBytes: Int64, removedFileCount: Int, report: StorageHealthReport) {
        self.freedBytes = max(0, freedBytes)
        self.removedFileCount = max(0, removedFileCount)
        self.report = report
    }
}

/// Scans real app storage buckets off the main thread and safely reclaims only disposable caches and temp files.
public struct StorageHealthScanner: Sendable {
    public struct Configuration: Equatable, Sendable {
        public var streamCacheDirectory: URL
        public var downloadsDirectory: URL
        public var transcodedCAFDirectory: URL
        public var cachesRootDirectory: URL?
        public var artworkCacheDirectories: [URL]
        public var temporaryDirectory: URL

        public init(
            streamCacheDirectory: URL,
            downloadsDirectory: URL,
            transcodedCAFDirectory: URL,
            cachesRootDirectory: URL? = nil,
            artworkCacheDirectories: [URL],
            temporaryDirectory: URL
        ) {
            self.streamCacheDirectory = streamCacheDirectory
            self.downloadsDirectory = downloadsDirectory
            self.transcodedCAFDirectory = transcodedCAFDirectory
            self.cachesRootDirectory = cachesRootDirectory
            self.artworkCacheDirectories = artworkCacheDirectories
            self.temporaryDirectory = temporaryDirectory
        }

        public static func live(
            streamCacheDirectory: URL? = nil,
            downloadsDirectory: URL? = nil,
            bundleIdentifier: String? = Bundle.main.bundleIdentifier
        ) -> Configuration {
            let fm = FileManager.default
            let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory
            let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fm.temporaryDirectory

            var artworkDirs: [URL] = [
                supportDir.appendingPathComponent("LocalArtwork", isDirectory: true),
                cachesDir.appendingPathComponent("ArtworkURLCache", isDirectory: true)
            ]
            if let bundleIdentifier, !bundleIdentifier.isEmpty {
                artworkDirs.append(
                    cachesDir
                        .appendingPathComponent(bundleIdentifier, isDirectory: true)
                        .appendingPathComponent("ArtworkURLCache", isDirectory: true)
                )
            }

            return Configuration(
                streamCacheDirectory: streamCacheDirectory ?? cachesDir.appendingPathComponent("StreamCache", isDirectory: true),
                downloadsDirectory: downloadsDirectory ?? supportDir.appendingPathComponent("Downloads", isDirectory: true),
                transcodedCAFDirectory: cachesDir.appendingPathComponent("OggOpusDecodedCAF", isDirectory: true),
                cachesRootDirectory: cachesDir,
                artworkCacheDirectories: deduplicateURLs(artworkDirs),
                temporaryDirectory: fm.temporaryDirectory
            )
        }

        private static func deduplicateURLs(_ urls: [URL]) -> [URL] {
            var seen: Set<String> = []
            var result: [URL] = []
            for url in urls {
                let key = url.standardizedFileURL.path
                if seen.insert(key).inserted {
                    result.append(url)
                }
            }
            return result
        }
    }

    /// Database extensions that must NEVER be touched even if somehow placed inside a scanned directory.
    private static let protectedDatabaseExtensions: Set<String> = [
        "store", "store-shm", "store-wal", "sqlite", "sqlite3", "sqlite-shm", "sqlite-wal"
    ]

    /// Extensions considered disposable export / temp remnants in `temporaryDirectory`.
    private static let temporaryExportExtensions: Set<String> = [
        "zip", "m4a", "mp4", "caf", "partial", "part", "tmp"
    ]

    /// Known temp-file prefixes generated by backup/download/export flows.
    private static let temporaryExportPrefixes: [String] = [
        "music-backup-",
        "music-dl-",
        "sc-part-",
        "offline-bundle-"
    ]

    public let configuration: Configuration

    public init(configuration: Configuration = .live()) {
        self.configuration = configuration
    }

    /// Scans all 5 storage buckets off the main thread.
    public func scan() async -> StorageHealthReport {
        let config = configuration
        return await Task.detached(priority: .utility) {
            Self.scanSync(configuration: config)
        }.value
    }

    /// Safely cleans a single reclaimable storage bucket off the main thread.
    /// Non-reclaimable buckets (such as `.downloads`) are never deleted and always return 0 freed bytes.
    public func cleanBucket(_ kind: StorageBucketKind) async -> StorageCleanResult {
        guard kind.isReclaimable else {
            return StorageCleanResult(kind: kind, freedBytes: 0, removedFileCount: 0)
        }
        let config = configuration
        return await Task.detached(priority: .utility) {
            Self.cleanBucketSync(kind, configuration: config)
        }.value
    }

    /// Cleans all reclaimable buckets and returns the aggregated freed bytes plus a freshly scanned report.
    public func cleanAllReclaimable() async -> StorageBulkCleanResult {
        let config = configuration
        return await Task.detached(priority: .utility) {
            var totalFreed: Int64 = 0
            var totalRemoved = 0
            for kind in StorageBucketKind.allCases where kind.isReclaimable {
                let res = Self.cleanBucketSync(kind, configuration: config)
                totalFreed += res.freedBytes
                totalRemoved += res.removedFileCount
            }
            let freshReport = Self.scanSync(configuration: config)
            return StorageBulkCleanResult(
                freedBytes: totalFreed,
                removedFileCount: totalRemoved,
                report: freshReport
            )
        }.value
    }

    // MARK: - Synchronous Off-Main Helpers

    private static func scanSync(configuration: Configuration) -> StorageHealthReport {
        let buckets: [StorageBucketStat] = StorageBucketKind.allCases.map { kind in
            let files = collectFiles(for: kind, configuration: configuration)
            var totalBytes: Int64 = 0
            for file in files {
                totalBytes += fileSize(at: file)
            }
            return StorageBucketStat(
                kind: kind,
                bytes: totalBytes,
                fileCount: files.count,
                isReclaimable: kind.isReclaimable
            )
        }

        let totalBytes = buckets.reduce(Int64(0)) { $0 + $1.bytes }
        let reclaimableBytes = buckets.filter(\.isReclaimable).reduce(Int64(0)) { $0 + $1.bytes }
        return StorageHealthReport(
            buckets: buckets,
            totalBytes: totalBytes,
            reclaimableBytes: reclaimableBytes,
            scannedAt: Date()
        )
    }

    private static func cleanBucketSync(
        _ kind: StorageBucketKind,
        configuration: Configuration
    ) -> StorageCleanResult {
        guard kind.isReclaimable else {
            return StorageCleanResult(kind: kind, freedBytes: 0, removedFileCount: 0)
        }

        let fm = FileManager.default
        let files = collectFiles(for: kind, configuration: configuration)
        var freedBytes: Int64 = 0
        var removedCount = 0

        for fileURL in files {
            guard !isProtectedDatabaseFile(fileURL) else { continue }
            let size = fileSize(at: fileURL)
            do {
                try fm.removeItem(at: fileURL)
                freedBytes += size
                removedCount += 1
            } catch {
                // Skip locked / in-use files safely without failing the entire clean pass.
                continue
            }
        }

        // Remove empty subdirectories inside disposable cache buckets (never remove root bucket directories).
        switch kind {
        case .streamCache:
            pruneEmptySubdirectories(in: configuration.streamCacheDirectory)
        case .transcodedCAF:
            pruneEmptySubdirectories(in: configuration.transcodedCAFDirectory)
        case .artworkThumbnails:
            for dir in configuration.artworkCacheDirectories {
                pruneEmptySubdirectories(in: dir)
            }
        case .temporaryExports, .downloads:
            break
        }

        return StorageCleanResult(
            kind: kind,
            freedBytes: freedBytes,
            removedFileCount: removedCount
        )
    }

    private static func collectFiles(
        for kind: StorageBucketKind,
        configuration: Configuration
    ) -> [URL] {
        switch kind {
        case .streamCache:
            return regularFiles(in: configuration.streamCacheDirectory)
                .filter { !isProtectedDatabaseFile($0) }

        case .downloads:
            return regularFiles(in: configuration.downloadsDirectory)

        case .transcodedCAF:
            var results = regularFiles(in: configuration.transcodedCAFDirectory)
                .filter { !isProtectedDatabaseFile($0) }
            var seen = Set(results.map { $0.standardizedFileURL.path })

            if let cachesRoot = configuration.cachesRootDirectory {
                let topLevel = directChildren(of: cachesRoot)
                for url in topLevel where isRegularFile(url) {
                    let ext = url.pathExtension.lowercased()
                    let name = url.lastPathComponent.lowercased()
                    if ext == "caf" || name.hasSuffix(".tmp.caf") {
                        let canonical = url.standardizedFileURL.path
                        if seen.insert(canonical).inserted {
                            results.append(url)
                        }
                    }
                }
            }
            return results

        case .artworkThumbnails:
            var results: [URL] = []
            var seen: Set<String> = []
            for dir in configuration.artworkCacheDirectories {
                for url in regularFiles(in: dir) where !isProtectedDatabaseFile(url) {
                    let canonical = url.standardizedFileURL.path
                    if seen.insert(canonical).inserted {
                        results.append(url)
                    }
                }
            }
            return results

        case .temporaryExports:
            let topLevel = directChildren(of: configuration.temporaryDirectory)
            var results: [URL] = []
            for url in topLevel {
                guard isRegularFile(url), !isProtectedDatabaseFile(url) else { continue }
                if isDisposableTemporaryExportFile(url) {
                    results.append(url)
                }
            }
            return results
        }
    }

    private static func isDisposableTemporaryExportFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if temporaryExportExtensions.contains(ext) {
            return true
        }
        let name = url.lastPathComponent.lowercased()
        for prefix in temporaryExportPrefixes where name.hasPrefix(prefix) {
            return true
        }
        return false
    }

    private static func isProtectedDatabaseFile(_ url: URL) -> Bool {
        let lowerName = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        if protectedDatabaseExtensions.contains(ext) {
            return true
        }
        if lowerName.hasSuffix(".store-shm") || lowerName.hasSuffix(".store-wal")
            || lowerName.hasSuffix(".sqlite-shm") || lowerName.hasSuffix(".sqlite-wal") {
            return true
        }
        return false
    }

    private static func regularFiles(in directory: URL) -> [URL] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }
        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            if isRegularFile(fileURL) {
                results.append(fileURL)
            }
        }
        return results
    }

    private static func directChildren(of directory: URL) -> [URL] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }
        return (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        )) ?? []
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private static func fileSize(at url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return 0
        }
        return Int64(max(0, size))
    }

    private static func pruneEmptySubdirectories(in root: URL) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        var subdirs: [URL] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                subdirs.append(url)
            }
        }
        // Delete deepest directories first.
        for dir in subdirs.sorted(by: { $0.path.count > $1.path.count }) {
            if let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
    }
}
