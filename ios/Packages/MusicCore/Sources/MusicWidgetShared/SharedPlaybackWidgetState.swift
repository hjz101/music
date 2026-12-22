import CryptoKit
import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

#if canImport(AppIntents) && os(iOS)
import AppIntents
#endif

public struct SharedNowPlayingSnapshot: Codable, Equatable, Sendable {
    public let trackId: String?
    public let title: String
    public let artist: String
    public let album: String?
    public let isPlaying: Bool
    public let qualityLabel: String
    public let currentTime: TimeInterval
    public let duration: TimeInterval
    public let artworkFileName: String?
    public let updatedAt: Date

    public static let empty = SharedNowPlayingSnapshot(
        trackId: nil,
        title: "未在播放",
        artist: "打开 Music 开始聆听",
        album: nil,
        isPlaying: false,
        qualityLabel: "FLAC",
        currentTime: 0,
        duration: 0,
        artworkFileName: nil,
        updatedAt: .distantPast
    )

    public init(
        trackId: String?,
        title: String,
        artist: String,
        album: String? = nil,
        isPlaying: Bool,
        qualityLabel: String,
        currentTime: TimeInterval = 0,
        duration: TimeInterval = 0,
        artworkFileName: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.qualityLabel = qualityLabel
        self.currentTime = max(0, currentTime.isFinite ? currentTime : 0)
        self.duration = max(0, duration.isFinite ? duration : 0)
        self.artworkFileName = artworkFileName
        self.updatedAt = updatedAt
    }

    public var hasTrack: Bool {
        guard let trackId else { return false }
        return !trackId.isEmpty
    }

    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1.0, max(0.0, currentTime / duration))
    }
}

public enum SharedWidgetStore {
    public static let defaultAppGroupIdentifier = "group.com.hjz101.music"
    public static let appGroupInfoPlistKey = "MusicAppGroupIdentifier"
    public static let snapshotKey = "com.hjz101.music.sharedNowPlayingSnapshot"
    private static let maxCachedArtworks = 10

    public static var appGroupIdentifier: String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: appGroupInfoPlistKey) as? String {
            let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains("$(") {
                return trimmed
            }
        }
        return defaultAppGroupIdentifier
    }

    public static var isAppGroupAvailable: Bool {
        let suite = appGroupIdentifier
        return !suite.isEmpty
            && FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suite) != nil
    }

    /// Resolves App Group UserDefaults only when the container is provisioned; otherwise falls back to `.standard`
    /// so free 7-day personal sideloading without App Group entitlements never fails or logs sandbox errors.
    public static func resolvedDefaults(suiteName: String? = nil) -> UserDefaults {
        let resolvedSuite = suiteName ?? appGroupIdentifier
        if !resolvedSuite.isEmpty,
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedSuite) != nil,
           let groupDefaults = UserDefaults(suiteName: resolvedSuite) {
            return groupDefaults
        }
        return .standard
    }

    public static func save(_ snapshot: SharedNowPlayingSnapshot, defaults: UserDefaults? = nil) {
        let store = defaults ?? resolvedDefaults()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        store.set(data, forKey: snapshotKey)
    }

    public static func load(defaults: UserDefaults? = nil) -> SharedNowPlayingSnapshot {
        let store = defaults ?? resolvedDefaults()
        guard let data = store.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(SharedNowPlayingSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }

    public static func clear(defaults: UserDefaults? = nil) {
        let store = defaults ?? resolvedDefaults()
        store.removeObject(forKey: snapshotKey)
    }

    public static func sharedArtworkDirectory(baseDirectory: URL? = nil, suiteName: String? = nil) -> URL? {
        if let baseDirectory {
            return baseDirectory
        }
        let resolvedSuite = suiteName ?? appGroupIdentifier
        guard !resolvedSuite.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedSuite) else {
            return nil
        }
        return container.appendingPathComponent("Library/Caches/WidgetArtwork", isDirectory: true)
    }

    public static func isSafeArtworkFileName(_ fileName: String) -> Bool {
        guard !fileName.isEmpty,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              !fileName.contains(".."),
              fileName.hasPrefix("art-"),
              fileName.hasSuffix(".jpg") else {
            return false
        }
        return true
    }

    @discardableResult
    public static func saveArtworkData(
        _ jpegData: Data,
        forTrackKey trackKey: String,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> String? {
        guard !jpegData.isEmpty, jpegData.count <= 512 * 1024,
              let dir = sharedArtworkDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let digest = SHA256.hash(data: Data(trackKey.utf8))
            let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
            let fileName = "art-\(hex).jpg"
            let fileURL = dir.appendingPathComponent(fileName)
            try jpegData.write(to: fileURL, options: .atomic)
            pruneOldArtworks(in: dir, keeping: fileName)
            return fileName
        } catch {
            return nil
        }
    }

    public static func loadArtworkData(
        fileName: String?,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> Data? {
        guard let fileName,
              isSafeArtworkFileName(fileName),
              let dir = sharedArtworkDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return nil
        }
        let fileURL = dir.appendingPathComponent(fileName)
        return try? Data(contentsOf: fileURL)
    }

    private static func pruneOldArtworks(in directory: URL, keeping newestFileName: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        let sorted = files.sorted { lhs, rhs in
            let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return d1 > d2
        }
        for stale in sorted.dropFirst(maxCachedArtworks) where stale.lastPathComponent != newestFileName {
            try? FileManager.default.removeItem(at: stale)
        }
    }
}

public enum WidgetDeepLink {
    public static let scheme = "musicapp"

    public enum Action: String, CaseIterable, Sendable {
        case open
        case togglePlayPause = "toggle"
        case play
        case pause
        case next
        case previous
        case openDrivingMode = "driving"
        case shareImport = "share-import"
    }

    public static func shareImportURL(sharedURL: URL? = nil) -> URL {
        guard let sharedURL,
              let scheme = sharedURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return url(for: .shareImport)
        }
        var comps = URLComponents()
        comps.scheme = schemeName
        comps.host = "action"
        comps.path = "/\(Action.shareImport.rawValue)"
        comps.queryItems = [URLQueryItem(name: "url", value: sharedURL.absoluteString)]
        return comps.url ?? url(for: .shareImport)
    }

    private static var schemeName: String { scheme }

    public static func extractSharedURL(from deepLink: URL) -> URL? {
        guard parse(deepLink) == .shareImport,
              let comps = URLComponents(url: deepLink, resolvingAgainstBaseURL: false),
              let raw = comps.queryItems?.first(where: { $0.name == "url" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = URL(string: raw),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = parsed.host, !host.isEmpty else {
            return nil
        }
        return parsed
    }

    public static func url(for action: Action) -> URL {
        URL(string: "\(scheme)://action/\(action.rawValue)")!
    }

    public static func parse(_ url: URL) -> Action? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        guard url.host?.lowercased() == "action" else { return nil }
        let raw = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return Action(rawValue: raw)
    }
}

/// Control Center displays committed app state. Commands never mutate this snapshot optimistically.
public struct MusicControlState: Codable, Equatable, Sendable {
    private static let key = "com.hjz101.music.control.state"
    public let trackID: String?
    public let isFavorite: Bool
    public let sleepLabel: String?

    public init(trackID: String? = nil, isFavorite: Bool = false, sleepLabel: String? = nil) {
        self.trackID = trackID
        self.isFavorite = isFavorite
        self.sleepLabel = sleepLabel
    }

    public func shouldSetFavorite(_ desired: Bool, for renderedID: String?) -> Bool {
        guard let trackID, !trackID.isEmpty, renderedID == trackID else { return false }
        return desired != isFavorite
    }

    public static func load(defaults: UserDefaults = SharedWidgetStore.resolvedDefaults()) -> Self {
        guard let data = defaults.data(forKey: key), let state = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return state
    }

    @discardableResult
    public func saveIfChanged(defaults: UserDefaults = SharedWidgetStore.resolvedDefaults()) -> Bool {
        guard self != Self.load(defaults: defaults), let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }
}

public enum MusicControlAction: Equatable, Sendable {
    case favorite(trackID: String, value: Bool)
    case sleepTimer(Bool?)
    case recognition
    case roam
}

@MainActor
public enum WidgetPlaybackBridge {
    public static var controlHandler: (@MainActor (MusicControlAction) async -> Void)?

    public static var handler: (@MainActor (WidgetDeepLink.Action) async -> Void)?
}

#if canImport(ActivityKit) && os(iOS)
public struct MusicPlaybackActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        public var qualityLabel: String
        public var progress: Double
        public var artworkFileName: String?
        public var currentLyricLine: String?

        public init(
            title: String,
            artist: String,
            isPlaying: Bool,
            qualityLabel: String,
            progress: Double,
            artworkFileName: String? = nil,
            currentLyricLine: String? = nil
        ) {
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.qualityLabel = qualityLabel
            self.progress = min(1.0, max(0.0, progress.isFinite ? progress : 0))
            self.artworkFileName = artworkFileName
            self.currentLyricLine = currentLyricLine
        }
    }

    public var sourceLabel: String

    public init(sourceLabel: String = "Music") {
        self.sourceLabel = sourceLabel
    }
}
#endif

#if canImport(AppIntents) && os(iOS)
public struct MusicWidgetSharedIntentsPackage: AppIntentsPackage {
    public init() {}
}

public struct WidgetTogglePlayPauseIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "切换播放状态"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.togglePlayPause)
        return .result()
    }
}

public struct WidgetNextTrackIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "下一首"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.next)
        return .result()
    }
}

public struct WidgetPreviousTrackIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "上一首"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.previous)
        return .result()
    }
}

public struct LiveActivityTogglePlayPauseIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "实时活动切换播放状态"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.togglePlayPause)
        return .result()
    }
}

public struct LiveActivityNextTrackIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "实时活动下一首"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.next)
        return .result()
    }
}

public struct LiveActivityPreviousTrackIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "实时活动上一首"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.previous)
        return .result()
    }
}

/// Shared intents run in the app so a cold start cannot overwrite pending widget commands.
public struct ControlToggleFavoriteIntent: SetValueIntent {
    public static let title: LocalizedStringResource = "红心收藏"
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "已收藏") public var value: Bool
    @Parameter(title: "歌曲标识") public var trackID: String
    public init() { value = true; trackID = "" }
    public init(trackID: String) { self.init(); self.trackID = trackID }

    @MainActor public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.controlHandler?(.favorite(trackID: trackID, value: value))
        return .result()
    }
}

public struct ControlToggleSleepTimerIntent: SetValueIntent, AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "睡眠定时"
    public static let isDiscoverable = false
    @Parameter(title: "开启睡眠定时") public var value: Bool
    @Parameter(title: "无状态切换") public var stateless: Bool
    public init() { value = true; stateless = false }
    public init(stateless: Bool) { self.init(); self.stateless = stateless }
    @MainActor public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.controlHandler?(.sleepTimer(stateless ? nil : value))
        return .result()
    }
}

public struct ControlOpenSongRecognitionIntent: AppIntent {
    public static let title: LocalizedStringResource = "听歌识曲"
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground(.immediate)
    public init() {}
    @MainActor public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.controlHandler?(.recognition)
        return .result()
    }
}

public struct ControlStartRoamRadioIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "私人漫游"
    public static let isDiscoverable = false
    public init() {}
    @MainActor public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.controlHandler?(.roam)
        return .result()
    }
}

public struct ControlSetPlaybackIntent: SetValueIntent, AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "控制中心播放或暂停"
    public static let isDiscoverable: Bool = false
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "正在播放")
    public var value: Bool

    @Parameter(title: "无状态切换")
    public var stateless: Bool

    public init() {
        self.value = true
        self.stateless = false
    }

    public init(value: Bool = true, stateless: Bool = false) {
        self.value = value
        self.stateless = stateless
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        let action: WidgetDeepLink.Action = stateless ? .togglePlayPause : (value ? .play : .pause)
        await WidgetPlaybackBridge.handler?(action)
        return .result()
    }
}

public struct OpenDrivingModeIntent: AppIntent {
    public static let title: LocalizedStringResource = "打开驾驶模式"
    public static let isDiscoverable: Bool = false
    public static let supportedModes: IntentModes = .foreground(.dynamic)

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        await WidgetPlaybackBridge.handler?(.openDrivingMode)
        return .result()
    }
}
#endif
