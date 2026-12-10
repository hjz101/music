import MusicCore
import SwiftUI

struct RemoteLibraryBrowserView: View {
    @Environment(AppEnvironment.self) private var env
    let sourceId: String
    let title: String
    let path: String?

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
        List {
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if !tracks.isEmpty {
                Button {
                    env.playerService.play(tracks: tracks, startIndex: 0)
                } label: {
                    Label("播放本页全部（\(tracks.count) 首）", systemImage: "play.fill")
                }
            }

            ForEach(items) { item in
                switch item {
                case .playlist(let sheet):
                    NavigationLink {
                        RemotePlaylistDetailView(playlist: sheet)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "music.note.list")
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sheet.title)
                                    .font(.body)
                                    .lineLimit(1)
                                if let count = sheet.worksNum {
                                    Text("\(count) 首")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                case .directory(_, let name, let nextPath):
                    NavigationLink {
                        RemoteLibraryBrowserView(sourceId: sourceId, title: name, path: nextPath)
                    } label: {
                        Label(name, systemImage: nextPath.hasPrefix("album:") ? "square.stack" : "folder")
                    }
                case .track(let track):
                    Button {
                        if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
                            env.playerService.play(tracks: tracks, startIndex: idx)
                        } else {
                            env.playerService.play(tracks: [track], startIndex: 0)
                        }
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
                            Label(env.libraryStore.isFavorite(track) ? "取消收藏" : "收藏", systemImage: "heart")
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
            }
        }
        .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView("加载远端曲库...")
            } else if !isLoading && items.isEmpty && errorMessage == nil {
                ContentUnavailableView("暂无内容", systemImage: "externaldrive.connected.to.line.below", description: Text("该目录下未找到音频或歌单"))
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
        guard let provider = env.remoteLibraryManager.provider(forSourceId: sourceId) else {
            errorMessage = "未找到该远端曲库配置"
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            items = try await provider.browse(path: path)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
