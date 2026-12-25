import MediaPlayer
import MusicCore
import SwiftUI

/// Liquid Glass browser for DRM-free local songs bridged from iOS System Music (`MPMediaLibrary`).
struct SystemMusicLibraryView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var service = SystemMusicLibraryService.shared
    @State private var searchQuery = ""
    @State private var trackForPlaylist: Track?
    @State private var feedbackMessage: String?

    private var filteredTracks: [Track] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return service.tracks }
        return service.tracks.filter { track in
            track.title.localizedCaseInsensitiveContains(trimmed)
                || track.artist.localizedCaseInsensitiveContains(trimmed)
                || (track.album?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL)

            List {
                if !service.isAuthorized {
                    permissionSection
                } else {
                    statsAndActionsSection
                    tracksSection
                }

                if let feedbackMessage {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.accentPrimary)
                            Text(feedbackMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Button("关闭") {
                                self.feedbackMessage = nil
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .listRowBackground(AppTheme.surfaceRowActive)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .listStyle(.insetGrouped)
        }
        .navigationTitle("系统音乐资料库")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchQuery, prompt: "搜索系统音乐歌名、歌手或专辑")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task {
                        if service.isAuthorized {
                            await service.scanLibrary()
                        } else {
                            await service.requestAuthorizationAndScan()
                        }
                    }
                } label: {
                    if service.isScanning {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("同步系统音乐", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(service.isScanning)
            }
        }
        .task {
            service.refreshAuthorizationStatus()
            if service.isAuthorized && service.tracks.isEmpty && !service.isScanning {
                await service.scanLibrary()
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
    }

    private var permissionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppTheme.primaryGradient)
                            .frame(width: 48, height: 48)
                        Image(systemName: "music.note.house.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("桥接系统「音乐」本地曲库")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("支持读取通过 Finder / iTunes 同步的无 DRM 本地音频")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }

                if let statusMessage = service.statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if service.needsSystemSettingsRedirect {
                    Button {
                        service.openSystemSettings()
                    } label: {
                        Label("前往系统设置开启权限", systemImage: "gearshape.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                } else {
                    Button {
                        Task {
                            await service.requestAuthorizationAndScan()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if service.isScanning {
                                ProgressView()
                                    .tint(AppTheme.accentInkForeground)
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "checkmark.shield.fill")
                            }
                            Text(service.isScanning ? "正在扫描…" : "授权并读取系统音乐")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .disabled(service.isScanning)
                }

                if service.isSimulatorEnvironment {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(AppTheme.accentSecondary)
                        Text("提示：iOS 模拟器不包含系统音乐同步文件，真机授权后将自动列出无 DRM 本地歌曲。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
            .padding(16)
            .glassCard(cornerRadius: 22, fillOpacity: 0.62)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    private var statsAndActionsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "opticaldisc.fill")
                        .font(.title3)
                        .foregroundStyle(AppTheme.accentPrimary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.summaryBannerText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let lastSyncedAt = service.lastSyncedAt {
                            Text("上次同步：\(lastSyncedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                        }

                        if let statusMessage = service.statusMessage {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 4)
                }

                HStack(spacing: 10) {
                    Button {
                        playAll(shuffled: false)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .disabled(filteredTracks.isEmpty)

                    Button {
                        playAll(shuffled: true)
                    } label: {
                        Label("随机播放", systemImage: "shuffle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .disabled(filteredTracks.isEmpty)
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20, fillOpacity: 0.62)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    @ViewBuilder
    private var tracksSection: some View {
        let items = filteredTracks
        Section("可播放歌曲（\(items.count)）") {
            if service.isScanning && service.tracks.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描系统音乐资料库…")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.vertical, 12)
                .listRowBackground(AppTheme.surfaceRow)
            } else if items.isEmpty {
                ContentUnavailableView(
                    searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "暂无无 DRM 本地歌曲"
                        : "未找到匹配曲目",
                    systemImage: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "music.note.list"
                        : "magnifyingglass",
                    description: Text(
                        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "仅支持播放已下载到本地且无 DRM 保护的系统音乐文件"
                            : "请尝试其他歌名、歌手或专辑关键词"
                    )
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                    let isPlaying = env.playerService.currentTrack?.id == track.id
                    let isFavorite = env.libraryStore.isFavorite(track)

                    HStack(spacing: 10) {
                        Button {
                            env.playerService.play(tracks: items, startIndex: index)
                        } label: {
                            TrackRowContent(
                                track: track,
                                isPlaying: isPlaying,
                                isDownloaded: false
                            )
                        }
                        .buttonStyle(.plain)

                        Menu {
                            Button {
                                env.playerService.play(tracks: items, startIndex: index)
                            } label: {
                                Label("立即播放", systemImage: "play.fill")
                            }

                            Button {
                                env.playerService.enqueueNext(track)
                                feedbackMessage = "已将「\(track.title)」加入下一首播放"
                            } label: {
                                Label("下一首播放", systemImage: "text.insert")
                            }

                            Button {
                                env.toggleFavorite(track)
                            } label: {
                                Label(
                                    isFavorite ? "取消喜欢" : "添加到我喜欢",
                                    systemImage: isFavorite ? "heart.slash" : "heart"
                                )
                            }

                            Button {
                                trackForPlaylist = track
                            } label: {
                                Label("加入歌单", systemImage: "text.badge.plus")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(isPlaying ? AppTheme.surfaceRowActive : AppTheme.surfaceRow)
                    .contextMenu {
                        Button {
                            env.playerService.play(tracks: items, startIndex: index)
                        } label: {
                            Label("立即播放", systemImage: "play.fill")
                        }

                        Button {
                            env.playerService.enqueueNext(track)
                            feedbackMessage = "已将「\(track.title)」加入下一首播放"
                        } label: {
                            Label("下一首播放", systemImage: "text.insert")
                        }

                        Button {
                            env.toggleFavorite(track)
                        } label: {
                            Label(
                                isFavorite ? "取消喜欢" : "添加到我喜欢",
                                systemImage: isFavorite ? "heart.slash" : "heart"
                            )
                        }

                        Button {
                            trackForPlaylist = track
                        } label: {
                            Label("加入歌单", systemImage: "text.badge.plus")
                        }
                    }
                }
            }
        }
    }

    private func playAll(shuffled: Bool) {
        let items = filteredTracks
        guard !items.isEmpty else { return }
        if shuffled {
            env.playerService.play(tracks: items.shuffled(), startIndex: 0)
        } else {
            env.playerService.play(tracks: items, startIndex: 0)
        }
    }
}
