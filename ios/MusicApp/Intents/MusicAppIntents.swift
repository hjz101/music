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

    /// Resolves the live `AppEnvironment`, lazily instantiating `AppEnvironment.shared` during headless background intent wakeups.
    func resolveEnvironment() -> AppEnvironment {
        if let environment {
            return environment
        }
        let sharedEnv = AppEnvironment.shared
        environment = sharedEnv
        return sharedEnv
    }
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

struct PlayPauseMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放或暂停音乐"
    static let description = IntentDescription("切换当前播放状态，若队列为空则播放收藏歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        if env.playerService.currentTrack == nil {
            if !env.libraryStore.favorites.isEmpty {
                env.playerService.play(tracks: env.libraryStore.favorites, startIndex: 0)
                await env.playerService.waitUntilLoadSettles()
                env.liveActivityCoordinator.sync(from: env.playerService, force: true)
                return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "我喜欢的音乐")))
            }
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.togglePlayPause()
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "音乐")))
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放下一首"
    static let description = IntentDescription("切换到播放队列中的下一首歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        guard !env.playerService.queue.isEmpty else {
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.next()
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "下一首")))
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放上一首"
    static let description = IntentDescription("切换到播放队列中的上一首歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        guard !env.playerService.queue.isEmpty else {
            return .result(dialog: "当前播放队列为空。")
        }
        env.playerService.previous()
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "上一首")))
    }
}

struct PlayFavoritesIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放我喜欢的音乐"
    static let description = IntentDescription("直接播放收藏列表中的全部歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        let favs = env.libraryStore.favorites
        guard !favs.isEmpty else {
            return .result(dialog: "收藏列表为空。")
        }
        env.playerService.play(tracks: favs, startIndex: 0)
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return .result(dialog: IntentDialog(stringLiteral: formatIntentPlaybackDialog(player: env.playerService, fallbackTitle: "我喜欢的音乐")))
    }
}

struct SetSleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "设置音乐定时关闭"
    static let description = IntentDescription("在指定分钟后自动暂停播放，或选择播完当前歌曲暂停（传 0 取消定时）。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "分钟数", default: 30, inclusiveRange: (0, 180))
    var minutes: Int

    @Parameter(title: "播完当前歌曲暂停", default: false)
    var endOfTrack: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        if endOfTrack {
            env.playerService.setSleepTimer(.endOfTrack)
            return .result(dialog: "已设置播完当前歌曲后自动暂停。")
        }
        if minutes <= 0 {
            env.playerService.cancelSleepTimer()
            return .result(dialog: "已取消定时关闭。")
        }
        env.playerService.setSleepTimer(.countdown(TimeInterval(minutes * 60)))
        return .result(dialog: "已设置 \(minutes) 分钟后自动暂停。")
    }
}

struct PlayNamedPlaylistIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放指定歌单"
    static let description = IntentDescription("按歌单名称模糊匹配并直接开始播放，适合车载蓝牙与 NFC 自动化。")
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "歌单名称",
        requestValueDialog: IntentDialog("想播放哪个歌单？")
    )
    var playlistName: String

    @Parameter(title: "随机播放", default: false)
    var shuffle: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        let candidates = env.libraryStore.playlists.map {
            PlaylistMatchCandidate(id: $0.playlistId, name: $0.name)
        }
        guard let matched = PlaylistIntentMatcher.bestMatch(named: playlistName, in: candidates),
              let record = env.libraryStore.playlists.first(where: { $0.playlistId == matched.id }) else {
            return .result(dialog: "未找到名为「\(playlistName)」的歌单。")
        }
        let tracks = record.decodedTracks()
        guard !tracks.isEmpty else {
            return .result(dialog: "歌单「\(record.name)」里暂无歌曲。")
        }
        if shuffle {
            env.playerService.playMode = .shuffle
            let idx = Int.random(in: 0..<tracks.count)
            env.playerService.play(tracks: tracks, startIndex: idx)
        } else {
            env.playerService.play(tracks: tracks, startIndex: 0)
        }
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return .result(dialog: "正在播放歌单「\(record.name)」：\(env.playerService.currentTrack?.title ?? tracks[0].title)")
    }
}

enum EqualizerPresetAppOption: String, AppEnum {
    case off
    case flat
    case pop
    case rock
    case classical
    case vocal
    case bassBoost
    case electronic

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "均衡器预设")

    static let caseDisplayRepresentations: [EqualizerPresetAppOption: DisplayRepresentation] = [
        .off: "关闭均衡器（直通）",
        .flat: "平直",
        .pop: "流行",
        .rock: "摇滚",
        .classical: "古典",
        .vocal: "人声",
        .bassBoost: "低音增强",
        .electronic: "电子"
    ]

    var mappedPreset: EqualizerPreset? {
        switch self {
        case .off: return nil
        case .flat: return .flat
        case .pop: return .pop
        case .rock: return .rock
        case .classical: return .classical
        case .vocal: return .vocal
        case .bassBoost: return .bassBoost
        case .electronic: return .electronic
        }
    }
}

struct SelectEqualizerPresetIntent: AppIntent {
    static let title: LocalizedStringResource = "切换均衡器预设"
    static let description = IntentDescription("快速切换 5 段均衡器预设或关闭均衡器。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "预设")
    var preset: EqualizerPresetAppOption

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        if let mapped = preset.mappedPreset {
            let current = env.equalizerSettings
            // Keep `isEnabled: true` explicitly even for `.flat` so `.flat` stays distinct from `.off`.
            env.equalizerSettings = EqualizerSettings(
                isEnabled: true,
                preset: mapped,
                bandGainsDB: mapped.defaultGainsDB,
                preampGainDB: current.preampGainDB,
                balance: current.balance,
                loudnessNormalizationEnabled: current.loudnessNormalizationEnabled
            )
            return .result(dialog: "已切换均衡器预设：\(mapped.displayName)。")
        } else {
            var updated = env.equalizerSettings
            updated.isEnabled = false
            env.equalizerSettings = updated
            return .result(dialog: "已关闭均衡器（恢复直通）。")
        }
    }
}

struct OpenDrivingModeShortcutIntent: AppIntent {
    static let title: LocalizedStringResource = "打开驾驶模式"
    static let description = IntentDescription("启动 Music 高对比大触控驾驶/摆台界面，适合连接车载蓝牙自动触发。")
    static let supportedModes: IntentModes = .foreground(.dynamic)

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        env.openDrivingMode()
        Task { @MainActor in
            await env.bootstrapIfNeeded()
            env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        }
        return .result(dialog: "已打开驾驶模式。")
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
            intent: PlayNamedPlaylistIntent(),
            phrases: [
                "用\(.applicationName)播放歌单"
            ],
            shortTitle: "播放指定歌单",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: SelectEqualizerPresetIntent(),
            phrases: [
                "用\(.applicationName)把均衡器切到\(\.$preset)",
                "用\(.applicationName)切换均衡器"
            ],
            shortTitle: "切换均衡器",
            systemImageName: "slider.vertical.3"
        )
        AppShortcut(
            intent: OpenDrivingModeShortcutIntent(),
            phrases: [
                "用\(.applicationName)打开驾驶模式"
            ],
            shortTitle: "驾驶模式",
            systemImageName: "car.fill"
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
