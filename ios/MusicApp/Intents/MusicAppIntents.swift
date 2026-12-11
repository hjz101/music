import AppIntents
import Foundation
import MusicCore
import MusicWidgetShared

struct MusicAppIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [MusicWidgetSharedIntentsPackage.self]
    }
}

@MainActor
final class AppCommandCenter {
    static let shared = AppCommandCenter()
    var environment: AppEnvironment?
}

@MainActor
private func formatIntentPlaybackDialog(player: AudioPlayerService, fallbackTitle: String) -> String {
    let title = player.currentTrack?.title ?? fallbackTitle
    switch player.status {
    case .playing:
        return "正在播放：\(title)"
    case .paused:
        return "已暂停：\(title)"
    case .loading:
        return "正在加载：\(title)"
    case .failed(let msg):
        return "播放失败：\(msg)"
    case .idle:
        return "当前未在播放。"
    }
}

struct PlayPauseMusicIntent: AppIntent {
    static let title: LocalizedStringResource = "播放或暂停音乐"
    static let description = IntentDescription("切换当前播放状态，若队列为空则播放收藏歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let env = AppCommandCenter.shared.environment else {
            return .result(dialog: "请先打开音乐 App。")
        }
        await env.bootstrapIfNeeded()
        if env.playerService.currentTrack == nil {
            if !env.libraryStore.favorites.isEmpty {
                env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                await env.playerService.waitUntilLoadSettles()
                return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "我喜欢的音乐")))
            }
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.togglePlayPause()
        await env.playerService.waitUntilLoadSettles()
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "音乐")))
    }
}

struct NextTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "播放下一首"
    static let description = IntentDescription("切换到播放队列中的下一首歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let env = AppCommandCenter.shared.environment else {
            return .result(dialog: "请先打开音乐 App。")
        }
        await env.bootstrapIfNeeded()
        guard !env.playerService.queue.isEmpty else {
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.next()
        await env.playerService.waitUntilLoadSettles()
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "下一首")))
    }
}

struct PreviousTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "播放上一首"
    static let description = IntentDescription("切换到播放队列中的上一首歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let env = AppCommandCenter.shared.environment else {
            return .result(dialog: "请先打开音乐 App。")
        }
        await env.bootstrapIfNeeded()
        guard !env.playerService.queue.isEmpty else {
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.previous()
        await env.playerService.waitUntilLoadSettles()
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "上一首")))
    }
}

struct PlayFavoritesIntent: AppIntent {
    static let title: LocalizedStringResource = "播放我喜欢的音乐"
    static let description = IntentDescription("直接播放收藏列表中的全部歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let env = AppCommandCenter.shared.environment else {
            return .result(dialog: "请先打开音乐 App。")
        }
        await env.bootstrapIfNeeded()
        let favs = env.libraryStore.favorites
        guard !favs.isEmpty else {
            return .result(dialog: "收藏列表为空。")
        }
        env.playerService.play(tracks: favs, startIndex: 0)
        await env.playerService.waitUntilLoadSettles()
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "我喜欢的音乐")))
    }
}

struct SetSleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "设置音乐定时关闭"
    static let description = IntentDescription("在指定分钟后自动暂停播放（传 0 取消定时）。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "分钟数", default: 30, inclusiveRange: (0, 180))
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let env = AppCommandCenter.shared.environment else {
            return .result(dialog: "请先打开音乐 App。")
        }
        await env.bootstrapIfNeeded()
        if minutes <= 0 {
            env.playerService.cancelSleepTimer()
            return .result(dialog: "已取消定时关闭。")
        }
        env.playerService.setSleepTimer(.countdown(TimeInterval(minutes * 60)))
        return .result(dialog: "已设置 \(minutes) 分钟后自动暂停。")
    }
}

struct MusicAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayPauseMusicIntent(),
            phrases: [
                "用\(.applicationName)播放音乐",
                "用\(.applicationName)暂停音乐"
            ],
            shortTitle: "播放或暂停",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "用\(.applicationName)切到下一首",
                "用\(.applicationName)下一首"
            ],
            shortTitle: "下一首",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: PlayFavoritesIntent(),
            phrases: [
                "用\(.applicationName)播放我喜欢的音乐"
            ],
            shortTitle: "播放我喜欢",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: SetSleepTimerIntent(),
            phrases: [
                "用\(.applicationName)设置定时关闭"
            ],
            shortTitle: "定时关闭",
            systemImageName: "moon.zzz.fill"
        )
    }
}
