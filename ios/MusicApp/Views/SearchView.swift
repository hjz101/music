import MusicCore
import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    private let experienceModes = AppExperienceModesStore.shared
    var showsDismissButton: Bool = false

    @State private var query = ""
    @State private var searchMode: SearchType = .music
    @State private var selectedSourceId: String?
    @State private var trackResults: [Track] = []
    @State private var sheetResults: [RemotePlaylist] = []
    @State private var page = 1
    @State private var isEnd = true
    @State private var exhaustedSourceIds: Set<String> = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var trackForPlaylist: Track?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGeneration: UInt64 = 0
    @State private var submittedQuery: String = ""
    @State private var submittedAggregated: Bool = false
    @State private var submittedSourceId: String?
    @State private var searchHistory: [String] = UserDefaults.standard.stringArray(forKey: "com.hjz101.music.searchHistory") ?? []
    private static let searchHistoryKey = "com.hjz101.music.searchHistory"

    private static let allSourcesId = "__all_sources__"

    private struct SearchScopeGroup: Identifiable {
        let id: String
        let title: String
        let providers: [any MusicSourceProvider]
    }

    private var providers: [any MusicSourceProvider] {
        env.pluginManager.officialFirstCatalogProviders() + env.remoteLibraryManager.enabledSearchProviders()
    }

    private var scopeGroups: [SearchScopeGroup] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var map: [String: [any MusicSourceProvider]] = [:]
        for p in providers {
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
            return SearchScopeGroup(id: k, title: t, providers: list)
        }
    }

    private var isAggregatedSearch: Bool {
        guard scopeGroups.count >= 2 else { return false }
        if let id = selectedSourceId {
            return id == Self.allSourcesId
        }
        return true
    }

    private var activeScopeGroup: SearchScopeGroup? {
        if isAggregatedSearch { return nil }
        if let id = selectedSourceId, let match = scopeGroups.first(where: { $0.id == id }) {
            return match
        }
        return scopeGroups.first
    }

    private var offlineSearchPool: [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        func appendUnique(_ tracks: [Track]) {
            for track in tracks {
                let key = "\(track.sourceId)::\(track.id)"
                if seen.insert(key).inserted {
                    result.append(track)
                }
            }
        }
        appendUnique(env.localLibraryManager.allTracks)
        appendUnique(env.downloadManager.downloadedRecords.compactMap { $0.decodedTrack() })
        let offlineFavorites = env.libraryStore.favorites.filter {
            $0.sourceKind == .local || env.downloadManager.isDownloaded($0)
        }
        appendUnique(offlineFavorites)
        return result
    }

    private var offlineFilteredTracks: [Track] {
        let pool = offlineSearchPool
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return pool }
        let terms = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        return pool.filter { track in
            terms.allSatisfy { term in
                track.title.localizedCaseInsensitiveContains(term)
                    || track.artist.localizedCaseInsensitiveContains(term)
                    || (track.album?.localizedCaseInsensitiveContains(term) ?? false)
            }
        }
    }

    private var backgroundArtworkURL: URL? {
        guard let url = env.playerService.currentTrack?.artworkURL else { return nil }
        if experienceModes.pureOfflineModeEnabled && !url.isFileURL {
            return nil
        }
        return url
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: backgroundArtworkURL,
                    artworkOpacity: 0.14
                )

                if experienceModes.pureOfflineModeEnabled {
                    pureOfflineSearchBody
                } else if providers.isEmpty {
                    emptySourcesCard
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            modeAndSourceHeader

                            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !searchHistory.isEmpty {
                                searchHistorySection
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(AppTheme.accentRose)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .glassCard(cornerRadius: 16)
                            }

                            if isSearching && (searchMode == .music ? trackResults.isEmpty : sheetResults.isEmpty) {
                                HStack {
                                    Spacer()
                                    VStack(spacing: 10) {
                                        ProgressView()
                                            .tint(AppTheme.accentInk)
                                        Text("正在搜索...")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    .padding(.vertical, 48)
                                    Spacer()
                                }
                            } else if searchMode == .music {
                                trackResultsSection
                            } else {
                                sheetResultsSection
                            }

                            let hasItems = searchMode == .music ? !trackResults.isEmpty : !sheetResults.isEmpty
                            if hasItems && !isEnd {
                                Button {
                                    startSearch(reset: false)
                                } label: {
                                    HStack {
                                        Spacer()
                                        if isSearching {
                                            ProgressView().tint(AppTheme.accentInk)
                                        } else {
                                            Text("加载更多")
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
                        .padding(.horizontal, 18)
                        .padding(.top, 6)
                        .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                    }
                }
            }
            .navigationTitle("搜索")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if showsDismissButton {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { dismiss() }
                    }
                }
            }
            .searchable(
                text: $query,
                prompt: experienceModes.pureOfflineModeEnabled
                    ? "搜索本地与已下载歌曲、歌手或专辑"
                    : (searchMode == .music ? "搜索歌曲、歌手或专辑" : "搜索平台公开歌单")
            )
            .onSubmit(of: .search) {
                startSearch(reset: true)
            }
            .onAppear {
                consumePendingSearchQuery()
            }
            .onChange(of: env.pendingSearchQuery) { _, _ in
                consumePendingSearchQuery()
            }
            .onChange(of: providers.count) { _, _ in
                consumePendingSearchQuery()
            }
            .onChange(of: experienceModes.pureOfflineModeEnabled) { _, isOffline in
                if isOffline {
                    searchTask?.cancel()
                    isSearching = false
                    errorMessage = nil
                }
            }
            .sheet(item: $trackForPlaylist) { track in
                AddToPlaylistSheet(track: track)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    private var pureOfflineSearchBody: some View {
        let matches = offlineFilteredTracks
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "airplane.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentMint)

                    Text("纯离线本地搜索（本地曲库 + 已下载）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 4)

                    Button {
                        experienceModes.pureOfflineModeEnabled = false
                    } label: {
                        Text("退出离线模式")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassCard(cornerRadius: 20, tint: AppTheme.accentMint)

                if offlineSearchPool.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "internaldrive")
                            .font(.title2)
                            .foregroundStyle(AppTheme.textTertiary)
                        Text("暂无可搜索的离线歌曲")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("请先导入本地音频文件，或退出离线模式下载歌曲后再进行离线检索。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                    .padding(.horizontal, 20)
                    .glassCard(cornerRadius: 22)
                } else if matches.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(AppTheme.textTertiary)
                        Text("未找到与「\(trimmedQuery)」匹配的离线歌曲")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                    .padding(.horizontal, 20)
                    .glassCard(cornerRadius: 22)
                } else {
                    HStack {
                        Text(trimmedQuery.isEmpty ? "全部离线可播歌曲" : "匹配结果")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Text("\(matches.count) 首")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    .padding(.horizontal, 4)

                    LazyVStack(spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: matches, startIndex: idx)
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                Button {
                                    env.toggleFavorite(track)
                                } label: {
                                    Label(
                                        env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏",
                                        systemImage: env.libraryStore.isFavorite(track) ? "heart.slash" : "heart"
                                    )
                                }
                                Button {
                                    trackForPlaylist = track
                                } label: {
                                    Label("加入歌单", systemImage: "text.badge.plus")
                                }
                            }

                            if idx < matches.count - 1 {
                                Divider()
                                    .overlay(AppTheme.surfaceSubtle)
                                    .padding(.leading, 74)
                            }
                        }
                    }
                    .glassCard(cornerRadius: 22)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
        }
    }

    private var emptySourcesCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 50))
                .foregroundStyle(AppTheme.primaryGradient)
            Text(errorMessage ?? "尚未配置可搜索源")
                .font(.title3.bold())
                .foregroundStyle(AppTheme.textPrimary)
            Text("请先前往底部「音源」页导入 CR3 / MusicFree 搜索插件，或添加 OpenSubsonic 远端曲库即可开始搜索。")
                .font(.subheadline)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .glassCard(cornerRadius: 24)
        .padding(.horizontal, 24)
    }

    private var modeAndSourceHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                modeChip(title: "单曲", mode: .music, icon: "music.note")
                modeChip(title: "歌单", mode: .sheet, icon: "music.note.list")
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if scopeGroups.count >= 2 {
                        sourceChip(title: "全网聚合", sourceId: Self.allSourcesId, selected: isAggregatedSearch)
                    }
                    ForEach(scopeGroups) { scope in
                        let selected = !isAggregatedSearch && activeScopeGroup?.id == scope.id
                        let label = scope.providers.count > 1 ? "\(scope.title) · \(scope.providers.count)" : scope.title
                        sourceChip(title: label, sourceId: scope.id, selected: selected)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func sourceChip(title: String, sourceId: String, selected: Bool) -> some View {
        Button {
            selectedSourceId = sourceId
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                startSearch(reset: true)
            } else {
                trackResults = []
                sheetResults = []
                errorMessage = nil
                page = 1
                isEnd = true
                exhaustedSourceIds = []
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    selected ? AppTheme.accentInk : AppTheme.surfacePill,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        selected ? Color.clear : AppTheme.borderHairline,
                        lineWidth: 0.8
                    )
                )
                .shadow(color: AppTheme.softShadow, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func modeChip(title: String, mode: SearchType, icon: String) -> some View {
        let selected = searchMode == mode
        return Button {
            guard searchMode != mode else { return }
            searchMode = mode
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                startSearch(reset: true)
            } else {
                trackResults = []
                sheetResults = []
                errorMessage = nil
                page = 1
                isEnd = true
                exhaustedSourceIds = []
            }
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    selected ? AppTheme.surfaceRowActive : AppTheme.surfacePill,
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        selected ? AppTheme.accentInk.opacity(0.24) : AppTheme.borderHairline,
                        lineWidth: 0.8
                    )
                )
                .shadow(color: selected ? AppTheme.softShadow : .clear, radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var trackResultsSection: some View {
        if trackResults.isEmpty && !isSearching {
            VStack(spacing: 8) {
                Image(systemName: "waveform.and.magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textTertiary)
                Text("输入关键词搜索全网或自建曲库")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
            .glassCard(cornerRadius: 22)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(trackResults.enumerated()), id: \.offset) { idx, track in
                    Button {
                        env.playerService.play(tracks: trackResults, startIndex: idx)
                    } label: {
                        TrackRowContent(
                            track: track,
                            isPlaying: env.playerService.currentTrack?.id == track.id
                                && env.playerService.currentTrack?.sourceId == track.sourceId,
                            isDownloaded: env.downloadManager.isDownloaded(track)
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            env.playerService.enqueueNext(track)
                        } label: {
                            Label("下一首播放", systemImage: "text.insert")
                        }
                        Button {
                            env.toggleFavorite(track)
                        } label: {
                            Label(
                                env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏",
                                systemImage: env.libraryStore.isFavorite(track) ? "heart.slash" : "heart"
                            )
                        }
                        Button {
                            trackForPlaylist = track
                        } label: {
                            Label("加入歌单", systemImage: "text.badge.plus")
                        }
                        Button {
                            env.downloadManager.enqueue(
                                track: track,
                                preferredQuality: env.playerService.preferredQuality
                            )
                        } label: {
                            Label("离线下载", systemImage: "arrow.down.circle")
                        }
                    }

                    if idx < trackResults.count - 1 {
                        Divider()
                            .overlay(AppTheme.surfaceSubtle)
                            .padding(.leading, 74)
                    }
                }
            }
            .glassCard(cornerRadius: 22)
        }
    }

    @ViewBuilder
    private var sheetResultsSection: some View {
        if sheetResults.isEmpty && !isSearching {
            VStack(spacing: 8) {
                Image(systemName: "music.note.list")
                    .font(.title2)
                    .foregroundStyle(AppTheme.textTertiary)
                Text("输入关键词搜索公开歌单")
                    .font(.footnote)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
            .glassCard(cornerRadius: 22)
        } else {
            let columns = [
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14)
            ]
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(sheetResults.enumerated()), id: \.offset) { _, sheet in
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
                                    iconSize: 32,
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
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(10)
                        .glassCard(cornerRadius: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var searchHistorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("最近搜索")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Button("清空") {
                    searchHistory = []
                    UserDefaults.standard.removeObject(forKey: Self.searchHistoryKey)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(searchHistory, id: \.self) { term in
                        HStack(spacing: 5) {
                            Button(term) {
                                query = term
                                startSearch(reset: true)
                            }
                            .font(.caption)
                            .foregroundStyle(AppTheme.textPrimary)
                            Button {
                                removeHistory(term)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                }
            }
        }
    }

    private func recordSearchHistory(_ term: String) {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var updated = searchHistory.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        updated.insert(clean, at: 0)
        if updated.count > 20 {
            updated = Array(updated.prefix(20))
        }
        searchHistory = updated
        UserDefaults.standard.set(updated, forKey: Self.searchHistoryKey)
    }

    private func removeHistory(_ term: String) {
        searchHistory.removeAll { $0 == term }
        UserDefaults.standard.set(searchHistory, forKey: Self.searchHistoryKey)
    }

    private func startSearch(reset: Bool) {
        if experienceModes.pureOfflineModeEnabled {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if reset && !trimmed.isEmpty {
                recordSearchHistory(trimmed)
            }
            return
        }
        let effectiveQuery: String
        let effectiveAggregated: Bool
        let effectiveScopeId: String?
        if reset {
            effectiveQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !effectiveQuery.isEmpty else { return }
            recordSearchHistory(effectiveQuery)
            submittedQuery = effectiveQuery
            submittedAggregated = isAggregatedSearch
            submittedSourceId = activeScopeGroup?.id
            effectiveAggregated = submittedAggregated
            effectiveScopeId = submittedSourceId
        } else {
            effectiveQuery = submittedQuery.isEmpty ? query.trimmingCharacters(in: .whitespacesAndNewlines) : submittedQuery
            guard !effectiveQuery.isEmpty else { return }
            effectiveAggregated = submittedAggregated
            effectiveScopeId = submittedSourceId ?? activeScopeGroup?.id
        }
        searchTask?.cancel()
        searchGeneration &+= 1
        let gen = searchGeneration
        let mode = searchMode
        searchTask = Task {
            await performSearch(
                queryText: effectiveQuery,
                aggregated: effectiveAggregated,
                scopeId: effectiveScopeId,
                reset: reset,
                mode: mode,
                generation: gen
            )
        }
    }

    private func performSearch(
        queryText: String,
        aggregated: Bool,
        scopeId: String?,
        reset: Bool,
        mode: SearchType,
        generation: UInt64
    ) async {
        guard !experienceModes.pureOfflineModeEnabled else { return }
        guard !queryText.isEmpty else { return }

        let targetPage = reset ? 1 : page + 1
        if reset {
            if mode == .music { trackResults = [] } else { sheetResults = [] }
            isEnd = true
            exhaustedSourceIds = []
        }
        errorMessage = nil
        isSearching = true
        defer {
            if searchGeneration == generation {
                isSearching = false
            }
        }

        if aggregated {
            await performAggregatedSearch(
                pool: providers,
                query: queryText,
                targetPage: targetPage,
                reset: reset,
                mode: mode,
                generation: generation
            )
            return
        }

        guard let scope = (scopeId.flatMap { id in scopeGroups.first { $0.id == id } } ?? activeScopeGroup) else {
            isEnd = true
            return
        }
        if scope.providers.count > 1 {
            await performAggregatedSearch(
                pool: scope.providers,
                query: queryText,
                targetPage: targetPage,
                reset: reset,
                mode: mode,
                generation: generation
            )
            return
        }
        guard let provider = scope.providers.first else {
            isEnd = true
            return
        }
        do {
            if mode == .music {
                let searchPage = try await provider.search(query: queryText, page: targetPage, type: .music)
                guard !Task.isCancelled, searchGeneration == generation else { return }
                page = targetPage
                if reset { trackResults = searchPage.tracks } else { trackResults.append(contentsOf: searchPage.tracks) }
                isEnd = searchPage.isEnd || searchPage.tracks.isEmpty
            } else {
                let sheets = try await provider.searchSheets(query: queryText, page: targetPage)
                guard !Task.isCancelled, searchGeneration == generation else { return }
                page = targetPage
                if reset { sheetResults = sheets.playlists } else { sheetResults.append(contentsOf: sheets.playlists) }
                isEnd = sheets.isEnd || sheets.playlists.isEmpty
            }
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == generation else { return }
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func performAggregatedSearch(
        pool: [any MusicSourceProvider],
        query: String,
        targetPage: Int,
        reset: Bool,
        mode: SearchType,
        generation: UInt64
    ) async {
        let targets = reset
            ? pool
            : pool.filter { !exhaustedSourceIds.contains($0.sourceId) }
        guard !targets.isEmpty else {
            isEnd = true
            return
        }

        if mode == .music {
            var buckets: [(index: Int, sourceId: String, tracks: [Track], isEnd: Bool)] = []
            var failures: [String] = []
            await withTaskGroup(of: (Int, String, String, Result<SearchPage, Error>).self) { group in
                for (idx, provider) in targets.enumerated() {
                    let sourceId = provider.sourceId
                    let name = provider.displayName
                    group.addTask {
                        do {
                            let res = try await provider.search(query: query, page: targetPage, type: .music)
                            return (idx, sourceId, name, .success(res))
                        } catch {
                            return (idx, sourceId, name, .failure(error))
                        }
                    }
                }
                for await (idx, sourceId, name, result) in group {
                    switch result {
                    case .success(let pageRes):
                        buckets.append((idx, sourceId, pageRes.tracks, pageRes.isEnd))
                    case .failure(let err):
                        if !(err is CancellationError) {
                            failures.append("\(name): \(LogRedactor.redact(err.localizedDescription))")
                        }
                    }
                }
            }
            guard !Task.isCancelled, searchGeneration == generation else { return }
            let ordered = buckets.sorted { $0.index < $1.index }
            for bucket in ordered where bucket.isEnd {
                exhaustedSourceIds.insert(bucket.sourceId)
            }
            let merged = interleaveTracks(ordered.map(\.tracks), existing: reset ? [] : trackResults)
            page = targetPage
            if reset {
                trackResults = merged
            } else {
                trackResults.append(contentsOf: merged)
            }
            isEnd = ordered.isEmpty || pool.allSatisfy { exhaustedSourceIds.contains($0.sourceId) }
            if !failures.isEmpty {
                errorMessage = ordered.isEmpty ? failures.joined(separator: "\n") : "部分源未返回：\(failures.count) 个失败"
            }
        } else {
            var buckets: [(index: Int, sourceId: String, sheets: [RemotePlaylist], isEnd: Bool)] = []
            var failures: [String] = []
            await withTaskGroup(of: (Int, String, String, Result<PlaylistSearchPage, Error>).self) { group in
                for (idx, provider) in targets.enumerated() {
                    let sourceId = provider.sourceId
                    let name = provider.displayName
                    group.addTask {
                        do {
                            let res = try await provider.searchSheets(query: query, page: targetPage)
                            return (idx, sourceId, name, .success(res))
                        } catch {
                            return (idx, sourceId, name, .failure(error))
                        }
                    }
                }
                for await (idx, sourceId, name, result) in group {
                    switch result {
                    case .success(let pageRes):
                        buckets.append((idx, sourceId, pageRes.playlists, pageRes.isEnd))
                    case .failure(let err):
                        if !(err is CancellationError) {
                            failures.append("\(name): \(LogRedactor.redact(err.localizedDescription))")
                        }
                    }
                }
            }
            guard !Task.isCancelled, searchGeneration == generation else { return }
            let ordered = buckets.sorted { $0.index < $1.index }
            for bucket in ordered where bucket.isEnd {
                exhaustedSourceIds.insert(bucket.sourceId)
            }
            let merged = interleaveSheets(ordered.map(\.sheets), existing: reset ? [] : sheetResults)
            page = targetPage
            if reset {
                sheetResults = merged
            } else {
                sheetResults.append(contentsOf: merged)
            }
            isEnd = ordered.isEmpty || pool.allSatisfy { exhaustedSourceIds.contains($0.sourceId) }
            if !failures.isEmpty {
                errorMessage = ordered.isEmpty ? failures.joined(separator: "\n") : "部分源未返回：\(failures.count) 个失败"
            }
        }
    }

    private func trackDedupKey(_ track: Track) -> String {
        if let platform = track.platformCode {
            return "platform::\(platform.code)::\(track.resolverSongId)"
        }
        return "\(track.sourceId)::\(track.id)"
    }

    private func sheetDedupKey(_ sheet: RemotePlaylist) -> String {
        if let platform = sheet.platformCode {
            return "platform::\(platform.code)::\(sheet.id)"
        }
        return "\(sheet.sourceId)::\(sheet.id)"
    }

    private func interleaveTracks(_ lists: [[Track]], existing: [Track]) -> [Track] {
        var seen = Set(existing.map(trackDedupKey))
        var out: [Track] = []
        let maxCount = lists.map(\.count).max() ?? 0
        for row in 0..<maxCount {
            for list in lists where row < list.count {
                let item = list[row]
                let key = trackDedupKey(item)
                if seen.insert(key).inserted {
                    out.append(item)
                }
            }
        }
        return out
    }

    private func interleaveSheets(_ lists: [[RemotePlaylist]], existing: [RemotePlaylist]) -> [RemotePlaylist] {
        var seen = Set(existing.map(sheetDedupKey))
        var out: [RemotePlaylist] = []
        let maxCount = lists.map(\.count).max() ?? 0
        for row in 0..<maxCount {
            for list in lists where row < list.count {
                let item = list[row]
                let key = sheetDedupKey(item)
                if seen.insert(key).inserted {
                    out.append(item)
                }
            }
        }
        return out
    }

    private func consumePendingSearchQuery() {
        guard let pending = env.pendingSearchQuery?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pending.isEmpty else { return }
        query = pending
        let platform = env.pendingSearchPlatform
        env.pendingSearchQuery = nil
        env.pendingSearchPlatform = nil
        searchTask?.cancel()
        searchGeneration &+= 1
        searchMode = .music
        isSearching = false
        trackResults = []
        sheetResults = []
        isEnd = true
        if experienceModes.pureOfflineModeEnabled { return }
        if let platform {
            let requested = "platform::\(platform.code)"
            guard scopeGroups.contains(where: { $0.id == requested }) else {
                errorMessage = "未启用\(platform.displayName)的搜索音源。"
                return
            }
            selectedSourceId = requested
        } else {
            selectedSourceId = nil
        }
        guard !providers.isEmpty else { errorMessage = "没有可用的搜索音源"; return }
        startSearch(reset: true)
    }
}

struct AddToPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let track: Track

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if env.libraryStore.playlists.isEmpty {
                        ContentUnavailableView("暂无歌单", systemImage: "music.note.list", description: Text("请先在曲库中新建歌单"))
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                            Button {
                                guard env.libraryStore.addTrack(track, toPlaylist: playlist.playlistId) else { return }
                                dismiss()
                            } label: {
                                Label(playlist.name, systemImage: "music.note.list")
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("加入歌单")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
