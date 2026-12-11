import AppIntents
import Foundation
import MusicCore

@MainActor
final class AppCommandCenter {
    static let shared = AppCommandCenter()
    weak var environment: AppEnvironment?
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
                return .result(dialog: "已开始播放我喜欢的音乐。")
            }
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.togglePlayPause()
        let stateText = env.playerService.status == .playing ? "正在播放" : "已暂停"
        return .result(dialog: "\(stateText)：\(env.playerService.currentTrack?.title ?? "音乐")")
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
        return .result(dialog: "已切换到：\(env.playerService.currentTrack?.title ?? "下一首")")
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
        return .result(dialog: "已切换到：\(env.playerService.currentTrack?.title ?? "上一首")")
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
        return .result(dialog: "正在播放我喜欢的音乐，共 \(favs.count) 首。")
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
