import MusicCore
import Observation
import SwiftUI
import UIKit

@Observable
@MainActor
final class PlaylistCoverStore {
    private let directory: URL
    private(set) var revision: Int = 0

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func coverURL(for playlistId: String) -> URL? {
        _ = revision
        let url = fileURL(for: playlistId)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func saveCover(imageData: Data, for playlistId: String) throws -> URL {
        guard let image = UIImage(data: imageData) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let resized = Self.downscale(image: image, maxDimension: 640)
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = fileURL(for: playlistId)
        try jpeg.write(to: dest, options: .atomic)
        revision &+= 1
        return dest
    }

    func removeCover(for playlistId: String) {
        let url = fileURL(for: playlistId)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
            revision &+= 1
        }
    }

    private func fileURL(for playlistId: String) -> URL {
        let safe = playlistId.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent("\(safe).jpg")
    }

    private static func downscale(image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

struct TrackInspectorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let activeQuality: AudioQuality?
    let activeResolverId: String?

    @State private var techInfo: AudioTechnicalInfo?
    @State private var isLoadingTech = true

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.18)

                List {
                    Section {
                        HStack(spacing: 14) {
                            ArtworkView(
                                url: track.artworkURL,
                                seed: "\(track.title)-\(track.artist)",
                                cornerRadius: 16,
                                iconSize: 28,
                                ambientShadow: true
                            )
                            .frame(width: 72, height: 72)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(track.title)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(track.artist)
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                                if let album = track.album, !album.isEmpty {
                                    Text(album)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("基础信息") {
                        infoRow("来源类型", value: sourceKindLabel(track.sourceKind))
                        if let platform = track.platformCode {
                            infoRow("平台标识", value: platform.code.uppercased())
                        }
                        if let resolverId = activeResolverId {
                            infoRow("播放解析器", value: resolverId)
                        }
                        if let quality = activeQuality {
                            infoRow("当前音质档位", value: quality.displayName)
                        }
                        if let duration = track.duration, duration > 0 {
                            infoRow("曲目时长", value: formatTime(duration))
                        }
                        infoRow("自定歌词", value: env.lyricOverrideStore.hasCustomLyric(for: track) ? "已关联本地 .lrc" : "未设置")
                    }

                    Section("音频技术参数") {
                        if isLoadingTech {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在读取音频参数...")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        } else if let info = techInfo {
                            if let codec = info.codec {
                                infoRow("编码格式", value: codec)
                            }
                            if let sr = info.sampleRateHz {
                                infoRow("采样率", value: String(format: "%.1f kHz", sr / 1000.0))
                            }
                            if let kbps = info.bitrateKbps {
                                infoRow("码率", value: "\(Int(kbps.rounded())) kbps")
                            }
                            if let ch = info.channelCount {
                                infoRow("声道", value: ch == 2 ? "立体声 (2 ch)" : (ch == 1 ? "单声道 (1 ch)" : "\(ch) ch"))
                            }
                            if let bytes = info.fileSizeBytes {
                                infoRow("文件大小", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            }
                        } else {
                            Text("当前为在线流式播放，离线下载或本地音频可展示完整码率与采样率参数。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("歌曲详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadTechnicalInfo()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .listRowBackground(AppTheme.surfaceRow)
    }

    private func loadTechnicalInfo() async {
        defer { isLoadingTech = false }
        let quality = activeQuality ?? env.playerService.preferredQuality
        if track.sourceKind == .local,
           let resolved = try? env.localLibraryManager.resolveLocalMediaSource(for: track) {
            techInfo = await AudioFileInfoReader.inspect(url: resolved.url)
            return
        }
        if let downloaded = env.downloadManager.localMediaSource(for: track) {
            techInfo = await AudioFileInfoReader.inspect(url: downloaded.url)
            return
        }
        if let cached = env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
            techInfo = await AudioFileInfoReader.inspect(url: cached.url)
            return
        }
    }

    private func sourceKindLabel(_ kind: SourceKind) -> String {
        switch kind {
        case .plugin: return "音源插件"
        case .local: return "本地文件"
        case .webdav: return "WebDAV"
        case .opensubsonic: return "OpenSubsonic"
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
