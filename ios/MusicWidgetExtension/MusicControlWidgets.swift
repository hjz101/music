import AppIntents
import CoreFoundation
import MusicWidgetShared
import SwiftUI
import WidgetKit

struct MusicControlPlaybackValue: Sendable {
    let isPlaying: Bool
    let title: String
    let hasTrack: Bool
    let isAppGroupAvailable: Bool
}

struct MusicPlaybackControlValueProvider: ControlValueProvider {
    var previewValue: MusicControlPlaybackValue {
        MusicControlPlaybackValue(isPlaying: true, title: "晴天", hasTrack: true, isAppGroupAvailable: true)
    }

    func currentValue() async throws -> MusicControlPlaybackValue {
        let appGroupAvailable = SharedWidgetStore.isAppGroupAvailable
        let snapshot = SharedWidgetStore.load()
        return MusicControlPlaybackValue(
            isPlaying: snapshot.isPlaying,
            title: snapshot.hasTrack ? snapshot.title : "欣然",
            hasTrack: snapshot.hasTrack,
            isAppGroupAvailable: appGroupAvailable
        )
    }
}

struct MusicPlayPauseControlWidget: ControlWidget {
    static let kind = "MusicPlayPauseControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind,
            provider: MusicPlaybackControlValueProvider()
        ) { value in
            ControlWidgetToggle(
                value.isAppGroupAvailable ? value.title : "播放 / 暂停",
                isOn: value.isAppGroupAvailable ? value.isPlaying : false,
                action: ControlSetPlaybackIntent(stateless: !value.isAppGroupAvailable)
            ) { isOn in
                Label(
                    value.isAppGroupAvailable
                        ? (isOn ? "正在播放" : "已暂停")
                        : "切换播放",
                    systemImage: value.isAppGroupAvailable
                        ? (isOn ? "pause.fill" : "play.fill")
                        : "playpause.fill"
                )
            }
            .tint(.indigo)
        }
        .displayName("播放 / 暂停")
        .description("从控制中心快速控制欣然播放或暂停")
    }
}

struct MusicNextTrackControlWidget: ControlWidget {
    static let kind = "MusicNextTrackControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: WidgetNextTrackIntent()) {
                Label("下一首", systemImage: "forward.end.fill")
            }
            .tint(.indigo)
        }
        .displayName("下一首")
        .description("从控制中心直接切换到下一首歌曲")
    }
}

struct MusicDrivingModeControlWidget: ControlWidget {
    static let kind = "MusicDrivingModeControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenDrivingModeIntent()) {
                Label("驾驶模式", systemImage: "car.fill")
            }
            .tint(.mint)
        }
        .displayName("驾驶模式")
        .description("一键启动欣然驾驶 / 待机大触控界面")
    }
}

// MARK: - Shared Control Center Quick Actions State

private enum ControlCenterWidgetStore {
    static let favoriteActiveKey = "com.hjz101.music.control.isFavorite"
    static let favoriteTrackIdKey = "com.hjz101.music.control.favoriteTrackId"
    static let sleepTimerActiveKey = "com.hjz101.music.control.sleepTimerActive"
    static let sleepTimerMinutesKey = "com.hjz101.music.control.sleepTimerMinutes"
    static let pendingActionKey = "com.hjz101.music.control.pendingAction"
    static let pendingActionTimestampKey = "com.hjz101.music.control.pendingActionTimestamp"
    static let darwinNotificationName = "com.hjz101.music.controlCenterAction"

    static func recordPendingAction(_ action: String) {
        let defaults = SharedWidgetStore.resolvedDefaults()
        defaults.set(action, forKey: pendingActionKey)
        defaults.set(Date().timeIntervalSince1970, forKey: pendingActionTimestampKey)
        postDarwinSignal()
    }

    static func postDarwinSignal() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(darwinNotificationName as CFString),
            nil,
            nil,
            true
        )
    }
}

// MARK: - 1. Favorite Control Widget (红心收藏)

struct MusicFavoriteControlValue: Sendable {
    let isFavorite: Bool
    let trackTitle: String
    let hasTrack: Bool
    let isAppGroupAvailable: Bool
}

struct MusicFavoriteControlValueProvider: ControlValueProvider {
    var previewValue: MusicFavoriteControlValue {
        MusicFavoriteControlValue(isFavorite: true, trackTitle: "晴天", hasTrack: true, isAppGroupAvailable: true)
    }

    func currentValue() async throws -> MusicFavoriteControlValue {
        let available = SharedWidgetStore.isAppGroupAvailable
        let snapshot = SharedWidgetStore.load()
        let defaults = SharedWidgetStore.resolvedDefaults()
        let savedFav = defaults.bool(forKey: ControlCenterWidgetStore.favoriteActiveKey)
        let savedTrackId = defaults.string(forKey: ControlCenterWidgetStore.favoriteTrackIdKey)
        let matchesCurrentTrack = snapshot.hasTrack && savedTrackId == snapshot.trackId
        return MusicFavoriteControlValue(
            isFavorite: matchesCurrentTrack ? savedFav : false,
            trackTitle: snapshot.hasTrack ? snapshot.title : "当前歌曲",
            hasTrack: snapshot.hasTrack,
            isAppGroupAvailable: available
        )
    }
}

struct ControlToggleFavoriteIntent: SetValueIntent {
    static let title: LocalizedStringResource = "红心收藏"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    @Parameter(title: "已收藏")
    var value: Bool

    init() {
        self.value = true
    }

    init(value: Bool) {
        self.value = value
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let snapshot = SharedWidgetStore.load()
        let defaults = SharedWidgetStore.resolvedDefaults()
        defaults.set(value, forKey: ControlCenterWidgetStore.favoriteActiveKey)
        if let trackId = snapshot.trackId {
            defaults.set(trackId, forKey: ControlCenterWidgetStore.favoriteTrackIdKey)
        }
        ControlCenterWidgetStore.recordPendingAction("toggleFavorite")
        ControlCenter.shared.reloadControls(ofKind: MusicFavoriteControlWidget.kind)
        return .result()
    }
}

struct MusicFavoriteControlWidget: ControlWidget {
    static let kind = "MusicFavoriteControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind,
            provider: MusicFavoriteControlValueProvider()
        ) { value in
            ControlWidgetToggle(
                value.hasTrack ? value.trackTitle : "红心收藏",
                isOn: value.isAppGroupAvailable ? value.isFavorite : false,
                action: ControlToggleFavoriteIntent()
            ) { isOn in
                Label(
                    isOn ? "已收藏" : "红心收藏",
                    systemImage: isOn ? "heart.fill" : "heart"
                )
            }
            .tint(.pink)
        }
        .displayName("红心收藏")
        .description("从控制中心快速收藏或取消收藏当前播放歌曲")
    }
}

// MARK: - 2. Song Recognition Control Widget (听歌识曲)

struct ControlOpenSongRecognitionIntent: AppIntent {
    static let title: LocalizedStringResource = "听歌识曲"
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        ControlCenterWidgetStore.recordPendingAction("openSongRecognition")
        return .result(opensIntent: OpenURLIntent(WidgetDeepLink.url(for: .open)))
    }
}

struct MusicSongRecognitionControlWidget: ControlWidget {
    static let kind = "MusicSongRecognitionControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlOpenSongRecognitionIntent()) {
                Label("听歌识曲", systemImage: "shazam.logo.fill")
            }
            .tint(.cyan)
        }
        .displayName("听歌识曲")
        .description("从控制中心一键打开欣然听歌识曲")
    }
}

// MARK: - 3. Private Roam Radio Control Widget (私人漫游)

struct ControlStartRoamRadioIntent: AppIntent {
    static let title: LocalizedStringResource = "私人漫游"
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        ControlCenterWidgetStore.recordPendingAction("startRoamRadio")
        return .result(opensIntent: OpenURLIntent(WidgetDeepLink.url(for: .open)))
    }
}

struct MusicRoamRadioControlWidget: ControlWidget {
    static let kind = "MusicRoamRadioControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: ControlStartRoamRadioIntent()) {
                Label("私人漫游", systemImage: "radio.fill")
            }
            .tint(.teal)
        }
        .displayName("私人漫游")
        .description("一键开启欣然私人漫游个性化电台")
    }
}

// MARK: - 4. Sleep Timer Control Widget (睡眠定时)

struct MusicSleepTimerControlValue: Sendable {
    let isActive: Bool
    let minutes: Int
    let isAppGroupAvailable: Bool
}

struct MusicSleepTimerControlValueProvider: ControlValueProvider {
    var previewValue: MusicSleepTimerControlValue {
        MusicSleepTimerControlValue(isActive: true, minutes: 30, isAppGroupAvailable: true)
    }

    func currentValue() async throws -> MusicSleepTimerControlValue {
        let available = SharedWidgetStore.isAppGroupAvailable
        let defaults = SharedWidgetStore.resolvedDefaults()
        let active = defaults.bool(forKey: ControlCenterWidgetStore.sleepTimerActiveKey)
        let minutes = defaults.integer(forKey: ControlCenterWidgetStore.sleepTimerMinutesKey)
        return MusicSleepTimerControlValue(
            isActive: active,
            minutes: minutes > 0 ? minutes : 30,
            isAppGroupAvailable: available
        )
    }
}

struct ControlToggleSleepTimerIntent: SetValueIntent {
    static let title: LocalizedStringResource = "睡眠定时"
    static let isDiscoverable: Bool = false
    static let openAppWhenRun: Bool = false

    @Parameter(title: "开启睡眠定时")
    var value: Bool

    init() {
        self.value = true
    }

    init(value: Bool) {
        self.value = value
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let defaults = SharedWidgetStore.resolvedDefaults()
        defaults.set(value, forKey: ControlCenterWidgetStore.sleepTimerActiveKey)
        defaults.set(value ? 30 : 0, forKey: ControlCenterWidgetStore.sleepTimerMinutesKey)
        ControlCenterWidgetStore.recordPendingAction("toggleSleepTimer")
        ControlCenter.shared.reloadControls(ofKind: MusicSleepTimerControlWidget.kind)
        return .result()
    }
}

struct MusicSleepTimerControlWidget: ControlWidget {
    static let kind = "MusicSleepTimerControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind,
            provider: MusicSleepTimerControlValueProvider()
        ) { value in
            ControlWidgetToggle(
                "睡眠定时",
                isOn: value.isAppGroupAvailable ? value.isActive : false,
                action: ControlToggleSleepTimerIntent()
            ) { isOn in
                Label(
                    isOn ? "定时 \(value.minutes)分" : "睡眠定时",
                    systemImage: isOn ? "moon.zzz.fill" : "moon.zzz"
                )
            }
            .tint(.purple)
        }
        .displayName("睡眠定时")
        .description("从控制中心快速开启 30 分钟睡眠定时或取消定时")
    }
}
