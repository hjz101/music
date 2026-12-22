import AppIntents
import CoreFoundation
import Foundation
import MusicCore
import MusicWidgetShared

#if canImport(WidgetKit)
import WidgetKit
#endif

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
            // Mutate existing settings so 10-band mode, AutoEQ, stereo width, vocal cut, ReplayGain, and silence skip stay intact.
            var updated = env.equalizerSettings
            updated.isEnabled = true
            updated.preset = mapped
            updated.bandGainsDB = mapped.defaultGainsDB
            updated.tenBandGainsDB = mapped.defaultTenBandGainsDB
            env.equalizerSettings = updated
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

// MARK: - Control Center Quick Control Bridge & AppIntents

@MainActor
enum ControlCenterActionBridge {
    static let favoriteActiveKey = "com.hjz101.music.control.isFavorite"
    static let favoriteTrackIdKey = "com.hjz101.music.control.favoriteTrackId"
    static let sleepTimerActiveKey = "com.hjz101.music.control.sleepTimerActive"
    static let sleepTimerMinutesKey = "com.hjz101.music.control.sleepTimerMinutes"
    static let pendingActionKey = "com.hjz101.music.control.pendingAction"
    static let pendingActionTimestampKey = "com.hjz101.music.control.pendingActionTimestamp"
    static let darwinNotificationName = "com.hjz101.music.controlCenterAction"

    static let songRecognitionRequestedNotification = Notification.Name("com.hjz101.music.openSongRecognitionRequested")

    private static var hasRegisteredDarwinObserver = false

    static func startObservingDarwinSignals() {
        guard !hasRegisteredDarwinObserver else { return }
        hasRegisteredDarwinObserver = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            nil,
            { _, _, _, _, _ in
                Task { @MainActor in
                    let env = AppCommandCenter.shared.resolveEnvironment()
                    await ControlCenterActionBridge.consumePendingActionIfNeeded(env: env)
                }
            },
            darwinNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    static func syncState(from env: AppEnvironment) {
        let defaults = SharedWidgetStore.resolvedDefaults()
        if let track = env.playerService.currentTrack {
            defaults.set(env.libraryStore.isFavorite(track), forKey: favoriteActiveKey)
            defaults.set(track.id, forKey: favoriteTrackIdKey)
        } else {
            defaults.set(false, forKey: favoriteActiveKey)
            defaults.removeObject(forKey: favoriteTrackIdKey)
        }

        let isSleepActive = env.playerService.sleepTimerMode != .off
        defaults.set(isSleepActive, forKey: sleepTimerActiveKey)
        if let remaining = env.playerService.sleepTimerRemaining, remaining > 0 {
            defaults.set(max(1, Int(ceil(remaining / 60.0))), forKey: sleepTimerMinutesKey)
        } else {
            defaults.set(isSleepActive ? 30 : 0, forKey: sleepTimerMinutesKey)
        }

        #if canImport(WidgetKit)
        ControlCenter.shared.reloadAllControls()
        #endif
    }

    static func consumePendingActionIfNeeded(env: AppEnvironment) async {
        let defaults = SharedWidgetStore.resolvedDefaults()
        guard let action = defaults.string(forKey: pendingActionKey), !action.isEmpty else {
            return
        }
        let timestamp = defaults.double(forKey: pendingActionTimestampKey)
        defaults.removeObject(forKey: pendingActionKey)
        defaults.removeObject(forKey: pendingActionTimestampKey)

        // Ignore stale commands older than 60 seconds.
        if timestamp > 0 && abs(Date().timeIntervalSince1970 - timestamp) > 60 {
            return
        }

        await env.bootstrapIfNeeded()
        switch action {
        case "toggleFavorite":
            if let track = env.playerService.currentTrack {
                env.toggleFavorite(track)
            }
            syncState(from: env)

        case "openSongRecognition":
            NotificationCenter.default.post(name: songRecognitionRequestedNotification, object: nil)

        case "startRoamRadio":
            _ = await startRoamRadio(env: env)
            syncState(from: env)

        case "toggleSleepTimer":
            if env.playerService.sleepTimerMode == .off {
                env.playerService.setSleepTimer(.countdown(30 * 60))
            } else {
                env.playerService.cancelSleepTimer()
            }
            syncState(from: env)

        default:
            break
        }
    }

    static func startRoamRadio(env: AppEnvironment) async -> (started: Bool, count: Int) {
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let pool = env.allCuratableTracks.isEmpty ? env.localLibraryManager.allTracks : env.allCuratableTracks
        let result = RoamRadioBuilder.buildMix(
            favorites: env.libraryStore.favorites,
            discoveryPool: pool,
            lastPlayedByKey: meta.lastPlayedByKey,
            playCountByKey: meta.playCountByKey,
            excludedPredicate: { env.curationStore.isExcludedFromShuffle($0) }
        )
        let tracksToPlay: [Track] = !result.tracks.isEmpty
            ? result.tracks
            : (!env.libraryStore.favorites.isEmpty ? env.libraryStore.favorites.shuffled() : pool.shuffled())
        guard !tracksToPlay.isEmpty else {
            return (false, 0)
        }
        env.playerService.play(tracks: tracksToPlay, startIndex: 0)
        await env.playerService.waitUntilLoadSettles()
        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
        return (true, tracksToPlay.count)
    }
}

struct ToggleFavoriteIntent: AppIntent {
    static let title: LocalizedStringResource = "红心收藏当前歌曲"
    static let description = IntentDescription("收藏或取消收藏欣然当前正在播放的歌曲。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        guard let track = env.playerService.currentTrack else {
            return .result(dialog: "当前没有正在播放的歌曲。")
        }
        env.toggleFavorite(track)
        let isFav = env.libraryStore.isFavorite(track)
        ControlCenterActionBridge.syncState(from: env)
        return .result(dialog: isFav ? "已收藏：\(track.title)" : "已取消收藏：\(track.title)")
    }
}

struct OpenSongRecognitionIntent: AppIntent {
    static let title: LocalizedStringResource = "打开听歌识曲"
    static let description = IntentDescription("一键启动欣然听歌识曲，快速识别周围播放的音乐。")
    static let supportedModes: IntentModes = .foreground(.dynamic)

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        NotificationCenter.default.post(name: ControlCenterActionBridge.songRecognitionRequestedNotification, object: nil)
        Task { @MainActor in
            await env.bootstrapIfNeeded()
        }
        return .result(dialog: "已打开听歌识曲。")
    }
}

struct StartRoamRadioIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "开启私人漫游"
    static let description = IntentDescription("结合红心收藏、尘封曲目与推荐曲库一键开启私人漫游电台。")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        let outcome = await ControlCenterActionBridge.startRoamRadio(env: env)
        ControlCenterActionBridge.syncState(from: env)
        guard outcome.started else {
            return .result(dialog: "曲库暂无可漫游的歌曲，请先收藏或导入歌曲。")
        }
        return .result(dialog: "已开启私人漫游，共 \(outcome.count) 首：\(env.playerService.currentTrack?.title ?? "私人电台")")
    }
}

struct ToggleSleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "切换睡眠定时"
    static let description = IntentDescription("快速开启 30 分钟睡眠定时关闭，若已开启则取消定时。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "默认分钟数", default: 30, inclusiveRange: (5, 180))
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let env = AppCommandCenter.shared.resolveEnvironment()
        await env.bootstrapIfNeeded()
        if env.playerService.sleepTimerMode == .off {
            let clamped = max(5, min(180, minutes))
            env.playerService.setSleepTimer(.countdown(TimeInterval(clamped * 60)))
            ControlCenterActionBridge.syncState(from: env)
            return .result(dialog: "已开启 \(clamped) 分钟睡眠定时。")
        } else {
            env.playerService.cancelSleepTimer()
            ControlCenterActionBridge.syncState(from: env)
            return .result(dialog: "已关闭睡眠定时。")
        }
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
        AppShortcut(
            intent: ToggleFavoriteIntent(),
            phrases: [
                "用\(.applicationName)红心收藏当前歌曲",
                "用\(.applicationName)收藏这首歌"
            ],
            shortTitle: "红心收藏",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: StartRoamRadioIntent(),
            phrases: [
                "用\(.applicationName)开启私人漫游",
                "用\(.applicationName)私人漫游"
            ],
            shortTitle: "私人漫游",
            systemImageName: "radio.fill"
        )
        AppShortcut(
            intent: OpenSongRecognitionIntent(),
            phrases: [
                "用\(.applicationName)听歌识曲"
            ],
            shortTitle: "听歌识曲",
            systemImageName: "shazam.logo.fill"
        )
    }
}
