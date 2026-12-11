import MusicCore
import SwiftUI
import UIKit

struct ListeningRecapPosterView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let initialPeriod: ListeningStatsPeriod

    @State private var selectedPeriod: ListeningStatsPeriod
    @State private var useDarkTheme: Bool?
    @State private var cachedStats: ListeningStats?
    @State private var renderedPoster: UIImage?

    init(initialPeriod: ListeningStatsPeriod) {
        self.initialPeriod = initialPeriod
        _selectedPeriod = State(initialValue: initialPeriod)
    }

    private var effectiveDarkTheme: Bool {
        useDarkTheme ?? (colorScheme == .dark)
    }

    private var renderTriggerKey: String {
        "\(selectedPeriod.rawValue)|\(effectiveDarkTheme)|\(env.libraryStore.historyRevision)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        Picker("回顾周期", selection: $selectedPeriod) {
                            ForEach(ListeningStatsPeriod.allCases) { period in
                                Text(period.displayName).tag(period)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker(
                            "海报风格",
                            selection: Binding(
                                get: { effectiveDarkTheme },
                                set: { useDarkTheme = $0 }
                            )
                        ) {
                            Text("雾白玻璃").tag(false)
                            Text("暗夜极光").tag(true)
                        }
                        .pickerStyle(.segmented)

                        if let stats = cachedStats, stats.totalPlays > 0 {
                            if let renderedPoster {
                                Image(uiImage: renderedPoster)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                    .shadow(color: Color.black.opacity(0.16), radius: 18, y: 8)
                            } else {
                                ListeningRecapPosterCanvas(
                                    stats: stats,
                                    period: selectedPeriod,
                                    isDark: effectiveDarkTheme
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            }

                            if let renderedPoster {
                                ShareLink(
                                    item: Image(uiImage: renderedPoster),
                                    preview: SharePreview(
                                        "我的 \(selectedPeriod.displayName) 听歌回顾",
                                        image: Image(uiImage: renderedPoster)
                                    )
                                ) {
                                    Label("分享 / 保存 3x 高清听歌海报", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentInkForeground)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .background(AppTheme.accentInk, in: Capsule())
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                            }
                        } else if cachedStats != nil {
                            ContentUnavailableView(
                                "\(selectedPeriod.displayName)暂无播放数据",
                                systemImage: "sparkles",
                                description: Text("切换周期或先听几首歌即可生成回顾海报")
                            )
                            .padding(.top, 40)
                        } else {
                            ProgressView().tint(AppTheme.accentInk)
                                .padding(.top, 48)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }
            .navigationTitle("听歌回顾海报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: renderTriggerKey) {
                rerenderPoster()
            }
        }
    }

    @MainActor
    private func rerenderPoster() {
        let current = env.libraryStore.computeListeningStats(period: selectedPeriod)
        cachedStats = current
        guard current.totalPlays > 0 else {
            renderedPoster = nil
            return
        }
        let canvas = ListeningRecapPosterCanvas(
            stats: current,
            period: selectedPeriod,
            isDark: effectiveDarkTheme
        )
        .frame(width: 380)

        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 3.0
        renderedPoster = renderer.uiImage
    }
}

private struct ListeningRecapPosterCanvas: View {
    let stats: ListeningStats
    let period: ListeningStatsPeriod
    let isDark: Bool

    var body: some View {
        let bgColors: [Color] = isDark
            ? [
                Color(red: 0.08, green: 0.10, blue: 0.20),
                Color(red: 0.14, green: 0.12, blue: 0.28),
                Color(red: 0.09, green: 0.18, blue: 0.24)
            ]
            : [
                Color(red: 0.94, green: 0.95, blue: 1.0),
                Color(red: 0.98, green: 0.94, blue: 0.98),
                Color(red: 0.92, green: 0.98, blue: 0.97)
            ]
        let primaryText: Color = isDark ? .white : Color(red: 0.10, green: 0.12, blue: 0.20)
        let secondaryText: Color = isDark ? Color.white.opacity(0.72) : Color(red: 0.36, green: 0.40, blue: 0.50)
        let cardFill: Color = isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.72)
        let cardBorder: Color = isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.9)
        let accent = Color(red: 0.42, green: 0.44, blue: 0.96)
        let mint = Color(red: 0.20, green: 0.78, blue: 0.68)

        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LISTENING RECAP")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.6)
                        .foregroundStyle(accent)
                    Text("\(period.displayName)听歌回顾")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(primaryText)
                }
                Spacer()
                Text(stats.recapPersonaTag)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        LinearGradient(colors: [accent, mint], startPoint: .leading, endPoint: .trailing),
                        in: Capsule()
                    )
            }

            HStack(spacing: 10) {
                metricBox(title: "播放次数", value: "\(stats.totalPlays)", unit: "次", primary: primaryText, secondary: secondaryText, fill: cardFill, border: cardBorder)
                metricBox(title: "收听时长", value: formatDurationValue(stats.totalListenSeconds), unit: formatDurationUnit(stats.totalListenSeconds), primary: primaryText, secondary: secondaryText, fill: cardFill, border: cardBorder)
                metricBox(title: "曲目数", value: "\(stats.uniqueTrackCount)", unit: "首", primary: primaryText, secondary: secondaryText, fill: cardFill, border: cardBorder)
            }

            if !stats.topArtists.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("TOP 歌手")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(secondaryText)
                    let maxArtistPlays = max(1, stats.topArtists.first?.playCount ?? 1)
                    ForEach(Array(stats.topArtists.prefix(3).enumerated()), id: \.element.id) { idx, artist in
                        HStack(spacing: 8) {
                            Text("0\(idx + 1)")
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundStyle(idx == 0 ? accent : secondaryText)
                                .frame(width: 20, alignment: .leading)
                            Text(artist.artist)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                            Spacer()
                            Capsule()
                                .fill(accent.opacity(idx == 0 ? 0.9 : 0.45))
                                .frame(width: max(18, 72 * CGFloat(artist.playCount) / CGFloat(maxArtistPlays)), height: 6)
                            Text("\(artist.playCount)次")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(secondaryText)
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
                .padding(14)
                .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))
            }

            if !stats.topTracks.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("最常循环单曲")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(secondaryText)
                    ForEach(Array(stats.topTracks.prefix(5).enumerated()), id: \.element.id) { idx, item in
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundStyle(idx == 0 ? accent : secondaryText)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                Text(item.track.artist)
                                    .font(.caption2)
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("\(item.playCount)次")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(accent)
                        }
                    }
                }
                .padding(14)
                .background(cardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardBorder, lineWidth: 0.8))
            }

            HStack {
                Text(Date().formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
                Spacer()
                Text("MusicApp · Airy Frosted Glass")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(secondaryText.opacity(0.8))
            }
            .padding(.top, 2)
        }
        .padding(22)
        .background(
            LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing)
        )
    }

    private func metricBox(
        title: String,
        value: String,
        unit: String,
        primary: Color,
        secondary: Color,
        fill: Color,
        border: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(border, lineWidth: 0.8))
    }

    private func formatDurationValue(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 { return String(format: "%.1f", seconds / 3600) }
        if seconds >= 60 { return "\(Int((seconds / 60).rounded()))" }
        return "\(max(0, Int(seconds.rounded())))"
    }

    private func formatDurationUnit(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 { return "小时" }
        if seconds >= 60 { return "分钟" }
        return "秒"
    }
}
