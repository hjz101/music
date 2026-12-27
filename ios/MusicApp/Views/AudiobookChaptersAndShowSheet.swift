import MusicCore
import SwiftUI
import UIKit

/// Audiobook & Podcast Pro sheet: embedded/description chapters with active highlight & tap-to-seek,
/// per-show playback rate (0.75x–3.0x), Smart Speed silence compression, vocal boost, skip intro/outro,
/// and estimated time saved badge.
struct AudiobookChaptersAndShowSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let descriptionText: String?
    let profileStore: ShowPlaybackProfileStore

    @State private var chapters: [AudioChapter] = []
    @State private var isLoadingChapters = false
    @State private var previewAnalysis: SmartSpeedAnalysis?
    @State private var previewInProgress = false
    @State private var previewTask: Task<Void, Never>?
    private var usesLiveAnalysis: Bool { isCurrentTrackPlaying && profile.smartSpeedEnabled }
    private var smartSpeedAnalysis: SmartSpeedAnalysis? {
        usesLiveAnalysis ? env.playerService.activeSmartSpeedAnalysis : previewAnalysis
    }
    private var isAnalyzingSmartSpeed: Bool {
        usesLiveAnalysis ? env.playerService.isAnalyzingSmartSpeed : previewInProgress
    }
    @State private var statusBanner: String?

    private let speedPresets: [Double] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    private let skipPresets: [Double] = [0, 15, 30, 45, 60, 90, 120]

    init(
        track: Track,
        descriptionText: String? = nil,
        profileStore: ShowPlaybackProfileStore = .shared
    ) {
        self.track = track
        self.descriptionText = descriptionText
        self.profileStore = profileStore
    }

    private var showKey: String {
        ShowPlaybackProfile.showKey(for: track)
    }

    private var profile: ShowPlaybackProfile {
        _ = profileStore.revision
        return profileStore.profile(for: showKey)
    }

    private var showDisplayName: String {
        if let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            return album
        }
        return track.artist.isEmpty ? track.title : track.artist
    }

    private var isCurrentTrackPlaying: Bool {
        env.playerService.currentTrack?.id == track.id
            && env.playerService.currentTrack?.sourceId == track.sourceId
    }

    private var currentPlaybackTime: TimeInterval {
        isCurrentTrackPlaying ? env.playerService.currentTime : profile.lastPositionSeconds
    }

    private var effectiveDuration: TimeInterval {
        let liveDuration = isCurrentTrackPlaying ? env.playerService.duration : 0
        return max(liveDuration, track.duration ?? 0)
    }

    private var activeChapterIndex: Int? {
        ChapterExtractor.currentChapterIndex(at: currentPlaybackTime, in: chapters)
    }

    private var estimatedTotalTimeSaved: TimeInterval {
        var saved: TimeInterval = 0
        if profile.smartSpeedEnabled, let analysis = smartSpeedAnalysis {
            saved += analysis.estimatedTimeSavedSeconds
        }
        if effectiveDuration > 0 && profile.playbackRate > 1.01 {
            let speedSaved = effectiveDuration * (1.0 - 1.0 / profile.playbackRate)
            saved += speedSaved
        }
        return max(0, saved)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        headerCard
                        if let error = profileStore.lastWriteError { Text(error).foregroundStyle(.red) }
                        showSettingsCard
                        chaptersCard

                        if let statusBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                Text(statusBanner)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(cornerRadius: 16)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("章节与节目设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onDisappear { previewTask?.cancel() }
            .onChange(of: profileStore.revision) { _, _ in
                if let current = env.playerService.currentTrack, ShowPlaybackProfile.showKey(for: current) == showKey {
                    env.playerService.refreshCurrentTrackPlaybackRate()
                }
            }
            .task {
                await loadChapters()
            }
        }
    }

    // MARK: - Header & Time Saved Badge

    private var headerCard: some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 12)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                Text(showDisplayName)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if estimatedTotalTimeSaved >= 1 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("预计省时")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                    Text(AudioChapter.formatTimestamp(estimatedTotalTimeSaved))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(AppTheme.accentMint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(AppTheme.accentMint.opacity(0.14), in: Capsule())
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Per-Show Playback Profile Controls

    private var showSettingsCard: some View {
        let currentProfile = profile
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("专属节目配置", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(String(format: "%.2fx", currentProfile.playbackRate))
                    .font(.subheadline.monospacedDigit().weight(.bold))
                    .foregroundStyle(AppTheme.accentPrimary)
            }

            // Playback Speed Slider (0.75x - 3.0x)
            VStack(alignment: .leading, spacing: 8) {
                Slider(
                    value: Binding(
                        get: { currentProfile.playbackRate },
                        set: { newVal in
                            let snapped = (newVal * 20).rounded() / 20
                            updatePlaybackRate(snapped)
                        }
                    ),
                    in: ShowPlaybackProfile.minPlaybackRate...ShowPlaybackProfile.maxPlaybackRate,
                    step: 0.05
                )
                .tint(AppTheme.accentPrimary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(speedPresets, id: \.self) { preset in
                            let selected = abs(currentProfile.playbackRate - preset) < 0.03
                            Button {
                                updatePlaybackRate(preset)
                            } label: {
                                Text(String(format: "%gx", preset))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(selected ? .white : AppTheme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? AppTheme.accentPrimary : AppTheme.surfacePill,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider().opacity(0.25)

            // Smart Speed Toggle + Scan
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { currentProfile.smartSpeedEnabled },
                    set: { enabled in
                        profileStore.update(showKey: showKey) { $0.smartSpeedEnabled = enabled }
                        previewTask?.cancel()
                        if enabled && !isCurrentTrackPlaying && previewAnalysis == nil {
                            previewTask = Task { await runSmartSpeedScan() }
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smart Speed 智能加速静音")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("自动检测 >0.6s 低于 -38dB 的停顿并以 1.65x–2.2x 略过")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentPrimary)

                HStack(spacing: 10) {
                    Button {
                        if usesLiveAnalysis { env.playerService.refreshSmartSpeedAnalysis() }
                        else { previewTask = Task { await runSmartSpeedScan() } }
                    } label: {
                        HStack(spacing: 6) {
                            if isAnalyzingSmartSpeed {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "waveform.path.ecg")
                            }
                            Text(smartSpeedAnalysis == nil ? "分析本地停顿区间" : "重新分析静音")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.accentPrimary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isAnalyzingSmartSpeed)

                    if usesLiveAnalysis, let issue = env.playerService.smartSpeedError {
                        Text(issue).font(.caption2).foregroundStyle(.secondary)
                    } else if let analysis = smartSpeedAnalysis {
                        Text("发现 \(analysis.silenceSpans.count) 处停顿 · 省 \(AudioChapter.formatTimestamp(analysis.estimatedTimeSavedSeconds))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppTheme.accentMint)
                            .lineLimit(1)
                    }
                }
            }

            Divider().opacity(0.25)

            // Vocal Boost Toggle
            Toggle(isOn: Binding(
                get: { currentProfile.vocalBoostEnabled },
                set: { enabled in
                    profileStore.update(showKey: showKey) { $0.vocalBoostEnabled = enabled }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("人声清晰度增强")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("突出对白与旁白中频，嘈杂环境更易听清")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().opacity(0.25)

            // Skip Intro & Outro
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("跳过片头")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Picker("跳过片头", selection: Binding(
                        get: { currentProfile.skipIntroSeconds },
                        set: { sec in
                            profileStore.update(showKey: showKey) { $0.skipIntroSeconds = sec }
                        }
                    )) {
                        ForEach(skipPresets, id: \.self) { sec in
                            Text(sec == 0 ? "关闭" : "\(Int(sec)) 秒").tag(sec)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text("跳过片尾")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Picker("跳过片尾", selection: Binding(
                        get: { currentProfile.skipOutroSeconds },
                        set: { sec in
                            profileStore.update(showKey: showKey) { $0.skipOutroSeconds = sec }
                        }
                    )) {
                        ForEach(skipPresets, id: \.self) { sec in
                            Text(sec == 0 ? "关闭" : "\(Int(sec)) 秒").tag(sec)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Chapters List

    private var chaptersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("章节目录", systemImage: "list.bullet.indent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if isLoadingChapters {
                    ProgressView().controlSize(.small)
                } else if !chapters.isEmpty {
                    Text("\(chapters.count) 章")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            if chapters.isEmpty && !isLoadingChapters {
                Text("当前音频未检测到内嵌 M4B/MP4 章节或节目简介时间戳。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(chapters.enumerated()), id: \.element.id) { index, chapter in
                        let isActive = activeChapterIndex == index
                        Button {
                            seekToChapter(chapter, index: index)
                        } label: {
                            HStack(spacing: 10) {
                                if let artData = chapter.artworkData, let uiImg = UIImage(data: artData) {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 34, height: 34)
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                } else {
                                    Text("\(index + 1)")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                        .foregroundStyle(isActive ? .white : AppTheme.textSecondary)
                                        .frame(width: 28, height: 28)
                                        .background(
                                            isActive ? AppTheme.accentPrimary : AppTheme.surfacePill,
                                            in: Circle()
                                        )
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(chapter.title)
                                        .font(.subheadline.weight(isActive ? .semibold : .regular))
                                        .foregroundStyle(isActive ? AppTheme.accentPrimary : AppTheme.textPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)

                                    HStack(spacing: 6) {
                                        Text(chapter.formattedStartTime)
                                        if let end = chapter.endSeconds, end > chapter.startSeconds {
                                            Text("· \(AudioChapter.formatTimestamp(end - chapter.startSeconds))")
                                        }
                                    }
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppTheme.textSecondary)
                                }

                                Spacer()

                                if isActive {
                                    Image(systemName: "waveform")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isActive ? AppTheme.surfaceRowActive : AppTheme.surfaceRow,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Actions

    private func updatePlaybackRate(_ rate: Double) {
        let clamped = ShowPlaybackProfile.clampRate(rate)
        profileStore.update(showKey: showKey) {
            $0.playbackRate = clamped
            $0.hasExplicitPlaybackRate = true
        }
        guard profileStore.lastWriteError == nil else { return }
        profileStore.syncToBookmarkStore(env.longAudioBookmarkStore, for: track)
    }

    private func seekToChapter(_ chapter: AudioChapter, index: Int) {
        if isCurrentTrackPlaying {
            env.playerService.seek(to: chapter.startSeconds)
        } else {
            env.playerService.play(tracks: [track], startIndex: 0)
            env.playerService.seek(to: chapter.startSeconds)
        }
        profileStore.recordProgress(
            showKey: showKey,
            trackId: track.id,
            positionSeconds: chapter.startSeconds,
            chapterIndex: index
        )
    }

    private func loadChapters() async {
        isLoadingChapters = true
        defer { isLoadingChapters = false }

        var loaded: [AudioChapter] = []

        // 1. Try embedded MP4/M4B/M4A chapters when a local/cached file is available
        if let embedded = await extractEmbeddedIfLocal(), !embedded.isEmpty {
            loaded = embedded
        }

        // 2. Fallback to description/show-notes timestamp parser
        if loaded.isEmpty {
            let notes = descriptionText
                ?? track.rawPayload?["summary"]?.stringValue
                ?? track.rawPayload?["description"]?.stringValue
                ?? ""
            if !notes.isEmpty {
                loaded = ChapterExtractor.parseChapters(
                    fromDescription: notes,
                    totalDuration: effectiveDuration > 0 ? effectiveDuration : nil
                )
            }
        }

        chapters = loaded
    }

    private func extractEmbeddedIfLocal() async -> [AudioChapter]? {
        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        do {
            if track.sourceKind == .local {
                return try await env.localLibraryManager.withTransientLocalURL(for: track, downloadIfNeeded: false) { url in
                    try await ChapterExtractor.extractEmbeddedChapters(from: url)
                }
            } else if let source = env.downloadManager.localMediaSource(for: track)
                ?? env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                return try await ChapterExtractor.extractEmbeddedChapters(from: source.url)
            }
        } catch {
            return nil
        }
        return nil
    }

    private func runSmartSpeedScan() async {
        previewInProgress = true
        statusBanner = nil
        defer { previewInProgress = false }

        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        func scan(_ url: URL) async throws -> SmartSpeedAnalysis {
            try await SmartSpeedAnalyzer.analyzeAsync(fileURL: url)
        }

        do {
            if track.sourceKind == .local {
                previewAnalysis = try await env.localLibraryManager.withTransientLocalURL(
                    for: track,
                    downloadIfNeeded: true,
                    scan
                )
            } else if let source = env.downloadManager.localMediaSource(for: track)
                ?? env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                previewAnalysis = try await scan(source.url)
            } else {
                statusBanner = "Smart Speed 静音分析需要本地文件；请先下载本单集或等待边听边存完成后再扫描。"
            }
        } catch is CancellationError {
            return
        } catch {
            statusBanner = "静音分析失败：\(error.localizedDescription)"
        }
    }
}
