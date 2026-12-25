import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalLibraryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum LocalBrowseMode: String, CaseIterable, Identifiable {
        case overview = "全部"
        case albumWall = "唱片墙"
        case albums = "专辑"
        case artists = "歌手"

        var id: String { rawValue }
    }

    private enum LocalFormatFilter: String, CaseIterable, Identifiable {
        case all = "全部格式"
        case lossless = "无损 FLAC/WAV"
        case lossy = "有损 MP3/AAC"

        var id: String { rawValue }

        func matches(_ track: Track) -> Bool {
            guard self != .all else { return true }
            let ext = (track.rawPayload?["fileName"]?.stringValue
                ?? track.rawPayload?["relativePath"]?.stringValue
                ?? track.title).lowercased()
            let isLossless = ext.hasSuffix(".flac") || ext.hasSuffix(".wav") || ext.hasSuffix(".aiff") || ext.hasSuffix(".alac")
            return self == .lossless ? isLossless : !isLossless
        }
    }

    @State private var browseMode: LocalBrowseMode = .overview
    @State private var formatFilter: LocalFormatFilter = .all
    @State private var isRefreshing = false
    @State private var feedbackMessage: String?
    @State private var trackForPlaylist: Track?
    @State private var sortOption: TrackSortOption = .defaultOrder
    @State private var filterQuery = ""
    @State private var isSelecting = false
    @State private var selectedIds: Set<String> = []
    @State private var showBatchPlaylistSheet = false
    @State private var showFilenameTagSheet = false
    @State private var showAutoScraperSheet = false
    @State private var showAutoPipelineSheet = false
    @State private var showCueSheetPlayer = false
    @State private var showWiFiTransfer = false
    @State private var showLosslessTranscoder = false

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL)
            List {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            presentPicker(.folder)
                        } label: {
                            Label("关联文件夹", systemImage: "folder.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())

                        Button {
                            presentPicker(.audioFiles)
                        } label: {
                            Label("导入单曲", systemImage: "music.note")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(AppTheme.surfacePill, in: Capsule())
                                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

                if let feedbackMessage {
                    Section {
                        Text(feedbackMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Section {
                    VStack(spacing: 8) {
                        Picker("浏览方式", selection: $browseMode) {
                            ForEach(LocalBrowseMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            ForEach(LocalFormatFilter.allCases) { filter in
                                let selected = formatFilter == filter
                                Button {
                                    formatFilter = filter
                                } label: {
                                    Text(filter.rawValue)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))

                if browseMode == .albumWall {
                    let allLocal = (env.localLibraryManager.singleTracks
                        + env.localLibraryManager.folderTracksById.values.flatMap { $0 })
                        .filter { formatFilter.matches($0) }
                    let filteredLocal = sortOption.apply(to: allLocal, query: filterQuery)
                    let groups = LibraryGrouping.byAlbum(filteredLocal)
                    Section("本地唱片墙（\(groups.count) 张专辑）") {
                        if groups.isEmpty {
                            Text("暂无匹配专辑")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(groups) { group in
                                    NavigationLink {
                                        LocalTrackGroupDetailView(group: group)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkView(
                                                url: group.artworkURL,
                                                seed: group.title,
                                                cornerRadius: 16,
                                                icon: "opticaldisc",
                                                iconSize: 28
                                            )
                                            .aspectRatio(1, contentMode: .fit)
                                            .shadow(color: Color.black.opacity(0.12), radius: 8, y: 4)
                                            Text(group.title)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(group.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 6)
                            .listRowBackground(Color.clear)
                        }
                    }
                } else if browseMode == .albums || browseMode == .artists {
                    let allLocal = (env.localLibraryManager.singleTracks
                        + env.localLibraryManager.folderTracksById.values.flatMap { $0 })
                        .filter { formatFilter.matches($0) }
                    let filteredLocal = sortOption.apply(to: allLocal, query: filterQuery)
                    let groups = browseMode == .albums
                        ? LibraryGrouping.byAlbum(filteredLocal)
                        : LibraryGrouping.byArtist(filteredLocal)
                    Section(browseMode == .albums ? "专辑（\(groups.count)）" : "歌手（\(groups.count)）") {
                        if groups.isEmpty {
                            Text("暂无可分组的本地音频")
                                .font(.footnote)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(groups) { group in
                                NavigationLink {
                                    LocalTrackGroupDetailView(group: group)
                                } label: {
                                    HStack(spacing: 12) {
                                        ArtworkView(
                                            url: group.artworkURL,
                                            seed: group.title,
                                            cornerRadius: 10,
                                            icon: browseMode == .albums ? "opticaldisc" : "person.fill",
                                            iconSize: 16
                                        )
                                        .frame(width: 44, height: 44)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(group.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(group.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                } else {
                Section("已关联文件夹（实时同步）") {
                    if env.localLibraryManager.folders.isEmpty {
                        Text("点击右上角 + 关联「文件」App 或 iCloud Drive 中的音乐文件夹")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ForEach(env.localLibraryManager.folders, id: \.folderId) { folder in
                            NavigationLink {
                                LocalFolderBrowserView(
                                    folderId: folder.folderId,
                                    title: folder.name,
                                    subpath: nil
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .foregroundStyle(AppTheme.accentSecondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(folder.name)
                                            .font(.body)
                                            .foregroundStyle(AppTheme.textPrimary)
                                        let count = env.localLibraryManager.folderTracksById[folder.folderId]?.count ?? 0
                                        Text("\(count) 首音频")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                            .swipeActions {
                                Button("移除", role: .destructive) {
                                    try? env.localLibraryManager.removeFolder(id: folder.folderId)
                                }
                            }
                        }
                    }
                }

                Section("已导入单曲") {
                    let displayedSingles = sortOption.apply(
                        to: env.localLibraryManager.singleTracks.filter { formatFilter.matches($0) },
                        query: filterQuery
                    )
                    let visibleIds = Set(displayedSingles.map(\.id))
                    let allVisibleSelected = !visibleIds.isEmpty && visibleIds.isSubset(of: selectedIds)
                    let selectedSingles = displayedSingles.filter { selectedIds.contains($0.id) }
                    if env.localLibraryManager.singleTracks.isEmpty {
                        Text("支持 MP3 / M4A / AAC / FLAC / ALAC / WAV / AIFF")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else if displayedSingles.isEmpty {
                        Text("无匹配单曲")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        if isSelecting {
                            HStack(spacing: 10) {
                                Button(allVisibleSelected ? "取消全选" : "全选") {
                                    if allVisibleSelected {
                                        selectedIds.subtract(visibleIds)
                                    } else {
                                        selectedIds.formUnion(visibleIds)
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                Spacer()
                                Button("加入歌单") {
                                    showBatchPlaylistSheet = true
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(selectedSingles.isEmpty)
                                Button("移除", role: .destructive) {
                                    let idsToRemove = Set(selectedSingles.map(\.id))
                                    for id in idsToRemove {
                                        try? env.localLibraryManager.removeTrack(id: id)
                                    }
                                    selectedIds.subtract(idsToRemove)
                                    isSelecting = false
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(selectedSingles.isEmpty)
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        } else {
                            Button {
                                env.playerService.play(tracks: displayedSingles, startIndex: 0)
                            } label: {
                                Label("播放全部单曲（\(displayedSingles.count) 首）", systemImage: "play.fill")
                                    .foregroundStyle(AppTheme.accentSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }

                        ForEach(displayedSingles, id: \.id) { track in
                            Button {
                                if isSelecting {
                                    if selectedIds.contains(track.id) {
                                        selectedIds.remove(track.id)
                                    } else {
                                        selectedIds.insert(track.id)
                                    }
                                } else if let idx = displayedSingles.firstIndex(where: { $0.id == track.id }) {
                                    env.playerService.play(tracks: displayedSingles, startIndex: idx)
                                } else {
                                    env.playerService.play(tracks: [track], startIndex: 0)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    if isSelecting {
                                        Image(systemName: selectedIds.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedIds.contains(track.id) ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                    }
                                    TrackRowContent(
                                        track: track,
                                        isPlaying: env.playerService.currentTrack?.id == track.id
                                            && env.playerService.currentTrack?.sourceId == track.sourceId
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                Button {
                                    env.toggleFavorite(track)
                                } label: {
                                    Label(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏", systemImage: "heart")
                                }
                                Button {
                                    trackForPlaylist = track
                                } label: {
                                    Label("加入歌单", systemImage: "text.badge.plus")
                                }
                            }
                            .swipeActions {
                                Button("移除", role: .destructive) {
                                    try? env.localLibraryManager.removeTrack(id: track.id)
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
        .navigationTitle("本地音乐")
        .searchable(text: $filterQuery, prompt: "筛选本地单曲")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    ForEach(TrackSortOption.allCases) { option in
                        Button {
                            sortOption = option
                        } label: {
                            if sortOption == option {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }

                if !env.localLibraryManager.singleTracks.isEmpty {
                    Button(isSelecting ? "完成" : "管理") {
                        isSelecting.toggle()
                        if !isSelecting { selectedIds.removeAll() }
                    }
                }

                Button {
                    Task {
                        isRefreshing = true
                        await env.localLibraryManager.refreshFolders()
                        isRefreshing = false
                    }
                } label: {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }

                Menu {
                    Button {
                        presentPicker(.audioFiles)
                    } label: {
                        Label("导入音频文件", systemImage: "music.note")
                    }
                    Button {
                        presentPicker(.folder)
                    } label: {
                        Label("关联音乐文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        showWiFiTransfer = true
                    } label: {
                        Label("Wi-Fi 局域网传歌", systemImage: "wifi")
                    }
                    Divider()
                    Button {
                        showAutoPipelineSheet = true
                    } label: {
                        Label("全自动声学整理流水线", systemImage: "wand.and.stars")
                    }
                    Button {
                        showAutoScraperSheet = true
                    } label: {
                        Label("联网自动刮削封面与标签", systemImage: "sparkles.rectangle.stack")
                    }
                    Button {
                        showCueSheetPlayer = true
                    } label: {
                        Label("导入 .cue 整轨分轨", systemImage: "opticaldisc")
                    }
                    Button {
                        showFilenameTagSheet = true
                    } label: {
                        Label("文件名智能反推标签", systemImage: "wand.and.stars")
                    }
                    Button {
                        let moved = env.localLibraryManager.organizeSandboxFilesByArtistAlbum()
                        feedbackMessage = moved > 0
                            ? "已按「歌手/专辑」整理 \(moved) 首沙盒本地音频"
                            : "沙盒曲库已整齐（或均为外部关联文件夹）"
                    } label: {
                        Label("按 歌手/专辑 整理沙盒曲库", systemImage: "folder.badge.gearshape")
                    }
                    Button {
                        showLosslessTranscoder = true
                    } label: {
                        Label("无损转 AAC 瘦身", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    Button {
                        let res = env.localLibraryManager.auditAndCleanSingleTracks()
                        if res.removedMissing == 0 && res.removedDuplicates == 0 {
                            feedbackMessage = "检查完成，未发现失效或重复单曲"
                        } else {
                            feedbackMessage = "清理完成：失效 \(res.removedMissing) 首，重复 \(res.removedDuplicates) 首"
                        }
                    } label: {
                        Label("清理失效与重复单曲", systemImage: "sparkles")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showFilenameTagSheet) {
            BatchFilenameTagSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAutoScraperSheet) {
            LocalAutoScraperSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showAutoPipelineSheet) {
            LocalLibraryAutoPipelineSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showCueSheetPlayer) {
            LocalCueSheetPlayerView()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showLosslessTranscoder) {
            LosslessTranscodeSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .navigationDestination(isPresented: $showWiFiTransfer) {
            WiFiTransferView()
        }
        .task {
            if !env.localLibraryManager.folders.isEmpty && env.localLibraryManager.folderTracksById.isEmpty {
                await env.localLibraryManager.refreshFolders()
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .sheet(isPresented: $showBatchPlaylistSheet) {
            let batch = sortOption.apply(to: env.localLibraryManager.singleTracks, query: filterQuery)
                .filter { selectedIds.contains($0.id) }
            BatchAddToPlaylistSheet(tracks: batch)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func presentPicker(_ mode: LocalDocumentPickerMode) {
        DocumentPickerPresenter.shared.present(mode: mode) { urls in
            Task {
                switch mode {
                case .audioFiles:
                    await handleAudioImport(urls)
                case .folder:
                    await handleFolderImport(urls)
                case .pluginScripts, .pluginFolder, .backupJSON, .lrcFiles, .m3uFiles, .fontFiles:
                    break
                }
            }
        }
    }

    private func handleAudioImport(_ urls: [URL]) async {
        var imported = 0
        var errors: [String] = []
        for url in urls {
            do {
                _ = try await env.localLibraryManager.importFile(url: url)
                imported += 1
            } catch {
                errors.append("\(url.lastPathComponent)：\(LogRedactor.redact(error.localizedDescription))")
            }
        }
        if errors.isEmpty {
            feedbackMessage = "已导入 \(imported) 首本地音频"
        } else {
            feedbackMessage = "成功 \(imported) 首；失败：\(errors.joined(separator: "；"))"
        }
    }

    private func handleFolderImport(_ urls: [URL]) async {
        guard let folderURL = urls.first else { return }
        do {
            let record = try await env.localLibraryManager.importFolder(url: folderURL)
            let count = env.localLibraryManager.folderTracksById[record.folderId]?.count ?? 0
            feedbackMessage = "已关联文件夹「\(record.name)」，扫描到 \(count) 首音频"
        } catch {
            feedbackMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}

private struct LocalFolderBrowserView: View {
    @Environment(AppEnvironment.self) private var env
    let folderId: String
    let title: String
    let subpath: String?

    @State private var items: [BrowseItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var tracks: [Track] {
        items.compactMap {
            if case .track(let track) = $0 { return track }
            return nil
        }
    }

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL)
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.accentRose)
                        .listRowBackground(AppTheme.surfaceRow)
                }

                if !tracks.isEmpty {
                    Button {
                        env.playerService.play(tracks: tracks, startIndex: 0)
                    } label: {
                        Label("播放本目录全部（\(tracks.count) 首）", systemImage: "play.fill")
                            .foregroundStyle(AppTheme.accentSecondary)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                ForEach(items) { item in
                    switch item {
                    case .directory(_, let name, let path):
                        NavigationLink {
                            LocalFolderBrowserView(folderId: folderId, title: name, subpath: path)
                        } label: {
                            Label(name, systemImage: "folder")
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    case .track(let track):
                        Button {
                            if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } else {
                                env.playerService.play(tracks: [track], startIndex: 0)
                            }
                        } label: {
                            TrackRowContent(track: track)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(AppTheme.surfaceRow)
                        .contextMenu {
                            Button {
                                env.playerService.enqueueNext(track)
                            } label: {
                                Label("下一首播放", systemImage: "text.insert")
                            }
                            Button {
                                env.toggleFavorite(track)
                            } label: {
                                Label(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏", systemImage: "heart")
                            }
                        }
                    case .playlist:
                        EmptyView()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView("扫描中...")
            } else if !isLoading && items.isEmpty && errorMessage == nil {
                ContentUnavailableView("空目录", systemImage: "folder", description: Text("此目录下没有支持的音频文件"))
            }
        }
        .refreshable {
            await loadItems()
        }
        .task {
            if items.isEmpty {
                await loadItems()
            }
        }
    }

    private func loadItems() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            items = try await env.localLibraryManager.browseFolder(folderId: folderId, subpath: subpath)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}

private struct LocalTrackGroupDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let group: TrackGroup

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: group.artworkURL, artworkOpacity: 0.20)
            List {
                if !group.tracks.isEmpty {
                    Section {
                        Button {
                            env.playerService.play(tracks: group.tracks, startIndex: 0)
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("播放全部（\(group.tracks.count) 首）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                    }
                }
                Section {
                    ForEach(group.tracks, id: \.self) { track in
                        Button {
                            if let idx = group.tracks.firstIndex(where: { $0.id == track.id && $0.sourceId == track.sourceId }) {
                                env.playerService.play(tracks: group.tracks, startIndex: idx)
                            }
                        } label: {
                            TrackRowContent(
                                track: track,
                                isPlaying: env.playerService.currentTrack?.id == track.id
                                    && env.playerService.currentTrack?.sourceId == track.sourceId
                            )
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.large)
    }
}
