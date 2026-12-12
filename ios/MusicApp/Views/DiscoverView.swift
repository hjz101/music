import MusicCore
import SwiftUI

struct DiscoverView: View {
    @Environment(AppEnvironment.self) private var env

    private enum DiscoverTab: String, CaseIterable {
        case topLists = "排行榜"
        case recommend = "推荐歌单"
    }

    @State private var selectedSourceId: String?
    @State private var activeTab: DiscoverTab = .topLists
    @State private var topListGroups: [TopListGroup] = []
    @State private var recommendSheets: [RemotePlaylist] = []
    @State private var recommendPage = 1
    @State private var recommendIsEnd = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadGeneration: UInt64 = 0
    @State private var forgottenPicks: [ForgottenTrackPick] = []

    private struct DiscoverPlatformScope: Identifiable {
        let id: String
        let title: String
        let providers: [any MusicSourceProvider]
        var capabilities: SourceCapabilities {
            providers.reduce(into: SourceCapabilities()) { $0.formUnion($1.capabilities) }
        }
    }

    private var discoverProviders: [any MusicSourceProvider] {
        env.pluginManager.officialFirstCatalogProviders().filter {
            $0.capabilities.contains(.topList) || $0.capabilities.contains(.recommendSheets)
        }
    }

    private var discoverScopes: [DiscoverPlatformScope] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var map: [String: [any MusicSourceProvider]] = [:]
        for p in discoverProviders {
            let key: String
            let title: String
            if let officialFirst = p as? OfficialFirstPlatformProvider {
                key = "platform::\(officialFirst.platform.code)"
                title = officialFirst.platform.displayName
            } else if let cr3 = p as? CR3ProviderHandle {
                let plat = cr3.descriptorInfo.platformCode
                key = "platform::\(plat.code)"
                title = plat.displayName
            } else if let mf = p as? MusicFreePluginAdapter {
                let plat = PlatformCode.normalize(mf.metadata.platformName ?? mf.displayName)
                if case .custom = plat {
                    key = "source::\(p.sourceId)"
                    title = p.displayName
                } else {
                    key = "platform::\(plat.code)"
                    title = plat.displayName
                }
            } else {
                key = "source::\(p.sourceId)"
                title = p.displayName
            }
            if map[key] == nil {
                order.append(key)
                titles[key] = title
                map[key] = []
            }
            map[key]?.append(p)
        }
        return order.compactMap { k in
            guard let list = map[k], let t = titles[k], !list.isEmpty else { return nil }
            return DiscoverPlatformScope(id: k, title: t, providers: list)
        }
    }

    private var activeScope: DiscoverPlatformScope? {
        if let id = selectedSourceId, let found = discoverScopes.first(where: { $0.id == id }) {
            return found
        }
        return discoverScopes.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                if discoverProviders.isEmpty {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 18) {
                            if !forgottenPicks.isEmpty {
                                forgottenTracksSection
                            }
                            VStack(spacing: 14) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 46))
                                    .foregroundStyle(AppTheme.primaryGradient)
                                Text("暂无支持榜单或推荐的插件")
                                    .font(.title3.bold())
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("前往底部「音源」页导入支持排行榜或推荐歌单的 CR3 / MusicFree 插件后即可在此发现新歌。")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(28)
                            .glassCard(cornerRadius: 24)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                    }
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                            if !forgottenPicks.isEmpty {
                                forgottenTracksSection
                            }

                            sourceSelectorStrip

                            if let scope = activeScope,
                               scope.capabilities.contains(.topList) && scope.capabilities.contains(.recommendSheets) {
                                Picker("发现模式", selection: $activeTab) {
                                    ForEach(DiscoverTab.allCases, id: \.self) { tab in
                                        Text(tab.rawValue).tag(tab)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(AppTheme.accentRose)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .glassCard(cornerRadius: 16)
                            }

                            if isLoading && currentIsEmpty {
                                HStack {
                                    Spacer()
                                    ProgressView().tint(AppTheme.accentInk)
                                    Spacer()
                                }
                                .padding(.vertical, 48)
                            } else if effectiveTab == .topLists {
                                topListsSection
                            } else {
                                recommendSheetsSection
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                    }
                    .refreshable {
                        await loadContent(reset: true)
                    }
                }
            }
            .navigationTitle("发现")
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: "\(activeScope?.id ?? "")-\(effectiveTab.rawValue)") {
                await loadContent(reset: true)
            }
            .task(id: forgottenPicksFingerprint) {
                refreshForgottenPicks()
            }
        }
    }

    private var forgottenPicksFingerprint: String {
        let favHead = env.libraryStore.favorites.first.map { "\($0.sourceId)::\($0.id)" } ?? ""
        let plMod = env.libraryStore.playlists.map(\.updatedAt.timeIntervalSinceReferenceDate).reduce(0, +)
        return "\(env.libraryStore.historyRevision)|\(env.libraryStore.favorites.count)|\(favHead)|\(env.libraryStore.playlists.count)|\(plMod)|\(env.localLibraryManager.allTracks.count)|\(env.curationStore.revision)"
    }

    private func refreshForgottenPicks() {
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let pool = (env.libraryStore.favorites
            + env.libraryStore.playlists.flatMap { $0.decodedTracks() }
            + env.localLibraryManager.allTracks)
            .filter { !env.curationStore.isExcludedFromShuffle($0) }
        forgottenPicks = ForgottenTracksRecommender.recommend(
            candidates: pool,
            lastPlayedAtByKey: meta.lastPlayedByKey,
            playCountByKey: meta.playCountByKey,
            ratingByKey: env.curationStore.ratingsByTrackKey,
            minDormantDays: 30,
            limit: 6
        )
    }

    private var forgottenTracksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("尘封老歌 · 每日重温", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button {
                    env.playerService.play(tracks: forgottenPicks.map(\.track), startIndex: 0)
                } label: {
                    Text("重温全部")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(forgottenPicks.enumerated()), id: \.element.id) { idx, pick in
                        Button {
                            env.playerService.play(tracks: forgottenPicks.map(\.track), startIndex: idx)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(
                                    url: pick.track.artworkURL,
                                    seed: "\(pick.track.title)-\(pick.track.artist)",
                                    cornerRadius: 12,
                                    iconSize: 20
                                )
                                .frame(width: 112, height: 112)
                                Text(pick.track.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(pick.reasonText)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 112)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var effectiveTab: DiscoverTab {
        guard let scope = activeScope else { return activeTab }
        if activeTab == .topLists && !scope.capabilities.contains(.topList) && scope.capabilities.contains(.recommendSheets) {
            return .recommend
        }
        if activeTab == .recommend && !scope.capabilities.contains(.recommendSheets) && scope.capabilities.contains(.topList) {
            return .topLists
        }
        return activeTab
    }

    private var currentIsEmpty: Bool {
        effectiveTab == .topLists ? topListGroups.isEmpty : recommendSheets.isEmpty
    }

    private var sourceSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(discoverScopes) { scope in
                    let selected = activeScope?.id == scope.id
                    Button {
                        selectedSourceId = scope.id
                    } label: {
                        Text(scope.providers.count > 1 ? "\(scope.title) · \(scope.providers.count)" : scope.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(selected ? Color.clear : AppTheme.borderHairline, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var topListsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if topListGroups.isEmpty && !isLoading {
                ContentUnavailableView(
                    "暂无榜单数据",
                    systemImage: "chart.line.uptrend.xyaxis",
                    description: Text("下拉刷新或切换其他音源插件")
                )
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                ForEach(topListGroups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        GlassSectionHeader(title: group.title)
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(group.lists) { item in
                                NavigationLink {
                                    TopListDetailView(topList: item)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ArtworkView(
                                            url: item.artworkURL,
                                            seed: item.title,
                                            cornerRadius: 16,
                                            icon: "chart.bar.fill",
                                            iconSize: 30,
                                            ambientShadow: true
                                        )
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)

                                        if let desc = item.description, !desc.isEmpty {
                                            Text(desc)
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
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
        }
    }

    private var recommendSheetsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if recommendSheets.isEmpty && !isLoading {
                ContentUnavailableView(
                    "暂无推荐歌单",
                    systemImage: "music.note.list",
                    description: Text("下拉刷新或切换其他音源插件")
                )
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(recommendSheets, id: \.self) { sheet in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: sheet)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .bottomTrailing) {
                                    ArtworkView(
                                        url: sheet.artworkURL,
                                        seed: sheet.title,
                                        cornerRadius: 16,
                                        icon: "music.note.list",
                                        iconSize: 30,
                                        ambientShadow: true
                                    )
                                    .aspectRatio(1, contentMode: .fit)

                                    if let count = sheet.worksNum {
                                        Text("\(count) 首")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(AppTheme.surfacePill, in: Capsule())
                                            .padding(8)
                                    }
                                }
                                Text(sheet.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(2)
                                if let artist = sheet.artist, !artist.isEmpty {
                                    Text(artist)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(10)
                            .glassCard(cornerRadius: 20)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }

                if !recommendIsEnd {
                    Button {
                        Task { await loadContent(reset: false) }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView().tint(AppTheme.accentInk)
                            } else {
                                Text("加载更多推荐歌单")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 12)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func loadContent(reset: Bool) async {
        guard let scope = activeScope else { return }
        if !reset && isLoading { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        let requestedTab = effectiveTab
        if reset {
            if requestedTab == .topLists {
                topListGroups = []
            } else {
                recommendSheets = []
                recommendPage = 1
                recommendIsEnd = true
            }
        }
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == gen {
                isLoading = false
            }
        }

        if requestedTab == .topLists {
            let candidates = scope.providers.filter { $0.capabilities.contains(.topList) }
            var lastErr: Error?
            var mergedGroups: [TopListGroup] = []
            var seenListIds = Set<String>()
            for provider in candidates {
                do {
                    let groups = try await provider.fetchTopLists()
                    for g in groups {
                        let uniqueLists = g.lists.filter { seenListIds.insert($0.id).inserted }
                        if !uniqueLists.isEmpty {
                            mergedGroups.append(TopListGroup(id: g.id, title: g.title, lists: uniqueLists))
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    lastErr = error
                }
            }
            guard !Task.isCancelled, loadGeneration == gen else { return }
            topListGroups = mergedGroups
            if mergedGroups.isEmpty, let lastErr {
                errorMessage = LogRedactor.redact(lastErr.localizedDescription)
            }
        } else {
            let candidates = scope.providers.filter { $0.capabilities.contains(.recommendSheets) }
            let targetPage = reset ? 1 : recommendPage + 1
            var fetchedSheets: [RemotePlaylist] = []
            var anyHasMore = false
            var lastErr: Error?
            for provider in candidates {
                do {
                    let pageRes = try await provider.fetchRecommendSheets(tag: nil, page: targetPage)
                    fetchedSheets.append(contentsOf: pageRes.playlists)
                    if !pageRes.isEnd && !pageRes.playlists.isEmpty {
                        anyHasMore = true
                    }
                } catch is CancellationError {
                    return
                } catch {
                    lastErr = error
                }
            }
            guard !Task.isCancelled, loadGeneration == gen else { return }
            recommendPage = targetPage
            var seen = Set(reset ? [] : recommendSheets.map(\.id))
            var nextList = reset ? [] : recommendSheets
            for item in fetchedSheets where seen.insert(item.id).inserted {
                nextList.append(item)
            }
            recommendSheets = nextList
            recommendIsEnd = !anyHasMore || fetchedSheets.isEmpty
            if nextList.isEmpty, let lastErr {
                errorMessage = LogRedactor.redact(lastErr.localizedDescription)
            }
        }
    }
}

struct TopListDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let topList: TopListSummary

    @State private var tracks: [Track] = []
    @State private var page = 1
    @State private var isEnd = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var savedBanner = false
    @State private var loadGeneration: UInt64 = 0

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: topList.artworkURL, artworkOpacity: 0.22)
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            url: topList.artworkURL,
                            seed: topList.title,
                            cornerRadius: 16,
                            icon: "chart.bar.fill",
                            iconSize: 28,
                            ambientShadow: true
                        )
                        .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(topList.title)
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            if let desc = topList.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(2)
                            }
                            if !tracks.isEmpty {
                                HStack(spacing: 10) {
                                    Button {
                                        env.playerService.play(tracks: tracks, startIndex: 0)
                                    } label: {
                                        Label("播放全部", systemImage: "play.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppTheme.accentInkForeground)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(AppTheme.accentInk, in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        env.libraryStore.importPlaylist(name: topList.title, tracks: tracks)
                                        savedBanner = true
                                    } label: {
                                        Label(savedBanner ? "已收藏歌单" : "存为歌单", systemImage: savedBanner ? "checkmark" : "square.and.arrow.down")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(AppTheme.surfaceSubtle, in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    if tracks.contains(where: { $0.sourceKind != .local }) {
                                        Button {
                                            for t in tracks where t.sourceKind != .local {
                                                env.downloadManager.enqueue(track: t, preferredQuality: env.playerService.preferredQuality)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.down.circle")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(AppTheme.accentPrimary)
                                                .frame(width: 30, height: 30)
                                                .background(AppTheme.surfaceSubtle, in: Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("批量下载榜单")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(AppTheme.surfaceRow)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Section("榜单曲目（\(tracks.count)）") {
                    if isLoading && tracks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } label: {
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(idx < 3 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                        .frame(width: 22)
                                    TrackRowContent(
                                        track: track,
                                        isPlaying: env.playerService.currentTrack?.id == track.id
                                            && env.playerService.currentTrack?.sourceId == track.sourceId,
                                        isDownloaded: env.downloadManager.isDownloaded(track)
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首", systemImage: "text.insert")
                                }
                                .tint(AppTheme.accentPrimary)
                            }
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                if track.sourceKind != .local {
                                    Button {
                                        env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                                    } label: {
                                        Label("离线下载", systemImage: "arrow.down.circle")
                                    }
                                }
                            }
                        }

                        if !isEnd {
                            Button {
                                Task { await loadPage(reset: false) }
                            } label: {
                                HStack {
                                    Spacer()
                                    if isLoading {
                                        ProgressView()
                                    } else {
                                        Text("加载更多")
                                            .foregroundStyle(AppTheme.accentPrimary)
                                    }
                                    Spacer()
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(topList.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if tracks.isEmpty {
                await loadPage(reset: true)
            }
        }
    }

    private func loadPage(reset: Bool) async {
        guard let provider = env.pluginManager.catalogProvider(forPluginId: topList.sourceId) else {
            errorMessage = "对应插件未启用或已卸载"
            return
        }
        if !reset && isLoading { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == gen {
                isLoading = false
            }
        }
        let targetPage = reset ? 1 : page + 1
        do {
            let res = try await provider.fetchTopListDetail(list: topList, page: targetPage)
            guard !Task.isCancelled, loadGeneration == gen else { return }
            page = targetPage
            if reset {
                tracks = res.tracks
            } else {
                var seen = Set(tracks.map { "\($0.sourceId)::\($0.id)" })
                for t in res.tracks where seen.insert("\(t.sourceId)::\(t.id)").inserted {
                    tracks.append(t)
                }
            }
            isEnd = res.isEnd || res.tracks.isEmpty
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == gen else { return }
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}

struct SmartPlaylistsSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var smartPlaylists: [SmartPlaylist] = []

    var body: some View {
        let nonEmpty = smartPlaylists.filter { !$0.tracks.isEmpty }
        Group {
            if !nonEmpty.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GlassSectionHeader(title: "智能歌单", subtitle: "自动根据听歌习惯与本地无损曲库聚合")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(nonEmpty) { smart in
                                NavigationLink {
                                    SmartPlaylistDetailView(kind: smart.kind)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            Image(systemName: smart.kind.systemImage)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(tintFor(smart.kind))
                                                .frame(width: 32, height: 32)
                                                .background(AppTheme.surfaceSubtle, in: Circle())
                                            Spacer()
                                            Text("\(smart.tracks.count) 首")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Text(smart.kind.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Text(smart.kind.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 154, alignment: .leading)
                                    .padding(13)
                                    .glassCard(cornerRadius: 20, tint: tintFor(smart.kind))
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .task(id: refreshFingerprint) {
            recompute()
        }
    }

    private var refreshFingerprint: String {
        let folderCount = env.localLibraryManager.folderTracksById.values.reduce(0) { $0 + $1.count }
        return "\(env.libraryStore.historyRevision)-\(env.libraryStore.favorites.count)-\(env.downloadManager.downloadedRecords.count)-\(env.localLibraryManager.singleTracks.count)-\(folderCount)"
    }

    private func recompute() {
        let allLocal = env.localLibraryManager.singleTracks
            + env.localLibraryManager.folderTracksById.values.flatMap { $0 }
        smartPlaylists = env.libraryStore.computeSmartPlaylists(
            localTracks: allLocal,
            downloadedRecords: env.downloadManager.downloadedRecords
        )
    }

    private func tintFor(_ kind: SmartPlaylistKind) -> Color {
        switch kind {
        case .frequentNotFavorited: return AppTheme.accentPrimary
        case .recentSevenDays: return AppTheme.accentMint
        case .localLossless: return AppTheme.accentLavender
        case .topPlayed: return AppTheme.accentRose
        }
    }
}

struct SmartPlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let kind: SmartPlaylistKind

    @State private var tracks: [Track] = []

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: tracks.first?.artworkURL, artworkOpacity: 0.22)
            List {
                if !tracks.isEmpty {
                    Section {
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: 0)
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("播放全部（\(tracks.count) 首）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }

                if tracks.isEmpty {
                    ContentUnavailableView(
                        "暂无符合条件的歌曲",
                        systemImage: kind.systemImage,
                        description: Text(kind.subtitle)
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(tracks, id: \.self) { track in
                            Button {
                                if let idx = tracks.firstIndex(where: { $0.sourceId == track.sourceId && $0.id == track.id }) {
                                    env.playerService.play(tracks: tracks, startIndex: idx)
                                }
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首", systemImage: "text.insert")
                                }
                                .tint(AppTheme.accentPrimary)
                            }
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                if track.sourceKind != .local {
                                    Button {
                                        env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                                    } label: {
                                        Label("离线下载", systemImage: "arrow.down.circle")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.large)
        .task {
            let allLocal = env.localLibraryManager.singleTracks
                + env.localLibraryManager.folderTracksById.values.flatMap { $0 }
            let all = env.libraryStore.computeSmartPlaylists(
                localTracks: allLocal,
                downloadedRecords: env.downloadManager.downloadedRecords
            )
            tracks = all.first(where: { $0.kind == kind })?.tracks ?? []
        }
    }
}
