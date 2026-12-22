import Foundation
import Observation

public enum DoubleTapSeekSeconds: Int, Codable, CaseIterable, Identifiable, Sendable {
    case five = 5
    case ten = 10
    case fifteen = 15
    case thirty = 30

    public var id: Int { rawValue }

    public var timeInterval: TimeInterval {
        TimeInterval(rawValue)
    }

    public var displayName: String {
        "\(rawValue) 秒"
    }
}

public enum CoverDoubleTapAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case favorite
    case playPause
    case lyricCard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "无操作"
        case .favorite: return "收藏 / 取消收藏"
        case .playPause: return "播放 / 暂停"
        case .lyricCard: return "生成歌词分享卡"
        }
    }

    public var systemImage: String {
        switch self {
        case .none: return "nosign"
        case .favorite: return "heart.fill"
        case .playPause: return "playpause.fill"
        case .lyricCard: return "rectangle.portrait.and.arrow.right"
        }
    }
}

public struct PlayerGestureConfig: Codable, Equatable, Sendable {
    public var doubleTapSeekEnabled: Bool
    public var doubleTapSeekSeconds: DoubleTapSeekSeconds
    public var leftEdgeBrightnessSwipeEnabled: Bool
    public var rightEdgeVolumeSwipeEnabled: Bool
    public var coverDoubleTapAction: CoverDoubleTapAction
    public var hapticFeedbackEnabled: Bool

    public init(
        doubleTapSeekEnabled: Bool = true,
        doubleTapSeekSeconds: DoubleTapSeekSeconds = .ten,
        leftEdgeBrightnessSwipeEnabled: Bool = true,
        rightEdgeVolumeSwipeEnabled: Bool = true,
        coverDoubleTapAction: CoverDoubleTapAction = .favorite,
        hapticFeedbackEnabled: Bool = true
    ) {
        self.doubleTapSeekEnabled = doubleTapSeekEnabled
        self.doubleTapSeekSeconds = doubleTapSeekSeconds
        self.leftEdgeBrightnessSwipeEnabled = leftEdgeBrightnessSwipeEnabled
        self.rightEdgeVolumeSwipeEnabled = rightEdgeVolumeSwipeEnabled
        self.coverDoubleTapAction = coverDoubleTapAction
        self.hapticFeedbackEnabled = hapticFeedbackEnabled
    }
}

@Observable
@MainActor
public final class PlayerGestureConfigStore {
    public static let shared = PlayerGestureConfigStore()

    public private(set) var config: PlayerGestureConfig

    private let defaults: UserDefaults
    private let storageKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.playerGestureConfig.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PlayerGestureConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = PlayerGestureConfig()
        }
    }

    public func update(_ transform: (inout PlayerGestureConfig) -> Void) {
        var next = config
        transform(&next)
        apply(next)
    }

    public func setDoubleTapSeekEnabled(_ enabled: Bool) {
        update { $0.doubleTapSeekEnabled = enabled }
    }

    public func setDoubleTapSeekSeconds(_ seconds: DoubleTapSeekSeconds) {
        update { $0.doubleTapSeekSeconds = seconds }
    }

    public func setLeftEdgeBrightnessSwipeEnabled(_ enabled: Bool) {
        update { $0.leftEdgeBrightnessSwipeEnabled = enabled }
    }

    public func setRightEdgeVolumeSwipeEnabled(_ enabled: Bool) {
        update { $0.rightEdgeVolumeSwipeEnabled = enabled }
    }

    public func setCoverDoubleTapAction(_ action: CoverDoubleTapAction) {
        update { $0.coverDoubleTapAction = action }
    }

    public func setHapticFeedbackEnabled(_ enabled: Bool) {
        update { $0.hapticFeedbackEnabled = enabled }
    }

    public func resetDefaults() {
        apply(PlayerGestureConfig())
    }

    /// Maps a vertical drag delta (`verticalDelta < 0` means dragging up) into a clamped `0...1` level.
    public static func adjustedEdgeLevel(
        initialLevel: Float,
        verticalDelta: Double,
        travelSpan: Double = 220.0
    ) -> Float {
        let base = max(0.0, min(1.0, initialLevel.isFinite ? initialLevel : 0.5))
        let span = max(40.0, travelSpan.isFinite ? travelSpan : 220.0)
        let deltaFraction = Float(-verticalDelta / span)
        return max(0.0, min(1.0, base + deltaFraction))
    }

    private func apply(_ next: PlayerGestureConfig) {
        config = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
