import SwiftUI
import AVFoundation
import MusicCore

struct ClipExportSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let lyrics: LyricDocument?

    @State private var startSeconds: Double = 0
    @State private var clipLength: Double = 30
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var exportedURL: URL?
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var totalDuration: Double {
        max(15, env.playerService.duration > 1 ? env.playerService.duration : (track.duration ?? 180))
    }

    private var endSeconds: Double {
        min(totalDuration, startSeconds + clipLength)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        HStack(spacing: 12) {
                            ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 12)
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 18)

                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("裁剪区间")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Text("\(formatTime(startSeconds)) — \(formatTime(endSeconds))（\(Int(endSeconds - startSeconds)) 秒）")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("起始时间：\(formatTime(startSeconds))")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                Slider(
                                    value: $startSeconds,
                                    in: 0...max(1, totalDuration - 5),
                                    step: 1
                                )
                                .tint(AppTheme.accentPrimary)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("片段时长")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                Picker("时长", selection: $clipLength) {
                                    Text("15 秒").tag(15.0)
                                    Text("30 秒").tag(30.0)
                                    Text("40 秒（铃声上限）").tag(40.0)
                                }
                                .pickerStyle(.segmented)
                            }

                            Button {
                                env.playerService.seek(to: startSeconds)
                                if env.playerService.status == .paused {
                                    env.playerService.togglePlayPause()
                                }
                            } label: {
                                Label("试听所选起点", systemImage: "play.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(AppTheme.surfaceRow, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(16)
                        .glassCard(cornerRadius: 20)
                        .disabled(isExporting)

                        VStack(spacing: 10) {
                            Button {
                                runExport(mode: .ringtone)
                            } label: {
                                Label("导出 iPhone 铃声（.m4r）", systemImage: "bell.and.waves.left.and.right.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentInkForeground)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(AppTheme.accentInk, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(isExporting)

                            Button {
                                runExport(mode: .audioM4A)
                            } label: {
                                Label("导出音频片段（.m4a）", systemImage: "scissors")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(isExporting)

                            Button {
                                runExport(mode: .lyricVideo)
                            } label: {
                                Label("生成滚动歌词竖屏视频（.mp4）", systemImage: "film.stack")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(AppTheme.accentPrimary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .disabled(isExporting)
                        }

                        if isExporting {
                            VStack(spacing: 8) {
                                ProgressView(value: exportProgress > 0 ? exportProgress : nil)
                                    .tint(AppTheme.accentPrimary)
                                Text(exportProgress > 0 ? "正在渲染导出 \(Int(exportProgress * 100))%..." : "正在准备音源并裁剪...")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(14)
                            .glassCard(cornerRadius: 16)
                        }

                        if let exportedURL {
                            VStack(spacing: 10) {
                                if let statusMessage {
                                    Text(statusMessage)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentMint)
                                }
                                ShareLink(item: exportedURL) {
                                    Label("分享 / 存储到「文件」或「车库乐队」", systemImage: "square.and.arrow.up")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(14)
                            .glassCard(cornerRadius: 16)
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentRose)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Text("提示：导出的 .m4r 铃声可通过「共享 → 拷贝到车库乐队」设为 iPhone 来电铃声；在线歌曲需已缓存或支持直链拉取。")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("片段裁剪与视频分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                let cur = env.playerService.currentTime
                startSeconds = min(max(0, floor(cur)), max(0, totalDuration - 15))
            }
        }
    }

    private enum ExportMode {
        case ringtone
        case audioM4A
        case lyricVideo
    }

    private func runExport(mode: ExportMode) {
        isExporting = true
        exportProgress = 0
        errorMessage = nil
        statusMessage = nil
        exportedURL = nil

        let start = startSeconds
        let end = endSeconds
        Task {
            defer { isExporting = false }
            do {
                exportedURL = try await withAudioFileForExport { url in
                    switch mode {
                    case .ringtone, .audioM4A:
                        return try await ClipAndVideoExportService.exportAudioClip(
                            from: url, title: track.title, startTime: start, endTime: end,
                            asRingtone: mode == .ringtone
                        )
                    case .lyricVideo:
                        let image = await loadArtworkUIImage()
                        let accent = env.artworkPaletteStore.activePalette?.primary.swiftUIColor ?? env.skinTheme.primaryColor
                        return try await ClipAndVideoExportService.exportLyricVideo(
                            audioURL: url, track: track, artwork: image, lyrics: lyrics,
                            startTime: start, endTime: end, accentColor: UIColor(accent),
                            onProgress: { exportProgress = $0 }
                        )
                    }
                }
                if let name = exportedURL?.lastPathComponent {
                    switch mode {
                    case .ringtone: statusMessage = "铃声片段已就绪：\(name)"
                    case .audioM4A: statusMessage = "音频片段已就绪：\(name)"
                    case .lyricVideo: statusMessage = "竖屏歌词视频已生成：\(name)"
                    }
                }
            } catch {
                errorMessage = LogRedactor.redact(error.localizedDescription)
            }
        }
    }

    private func withAudioFileForExport(_ export: (URL) async throws -> URL) async throws -> URL {
        if track.sourceKind == .local {
            return try await env.localLibraryManager.withTransientLocalURL(for: track, downloadIfNeeded: true, export)
        }
        if let downloaded = env.downloadManager.localMediaSource(for: track)?.url {
            return try await export(downloaded)
        }
        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        if let cached = env.streamCacheManager.completeCachedSource(for: track, quality: quality)?.url {
            return try await export(cached)
        }
        // Fallback: resolve online stream URL and download to temp file for AVAssetExportSession
        let origin = env.pluginManager.enabledCatalogProviders().first(where: { $0.sourceId == track.sourceId })
        let resolvers = env.pluginManager.enabledMediaResolvers()
        let resolver = PlaybackResolver(preferExternalResolvers: true)
        let resolved = try await resolver.resolve(
            track: track,
            preferredQuality: quality,
            resolvers: resolvers,
            originProvider: origin,
            preferredResolverId: env.playerService.preferredResolverId
        )
        if resolved.isLocalFile {
            return try await export(resolved.url)
        }
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        var req = URLRequest(url: resolved.url)
        for (k, v) in resolved.headers { req.setValue(v, forHTTPHeaderField: k) }
        let (tmpFile, resp) = try await URLSession.shared.download(for: req)
        defer { try? FileManager.default.removeItem(at: tmpFile) }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClipExportError.exportFailed("音源下载失败（HTTP \(http.statusCode)）")
        }
        let ext = resolved.url.pathExtension.isEmpty ? "m4a" : resolved.url.pathExtension
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("clip-src-\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: tmpFile, to: dest)
        defer { try? FileManager.default.removeItem(at: dest) }
        return try await export(dest)
    }

    private func loadArtworkUIImage() async -> UIImage? {
        guard let url = track.artworkURL else { return nil }
        if url.isFileURL {
            return UIImage(contentsOfFile: url.path)
        }
        guard !AppExperienceModesStore.isOffline else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return UIImage(data: data)
    }

    private func formatTime(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
