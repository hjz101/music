import Foundation

public struct WebDAVBackupPreview: Equatable, Sendable {
    public let sourceId: String
    public let sourceName: String
    public let remotePath: String
    public let exportedAt: Date
    public let favoritesCount: Int
    public let playlistsCount: Int
    public let subscriptionsCount: Int
    public let remoteSourcesCount: Int
    public let pluginSourceURLsCount: Int
    public let byteCount: Int
    public let isEncrypted: Bool
    public let playHistoryCount: Int
    public let hasCustomTheme: Bool
    public let lyricOffsetsCount: Int
    public let smartRulesCount: Int

    public init(
        sourceId: String,
        sourceName: String,
        remotePath: String,
        exportedAt: Date,
        favoritesCount: Int,
        playlistsCount: Int,
        subscriptionsCount: Int,
        remoteSourcesCount: Int,
        pluginSourceURLsCount: Int,
        byteCount: Int,
        isEncrypted: Bool = false,
        playHistoryCount: Int = 0,
        hasCustomTheme: Bool = false,
        lyricOffsetsCount: Int = 0,
        smartRulesCount: Int = 0
    ) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.remotePath = remotePath
        self.exportedAt = exportedAt
        self.favoritesCount = favoritesCount
        self.playlistsCount = playlistsCount
        self.subscriptionsCount = subscriptionsCount
        self.remoteSourcesCount = remoteSourcesCount
        self.pluginSourceURLsCount = pluginSourceURLsCount
        self.byteCount = byteCount
        self.isEncrypted = isEncrypted
        self.playHistoryCount = playHistoryCount
        self.hasCustomTheme = hasCustomTheme
        self.lyricOffsetsCount = lyricOffsetsCount
        self.smartRulesCount = smartRulesCount
    }
}

public struct WebDAVBackupUploadResult: Equatable, Sendable {
    public let sourceId: String
    public let sourceName: String
    public let remotePath: String
    public let byteCount: Int
    public let uploadedAt: Date
    public let isEncrypted: Bool

    public init(
        sourceId: String,
        sourceName: String,
        remotePath: String,
        byteCount: Int,
        uploadedAt: Date = Date(),
        isEncrypted: Bool = false
    ) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.remotePath = remotePath
        self.byteCount = byteCount
        self.uploadedAt = uploadedAt
        self.isEncrypted = isEncrypted
    }
}

public struct WebDAVBackupSyncRecord: Codable, Equatable, Sendable {
    public let sourceId: String
    public let sourceName: String
    public let remotePath: String
    public let syncedAt: Date
    public let direction: String

    public init(
        sourceId: String,
        sourceName: String,
        remotePath: String,
        syncedAt: Date = Date(),
        direction: String
    ) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.remotePath = remotePath
        self.syncedAt = syncedAt
        self.direction = direction
    }
}

@MainActor
public enum WebDAVBackupSyncService {
    public static let defaultRelativePath = "music-backup/music-library-backup.json"
    public static let defaultEncryptedRelativePath = "music-backup/music-library-backup.xinranbackup"
    private static let lastSyncDefaultsKey = "com.hjz101.music.webdavBackupLastSync"

    /// Uploads a zero-secret library backup JSON snapshot to the configured WebDAV provider.
    public static func uploadBackup(
        to provider: WebDAVProvider,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsets: [String: Double]? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil,
        relativePath: String = defaultRelativePath
    ) async throws -> WebDAVBackupUploadResult {
        let data = try LibraryBackupService.exportJSON(
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsets: lyricOffsets,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
        let remotePath = try await provider.uploadFile(
            relativePath: relativePath,
            data: data,
            contentType: "application/json; charset=utf-8"
        )
        return WebDAVBackupUploadResult(
            sourceId: provider.sourceId,
            sourceName: provider.displayName,
            remotePath: remotePath,
            byteCount: data.count,
            uploadedAt: Date(),
            isEncrypted: false
        )
    }

    /// Uploads a password-encrypted `.xinranbackup` (AES-256-GCM) snapshot to the configured WebDAV provider.
    public static func uploadEncryptedBackup(
        to provider: WebDAVProvider,
        password: String,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsets: [String: Double]? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil,
        relativePath: String = defaultEncryptedRelativePath,
        iterations: UInt32 = LibraryBackupService.defaultKDFIterations
    ) async throws -> WebDAVBackupUploadResult {
        let data = try LibraryBackupService.exportEncryptedBackup(
            password: password,
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsets: lyricOffsets,
            lyricOffsetsDefaults: lyricOffsetsDefaults,
            iterations: iterations
        )
        let remotePath = try await provider.uploadFile(
            relativePath: relativePath,
            data: data,
            contentType: "application/octet-stream"
        )
        return WebDAVBackupUploadResult(
            sourceId: provider.sourceId,
            sourceName: provider.displayName,
            remotePath: remotePath,
            byteCount: data.count,
            uploadedAt: Date(),
            isEncrypted: true
        )
    }

    /// Downloads and validates a remote backup JSON snapshot without mutating local state.
    public static func fetchRemoteBackup(
        from provider: WebDAVProvider,
        relativePath: String = defaultRelativePath,
        maxBytes: Int = WebDAVProvider.maxBackupDownloadBytes
    ) async throws -> (data: Data, preview: WebDAVBackupPreview) {
        let (_, normalizedPath) = try provider.resolveRelativePath(relativePath)
        let data = try await provider.downloadFile(relativePath: relativePath, maxBytes: maxBytes)
        let payload = try LibraryBackupService.inspectJSON(data)
        let preview = makePreview(
            provider: provider,
            normalizedPath: normalizedPath,
            payload: payload,
            byteCount: data.count,
            isEncrypted: false
        )
        return (data, preview)
    }

    /// Downloads, decrypts, and validates a remote `.xinranbackup` snapshot without mutating local state.
    public static func fetchEncryptedRemoteBackup(
        from provider: WebDAVProvider,
        password: String,
        relativePath: String = defaultEncryptedRelativePath,
        maxBytes: Int = WebDAVProvider.maxBackupDownloadBytes
    ) async throws -> (data: Data, preview: WebDAVBackupPreview) {
        let (_, normalizedPath) = try provider.resolveRelativePath(relativePath)
        let data = try await provider.downloadFile(relativePath: relativePath, maxBytes: maxBytes)
        let payload = try LibraryBackupService.inspectEncryptedBackup(data, password: password)
        let preview = makePreview(
            provider: provider,
            normalizedPath: normalizedPath,
            payload: payload,
            byteCount: data.count,
            isEncrypted: true
        )
        return (data, preview)
    }

    public static func applyRemoteBackup(
        data: Data,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> BackupImportSummary {
        try LibraryBackupService.importJSON(
            data,
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
    }

    public static func applyEncryptedRemoteBackup(
        data: Data,
        password: String,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> BackupImportSummary {
        try LibraryBackupService.importEncryptedBackup(
            data,
            password: password,
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
    }

    public static func saveLastSyncRecord(_ record: WebDAVBackupSyncRecord, defaults: UserDefaults = .standard) {
        guard let encoded = try? JSONEncoder().encode(record) else { return }
        defaults.set(encoded, forKey: lastSyncDefaultsKey)
    }

    public static func loadLastSyncRecord(defaults: UserDefaults = .standard) -> WebDAVBackupSyncRecord? {
        guard let data = defaults.data(forKey: lastSyncDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(WebDAVBackupSyncRecord.self, from: data)
    }

    private static func makePreview(
        provider: WebDAVProvider,
        normalizedPath: String,
        payload: MusicBackupPayload,
        byteCount: Int,
        isEncrypted: Bool
    ) -> WebDAVBackupPreview {
        WebDAVBackupPreview(
            sourceId: provider.sourceId,
            sourceName: provider.displayName,
            remotePath: normalizedPath,
            exportedAt: payload.exportedAt,
            favoritesCount: payload.favorites.count,
            playlistsCount: payload.playlists.count,
            subscriptionsCount: payload.pluginSubscriptionURLs.count,
            remoteSourcesCount: payload.remoteSources.count,
            pluginSourceURLsCount: payload.pluginSourceURLs.count,
            byteCount: byteCount,
            isEncrypted: isEncrypted,
            playHistoryCount: payload.playHistory?.count ?? 0,
            hasCustomTheme: payload.customTheme != nil,
            lyricOffsetsCount: payload.lyricOffsets?.count ?? 0,
            smartRulesCount: payload.smartRules?.rules.count ?? 0
        )
    }
}
