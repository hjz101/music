import MusicCore
import SwiftUI

struct SearchView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var query = ""
    @State private var selectedSourceId: String?
    @State private var results: [Track] = []
    @State private var page = 1
    @State private var isEnd = true
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var trackForPlaylist: Track?

    private var providers: [any MusicSourceProvider] {
        env.pluginManager.enabledCatalogProviders()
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
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(providers, id: \.sourceId) { provider in
                                let selected = activeProvider?.sourceId == provider.sourceId
                                Button {
                                    selectedSourceId = provider.sourceId
                                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        Task { await performSearch(reset: true) }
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
                        "尚未导入目录插件",
                        systemImage: "puzzlepiece.extension",
                        description: Text("请先到「源管理」导入至少一个 MusicFree 搜索插件（LX/QT 脚本用于解析高音质播放直链）")
                    )
                } else {
                    List {
                        if let errorMessage {
                            Text(errorMessage)
                                .foregroundStyle(.red)
                                .font(.footnote)
                        }

                        ForEach(Array(results.enumerated()), id: \.element.id) { idx, track in
                            Button {
                                env.playerService.play(tracks: results, startIndex: idx)
                            } label: {
                                TrackRowContent(track: track)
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
                            }
                        }

                        if !results.isEmpty && !isEnd {
                            Button {
                                Task { await performSearch(reset: false) }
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
                        if isSearching && results.isEmpty {
                            ProgressView("搜索中...")
                        }
                    }
                }
            }
            .navigationTitle("搜索")
            .searchable(text: $query, prompt: "搜索歌曲或歌手")
            .onSubmit(of: .search) {
                Task { await performSearch(reset: true) }
            }
            .sheet(item: $trackForPlaylist) { track in
                AddToPlaylistSheet(track: track)
                    .environment(env)
            }
        }
    }

    private func performSearch(reset: Bool) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let provider = activeProvider else { return }

        if reset {
            page = 1
            results = []
            isEnd = true
        } else {
            page += 1
        }
        errorMessage = nil
        isSearching = true
        defer { isSearching = false }

        do {
            let searchPage = try await provider.search(query: trimmed, page: page, type: .music)
            if reset {
                results = searchPage.tracks
            } else {
                results.append(contentsOf: searchPage.tracks)
            }
            isEnd = searchPage.isEnd
        } catch {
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
