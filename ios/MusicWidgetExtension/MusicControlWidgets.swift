import AppIntents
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

// MARK: - 1. Favorite Control Widget (红心收藏)

struct MusicFavoriteControlValue: Sendable {
    let isFavorite: Bool
    let trackTitle: String
    let trackID: String?
}

struct MusicFavoriteControlValueProvider: ControlValueProvider {
    var previewValue: MusicFavoriteControlValue {
        MusicFavoriteControlValue(isFavorite: true, trackTitle: "晴天", trackID: "preview")
    }

    func currentValue() async throws -> MusicFavoriteControlValue {
        let snapshot = SharedWidgetStore.load()
        let state = MusicControlState.load()
        return MusicFavoriteControlValue(
            isFavorite: snapshot.hasTrack && snapshot.trackId == state.trackID && state.isFavorite,
            trackTitle: snapshot.hasTrack ? snapshot.title : (SharedWidgetStore.isAppGroupAvailable ? "暂无歌曲" : "需 App Group 同步歌曲"),
            trackID: snapshot.trackId
        )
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
                value.trackTitle,
                isOn: value.isFavorite,
                action: ControlToggleFavoriteIntent(trackID: value.trackID ?? "")
            ) { isOn in
                Label(isOn ? "已收藏" : "红心收藏", systemImage: isOn ? "heart.fill" : "heart")
            }
            .tint(.pink)
        }
        .displayName("红心收藏")
        .description("从控制中心快速收藏或取消收藏当前播放歌曲")
    }

}

// MARK: - 2. Song Recognition Control Widget (听歌识曲)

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

struct MusicSleepTimerControlValueProvider: ControlValueProvider {
    var previewValue: MusicControlState { MusicControlState(sleepLabel: "定时 30 分") }

    func currentValue() async throws -> MusicControlState { MusicControlState.load() }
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
                isOn: value.sleepLabel != nil,
                action: ControlToggleSleepTimerIntent(stateless: !SharedWidgetStore.isAppGroupAvailable)
            ) { isOn in
                Label(
                    SharedWidgetStore.isAppGroupAvailable ? (isOn ? (value.sleepLabel ?? "定时 30 分") : "睡眠定时") : "切换定时",
                    systemImage: isOn ? "moon.zzz.fill" : "moon.zzz"
                )
            }
            .tint(.purple)
        }
        .displayName("睡眠定时")
        .description("从控制中心快速开启 30 分钟睡眠定时或取消定时")
    }
}
