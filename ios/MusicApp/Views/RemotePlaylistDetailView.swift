import MusicCore
import SwiftUI

struct RemotePlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let playlist: RemotePlaylist

    @State private var tracks: [Track] = []
    @State private var page = 0
    @State private var isEnd = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var savedBanner = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncImage(url: playlist.artworkURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.secondary.opacity(0.15))
                                Image(systemName: "music.note.list")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(playlist.title)
                            .font(.headline)
                            .lineLimit(2)
                        if let artist = playlist.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let desc = playlist.description, !desc.isEmpty {
                            Text(desc)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }

                if !tracks.isEmpty {
                    HStack(spacing: 12) {
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: 0)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            env.libraryStore.importPlaylist(name: playlist.title, tracks: tracks)
                            savedBanner = true
                        } label: {
                            Label(savedBanner ? "已保存到曲库" : "存为本地歌单", systemImage: savedBanner ? "checkmark" : "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("歌曲列表（\(tracks.count)）") {
                ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                    Button {
                        env.playerService.play(tracks: tracks, startIndex: idx)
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
                            Label(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏", systemImage: "heart")
                        }
                        Button {
                            env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                        } label: {
                            Label("离线下载", systemImage: "arrow.down.circle")
                        }
                    }
                }

                if !isEnd {
                    Button {
                        Task { await loadNextPage() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView()
                            } else {
                                Text("加载更多")
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
        .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
        .navigationTitle("歌单详情")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if tracks.isEmpty {
                await loadNextPage()
            }
        }
    }

    private func loadNextPage() async {
        guard !isLoading,
              let provider = env.pluginManager.catalogProvider(forPluginId: playlist.sourceId)
                ?? env.remoteLibraryManager.provider(forSourceId: playlist.sourceId) else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let targetPage = page + 1
        do {
            let detail = try await provider.fetchPlaylistDetail(sheet: playlist, page: targetPage)
            page = targetPage
            tracks.append(contentsOf: detail.tracks)
            isEnd = detail.isEnd || detail.tracks.isEmpty
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
