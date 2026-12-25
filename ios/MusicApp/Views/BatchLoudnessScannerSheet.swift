import MusicCore
import SwiftUI

struct BatchLoudnessScannerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var scanner = BatchLoudnessScanner(analyzer: .shared)
    @State private var progress = BatchLoudnessProgress()
    @State private var scanTask: Task<Void, Never>?
    @State private var forceRescan = false
    @State private var expandedAlbumKeys: Set<String> = []
    @State private var cachedTrackCount: Int = LoudnessAnalyzer.shared.cache.count
    @State private var cachedAlbumCount: Int = LoudnessAnalyzer.shared.cache.albumCount

    var body: some View {
        let settings = env.equalizerSettings
        let scannableTracks = collectScannableTracks()

        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        targetSettingsCard(settings: settings)
                        scanControlCard(scannableTracks: scannableTracks)
                        if progress.isRunning || progress.totalCount > 0 {
                            progressCard
                        }
                        if !progress.albumResults.isEmpty {
                            albumResultsSection(targetLUFS: settings.targetLUFS)
                        } else if !progress.isRunning {
                            emptyHintCard(scannableCount: scannableTracks.count)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("批量专辑响度扫描 (LUFS)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        cancelScan()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空缓存") {
                        LoudnessAnalyzer.shared.cache.clear()
                        refreshCacheStats()
                    }
                    .disabled(progress.isRunning || (cachedTrackCount == 0 && cachedAlbumCount == 0))
                }
            }
            .onDisappear {
                cancelScan()
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Target LUFS & ReplayGain Settings

    private func targetSettingsCard(settings: EqualizerSettings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { env.equalizerSettings.replayGainEnabled },
                    set: { enabled in
                        var next = env.equalizerSettings
                        next.replayGainEnabled = enabled
                        if enabled {
                            next.isEnabled = true
                            if next.replayGainMode == .off {
                                next.replayGainMode = .album
                            }
                        }
                        env.equalizerSettings = next
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用 ReplayGain / LUFS 响度均衡")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("已缓存 \(cachedTrackCount) 首曲目 · \(cachedAlbumCount) 张专辑增益")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Picker(
                "均衡策略",
                selection: Binding(
                    get: { env.equalizerSettings.replayGainMode },
                    set: { mode in
                        var next = env.equalizerSettings
                        next.replayGainMode = mode
                        if mode != .off {
                            next.replayGainEnabled = true
                            next.isEnabled = true
                        }
                        env.equalizerSettings = next
                    }
                )
            ) {
                ForEach(ReplayGainMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("目标响度标准 (Target LUFS)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(String(format: "%.0f LUFS", settings.targetLUFS))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LoudnessSettings.supportedTargetPresets, id: \.self) { preset in
                            let selected = abs(settings.targetLUFS - preset) < 0.2
                            Button {
                                var next = env.equalizerSettings
                                next.targetLUFS = preset
                                env.equalizerSettings = next
                            } label: {
                                Text(String(format: "%.0f LUFS", preset))
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Scan Controls

    private func scanControlCard(scannableTracks: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("可扫描离线曲库")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("发现 \(scannableTracks.count) 首本地/已下载音频，将按专辑分组计算 BS.1770 LUFS 与专辑增益")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
            }

            Toggle(isOn: $forceRescan) {
                Text("强制重新扫描已缓存曲目")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .tint(AppTheme.accentPrimary)
            .disabled(progress.isRunning)

            HStack(spacing: 10) {
                Button {
                    startScan(tracks: scannableTracks)
                } label: {
                    Label(
                        progress.isRunning ? "扫描中…" : "开始批量扫描",
                        systemImage: progress.isRunning ? "waveform.badge.magnifyingglass" : "play.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(AppTheme.accentInk, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(progress.isRunning || scannableTracks.isEmpty)

                if progress.isRunning {
                    Button {
                        cancelScan()
                    } label: {
                        Label("取消", systemImage: "xmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(AppTheme.accentRose.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Progress Card

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(
                    progress.isRunning
                        ? "正在分析：\(progress.currentAlbum)"
                        : (progress.isCancelled ? "扫描已取消" : "扫描完成")
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                Spacer()
                Text("\(progress.completedCount) / \(progress.totalCount)")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(AppTheme.accentPrimary)
            }

            ProgressView(value: progress.fractionCompleted)
                .tint(progress.isCancelled ? AppTheme.accentRose : AppTheme.accentMint)

            HStack {
                Text(progress.currentTitle.isEmpty ? "共生成 \(progress.albumResults.count) 张专辑增益报告" : progress.currentTitle)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                if progress.failedCount > 0 {
                    Text("跳过 \(progress.failedCount)")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.accentRose)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Album Results

    private func albumResultsSection(targetLUFS: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("专辑响度汇总 (\(progress.albumResults.count))")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)

            ForEach(progress.albumResults) { album in
                let isExpanded = expandedAlbumKeys.contains(album.albumKey)
                let gain = album.albumGainDB(targetLUFS: targetLUFS, preventClipping: true)

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        if isExpanded {
                            expandedAlbumKeys.remove(album.albumKey)
                        } else {
                            expandedAlbumKeys.insert(album.albumKey)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(album.albumName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text("\(album.artistSummary) · \(album.scannedTrackCount)/\(album.trackCount) 首")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                GlassBadge(
                                    text: String(format: "%+.1f dB", gain),
                                    tint: gain >= 0 ? AppTheme.accentMint : AppTheme.accentPrimary
                                )
                                Text(String(format: "%.1f LUFS · Peak %.1f dBTP", album.albumMeasurement.integratedLUFS, album.albumMeasurement.truePeakDBTP))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Divider().opacity(0.3)
                        VStack(spacing: 6) {
                            ForEach(album.tracks) { tr in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tr.title)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Text(tr.artist)
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textTertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(String(format: "%.1f LUFS", tr.measurement.integratedLUFS))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(AppTheme.textSecondary)
                                    Text(String(format: "%+.1f dB", tr.trackGainDB(targetLUFS: targetLUFS)))
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .frame(width: 52, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .glassCard(cornerRadius: 18)
            }
        }
    }

    private func emptyHintCard(scannableCount: Int) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "dial.medium.fill")
                .font(.title2)
                .foregroundStyle(AppTheme.accentPrimary)
            Text(
                scannableCount == 0
                    ? "当前暂无本地或已下载音频文件，请先导入本地歌曲或离线下载后再扫描。"
                    : "点击「开始批量扫描」，系统将按专辑计算能量均值 LUFS 并持久化专辑增益。"
            )
            .font(.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(22)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Actions

    private func collectScannableTracks() -> [Track] {
        var seen = Set<String>()
        var result: [Track] = []

        for track in env.localLibraryManager.allTracks {
            let key = "\(track.sourceId)::\(track.id)"
            if seen.insert(key).inserted {
                result.append(track)
            }
        }
        for record in env.downloadManager.downloadedRecords {
            guard let track = record.decodedTrack() else { continue }
            let key = "\(track.sourceId)::\(track.id)"
            if seen.insert(key).inserted {
                result.append(track)
            }
        }
        return result
    }

    private func startScan(tracks: [Track]) {
        cancelScan()
        let trackMap: [String: Track] = Dictionary(
            uniqueKeysWithValues: tracks.map { ("\($0.sourceId)::\($0.id)", $0) }
        )
        let items: [BatchLoudnessInputItem] = tracks.map { track in
            let key = "\(track.sourceId)::\(track.id)"
            let directURL = env.downloadManager.localMediaSource(for: track)?.url
            return BatchLoudnessInputItem(
                id: key,
                title: track.title,
                artist: track.artist,
                albumName: track.album,
                fileURL: directURL
            )
        }

        let currentScanner = scanner
        let force = forceRescan
        let localManager = env.localLibraryManager
        let downloadManager = env.downloadManager

        scanTask = Task {
            let final = await currentScanner.scan(
                items: items,
                forceRescan: force,
                measureItem: { item, shouldForce in
                    guard let track = trackMap[item.id] else { return nil }
                    if track.sourceKind == .local {
                        return try await localManager.withTransientLocalURL(for: track, downloadIfNeeded: false) { url in
                            try await LoudnessAnalyzer.shared.analyzeAndCache(
                                fileURL: url,
                                cacheKey: item.id,
                                forceRescan: shouldForce
                            )
                        }
                    } else if let media = await MainActor.run(body: { downloadManager.localMediaSource(for: track) }) {
                        return try await LoudnessAnalyzer.shared.analyzeAndCache(
                            fileURL: media.url,
                            cacheKey: item.id,
                            forceRescan: shouldForce
                        )
                    }
                    return nil
                },
                onProgress: { snapshot in
                    Task { @MainActor in
                        progress = snapshot
                        refreshCacheStats()
                    }
                }
            )
            await MainActor.run {
                progress = final
                refreshCacheStats()
            }
        }
    }

    private func cancelScan() {
        scanner.cancel()
        scanTask?.cancel()
        scanTask = nil
    }

    private func refreshCacheStats() {
        cachedTrackCount = LoudnessAnalyzer.shared.cache.count
        cachedAlbumCount = LoudnessAnalyzer.shared.cache.albumCount
    }
}
