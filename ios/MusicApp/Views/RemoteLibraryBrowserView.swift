import MusicCore
import SwiftUI

struct RemoteLibraryBrowserView: View {
    @Environment(AppEnvironment.self) private var env
    let sourceId: String
    let title: String
    let path: String?

    @State private var items: [BrowseItem] = []
    @State private var isLoading = false
    @State private var isSyncingStars = false
    @State private var syncBanner: String?
    @State private var errorMessage: String?
    @State private var trackForPlaylist: Track?

    private var isOpenSubsonic: Bool {
        env.remoteLibraryManager.openSubsonicProvider(forSourceId: sourceId) != nil
    }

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
                if let syncBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppTheme.accentMint)
                        Text(syncBanner)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Button("关闭") { self.syncBanner = nil }
                            .font(.caption.weight(.semibold))
                    }
                    .listRowBackground(AppTheme.surfaceRowActive)
                }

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
                        Label("播放本页全部（\(tracks.count) 首）", systemImage: "play.fill")
                            .foregroundStyle(AppTheme.accentSecondary)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                ForEach(items) { item in
                    switch item {
                    case .playlist(let sheet):
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: sheet)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "music.note.list")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sheet.title)
                                        .font(.body)
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    if let count = sheet.worksNum {
                                        Text("\(count) 首")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                }
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    case .directory(_, let name, let nextPath):
                        NavigationLink {
                            RemoteLibraryBrowserView(sourceId: sourceId, title: name, path: nextPath)
                        } label: {
                            Label(name, systemImage: nextPath.hasPrefix("album:") ? "square.stack" : "folder")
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
                            TrackRowContent(
                                track: track,
                                isPlaying: env.playerService.currentTrack?.id == track.id
                                    && env.playerService.currentTrack?.sourceId == track.sourceId,
                                isDownloaded: env.downloadManager.isDownloaded(track)
                            )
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
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isOpenSubsonic && (path == nil || path?.isEmpty == true || path == "/") {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await performStarSync() }
                    } label: {
                        if isSyncingStars {
                            ProgressView()
                        } else {
                            Label("同步红心", systemImage: "arrow.triangle.2.circlepath.circle")
                        }
                    }
                    .disabled(isSyncingStars)
                }
            }
        }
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
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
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

    private func performStarSync() async {
        isSyncingStars = true
        errorMessage = nil
        defer { isSyncingStars = false }
        do {
            let result = try await env.syncOpenSubsonicStarred(sourceId: sourceId)
            if result.failed > 0 {
                syncBanner = "红心同步：拉取 \(result.pulled) 首，推送 \(result.pushed) 首，失败 \(result.failed) 首"
            } else {
                syncBanner = "红心双向同步完成：拉取 \(result.pulled) 首，推送 \(result.pushed) 首"
            }
        } catch {
            errorMessage = "红心同步失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }
}
