import AppIntents
import MusicWidgetShared
import SwiftUI
import WidgetKit

struct MusicControlPlaybackValue: Sendable {
    let isPlaying: Bool
    let title: String
    let hasTrack: Bool
}

struct MusicPlaybackControlValueProvider: ControlValueProvider {
    var previewValue: MusicControlPlaybackValue {
        MusicControlPlaybackValue(isPlaying: true, title: "晴天", hasTrack: true)
    }

    func currentValue() async throws -> MusicControlPlaybackValue {
        let snapshot = SharedWidgetStore.load()
        return MusicControlPlaybackValue(
            isPlaying: snapshot.isPlaying,
            title: snapshot.hasTrack ? snapshot.title : "Music",
            hasTrack: snapshot.hasTrack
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
                value.title,
                isOn: value.isPlaying,
                action: ControlSetPlaybackIntent()
            ) { isOn in
                Label(
                    isOn ? "正在播放" : "已暂停",
                    systemImage: isOn ? "pause.fill" : "play.fill"
                )
            }
            .tint(.indigo)
        }
        .displayName("播放 / 暂停")
        .description("从控制中心快速控制 Music 播放或暂停")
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
        .description("一键启动 Music 驾驶 / 待机大触控界面")
    }
}
