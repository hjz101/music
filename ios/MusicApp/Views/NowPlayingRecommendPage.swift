import MusicCore
import SwiftUI
import UIKit

/// Page 0 ("推荐") of the QQ-Music-style 3-page NowPlaying experience:
/// track audio/source card, personal rating & tags, same-album tracks, and artist hot tracks.
struct NowPlayingRecommendPage: View {
    @Environment(AppEnvironment.self) private var env

    let track: Track?
    let player: AudioPlayerService
    let isActivePage: Bool
    let accentPrimary: Color
    let onSelectEntity: (MusicEntityQuery) -> Void
    let onOpenInspector: () -> Void
    var onOpenComments: (() -> Void)? = nil
    var onOpenMV: (() -> Void)? = nil

    @State private var artistTracks: [Track] = []
    @State private var albumTracks: [Track] = []
    @State private var loadedTrackKey: String?
    @State private var isLoadingRelated = false
    @State private var customTagDraft = ""
    @State private var isAddingTag = false

    private static let presetTags = ["单曲循环", "深夜", "治愈", "车载", "运动", "宝藏"]

    private var currentTrackKey: String {
        guard let track else { return "" }
        return "\(track.sourceId)::\(track.id)"
    }

    private var primaryArtist: String {
        guard let track else { return "" }
        return EntityDetailAggregator.primaryArtistName(from: track.artist)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            if let track {
                VStack(alignment: .leading, spacing: 16) {
                    trackOverviewCard(track)
                    curationCard(track)

                    if !albumTracks.isEmpty, let album = track.album, EntityDetailAggregator.isMeaningfulName(album) {
                        relatedTracksCard(
                            title: "同专辑 · 《\(album)》",
                            icon: "opticaldisc.fill",
                            tracks: albumTracks,
                            onMore: {
                                onSelectEntity(
                                    MusicEntityQuery(
                                        kind: .album,
                                        name: album,
                                        secondaryArtist: primaryArtist,
                                        artworkURL: track.artworkURL
                                    )
                                )
                            }
                        )
                    }

                    if !artistTracks.isEmpty, EntityDetailAggregator.isMeaningfulName(primaryArtist) {
                        relatedTracksCard(
                            title: "同歌手热歌 · \(primaryArtist)",
                            icon: "person.wave.2.fill",
                            tracks: artistTracks,
                            onMore: {
                                onSelectEntity(
                                    MusicEntityQuery(
                                        kind: .artist,
                                        name: primaryArtist,
                                        artworkURL: track.artworkURL
                                    )
                                )
                            }
                        )
                    } else if isLoadingRelated {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(accentPrimary)
                            Text("正在加载同歌手与专辑推荐...")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .glassCard(cornerRadius: 20)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 12)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 36))
                        .foregroundStyle(AppTheme.primaryGradient)
                    Text("播放任意歌曲后，这里展示相关推荐与曲目百科")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(28)
                .frame(maxWidth: .infinity)
                .glassCard(cornerRadius: 22)
                .padding(.horizontal, 20)
                .padding(.top, 36)
            }
        }
        .task(id: "\(currentTrackKey)|\(isActivePage)") {
            guard isActivePage, let track else { return }
            guard loadedTrackKey != currentTrackKey else { return }
            await loadRelatedTracks(for: track)
        }
    }

    // MARK: - 1. Track Overview & Audio Spec Card

    private func trackOverviewCard(_ track: Track) -> some View {
        let qualityText = audioSpecSummary(track)
        let isFav = env.libraryStore.isFavorite(track)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ArtworkView(
                    url: track.artworkURL,
                    seed: "\(track.title)-\(track.artist)",
                    cornerRadius: 14,
                    iconSize: 22
                )
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                    Text(qualityText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    env.toggleFavorite(track)
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isFav ? AppTheme.accentRose : AppTheme.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if EntityDetailAggregator.isMeaningfulName(primaryArtist) {
                        quickMetaPill(icon: "person.fill", title: "歌手：\(primaryArtist)") {
                            onSelectEntity(
                                MusicEntityQuery(
                                    kind: .artist,
                                    name: primaryArtist,
                                    artworkURL: track.artworkURL
                                )
                            )
                        }
                    }

                    if let album = track.album, EntityDetailAggregator.isMeaningfulName(album) {
                        quickMetaPill(icon: "opticaldisc", title: "专辑：\(album)") {
                            onSelectEntity(
                                MusicEntityQuery(
                                    kind: .album,
                                    name: album,
                                    secondaryArtist: primaryArtist,
                                    artworkURL: track.artworkURL
                                )
                            )
                        }
                    }

                    if let onOpenComments {
                        quickMetaPill(icon: "text.bubble.fill", title: "精彩热评") {
                            onOpenComments()
                        }
                    }

                    if let onOpenMV {
                        quickMetaPill(icon: "play.rectangle.fill", title: "官方 MV") {
                            onOpenMV()
                        }
                    }

                    quickMetaPill(icon: "waveform.path.ecg", title: "音频详情与换源") {
                        onOpenInspector()
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func quickMetaPill(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentPrimary)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.surfaceSubtle, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Personal Rating & Tag Curation Card

    private func curationCard(_ track: Track) -> some View {
        let _ = env.curationStore.revision
        let rating = env.curationStore.rating(for: track)
        let appliedTags = env.curationStore.tags(for: track)
        let candidateTags = mergedTagCandidates(applied: appliedTags)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("我的评分与标签")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            let next = (rating == star) ? 0 : star
                            env.curationStore.setRating(next, for: track)
                        } label: {
                            Image(systemName: star <= rating ? "star.fill" : "star")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(star <= rating ? Color.orange : AppTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(candidateTags, id: \.self) { tag in
                        let isActive = appliedTags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if isActive {
                                env.curationStore.removeTag(tag, from: track)
                            } else {
                                env.curationStore.addTag(tag, to: track)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.caption.weight(isActive ? .semibold : .medium))
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                }
                            }
                            .foregroundStyle(isActive ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isActive ? AppTheme.accentInk : AppTheme.surfaceSubtle,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isActive ? Color.clear : AppTheme.borderHairline,
                                    lineWidth: 0.7
                                )
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            isAddingTag.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isAddingTag ? "xmark" : "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text(isAddingTag ? "取消" : "自定义")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(accentPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(accentPrimary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if isAddingTag {
                HStack(spacing: 8) {
                    TextField("输入新标签，如 民谣、通勤", text: $customTagDraft)
                        .font(.caption)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit {
                            commitCustomTag(for: track)
                        }

                    Button("添加") {
                        commitCustomTag(for: track)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppTheme.accentInk, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - 3. Related Tracks Card (Album / Artist)

    private func relatedTracksCard(
        title: String,
        icon: String,
        tracks: [Track],
        onMore: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accentPrimary)
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer()
                Button(action: onMore) {
                    HStack(spacing: 2) {
                        Text("全部")
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 10) {
                ForEach(Array(tracks.prefix(6).enumerated()), id: \.offset) { idx, item in
                    let isPlayingThis = player.currentTrack?.id == item.id
                        && player.currentTrack?.sourceId == item.sourceId
                    HStack(spacing: 10) {
                        Button {
                            player.play(tracks: tracks, startIndex: idx)
                        } label: {
                            HStack(spacing: 10) {
                                ArtworkView(
                                    url: item.artworkURL,
                                    seed: "\(item.title)-\(item.artist)",
                                    cornerRadius: 9,
                                    iconSize: 15
                                )
                                .frame(width: 42, height: 42)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(isPlayingThis ? accentPrimary : AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(item.artist)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            player.enqueueNext(item)
                        } label: {
                            Image(systemName: "text.insert")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.textTertiary)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("下一首播放 \(item.title)")
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Helpers & Async Loader

    private func commitCustomTag(for track: Track) {
        let trimmed = customTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        env.curationStore.addTag(trimmed, to: track)
        customTagDraft = ""
        withAnimation(.snappy(duration: 0.2)) {
            isAddingTag = false
        }
    }

    private func mergedTagCandidates(applied: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in applied + Self.presetTags {
            if seen.insert(tag.lowercased()).inserted {
                result.append(tag)
            }
        }
        return result
    }

    private func audioSpecSummary(_ track: Track) -> String {
        var parts: [String] = []
        if let resolverId = player.activeResolverId {
            parts.append(env.playbackRouteDisplay(for: resolverId).shortLabel)
        } else if let plat = track.platformCode {
            parts.append(plat.displayName)
        } else if track.sourceKind == .local {
            parts.append("本地曲库")
        }
        let quality = player.localFileFormat(for: track) ?? (player.activeQuality ?? player.preferredQuality).displayName
        parts.append(quality)
        if let detail = player.qualityDetail, !detail.isEmpty {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }

    private func loadRelatedTracks(for track: Track) async {
        let targetKey = "\(track.sourceId)::\(track.id)"
        isLoadingRelated = true
        defer { isLoadingRelated = false }

        let favorites = env.libraryStore.favorites
        let localTracks = env.localLibraryManager.allTracks
        let playlistTracks = env.libraryStore.playlists.map { $0.decodedTracks() }
        let historyTracks = env.libraryStore.playHistory

        let artistName = EntityDetailAggregator.primaryArtistName(from: track.artist)
        let albumName = track.album?.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Instant local library matches
        var localArtistMatches: [Track] = []
        if EntityDetailAggregator.isMeaningfulName(artistName) {
            let query = MusicEntityQuery(kind: .artist, name: artistName, artworkURL: track.artworkURL)
            localArtistMatches = EntityDetailAggregator.matchLocalLibrary(
                query: query,
                favorites: favorites,
                localTracks: localTracks,
                playlists: playlistTracks,
                playHistory: historyTracks
            )
        }

        var localAlbumMatches: [Track] = []
        if let albumName, EntityDetailAggregator.isMeaningfulName(albumName) {
            let query = MusicEntityQuery(
                kind: .album,
                name: albumName,
                secondaryArtist: artistName,
                artworkURL: track.artworkURL
            )
            localAlbumMatches = EntityDetailAggregator.matchLocalLibrary(
                query: query,
                favorites: favorites,
                localTracks: localTracks,
                playlists: playlistTracks,
                playHistory: historyTracks
            )
        }

        artistTracks = filterExcludingCurrent(localArtistMatches, current: track)
        albumTracks = filterExcludingCurrent(localAlbumMatches, current: track)

        // 2. Online enrichment (official-first + plugin fallback)
        let platform = track.platformCode ?? .kg
        let providers = env.pluginManager.catalogProviders(forPlatform: platform, preferredSourceId: track.sourceId)

        async let onlineArtistRes: [Track] = {
            guard EntityDetailAggregator.isMeaningfulName(artistName) else { return [] }
            let res = await OfficialCatalogService.shared.search(
                platform: platform,
                query: artistName,
                page: 1,
                pluginProviders: providers
            )
            return res?.value.tracks ?? []
        }()

        async let onlineAlbumRes: [Track] = {
            guard let albumName, EntityDetailAggregator.isMeaningfulName(albumName) else { return [] }
            let query = EntityDetailAggregator.isMeaningfulName(artistName) ? "\(albumName) \(artistName)" : albumName
            let res = await OfficialCatalogService.shared.search(
                platform: platform,
                query: query,
                page: 1,
                pluginProviders: providers
            )
            let fetched = res?.value.tracks ?? []
            let exactAlbum = fetched.filter {
                $0.album?.localizedCaseInsensitiveContains(albumName) == true
            }
            return exactAlbum
        }()

        let fetchedArtist = await onlineArtistRes
        let fetchedAlbum = await onlineAlbumRes
        guard !Task.isCancelled, currentTrackKey == targetKey else { return }

        artistTracks = Array(filterExcludingCurrent(localArtistMatches + fetchedArtist, current: track).prefix(10))
        albumTracks = Array(filterExcludingCurrent(localAlbumMatches + fetchedAlbum, current: track).prefix(10))
        loadedTrackKey = targetKey
    }

    private func filterExcludingCurrent(_ list: [Track], current: Track) -> [Track] {
        let currentTitleArtist = "\(current.title.lowercased())::\(current.artist.lowercased())"
        var seen = Set<String>()
        var output: [Track] = []
        for item in list {
            if item.id == current.id && item.sourceId == current.sourceId { continue }
            let normKey = "\(item.title.lowercased())::\(item.artist.lowercased())"
            if normKey == currentTitleArtist { continue }
            if seen.insert(normKey).inserted {
                output.append(item)
            }
        }
        return output
    }
}
