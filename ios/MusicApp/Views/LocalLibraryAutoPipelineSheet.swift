import MusicCore
import SwiftUI
import UIKit

struct LocalLibraryAutoPipelineSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    enum ReportFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case scraped = "刮削命中"
        case fakeLossless = "疑似假无损"
        case duplicates = "重复低码率"
        case lyrics = "已补歌词"
        case lufs = "已测 LUFS"

        var id: String { rawValue }
    }

    @State private var options = LocalPipelineOptions()
    @State private var isRunning = false
    @State private var isApplyingOverrides = false
    @State private var progress: LocalPipelineProgress?
    @State private var lastActiveStage: LocalPipelineStage?
    @State private var completedStages: Set<LocalPipelineStage> = []
    @State private var summary: LocalPipelineSummary?
    @State private var activeFilter: ReportFilter = .all
    @State private var runTask: Task<Void, Never>?
    @State private var showApplyConfirmation = false
    @State private var showDeduplicateSheet = false
    @State private var bannerMessage: String?

    var body: some View {
        let localTracks = env.localLibraryManager.allTracks

        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        headerOverviewCard(trackCount: localTracks.count)

                        if let bannerMessage {
                            bannerCard(bannerMessage)
                        }

                        stageToggleCardsSection

                        actionButtonsCard(trackCount: localTracks.count)

                        if isRunning || progress != nil {
                            liveProgressCard
                        }

                        if let summary {
                            summaryDashboardCard(summary)
                            postActionBar(summary)
                            reportListSection(summary)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("发烧友全自动曲库整理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        cancelPipeline()
                        dismiss()
                    }
                }
            }
            .alert("确认执行文件写入与归档？", isPresented: $showApplyConfirmation) {
                Button("取消", role: .cancel) {}
                Button("确认执行", role: .destructive) {
                    let applyOptions = resolvedApplyOptions()
                    startPipeline(tracks: localTracks, runOptions: applyOptions)
                }
            } message: {
                Text(applyConfirmationDescription)
            }
            .sheet(isPresented: $showDeduplicateSheet) {
                LibraryDeduplicateSheet()
            }
            .onDisappear {
                cancelPipeline()
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Header & Safety Banner

    private func headerOverviewCard(trackCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("一站式本地声学整理管线")
                        .font(.headline)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("发现 \(trackCount) 首本地音频 · 串联刮削、歌词、BS.1770 专辑 LUFS、FFT 假无损鉴定与模糊去重。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                GlassBadge(
                    text: options.isDryRun ? "安全预览" : "写入已选",
                    tint: options.isDryRun ? AppTheme.accentMint : Color.orange
                )
            }

            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentMint)
                Text("不会自动删除任何重复音频文件；默认干跑预览完全不改动磁盘原文件。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func bannerCard(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(AppTheme.accentMint)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer()
            Button("隐藏") { bannerMessage = nil }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppTheme.accentPrimary)
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }

    // MARK: - 6 Stage Toggle Cards

    private var stageToggleCardsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("整理流水线阶段（6 步）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text("可自由组合")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }

            stageToggleCard(
                stage: .scrapeMetadata,
                badgeText: "只读",
                badgeTint: AppTheme.accentMint,
                isOn: $options.scrapeMetadata
            )
            stageToggleCard(
                stage: .fetchLyrics,
                badgeText: "仅缓存",
                badgeTint: AppTheme.accentSecondary,
                isOn: $options.fetchLyrics
            )
            stageToggleCard(
                stage: .scanLoudness,
                badgeText: "只读",
                badgeTint: AppTheme.accentMint,
                isOn: $options.scanLoudness
            )
            stageToggleCard(
                stage: .verifyLosslessSpectrum,
                badgeText: "只读 FFT",
                badgeTint: AppTheme.accentLavender,
                isOn: $options.verifyLosslessSpectrum
            )
            stageToggleCard(
                stage: .detectDuplicates,
                badgeText: "不删文件",
                badgeTint: AppTheme.accentMint,
                isOn: $options.detectDuplicates
            )
            stageSixWritebackCard
        }
    }

    private func stageToggleCard(
        stage: LocalPipelineStage,
        badgeText: String,
        badgeTint: Color,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: stage.iconName)
                .font(.callout.weight(.semibold))
                .foregroundStyle(isOn.wrappedValue ? AppTheme.accentPrimary : AppTheme.textTertiary)
                .frame(width: 34, height: 34)
                .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stage.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    GlassBadge(text: badgeText, tint: badgeTint)
                }
                Text(stage.subtitle)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(AppTheme.accentPrimary)
                .disabled(isRunning)
        }
        .padding(13)
        .glassCard(cornerRadius: 18)
    }

    private var stageSixWritebackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: LocalPipelineStage.tagWriteAndOrganize.iconName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(options.isDryRun ? AppTheme.textTertiary : Color.orange)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(LocalPipelineStage.tagWriteAndOrganize.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        GlassBadge(
                            text: options.isDryRun ? "默认安全关闭" : "写入需确认",
                            tint: options.isDryRun ? AppTheme.accentMint : Color.orange
                        )
                    }
                    Text(LocalPipelineStage.tagWriteAndOrganize.subtitle)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            }

            Divider().opacity(0.28)

            Toggle(isOn: $options.writeAudioTags) {
                Text("原子回写标签到音频文件头（MP3 / FLAC / M4A）")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(Color.orange)
            .disabled(isRunning)

            Toggle(isOn: $options.organizeSandboxFolders) {
                Text("按「歌手 / 专辑」自动归档沙盒本地文件")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(Color.orange)
            .disabled(isRunning)
        }
        .padding(13)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Primary Actions

    private func actionButtonsCard(trackCount: Int) -> some View {
        VStack(spacing: 10) {
            Button {
                var dryRun = options
                dryRun.writeAudioTags = false
                dryRun.organizeSandboxFolders = false
                startPipeline(tracks: env.localLibraryManager.allTracks, runOptions: dryRun)
            } label: {
                HStack(spacing: 8) {
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "magnifyingglass.circle.fill")
                    }
                    Text("先预览分析（安全不改文件）")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(AppTheme.accentInkForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(AppTheme.accentInk, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isRunning || trackCount == 0)

            Button {
                showApplyConfirmation = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars.inverse")
                    Text("执行整理并写回标签/归档")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.orange)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.orange.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isRunning || trackCount == 0)

            if trackCount == 0 {
                Text("当前本地曲库为空，请先导入本地音频文件后再运行整理管线。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Live Progress Stepper

    private var liveProgressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isRunning ? (progress?.stage.displayName ?? "正在准备管线…") : "本次执行进度")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if isRunning {
                    Button {
                        cancelPipeline()
                    } label: {
                        Label("取消", systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.accentRose.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // 6-stage compact visual stepper
            HStack(spacing: 4) {
                ForEach(LocalPipelineStage.allCases) { stage in
                    let isActive = isRunning && progress?.stage == stage
                    let isDone = completedStages.contains(stage)
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(
                                    isDone
                                        ? AppTheme.accentMint
                                        : (isActive ? AppTheme.accentPrimary : AppTheme.surfacePill)
                                )
                                .frame(width: 24, height: 24)
                            Image(systemName: isDone ? "checkmark" : stage.iconName)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isDone || isActive ? Color.white : AppTheme.textTertiary)
                        }
                        Text(stage.shortName)
                            .font(.system(size: 10, weight: isActive ? .bold : .medium))
                            .foregroundStyle(isActive ? AppTheme.accentPrimary : AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            ProgressView(value: progress?.fraction ?? 0)
                .tint(isRunning ? AppTheme.accentPrimary : AppTheme.accentMint)

            if let progress {
                HStack {
                    Text(progress.currentTrackTitle.isEmpty ? "正在汇总报告…" : progress.currentTrackTitle)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(progress.completedTracks) / \(progress.totalTracks)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Summary Dashboard

    private func summaryDashboardCard(_ summary: LocalPipelineSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("声学诊断总览")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                GlassBadge(
                    text: summary.wasCancelled
                        ? "已取消"
                        : (summary.isDryRun ? "干跑预览" : "已写回执行"),
                    tint: summary.wasCancelled
                        ? AppTheme.accentRose
                        : (summary.isDryRun ? AppTheme.accentMint : Color.orange)
                )
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                metricTile(
                    title: "刮削命中",
                    value: "\(summary.scrapedCount)",
                    detail: "共分析 \(summary.reports.count) 首",
                    tint: AppTheme.accentPrimary
                )
                metricTile(
                    title: "补齐歌词",
                    value: "\(summary.lyricsFetchedCount)",
                    detail: "AMLL / LRCLIB / 曲库",
                    tint: AppTheme.accentSecondary
                )
                metricTile(
                    title: "LUFS 专辑数",
                    value: "\(summary.lufsAlbumCount)",
                    detail: "已测 \(summary.lufsScannedCount) 首曲目",
                    tint: AppTheme.accentMint
                )
                metricTile(
                    title: "真无损 / 疑似假无损",
                    value: "\(summary.genuineLosslessCount) / \(summary.fakeLosslessSuspectCount)",
                    detail: summary.fakeLosslessSuspectCount > 0 ? "发现高频截断嫌疑" : "无损频谱健康",
                    tint: summary.fakeLosslessSuspectCount > 0 ? AppTheme.accentRose : AppTheme.accentMint
                )
                metricTile(
                    title: "重复低码率",
                    value: "\(summary.duplicateRemovableCount)",
                    detail: "\(summary.duplicateGroupCount) 组重复（仅标记）",
                    tint: summary.duplicateRemovableCount > 0 ? Color.orange : AppTheme.textSecondary
                )
                metricTile(
                    title: summary.isDryRun ? "耗时" : "写回 / 归档",
                    value: summary.isDryRun
                        ? String(format: "%.1fs", summary.elapsedSeconds)
                        : "\(summary.tagsWrittenCount) / \(summary.organizedFolderCount)",
                    detail: summary.isDryRun ? "零文件改写" : String(format: "总耗时 %.1fs", summary.elapsedSeconds),
                    tint: AppTheme.accentLavender
                )
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func metricTile(title: String, value: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(.title3.monospacedDigit().weight(.bold))
                .foregroundStyle(tint)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(AppTheme.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - One-Tap Post Actions

    private func postActionBar(_ summary: LocalPipelineSummary) -> some View {
        HStack(spacing: 10) {
            Button {
                Task { await applyScrapedMetadataOverrides(from: summary) }
            } label: {
                HStack(spacing: 6) {
                    if isApplyingOverrides {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.seal.fill")
                    }
                    Text("应用元数据覆盖 (\(summary.scrapedCount))")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(AppTheme.accentInkForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(AppTheme.accentPrimary, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(summary.scrapedCount == 0 || isApplyingOverrides || isRunning)

            Button {
                showDeduplicateSheet = true
            } label: {
                Label("打开重复清理", systemImage: "doc.on.doc.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppTheme.surfaceRowActive, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Filterable Track Report List

    private func reportListSection(_ summary: LocalPipelineSummary) -> some View {
        let filtered = filteredReports(from: summary.reports)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("逐曲分析报告 (\(filtered.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ReportFilter.allCases) { filter in
                        let selected = activeFilter == filter
                        Button {
                            activeFilter = filter
                        } label: {
                            Text(filter.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filtered.isEmpty {
                Text("当前筛选条件下暂无匹配曲目。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .glassCard(cornerRadius: 16)
            } else {
                ForEach(filtered) { report in
                    reportRowCard(report)
                }
            }
        }
    }

    private func reportRowCard(_ report: LocalPipelineTrackReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ArtworkView(
                    url: report.scrapedMetadata?.artworkURL ?? report.track.artworkURL,
                    seed: report.id,
                    cornerRadius: 10,
                    iconSize: 16
                )
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text(report.scrapedMetadata?.matchedTitle ?? report.track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(
                        "\(report.scrapedMetadata?.matchedArtist ?? report.track.artist)"
                            + ((report.scrapedMetadata?.matchedAlbum ?? report.track.album).map { " · \($0)" } ?? "")
                    )
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)

                    if let scraped = report.scrapedMetadata, scraped.matchedTitle != report.track.title {
                        Text("原文件名：\(report.track.title)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }

            // Acoustic & status chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let scraped = report.scrapedMetadata {
                        GlassBadge(text: "刮削 \(Int(scraped.confidenceScore))分", tint: AppTheme.accentPrimary)
                    }
                    if report.fetchedLyricLineCount > 0 {
                        GlassBadge(text: "歌词 \(report.fetchedLyricLineCount) 行", tint: AppTheme.accentSecondary)
                    }
                    if let lufs = report.integratedLUFS {
                        let gainText = report.albumGainDB.map { String(format: " (%+.1fdB)", $0) } ?? ""
                        GlassBadge(
                            text: String(format: "%.1f LUFS%@", lufs, gainText),
                            tint: AppTheme.accentMint
                        )
                    }
                    if report.losslessVerdict != .skipped {
                        GlassBadge(
                            text: report.losslessVerdict.displayName,
                            tint: losslessTint(report.losslessVerdict)
                        )
                    }
                    if report.isDuplicateCandidate {
                        GlassBadge(text: "重复低码率", tint: Color.orange)
                    }
                    if report.tagWriteSucceeded {
                        GlassBadge(text: "标签已写回", tint: AppTheme.accentLavender)
                    }
                }
            }

            if let keepTitle = report.duplicateKeepTitle, report.isDuplicateCandidate {
                Text("建议保留更高音质版本：\(keepTitle)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.orange)
            }

            if !report.notes.isEmpty {
                Text(report.notes.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(3)
            }
        }
        .padding(13)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Actions & Pipeline Wiring

    private var applyConfirmationDescription: String {
        let resolved = resolvedApplyOptions()
        var parts: [String] = []
        if resolved.writeAudioTags {
            parts.append("原子回写 MP3 / FLAC / M4A 音频文件头标签与封面")
        }
        if resolved.organizeSandboxFolders {
            parts.append("按「歌手 / 专辑」整理沙盒本地文件目录")
        }
        return "即将执行：\(parts.joined(separator: "，并"))。不会自动删除重复音频文件，外部授权目录文件保持原位置不动。"
    }

    private func resolvedApplyOptions() -> LocalPipelineOptions {
        var next = options
        if next.isDryRun {
            next.writeAudioTags = true
            next.organizeSandboxFolders = true
        }
        return next
    }

    private func startPipeline(tracks: [Track], runOptions: LocalPipelineOptions) {
        cancelPipeline()
        guard !tracks.isEmpty else { return }

        isRunning = true
        bannerMessage = nil
        summary = nil
        lastActiveStage = nil
        completedStages = []
        progress = LocalPipelineProgress(
            stage: .scrapeMetadata,
            completedTracks: 0,
            totalTracks: tracks.count,
            currentTrackTitle: tracks.first?.title ?? "",
            fraction: 0
        )

        let localManager = env.localLibraryManager
        let providers = env.pluginManager.officialFirstCatalogProviders()
        let lyricCache = env.lyricCacheStore
        let targetLUFS = env.equalizerSettings.targetLUFS

        let inputs: [PipelineTrackInput] = tracks.map { track in
            let extHint = FilenameMetadataParser.sourceFilename(for: track)
                .split(separator: ".")
                .last
                .map { String($0).lowercased() }
            return PipelineTrackInput(
                track: track,
                fileURL: nil,
                fileExtensionHint: extHint,
                fileAccessor: { body in
                    try await localManager.withTransientLocalURL(for: track, downloadIfNeeded: false) { url in
                        try await body(url)
                    }
                }
            )
        }

        let pipeline = LocalLibraryAutoOrganizerPipeline(
            loudnessAnalyzer: .shared,
            lyricCacheStore: lyricCache
        )

        let organizeHandler: (@Sendable () async -> Int)?
        if runOptions.organizeSandboxFolders {
            organizeHandler = {
                await MainActor.run {
                    localManager.organizeSandboxFilesByArtistAlbum()
                }
            }
        } else {
            organizeHandler = nil
        }

        let artworkFetcher: @Sendable (URL) async -> Data? = { url in
            guard !AppExperienceModesStore.isOffline else { return nil }
            guard let (raw, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: raw) else {
                return nil
            }
            return image.jpegData(compressionQuality: 0.85)
        }

        runTask = Task {
            let result = await pipeline.run(
                items: inputs,
                providers: providers,
                options: runOptions,
                targetLUFS: targetLUFS,
                organizeSandboxHandler: organizeHandler,
                artworkDataFetcher: artworkFetcher,
                onProgress: { snapshot in
                    Task { @MainActor in
                        if let prev = lastActiveStage, prev != snapshot.stage {
                            completedStages.insert(prev)
                        }
                        lastActiveStage = snapshot.stage
                        progress = snapshot
                    }
                }
            )
            await MainActor.run {
                if let prev = lastActiveStage, !result.wasCancelled {
                    completedStages.insert(prev)
                }
                summary = result
                isRunning = false
                if !result.isDryRun && (result.tagsWrittenCount > 0 || result.organizedFolderCount > 0) {
                    bannerMessage = "整理完成：已回写 \(result.tagsWrittenCount) 个音频标签，归档 \(result.organizedFolderCount) 个沙盒文件。"
                }
            }
        }
    }

    private func cancelPipeline() {
        runTask?.cancel()
        runTask = nil
        isRunning = false
    }

    private func applyScrapedMetadataOverrides(from summary: LocalPipelineSummary) async {
        isApplyingOverrides = true
        defer { isApplyingOverrides = false }

        var applied = 0
        for report in summary.reports {
            guard let scraped = report.scrapedMetadata else { continue }
            let base = env.localLibraryManager.baseTrack(for: report.track)
            var coverJPEG: Data?
            if !AppExperienceModesStore.isOffline, let artURL = scraped.artworkURL,
               let (raw, resp) = try? await URLSession.shared.data(from: artURL),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let image = UIImage(data: raw) {
                coverJPEG = image.jpegData(compressionQuality: 0.85)
            }
            if (try? env.localMetadataOverrideStore.saveOverride(
                title: scraped.matchedTitle,
                artist: scraped.matchedArtist,
                album: scraped.matchedAlbum,
                artworkJPEGData: coverJPEG,
                for: base
            )) != nil {
                let updated = env.localMetadataOverrideStore.applyOverride(to: base)
                env.libraryStore.updateTrackMetadata(updated)
                env.playerService.updateTrackMetadata(updated)
                applied += 1
            }
            if let lyricPayload = report.fetchedLyricPayload {
                env.lyricCacheStore.save(payload: lyricPayload, for: report.track)
            }
        }
        env.localLibraryManager.reapplyMetadataOverrides()
        bannerMessage = "已无损应用 \(applied) 首本地曲目的元数据与封面覆盖层（未改写磁盘原始母带）。"
    }

    private func filteredReports(from reports: [LocalPipelineTrackReport]) -> [LocalPipelineTrackReport] {
        switch activeFilter {
        case .all: return reports
        case .scraped: return reports.filter { $0.scrapedMetadata != nil }
        case .fakeLossless: return reports.filter { $0.losslessVerdict == .suspectedFake }
        case .duplicates: return reports.filter(\.isDuplicateCandidate)
        case .lyrics: return reports.filter { $0.fetchedLyricLineCount > 0 }
        case .lufs: return reports.filter { $0.integratedLUFS != nil }
        }
    }

    private func losslessTint(_ verdict: PipelineLosslessVerdict) -> Color {
        switch verdict {
        case .genuine: return AppTheme.accentMint
        case .suspectedFake: return AppTheme.accentRose
        case .lossy: return AppTheme.accentPrimary
        case .skipped: return AppTheme.textSecondary
        }
    }
}
