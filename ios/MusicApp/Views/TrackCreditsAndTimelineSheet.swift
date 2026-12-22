import MusicCore
import SwiftUI
import UIKit

struct TrackCreditsAndTimelineSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    var rawLyric: String? = nil
    var catalogTracks: [Track] = []
    var onSelectPerson: ((String) -> Void)? = nil

    @State private var activeTab: TabKind = .credits
    @State private var resolvedRawLyric: String?
    @State private var copiedNotice: String?

    enum TabKind: String, CaseIterable, Identifiable {
        case credits = "歌曲制作信息"
        case timeline = "歌手作品时间轴"
        var id: String { rawValue }
    }

    private var primaryArtist: String {
        EntityDetailAggregator.primaryArtistName(from: track.artist)
    }

    private var creditsSummary: TrackCreditsSummary {
        TrackCreditsAndTimelineService.parseCredits(
            fromRawLyric: rawLyric ?? resolvedRawLyric,
            track: track
        )
    }

    private var discographyTimeline: ArtistDiscographyTimeline {
        let combinedPool = [track] + catalogTracks + env.allCuratableTracks
        return TrackCreditsAndTimelineService.buildDiscographyTimeline(
            artistName: primaryArtist,
            tracks: combinedPool
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 0) {
                    trackHeaderCard
                        .padding(.horizontal, 16)
                        .padding(.top, 10)

                    Picker("页面", selection: $activeTab) {
                        ForEach(TabKind.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if let copiedNotice {
                        Text(copiedNotice)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.accentMint)
                            .padding(.bottom, 6)
                    }

                    if activeTab == .credits {
                        creditsContentView
                    } else {
                        timelineContentView
                    }
                }
            }
            .navigationTitle("制作人员与发行时间轴")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: "\(track.sourceId)::\(track.id)") {
                loadCachedOrOverrideLyric()
            }
        }
    }

    // MARK: - Header

    private var trackHeaderCard: some View {
        HStack(spacing: 12) {
            ArtworkView(
                url: track.artworkURL,
                seed: "\(track.sourceId)-\(track.id)",
                cornerRadius: 12
            )
            .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let album = track.album, EntityDetailAggregator.isMeaningfulName(album) {
                        Text(album)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                    }
                    if let dateText = creditsSummary.releaseDateText {
                        GlassBadge(text: dateText, tint: AppTheme.accentPrimary)
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Credits Tab

    private var creditsContentView: some View {
        let summary = creditsSummary
        return ScrollView {
            VStack(spacing: 12) {
                if summary.isEmpty {
                    ContentUnavailableView(
                        "未解析到制作人员名单",
                        systemImage: "person.text.rectangle",
                        description: Text("当前歌曲歌词或元数据中不包含作词、作曲、编曲、制作人或混音署名。")
                    )
                    .padding(.top, 24)
                } else {
                    ForEach(summary.entries) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(entry.roleLabel, systemImage: entry.role.systemImage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)

                            FlowCreditChips(names: entry.names) { person in
                                if let onSelectPerson {
                                    onSelectPerson(person)
                                } else {
                                    UIPasteboard.general.string = person
                                    copiedNotice = "已复制「\(person)」"
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .glassCard(cornerRadius: 16)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    // MARK: - Discography Timeline Tab

    private var timelineContentView: some View {
        let timeline = discographyTimeline
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timeline.artistName)
                            .font(.title3.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("共 \(timeline.totalAlbums) 张专辑/合集 · \(timeline.totalTracks) 首曲目")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    if let range = timeline.yearRangeText {
                        GlassBadge(text: range, tint: AppTheme.accentLavender)
                    }
                }
                .padding(14)
                .glassCard(cornerRadius: 16)

                if timeline.sections.isEmpty {
                    ContentUnavailableView(
                        "暂无时间轴记录",
                        systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                        description: Text("曲库中尚未收录该歌手的其他曲目。")
                    )
                    .padding(.top, 20)
                } else {
                    ForEach(timeline.sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(section.year != nil ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                    .frame(width: 10, height: 10)
                                Text(section.displayTitle)
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("· \(section.albums.count) 专辑 / \(section.trackCount) 首")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            ForEach(section.albums) { album in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 10) {
                                        ArtworkView(
                                            url: album.artworkURL,
                                            seed: album.id,
                                            cornerRadius: 10
                                        )
                                        .frame(width: 46, height: 46)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(album.albumTitle)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(album.releaseDateText ?? "\(album.tracks.count) 首")
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textTertiary)
                                        }
                                        Spacer()
                                        Button {
                                            env.playerService.play(tracks: album.tracks, startIndex: 0)
                                        } label: {
                                            Image(systemName: "play.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(AppTheme.accentPrimary)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    ForEach(Array(album.tracks.enumerated()), id: \.offset) { idx, item in
                                        Button {
                                            env.playerService.play(tracks: album.tracks, startIndex: idx)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text("\(idx + 1)")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(AppTheme.textTertiary)
                                                    .frame(width: 20, alignment: .trailing)
                                                Text(item.title)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(1)
                                                Spacer()
                                                if let dur = item.duration, dur > 0 {
                                                    Text(formatDuration(dur))
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(AppTheme.textTertiary)
                                                }
                                            }
                                            .padding(.vertical, 3)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(12)
                                .glassCard(cornerRadius: 16)
                                .padding(.leading, 14)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    // MARK: - Helpers

    private func loadCachedOrOverrideLyric() {
        guard rawLyric == nil else { return }
        if let doc = env.lyricOverrideStore.loadLyric(for: track) {
            resolvedRawLyric = OfflineBundleExporter.serializeLRC(from: doc, track: track)
        } else if let cached = env.lyricCacheStore.loadPayload(for: track) {
            resolvedRawLyric = cached.rawLyric
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct FlowCreditChips: View {
    let names: [String]
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    Button {
                        onTap(name)
                    } label: {
                        Text(name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfacePill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
