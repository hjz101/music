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
        ZStack {
            AuroraBackground(artworkURL: playlist.artworkURL, artworkIntensity: 0.34)
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            url: playlist.artworkURL,
                            seed: playlist.title,
                            cornerRadius: 14,
                            icon: "music.note.list",
                            iconSize: 28
                        )
                        .frame(width: 78, height: 78)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(playlist.title)
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(2)
                            if let artist = playlist.artist, !artist.isEmpty {
                                Text(artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            if let desc = playlist.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textTertiary)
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
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(AppTheme.primaryGradient, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                env.libraryStore.importPlaylist(name: playlist.title, tracks: tracks)
                                savedBanner = true
                            } label: {
                                Label(savedBanner ? "已保存" : "存为本地歌单", systemImage: savedBanner ? "checkmark" : "square.and.arrow.down")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.1), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .listRowBackground(Color.white.opacity(0.06))

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }

                Section("歌曲列表（\(tracks.count)）") {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: idx)
                        } label: {
                            TrackRowContent(
                                track: track,
                                isPlaying: env.playerService.currentTrack?.id == track.id
                                    && env.playerService.currentTrack?.sourceId == track.sourceId,
                                isDownloaded: env.downloadManager.isDownloaded(track)
                            )
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.white.opacity(0.06))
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
                                    ProgressView().tint(AppTheme.textPrimary)
                                } else {
                                    Text("加载更多")
                                        .foregroundStyle(AppTheme.accentSecondary)
                                }
                                Spacer()
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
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
