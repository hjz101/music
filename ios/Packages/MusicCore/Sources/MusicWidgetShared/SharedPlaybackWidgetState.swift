import Foundation

#if canImport(ActivityKit) && os(iOS)
import ActivityKit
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
}

public enum WidgetDeepLink {
    public static let scheme = "musicapp"

    public enum Action: String, CaseIterable, Sendable {
        case open
        case togglePlayPause = "toggle"
        case next
        case previous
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

#if canImport(ActivityKit) && os(iOS)
public struct MusicPlaybackActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var title: String
        public var artist: String
        public var isPlaying: Bool
        public var qualityLabel: String
        public var progress: Double

        public init(
            title: String,
            artist: String,
            isPlaying: Bool,
            qualityLabel: String,
            progress: Double
        ) {
            self.title = title
            self.artist = artist
            self.isPlaying = isPlaying
            self.qualityLabel = qualityLabel
            self.progress = min(1.0, max(0.0, progress.isFinite ? progress : 0))
        }
    }

    public var sourceLabel: String

    public init(sourceLabel: String = "Music") {
        self.sourceLabel = sourceLabel
    }
}
#endif
