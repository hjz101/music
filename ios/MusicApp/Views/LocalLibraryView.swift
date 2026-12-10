import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct LocalLibraryView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showAudioImporter = false
    @State private var showFolderImporter = false
    @State private var isRefreshing = false
    @State private var feedbackMessage: String?
    @State private var trackForPlaylist: Track?

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL)
            List {
                if let feedbackMessage {
                    Section {
                        Text(feedbackMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .listRowBackground(Color.white.opacity(0.75))
                }

                Section("已关联文件夹（实时同步）") {
                    if env.localLibraryManager.folders.isEmpty {
                        Text("点击右上角 + 关联「文件」App 或 iCloud Drive 中的音乐文件夹")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(Color.white.opacity(0.75))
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
                            .listRowBackground(Color.white.opacity(0.75))
                            .swipeActions {
                                Button("移除", role: .destructive) {
                                    try? env.localLibraryManager.removeFolder(id: folder.folderId)
                                }
                            }
                        }
                    }
                }

                Section("已导入单曲") {
                    if env.localLibraryManager.singleTracks.isEmpty {
                        Text("支持 MP3 / M4A / AAC / FLAC / ALAC / WAV / AIFF")
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(Color.white.opacity(0.75))
                    } else {
                        Button {
                            env.playerService.play(tracks: env.localLibraryManager.singleTracks, startIndex: 0)
                        } label: {
                            Label("播放全部单曲（\(env.localLibraryManager.singleTracks.count) 首）", systemImage: "play.fill")
                                .foregroundStyle(AppTheme.accentSecondary)
                        }
                        .listRowBackground(Color.white.opacity(0.75))
                        ForEach(env.localLibraryManager.singleTracks, id: \.id) { track in
                            Button {
                                if let idx = env.localLibraryManager.singleTracks.firstIndex(where: { $0.id == track.id }) {
                                    env.playerService.play(tracks: env.localLibraryManager.singleTracks, startIndex: idx)
                                } else {
                                    env.playerService.play(tracks: [track], startIndex: 0)
                                }
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.white.opacity(0.75))
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                Button {
                                    env.libraryStore.toggleFavorite(track)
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
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle("本地音乐")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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
                        showAudioImporter = true
                    } label: {
                        Label("导入音频文件", systemImage: "music.note")
                    }
                    Button {
                        showFolderImporter = true
                    } label: {
                        Label("关联音乐文件夹", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .background {
            Color.clear
                .fileImporter(
                    isPresented: $showAudioImporter,
                    allowedContentTypes: [.audio],
                    allowsMultipleSelection: true
                ) { result in
                    Task { await handleAudioImport(result) }
                }
            Color.clear
                .fileImporter(
                    isPresented: $showFolderImporter,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    Task { await handleFolderImport(result) }
                }
        }
        .task {
            if !env.localLibraryManager.folders.isEmpty && env.localLibraryManager.folderTracksById.isEmpty {
                await env.localLibraryManager.refreshFolders()
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track)
                .environment(env)
                .preferredColorScheme(.light)
        }
    }

    private func handleAudioImport(_ result: Result<[URL], Error>) async {
        switch result {
        case .failure(let error):
            feedbackMessage = LogRedactor.redact(error.localizedDescription)
        case .success(let urls):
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
    }

    private func handleFolderImport(_ result: Result<[URL], Error>) async {
        switch result {
        case .failure(let error):
            feedbackMessage = LogRedactor.redact(error.localizedDescription)
        case .success(let urls):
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
                        .listRowBackground(Color.white.opacity(0.75))
                }

                if !tracks.isEmpty {
                    Button {
                        env.playerService.play(tracks: tracks, startIndex: 0)
                    } label: {
                        Label("播放本目录全部（\(tracks.count) 首）", systemImage: "play.fill")
                            .foregroundStyle(AppTheme.accentSecondary)
                    }
                    .listRowBackground(Color.white.opacity(0.75))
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
                        .listRowBackground(Color.white.opacity(0.75))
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
                        .listRowBackground(Color.white.opacity(0.75))
                        .contextMenu {
                            Button {
                                env.playerService.enqueueNext(track)
                            } label: {
                                Label("下一首播放", systemImage: "text.insert")
                            }
                            Button {
                                env.libraryStore.toggleFavorite(track)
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
