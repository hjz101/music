import Foundation

public enum HomeQuickAction: String, CaseIterable, Equatable, Sendable {
    case resumePlayback = "com.hjz101.music.shortcut.resume"
    case search = "com.hjz101.music.shortcut.search"
    case drivingMode = "com.hjz101.music.shortcut.driving"
    case shuffleFavorites = "com.hjz101.music.shortcut.shuffleFavorites"

    /// Static shortcuts declared in Info.plist (`UIApplicationShortcutItems`) so long-press works before first launch.
    public static let staticActions: [HomeQuickAction] = [.search, .drivingMode]

    /// Dynamic shortcuts registered via `UIApplication.shared.shortcutItems` (disjoint from staticActions; total <= 4).
    public static let dynamicActions: [HomeQuickAction] = [.resumePlayback, .shuffleFavorites]
}

public struct QuickActionDescriptor: Equatable, Sendable {
    public let action: HomeQuickAction
    public let title: String
    public let subtitle: String?
    public let systemImageName: String

    public init(
        action: HomeQuickAction,
        title: String,
        subtitle: String?,
        systemImageName: String
    ) {
        self.action = action
        self.title = title
        self.subtitle = subtitle
        self.systemImageName = systemImageName
    }
}

public enum HomeQuickActionBuilder {
    public static func buildDynamicDescriptors(
        currentTrackTitle: String?,
        currentTrackArtist: String?,
        isPlaying: Bool,
        favoritesCount: Int
    ) -> [QuickActionDescriptor] {
        let cleanTitle = currentTrackTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanArtist = currentTrackArtist?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resumeSubtitle: String?
        if !cleanTitle.isEmpty {
            resumeSubtitle = cleanArtist.isEmpty ? cleanTitle : "\(cleanTitle) · \(cleanArtist)"
        } else {
            resumeSubtitle = favoritesCount > 0 ? "从收藏继续聆听" : nil
        }

        let resumeItem = QuickActionDescriptor(
            action: .resumePlayback,
            title: isPlaying ? "暂停播放" : "继续播放",
            subtitle: resumeSubtitle,
            systemImageName: isPlaying ? "pause.fill" : "play.fill"
        )

        let safeFavCount = max(0, favoritesCount)
        let shuffleItem = QuickActionDescriptor(
            action: .shuffleFavorites,
            title: "随机播放收藏",
            subtitle: safeFavCount > 0 ? "共 \(safeFavCount) 首收藏" : "随机播放曲库",
            systemImageName: "shuffle"
        )

        return [resumeItem, shuffleItem]
    }
}
