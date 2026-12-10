import MusicCore
import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var query = ""
    @State private var searchMode: SearchType = .music
    @State private var selectedSourceId: String?
    @State private var trackResults: [Track] = []
    @State private var sheetResults: [RemotePlaylist] = []
    @State private var page = 1
    @State private var isEnd = true
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var trackForPlaylist: Track?
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGeneration: UInt64 = 0

    private var providers: [any MusicSourceProvider] {
        env.pluginManager.enabledCatalogProviders() + env.remoteLibraryManager.enabledSearchProviders()
    }

    private var activeProvider: (any MusicSourceProvider)? {
        if let id = selectedSourceId, let match = providers.first(where: { $0.sourceId == id }) {
            return match
        }
        return providers.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !providers.isEmpty {
                    Picker("搜索类型", selection: $searchMode) {
                        Text("单曲").tag(SearchType.music)
                        Text("歌单").tag(SearchType.sheet)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .onChange(of: searchMode) { _, _ in
                        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            startSearch(reset: true)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(providers, id: \.sourceId) { provider in
                                let selected = activeProvider?.sourceId == provider.sourceId
                                Button {
                                    selectedSourceId = provider.sourceId
                                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        startSearch(reset: true)
                                    }
                                } label: {
                                    Text(provider.displayName)
                                        .font(.subheadline.weight(selected ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(selected ? Color.accentColor : Color.secondary.opacity(0.15))
                                        .foregroundStyle(selected ? Color.white : Color.primary)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                }

                if providers.isEmpty {
                    ContentUnavailableView(
                        "尚未配置可搜索源",
                        systemImage: "puzzlepiece.extension",
                        description: Text("请先到「源管理」导入 MusicFree 搜索插件，或添加 OpenSubsonic 远端曲库")
                    )
                } else {
                    List {
                        if let errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                                .font(.footnote)
                        }

                        if searchMode == .music {
                            ForEach(Array(trackResults.enumerated()), id: \.offset) { idx, track in
                                Button {
                                    env.playerService.play(tracks: trackResults, startIndex: idx)
                                } label: {
                                    HStack {
                                        TrackRowContent(track: track)
                                        if env.downloadManager.isDownloaded(track) {
                                            Image(systemName: "arrow.down.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.green)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        env.playerService.enqueueNext(track)
                                    } label: {
                                        Label("下一首播放", systemImage: "text.insert")
                                    }
                                    Button {
                                        env.libraryStore.toggleFavorite(track)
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
                            }
                        } else {
                            ForEach(Array(sheetResults.enumerated()), id: \.offset) { _, sheet in
                                NavigationLink {
                                    RemotePlaylistDetailView(playlist: sheet)
                                } label: {
                                    HStack(spacing: 12) {
                                        AsyncImage(url: sheet.artworkURL) { phase in
                                            if let image = phase.image {
                                                image.resizable().scaledToFill()
                                            } else {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .fill(Color.secondary.opacity(0.15))
                                                    Image(systemName: "music.note.list")
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                        .frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(sheet.title)
                                                .font(.body)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                if let artist = sheet.artist, !artist.isEmpty {
                                                    Text(artist)
                                                }
                                                if let count = sheet.worksNum {
                                                    Text("· \(count) 首")
                                                }
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }

                        let hasItems = searchMode == .music ? !trackResults.isEmpty : !sheetResults.isEmpty
                        if hasItems && !isEnd {
                            Button {
                                startSearch(reset: false)
                            } label: {
                                HStack {
                                    Spacer()
                                    if isSearching {
                                        ProgressView()
                                    } else {
                                        Text("加载更多")
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
                    .overlay {
                        let empty = searchMode == .music ? trackResults.isEmpty : sheetResults.isEmpty
                        if isSearching && empty {
                            ProgressView("搜索中...")
                        }
                    }
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: searchMode == .music ? "搜索歌曲或歌手" : "搜索平台公开歌单")
            .onSubmit(of: .search) {
                startSearch(reset: true)
            }
            .sheet(item: $trackForPlaylist) { track in
                AddToPlaylistSheet(track: track)
                    .environment(env)
            }
        }
    }

    private func startSearch(reset: Bool) {
        searchTask?.cancel()
        searchGeneration &+= 1
        let gen = searchGeneration
        let mode = searchMode
        searchTask = Task {
            await performSearch(reset: reset, mode: mode, generation: gen)
        }
    }

    private func performSearch(reset: Bool, mode: SearchType, generation: UInt64) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let provider = activeProvider else { return }

        let targetPage = reset ? 1 : page + 1
        if reset {
            if mode == .music { trackResults = [] } else { sheetResults = [] }
            isEnd = true
        }
        errorMessage = nil
        isSearching = true
        defer {
            if searchGeneration == generation {
                isSearching = false
            }
        }

        do {
            if mode == .music {
                let searchPage = try await provider.search(query: trimmed, page: targetPage, type: .music)
                guard !Task.isCancelled, searchGeneration == generation else { return }
                page = targetPage
                if reset { trackResults = searchPage.tracks } else { trackResults.append(contentsOf: searchPage.tracks) }
                isEnd = searchPage.isEnd
            } else {
                let sheets = try await provider.searchSheets(query: trimmed, page: targetPage)
                guard !Task.isCancelled, searchGeneration == generation else { return }
                page = targetPage
                if reset { sheetResults = sheets.playlists } else { sheetResults.append(contentsOf: sheets.playlists) }
                isEnd = sheets.isEnd
            }
        } catch is CancellationError {
            return
        } catch {
            guard searchGeneration == generation else { return }
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}

private struct AddToPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let track: Track

    var body: some View {
        NavigationStack {
            List {
                if env.libraryStore.playlists.isEmpty {
                    ContentUnavailableView("暂无歌单", systemImage: "music.note.list", description: Text("请先在曲库中新建歌单"))
                } else {
                    ForEach(env.libraryStore.playlists, id: \.playlistId) { playlist in
                        Button(playlist.name) {
                            env.libraryStore.addTrack(track, toPlaylist: playlist.playlistId)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("加入歌单")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
