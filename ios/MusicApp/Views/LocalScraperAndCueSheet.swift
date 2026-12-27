import MusicCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 1. Local Audio Auto Metadata & Cover Scraper

struct LocalAutoScraperSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var onlyMissingArtworkOrArtist = true
    @State private var alsoCacheLyrics = true
    @State private var writeBackToAudioFile = false
    @State private var isScanning = false
    @State private var isApplying = false
    @State private var progressText: String?
    @State private var scrapedItems: [ScrapedTrackMetadata] = []
    @State private var noticeMessage: String?
    @State private var scanTask: Task<Void, Never>?

    private let scraper = LocalMetadataScraperService()

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let noticeMessage {
                        Section {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("刮削设置（无损写入本地覆盖层与歌词缓存，不改写原始母带文件）") {
                        Toggle("仅刮削缺少封面或歌手的本地曲目", isOn: $onlyMissingArtworkOrArtist)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle("同时自动缓存官方同步歌词", isOn: $alsoCacheLyrics)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                        Toggle("同步回写进原始音频文件（MP3 / FLAC / M4A）", isOn: $writeBackToAudioFile)
                            .tint(AppTheme.accentMint)
                            .listRowBackground(AppTheme.surfaceRow)

                        Button {
                            startScraping()
                        } label: {
                            HStack(spacing: 8) {
                                if isScanning {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "sparkles.rectangle.stack")
                                }
                                Text(progressText ?? "开始联网匹配本地曲库")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .disabled(isScanning || isApplying)
                        .listRowBackground(Color.clear)
                    }

                    if !scrapedItems.isEmpty {
                        Section("已匹配曲目（\(scrapedItems.count) 首）") {
                            Button {
                                Task { await applyAllScraped() }
                            } label: {
                                HStack(spacing: 8) {
                                    if isApplying {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "checkmark.seal.fill")
                                    }
                                    Text(isApplying ? "正在下载封面并写入..." : "一键写入全部 \(scrapedItems.count) 首元数据与封面")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isApplying || isScanning)
                            .listRowBackground(Color.clear)

                            ForEach(scrapedItems) { item in
                                HStack(spacing: 10) {
                                    ArtworkView(url: item.artworkURL, seed: item.matchedTitle, cornerRadius: 10, iconSize: 16)
                                        .frame(width: 46, height: 46)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.matchedTitle)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Text("\(item.matchedArtist)\(item.matchedAlbum.map { " · \($0)" } ?? "")")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                        Text("原：\(item.localTrack.title) · \(item.matchedPlatform.displayName) \(Int(item.confidenceScore))分")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("本地曲库自动刮削")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onDisappear {
                scanTask?.cancel()
                scanTask = nil
            }
        }
    }

    private func startScraping() {
        scanTask?.cancel()
        scanTask = Task {
            isScanning = true
            noticeMessage = nil
            scrapedItems = []
            defer {
                isScanning = false
                progressText = nil
            }
            let allLocal = env.localLibraryManager.allTracks
            let targets = allLocal.filter { track in
                guard onlyMissingArtworkOrArtist else { return true }
                let missingArt = (track.artworkURL == nil)
                let missingArtist = !EntityDetailAggregator.isMeaningfulName(track.artist)
                let missingAlbum = track.album == nil || !EntityDetailAggregator.isMeaningfulName(track.album ?? "")
                return missingArt || missingArtist || missingAlbum
            }
            guard !targets.isEmpty else {
                noticeMessage = "本地曲库中暂无需要补充封面或标签的曲目。"
                return
            }
            var found: [ScrapedTrackMetadata] = []
            for (idx, track) in targets.enumerated() {
                if Task.isCancelled { return }
                progressText = "正在匹配（\(idx + 1)/\(targets.count)）：\(track.title)"
                if let hit = await scraper.scrapeMetadata(for: track) {
                    found.append(hit)
                }
            }
            guard !Task.isCancelled else { return }
            scrapedItems = found
            noticeMessage = "匹配完成：成功识别 \(found.count)/\(targets.count) 首本地曲目。"
        }
    }

    private func applyAllScraped() async {
        isApplying = true
        defer { isApplying = false }
        var applied = 0
        var writtenFiles = 0
        for item in scrapedItems {
            let base = env.localLibraryManager.baseTrack(for: item.localTrack)
            var coverJPEG: Data?
            if !AppExperienceModesStore.isOffline, let artURL = item.artworkURL,
               let (rawData, resp) = try? await URLSession.shared.data(from: artURL),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let image = UIImage(data: rawData) {
                coverJPEG = image.jpegData(compressionQuality: 0.85)
            }
            if (try? env.localMetadataOverrideStore.saveOverride(
                title: item.matchedTitle,
                artist: item.matchedArtist,
                album: item.matchedAlbum,
                artworkJPEGData: coverJPEG,
                for: base
            )) != nil {
                let updated = env.localMetadataOverrideStore.applyOverride(to: base)
                env.libraryStore.updateTrackMetadata(updated)
                env.playerService.updateTrackMetadata(updated)
                applied += 1
            }
            var scrapedLyricText: String?
            if alsoCacheLyrics, let lyricPayload = await scraper.fetchLyricPayload(for: item) {
                env.lyricCacheStore.save(payload: lyricPayload, for: item.localTrack)
                scrapedLyricText = lyricPayload.rawLyric
            }
            if writeBackToAudioFile {
                let tagMeta = AudioTagMetadata(
                    title: item.matchedTitle,
                    artist: item.matchedArtist,
                    album: item.matchedAlbum,
                    lyrics: scrapedLyricText,
                    artworkJPEGData: coverJPEG
                )
                if (try? await env.localLibraryManager.withLocalFileURL(for: base) { fileURL in
                    try await AudioTagWriter.write(metadata: tagMeta, to: fileURL)
                }) != nil {
                    writtenFiles += 1
                }
            }
        }
        env.localLibraryManager.reapplyMetadataOverrides()
        let writeBackHint = writeBackToAudioFile ? "，并原子回写 \(writtenFiles) 个音频文件头" : ""
        noticeMessage = "已成功刮削并写入 \(applied) 首本地曲目的元数据、封面\(alsoCacheLyrics ? "与歌词" : "")\(writeBackHint)。"
        scrapedItems = []
    }
}

// MARK: - 2. Local CUE Sheet Track Splitter & Player

struct LocalCueSheetPlayerView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var showCuePicker = false
    @State private var cueDocument: CueSheetDocument?
    @State private var cueFileName: String?
    @State private var linkedAudioTrack: Track?
    @State private var errorMessage: String?

    var body: some View {
        let allLocal = env.localLibraryManager.allTracks
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: linkedAudioTrack?.artworkURL, artworkOpacity: 0.16)

                List {
                    Section {
                        Button {
                            showCuePicker = true
                        } label: {
                            Label(cueFileName.map { "已加载：\($0)（重新选择）" } ?? "选择本地 .cue 分轨文件", systemImage: "doc.text.magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("自动识别 UTF-8 / GB18030 中文编码的 .cue 分轨表，关联本地整轨 FLAC/WAV/ALAC 后点击任意音轨即可精准跳转播放。")
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentRose)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if let cueDocument {
                        Section("关联整轨本地音频") {
                            if allLocal.isEmpty {
                                Text("本地曲库暂无音频，请先导入整轨 FLAC/WAV 文件。")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .listRowBackground(AppTheme.surfaceRow)
                            } else {
                                Picker("目标整轨音频", selection: Binding(
                                    get: { linkedAudioTrack?.id ?? "" },
                                    set: { newId in
                                        linkedAudioTrack = allLocal.first(where: { $0.id == newId })
                                    }
                                )) {
                                    Text("请选择整轨音频").tag("")
                                    ForEach(allLocal, id: \.id) { track in
                                        Text("\(track.title) (\(formatTime(track.duration ?? 0)))").tag(track.id)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }

                        Section("\(cueDocument.albumTitle ?? "分轨列表")（共 \(cueDocument.tracks.count) 轨）") {
                            ForEach(cueDocument.tracks) { cueTrack in
                                Button {
                                    playCueTrack(cueTrack)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(String(format: "%02d", cueTrack.trackNumber))
                                            .font(.caption.monospacedDigit().bold())
                                            .foregroundStyle(AppTheme.accentPrimary)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cueTrack.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text("\(cueTrack.performer) · 起点 \(formatTime(cueTrack.startSeconds))")
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if let dur = cueTrack.durationSeconds {
                                            Text(formatTime(dur))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(AppTheme.textTertiary)
                                        }
                                        Image(systemName: "play.circle.fill")
                                            .foregroundStyle(linkedAudioTrack != nil ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(linkedAudioTrack == nil)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("CUE 整轨分轨")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showCuePicker,
                allowedContentTypes: [.data, .plainText],
                allowsMultipleSelection: false
            ) { result in
                handleCueFileSelection(result, allLocal: allLocal)
            }
        }
    }

    private func handleCueFileSelection(_ result: Result<[URL], Error>, allLocal: [Track]) {
        switch result {
        case .failure(let err):
            errorMessage = "打开 .cue 失败：\(err.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let text = CueSheetParser.decodeText(from: data) else {
                errorMessage = "无法读取或解码该 .cue 文件"
                return
            }
            let parsed = CueSheetParser.parse(text)
            guard !parsed.tracks.isEmpty else {
                errorMessage = "未在文件中解析到有效音轨（INDEX 01）"
                return
            }
            errorMessage = nil
            cueFileName = url.lastPathComponent
            cueDocument = parsed
            // Auto-link matching local track by referenced filename stem
            if let refFile = parsed.referencedAudioFile {
                let stem = URL(fileURLWithPath: refFile).deletingPathExtension().lastPathComponent.lowercased()
                if let matched = allLocal.first(where: {
                    $0.title.lowercased().contains(stem)
                        || FilenameMetadataParser.sourceFilename(for: $0).lowercased().contains(stem)
                }) {
                    linkedAudioTrack = matched
                }
            }
        }
    }

    private func playCueTrack(_ cueTrack: CueSheetTrack) {
        guard let audio = linkedAudioTrack else { return }
        if env.playerService.currentTrack?.id != audio.id {
            env.playerService.play(tracks: [audio], startIndex: 0)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                env.playerService.seek(to: cueTrack.startSeconds)
            }
        } else {
            env.playerService.seek(to: cueTrack.startSeconds)
            if env.playerService.status == .paused {
                env.playerService.togglePlayPause()
            }
        }
        dismiss()
    }

    private func formatTime(_ sec: TimeInterval) -> String {
        guard sec.isFinite, sec >= 0 else { return "0:00" }
        let total = Int(sec.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
