import Foundation
import Observation

// MARK: - Transcode Policy Models

public enum RemoteAudioCodec: String, Codable, CaseIterable, Identifiable, Sendable {
    case original
    case opus
    case aac
    case mp3

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原始音质（直出）"
        case .opus: return "Opus（省流量高音质）"
        case .aac: return "AAC（全平台兼容）"
        case .mp3: return "MP3（最高兼容性）"
        }
    }

    public var shortLabel: String {
        switch self {
        case .original: return "原码率"
        case .opus: return "Opus"
        case .aac: return "AAC"
        case .mp3: return "MP3"
        }
    }

    public var subsonicFormat: String? {
        switch self {
        case .original: return nil
        case .opus: return "opus"
        case .aac: return "aac"
        case .mp3: return "mp3"
        }
    }

    public var jellyfinAudioCodec: String? {
        switch self {
        case .original: return nil
        case .opus: return "opus"
        case .aac: return "aac"
        case .mp3: return "mp3"
        }
    }

    public var jellyfinTranscodingContainer: String? {
        switch self {
        case .original: return nil
        case .opus: return "ogg"
        case .aac: return "aac"
        case .mp3: return "mp3"
        }
    }

    public var plexAudioCodec: String? {
        switch self {
        case .original: return nil
        case .opus: return "opus"
        case .aac: return "aac"
        case .mp3: return "mp3"
        }
    }
}

public struct RemoteTranscodeSetting: Equatable, Sendable {
    public let codec: RemoteAudioCodec
    public let bitrateKbps: Int

    public init(codec: RemoteAudioCodec, bitrateKbps: Int) {
        self.codec = codec
        self.bitrateKbps = max(64, min(320, bitrateKbps))
    }

    public var mappedAudioQuality: AudioQuality {
        switch codec {
        case .original:
            return .flac
        case .opus, .aac, .mp3:
            return bitrateKbps <= 160 ? .q128k : .q320k
        }
    }
}

public struct RemoteTranscodePolicy: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var wifiCodec: RemoteAudioCodec
    public var wifiBitrateKbps: Int
    public var cellularCodec: RemoteAudioCodec
    public var cellularBitrateKbps: Int

    public static let availableBitratesKbps: [Int] = [96, 128, 160, 192, 256, 320]

    public init(
        enabled: Bool = false,
        wifiCodec: RemoteAudioCodec = .original,
        wifiBitrateKbps: Int = 320,
        cellularCodec: RemoteAudioCodec = .aac,
        cellularBitrateKbps: Int = 160
    ) {
        self.enabled = enabled
        self.wifiCodec = wifiCodec
        self.wifiBitrateKbps = max(64, min(320, wifiBitrateKbps))
        self.cellularCodec = cellularCodec
        self.cellularBitrateKbps = max(64, min(320, cellularBitrateKbps))
    }

    /// Returns the active transcode setting for the given network condition, or `nil` when direct streaming should be preserved.
    public func effectiveSetting(isCellular: Bool) -> RemoteTranscodeSetting? {
        guard enabled else { return nil }
        let codec = isCellular ? cellularCodec : wifiCodec
        guard codec != .original else { return nil }
        let bitrate = isCellular ? cellularBitrateKbps : wifiBitrateKbps
        return RemoteTranscodeSetting(codec: codec, bitrateKbps: bitrate)
    }
}

// MARK: - Policy Store

private final class TranscodeSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var policy: RemoteTranscodePolicy
    private var isCellular: Bool = false

    init(initialPolicy: RemoteTranscodePolicy) {
        self.policy = initialPolicy
    }

    init(loadingFromDefaultKey key: String) {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(RemoteTranscodePolicy.self, from: data) {
            self.policy = decoded
        } else {
            self.policy = RemoteTranscodePolicy()
        }
    }

    func update(policy: RemoteTranscodePolicy) {
        lock.withLock { self.policy = policy }
    }

    func update(isCellular: Bool) {
        lock.withLock { self.isCellular = isCellular }
    }

    func currentPolicy() -> RemoteTranscodePolicy {
        lock.withLock { policy }
    }

    func activeSetting(isCellularOverride: Bool?) -> RemoteTranscodeSetting? {
        let state: (RemoteTranscodePolicy, Bool) = lock.withLock { (policy, isCellular) }
        return state.0.effectiveSetting(isCellular: isCellularOverride ?? state.1)
    }
}

@Observable
@MainActor
public final class RemoteTranscodePolicyStore {
    public static let shared = RemoteTranscodePolicyStore()
    public nonisolated static let defaultStorageKey = "com.hjz101.music.remoteTranscodePolicy.v1"
    private nonisolated static let sharedSnapshot = TranscodeSnapshotBox(loadingFromDefaultKey: defaultStorageKey)

    public var policy: RemoteTranscodePolicy {
        didSet {
            syncSnapshot()
            persist()
        }
    }

    public private(set) var isCellularNetwork: Bool = false

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let mirrorsSharedSnapshot: Bool
    private nonisolated let instanceSnapshot: TranscodeSnapshotBox

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = RemoteTranscodePolicyStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.mirrorsSharedSnapshot = (userDefaults === UserDefaults.standard && storageKey == Self.defaultStorageKey)

        let loaded: RemoteTranscodePolicy
        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(RemoteTranscodePolicy.self, from: data) {
            loaded = decoded
        } else {
            loaded = RemoteTranscodePolicy()
        }
        self.policy = loaded
        self.instanceSnapshot = TranscodeSnapshotBox(initialPolicy: loaded)
        if mirrorsSharedSnapshot {
            Self.sharedSnapshot.update(policy: loaded)
        }
    }

    public func updateNetworkState(isCellular: Bool) {
        isCellularNetwork = isCellular
        instanceSnapshot.update(isCellular: isCellular)
        if mirrorsSharedSnapshot {
            Self.sharedSnapshot.update(isCellular: isCellular)
        }
    }

    public func resetToDefault() {
        policy = RemoteTranscodePolicy()
    }

    /// Thread-safe snapshot read for nonisolated remote providers resolving media URLs.
    public nonisolated func currentPolicySnapshot() -> RemoteTranscodePolicy {
        instanceSnapshot.currentPolicy()
    }

    public nonisolated func activeTranscodeSetting(isCellularOverride: Bool? = nil) -> RemoteTranscodeSetting? {
        instanceSnapshot.activeSetting(isCellularOverride: isCellularOverride)
    }

    /// Nonisolated read of the global shared store's active transcoding setting (Swift 6 strict concurrency safe).
    public nonisolated static func activeSharedTranscodeSetting(isCellularOverride: Bool? = nil) -> RemoteTranscodeSetting? {
        sharedSnapshot.activeSetting(isCellularOverride: isCellularOverride)
    }

    private func syncSnapshot() {
        let current = policy
        instanceSnapshot.update(policy: current)
        if mirrorsSharedSnapshot {
            Self.sharedSnapshot.update(policy: current)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(policy) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}

// MARK: - Transcode URL Builder

public enum RemoteTranscodeURLBuilderError: Error, LocalizedError, Equatable, Sendable {
    case invalidBaseURL
    case missingDirectPartKey

    public var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "远程服务器基础地址无效（仅支持 http/https）"
        case .missingDirectPartKey:
            return "缺少直连媒体路径参数"
        }
    }
}

public enum RemoteTranscodeURLBuilder {
    public static func subsonicTranscodeQueryItems(
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ) -> [URLQueryItem] {
        guard let format = codec.subsonicFormat else { return [] }
        let clamped = max(64, min(320, bitrateKbps))
        return [
            URLQueryItem(name: "format", value: format),
            URLQueryItem(name: "maxBitRate", value: "\(clamped)")
        ]
    }

    public static func buildSubsonicStreamURL(
        baseURL: URL,
        authQueryItems: [URLQueryItem],
        songId: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ) throws -> URL {
        try validateHTTPURL(baseURL)
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        let trimmedBase = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(trimmedBase)/rest/stream.view"
        var query = authQueryItems
        query.append(URLQueryItem(name: "id", value: songId))
        query.append(contentsOf: subsonicTranscodeQueryItems(codec: codec, bitrateKbps: bitrateKbps))
        components.queryItems = query
        guard let url = components.url else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        return url
    }

    public static func buildJellyfinUniversalURL(
        baseURL: URL,
        itemId: String,
        userId: String?,
        token: String,
        deviceId: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ) throws -> URL {
        try validateHTTPURL(baseURL)
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path

        if codec == .original {
            components.path = "\(basePath)/Audio/\(itemId)/stream"
            components.queryItems = [
                URLQueryItem(name: "static", value: "true"),
                URLQueryItem(name: "api_key", value: token)
            ]
        } else {
            let clamped = max(64, min(320, bitrateKbps))
            components.path = "\(basePath)/Audio/\(itemId)/universal"
            var query: [URLQueryItem] = []
            if let userId, !userId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                query.append(URLQueryItem(name: "userId", value: userId))
            }
            query.append(URLQueryItem(name: "deviceId", value: deviceId))
            query.append(URLQueryItem(name: "container", value: "opus,aac,mp3,flac,m4a,ogg"))
            if let audioCodec = codec.jellyfinAudioCodec {
                query.append(URLQueryItem(name: "audioCodec", value: audioCodec))
            }
            if let container = codec.jellyfinTranscodingContainer {
                query.append(URLQueryItem(name: "transcodingContainer", value: container))
            }
            query.append(URLQueryItem(name: "maxStreamingBitrate", value: "\(clamped * 1000)"))
            query.append(URLQueryItem(name: "transcodingProtocol", value: "http"))
            query.append(URLQueryItem(name: "api_key", value: token))
            components.queryItems = query
        }

        guard let url = components.url else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        return url
    }

    public static func buildPlexTranscodeURL(
        baseURL: URL,
        ratingKey: String,
        partKey: String?,
        token: String,
        clientIdentifier: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ) throws -> URL {
        try validateHTTPURL(baseURL)
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path

        if codec == .original {
            guard let partKey, !partKey.isEmpty else {
                throw RemoteTranscodeURLBuilderError.missingDirectPartKey
            }
            let cleanPart = partKey.hasPrefix("/") ? partKey : "/\(partKey)"
            components.path = basePath + cleanPart
            components.queryItems = [URLQueryItem(name: "X-Plex-Token", value: token)]
        } else {
            let clamped = max(64, min(320, bitrateKbps))
            components.path = "\(basePath)/music/:/transcode/universal/start.mp3"
            var query: [URLQueryItem] = [
                URLQueryItem(name: "path", value: "/library/metadata/\(ratingKey)"),
                URLQueryItem(name: "protocol", value: "http"),
                URLQueryItem(name: "directPlay", value: "0"),
                URLQueryItem(name: "directStream", value: "0"),
                URLQueryItem(name: "musicBitrate", value: "\(clamped)"),
                URLQueryItem(name: "X-Plex-Client-Identifier", value: clientIdentifier),
                URLQueryItem(name: "X-Plex-Token", value: token)
            ]
            if let audioCodec = codec.plexAudioCodec {
                query.append(URLQueryItem(name: "audioCodec", value: audioCodec))
            }
            components.queryItems = query
        }

        guard let url = components.url else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
        return url
    }

    private static func validateHTTPURL(_ url: URL) throws {
        let scheme = (url.scheme ?? "").lowercased()
        guard (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw RemoteTranscodeURLBuilderError.invalidBaseURL
        }
    }
}

// MARK: - Offline Bidirectional Sync Models & Queue

public enum RemoteOfflineSyncAction: Codable, Equatable, Hashable, Sendable {
    case scrobblePlay
    case favorite
    case unfavorite
    case progress(seconds: Double)

    public var displayName: String {
        switch self {
        case .scrobblePlay:
            return "播放记录同步"
        case .favorite:
            return "收藏同步"
        case .unfavorite:
            return "取消收藏同步"
        case .progress(let seconds):
            let total = max(0, Int(seconds))
            let mins = total / 60
            let secs = total % 60
            return String(format: "进度同步 (%02d:%02d)", mins, secs)
        }
    }
}

public struct RemoteOfflineSyncEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let sourceId: String
    public let serverKind: RemoteSourceKind
    public let trackId: String
    public let trackTitle: String?
    public let action: RemoteOfflineSyncAction
    public let createdAt: Date
    public var retryCount: Int
    public var lastError: String?

    public init(
        id: String = UUID().uuidString,
        sourceId: String,
        serverKind: RemoteSourceKind,
        trackId: String,
        trackTitle: String? = nil,
        action: RemoteOfflineSyncAction,
        createdAt: Date = Date(),
        retryCount: Int = 0,
        lastError: String? = nil
    ) {
        self.id = id
        self.sourceId = sourceId
        self.serverKind = serverKind
        self.trackId = trackId
        self.trackTitle = trackTitle
        self.action = action
        self.createdAt = createdAt
        self.retryCount = retryCount
        self.lastError = lastError
    }
}

public struct RemoteOfflineSyncFlushSummary: Equatable, Sendable {
    public let attempted: Int
    public let succeeded: Int
    public let failed: Int
    public let dropped: Int
    public let finishedAt: Date

    public init(
        attempted: Int,
        succeeded: Int,
        failed: Int,
        dropped: Int,
        finishedAt: Date = Date()
    ) {
        self.attempted = attempted
        self.succeeded = succeeded
        self.failed = failed
        self.dropped = dropped
        self.finishedAt = finishedAt
    }

    public var humanReadableDescription: String {
        if attempted == 0 {
            return "暂无待同步事件"
        }
        var parts = ["成功 \(succeeded) 条"]
        if failed > 0 { parts.append("待重试 \(failed) 条") }
        if dropped > 0 { parts.append("超限丢弃 \(dropped) 条") }
        return parts.joined(separator: " · ")
    }
}

public enum RemoteOfflineSyncError: Error, LocalizedError, Equatable, Sendable {
    case providerNotFound(sourceId: String)
    case unsupportedServerKind(RemoteSourceKind)

    public var errorDescription: String? {
        switch self {
        case .providerNotFound(let sourceId):
            return "未找到远端媒体源（\(sourceId)）"
        case .unsupportedServerKind(let kind):
            return "\(kind.displayName) 暂不支持播放状态双向回传"
        }
    }
}

@Observable
@MainActor
public final class RemoteOfflineSyncQueue {
    public static let shared = RemoteOfflineSyncQueue()

    public private(set) var events: [RemoteOfflineSyncEvent] = []
    public private(set) var isFlushing: Bool = false
    public private(set) var lastSyncSummary: RemoteOfflineSyncFlushSummary?

    public var pendingCount: Int { events.count }

    private let storageURL: URL
    private let maxRetries: Int
    private let maxQueueCapacity: Int

    public init(
        storageURL: URL? = nil,
        maxRetries: Int = 5,
        maxQueueCapacity: Int = 500
    ) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = support
                .appendingPathComponent("RemoteOfflineSync", isDirectory: true)
                .appendingPathComponent("queue.json")
        }
        self.maxRetries = max(1, maxRetries)
        self.maxQueueCapacity = max(10, maxQueueCapacity)
        load()
    }

    public func enqueue(_ event: RemoteOfflineSyncEvent) {
        events.append(event)
        if events.count > maxQueueCapacity {
            events.removeFirst(events.count - maxQueueCapacity)
        }
        persist()
    }

    public func remove(id: String) {
        events.removeAll { $0.id == id }
        persist()
    }

    public func clear() {
        events.removeAll()
        persist()
    }

    @discardableResult
    public func flush(using manager: RemoteLibraryManager) async -> RemoteOfflineSyncFlushSummary {
        guard !AppExperienceModesStore.isOffline else {
            return RemoteOfflineSyncFlushSummary(attempted: 0, succeeded: 0, failed: 0, dropped: 0)
        }
        return await flush { event in
            guard !AppExperienceModesStore.isOffline else { throw CancellationError() }
            guard let provider = manager.provider(forSourceId: event.sourceId) else {
                throw RemoteOfflineSyncError.providerNotFound(sourceId: event.sourceId)
            }
            if let subsonic = provider as? OpenSubsonicProvider {
                try await subsonic.syncOfflineEvent(event)
            } else if let jellyfin = provider as? JellyfinEmbyProvider {
                try await jellyfin.syncOfflineEvent(event)
            } else if let plex = provider as? PlexProvider {
                try await plex.syncOfflineEvent(event)
            } else {
                throw RemoteOfflineSyncError.unsupportedServerKind(event.serverKind)
            }
        }
    }

    @discardableResult
    public func flush(
        using executor: @escaping (RemoteOfflineSyncEvent) async throws -> Void
    ) async -> RemoteOfflineSyncFlushSummary {
        guard !isFlushing else {
            return lastSyncSummary ?? RemoteOfflineSyncFlushSummary(attempted: 0, succeeded: 0, failed: 0, dropped: 0)
        }
        let snapshot = events
        guard !snapshot.isEmpty else {
            let empty = RemoteOfflineSyncFlushSummary(attempted: 0, succeeded: 0, failed: 0, dropped: 0)
            lastSyncSummary = empty
            return empty
        }

        isFlushing = true
        defer { isFlushing = false }

        var succeeded = 0
        var failed = 0
        var dropped = 0
        var remainingById: [String: RemoteOfflineSyncEvent] = Dictionary(
            uniqueKeysWithValues: snapshot.map { ($0.id, $0) }
        )

        for var event in snapshot {
            guard !Task.isCancelled else { break }
            do {
                try await executor(event)
                remainingById.removeValue(forKey: event.id)
                succeeded += 1
            } catch {
                if error is CancellationError || Task.isCancelled || AppExperienceModesStore.isOffline { break }
                event.retryCount += 1
                event.lastError = LogRedactor.redact(error.localizedDescription)
                if event.retryCount >= maxRetries {
                    remainingById.removeValue(forKey: event.id)
                    dropped += 1
                } else {
                    remainingById[event.id] = event
                    failed += 1
                }
            }
        }

        // Do not restore events removed or superseded while the network operation was suspended.
        let snapshotIds = Set(snapshot.map(\.id))
        events = events.compactMap { snapshotIds.contains($0.id) ? remainingById[$0.id] : $0 }
        persist()

        let summary = RemoteOfflineSyncFlushSummary(
            attempted: succeeded + failed + dropped,
            succeeded: succeeded,
            failed: failed,
            dropped: dropped,
            finishedAt: Date()
        )
        lastSyncSummary = summary
        return summary
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([RemoteOfflineSyncEvent].self, from: data) else {
            events = []
            return
        }
        events = decoded
    }

    private func persist() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(events) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
