import CryptoKit
import Foundation

public struct BackupPlaylist: Codable, Equatable, Sendable {
    public let name: String
    public let tracks: [Track]

    public init(name: String, tracks: [Track]) {
        self.name = name
        self.tracks = tracks
    }
}

public struct BackupPlayHistoryEntry: Codable, Equatable, Sendable {
    public let track: Track
    public let playedAt: Date
    public let playCount: Int
    public let totalListenSeconds: TimeInterval

    public init(
        track: Track,
        playedAt: Date,
        playCount: Int,
        totalListenSeconds: TimeInterval = 0
    ) {
        self.track = track
        self.playedAt = playedAt
        self.playCount = max(1, playCount)
        self.totalListenSeconds = max(0, totalListenSeconds)
    }
}

public struct BackupRemoteSource: Codable, Equatable, Sendable {
    // Earlier v1 backups omitted the link between the source and its tracks.
    public let sourceId: String?
    public let name: String
    public let kind: RemoteSourceKind
    public let baseURLString: String
    public let basePath: String
    public let username: String

    public init(
        name: String,
        kind: RemoteSourceKind,
        baseURLString: String,
        basePath: String,
        username: String,
        sourceId: String? = nil
    ) {
        self.sourceId = sourceId
        self.name = name
        self.kind = kind
        self.baseURLString = baseURLString
        self.basePath = basePath
        self.username = username
    }
}

public struct MusicBackupPayload: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2
    public static let supportedSchemaVersions = 1...2

    public let schemaVersion: Int
    public let exportedAt: Date
    public let favorites: [Track]
    public let playlists: [BackupPlaylist]
    public let pluginSubscriptionURLs: [String]
    public let pluginSourceURLs: [String]
    public let remoteSources: [BackupRemoteSource]
    public let curation: TrackCurationBackup?
    public let playHistory: [BackupPlayHistoryEntry]?
    public let customTheme: CustomThemeConfig?
    public let lyricOffsets: [String: Double]?
    public let smartRules: SmartRulePlaylistBackup?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        exportedAt: Date = Date(),
        favorites: [Track],
        playlists: [BackupPlaylist],
        pluginSubscriptionURLs: [String],
        pluginSourceURLs: [String],
        remoteSources: [BackupRemoteSource],
        curation: TrackCurationBackup? = nil,
        playHistory: [BackupPlayHistoryEntry]? = nil,
        customTheme: CustomThemeConfig? = nil,
        lyricOffsets: [String: Double]? = nil,
        smartRules: SmartRulePlaylistBackup? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.favorites = favorites
        self.playlists = playlists
        self.pluginSubscriptionURLs = pluginSubscriptionURLs
        self.pluginSourceURLs = pluginSourceURLs
        self.remoteSources = remoteSources
        self.curation = curation
        self.playHistory = playHistory
        self.customTheme = customTheme
        self.lyricOffsets = lyricOffsets
        self.smartRules = smartRules
    }
}

public struct BackupImportSummary: Equatable, Sendable {
    public let favoritesAdded: Int
    public let playlistsAdded: Int
    public let subscriptionsAdded: Int
    public let remoteSourcesAdded: Int
    public let pluginSourceURLs: [String]
    public let curationMerge: TrackCurationMergeResult?
    public let playHistoryAdded: Int
    public let customThemeRestored: Bool
    public let lyricOffsetsRestored: Int
    public let smartRulesMerge: SmartRuleMergeResult?

    public init(
        favoritesAdded: Int,
        playlistsAdded: Int,
        subscriptionsAdded: Int,
        remoteSourcesAdded: Int,
        pluginSourceURLs: [String],
        curationMerge: TrackCurationMergeResult? = nil,
        playHistoryAdded: Int = 0,
        customThemeRestored: Bool = false,
        lyricOffsetsRestored: Int = 0,
        smartRulesMerge: SmartRuleMergeResult? = nil
    ) {
        self.favoritesAdded = favoritesAdded
        self.playlistsAdded = playlistsAdded
        self.subscriptionsAdded = subscriptionsAdded
        self.remoteSourcesAdded = remoteSourcesAdded
        self.pluginSourceURLs = pluginSourceURLs
        self.curationMerge = curationMerge
        self.playHistoryAdded = playHistoryAdded
        self.customThemeRestored = customThemeRestored
        self.lyricOffsetsRestored = lyricOffsetsRestored
        self.smartRulesMerge = smartRulesMerge
    }
}

public enum BackupError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case invalidPayload
    case emptyPassword
    case decryptionFailed
    case unsupportedEncryptedFormat
    case saveFailed(String)
    case iCloudUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let v):
            return "不支持的备份文件版本（v\(v)）"
        case .invalidPayload:
            return "备份文件格式无效"
        case .emptyPassword:
            return "请输入加密密码"
        case .decryptionFailed:
            return "解密失败：密码错误或备份文件已损坏"
        case .unsupportedEncryptedFormat:
            return "不支持的加密备份格式版本"
        case .saveFailed(let message): return message
        case .iCloudUnavailable:
            return "当前未启用 iCloud 云盘容器，请使用「文件」App 或 WebDAV 同步"
        }
    }
}

@MainActor
public enum LibraryBackupService {
    public nonisolated static let encryptedFileExtension = "xinranbackup"
    public nonisolated static let lyricOffsetsStorageKey = "com.hjz101.music.perTrackLyricOffsets"
    public nonisolated static let defaultKDFIterations: UInt32 = 60_000

    private nonisolated static let encryptedMagic = Data([0x58, 0x52, 0x4E, 0x42]) // "XRNB"
    private nonisolated static let encryptedFormatVersion: UInt8 = 1
    private nonisolated static let saltByteCount = 32
    private nonisolated static let headerByteCount = 4 + 1 + 4 + saltByteCount // 41 bytes
    private nonisolated static let hkdfInfo = Data("xinran.backup.aes256gcm.v1".utf8)
    private nonisolated static let maxAllowedKDFIterations: UInt32 = 2_000_000

    /// Exports library metadata and non-secret source configurations.
    /// Explicitly excludes Keychain passwords, plugin API keys (`userVariables`), local bookmarks, and inline JS code.
    public static func exportPayload(
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsets: [String: Double]? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) -> MusicBackupPayload {
        let sanitizedFavorites = libraryStore.favorites.map(sanitizeTrackForBackup)
        let sanitizedPlaylists = libraryStore.playlists.map { record in
            BackupPlaylist(
                name: record.name,
                tracks: record.decodedTracks().map(sanitizeTrackForBackup)
            )
        }
        let subscriptionURLs = pluginManager.subscriptions
            .map(\.urlString)
            .filter(isSafeHTTPURLString)
        let pluginURLs = pluginManager.installedPlugins
            .compactMap(\.sourceURLString)
            .filter(isSafeHTTPURLString)
        let remoteConfigs: [BackupRemoteSource] = remoteLibraryManager.sources.compactMap { source in
            guard isSafeHTTPURLString(source.baseURLString),
                  LogRedactor.redact(source.basePath) == source.basePath else {
                return nil
            }
            return BackupRemoteSource(
                name: source.name,
                kind: source.kind,
                baseURLString: source.baseURLString,
                basePath: source.basePath,
                username: source.username,
                sourceId: source.sourceId
            )
        }

        let (lastPlayedMap, playCountMap) = libraryStore.fetchPlayHistoryMetadata()
        let historyEntries: [BackupPlayHistoryEntry] = libraryStore.playHistory.map { track in
            let key = "\(track.sourceId)::\(track.id)"
            return BackupPlayHistoryEntry(
                track: sanitizeTrackForBackup(track),
                playedAt: lastPlayedMap[key] ?? Date(),
                playCount: max(1, playCountMap[key] ?? 1),
                totalListenSeconds: 0
            )
        }

        let curationSnapshot = curationStore?.exportBackup()
        let smartRulesSnapshot = smartRuleStore?.exportBackup()
        let resolvedOffsets: [String: Double]? = {
            let sourceMap = lyricOffsets ?? lyricOffsetsDefaults.map { readLyricOffsets(defaults: $0) }
            guard let sourceMap, !sourceMap.isEmpty else { return nil }
            let filtered = sourceMap.filter { abs($0.value) >= 0.01 && $0.value.isFinite }
            return filtered.isEmpty ? nil : filtered
        }()

        return MusicBackupPayload(
            schemaVersion: MusicBackupPayload.currentSchemaVersion,
            exportedAt: Date(),
            favorites: sanitizedFavorites,
            playlists: sanitizedPlaylists,
            pluginSubscriptionURLs: Array(Set(subscriptionURLs)).sorted(),
            pluginSourceURLs: Array(Set(pluginURLs)).sorted(),
            remoteSources: remoteConfigs,
            curation: (curationSnapshot?.isEmpty == false) ? curationSnapshot : nil,
            playHistory: historyEntries.isEmpty ? nil : historyEntries,
            customTheme: customThemeStore?.config,
            lyricOffsets: resolvedOffsets,
            smartRules: (smartRulesSnapshot?.isEmpty == false) ? smartRulesSnapshot : nil
        )
    }

    public static func exportJSON(
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsets: [String: Double]? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> Data {
        let payload = exportPayload(
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsets: lyricOffsets,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    // MARK: - Password-Encrypted `.xinranbackup` (CryptoKit AES-256-GCM + SHA256/HKDF)

    public nonisolated static func isEncryptedBackup(_ data: Data) -> Bool {
        data.count >= encryptedMagic.count && data.prefix(encryptedMagic.count) == encryptedMagic
    }

    public nonisolated static func encryptBackupData(
        _ plaintextJSON: Data,
        password: String,
        iterations: UInt32 = defaultKDFIterations
    ) throws -> Data {
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPassword.isEmpty else {
            throw BackupError.emptyPassword
        }
        let safeIterations = max(1_000, min(maxAllowedKDFIterations, iterations))
        let salt = generateRandomBytes(count: saltByteCount)
        let header = buildEncryptedHeader(version: encryptedFormatVersion, iterations: safeIterations, salt: salt)
        let key = deriveEncryptionKey(password: trimmedPassword, salt: salt, iterations: safeIterations)

        let sealedBox = try AES.GCM.seal(plaintextJSON, using: key, authenticating: header)
        guard let combined = sealedBox.combined else {
            throw BackupError.invalidPayload
        }
        var output = Data(capacity: header.count + combined.count)
        output.append(header)
        output.append(combined)
        return output
    }

    public nonisolated static func decryptBackupData(
        _ encryptedData: Data,
        password: String
    ) throws -> Data {
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPassword.isEmpty else {
            throw BackupError.emptyPassword
        }
        guard encryptedData.count > headerByteCount + 28,
              encryptedData.prefix(encryptedMagic.count) == encryptedMagic else {
            throw BackupError.invalidPayload
        }

        let version = encryptedData[encryptedData.startIndex + 4]
        guard version == encryptedFormatVersion else {
            throw BackupError.unsupportedEncryptedFormat
        }

        let iterStart = encryptedData.startIndex + 5
        let iterations: UInt32 =
            (UInt32(encryptedData[iterStart]) << 24)
            | (UInt32(encryptedData[iterStart + 1]) << 16)
            | (UInt32(encryptedData[iterStart + 2]) << 8)
            | UInt32(encryptedData[iterStart + 3])
        guard iterations >= 1_000 && iterations <= maxAllowedKDFIterations else {
            throw BackupError.invalidPayload
        }

        let saltStart = encryptedData.startIndex + 9
        let saltEnd = saltStart + saltByteCount
        let salt = Data(encryptedData[saltStart..<saltEnd])
        let header = Data(encryptedData[encryptedData.startIndex..<saltEnd])
        let sealedCombined = Data(encryptedData[saltEnd...])

        let key = deriveEncryptionKey(password: trimmedPassword, salt: salt, iterations: iterations)
        do {
            let box = try AES.GCM.SealedBox(combined: sealedCombined)
            return try AES.GCM.open(box, using: key, authenticating: header)
        } catch {
            throw BackupError.decryptionFailed
        }
    }

    public static func exportEncryptedBackup(
        password: String,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsets: [String: Double]? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil,
        iterations: UInt32 = defaultKDFIterations
    ) throws -> Data {
        let jsonData = try exportJSON(
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsets: lyricOffsets,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
        return try encryptBackupData(jsonData, password: password, iterations: iterations)
    }

    public static func inspectEncryptedBackup(_ data: Data, password: String) throws -> MusicBackupPayload {
        let plaintext = try decryptBackupData(data, password: password)
        return try inspectJSON(plaintext)
    }

    public static func importEncryptedBackup(
        _ data: Data,
        password: String,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> BackupImportSummary {
        let plaintext = try decryptBackupData(data, password: password)
        return try importJSON(
            plaintext,
            libraryStore: libraryStore,
            pluginManager: pluginManager,
            remoteLibraryManager: remoteLibraryManager,
            curationStore: curationStore,
            customThemeStore: customThemeStore,
            smartRuleStore: smartRuleStore,
            lyricOffsetsDefaults: lyricOffsetsDefaults
        )
    }

    public static func importBackupData(
        _ data: Data,
        password: String? = nil,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> BackupImportSummary {
        if isEncryptedBackup(data) {
            guard let password, !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BackupError.emptyPassword
            }
            return try importEncryptedBackup(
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
        return try importJSON(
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

    // MARK: - Plain JSON Inspect & Import

    public static func inspectJSON(_ data: Data) throws -> MusicBackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: MusicBackupPayload
        do {
            payload = try decoder.decode(MusicBackupPayload.self, from: data)
        } catch {
            throw BackupError.invalidPayload
        }

        guard MusicBackupPayload.supportedSchemaVersions.contains(payload.schemaVersion) else {
            throw BackupError.unsupportedSchemaVersion(payload.schemaVersion)
        }
        return payload
    }

    public static func importJSON(
        _ data: Data,
        libraryStore: LibraryStore,
        pluginManager: PluginManager,
        remoteLibraryManager: RemoteLibraryManager,
        curationStore: TrackCurationStore? = nil,
        customThemeStore: CustomThemeStore? = nil,
        smartRuleStore: SmartRulePlaylistStore? = nil,
        lyricOffsetsDefaults: UserDefaults? = nil
    ) throws -> BackupImportSummary {
        let payload = try inspectJSON(data)

        var remoteSourcesAdded = 0
        var destinations: [String: RemoteSourceRecord] = [:]
        for remote in payload.remoteSources {
            guard isSafeHTTPURLString(remote.baseURLString),
                  WebDAVProvider.isSafePathString(remote.basePath),
                  LogRedactor.redact(remote.basePath) == remote.basePath,
                  let baseURL = URL(string: remote.baseURLString),
                  WebDAVProvider.isSafePathString(baseURL.path) else { continue }
            let destination: RemoteSourceRecord
            if let existing = remoteLibraryManager.sources.first(where: {
                $0.kind == remote.kind && $0.baseURLString == remote.baseURLString
                    && $0.basePath == remote.basePath && $0.username == remote.username
            }) {
                destination = existing
            } else {
                guard let added = try? remoteLibraryManager.addSource(
                    name: remote.name, kind: remote.kind, baseURL: baseURL,
                    basePath: remote.basePath, username: remote.username
                ) else { continue }
                destination = added
                remoteSourcesAdded += 1
            }
            if let oldId = remote.sourceId, !oldId.isEmpty {
                destinations[oldId] = destination
            }
        }

        func restoredTrack(_ track: Track) -> Track {
            guard let destination = destinations[track.sourceId],
                  destination.kind.rawValue == track.sourceKind.rawValue,
                  destination.sourceId != track.sourceId else { return track }
            return Track(
                id: track.id, sourceId: destination.sourceId, sourceKind: track.sourceKind,
                platformCode: track.platformCode, title: track.title, artist: track.artist,
                album: track.album, artworkURL: track.artworkURL, duration: track.duration, rawPayload: track.rawPayload
            )
        }

        var favoritesAdded = 0
        for favorite in payload.favorites.reversed() {
            let track = restoredTrack(favorite)
            if !libraryStore.isFavorite(track) {
                guard libraryStore.toggleFavorite(track) else { throw BackupError.saveFailed(libraryStore.lastWriteError ?? "收藏保存失败") }
                favoritesAdded += 1
            }
        }

        var playlistsAdded = 0
        var existingPlaylistSignatures: Set<String> = Set(libraryStore.playlists.map { record in
            let keys = record.decodedTracks().map { "\($0.sourceId)::\($0.id)" }.joined(separator: ",")
            return "\(record.name)|\(keys)"
        })
        for playlist in payload.playlists {
            // Two source aliases can collapse to one destination. Match importPlaylist's deduplication.
            var seen = Set<String>()
            let tracks = playlist.tracks.map(restoredTrack).filter { seen.insert("\($0.sourceId)::\($0.id)").inserted }
            let keys = tracks.map { "\($0.sourceId)::\($0.id)" }.joined(separator: ",")
            let sig = "\(playlist.name)|\(keys)"
            if existingPlaylistSignatures.insert(sig).inserted {
                guard libraryStore.importPlaylist(name: playlist.name, tracks: tracks) != nil else {
                    throw BackupError.saveFailed(libraryStore.lastWriteError ?? "歌单保存失败")
                }
                playlistsAdded += 1
            }
        }

        var subscriptionsAdded = 0
        var existingSubs = Set(pluginManager.subscriptions.map(\.urlString))
        for rawURL in payload.pluginSubscriptionURLs where isSafeHTTPURLString(rawURL) {
            if existingSubs.insert(rawURL).inserted, let url = URL(string: rawURL) {
                try pluginManager.persistSubscriptionURL(url, name: nil)
                subscriptionsAdded += 1
            }
        }

        let remappedSourceIds = destinations.mapValues(\.sourceId)

        let curationMerge: TrackCurationMergeResult?
        if let curationStore, let incoming = payload.curation {
            curationMerge = curationStore.mergeBackup(incoming, sourceIds: remappedSourceIds)
            if let message = curationStore.lastWriteError { throw BackupError.saveFailed(message) }
        } else {
            curationMerge = nil
        }

        var playHistoryAdded = 0
        if let incomingHistory = payload.playHistory, !incomingHistory.isEmpty {
            let (_, existingCounts) = libraryStore.fetchPlayHistoryMetadata()
            for entry in incomingHistory.reversed() {
                let track = restoredTrack(entry.track)
                let key = "\(track.sourceId)::\(track.id)"
                let currentCount = existingCounts[key] ?? 0
                if currentCount == 0 {
                    let targetPlays = min(max(1, entry.playCount), 20)
                    for _ in 0..<targetPlays {
                        libraryStore.recordPlay(track, at: entry.playedAt)
                    }
                    if entry.totalListenSeconds > 0 {
                        libraryStore.recordListenDuration(entry.totalListenSeconds, for: track, at: entry.playedAt)
                    }
                    playHistoryAdded += 1
                }
            }
        }

        var customThemeRestored = false
        if let customThemeStore, let incomingTheme = payload.customTheme {
            customThemeStore.update(incomingTheme)
            customThemeRestored = true
        }

        var lyricOffsetsRestored = 0
        if let defaults = lyricOffsetsDefaults, let incomingOffsets = payload.lyricOffsets, !incomingOffsets.isEmpty {
            lyricOffsetsRestored = mergeLyricOffsets(incomingOffsets, sourceIds: remappedSourceIds, defaults: defaults)
        }

        let smartRulesMerge: SmartRuleMergeResult?
        if let smartRuleStore, let incomingRules = payload.smartRules {
            smartRulesMerge = smartRuleStore.mergeBackup(incomingRules, sourceIds: remappedSourceIds)
            if let message = smartRuleStore.lastWriteError { throw BackupError.saveFailed(message) }
        } else {
            smartRulesMerge = nil
        }

        let safePluginURLs = payload.pluginSourceURLs.filter(isSafeHTTPURLString)
        return BackupImportSummary(
            favoritesAdded: favoritesAdded,
            playlistsAdded: playlistsAdded,
            subscriptionsAdded: subscriptionsAdded,
            remoteSourcesAdded: remoteSourcesAdded,
            pluginSourceURLs: safePluginURLs,
            curationMerge: curationMerge,
            playHistoryAdded: playHistoryAdded,
            customThemeRestored: customThemeRestored,
            lyricOffsetsRestored: lyricOffsetsRestored,
            smartRulesMerge: smartRulesMerge
        )
    }

    // MARK: - Lyric Offsets Helpers

    public static func readLyricOffsets(defaults: UserDefaults = .standard) -> [String: Double] {
        defaults.dictionary(forKey: lyricOffsetsStorageKey) as? [String: Double] ?? [:]
    }

    @discardableResult
    public static func mergeLyricOffsets(
        _ incoming: [String: Double],
        sourceIds: [String: String] = [:],
        defaults: UserDefaults = .standard
    ) -> Int {
        var existing = readLyricOffsets(defaults: defaults)
        var added = 0
        for (rawKey, offset) in incoming where offset.isFinite && abs(offset) >= 0.01 && abs(offset) <= 60 {
            let key: String = {
                guard !sourceIds.isEmpty, let range = rawKey.range(of: "::") else { return rawKey }
                let oldSrc = String(rawKey[..<range.lowerBound])
                guard let newSrc = sourceIds[oldSrc], newSrc != oldSrc else { return rawKey }
                return "\(newSrc)::\(rawKey[range.upperBound...])"
            }()
            if existing[key] == nil {
                existing[key] = offset
                added += 1
            }
        }
        if added > 0 {
            defaults.set(existing, forKey: lyricOffsetsStorageKey)
        }
        return added
    }

    // MARK: - Private Crypto & Sanitization Helpers

    private nonisolated static func generateRandomBytes(count: Int) -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let key = SymmetricKey(size: .bits256)
            key.withUnsafeBytes { raw in
                result.append(contentsOf: raw)
            }
        }
        return Data(result.prefix(count))
    }

    private nonisolated static func buildEncryptedHeader(version: UInt8, iterations: UInt32, salt: Data) -> Data {
        var header = Data(capacity: headerByteCount)
        header.append(encryptedMagic)
        header.append(version)
        var beIter = iterations.bigEndian
        Swift.withUnsafeBytes(of: &beIter) { header.append(contentsOf: $0) }
        header.append(salt)
        return header
    }

    /// Password key stretching (iterated SHA-256 with salt) followed by HKDF-SHA256 to derive the AES-256-GCM key.
    private nonisolated static func deriveEncryptionKey(
        password: String,
        salt: Data,
        iterations: UInt32
    ) -> SymmetricKey {
        let passwordBytes = Data(password.utf8)
        var initial = Data(capacity: salt.count + passwordBytes.count)
        initial.append(salt)
        initial.append(passwordBytes)

        var digest = Data(SHA256.hash(data: initial))
        var roundBuffer = Data(capacity: digest.count + salt.count)
        for _ in 1..<iterations {
            roundBuffer.removeAll(keepingCapacity: true)
            roundBuffer.append(digest)
            roundBuffer.append(salt)
            digest = Data(SHA256.hash(data: roundBuffer))
        }

        let inputKey = SymmetricKey(data: digest)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: salt,
            info: hkdfInfo,
            outputByteCount: 32
        )
    }

    /// Strips device-specific sandbox `file://` artwork URLs so backups remain portable across app updates/devices.
    private static func sanitizeTrackForBackup(_ track: Track) -> Track {
        let base = track.sanitizedForPersistence()
        guard let artworkURL = base.artworkURL, artworkURL.isFileURL else {
            return base
        }
        return Track(
            id: base.id,
            sourceId: base.sourceId,
            sourceKind: base.sourceKind,
            platformCode: base.platformCode,
            title: base.title,
            artist: base.artist,
            album: base.album,
            artworkURL: nil,
            duration: base.duration,
            rawPayload: base.rawPayload
        )
    }

    private static func isSafeHTTPURLString(_ raw: String) -> Bool {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false,
              url.user == nil,
              url.password == nil,
              LogRedactor.redact(raw) == raw else {
            return false
        }
        return true
    }
}

// MARK: - iCloud Drive Documents & Files Export-Import Helper

public struct BackupFileItem: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let fileName: String
    public let byteCount: Int64
    public let modifiedAt: Date
    public let isEncrypted: Bool

    public init(url: URL, fileName: String, byteCount: Int64, modifiedAt: Date, isEncrypted: Bool) {
        self.url = url
        self.fileName = fileName
        self.byteCount = byteCount
        self.modifiedAt = modifiedAt
        self.isEncrypted = isEncrypted
    }
}

public enum CloudDriveBackupHelper {
    public static let backupFolderName = "XinranBackups"

    public static func isICloudAvailable(fileManager: FileManager = .default) -> Bool {
        fileManager.ubiquityIdentityToken != nil && iCloudDocumentsDirectory(fileManager: fileManager) != nil
    }

    public static func iCloudDocumentsDirectory(fileManager: FileManager = .default) -> URL? {
        fileManager.url(forUbiquityContainerIdentifier: nil)?
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent(backupFolderName, isDirectory: true)
    }

    public static func localDocumentsBackupDirectory(fileManager: FileManager = .default) -> URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return docs.appendingPathComponent(backupFolderName, isDirectory: true)
    }

    public static func suggestedFileName(encrypted: Bool, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let ext = encrypted ? LibraryBackupService.encryptedFileExtension : "json"
        return "xinran-backup-\(formatter.string(from: date)).\(ext)"
    }

    public static func writeTemporaryExportFile(
        data: Data,
        encrypted: Bool,
        date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        let fileName = suggestedFileName(encrypted: encrypted, date: date)
        let url = fileManager.temporaryDirectory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    public static func saveToICloudDrive(
        data: Data,
        encrypted: Bool,
        fileName: String? = nil,
        date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let dir = iCloudDocumentsDirectory(fileManager: fileManager) else {
            throw BackupError.iCloudUnavailable
        }
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let resolvedName = fileName ?? suggestedFileName(encrypted: encrypted, date: date)
        let target = dir.appendingPathComponent(resolvedName)
        try data.write(to: target, options: .atomic)
        return target
    }

    public static func saveToLocalDocuments(
        data: Data,
        encrypted: Bool,
        fileName: String? = nil,
        date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        let dir = localDocumentsBackupDirectory(fileManager: fileManager)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let resolvedName = fileName ?? suggestedFileName(encrypted: encrypted, date: date)
        let target = dir.appendingPathComponent(resolvedName)
        try data.write(to: target, options: .atomic)
        return target
    }

    public static func listBackupFiles(
        in directory: URL,
        fileManager: FileManager = .default
    ) -> [BackupFileItem] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let allowedExts: Set<String> = [LibraryBackupService.encryptedFileExtension, "json"]
        return urls.compactMap { url in
            let ext = url.pathExtension.lowercased()
            guard allowedExts.contains(ext) else { return nil }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return BackupFileItem(
                url: url,
                fileName: url.lastPathComponent,
                byteCount: Int64(values?.fileSize ?? 0),
                modifiedAt: values?.contentModificationDate ?? .distantPast,
                isEncrypted: ext == LibraryBackupService.encryptedFileExtension
            )
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    public static func readBackupFile(at url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        return try Data(contentsOf: url)
    }
}
