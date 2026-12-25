import MusicCore
import Speech
import SwiftUI
import UIKit

struct SpeechToLyricsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var track: Track? = nil

    @State private var service = SpeechToLyricsService()
    @State private var selectedLocale: SpeechLyricsLocale = .zhCN
    @State private var preferOnDevice = true
    @State private var allowCloudFallback = true
    @State private var pickedLocalURL: URL?
    @State private var pickedFileName: String?
    @State private var editableLRC: String = ""
    @State private var saveFeedback: String?
    @State private var localResolveError: String?

    private var targetTrack: Track? {
        track ?? env.playerService.currentTrack
    }

    private var onDeviceSupportedForSelected: Bool {
        service.supportsOnDevice(for: selectedLocale)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: targetTrack?.artworkURL, artworkOpacity: 0.18)

                ScrollView {
                    VStack(spacing: 16) {
                        sourceAudioCard
                        languageAndEngineCard
                        actionAndProgressCard

                        if !editableLRC.isEmpty {
                            lrcPreviewCard
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("离线语音转歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        service.cancel()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                service.cancel()
            }
        }
        .presentationDetents([.large])
    }

    private var sourceAudioCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let targetTrack {
                    ArtworkView(url: targetTrack.artworkURL, seed: targetTrack.id, cornerRadius: 12)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(targetTrack.title)
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text(targetTrack.artist)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AppTheme.primaryGradient)
                        Image(systemName: "waveform.badge.mic")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("本地音频转歌词")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("请选择要识别人声的音频文件")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    pickLocalAudioFile()
                } label: {
                    Label(
                        pickedFileName ?? "选择本地音频文件…",
                        systemImage: pickedLocalURL == nil ? "folder.badge.plus" : "checkmark.circle.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                if pickedLocalURL != nil {
                    Button("清除") {
                        cleanupPickedCopy()
                    }
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentRose)
                }

                Spacer()
            }

            if let localResolveError {
                Text(localResolveError)
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentRose)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var languageAndEngineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("识别语种")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                GlassBadge(
                    text: onDeviceSupportedForSelected ? "支持离线端侧" : "需云端回退",
                    tint: onDeviceSupportedForSelected ? AppTheme.accentMint : Color.orange
                )
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                ForEach(SpeechLyricsLocale.allCases) { locale in
                    let isSelected = selectedLocale == locale
                    Button {
                        selectedLocale = locale
                    } label: {
                        HStack(spacing: 6) {
                            Text(locale.shortName)
                                .font(.caption.weight(.semibold))
                            if service.supportsOnDevice(for: locale) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textPrimary)
                        .background(
                            isSelected ? AnyShapeStyle(AppTheme.accentInk) : AnyShapeStyle(AppTheme.surfaceRow),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(AppTheme.borderHairline.opacity(isSelected ? 0 : 0.6), lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(AppTheme.borderHairline.opacity(0.4))

            Toggle(isOn: $preferOnDevice) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("优先离线端侧识别（Apple Speech）")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("不上传音频数据，离线即可生成时间轴歌词")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            if preferOnDevice {
                Toggle(isOn: $allowCloudFallback) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("端侧不支持时允许回退在线识别")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("若当前语种未安装离线模型，自动切换系统识别")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentSecondary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var actionAndProgressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    if service.isTranscribing {
                        service.cancel()
                    } else {
                        Task { await startTranscription() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: service.isTranscribing ? "stop.fill" : "waveform.and.mic")
                        Text(service.isTranscribing ? "停止识别" : "开始识别生成 .lrc")
                            .font(.subheadline.weight(.bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(service.isTranscribing ? Color.white : AppTheme.accentInkForeground)
                    .background(
                        service.isTranscribing ? AnyShapeStyle(AppTheme.accentRose) : AnyShapeStyle(AppTheme.accentInk),
                        in: Capsule()
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())
            }

            if service.isTranscribing || service.progress > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(service.statusText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                        Spacer()
                        Text("\(Int((service.progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(AppTheme.accentPrimary)
                    }
                    ProgressView(value: service.progress)
                        .tint(AppTheme.accentPrimary)
                }
            }

            if service.isTranscribing, !service.partialTranscript.isEmpty {
                Text(service.partialTranscript)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let error = service.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppTheme.accentRose)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(AppTheme.accentRose)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.accentRose.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let saveFeedback {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(AppTheme.accentMint)
                    Text(saveFeedback)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentMint)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var lrcPreviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("生成的 LRC 歌词预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                GlassBadge(text: "\(service.generatedLineCount) 行", tint: AppTheme.accentPrimary)
                Button {
                    UIPasteboard.general.string = editableLRC
                    saveFeedback = "已复制 .lrc 文本到剪贴板"
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentSecondary)
                        .padding(6)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
            }

            TextEditor(text: $editableLRC)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(AppTheme.textPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 180, maxHeight: 260)
                .padding(10)
                .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if let targetTrack {
                Button {
                    saveGeneratedLyrics(for: targetTrack)
                } label: {
                    Label("保存为「\(targetTrack.title)」歌词并立即生效", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .foregroundStyle(.white)
                        .background(AppTheme.primaryGradient, in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle())
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Actions

    private func startTranscription() async {
        localResolveError = nil
        saveFeedback = nil

        if let pickedLocalURL {
            do {
                let lrc = try await service.transcribe(
                    audioURL: pickedLocalURL,
                    locale: selectedLocale,
                    preferOnDevice: preferOnDevice,
                    allowCloudFallback: allowCloudFallback,
                    title: targetTrack?.title ?? pickedFileName,
                    artist: targetTrack?.artist
                )
                editableLRC = lrc
            } catch {
                // Error already recorded on service.errorMessage
            }
            return
        }

        guard let targetTrack else {
            localResolveError = "请先播放或选择一首本地/已缓存歌曲，或点击上方选择本地音频文件。"
            return
        }

        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        do {
            if targetTrack.sourceKind == .local {
                let lrc = try await env.localLibraryManager.withTransientLocalURL(
                    for: targetTrack,
                    downloadIfNeeded: true
                ) { url in
                    try await service.transcribe(
                        audioURL: url,
                        locale: selectedLocale,
                        preferOnDevice: preferOnDevice,
                        allowCloudFallback: allowCloudFallback,
                        title: targetTrack.title,
                        artist: targetTrack.artist
                    )
                }
                editableLRC = lrc
            } else if let source = env.downloadManager.localMediaSource(for: targetTrack)
                ?? env.streamCacheManager.completeCachedSource(for: targetTrack, quality: quality) {
                let lrc = try await service.transcribe(
                    audioURL: source.url,
                    locale: selectedLocale,
                    preferOnDevice: preferOnDevice,
                    allowCloudFallback: allowCloudFallback,
                    title: targetTrack.title,
                    artist: targetTrack.artist
                )
                editableLRC = lrc
            } else {
                localResolveError = "当前歌曲尚未下载或完整缓存。请先下载/完整听完一次触发边听边存，或点击上方「选择本地音频文件」。"
            }
        } catch {
            if service.errorMessage == nil {
                localResolveError = error.localizedDescription
            }
        }
    }

    private func saveGeneratedLyrics(for track: Track) {
        do {
            _ = try env.lyricOverrideStore.saveLyric(editableLRC, for: track)
            env.playerService.reloadCurrentLyrics()
            saveFeedback = "已保存到本曲自定义歌词并刷新播放页！"
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
        } catch {
            localResolveError = "保存歌词失败：\(error.localizedDescription)"
        }
    }

    private func pickLocalAudioFile() {
        DocumentPickerPresenter.shared.present(mode: .audioFiles) { urls in
            guard let first = urls.first else { return }
            let didAccess = first.startAccessingSecurityScopedResource()
            defer {
                if didAccess { first.stopAccessingSecurityScopedResource() }
            }
            let ext = first.pathExtension.isEmpty ? "m4a" : first.pathExtension
            let tempDest = FileManager.default.temporaryDirectory
                .appendingPathComponent("speech-input-\(UUID().uuidString).\(ext)")
            do {
                if FileManager.default.fileExists(atPath: tempDest.path) {
                    try? FileManager.default.removeItem(at: tempDest)
                }
                try FileManager.default.copyItem(at: first, to: tempDest)
                cleanupPickedCopy()
                pickedLocalURL = tempDest
                pickedFileName = first.lastPathComponent
                localResolveError = nil
            } catch {
                localResolveError = "无法读取所选音频文件：\(error.localizedDescription)"
            }
        }
    }

    private func cleanupPickedCopy() {
        if let old = pickedLocalURL {
            try? FileManager.default.removeItem(at: old)
        }
        pickedLocalURL = nil
        pickedFileName = nil
    }
}
