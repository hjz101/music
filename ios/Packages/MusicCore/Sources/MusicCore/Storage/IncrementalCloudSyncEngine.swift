import CryptoKit
import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - CRDT Models

/// Second-accurate playback handoff payload replicated across devices via LWW.
public struct LivePlaybackHandoffState: Codable, Equatable, Sendable {
    public var deviceId: String
    public var deviceName: String
    public var track: Track
    public var positionSeconds: Double
    public var isPlaying: Bool
    public var updatedAt: Date

    public init(
        deviceId: String,
        deviceName: String,
        track: Track,
        positionSeconds: Double,
        isPlaying: Bool,
        updatedAt: Date = Date()
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.track = track
        self.positionSeconds = max(0, positionSeconds.isFinite ? positionSeconds : 0)
        self.isPlaying = isPlaying
        self.updatedAt = updatedAt
    }

    public var formattedPosition: String {
        let total = max(0, Int(positionSeconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    public func sanitized() -> LivePlaybackHandoffState {
        LivePlaybackHandoffState(
            deviceId: deviceId,
            deviceName: deviceName,
            track: track.sanitizedForPersistence(),
            positionSeconds: positionSeconds,
            isPlaying: isPlaying,
            updatedAt: updatedAt
        )
    }
}

/// Tombstone-preserving LWW-Element-Set entry for a favorited track.
public struct LWWFavoriteEntry: Codable, Equatable, Sendable {
    public var trackKey: String
    public var track: Track?
    public var isDeleted: Bool
    public var updatedAt: Date
    public var updatedByDeviceId: String?

    public init(
        trackKey: String,
        track: Track?,
        isDeleted: Bool,
        updatedAt: Date = Date(),
        updatedByDeviceId: String? = nil
    ) {
        self.trackKey = trackKey
        self.track = track
        self.isDeleted = isDeleted
        self.updatedAt = updatedAt
        self.updatedByDeviceId = updatedByDeviceId
    }

    public func sanitized() -> LWWFavoriteEntry {
        LWWFavoriteEntry(
            trackKey: trackKey,
            track: isDeleted ? nil : track?.sanitizedForPersistence(),
            isDeleted: isDeleted,
            updatedAt: updatedAt,
            updatedByDeviceId: updatedByDeviceId
        )
    }
}

/// Tombstone-preserving LWW-Element-Set entry for a user playlist.
public struct LWWPlaylistEntry: Codable, Equatable, Sendable {
    public var playlistId: String
    public var name: String
    public var tracks: [Track]
    public var isDeleted: Bool
    public var updatedAt: Date
    public var updatedByDeviceId: String?

    public init(
        playlistId: String,
        name: String,
        tracks: [Track],
        isDeleted: Bool,
        updatedAt: Date = Date(),
        updatedByDeviceId: String? = nil
    ) {
        self.playlistId = playlistId
        self.name = name
        self.tracks = tracks
        self.isDeleted = isDeleted
        self.updatedAt = updatedAt
        self.updatedByDeviceId = updatedByDeviceId
    }

    public func sanitized() -> LWWPlaylistEntry {
        LWWPlaylistEntry(
            playlistId: playlistId,
            name: name,
            tracks: isDeleted ? [] : tracks.map { $0.sanitizedForPersistence() },
            isDeleted: isDeleted,
            updatedAt: updatedAt,
            updatedByDeviceId: updatedByDeviceId
        )
    }
}

/// Tombstone-preserving LWW key-value entry covering lyric offsets, custom theme share code,
/// plugin subscription URLs, and playlist folders.
public struct LWWKeyValueEntry: Codable, Equatable, Sendable {
    public var key: String
    public var value: String?
    public var isDeleted: Bool
    public var updatedAt: Date
    public var updatedByDeviceId: String?

    public init(
        key: String,
        value: String?,
        isDeleted: Bool,
        updatedAt: Date = Date(),
        updatedByDeviceId: String? = nil
    ) {
        self.key = key
        self.value = value
        self.isDeleted = isDeleted
        self.updatedAt = updatedAt
        self.updatedByDeviceId = updatedByDeviceId
    }
}

/// Full replicated CRDT state document exchanged between devices.
public struct IncrementalSyncState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var lastSyncedAt: Date
    public var deviceId: String
    public var deviceName: String
    public var livePlayback: LivePlaybackHandoffState?
    public var favorites: [String: LWWFavoriteEntry]
    public var playlists: [String: LWWPlaylistEntry]
    public var settings: [String: LWWKeyValueEntry]

    public init(
        schemaVersion: Int = IncrementalSyncState.currentSchemaVersion,
        lastSyncedAt: Date = Date(),
        deviceId: String,
        deviceName: String,
        livePlayback: LivePlaybackHandoffState? = nil,
        favorites: [String: LWWFavoriteEntry] = [:],
        playlists: [String: LWWPlaylistEntry] = [:],
        settings: [String: LWWKeyValueEntry] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.lastSyncedAt = lastSyncedAt
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.livePlayback = livePlayback
        self.favorites = favorites
        self.playlists = playlists
        self.settings = settings
    }

    /// Strips any sensitive track fields/URLs before uploading to remote storage.
    public func sanitizedForUpload() -> IncrementalSyncState {
        IncrementalSyncState(
            schemaVersion: schemaVersion,
            lastSyncedAt: lastSyncedAt,
            deviceId: deviceId,
            deviceName: deviceName,
            livePlayback: livePlayback?.sanitized(),
            favorites: favorites.mapValues { $0.sanitized() },
            playlists: playlists.mapValues { $0.sanitized() },
            settings: settings
        )
    }

    public var activeFavoritesCount: Int {
        favorites.values.filter { !$0.isDeleted }.count
    }

    public var deletedFavoritesCount: Int {
        favorites.values.filter(\.isDeleted).count
    }

    public var activePlaylistsCount: Int {
        playlists.values.filter { !$0.isDeleted }.count
    }

    public var activeSettingsCount: Int {
        settings.values.filter { !$0.isDeleted }.count
    }
}

public struct IncrementalSyncMergeResult: Equatable, Sendable {
    public let merged: IncrementalSyncState
    public let addedFavorites: Int
    public let removedFavorites: Int
    public let updatedPlaylists: Int
    public let updatedSettings: Int
    public let remotePlaybackAvailable: LivePlaybackHandoffState?

    public init(
        merged: IncrementalSyncState,
        addedFavorites: Int,
        removedFavorites: Int,
        updatedPlaylists: Int,
        updatedSettings: Int,
        remotePlaybackAvailable: LivePlaybackHandoffState?
    ) {
        self.merged = merged
        self.addedFavorites = addedFavorites
        self.removedFavorites = removedFavorites
        self.updatedPlaylists = updatedPlaylists
        self.updatedSettings = updatedSettings
        self.remotePlaybackAvailable = remotePlaybackAvailable
    }

    public var hasChanges: Bool {
        addedFavorites > 0 || removedFavorites > 0 || updatedPlaylists > 0 || updatedSettings > 0
    }
}

// MARK: - Well-Known CRDT Setting Keys

public enum IncrementalSyncSettingKey {
    public static let lyricOffsetPrefix = "lyricOffset::"
    public static let customThemeShareCode = "customTheme.shareCode"
    public static let pluginSubscriptionPrefix = "pluginSubscription::"
    public static let folderOrder = "playlistFolderOrder"
    public static let playlistFolderPrefix = "playlistFolder::"

    public static func lyricOffset(trackKey: String) -> String {
        lyricOffsetPrefix + trackKey
    }

    public static func pluginSubscription(urlString: String) -> String {
        pluginSubscriptionPrefix + urlString
    }

    public static func playlistFolder(folderId: String) -> String {
        playlistFolderPrefix + folderId
    }
}

// MARK: - Pure CRDT Merger

/// Deterministic, commutative, associative, and idempotent LWW-Element-Set CRDT merger.
/// Equal timestamps are tie-broken deterministically by writer `deviceId` (lexicographically higher wins).
public enum IncrementalSyncMerger {
    public static func merge(
        local: IncrementalSyncState,
        remote: IncrementalSyncState
    ) -> IncrementalSyncMergeResult {
        var mergedFavorites: [String: LWWFavoriteEntry] = [:]
        let allFavoriteKeys = Set(local.favorites.keys).union(remote.favorites.keys)
        mergedFavorites.reserveCapacity(allFavoriteKeys.count)

        var addedFavorites = 0
        var removedFavorites = 0

        for key in allFavoriteKeys {
            let localEntry = local.favorites[key]
            let remoteEntry = remote.favorites[key]
            let winner: LWWFavoriteEntry
            switch (localEntry, remoteEntry) {
            case (let l?, let r?):
                winner = pickFavorite(
                    lhs: l,
                    lhsFallbackDevice: local.deviceId,
                    rhs: r,
                    rhsFallbackDevice: remote.deviceId
                )
            case (let l?, nil):
                winner = l
            case (nil, let r?):
                winner = r
            case (nil, nil):
                continue
            }
            mergedFavorites[key] = winner

            let wasActive = localEntry.map { !$0.isDeleted } ?? false
            let isActive = !winner.isDeleted
            if !wasActive && isActive {
                addedFavorites += 1
            } else if wasActive && !isActive {
                removedFavorites += 1
            }
        }

        var mergedPlaylists: [String: LWWPlaylistEntry] = [:]
        let allPlaylistKeys = Set(local.playlists.keys).union(remote.playlists.keys)
        mergedPlaylists.reserveCapacity(allPlaylistKeys.count)
        var updatedPlaylists = 0

        for key in allPlaylistKeys {
            let localEntry = local.playlists[key]
            let remoteEntry = remote.playlists[key]
            let winner: LWWPlaylistEntry
            switch (localEntry, remoteEntry) {
            case (let l?, let r?):
                winner = pickPlaylist(
                    lhs: l,
                    lhsFallbackDevice: local.deviceId,
                    rhs: r,
                    rhsFallbackDevice: remote.deviceId
                )
            case (let l?, nil):
                winner = l
            case (nil, let r?):
                winner = r
            case (nil, nil):
                continue
            }
            mergedPlaylists[key] = winner
            if winner != localEntry {
                updatedPlaylists += 1
            }
        }

        var mergedSettings: [String: LWWKeyValueEntry] = [:]
        let allSettingKeys = Set(local.settings.keys).union(remote.settings.keys)
        mergedSettings.reserveCapacity(allSettingKeys.count)
        var updatedSettings = 0

        for key in allSettingKeys {
            let localEntry = local.settings[key]
            let remoteEntry = remote.settings[key]
            let winner: LWWKeyValueEntry
            switch (localEntry, remoteEntry) {
            case (let l?, let r?):
                winner = pickSetting(
                    lhs: l,
                    lhsFallbackDevice: local.deviceId,
                    rhs: r,
                    rhsFallbackDevice: remote.deviceId
                )
            case (let l?, nil):
                winner = l
            case (nil, let r?):
                winner = r
            case (nil, nil):
                continue
            }
            mergedSettings[key] = winner
            if winner != localEntry {
                updatedSettings += 1
            }
        }

        let mergedPlayback: LivePlaybackHandoffState?
        let remotePlaybackAvailable: LivePlaybackHandoffState?

        switch (local.livePlayback, remote.livePlayback) {
        case (let l?, let r?):
            if l == r {
                mergedPlayback = l
                remotePlaybackAvailable = nil
            } else if isPlaybackNewer(r, than: l) {
                mergedPlayback = r
                remotePlaybackAvailable = (r.deviceId != local.deviceId) ? r : nil
            } else {
                mergedPlayback = l
                remotePlaybackAvailable = nil
            }
        case (let l?, nil):
            mergedPlayback = l
            remotePlaybackAvailable = nil
        case (nil, let r?):
            mergedPlayback = r
            remotePlaybackAvailable = (r.deviceId != local.deviceId) ? r : nil
        case (nil, nil):
            mergedPlayback = nil
            remotePlaybackAvailable = nil
        }

        let merged = IncrementalSyncState(
            schemaVersion: max(local.schemaVersion, remote.schemaVersion),
            lastSyncedAt: max(local.lastSyncedAt, remote.lastSyncedAt),
            deviceId: local.deviceId,
            deviceName: local.deviceName,
            livePlayback: mergedPlayback,
            favorites: mergedFavorites,
            playlists: mergedPlaylists,
            settings: mergedSettings
        )

        return IncrementalSyncMergeResult(
            merged: merged,
            addedFavorites: addedFavorites,
            removedFavorites: removedFavorites,
            updatedPlaylists: updatedPlaylists,
            updatedSettings: updatedSettings,
            remotePlaybackAvailable: remotePlaybackAvailable
        )
    }

    public static func isPlaybackNewer(
        _ candidate: LivePlaybackHandoffState,
        than baseline: LivePlaybackHandoffState
    ) -> Bool {
        if candidate.updatedAt != baseline.updatedAt {
            return candidate.updatedAt > baseline.updatedAt
        }
        if candidate.deviceId != baseline.deviceId {
            return candidate.deviceId > baseline.deviceId
        }
        if candidate.positionSeconds != baseline.positionSeconds {
            return candidate.positionSeconds > baseline.positionSeconds
        }
        if candidate.isPlaying != baseline.isPlaying {
            return candidate.isPlaying
        }
        return candidate.track.id > baseline.track.id
    }

    private static func compareTimestampAndDevice(
        lhsDate: Date,
        lhsDevice: String,
        rhsDate: Date,
        rhsDevice: String
    ) -> ComparisonResult {
        if lhsDate != rhsDate {
            return lhsDate > rhsDate ? .orderedDescending : .orderedAscending
        }
        if lhsDevice != rhsDevice {
            return lhsDevice > rhsDevice ? .orderedDescending : .orderedAscending
        }
        return .orderedSame
    }

    private static func pickFavorite(
        lhs: LWWFavoriteEntry,
        lhsFallbackDevice: String,
        rhs: LWWFavoriteEntry,
        rhsFallbackDevice: String
    ) -> LWWFavoriteEntry {
        if lhs == rhs { return lhs }
        let cmp = compareTimestampAndDevice(
            lhsDate: lhs.updatedAt,
            lhsDevice: lhs.updatedByDeviceId ?? lhsFallbackDevice,
            rhsDate: rhs.updatedAt,
            rhsDevice: rhs.updatedByDeviceId ?? rhsFallbackDevice
        )
        switch cmp {
        case .orderedDescending: return lhs
        case .orderedAscending: return rhs
        case .orderedSame:
            if lhs.isDeleted != rhs.isDeleted {
                return lhs.isDeleted ? rhs : lhs
            }
            return (lhs.track?.title ?? "") >= (rhs.track?.title ?? "") ? lhs : rhs
        }
    }

    private static func pickPlaylist(
        lhs: LWWPlaylistEntry,
        lhsFallbackDevice: String,
        rhs: LWWPlaylistEntry,
        rhsFallbackDevice: String
    ) -> LWWPlaylistEntry {
        if lhs == rhs { return lhs }
        let cmp = compareTimestampAndDevice(
            lhsDate: lhs.updatedAt,
            lhsDevice: lhs.updatedByDeviceId ?? lhsFallbackDevice,
            rhsDate: rhs.updatedAt,
            rhsDevice: rhs.updatedByDeviceId ?? rhsFallbackDevice
        )
        switch cmp {
        case .orderedDescending: return lhs
        case .orderedAscending: return rhs
        case .orderedSame:
            if lhs.isDeleted != rhs.isDeleted {
                return lhs.isDeleted ? rhs : lhs
            }
            if lhs.name != rhs.name {
                return lhs.name > rhs.name ? lhs : rhs
            }
            return lhs.tracks.count >= rhs.tracks.count ? lhs : rhs
        }
    }

    private static func pickSetting(
        lhs: LWWKeyValueEntry,
        lhsFallbackDevice: String,
        rhs: LWWKeyValueEntry,
        rhsFallbackDevice: String
    ) -> LWWKeyValueEntry {
        if lhs == rhs { return lhs }
        let cmp = compareTimestampAndDevice(
            lhsDate: lhs.updatedAt,
            lhsDevice: lhs.updatedByDeviceId ?? lhsFallbackDevice,
            rhsDate: rhs.updatedAt,
            rhsDevice: rhs.updatedByDeviceId ?? rhsFallbackDevice
        )
        switch cmp {
        case .orderedDescending: return lhs
        case .orderedAscending: return rhs
        case .orderedSame:
            if lhs.isDeleted != rhs.isDeleted {
                return lhs.isDeleted ? rhs : lhs
            }
            return (lhs.value ?? "") >= (rhs.value ?? "") ? lhs : rhs
        }
    }
}

// MARK: - Errors

public enum IncrementalSyncError: Error, LocalizedError, Equatable, Sendable {
    case webDAVSourceNotConfigured
    case invalidServerURL
    case missingBearerToken
    case unauthorized
    case payloadTooLarge(maxBytes: Int)
    case httpError(statusCode: Int, detail: String)
    case passphraseRequired
    case decryptionFailed
    case invalidPayload
    case invalidLocalState
    case syncInProgress

    public var errorDescription: String? {
        switch self {
        case .webDAVSourceNotConfigured:
            return "未选择可用的 WebDAV 远程源，请先在「音源」中添加 WebDAV。"
        case .invalidServerURL:
            return "自建同步服务器地址无效，请输入合法的 http:// 或 https:// 域名。"
        case .missingBearerToken:
            return "请先配置自建同步服务器的访问令牌（Bearer Token）。"
        case .unauthorized:
            return "同步鉴权失败（401/403），请检查 Bearer Token 或 WebDAV 账号密码。"
        case .payloadTooLarge(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "同步数据超过体积上限（最大 \(mb) MB）。"
        case .httpError(let code, let detail):
            if detail.isEmpty {
                return "同步请求失败（HTTP \(code)）。"
            }
            return "同步请求失败（HTTP \(code)）：\(detail)"
        case .passphraseRequired:
            return "请先启用端到端加密并输入同步口令。"
        case .decryptionFailed:
            return "云端同步文件解密失败，请检查端到端同步口令是否正确。"
        case .invalidLocalState:
            return "本地同步记录或资料库读取失败，已停止同步以保护现有数据。"
        case .syncInProgress:
            return "正在同步，请稍后重试。"
        case .invalidPayload:
            return "无法解析云端同步数据格式。"
        }
    }
}

// MARK: - Dual-Transport Sync Client

/// Dual-transport client supporting:
/// - Transport A: WebDAV Zero-Server Mode (`/XinranSync/xinran-crdt-sync-v1.json` & `/XinranSync/xinran-live-playback.json`, auto `MKCOL`, optional AES-256-GCM encryption via CryptoKit).
/// - Transport B: Self-Hosted Sync Server / Cloudflare Worker (`GET/PUT <baseURL>/v1/sync/state` & `/v1/sync/playback`, Bearer token auth).
public final class IncrementalCloudSyncClient: Sendable {
    public static let webDAVSyncDirectory = "XinranSync"
    public static let webDAVStateRelativePath = "XinranSync/xinran-crdt-sync-v1.json"
    public static let webDAVPlaybackRelativePath = "XinranSync/xinran-live-playback.json"
    public static let defaultMaxPayloadBytes = 8 * 1024 * 1024 // 8 MB

    private let httpClient: any HTTPBridgeClient
    private let maxPayloadBytes: Int
    private let kdfIterations: UInt32

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        maxPayloadBytes: Int = IncrementalCloudSyncClient.defaultMaxPayloadBytes,
        kdfIterations: UInt32 = LibraryBackupService.defaultKDFIterations
    ) {
        self.httpClient = httpClient
        self.maxPayloadBytes = max(1024, maxPayloadBytes)
        self.kdfIterations = max(1_000, kdfIterations)
    }

    // MARK: Transport A — WebDAV Zero-Server Mode

    public func fetchState(
        from provider: WebDAVProvider,
        passphrase: String? = nil
    ) async throws -> IncrementalSyncState? {
        try await fetchFromWebDAV(
            IncrementalSyncState.self,
            provider: provider,
            relativePath: Self.webDAVStateRelativePath,
            passphrase: passphrase
        )
    }

    public func pushState(
        _ state: IncrementalSyncState,
        to provider: WebDAVProvider,
        passphrase: String? = nil
    ) async throws {
        try await pushToWebDAV(
            state.sanitizedForUpload(),
            provider: provider,
            relativePath: Self.webDAVStateRelativePath,
            passphrase: passphrase
        )
    }

    public func fetchLivePlayback(
        from provider: WebDAVProvider,
        passphrase: String? = nil
    ) async throws -> LivePlaybackHandoffState? {
        try await fetchFromWebDAV(
            LivePlaybackHandoffState.self,
            provider: provider,
            relativePath: Self.webDAVPlaybackRelativePath,
            passphrase: passphrase
        )
    }

    public func pushLivePlayback(
        _ playback: LivePlaybackHandoffState,
        to provider: WebDAVProvider,
        passphrase: String? = nil
    ) async throws {
        try await pushToWebDAV(
            playback.sanitized(),
            provider: provider,
            relativePath: Self.webDAVPlaybackRelativePath,
            passphrase: passphrase
        )
    }

    private func fetchFromWebDAV<T: Decodable>(
        _ type: T.Type,
        provider: WebDAVProvider,
        relativePath: String,
        passphrase: String?
    ) async throws -> T? {
        let rawData: Data
        do {
            rawData = try await provider.downloadFile(relativePath: relativePath, maxBytes: maxPayloadBytes)
        } catch WebDAVError.notFound {
            return nil
        } catch WebDAVError.fileTooLarge(let limit) {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: limit)
        } catch WebDAVError.httpError(let status, let detail) {
            if status == 401 || status == 403 {
                throw IncrementalSyncError.unauthorized
            }
            throw IncrementalSyncError.httpError(statusCode: status, detail: detail)
        }
        guard !rawData.isEmpty else { return nil }
        return try decodePayload(type, from: rawData, passphrase: passphrase)
    }

    private func pushToWebDAV<T: Encodable>(
        _ value: T,
        provider: WebDAVProvider,
        relativePath: String,
        passphrase: String?
    ) async throws {
        let (wireData, contentType) = try encodePayload(value, passphrase: passphrase)
        guard wireData.count <= maxPayloadBytes else {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: maxPayloadBytes)
        }
        do {
            _ = try await provider.uploadFile(
                relativePath: relativePath,
                data: wireData,
                contentType: contentType
            )
        } catch WebDAVError.httpError(let status, let detail) {
            if status == 401 || status == 403 {
                throw IncrementalSyncError.unauthorized
            }
            throw IncrementalSyncError.httpError(statusCode: status, detail: detail)
        }
    }

    // MARK: Transport B — Custom Self-Hosted Sync Server / Cloudflare Worker

    public func fetchState(
        fromServer baseURL: URL,
        bearerToken: String,
        passphrase: String? = nil
    ) async throws -> IncrementalSyncState? {
        try await fetchFromServer(
            IncrementalSyncState.self,
            baseURL: baseURL,
            endpointPath: "v1/sync/state",
            bearerToken: bearerToken,
            passphrase: passphrase
        )
    }

    public func pushState(
        _ state: IncrementalSyncState,
        toServer baseURL: URL,
        bearerToken: String,
        passphrase: String? = nil
    ) async throws {
        try await pushToServer(
            state.sanitizedForUpload(),
            baseURL: baseURL,
            endpointPath: "v1/sync/state",
            bearerToken: bearerToken,
            passphrase: passphrase
        )
    }

    public func fetchLivePlayback(
        fromServer baseURL: URL,
        bearerToken: String,
        passphrase: String? = nil
    ) async throws -> LivePlaybackHandoffState? {
        try await fetchFromServer(
            LivePlaybackHandoffState.self,
            baseURL: baseURL,
            endpointPath: "v1/sync/playback",
            bearerToken: bearerToken,
            passphrase: passphrase
        )
    }

    public func pushLivePlayback(
        _ playback: LivePlaybackHandoffState,
        toServer baseURL: URL,
        bearerToken: String,
        passphrase: String? = nil
    ) async throws {
        try await pushToServer(
            playback.sanitized(),
            baseURL: baseURL,
            endpointPath: "v1/sync/playback",
            bearerToken: bearerToken,
            passphrase: passphrase
        )
    }

    public static func validatedServerBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw IncrementalSyncError.invalidServerURL
        }
        return url
    }

    private func endpointURL(baseURL: URL, endpointPath: String) throws -> URL {
        let validated = try Self.validatedServerBaseURL(baseURL.absoluteString)
        guard var components = URLComponents(url: validated, resolvingAgainstBaseURL: false) else {
            throw IncrementalSyncError.invalidServerURL
        }
        let existingPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanEndpoint = endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = existingPath.isEmpty ? "/\(cleanEndpoint)" : "/\(existingPath)/\(cleanEndpoint)"
        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            throw IncrementalSyncError.invalidServerURL
        }
        return url
    }

    private func fetchFromServer<T: Decodable>(
        _ type: T.Type,
        baseURL: URL,
        endpointPath: String,
        bearerToken: String,
        passphrase: String?
    ) async throws -> T? {
        let token = bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw IncrementalSyncError.missingBearerToken
        }
        let url = try endpointURL(baseURL: baseURL, endpointPath: endpointPath)
        let response: HTTPBridgeResponse
        do {
            response = try await httpClient.send(
                HTTPBridgeRequest(
                    url: url,
                    method: "GET",
                    headers: [
                        "Authorization": "Bearer \(token)",
                        "Accept": "application/json, application/octet-stream"
                    ],
                    body: nil,
                    timeoutSeconds: 20,
                    followMax: 0,
                    maxResponseBytes: maxPayloadBytes
                )
            )
        } catch HTTPBridgeError.responseTooLarge(let limit) {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: limit)
        }

        if response.statusCode == 404 || response.statusCode == 204 {
            return nil
        }
        if response.statusCode == 401 || response.statusCode == 403 {
            throw IncrementalSyncError.unauthorized
        }
        if response.statusCode == 413 {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: maxPayloadBytes)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw IncrementalSyncError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
        guard !response.bodyData.isEmpty else { return nil }
        return try decodePayload(type, from: response.bodyData, passphrase: passphrase)
    }

    private func pushToServer<T: Encodable>(
        _ value: T,
        baseURL: URL,
        endpointPath: String,
        bearerToken: String,
        passphrase: String?
    ) async throws {
        let token = bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw IncrementalSyncError.missingBearerToken
        }
        let url = try endpointURL(baseURL: baseURL, endpointPath: endpointPath)
        let (wireData, contentType) = try encodePayload(value, passphrase: passphrase)
        guard wireData.count <= maxPayloadBytes else {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: maxPayloadBytes)
        }

        let response = try await httpClient.send(
            HTTPBridgeRequest(
                url: url,
                method: "PUT",
                headers: [
                    "Authorization": "Bearer \(token)",
                    "Content-Type": contentType
                ],
                body: wireData,
                timeoutSeconds: 20,
                followMax: 0,
                maxResponseBytes: 64 * 1024
            )
        )

        if response.statusCode == 401 || response.statusCode == 403 {
            throw IncrementalSyncError.unauthorized
        }
        if response.statusCode == 413 {
            throw IncrementalSyncError.payloadTooLarge(maxBytes: maxPayloadBytes)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw IncrementalSyncError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
    }

    // MARK: Serialization & Optional AES-256-GCM Encryption

    public func encodePayload<T: Encodable>(
        _ value: T,
        passphrase: String?
    ) throws -> (data: Data, contentType: String) {
        let jsonData = try Self.makeEncoder().encode(value)
        let trimmedPass = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedPass.isEmpty {
            return (jsonData, "application/json; charset=utf-8")
        }
        let encrypted = try LibraryBackupService.encryptBackupData(
            jsonData,
            password: trimmedPass,
            iterations: kdfIterations
        )
        return (encrypted, "application/octet-stream")
    }

    public func decodePayload<T: Decodable>(
        _ type: T.Type,
        from rawData: Data,
        passphrase: String?
    ) throws -> T {
        let jsonData: Data
        if LibraryBackupService.isEncryptedBackup(rawData) {
            let trimmedPass = passphrase?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmedPass.isEmpty else {
                throw IncrementalSyncError.passphraseRequired
            }
            do {
                jsonData = try LibraryBackupService.decryptBackupData(rawData, password: trimmedPass)
            } catch BackupError.decryptionFailed {
                throw IncrementalSyncError.decryptionFailed
            } catch {
                throw IncrementalSyncError.invalidPayload
            }
        } else {
            jsonData = rawData
        }

        do {
            return try Self.makeDecoder().decode(type, from: jsonData)
        } catch {
            throw IncrementalSyncError.invalidPayload
        }
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let formatted = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
            try container.encode(formatted)
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(str) {
                    return date
                }
                if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(str) {
                    return date
                }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
            }
            if let ts = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: ts)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date value")
        }
        return decoder
    }
}

// MARK: - Observable Store

@Observable
@MainActor
public final class IncrementalCloudSyncStore {
    public enum SyncTransportMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case webdav
        case customServer

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .webdav: return "WebDAV 零服务器"
            case .customServer: return "自建 Sync Server"
            }
        }
    }

    public static let shared = IncrementalCloudSyncStore()

    private struct PersistedEnvelope: Codable {
        var state: IncrementalSyncState
        var playlistIdMap: [String: String]
        var folderIdMap: [String: String]
    }

    private enum DefaultsKeys {
        static let transportMode = "com.hjz101.music.incrementalSync.transportMode"
        static let webdavSourceId = "com.hjz101.music.incrementalSync.webdavSourceId"
        static let customServerURL = "com.hjz101.music.incrementalSync.customServerURL"
        static let autoSyncEnabled = "com.hjz101.music.incrementalSync.autoSyncEnabled"
        static let syncIntervalMinutes = "com.hjz101.music.incrementalSync.syncIntervalMinutes"
        static let encryptionEnabled = "com.hjz101.music.incrementalSync.encryptionEnabled"
        static let deviceId = "com.hjz101.music.incrementalSync.deviceId"
        static let deviceName = "com.hjz101.music.incrementalSync.deviceName"
        static let lastSyncDate = "com.hjz101.music.incrementalSync.lastSyncDate"
        static let lastMergeSummary = "com.hjz101.music.incrementalSync.lastMergeSummary"
    }

    private enum SecretKeys {
        static let customServerBearerToken = "incrementalSync.customServer.bearerToken"
        static let encryptionPassphrase = "incrementalSync.e2e.passphrase"
    }

    public var transportMode: SyncTransportMode {
        didSet {
            defaults.set(transportMode.rawValue, forKey: DefaultsKeys.transportMode)
            if transportMode != oldValue { scheduleChanged(destinationChanged: true) }
        }
    }

    public var webdavSourceId: String {
        didSet {
            defaults.set(webdavSourceId, forKey: DefaultsKeys.webdavSourceId)
            if webdavSourceId != oldValue { scheduleChanged(destinationChanged: true) }
        }
    }

    public var customServerURL: String {
        didSet {
            defaults.set(customServerURL, forKey: DefaultsKeys.customServerURL)
            if customServerURL != oldValue { scheduleChanged(destinationChanged: true) }
        }
    }

    public var autoSyncEnabled: Bool {
        didSet {
            defaults.set(autoSyncEnabled, forKey: DefaultsKeys.autoSyncEnabled)
            if autoSyncEnabled != oldValue { scheduleChanged(destinationChanged: false) }
        }
    }

    public var syncIntervalMinutes: Int {
        didSet {
            let clamped = max(1, min(120, syncIntervalMinutes))
            if clamped != syncIntervalMinutes {
                syncIntervalMinutes = clamped
                return
            }
            defaults.set(clamped, forKey: DefaultsKeys.syncIntervalMinutes)
            if clamped != oldValue { scheduleChanged(destinationChanged: false) }
        }
    }

    public var encryptionEnabled: Bool {
        didSet {
            defaults.set(encryptionEnabled, forKey: DefaultsKeys.encryptionEnabled)
            if encryptionEnabled != oldValue { scheduleChanged(destinationChanged: true) }
        }
    }

    public let deviceId: String

    public var deviceName: String {
        didSet {
            let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let effective = trimmed.isEmpty ? Self.defaultDeviceName() : String(trimmed.prefix(48))
            if effective != deviceName {
                deviceName = effective
                return
            }
            defaults.set(effective, forKey: DefaultsKeys.deviceName)
            localState.deviceName = effective
            persistEnvelope()
        }
    }

    @ObservationIgnored public var onAutomaticSyncSettingsChanged: (@MainActor () -> Void)?
    @ObservationIgnored private var automaticSyncRevision = 0
    private var destinationRevision = 0
    private var lastAutomaticAttempt: Date?
    public private(set) var lastSyncDate: Date?
    public private(set) var lastMergeSummary: String?
    public private(set) var lastMergeResult: IncrementalSyncMergeResult?
    public private(set) var latestOtherDevicePlayback: LivePlaybackHandoffState?
    public private(set) var isSyncing: Bool = false
    public private(set) var lastError: String?
    public private(set) var localState: IncrementalSyncState

    private let defaults: UserDefaults
    private let storageURL: URL
    private let secretStore: any SecretStore
    private let client: IncrementalCloudSyncClient
    private var envelopeUnreadable = false
    private var playlistIdMap: [String: String] = [:] // crdtPlaylistId -> localPlaylistId
    private var folderIdMap: [String: String] = [:]   // crdtFolderId -> localFolderId

    public init(
        defaults: UserDefaults = .standard,
        storageURL: URL? = nil,
        secretStore: any SecretStore = KeychainSecretStore(),
        client: IncrementalCloudSyncClient = IncrementalCloudSyncClient()
    ) {
        self.defaults = defaults
        self.storageURL = storageURL ?? Self.defaultStorageURL()
        self.secretStore = secretStore
        self.client = client

        let resolvedDeviceId: String
        if let stored = defaults.string(forKey: DefaultsKeys.deviceId), !stored.isEmpty {
            resolvedDeviceId = stored
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: DefaultsKeys.deviceId)
            resolvedDeviceId = generated
        }
        self.deviceId = resolvedDeviceId

        let resolvedDeviceName: String
        if let storedName = defaults.string(forKey: DefaultsKeys.deviceName), !storedName.isEmpty {
            resolvedDeviceName = storedName
        } else {
            resolvedDeviceName = Self.defaultDeviceName()
            defaults.set(resolvedDeviceName, forKey: DefaultsKeys.deviceName)
        }
        self.deviceName = resolvedDeviceName

        if let rawMode = defaults.string(forKey: DefaultsKeys.transportMode),
           let mode = SyncTransportMode(rawValue: rawMode) {
            self.transportMode = mode
        } else {
            self.transportMode = .webdav
        }
        self.webdavSourceId = defaults.string(forKey: DefaultsKeys.webdavSourceId) ?? ""
        self.customServerURL = defaults.string(forKey: DefaultsKeys.customServerURL) ?? ""
        self.autoSyncEnabled = defaults.bool(forKey: DefaultsKeys.autoSyncEnabled)
        let savedInterval = defaults.integer(forKey: DefaultsKeys.syncIntervalMinutes)
        self.syncIntervalMinutes = savedInterval > 0 ? max(1, min(120, savedInterval)) : 5
        self.encryptionEnabled = defaults.bool(forKey: DefaultsKeys.encryptionEnabled)

        if let timestamp = defaults.object(forKey: DefaultsKeys.lastSyncDate) as? Double {
            self.lastSyncDate = Date(timeIntervalSince1970: timestamp)
        }
        self.lastMergeSummary = defaults.string(forKey: DefaultsKeys.lastMergeSummary)

        let empty = IncrementalSyncState(
            schemaVersion: IncrementalSyncState.currentSchemaVersion,
            lastSyncedAt: .distantPast,
            deviceId: resolvedDeviceId,
            deviceName: resolvedDeviceName
        )
        self.localState = empty
        loadEnvelope()
        if let playback = localState.livePlayback, playback.deviceId != resolvedDeviceId {
            self.latestOtherDevicePlayback = playback
        }
    }

    // MARK: - Keychain Secrets

    public func saveCustomServerToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (try secretStore.get(forKey: SecretKeys.customServerBearerToken) ?? "") else { return }
        if trimmed.isEmpty {
            try secretStore.delete(forKey: SecretKeys.customServerBearerToken)
        } else {
            try secretStore.set(trimmed, forKey: SecretKeys.customServerBearerToken)
        }
        scheduleChanged(destinationChanged: true)
    }

    public func loadCustomServerToken() -> String {
        (try? secretStore.get(forKey: SecretKeys.customServerBearerToken)) ?? ""
    }

    public func hasCustomServerToken() -> Bool {
        !loadCustomServerToken().isEmpty
    }

    public func saveEncryptionPassphrase(_ passphrase: String) throws {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (try secretStore.get(forKey: SecretKeys.encryptionPassphrase) ?? "") else { return }
        if trimmed.isEmpty {
            try secretStore.delete(forKey: SecretKeys.encryptionPassphrase)
        } else {
            try secretStore.set(trimmed, forKey: SecretKeys.encryptionPassphrase)
        }
        scheduleChanged(destinationChanged: true)
    }

    public func loadEncryptionPassphrase() -> String {
        (try? secretStore.get(forKey: SecretKeys.encryptionPassphrase)) ?? ""
    }

    public func hasEncryptionPassphrase() -> Bool {
        !loadEncryptionPassphrase().isEmpty
    }

    // MARK: - Automatic sync

    private func scheduleChanged(destinationChanged: Bool) {
        if destinationChanged { destinationRevision &+= 1 }
        automaticSyncRevision &+= 1
        lastAutomaticAttempt = nil
        onAutomaticSyncSettingsChanged?()
    }

    public var automaticSyncInterval: TimeInterval { TimeInterval(syncIntervalMinutes) * 60 }

    public func canSyncAutomatically(remoteLibraryManager: RemoteLibraryManager?) -> Bool {
        guard autoSyncEnabled, !AppExperienceModesStore.isOffline, !envelopeUnreadable,
              !encryptionEnabled || hasEncryptionPassphrase() else { return false }
        switch transportMode {
        case .customServer:
            return (try? resolveCustomServerCredentials()) != nil
        case .webdav:
            return !webdavSourceId.isEmpty && remoteLibraryManager?.webDAVProvider(forSourceId: webdavSourceId) != nil
        }
    }

    private func automaticDelay(at now: Date) -> TimeInterval {
        guard let previous = [lastAutomaticAttempt, lastSyncDate].compactMap({ $0 }).max(),
              previous <= now else { return 0 }
        return max(0, automaticSyncInterval - now.timeIntervalSince(previous))
    }

    /// Runs once for a system refresh or repeatedly while the foreground owner is active.
    /// A cancellation or a settings change ends this loop without starting another transfer.
    public func runAutomaticSync(
        remoteLibraryManager: RemoteLibraryManager?, repeating: Bool,
        now: @MainActor () -> Date = { Date() },
        wait: @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        sync: @MainActor () async throws -> Void
    ) async {
        let revision = automaticSyncRevision
        while !Task.isCancelled, revision == automaticSyncRevision,
              canSyncAutomatically(remoteLibraryManager: remoteLibraryManager) {
            let time = now()
            let delay = automaticDelay(at: time)
            if delay == 0 && !isSyncing {
                let previousAttempt = lastAutomaticAttempt
                lastAutomaticAttempt = time
                do {
                    try await sync()
                } catch {
                    if Task.isCancelled || error is CancellationError {
                        lastAutomaticAttempt = previousAttempt
                        return
                    }
                    lastError = LogRedactor.redact(error.localizedDescription)
                }
            }
            guard repeating, !Task.isCancelled, revision == automaticSyncRevision else { return }
            let next = automaticDelay(at: now())
            do { try await wait(next > 0 ? next : automaticSyncInterval) }
            catch { return }
        }
    }

    // MARK: - Record Local CRDT Mutations

    public func recordFavoriteChange(track: Track, isFavorite: Bool, at date: Date = Date()) {
        let key = Self.trackKey(track)
        localState.favorites[key] = LWWFavoriteEntry(
            trackKey: key,
            track: isFavorite ? track.sanitizedForPersistence() : nil,
            isDeleted: !isFavorite,
            updatedAt: date,
            updatedByDeviceId: deviceId
        )
        persistEnvelope()
    }

    public func recordPlaylistChange(
        playlistId: String,
        name: String,
        tracks: [Track],
        isDeleted: Bool = false,
        at date: Date = Date()
    ) {
        let canonicalId = canonicalPlaylistId(forLocalId: playlistId)
        localState.playlists[canonicalId] = LWWPlaylistEntry(
            playlistId: canonicalId,
            name: name,
            tracks: isDeleted ? [] : tracks.map { $0.sanitizedForPersistence() },
            isDeleted: isDeleted,
            updatedAt: date,
            updatedByDeviceId: deviceId
        )
        persistEnvelope()
    }

    public func recordLyricOffsetChange(
        trackKey: String,
        offsetSeconds: Double?,
        at date: Date = Date()
    ) {
        let key = IncrementalSyncSettingKey.lyricOffset(trackKey: trackKey)
        if let offsetSeconds, offsetSeconds.isFinite, abs(offsetSeconds) >= 0.01, abs(offsetSeconds) <= 60 {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: String(format: "%.3f", offsetSeconds),
                isDeleted: false,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        } else {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: nil,
                isDeleted: true,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        }
        persistEnvelope()
    }

    public func recordCustomThemeChange(_ config: CustomThemeConfig, at date: Date = Date()) {
        let key = IncrementalSyncSettingKey.customThemeShareCode
        if config.isEnabled, let shareCode = config.encodeShareCode() {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: shareCode,
                isDeleted: false,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        } else {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: nil,
                isDeleted: true,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        }
        persistEnvelope()
    }

    public func recordPluginSubscriptionChange(
        urlString: String,
        name: String?,
        isDeleted: Bool = false,
        at date: Date = Date()
    ) {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        let key = IncrementalSyncSettingKey.pluginSubscription(urlString: trimmedURL)
        localState.settings[key] = LWWKeyValueEntry(
            key: key,
            value: isDeleted ? nil : (name ?? trimmedURL),
            isDeleted: isDeleted,
            updatedAt: date,
            updatedByDeviceId: deviceId
        )
        persistEnvelope()
    }

    public func recordPlaylistFolderChange(
        _ folder: PlaylistFolder,
        isDeleted: Bool = false,
        at date: Date = Date()
    ) {
        let canonicalFolderId = canonicalFolderId(forLocalId: folder.id)
        let key = IncrementalSyncSettingKey.playlistFolder(folderId: canonicalFolderId)
        if isDeleted {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: nil,
                isDeleted: true,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        } else {
            let portable = portableFolder(folder, id: canonicalFolderId)
            let encoded = (try? IncrementalCloudSyncClient.makeEncoder().encode(portable))
                .flatMap { String(data: $0, encoding: .utf8) }
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: encoded,
                isDeleted: encoded == nil,
                updatedAt: date,
                updatedByDeviceId: deviceId
            )
        }
        persistEnvelope()
    }

    public func recordSettingChange(
        key: String,
        value: String?,
        isDeleted: Bool = false,
        at date: Date = Date()
    ) {
        localState.settings[key] = LWWKeyValueEntry(
            key: key,
            value: isDeleted ? nil : value,
            isDeleted: isDeleted,
            updatedAt: date,
            updatedByDeviceId: deviceId
        )
        persistEnvelope()
    }

    public func recordLivePlayback(
        track: Track,
        positionSeconds: Double,
        isPlaying: Bool,
        at date: Date = Date()
    ) {
        let next = LivePlaybackHandoffState(
            deviceId: deviceId,
            deviceName: deviceName,
            track: track.sanitizedForPersistence(),
            positionSeconds: positionSeconds,
            isPlaying: isPlaying,
            updatedAt: date
        )
        localState.livePlayback = next
        // Clear any pending other-device handoff card once this device takes over playback.
        latestOtherDevicePlayback = nil
        persistEnvelope()
    }

    public func dismissOtherDevicePlayback() {
        latestOtherDevicePlayback = nil
    }

    private func portableFolder(_ folder: PlaylistFolder, id: String) -> PlaylistFolder {
        PlaylistFolder(id: id, name: folder.name, icon: folder.icon, accentHex: folder.accentHex,
                       playlistIds: folder.playlistIds.map { canonicalPlaylistId(forLocalId: $0) },
                       createdAt: folder.createdAt)
    }

    // MARK: - Snapshot Capture & Apply

    /// Reconciles local app stores into the CRDT log before syncing so mutations made outside
    /// explicit `record*` hooks still participate in tombstone-preserving LWW sync.
    public func captureCurrentSnapshot(
        libraryStore: LibraryStore? = nil,
        pluginManager: PluginManager? = nil,
        customThemeStore: CustomThemeStore? = nil,
        playlistFolderStore: PlaylistFolderStore? = nil,
        lyricOffsetsDefaults: UserDefaults = .standard,
        at now: Date = Date()
    ) {
        var mutated = false

        if let libraryStore {
            let currentFavsByKey: [String: Track] = Dictionary(
                libraryStore.favorites.map { (Self.trackKey($0), $0.sanitizedForPersistence()) },
                uniquingKeysWith: { first, _ in first }
            )
            for (key, track) in currentFavsByKey {
                if let existing = localState.favorites[key] {
                    if existing.isDeleted {
                        localState.favorites[key] = LWWFavoriteEntry(
                            trackKey: key,
                            track: track,
                            isDeleted: false,
                            updatedAt: now,
                            updatedByDeviceId: deviceId
                        )
                        mutated = true
                    } else if existing.track != track {
                        localState.favorites[key] = LWWFavoriteEntry(
                            trackKey: key,
                            track: track,
                            isDeleted: false,
                            updatedAt: now,
                            updatedByDeviceId: deviceId
                        )
                        mutated = true
                    }
                } else {
                    localState.favorites[key] = LWWFavoriteEntry(
                        trackKey: key,
                        track: track,
                        isDeleted: false,
                        updatedAt: now,
                        updatedByDeviceId: deviceId
                    )
                    mutated = true
                }
            }
            for (key, existing) in localState.favorites where !existing.isDeleted && currentFavsByKey[key] == nil {
                localState.favorites[key] = LWWFavoriteEntry(
                    trackKey: key,
                    track: nil,
                    isDeleted: true,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }

            // Old releases sometimes mapped multiple remote IDs to the same local row.
            // Keep the stable identity, and let the next apply restore the other records.
            var seenCanonicalPlaylistIds = Set<String>()
            let aliases = Dictionary(grouping: playlistIdMap.keys, by: { playlistIdMap[$0] ?? $0 })
            for (id, keys) in aliases where keys.count > 1 || localState.playlists[id] != nil {
                let owner = localState.playlists[id] != nil ? id : keys.sorted().first
                for key in keys where key != owner {
                    seenCanonicalPlaylistIds.insert(key)
                }
            }
            for record in libraryStore.playlists {
                let canonicalId = canonicalPlaylistId(forLocalId: record.playlistId)
                seenCanonicalPlaylistIds.insert(canonicalId)
                let tracks = record.decodedTracks().map { $0.sanitizedForPersistence() }
                if let existing = localState.playlists[canonicalId] {
                    if existing.isDeleted || existing.name != record.name || existing.tracks != tracks {
                        localState.playlists[canonicalId] = LWWPlaylistEntry(
                            playlistId: canonicalId,
                            name: record.name,
                            tracks: tracks,
                            isDeleted: false,
                            updatedAt: max(now, record.updatedAt),
                            updatedByDeviceId: deviceId
                        )
                        mutated = true
                    }
                } else {
                    localState.playlists[canonicalId] = LWWPlaylistEntry(
                        playlistId: canonicalId,
                        name: record.name,
                        tracks: tracks,
                        isDeleted: false,
                        updatedAt: record.updatedAt,
                        updatedByDeviceId: deviceId
                    )
                    mutated = true
                }
            }
            for (canonicalId, existing) in localState.playlists where !existing.isDeleted && !seenCanonicalPlaylistIds.contains(canonicalId) {
                localState.playlists[canonicalId] = LWWPlaylistEntry(
                    playlistId: canonicalId,
                    name: existing.name,
                    tracks: [],
                    isDeleted: true,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }
        }

        // Capture per-track lyric offsets.
        let currentOffsets = LibraryBackupService.readLyricOffsets(defaults: lyricOffsetsDefaults)
        var seenOffsetKeys = Set<String>()
        for (trackKey, offset) in currentOffsets where offset.isFinite && abs(offset) >= 0.01 && abs(offset) <= 60 {
            let settingKey = IncrementalSyncSettingKey.lyricOffset(trackKey: trackKey)
            seenOffsetKeys.insert(settingKey)
            let formatted = String(format: "%.3f", offset)
            let existing = localState.settings[settingKey]
            if existing == nil || existing?.isDeleted == true || existing?.value != formatted {
                localState.settings[settingKey] = LWWKeyValueEntry(
                    key: settingKey,
                    value: formatted,
                    isDeleted: false,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }
        }
        for (key, existing) in localState.settings where key.hasPrefix(IncrementalSyncSettingKey.lyricOffsetPrefix) && !existing.isDeleted && !seenOffsetKeys.contains(key) {
            localState.settings[key] = LWWKeyValueEntry(
                key: key,
                value: nil,
                isDeleted: true,
                updatedAt: now,
                updatedByDeviceId: deviceId
            )
            mutated = true
        }

        // Capture custom theme share code.
        if let customThemeStore {
            let key = IncrementalSyncSettingKey.customThemeShareCode
            let encoded = customThemeStore.config.isEnabled ? customThemeStore.config.encodeShareCode() : nil
            let existing = localState.settings[key]
            if let encoded {
                if existing == nil || existing?.isDeleted == true || existing?.value != encoded {
                    localState.settings[key] = LWWKeyValueEntry(
                        key: key,
                        value: encoded,
                        isDeleted: false,
                        updatedAt: now,
                        updatedByDeviceId: deviceId
                    )
                    mutated = true
                }
            } else if let existing, !existing.isDeleted {
                localState.settings[key] = LWWKeyValueEntry(
                    key: key,
                    value: nil,
                    isDeleted: true,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }
        }

        // Capture plugin subscriptions.
        if let pluginManager {
            var seenSubKeys = Set<String>()
            for sub in pluginManager.subscriptions {
                let key = IncrementalSyncSettingKey.pluginSubscription(urlString: sub.urlString)
                seenSubKeys.insert(key)
                let existing = localState.settings[key]
                if existing == nil || existing?.isDeleted == true || existing?.value != sub.name {
                    localState.settings[key] = LWWKeyValueEntry(
                        key: key,
                        value: sub.name,
                        isDeleted: false,
                        updatedAt: max(now, sub.lastUpdatedAt),
                        updatedByDeviceId: deviceId
                    )
                    mutated = true
                }
            }
            for (key, existing) in localState.settings where key.hasPrefix(IncrementalSyncSettingKey.pluginSubscriptionPrefix) && !existing.isDeleted && !seenSubKeys.contains(key) {
                localState.settings[key] = LWWKeyValueEntry(
                    key: key,
                    value: nil,
                    isDeleted: true,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }
        }

        // Capture playlist folders.
        if let playlistFolderStore {
            var seenFolderKeys = Set<String>()
            let encoder = IncrementalCloudSyncClient.makeEncoder()
            for folder in playlistFolderStore.folders {
                let canonicalId = canonicalFolderId(forLocalId: folder.id)
                let key = IncrementalSyncSettingKey.playlistFolder(folderId: canonicalId)
                seenFolderKeys.insert(key)
                let portable = portableFolder(folder, id: canonicalId)
                // ISO 8601 round trips can truncate fractional seconds. The creation date is immutable.
                if let previous = localState.settings[key], !previous.isDeleted, let json = previous.value,
                   let saved = try? IncrementalCloudSyncClient.makeDecoder().decode(PlaylistFolder.self, from: Data(json.utf8)),
                   saved.id == portable.id, saved.playlistIds == portable.playlistIds, saved.name == portable.name,
                   saved.icon == portable.icon, saved.accentHex == portable.accentHex { continue }
                guard let data = try? encoder.encode(portable),
                      let encoded = String(data: data, encoding: .utf8) else { continue }
                let existing = localState.settings[key]
                if existing == nil || existing?.isDeleted == true || existing?.value != encoded {
                    localState.settings[key] = LWWKeyValueEntry(
                        key: key,
                        value: encoded,
                        isDeleted: false,
                        updatedAt: now,
                        updatedByDeviceId: deviceId
                    )
                    mutated = true
                }
            }
            let order = playlistFolderStore.folders.map { canonicalFolderId(forLocalId: $0.id) }
            let orderKey = IncrementalSyncSettingKey.folderOrder
            if !order.isEmpty || localState.settings[orderKey] != nil,
               let data = try? encoder.encode(order), let value = String(data: data, encoding: .utf8),
               localState.settings[orderKey]?.value != value {
                localState.settings[orderKey] = LWWKeyValueEntry(key: orderKey, value: value, isDeleted: false,
                                                                 updatedAt: now, updatedByDeviceId: deviceId)
                mutated = true
            }
            for (key, existing) in localState.settings where key.hasPrefix(IncrementalSyncSettingKey.playlistFolderPrefix) && !existing.isDeleted && !seenFolderKeys.contains(key) {
                localState.settings[key] = LWWKeyValueEntry(
                    key: key,
                    value: nil,
                    isDeleted: true,
                    updatedAt: now,
                    updatedByDeviceId: deviceId
                )
                mutated = true
            }
        }

        if mutated {
            persistEnvelope()
        }
    }

    /// Applies the merged CRDT state back into `LibraryStore`, `PluginManager`,
    /// `CustomThemeStore`, `PlaylistFolderStore`, and per-track lyric offsets.
    public func applyMergedState(
        _ state: IncrementalSyncState,
        libraryStore: LibraryStore? = nil,
        pluginManager: PluginManager? = nil,
        customThemeStore: CustomThemeStore? = nil,
        playlistFolderStore: PlaylistFolderStore? = nil,
        lyricOffsetsDefaults: UserDefaults = .standard
    ) throws {
        // Preserve valid aliases from older releases. New imports use their canonical ID directly.
        var mappedIDs: [String: String] = [:]
        var occupied = Set(state.playlists.keys)
        for key in playlistIdMap.keys.sorted() {
            guard let id = playlistIdMap[key], state.playlists[key]?.isDeleted == false,
                  occupied.insert(id).inserted else { continue }
            mappedIDs[key] = id
        }
        if let libraryStore {
            // An existing alias also identifies the exact row to delete.
            var targets = mappedIDs
            for (key, entry) in state.playlists where entry.isDeleted {
                if let id = playlistIdMap[key], occupied.insert(id).inserted { targets[key] = id }
            }
            try libraryStore.applySyncedCollections(state, playlistIDs: targets)
            playlistIdMap = mappedIDs
        }

        // 3. Per-track lyric offsets.
        var offsets = LibraryBackupService.readLyricOffsets(defaults: lyricOffsetsDefaults)
        var offsetsChanged = false
        for (key, entry) in state.settings where key.hasPrefix(IncrementalSyncSettingKey.lyricOffsetPrefix) {
            let trackKey = String(key.dropFirst(IncrementalSyncSettingKey.lyricOffsetPrefix.count))
            guard !trackKey.isEmpty else { continue }
            if entry.isDeleted {
                if offsets.removeValue(forKey: trackKey) != nil {
                    offsetsChanged = true
                }
            } else if let raw = entry.value,
                      let parsed = Double(raw),
                      parsed.isFinite,
                      abs(parsed) <= 60 {
                if offsets[trackKey] != parsed {
                    offsets[trackKey] = parsed
                    offsetsChanged = true
                }
            }
        }
        if offsetsChanged {
            lyricOffsetsDefaults.set(offsets, forKey: LibraryBackupService.lyricOffsetsStorageKey)
        }

        // 4. Custom theme share code.
        if let customThemeStore,
           let themeEntry = state.settings[IncrementalSyncSettingKey.customThemeShareCode] {
            if themeEntry.isDeleted {
                if customThemeStore.config.isEnabled {
                    var disabled = customThemeStore.config
                    disabled.isEnabled = false
                    customThemeStore.update(disabled)
                }
            } else if let code = themeEntry.value,
                      let decoded = CustomThemeConfig.decodeShareCode(code),
                      customThemeStore.config != decoded {
                customThemeStore.update(decoded)
            }
        }

        // 5. Plugin subscriptions.
        if let pluginManager {
            let existingURLs = Dictionary(pluginManager.subscriptions.map { ($0.urlString, $0.name) }, uniquingKeysWith: { a, _ in a })
            for (key, entry) in state.settings where key.hasPrefix(IncrementalSyncSettingKey.pluginSubscriptionPrefix) {
                let urlString = String(key.dropFirst(IncrementalSyncSettingKey.pluginSubscriptionPrefix.count))
                guard !urlString.isEmpty else { continue }
                if entry.isDeleted {
                    if existingURLs[urlString] != nil {
                        try pluginManager.deleteSubscription(urlString: urlString)
                    }
                } else if existingURLs[urlString] != entry.value, let url = URL(string: urlString) {
                    try pluginManager.persistSubscriptionURL(url, name: entry.value)
                }
            }
        }

        // A playlist can belong to one folder. Resolve competing memberships newest first.
        if let store = playlistFolderStore {
            let decoder = IncrementalCloudSyncClient.makeDecoder()
            let prefix = IncrementalSyncSettingKey.playlistFolderPrefix
            let entries = state.settings.filter { $0.key.hasPrefix(prefix) }.sorted { a, b in
                if a.value.updatedAt != b.value.updatedAt { return a.value.updatedAt > b.value.updatedAt }
                return a.key < b.key
            }
            var folders = store.folders
            var claimed = Set<String>()
            var nextMap = folderIdMap
            for (key, entry) in entries {
                let canonical = String(key.dropFirst(prefix.count))
                guard !canonical.isEmpty else { throw IncrementalSyncError.invalidPayload }
                let id = folderIdMap[canonical] ?? canonical
                if entry.isDeleted {
                    folders.removeAll { $0.id == id }
                    nextMap.removeValue(forKey: canonical)
                    continue
                }
                guard let value = entry.value else { throw IncrementalSyncError.invalidPayload }
                let folder = try decoder.decode(PlaylistFolder.self, from: Data(value.utf8))
                let ids = folder.playlistIds.filter { state.playlists[$0]?.isDeleted != true }
                    .map { mappedIDs[$0] ?? $0 }.filter { claimed.insert($0).inserted }
                let next = PlaylistFolder(id: id, name: folder.name, icon: folder.icon, accentHex: folder.accentHex,
                                          playlistIds: ids, createdAt: folder.createdAt)
                if let index = folders.firstIndex(where: { $0.id == id }) { folders[index] = next }
                else { folders.append(next) }
            }
            if let value = state.settings[IncrementalSyncSettingKey.folderOrder]?.value {
                let order = try decoder.decode([String].self, from: Data(value.utf8)).map { nextMap[$0] ?? $0 }
                let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
                folders.sort { (ranks[$0.id] ?? Int.max, $0.id) < (ranks[$1.id] ?? Int.max, $1.id) }
            }
            try store.replaceFolders(folders)
            folderIdMap = nextMap
        }
    }

    // MARK: - Bidirectional Cloud Sync Execution

    @discardableResult
    public func syncNow(
        libraryStore: LibraryStore? = nil,
        pluginManager: PluginManager? = nil,
        remoteLibraryManager: RemoteLibraryManager? = nil,
        customThemeStore: CustomThemeStore? = nil,
        playlistFolderStore: PlaylistFolderStore? = nil,
        webDAVProviderOverride: WebDAVProvider? = nil,
        lyricOffsetsDefaults: UserDefaults = .standard,
        captureLocalStoresBeforeSync: Bool = true,
        now: Date = Date()
    ) async throws -> IncrementalSyncMergeResult {
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        guard !isSyncing else { throw IncrementalSyncError.syncInProgress }
        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            try Task.checkCancellation()
            guard !envelopeUnreadable, playlistFolderStore?.loadFailed != true else {
                throw IncrementalSyncError.invalidLocalState
            }
            try writeEnvelope()
            let passphrase = try effectivePassphrase()
            let destination = destinationRevision
            let (remoteState, remotePlayback) = try await fetchRemoteArtifacts(
                remoteLibraryManager: remoteLibraryManager,
                webDAVProviderOverride: webDAVProviderOverride,
                passphrase: passphrase
            )

            try Task.checkCancellation()
            guard destinationRevision == destination, !AppExperienceModesStore.isOffline else { throw CancellationError() }
            // Capture after the network suspension so edits during a slow GET are not overwritten.
            try libraryStore?.validateSyncSnapshot()
            if captureLocalStoresBeforeSync {
                captureCurrentSnapshot(
                    libraryStore: libraryStore,
                    pluginManager: pluginManager,
                    customThemeStore: customThemeStore,
                    playlistFolderStore: playlistFolderStore,
                    lyricOffsetsDefaults: lyricOffsetsDefaults,
                    at: now
                )
            }

            try writeEnvelope()
            // Fold newer standalone playback handoff into remoteState if present.
            var effectiveRemote = remoteState
            if let remotePlayback {
                if var existingRemote = effectiveRemote {
                    if let currentRemotePlayback = existingRemote.livePlayback {
                        if IncrementalSyncMerger.isPlaybackNewer(remotePlayback, than: currentRemotePlayback) {
                            existingRemote.livePlayback = remotePlayback
                        }
                    } else {
                        existingRemote.livePlayback = remotePlayback
                    }
                    effectiveRemote = existingRemote
                } else {
                    effectiveRemote = IncrementalSyncState(
                        schemaVersion: IncrementalSyncState.currentSchemaVersion,
                        lastSyncedAt: remotePlayback.updatedAt,
                        deviceId: remotePlayback.deviceId,
                        deviceName: remotePlayback.deviceName,
                        livePlayback: remotePlayback
                    )
                }
            }

            let mergeResult: IncrementalSyncMergeResult
            if let effectiveRemote {
                mergeResult = IncrementalSyncMerger.merge(local: localState, remote: effectiveRemote)
            } else {
                mergeResult = IncrementalSyncMergeResult(
                    merged: localState,
                    addedFavorites: 0,
                    removedFavorites: 0,
                    updatedPlaylists: 0,
                    updatedSettings: 0,
                    remotePlaybackAvailable: nil
                )
            }

            var updatedState = mergeResult.merged
            updatedState.lastSyncedAt = now
            updatedState.deviceId = deviceId
            updatedState.deviceName = deviceName
            try applyMergedState(
                updatedState,
                libraryStore: libraryStore,
                pluginManager: pluginManager,
                customThemeStore: customThemeStore,
                playlistFolderStore: playlistFolderStore,
                lyricOffsetsDefaults: lyricOffsetsDefaults
            )

            // Preserve the applied baseline even if upload fails. A retry must not infer edits.
            let previousSync = localState.lastSyncedAt
            localState = updatedState
            localState.lastSyncedAt = previousSync
            try writeEnvelope()
            try Task.checkCancellation()
            let shouldPushPlayback: Bool = {
                guard let localPlayback = updatedState.livePlayback else { return false }
                guard let remotePlayback else { return true }
                return IncrementalSyncMerger.isPlaybackNewer(localPlayback, than: remotePlayback)
            }()

            try await pushRemoteArtifacts(
                state: updatedState,
                playback: shouldPushPlayback ? updatedState.livePlayback : nil,
                remoteLibraryManager: remoteLibraryManager,
                webDAVProviderOverride: webDAVProviderOverride,
                passphrase: passphrase
            )

            try Task.checkCancellation()
            guard destinationRevision == destination else { throw CancellationError() }
            localState.lastSyncedAt = now
            do { try writeEnvelope() }
            catch {
                localState.lastSyncedAt = previousSync
                throw error
            }
            if let handoff = mergeResult.remotePlaybackAvailable, localState.livePlayback == updatedState.livePlayback {
                latestOtherDevicePlayback = handoff
            } else if let mergedPlayback = updatedState.livePlayback,
                      mergedPlayback.deviceId == deviceId {
                latestOtherDevicePlayback = nil
            }

            lastSyncDate = now
            lastMergeResult = mergeResult
            lastMergeSummary = Self.formatMergeSummary(mergeResult)
            defaults.set(now.timeIntervalSince1970, forKey: DefaultsKeys.lastSyncDate)
            defaults.set(lastMergeSummary, forKey: DefaultsKeys.lastMergeSummary)
            return mergeResult
        } catch {
            if !Task.isCancelled && !(error is CancellationError) { lastError = LogRedactor.redact(error.localizedDescription) }
            throw error
        }
    }

    /// Lightweight push of only `livePlayback` for low-latency cross-device handoff.
    public func pushLivePlaybackNow(
        remoteLibraryManager: RemoteLibraryManager? = nil,
        webDAVProviderOverride: WebDAVProvider? = nil
    ) async throws {
        try Task.checkCancellation()
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        guard let playback = localState.livePlayback else { return }
        let passphrase = try effectivePassphrase()
        switch transportMode {
        case .webdav:
            let provider = try resolveWebDAVProvider(
                remoteLibraryManager: remoteLibraryManager,
                override: webDAVProviderOverride
            )
            try await client.pushLivePlayback(playback, to: provider, passphrase: passphrase)
        case .customServer:
            let (url, token) = try resolveCustomServerCredentials()
            try await client.pushLivePlayback(playback, toServer: url, bearerToken: token, passphrase: passphrase)
        }
    }

    /// Lightweight pull of only `livePlayback` to detect another device's latest position quickly.
    @discardableResult
    public func pullLivePlaybackNow(
        remoteLibraryManager: RemoteLibraryManager? = nil,
        webDAVProviderOverride: WebDAVProvider? = nil
    ) async throws -> LivePlaybackHandoffState? {
        try Task.checkCancellation()
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        let passphrase = try effectivePassphrase()
        let remotePlayback: LivePlaybackHandoffState?
        switch transportMode {
        case .webdav:
            let provider = try resolveWebDAVProvider(
                remoteLibraryManager: remoteLibraryManager,
                override: webDAVProviderOverride
            )
            remotePlayback = try await client.fetchLivePlayback(from: provider, passphrase: passphrase)
        case .customServer:
            let (url, token) = try resolveCustomServerCredentials()
            remotePlayback = try await client.fetchLivePlayback(fromServer: url, bearerToken: token, passphrase: passphrase)
        }

        guard let remotePlayback else { return nil }
        if remotePlayback.deviceId != deviceId {
            let isNewer: Bool
            if let localPlayback = localState.livePlayback {
                isNewer = IncrementalSyncMerger.isPlaybackNewer(remotePlayback, than: localPlayback)
            } else {
                isNewer = true
            }
            if isNewer {
                localState.livePlayback = remotePlayback
                latestOtherDevicePlayback = remotePlayback
                persistEnvelope()
                return remotePlayback
            }
        }
        return nil
    }

    // MARK: - Helpers

    public static func formatMergeSummary(_ result: IncrementalSyncMergeResult) -> String {
        let favDelta: String
        if result.addedFavorites > 0 && result.removedFavorites > 0 {
            favDelta = "+\(result.addedFavorites)/-\(result.removedFavorites) 红心"
        } else if result.removedFavorites > 0 {
            favDelta = "-\(result.removedFavorites) 红心"
        } else {
            favDelta = "+\(result.addedFavorites) 红心"
        }
        return "\(favDelta) / \(result.updatedPlaylists) 歌单 / \(result.updatedSettings) 设置项"
    }

    public static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    private func effectivePassphrase() throws -> String? {
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        guard encryptionEnabled else { return nil }
        let pass = loadEncryptionPassphrase().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pass.isEmpty else { throw IncrementalSyncError.passphraseRequired }
        return pass
    }

    private func resolveWebDAVProvider(
        remoteLibraryManager: RemoteLibraryManager?,
        override: WebDAVProvider?
    ) throws -> WebDAVProvider {
        if let override { return override }
        if !webdavSourceId.isEmpty, let provider = remoteLibraryManager?.webDAVProvider(forSourceId: webdavSourceId) {
            return provider
        }
        throw IncrementalSyncError.webDAVSourceNotConfigured
    }

    private func resolveCustomServerCredentials() throws -> (URL, String) {
        let url = try IncrementalCloudSyncClient.validatedServerBaseURL(customServerURL)
        let token = loadCustomServerToken().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw IncrementalSyncError.missingBearerToken
        }
        return (url, token)
    }

    private func fetchRemoteArtifacts(
        remoteLibraryManager: RemoteLibraryManager?,
        webDAVProviderOverride: WebDAVProvider?,
        passphrase: String?
    ) async throws -> (IncrementalSyncState?, LivePlaybackHandoffState?) {
        switch transportMode {
        case .webdav:
            let provider = try resolveWebDAVProvider(
                remoteLibraryManager: remoteLibraryManager,
                override: webDAVProviderOverride
            )
            let state = try await client.fetchState(from: provider, passphrase: passphrase)
            try Task.checkCancellation()
            let playback = try await client.fetchLivePlayback(from: provider, passphrase: passphrase)
            return (state, playback)
        case .customServer:
            let (url, token) = try resolveCustomServerCredentials()
            let state = try await client.fetchState(fromServer: url, bearerToken: token, passphrase: passphrase)
            try Task.checkCancellation()
            let playback = try await client.fetchLivePlayback(fromServer: url, bearerToken: token, passphrase: passphrase)
            return (state, playback)
        }
    }

    private func pushRemoteArtifacts(
        state: IncrementalSyncState,
        playback: LivePlaybackHandoffState?,
        remoteLibraryManager: RemoteLibraryManager?,
        webDAVProviderOverride: WebDAVProvider?,
        passphrase: String?
    ) async throws {
        switch transportMode {
        case .webdav:
            let provider = try resolveWebDAVProvider(
                remoteLibraryManager: remoteLibraryManager,
                override: webDAVProviderOverride
            )
            try await client.pushState(state, to: provider, passphrase: passphrase)
            if let playback {
                try Task.checkCancellation()
                try await client.pushLivePlayback(playback, to: provider, passphrase: passphrase)
            }
        case .customServer:
            let (url, token) = try resolveCustomServerCredentials()
            try await client.pushState(state, toServer: url, bearerToken: token, passphrase: passphrase)
            if let playback {
                try Task.checkCancellation()
                try await client.pushLivePlayback(playback, toServer: url, bearerToken: token, passphrase: passphrase)
            }
        }
    }

    private func canonicalPlaylistId(forLocalId localId: String) -> String {
        if localState.playlists[localId] != nil { return localId }
        if let mapped = playlistIdMap.keys.filter({ playlistIdMap[$0] == localId }).min() {
            return mapped
        }
        return localId
    }

    private func canonicalFolderId(forLocalId localId: String) -> String {
        if let mapped = folderIdMap.first(where: { $0.value == localId })?.key {
            return mapped
        }
        return localId
    }

    // MARK: - Local Persistence

    private func loadEnvelope() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        guard let data = try? Data(contentsOf: storageURL),
              let envelope = try? IncrementalCloudSyncClient.makeDecoder().decode(PersistedEnvelope.self, from: data) else {
            envelopeUnreadable = true
            lastError = IncrementalSyncError.invalidLocalState.localizedDescription
            return
        }
        var restored = envelope.state
        restored.deviceId = deviceId
        restored.deviceName = deviceName
        self.localState = restored
        self.playlistIdMap = envelope.playlistIdMap
        self.folderIdMap = envelope.folderIdMap
    }

    private func persistEnvelope() {
        do { try writeEnvelope() }
        catch { lastError = error.localizedDescription }
    }

    private func writeEnvelope() throws {
        guard !envelopeUnreadable else { throw IncrementalSyncError.invalidLocalState }
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = PersistedEnvelope(state: localState, playlistIdMap: playlistIdMap, folderIdMap: folderIdMap)
        try IncrementalCloudSyncClient.makeEncoder().encode(envelope).write(to: storageURL, options: .atomic)
    }

    private static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("XinranMusic", isDirectory: true)
            .appendingPathComponent("crdt_sync_state_v1.json")
    }

    private static func defaultDeviceName() -> String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #endif
    }
}
