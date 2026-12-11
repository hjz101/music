import CryptoKit
import MusicCore
import Observation
import PhotosUI
import SwiftUI
import UIKit

@Observable
@MainActor
final class PlaylistCoverStore {
    private let directory: URL
    private(set) var revision: Int = 0
    private var cachedURLByPlaylistId: [String: URL] = [:]

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func coverURL(for playlistId: String) -> URL? {
        _ = revision
        if let cached = cachedURLByPlaylistId[playlistId],
           FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        let prefix = Self.hashedPrefix(for: playlistId)
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
           let match = files.first(where: { $0.lastPathComponent.hasPrefix(prefix + "-") && $0.pathExtension == "jpg" }) {
            cachedURLByPlaylistId[playlistId] = match
            return match
        }
        return nil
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
        let prefix = Self.hashedPrefix(for: playlistId)
        let dest = directory.appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8)).jpg")
        try jpeg.write(to: dest, options: .atomic)

        // Remove superseded cover files for this playlist so every update yields a fresh URL.
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix(prefix + "-") && file != dest {
                try? FileManager.default.removeItem(at: file)
            }
        }
        cachedURLByPlaylistId[playlistId] = dest
        revision &+= 1
        return dest
    }

    func removeCover(for playlistId: String) {
        let prefix = Self.hashedPrefix(for: playlistId)
        cachedURLByPlaylistId.removeValue(forKey: playlistId)
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            var removedAny = false
            for file in files where file.lastPathComponent.hasPrefix(prefix + "-") {
                try? FileManager.default.removeItem(at: file)
                removedAny = true
            }
            if removedAny {
                revision &+= 1
            }
        }
    }

    private static func hashedPrefix(for playlistId: String) -> String {
        let digest = SHA256.hash(data: Data(playlistId.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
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

    @State private var displayedTrack: Track?
    @State private var techInfo: AudioTechnicalInfo?
    @State private var isLoadingTech = true
    @State private var showMetadataEditor = false

    private var activeTrack: Track {
        displayedTrack ?? track
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: activeTrack.artworkURL, artworkOpacity: 0.18)

                List {
                    Section {
                        HStack(spacing: 14) {
                            ArtworkView(
                                url: activeTrack.artworkURL,
                                seed: "\(activeTrack.title)-\(activeTrack.artist)",
                                cornerRadius: 16,
                                iconSize: 28,
                                ambientShadow: true
                            )
                            .frame(width: 72, height: 72)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(activeTrack.title)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(activeTrack.artist)
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textSecondary)
                                if let album = activeTrack.album, !album.isEmpty {
                                    Text(album)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)

                        if activeTrack.sourceKind == .local {
                            Button {
                                showMetadataEditor = true
                            } label: {
                                HStack {
                                    Label("编辑本地标签与封面", systemImage: "square.and.pencil")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Spacer()
                                    if env.localMetadataOverrideStore.hasOverride(for: activeTrack) {
                                        Text("已自定义")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(AppTheme.accentMint)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.bold())
                                        .foregroundStyle(AppTheme.textTertiary)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                        if EntityDetailAggregator.isMeaningfulName(activeTrack.artist) {
                            NavigationLink {
                                EntityDetailView(
                                    query: MusicEntityQuery(
                                        kind: .artist,
                                        name: EntityDetailAggregator.primaryArtistName(from: activeTrack.artist),
                                        artworkURL: activeTrack.artworkURL
                                    )
                                )
                            } label: {
                                Label("查看歌手「\(EntityDetailAggregator.primaryArtistName(from: activeTrack.artist))」", systemImage: "person.wave.2")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }

                        if let album = activeTrack.album, EntityDetailAggregator.isMeaningfulName(album) {
                            NavigationLink {
                                EntityDetailView(
                                    query: MusicEntityQuery(
                                        kind: .album,
                                        name: album,
                                        secondaryArtist: EntityDetailAggregator.primaryArtistName(from: activeTrack.artist),
                                        artworkURL: activeTrack.artworkURL
                                    )
                                )
                            } label: {
                                Label("查看专辑《\(album)》", systemImage: "opticaldisc")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.textPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    Section("基础信息") {
                        infoRow("来源类型", value: sourceKindLabel(activeTrack.sourceKind))
                        if let platform = activeTrack.platformCode {
                            infoRow("平台标识", value: platform.code.uppercased())
                        }
                        if let resolverId = activeResolverId {
                            infoRow("播放解析器", value: resolverId)
                        }
                        if let quality = activeQuality {
                            infoRow("当前音质档位", value: quality.displayName)
                        }
                        if let duration = activeTrack.duration, duration > 0 {
                            infoRow("曲目时长", value: formatTime(duration))
                        }
                        infoRow("自定歌词", value: env.lyricOverrideStore.hasCustomLyric(for: activeTrack) ? "已关联本地 .lrc" : "未设置")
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
                displayedTrack = env.localMetadataOverrideStore.applyOverride(to: env.localLibraryManager.baseTrack(for: track))
                await loadTechnicalInfo()
            }
            .sheet(isPresented: $showMetadataEditor) {
                LocalTrackMetadataEditorSheet(track: activeTrack) { updated in
                    displayedTrack = updated
                }
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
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
        if track.sourceKind == .local {
            techInfo = await env.localLibraryManager.inspectAudioInfo(for: track)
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

struct LocalTrackMetadataEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let onSaved: (Track) -> Void

    @State private var titleText: String = ""
    @State private var artistText: String = ""
    @State private var albumText: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pickedCoverData: Data?
    @State private var pickedPreviewImage: UIImage?
    @State private var clearCustomCover = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.16)

                Form {
                    Section("封面图片（仅本地覆盖，不修改原音频文件）") {
                        HStack(spacing: 14) {
                            Group {
                                if let pickedPreviewImage {
                                    Image(uiImage: pickedPreviewImage)
                                        .resizable()
                                        .scaledToFill()
                                } else if clearCustomCover {
                                    ArtworkView(
                                        url: env.localLibraryManager.baseTrack(for: track).artworkURL,
                                        seed: "\(titleText)-\(artistText)",
                                        cornerRadius: 14,
                                        iconSize: 26
                                    )
                                } else {
                                    ArtworkView(
                                        url: track.artworkURL,
                                        seed: "\(titleText)-\(artistText)",
                                        cornerRadius: 14,
                                        iconSize: 26
                                    )
                                }
                            }
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                            VStack(alignment: .leading, spacing: 8) {
                                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                    Label("从相册选择封面", systemImage: "photo.on.rectangle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                                if pickedPreviewImage != nil || env.localMetadataOverrideStore.override(for: track)?.artworkFileName != nil {
                                    Button("移除自定义封面", role: .destructive) {
                                        pickedPreviewImage = nil
                                        pickedCoverData = nil
                                        clearCustomCover = true
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("歌曲信息") {
                        TextField("曲名", text: $titleText)
                            .listRowBackground(AppTheme.surfaceRow)
                        TextField("歌手", text: $artistText)
                            .listRowBackground(AppTheme.surfaceRow)
                        TextField("专辑（可选）", text: $albumText)
                            .listRowBackground(AppTheme.surfaceRow)
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if env.localMetadataOverrideStore.hasOverride(for: track) {
                        Section {
                            Button("还原默认内嵌标签与封面", role: .destructive) {
                                restoreDefaults()
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("编辑本地标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveChanges()
                    }
                    .fontWeight(.semibold)
                    .disabled(titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                let current = env.localMetadataOverrideStore.applyOverride(to: env.localLibraryManager.baseTrack(for: track))
                titleText = current.title
                artistText = current.artist
                albumText = current.album ?? ""
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let raw = try? await newItem.loadTransferable(type: Data.self),
                       let prepared = Self.downscaledJPEG(from: raw, maxDimension: 600) {
                        await MainActor.run {
                            pickedCoverData = prepared.data
                            pickedPreviewImage = prepared.image
                            clearCustomCover = false
                        }
                    } else {
                        await MainActor.run {
                            errorMessage = "无法读取所选图片，请尝试其他照片。"
                        }
                    }
                }
            }
        }
    }

    private func saveChanges() {
        let base = env.localLibraryManager.baseTrack(for: track)
        let cleanTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artistText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = albumText.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            _ = try env.localMetadataOverrideStore.saveOverride(
                title: cleanTitle == base.title ? nil : cleanTitle,
                artist: cleanArtist == base.artist ? nil : (cleanArtist.isEmpty ? nil : cleanArtist),
                album: cleanAlbum == (base.album ?? "") ? nil : (cleanAlbum.isEmpty ? nil : cleanAlbum),
                artworkJPEGData: pickedCoverData,
                clearCustomArtwork: clearCustomCover,
                for: base
            )
            env.localLibraryManager.reapplyMetadataOverrides()
            let updated = env.localMetadataOverrideStore.applyOverride(to: base)
            env.playerService.updateTrackMetadata(updated)
            env.libraryStore.updateTrackMetadata(updated)
            onSaved(updated)
            dismiss()
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func restoreDefaults() {
        let base = env.localLibraryManager.baseTrack(for: track)
        env.localMetadataOverrideStore.removeOverride(for: base)
        env.localLibraryManager.reapplyMetadataOverrides()
        env.playerService.updateTrackMetadata(base)
        env.libraryStore.updateTrackMetadata(base)
        onSaved(base)
        dismiss()
    }

    private static func downscaledJPEG(from data: Data, maxDimension: CGFloat) -> (image: UIImage, data: Data)? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let maxSide = max(size.width, size.height)
        let scaled: UIImage
        if maxSide > maxDimension && maxSide > 0 {
            let ratio = maxDimension / maxSide
            let target = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            scaled = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: target))
            }
        } else {
            scaled = image
        }
        guard let jpeg = scaled.jpegData(compressionQuality: 0.84) else { return nil }
        return (scaled, jpeg)
    }
}
