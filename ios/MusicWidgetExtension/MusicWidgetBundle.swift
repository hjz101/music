import ActivityKit
import AppIntents
import MusicWidgetShared
import SwiftUI
import UIKit
import WidgetKit

struct MusicWidgetExtensionIntentsPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [MusicWidgetSharedIntentsPackage.self]
    }
}

@main
struct MusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        MusicNowPlayingWidget()
        MusicDrivingModeAccessoryWidget()
        MusicLiveActivityWidget()
        MusicPlayPauseControlWidget()
        MusicNextTrackControlWidget()
        MusicDrivingModeControlWidget()
        MusicFavoriteControlWidget()
        MusicSongRecognitionControlWidget()
        MusicRoamRadioControlWidget()
        MusicSleepTimerControlWidget()
    }
}

private struct WidgetArtworkBadge: View {
    let artworkFileName: String?
    let isPlaying: Bool
    let size: CGFloat
    let cornerRadius: CGFloat
    let iconSize: CGFloat

    private let accentColor = Color(red: 0.39, green: 0.40, blue: 0.95)

    var body: some View {
        Group {
            if let data = SharedWidgetStore.loadArtworkData(fileName: artworkFileName),
               let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [accentColor, Color(red: 0.25, green: 0.72, blue: 0.96)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: isPlaying ? "waveform" : "music.note")
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Home Screen Widget (.systemSmall & .systemMedium)

struct MusicNowPlayingEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedNowPlayingSnapshot
}

struct MusicNowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> MusicNowPlayingEntry {
        MusicNowPlayingEntry(
            date: Date(),
            snapshot: SharedNowPlayingSnapshot(
                trackId: "placeholder",
                title: "夜曲",
                artist: "周杰伦",
                album: "十一月的萧邦",
                isPlaying: true,
                qualityLabel: "LOSSLESS",
                currentTime: 64,
                duration: 226
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MusicNowPlayingEntry) -> Void) {
        let snap = SharedWidgetStore.load()
        completion(MusicNowPlayingEntry(date: Date(), snapshot: snap.hasTrack ? snap : placeholder(in: context).snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MusicNowPlayingEntry>) -> Void) {
        let entry = MusicNowPlayingEntry(date: Date(), snapshot: SharedWidgetStore.load())
        let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct MusicNowPlayingWidget: Widget {
    let kind: String = "MusicNowPlayingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MusicNowPlayingProvider()) { entry in
            MusicNowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("正在播放")
        .description("支持桌面与锁屏时钟下方查看当前曲目并无感切歌暂停。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct StaticAccessoryEntry: TimelineEntry {
    let date: Date
}

private struct StaticAccessoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> StaticAccessoryEntry {
        StaticAccessoryEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (StaticAccessoryEntry) -> Void) {
        completion(StaticAccessoryEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StaticAccessoryEntry>) -> Void) {
        completion(Timeline(entries: [StaticAccessoryEntry(date: Date())], policy: .never))
    }
}

struct MusicDrivingModeAccessoryWidget: Widget {
    let kind: String = "MusicDrivingModeAccessoryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StaticAccessoryProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 2) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("驾驶")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .widgetURL(WidgetDeepLink.url(for: .openDrivingMode))
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("一键驾驶模式")
        .description("在锁屏时钟下方一键进入欣然高对比驾驶界面。")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct MusicNowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: MusicNowPlayingEntry

    private var snap: SharedNowPlayingSnapshot { entry.snapshot }

    private var subtitleText: String {
        if !snap.hasTrack && !SharedWidgetStore.isAppGroupAvailable {
            return "需 App Group 签名同步状态"
        }
        return snap.artist
    }

    private var primaryText: Color {
        colorScheme == .dark ? .white : Color(red: 0.11, green: 0.13, blue: 0.22)
    }

    private var secondaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.68) : Color(red: 0.36, green: 0.39, blue: 0.50)
    }

    private var accentColor: Color {
        Color(red: 0.39, green: 0.40, blue: 0.95)
    }

    private var isAccessoryFamily: Bool {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            return true
        default:
            return false
        }
    }

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                mediumView
                    .widgetURL(WidgetDeepLink.url(for: .open))
            case .accessoryCircular:
                accessoryCircularView
            case .accessoryRectangular:
                accessoryRectangularView
                    .widgetURL(WidgetDeepLink.url(for: .open))
            case .accessoryInline:
                accessoryInlineView
                    .widgetURL(WidgetDeepLink.url(for: .open))
            default:
                smallView
                    .widgetURL(WidgetDeepLink.url(for: .open))
            }
        }
        .containerBackground(for: .widget) {
            if isAccessoryFamily {
                Color.clear
            } else {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(red: 0.10, green: 0.12, blue: 0.22), Color(red: 0.16, green: 0.13, blue: 0.28)]
                        : [Color(red: 0.94, green: 0.95, blue: 1.0), Color(red: 0.98, green: 0.93, blue: 0.97)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            Button(intent: WidgetTogglePlayPauseIntent()) {
                Gauge(value: snap.hasTrack ? snap.progress : 0.0, in: 0...1) {
                    Text("播放进度")
                } currentValueLabel: {
                    Image(systemName: snap.isPlaying ? "waveform" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .widgetAccentable()
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.plain)
        }
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: snap.isPlaying ? "waveform" : "music.note")
                    .font(.caption2.bold())
                    .widgetAccentable()
                Text(snap.title)
                    .font(.headline)
                    .lineLimit(1)
            }
            Text(subtitleText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Gauge(value: snap.hasTrack ? snap.progress : 0.0, in: 0...1) {
                EmptyView()
            }
            .gaugeStyle(.accessoryLinearCapacity)
            .widgetAccentable()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessoryInlineView: some View {
        Label {
            Text(snap.hasTrack ? "\(snap.title) · \(snap.artist)" : "欣然 · 未在播放")
        } icon: {
            Image(systemName: snap.isPlaying ? "waveform" : "music.note")
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WidgetArtworkBadge(
                    artworkFileName: snap.artworkFileName,
                    isPlaying: snap.isPlaying,
                    size: 40,
                    cornerRadius: 12,
                    iconSize: 16
                )

                Spacer()

                if snap.hasTrack {
                    Button(intent: WidgetTogglePlayPauseIntent()) {
                        Image(systemName: snap.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(accentColor, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(snap.title)
                    .font(.subheadline.bold())
                    .foregroundStyle(primaryText)
                    .lineLimit(2)
                Text(subtitleText)
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            if snap.hasTrack {
                ProgressView(value: snap.progress)
                    .tint(accentColor)
            }
        }
        .padding(2)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                WidgetArtworkBadge(
                    artworkFileName: snap.artworkFileName,
                    isPlaying: snap.isPlaying,
                    size: 54,
                    cornerRadius: 14,
                    iconSize: 22
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(snap.title)
                        .font(.headline.bold())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                    Text(subtitleText)
                        .font(.subheadline)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                    if snap.hasTrack {
                        Text(snap.qualityLabel)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                }

                Spacer(minLength: 0)
            }

            if snap.hasTrack {
                ProgressView(value: snap.progress)
                    .tint(accentColor)
            }

            HStack(spacing: 18) {
                Spacer()
                Button(intent: WidgetPreviousTrackIntent()) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                Button(intent: WidgetTogglePlayPauseIntent()) {
                    Image(systemName: snap.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                Button(intent: WidgetNextTrackIntent()) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                Spacer()
            }
        }
        .padding(2)
    }
}

// MARK: - Dynamic Island & Lock Screen Live Activity

struct MusicLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MusicPlaybackActivityAttributes.self) { context in
            let state = context.state
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    WidgetArtworkBadge(
                        artworkFileName: state.artworkFileName,
                        isPlaying: state.isPlaying,
                        size: 44,
                        cornerRadius: 12,
                        iconSize: 18
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(state.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Text(state.qualityLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 0.42, green: 0.40, blue: 0.96))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(red: 0.42, green: 0.40, blue: 0.96).opacity(0.14), in: Capsule())
                }

                if let lyric = state.currentLyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color(red: 0.42, green: 0.40, blue: 0.96))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ProgressView(value: state.progress)
                    .tint(Color(red: 0.42, green: 0.40, blue: 0.96))

                HStack(spacing: 24) {
                    Spacer()
                    Button(intent: LiveActivityPreviousTrackIntent()) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    Button(intent: LiveActivityTogglePlayPauseIntent()) {
                        Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    Button(intent: LiveActivityNextTrackIntent()) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(.systemBackground).opacity(0.86))
            .widgetURL(WidgetDeepLink.url(for: .open))
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    WidgetArtworkBadge(
                        artworkFileName: state.artworkFileName,
                        isPlaying: state.isPlaying,
                        size: 36,
                        cornerRadius: 9,
                        iconSize: 15
                    )
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(state.qualityLabel)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 0.56, green: 0.54, blue: 1.0))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(state.title)
                            .font(.subheadline.bold())
                            .lineLimit(1)
                        Text(state.artist)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if let lyric = state.currentLyricLine, !lyric.isEmpty {
                            Text(lyric)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color(red: 0.72, green: 0.72, blue: 1.0))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        ProgressView(value: state.progress)
                            .tint(Color(red: 0.56, green: 0.54, blue: 1.0))
                        HStack(spacing: 28) {
                            Button(intent: LiveActivityPreviousTrackIntent()) {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            Button(intent: LiveActivityTogglePlayPauseIntent()) {
                                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 18, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            Button(intent: LiveActivityNextTrackIntent()) {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(.white)
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: "music.note")
                    .foregroundStyle(Color(red: 0.56, green: 0.54, blue: 1.0))
            } compactTrailing: {
                Image(systemName: state.isPlaying ? "waveform" : "pause.fill")
                    .foregroundStyle(state.isPlaying ? Color(red: 0.56, green: 0.54, blue: 1.0) : .secondary)
            } minimal: {
                Image(systemName: state.isPlaying ? "waveform" : "music.note")
                    .foregroundStyle(Color(red: 0.56, green: 0.54, blue: 1.0))
            }
            .widgetURL(WidgetDeepLink.url(for: .open))
        }
    }
}
