import MusicCore
import SwiftUI
import UIKit

/// Data model backing the embedded horizontal 3D Vinyl Shelf inside Tab 4 ("我的").
struct MeVinylShelfEntry: Identifiable {
    enum Destination: Hashable {
        case roamRadio
        case favorites
        case downloads
        case local
        case history
        case playlist(String)
    }

    let id: String
    let title: String
    let subtitle: String
    let trackCount: Int
    let artworkURL: URL?
    let seed: String
    let icon: String
    let accentColor: Color
    let tracks: [Track]
    let destination: Destination
}

/// Embedded horizontal 3D tilted Vinyl Shelf centerpiece (fused from Option C).
struct EmbeddedVinylShelfSection: View {
    let entries: [MeVinylShelfEntry]
    let onPlay: (MeVinylShelfEntry) -> Void
    let onOpen: (MeVinylShelfEntry) -> Void

    @State private var activeIndex: Int = 0
    @State private var dragOffsetX: CGFloat = 0

    var body: some View {
        let safeIndex = min(max(activeIndex, 0), max(entries.count - 1, 0))

        VStack(spacing: 12) {
            if !entries.isEmpty {
                ZStack {
                    // Flank cards (-1 and +1) for layered 3D shelf depth
                    if entries.indices.contains(safeIndex - 1) {
                        flankSleeve(entries[safeIndex - 1], side: -1)
                            .offset(x: -102 + dragOffsetX * 0.25)
                            .onTapGesture {
                                selectIndex(safeIndex - 1)
                            }
                    }

                    if entries.indices.contains(safeIndex + 1) {
                        flankSleeve(entries[safeIndex + 1], side: 1)
                            .offset(x: 102 + dragOffsetX * 0.25)
                            .onTapGesture {
                                selectIndex(safeIndex + 1)
                            }
                    }

                    // Active front card with glossy peeking vinyl record on the right
                    let current = entries[safeIndex]
                    activeVinylCard(current)
                        .offset(x: dragOffsetX * 0.45)
                        .onTapGesture {
                            onOpen(current)
                        }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 162)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            dragOffsetX = max(-90, min(90, value.translation.width))
                        }
                        .onEnded { value in
                            let dx = value.predictedEndTranslation.width
                            var next = safeIndex
                            if dx < -55, safeIndex + 1 < entries.count {
                                next = safeIndex + 1
                            } else if dx > 55, safeIndex - 1 >= 0 {
                                next = safeIndex - 1
                            }
                            if next != safeIndex {
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                                activeIndex = next
                                dragOffsetX = 0
                            }
                        }
                )

                let active = entries[safeIndex]
                VStack(spacing: 8) {
                    Text("\(active.title) · \(active.trackCount) 首")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 10) {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onPlay(active)
                        } label: {
                            Label(active.tracks.isEmpty ? "打开列表" : "播放全部", systemImage: active.tracks.isEmpty ? "list.bullet" : "play.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .background(AppTheme.surfacePill, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.9))
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func selectIndex(_ index: Int) {
        guard entries.indices.contains(index) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            activeIndex = index
            dragOffsetX = 0
        }
    }

    private func activeVinylCard(_ entry: MeVinylShelfEntry) -> some View {
        ZStack {
            // Glossy black vinyl disc peeking out to the right
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.16, green: 0.16, blue: 0.20),
                                Color(red: 0.04, green: 0.04, blue: 0.06),
                                Color(red: 0.12, green: 0.12, blue: 0.15),
                                Color(red: 0.03, green: 0.03, blue: 0.05)
                            ],
                            center: .center,
                            startRadius: 14,
                            endRadius: 64
                        )
                    )
                Circle()
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 0.6)
                    .frame(width: 96, height: 96)
                Circle()
                    .stroke(Color.white.opacity(0.05), lineWidth: 0.6)
                    .frame(width: 74, height: 74)
                Circle()
                    .fill(entry.accentColor.opacity(0.85))
                    .frame(width: 34, height: 34)
                Circle()
                    .fill(Color.black.opacity(0.88))
                    .frame(width: 9, height: 9)
            }
            .frame(width: 128, height: 128)
            .offset(x: 42)
            .shadow(color: Color.black.opacity(0.32), radius: 12, y: 6)

            // Front frosted album sleeve
            ArtworkView(
                url: entry.artworkURL,
                seed: entry.seed,
                cornerRadius: 18,
                icon: entry.icon,
                iconSize: 38,
                ambientShadow: true
            )
            .frame(width: 142, height: 142)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.0)
            )
            .offset(x: -14)
        }
    }

    private func flankSleeve(_ entry: MeVinylShelfEntry, side: Double) -> some View {
        ArtworkView(
            url: entry.artworkURL,
            seed: entry.seed,
            cornerRadius: 14,
            icon: entry.icon,
            iconSize: 24
        )
        .frame(width: 108, height: 108)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.28))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
        )
        .rotation3DEffect(.degrees(side * -18), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .opacity(0.72)
    }
}

/// Asymmetric Hero Bento block (fused from Option B): tall Favorites card on left,
/// stacked Local & Folders + Offline Cache cards on right.
struct AsymmetricLibraryBentoSection: View {
    @Environment(AppEnvironment.self) private var env
    let downloadedTracks: [Track]
    let localTrackCount: Int
    let folderCount: Int

    var body: some View {
        let favorites = env.libraryStore.favorites
        let coverURLs = favorites.prefix(3).compactMap(\.artworkURL)

        HStack(spacing: 12) {
            // Left tall Favorites hero card
            NavigationLink {
                CollectionTracksView(title: "我喜欢", kind: .favorites)
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.accentRose)
                            Text("我喜欢")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                        }

                        Spacer(minLength: 4)

                        // Layered cover collage centerpiece
                        ZStack {
                            if coverURLs.isEmpty {
                                ArtworkView(
                                    url: nil,
                                    seed: "favorites-hero",
                                    cornerRadius: 14,
                                    icon: "heart.fill",
                                    iconSize: 26
                                )
                                .frame(width: 78, height: 78)
                            } else {
                                ForEach(Array(coverURLs.prefix(3).enumerated().reversed()), id: \.offset) { idx, url in
                                    let angle: Double = idx == 0 ? 0 : (idx == 1 ? -10 : 10)
                                    let dx: CGFloat = idx == 0 ? 0 : (idx == 1 ? -18 : 18)
                                    let dy: CGFloat = idx == 0 ? 0 : 4
                                    let alpha: Double = idx == 0 ? 1.0 : 0.72
                                    ArtworkView(
                                        url: url,
                                        seed: "fav-\(idx)",
                                        cornerRadius: 12,
                                        icon: "music.note",
                                        iconSize: 20
                                    )
                                    .frame(width: 68, height: 68)
                                    .rotationEffect(.degrees(angle))
                                    .offset(x: dx, y: dy)
                                    .opacity(alpha)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 82)

                        Text("\(favorites.count) 首红心")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 164, maxHeight: 164, alignment: .topLeading)
                    .glassCard(cornerRadius: 22, tint: AppTheme.accentRose)

                    // Direct quick-play button
                    Button {
                        guard !favorites.isEmpty else { return }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        env.playerService.play(tracks: favorites, startIndex: 0)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(width: 34, height: 34)
                            .background(AppTheme.accentInk, in: Circle())
                            .shadow(color: AppTheme.accentRose.opacity(0.32), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .disabled(favorites.isEmpty)
                    .opacity(favorites.isEmpty ? 0.45 : 1.0)
                    .accessibilityLabel("播放我喜欢")
                }
            }
            .buttonStyle(TactileScaleButtonStyle())

            // Right stacked pair: Local & Folders + Offline Cache
            VStack(spacing: 12) {
                NavigationLink {
                    LocalLibraryView()
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("本地与目录")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(localTrackCount) 首 · \(folderCount) 目录")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "folder")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AppTheme.accentLavender)
                            .frame(width: 34, height: 34)
                            .background(AppTheme.accentLavender.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
                    .glassCard(cornerRadius: 20, tint: AppTheme.accentLavender)
                }
                .buttonStyle(TactileScaleButtonStyle())

                NavigationLink {
                    CollectionTracksView(title: "离线歌曲", kind: .downloads)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("离线缓存")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text("\(downloadedTracks.count) 首已下载")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AppTheme.accentMint)
                            .frame(width: 34, height: 34)
                            .background(AppTheme.accentMint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76)
                    .glassCard(cornerRadius: 20, tint: AppTheme.accentMint)
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// "Jump Back In >" recent listening carousel with mini play badges (from Option B).
struct JumpBackInSection: View {
    @Environment(AppEnvironment.self) private var env
    let fallbackTracks: [Track]

    private var items: [Track] {
        let history = env.libraryStore.playHistory
        return Array((history.isEmpty ? fallbackTracks : history).prefix(10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                CollectionTracksView(title: "最近播放", kind: .history)
            } label: {
                HStack(spacing: 4) {
                    Text("继续听")
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textTertiary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            if items.isEmpty {
                Text("播放任意歌曲后，这里会展示最近常听快捷入口")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, track in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                env.playerService.play(tracks: items, startIndex: idx)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .bottomTrailing) {
                                        ArtworkView(
                                            url: track.artworkURL,
                                            seed: "\(track.title)-\(track.artist)",
                                            cornerRadius: 14,
                                            iconSize: 22
                                        )
                                        .frame(width: 86, height: 86)

                                        Image(systemName: "play.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 24, height: 24)
                                            .background(Color.black.opacity(0.55), in: Circle())
                                            .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7))
                                            .padding(6)
                                    }

                                    Text(track.title)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                }
                                .frame(width: 86, alignment: .leading)
                            }
                            .buttonStyle(TactileScaleButtonStyle())
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

/// 2-column User Playlists grid with 2x2 artwork mosaics and quick "+ New / Import" pills (from Option B).
struct MyPlaylistsGridSection: View {
    @Environment(AppEnvironment.self) private var env
    let onCreatePlaylist: () -> Void
    let onImportLink: () -> Void
    let onImportM3U: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("自建歌单")
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button(action: onCreatePlaylist) {
                    Label("新建", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)

                Menu {
                    Button(action: onImportLink) {
                        Label("从链接导入歌单", systemImage: "link.badge.plus")
                    }
                    Button(action: onImportM3U) {
                        Label("导入本地 M3U / M3U8", systemImage: "doc.text")
                    }
                } label: {
                    Label("导入", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
            }

            if env.libraryStore.playlists.isEmpty {
                VStack(spacing: 10) {
                    Button(action: onCreatePlaylist) {
                        HStack(spacing: 8) {
                            Image(systemName: "plus")
                            Text("创建第一张歌单")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button(action: onImportLink) {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down")
                            Text("导入外部歌单")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                        let tracks = playlist.decodedTracks()
                        let customCover = env.playlistCoverStore.coverURL(for: playlist.playlistId)
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.playlistId)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                playlistCoverMosaic(
                                    customCover: customCover,
                                    tracks: tracks,
                                    seed: playlist.name
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(tracks.count) 首歌曲")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .padding(10)
                            .glassCard(cornerRadius: 20)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func playlistCoverMosaic(customCover: URL?, tracks: [Track], seed: String) -> some View {
        if let customCover {
            ArtworkView(url: customCover, seed: seed, cornerRadius: 12, icon: "music.note.list", iconSize: 24)
                .aspectRatio(1, contentMode: .fit)
        } else {
            let uniqueCovers: [URL] = {
                var urls: [URL] = []
                for t in tracks {
                    if let u = t.artworkURL, !urls.contains(u) {
                        urls.append(u)
                        if urls.count == 4 { break }
                    }
                }
                return urls
            }()
            if uniqueCovers.count >= 4 {
                let gridCols = [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)]
                LazyVGrid(columns: gridCols, spacing: 4) {
                    ForEach(0..<4, id: \.self) { i in
                        ArtworkView(
                            url: uniqueCovers[i],
                            seed: "\(seed)-\(i)",
                            cornerRadius: 7,
                            icon: "music.note",
                            iconSize: 12
                        )
                        .aspectRatio(1, contentMode: .fit)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ArtworkView(
                    url: uniqueCovers.first,
                    seed: seed,
                    cornerRadius: 12,
                    icon: "music.note.list",
                    iconSize: 26
                )
                .aspectRatio(1, contentMode: .fit)
            }
        }
    }
}

/// Compact luminous 365-Day Listening Heatmap glass card (from Option A) linking to full ListeningStatsView.
struct CompactListeningHeatmapCard: View {
    @Environment(AppEnvironment.self) private var env
    @State private var summary: ListeningHeatmapSummary?

    var body: some View {
        NavigationLink {
            ListeningStatsView()
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("365 天听歌热力图")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    if let summary {
                        Text("活跃 \(summary.activeDays) 天 · 连听 \(summary.currentStreakDays) 天")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.textSecondary)
                    } else {
                        Text("听歌报告")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                if let summary {
                    heatmapMatrix(summary)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.surfaceSubtle)
                        .frame(height: 76)
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20, tint: AppTheme.accentLavender)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .task(id: env.libraryStore.historyRevision) {
            summary = env.libraryStore.compute365DayHeatmap()
        }
    }

    private func heatmapMatrix(_ summary: ListeningHeatmapSummary) -> some View {
        let recentCells = Array(summary.cells.suffix(154)) // 22 weeks x 7 days
        let weekCount = max(1, (recentCells.count + 6) / 7)

        return HStack(spacing: 3) {
            ForEach(0..<weekCount, id: \.self) { week in
                VStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { day in
                        let idx = week * 7 + day
                        let level = idx < recentCells.count ? recentCells[idx].level : 0
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(cellColor(for: level))
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
    }

    private func cellColor(for level: Int) -> Color {
        switch level {
        case 0: return AppTheme.surfaceSubtle
        case 1: return AppTheme.accentLavender.opacity(0.45)
        case 2: return AppTheme.accentPrimary.opacity(0.68)
        case 3: return AppTheme.accentRose.opacity(0.84)
        default: return AppTheme.accentMint.opacity(0.95)
        }
    }
}
