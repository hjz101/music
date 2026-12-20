import MusicCore
import SwiftUI
import UIKit

/// Compact platform descriptor shared across Discover Home Feed header and switcher strip.
struct DiscoverPlatformChoice: Identifiable {
    let code: PlatformCode
    let title: String
    let shortTitle: String
    let shortMark: String
    let gradient: [Color]
    var id: String { code.code }

    static let all: [DiscoverPlatformChoice] = [
        DiscoverPlatformChoice(
            code: .kg,
            title: "酷狗音乐",
            shortTitle: "酷狗",
            shortMark: "K",
            gradient: [Color(red: 0.16, green: 0.56, blue: 0.98), Color(red: 0.12, green: 0.36, blue: 0.86)]
        ),
        DiscoverPlatformChoice(
            code: .tx,
            title: "QQ 音乐",
            shortTitle: "QQ",
            shortMark: "Q",
            gradient: [Color(red: 0.18, green: 0.80, blue: 0.52), Color(red: 0.10, green: 0.62, blue: 0.46)]
        ),
        DiscoverPlatformChoice(
            code: .wy,
            title: "网易云音乐",
            shortTitle: "网易云",
            shortMark: "云",
            gradient: [Color(red: 0.92, green: 0.24, blue: 0.28), Color(red: 0.74, green: 0.14, blue: 0.24)]
        ),
        DiscoverPlatformChoice(
            code: .kw,
            title: "酷我音乐",
            shortTitle: "酷我",
            shortMark: "音",
            gradient: [Color(red: 0.98, green: 0.64, blue: 0.16), Color(red: 0.90, green: 0.42, blue: 0.14)]
        ),
        DiscoverPlatformChoice(
            code: .mg,
            title: "咪咕音乐",
            shortTitle: "咪咕",
            shortMark: "M",
            gradient: [Color(red: 0.88, green: 0.22, blue: 0.56), Color(red: 0.62, green: 0.16, blue: 0.54)]
        ),
        DiscoverPlatformChoice(
            code: .qs,
            title: "汽水音乐",
            shortTitle: "汽水",
            shortMark: "汽",
            gradient: [Color(red: 0.18, green: 0.84, blue: 0.76), Color(red: 0.24, green: 0.56, blue: 0.94)]
        )
    ]
}

// MARK: - 1. Horizontal 6-Platform Quick Switcher Strip

struct DiscoverPlatformQuickStrip: View {
    let choices: [DiscoverPlatformChoice]
    let selectedCode: String
    let onSelect: (PlatformCode) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(choices) { choice in
                    let isSelected = choice.code.code == selectedCode
                    Button {
                        guard !isSelected else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        onSelect(choice.code)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: choice.gradient,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 8, height: 8)
                            Text(choice.shortTitle)
                                .font(.caption.weight(isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? choice.gradient[0].opacity(0.16) : AppTheme.surfacePill,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                isSelected ? choice.gradient[0].opacity(0.55) : AppTheme.borderHairline,
                                lineWidth: isSelected ? 1.1 : 0.7
                            )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
    }
}

// MARK: - 2. Daily 30 & Roam Radio Dual Recommendation Row

struct DiscoverDailyRoamRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let dailyTracks: [Track]
    let platformShortTitle: String
    let hasPersonalLibrary: Bool
    let onOpenDaily30: () -> Void
    let onPlayDaily30: () -> Void
    let onStartRoam: () -> Void

    private var todayBadgeText: String {
        let comps = Calendar.current.dateComponents([.month, .day], from: Date())
        return "\(comps.month ?? 1)月\(comps.day ?? 1)日"
    }

    var body: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        LazyVGrid(columns: columns, spacing: 12) {
            daily30Card
            roamRadioCard
        }
    }

    private var daily30Card: some View {
        let isDark = colorScheme == .dark
        let accent = AppTheme.accentPrimary
        let previewArtworks = Array(dailyTracks.prefix(3))

        return Button(action: onOpenDaily30) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(todayBadgeText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                        Text("每日 30 首")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onPlayDaily30()
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(AppTheme.primaryGradient, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(dailyTracks.isEmpty)
                    .opacity(dailyTracks.isEmpty ? 0.45 : 1)
                    .accessibilityLabel("播放每日 30 首")
                }

                HStack(spacing: 8) {
                    HStack(spacing: -8) {
                        if previewArtworks.isEmpty {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AppTheme.surfaceSubtle)
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Image(systemName: "music.note")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textTertiary)
                                )
                        } else {
                            ForEach(Array(previewArtworks.enumerated()), id: \.offset) { idx, track in
                                ArtworkView(
                                    url: track.artworkURL,
                                    seed: "\(track.title)-\(track.artist)",
                                    cornerRadius: 7,
                                    iconSize: 11
                                )
                                .frame(width: 28, height: 28)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isDark ? Color.black.opacity(0.45) : Color.white.opacity(0.85), lineWidth: 1.2)
                                )
                                .zIndex(Double(3 - idx))
                            }
                        }
                    }

                    Text(dailyTracks.isEmpty ? "\(platformShortTitle)精选" : "\(dailyTracks.count) 首精选")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
            .glassCard(cornerRadius: 20, tint: accent)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var roamRadioCard: some View {
        let tint = AppTheme.accentMint
        let subtitle = hasPersonalLibrary ? "常听 + 尘封混播" : "\(platformShortTitle)热歌随心听"

        return Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onStartRoam()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("无线电台")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                        Text("私人漫游")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "radio.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(
                            LinearGradient(
                                colors: [AppTheme.accentMint, AppTheme.accentSecondary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Circle()
                        )
                }

                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 28)
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
            .glassCard(cornerRadius: 20, tint: tint)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }
}

// MARK: - 3. Trending Hot Search Chips (大家都在搜)

struct DiscoverHotSearchSection: View {
    let terms: [String]
    let onSelectTerm: (String) -> Void

    private let rows = [
        GridItem(.fixed(34), spacing: 8),
        GridItem(.fixed(34), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("大家都在搜")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                Image(systemName: "flame.fill")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.accentRose)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: rows, alignment: .center, spacing: 8) {
                    ForEach(Array(terms.enumerated()), id: \.offset) { idx, term in
                        let isTopThree = idx < 3
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSelectTerm(term)
                        } label: {
                            HStack(spacing: 5) {
                                if isTopThree {
                                    Text("\(idx + 1)")
                                        .font(.caption2.weight(.black).monospacedDigit())
                                        .foregroundStyle(idx == 0 ? AppTheme.accentRose : AppTheme.accentPrimary)
                                } else {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                                Text(term)
                                    .font(.caption.weight(isTopThree ? .semibold : .medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isTopThree ? AppTheme.accentRose.opacity(0.08) : AppTheme.surfacePill,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isTopThree ? AppTheme.accentRose.opacity(0.28) : AppTheme.borderHairline,
                                    lineWidth: 0.8
                                )
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
