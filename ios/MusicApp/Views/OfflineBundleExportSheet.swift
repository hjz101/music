import MusicCore
import SwiftUI

struct OfflineBundleExportSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let initialPlaylistName: String?
    let initialTracks: [Track]?

    @State private var bundleName: String = ""
    @State private var selectedSourceKey: String = "favorites"
    @State private var includeLyrics = true
    @State private var includeCoverArt = true
    @State private var includeM3U8 = true
    @State private var zeroPadNumbers = true
    @State private var exportTask: Task<Void, Never>?
    private var isExporting: Bool { exportTask != nil }
    @State private var exportProgress: Double = 0
    @State private var exportResult: OfflineBundleExportResult?
    @State private var errorMessage: String?

    init(playlistName: String? = nil, tracks: [Track]? = nil) {
        self.initialPlaylistName = playlistName
        self.initialTracks = tracks
    }

    private var activeTracks: [Track] {
        if let initialTracks {
            return initialTracks
        }
        if selectedSourceKey == "favorites" {
            return env.libraryStore.favorites
        }
        if selectedSourceKey == "local" {
            return env.localLibraryManager.allTracks
        }
        if let playlist = env.libraryStore.playlists.first(where: { $0.playlistId == selectedSourceKey }) {
            return playlist.decodedTracks()
        }
        return env.libraryStore.favorites
    }

    private var readyOfflineCount: Int {
        activeTracks.filter { isTrackOfflineAvailable($0) }.count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if initialTracks == nil {
                        Section("选择导出曲库 / 歌单") {
                            Picker("来源", selection: $selectedSourceKey) {
                                Text("我喜欢（\(env.libraryStore.favorites.count) 首）").tag("favorites")
                                Text("本地音乐（\(env.localLibraryManager.allTracks.count) 首）").tag("local")
                                ForEach(env.libraryStore.playlists, id: \.playlistId) { pl in
                                    Text("歌单：\(pl.name)（\(pl.decodedTracks().count) 首）").tag(pl.playlistId)
                                }
                            }
                            .disabled(isExporting)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    Section {
                        TextField("离线包名称（用于文件夹与 .m3u8 命名）", text: $bundleName)
                            .listRowBackground(AppTheme.surfaceRow)

                        HStack {
                            Label("可离线打包音频", systemImage: "internaldrive.fill")
                                .font(.subheadline)
                            Spacer()
                            Text("\(readyOfflineCount) / \(activeTracks.count) 首")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(readyOfflineCount > 0 ? AppTheme.accentMint : AppTheme.accentRose)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle("包含同名 .lrc 歌词文件（适配车载与 Hi-Fi DAP）", isOn: $includeLyrics)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle("包含封面图片（cover.jpg 与分轨封面）", isOn: $includeCoverArt)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle("生成相对路径 #EXTM3U (.m3u8) 播放列表", isOn: $includeM3U8)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle("曲目文件名添加 01 - / 02 - 顺序编号", isOn: $zeroPadNumbers)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } header: {
                        Text("车载 U 盘 / 便携播放器 (DAP) 打包选项")
                    } footer: {
                        Text("仅打包本地或已下载的音频。单个 ZIP 须小于 4 GiB，大歌单请分批导出。")
                    }
                    .disabled(isExporting)

                    Section {
                        Button {
                            exportTask = Task { await runExport() }
                        } label: {
                            HStack {
                                Label(isExporting ? "正在打包 ZIP 离线包…" : "生成 ZIP + M3U8 + LRC 离线包", systemImage: "shippingbox.fill")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if isExporting {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .disabled(isExporting || readyOfflineCount == 0)
                        .listRowBackground(Color.clear)

                        if isExporting {
                            ProgressView(value: exportProgress)
                                .tint(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if let result = exportResult {
                        Section("导出成功") {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(result.zipURL.lastPathComponent)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    GlassBadge(
                                        text: ByteCountFormatter.string(fromByteCount: Int64(result.zipByteCount), countStyle: .file),
                                        tint: AppTheme.accentMint
                                    )
                                }

                                Text("已打包：音频 \(result.exportedAudioCount) 首 · 歌词 \(result.exportedLyricCount) 份 · 封面 \(result.exportedCoverCount) 张")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)

                                if !result.skippedTracks.isEmpty {
                                    Text("已跳过 \(result.skippedTracks.count) 首未下载或文件不可用的曲目。")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textTertiary)
                                }

                                ShareLink(item: result.zipURL) {
                                    Label("分享 / 存储到「文件」或拷贝到 U 盘", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentRose)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("车载 / DAP 离线导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isExporting ? "取消导出" : "关闭") {
                        if let exportTask { exportTask.cancel() } else { dismiss() }
                    }
                }
            }
            .onAppear {
                if bundleName.isEmpty {
                    bundleName = initialPlaylistName ?? defaultNameForSelection()
                }
            }
            .onDisappear {
                exportTask?.cancel()
                discardExport()
            }
            .onChange(of: selectedSourceKey) { _, _ in
                discardExport()
                errorMessage = nil
                if initialPlaylistName == nil {
                    bundleName = defaultNameForSelection()
                }
            }
        }
    }

    private func defaultNameForSelection() -> String {
        if selectedSourceKey == "favorites" { return "我喜欢-车载离线包" }
        if selectedSourceKey == "local" { return "本地曲库-DAP离线包" }
        if let pl = env.libraryStore.playlists.first(where: { $0.playlistId == selectedSourceKey }) {
            return pl.name
        }
        return "欣然离线音乐包"
    }

    private func isTrackOfflineAvailable(_ track: Track) -> Bool {
        if env.downloadManager.localMediaSource(for: track) != nil {
            return true
        }
        return track.sourceKind == .local
    }

    private func discardExport() {
        if let exportResult { try? FileManager.default.removeItem(at: exportResult.zipURL) }
        exportResult = nil
    }

    private func runExport() async {
        defer { exportTask = nil }
        let tracks = activeTracks
        discardExport()
        exportProgress = 0
        errorMessage = nil
        let cleanName = bundleName.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = OfflineBundleOptions(
            bundleName: cleanName.isEmpty ? "欣然车载离线包" : cleanName,
            includeLyrics: includeLyrics, includeCoverArt: includeCoverArt,
            includeM3U8: includeM3U8, zeroPadTrackNumbers: zeroPadNumbers
        )
        do {
            let session = try OfflineBundleExporter.Session(count: tracks.count, options: options)
            for (index, track) in tracks.enumerated() {
                try Task.checkCancellation()
                var lyric: String?
                if options.includeLyrics {
                    if let doc = env.lyricOverrideStore.loadLyric(for: track) {
                        lyric = OfflineBundleExporter.serializeLRC(from: doc, track: track)
                    } else {
                        lyric = env.lyricCacheStore.loadPayload(for: track)?.rawLyric
                    }
                }
                var cover: Data?
                if options.includeCoverArt, let url = track.artworkURL {
                    let cache = ArtworkImageCache.shared
                    let image = url.isFileURL ? await cache.loadImage(from: url, maxPixelSize: 600)
                                              : cache.cachedImage(for: url, maxPixelSize: 600)
                    cover = image?.jpegData(compressionQuality: 0.88)
                }
                func input(_ url: URL?) -> OfflineBundleTrackInput {
                    OfflineBundleTrackInput(track: track, audioFileURL: url, lrcText: lyric, coverData: cover)
                }
                if let downloaded = env.downloadManager.localMediaSource(for: track), downloaded.url.isFileURL {
                    try await session.append(input(downloaded.url))
                } else if track.sourceKind == .local {
                    do {
                        try await env.localLibraryManager.withTransientLocalURL(for: track) { url in
                            try await session.append(input(url))
                        }
                    } catch is LocalLibraryError {
                        try await session.append(input(nil))
                    }
                } else {
                    try await session.append(input(nil))
                }
                exportProgress = Double(index + 1) / Double(tracks.count)
            }
            let result = try await session.finish()
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: result.zipURL)
                return
            }
            exportResult = result
        } catch is CancellationError {
            exportProgress = 0
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
