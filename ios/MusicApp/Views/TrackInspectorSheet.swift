import CryptoKit
import ImageIO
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
    @State private var showSourceMigration = false
    @State private var showSpectrogramSheet = false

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
                        } else {
                            Button {
                                showSourceMigration = true
                            } label: {
                                Label("跨源换源迁移", systemImage: "arrow.triangle.2.circlepath")
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.accentPrimary)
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

                    TrackCurationSection(track: activeTrack)

                    longAudioSection(for: activeTrack)

                    Section("基础信息") {
                        infoRow("来源类型", value: sourceKindLabel(activeTrack.sourceKind))
                        if let platform = activeTrack.platformCode {
                            infoRow("平台标识", value: platform.code.uppercased())
                        }
                        if let resolverId = activeResolverId {
                            let route = env.playbackRouteDisplay(for: resolverId)
                            infoRow("播放通道", value: route.detailLabel)
                        }
                        if let format = env.playerService.localFileFormat(for: activeTrack) {
                            infoRow("文件格式", value: format)
                        } else if let quality = activeQuality {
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
                        Button {
                            showSpectrogramSheet = true
                        } label: {
                            Label("真假无损频谱鉴定（FFT 声谱热力图）", systemImage: "waveform.path.ecg")
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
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
                let base = await env.localLibraryManager.resolveBaseTrack(for: track)
                displayedTrack = env.localMetadataOverrideStore.applyOverride(to: base)
                await loadTechnicalInfo()
            }
            .sheet(isPresented: $showMetadataEditor) {
                LocalTrackMetadataEditorSheet(track: activeTrack) { updated in
                    displayedTrack = updated
                }
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSourceMigration) {
                TrackSourceMigrationSheet(track: activeTrack) { migrated in
                    displayedTrack = migrated
                    techInfo = nil
                    Task { await loadTechnicalInfo() }
                }
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSpectrogramSheet) {
                LosslessSpectrogramSheet(track: activeTrack)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func longAudioSection(for item: Track) -> some View {
        let _ = env.longAudioBookmarkStore.revision
        let isCurrentTrack = env.playerService.currentTrack?.id == item.id
            && env.playerService.currentTrack?.sourceId == item.sourceId
        let effectiveDuration = max(item.duration ?? 0, isCurrentTrack ? env.playerService.duration : 0)
        let isAutoLong = effectiveDuration >= env.longAudioBookmarkStore.autoThresholdSeconds
        let isManualLong = env.longAudioBookmarkStore.isManuallyEnabled(for: item)
        let savedPos = env.longAudioBookmarkStore.savedResumePosition(for: item, knownDuration: effectiveDuration)
        let customRate = env.longAudioBookmarkStore.customPlaybackRate(for: item)
        let ratePresets: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

        Section("长音频断点续播与独立倍速") {
            Toggle(isOn: Binding(
                get: { isAutoLong || isManualLong },
                set: { env.longAudioBookmarkStore.setManualLongAudio($0, for: item) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动记录断点续播")
                        .font(.subheadline)
                    Text(isAutoLong ? "时长 ≥ 15 分钟已自动启用" : "播客、有声书或 Live 可手动开启")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .disabled(isAutoLong)
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if let savedPos {
                HStack {
                    Label("已保存断点：\(formatTime(savedPos))", systemImage: "bookmark.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.accentPrimary)
                    Spacer()
                    Button("清除", role: .destructive) {
                        env.longAudioBookmarkStore.markCompleted(for: item)
                        if isCurrentTrack && env.playerService.currentTime >= 5.0 {
                            env.playerService.seek(to: 0)
                        }
                    }
                    .font(.caption)
                }
                .listRowBackground(AppTheme.surfaceRow)
            }

            HStack {
                Text("本曲独立倍速")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Menu {
                    Button {
                        env.longAudioBookmarkStore.setCustomPlaybackRate(nil, for: item)
                        env.playerService.refreshCurrentTrackPlaybackRate()
                    } label: {
                        if customRate == nil {
                            Label("跟随全局（\(String(format: "%.2gx", env.playbackRate))）", systemImage: "checkmark")
                        } else {
                            Text("跟随全局（\(String(format: "%.2gx", env.playbackRate))）")
                        }
                    }
                    Divider()
                    ForEach(ratePresets, id: \.self) { rate in
                        Button {
                            env.longAudioBookmarkStore.setCustomPlaybackRate(rate, for: item)
                            env.playerService.refreshCurrentTrackPlaybackRate()
                        } label: {
                            if customRate == rate {
                                Label(String(format: "%.2gx", rate), systemImage: "checkmark")
                            } else {
                                Text(String(format: "%.2gx", rate))
                            }
                        }
                    }
                } label: {
                    Text(customRate.map { String(format: "%.2gx（独立）", $0) } ?? "跟随全局")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }
            .listRowBackground(AppTheme.surfaceRow)
        }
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
        case .jellyfin: return "Jellyfin / Emby"
        case .plex: return "Plex"
        case .podcast: return "播客 / 网络广播"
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
    @State private var resolvedBaseTrack: Track?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pickedCoverData: Data?
    @State private var pickedPreviewImage: UIImage?
    @State private var isLoadingPhoto = false
    @State private var writeBackToAudioFile = false
    @State private var isWritingFile = false
    @State private var photoLoadTask: Task<Void, Never>?
    @State private var clearCustomCover = false
    @State private var errorMessage: String?

    var body: some View {
        let currentBase = resolvedBaseTrack ?? env.localLibraryManager.baseTrack(for: track)
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.16)

                Form {
                    Section("封面图片（仅本地覆盖，不修改原音频文件）") {
                        HStack(spacing: 14) {
                            ZStack {
                                Group {
                                    if let pickedPreviewImage {
                                        Image(uiImage: pickedPreviewImage)
                                            .resizable()
                                            .scaledToFill()
                                    } else if clearCustomCover {
                                        ArtworkView(
                                            url: currentBase.artworkURL,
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
                                if isLoadingPhoto {
                                    Color.black.opacity(0.35)
                                    ProgressView().tint(.white)
                                }
                            }
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                            let photoBusy = isLoadingPhoto
                            VStack(alignment: .leading, spacing: 8) {
                                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                    Label(photoBusy ? "正在处理封面..." : "从相册选择封面", systemImage: "photo.on.rectangle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                                .disabled(photoBusy)
                                if pickedPreviewImage != nil || env.localMetadataOverrideStore.override(for: track)?.artworkFileName != nil {
                                    Button("移除自定义封面", role: .destructive) {
                                        photoLoadTask?.cancel()
                                        photoLoadTask = nil
                                        isLoadingPhoto = false
                                        selectedPhotoItem = nil
                                        pickedPreviewImage = nil
                                        pickedCoverData = nil
                                        clearCustomCover = true
                                        errorMessage = nil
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
                        TextField("专辑（留空可清除原专辑标签）", text: $albumText)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle(isOn: $writeBackToAudioFile) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("原子回写进原始音频文件")
                                    .font(.subheadline)
                                Text("直接写入 MP3 (ID3v2) / FLAC (Vorbis) / M4A 文件头，拷出不丢信息")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentMint)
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
                    .disabled(isLoadingPhoto || titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                let base = await env.localLibraryManager.resolveBaseTrack(for: track)
                resolvedBaseTrack = base
                let current = env.localMetadataOverrideStore.applyOverride(to: base)
                titleText = current.title
                artistText = current.artist
                albumText = current.album ?? ""
            }
            .onDisappear {
                photoLoadTask?.cancel()
                photoLoadTask = nil
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                photoLoadTask?.cancel()
                guard let newItem else {
                    isLoadingPhoto = false
                    return
                }
                isLoadingPhoto = true
                errorMessage = nil
                photoLoadTask = Task {
                    let raw = try? await newItem.loadTransferable(type: Data.self)
                    guard !Task.isCancelled else { return }
                    let prepared: (image: UIImage, data: Data)?
                    if let raw {
                        prepared = await Task.detached(priority: .userInitiated) {
                            Self.downscaledJPEGOffMain(from: raw, maxDimension: 600)
                        }.value
                    } else {
                        prepared = nil
                    }
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        isLoadingPhoto = false
                        if let prepared {
                            pickedCoverData = prepared.data
                            pickedPreviewImage = prepared.image
                            clearCustomCover = false
                            errorMessage = nil
                        } else {
                            errorMessage = "无法读取所选图片，请尝试其他照片。"
                        }
                    }
                }
            }
        }
    }

    private func saveChanges() {
        let base = resolvedBaseTrack ?? env.localLibraryManager.baseTrack(for: track)
        let cleanTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artistText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = albumText.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseAlbum = base.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Passing "" for album explicitly clears an existing embedded album tag; nil leaves unmodified.
        let albumOverride: String? = (cleanAlbum == baseAlbum) ? nil : cleanAlbum
        let artistOverride: String? = (cleanArtist == base.artist) ? nil : (cleanArtist.isEmpty ? "未知歌手" : cleanArtist)

        do {
            _ = try env.localMetadataOverrideStore.saveOverride(
                title: cleanTitle == base.title ? nil : cleanTitle,
                artist: artistOverride,
                album: albumOverride,
                artworkJPEGData: pickedCoverData,
                clearCustomArtwork: clearCustomCover,
                for: base
            )
            env.localLibraryManager.reapplyMetadataOverrides()
            let updated = env.localMetadataOverrideStore.applyOverride(to: base)
            env.playerService.updateTrackMetadata(updated)
            env.libraryStore.updateTrackMetadata(updated)
            if writeBackToAudioFile {
                isWritingFile = true
                let tagMeta = AudioTagMetadata(
                    title: cleanTitle.isEmpty ? base.title : cleanTitle,
                    artist: cleanArtist.isEmpty ? base.artist : cleanArtist,
                    album: cleanAlbum.isEmpty ? nil : cleanAlbum,
                    lyrics: env.lyricCacheStore.loadPayload(for: base)?.rawLyric,
                    artworkJPEGData: pickedCoverData
                )
                Task {
                    defer { isWritingFile = false }
                    do {
                        try await env.localLibraryManager.withLocalFileURL(for: base) { fileURL in
                            try await AudioTagWriter.write(metadata: tagMeta, to: fileURL)
                        }
                        onSaved(updated)
                        dismiss()
                    } catch {
                        errorMessage = "覆盖层已保存，但音频文件回写失败：\(error.localizedDescription)"
                    }
                }
            } else {
                onSaved(updated)
                dismiss()
            }
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func restoreDefaults() {
        let base = resolvedBaseTrack ?? env.localLibraryManager.baseTrack(for: track)
        env.localMetadataOverrideStore.removeOverride(for: base)
        env.localLibraryManager.reapplyMetadataOverrides()
        env.playerService.updateTrackMetadata(base)
        env.libraryStore.updateTrackMetadata(base)
        onSaved(base)
        dismiss()
    }

    /// Downscales arbitrary high-resolution photos off the MainActor via ImageIO thumbnailing without decoding full bitmaps into RAM.
    private nonisolated static func downscaledJPEGOffMain(from data: Data, maxDimension: Int) -> (image: UIImage, data: Data)? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(120, maxDimension)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpeg = uiImage.jpegData(compressionQuality: 0.84) else { return nil }
        return (uiImage, jpeg)
    }
}
