import MusicCore
import SwiftUI

struct SmartDJCrossfadeSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var analysisByKey: [String: TrackBPMAnalysis] = [:]
    @State private var selectedOutgoingKey: String?
    @State private var selectedIncomingKey: String?
    @State private var isAnalyzing = false
    @State private var analyzeStatusText: String = ""
    @State private var analyzeTask: Task<Void, Never>?

    var body: some View {
        let tracks = collectAnalyzableTracks()
        let currentTrack = env.playerService.currentTrack
        let nextQueueTrack = resolveNextQueueTrack(after: currentTrack)
        let outTrack = tracks.first(where: { trackKey($0) == selectedOutgoingKey }) ?? currentTrack ?? tracks.first
        let inTrack = tracks.first(where: { trackKey($0) == selectedIncomingKey }) ?? nextQueueTrack ?? tracks.dropFirst().first
        let outAnalysis = outTrack.flatMap { analysisByKey[trackKey($0)] }
        let inAnalysis = inTrack.flatMap { analysisByKey[trackKey($0)] }
        let plan = SmartDJCrossfadePlanner.plan(
            outgoing: outAnalysis,
            incoming: inAnalysis,
            defaultCrossfadeSeconds: max(2.0, env.crossfadeDuration > 0 ? env.crossfadeDuration : 4.0),
            enabled: env.equalizerSettings.smartDJCrossfadeEnabled
        )

        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        smartDJToggleCard
                        transitionPreviewCard(
                            outgoingTrack: outTrack,
                            incomingTrack: inTrack,
                            outgoingAnalysis: outAnalysis,
                            incomingAnalysis: inAnalysis,
                            plan: plan
                        )
                        libraryBPMCard(tracks: tracks, currentTrack: currentTrack)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("BPM 检测与智能 DJ 混音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        analyzeTask?.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear {
                hydrateCachedAnalyses(for: tracks, current: currentTrack, next: nextQueueTrack)
            }
            .onDisappear {
                analyzeTask?.cancel()
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Toggle & Base Crossfade

    private var smartDJToggleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(
                isOn: Binding(
                    get: { env.equalizerSettings.smartDJCrossfadeEnabled },
                    set: { enabled in
                        var next = env.equalizerSettings
                        next.smartDJCrossfadeEnabled = enabled
                        env.equalizerSettings = next
                        if enabled && env.crossfadeDuration <= 0 {
                            env.crossfadeDuration = 4.0
                        }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用智能 DJ 节拍对齐混音")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("依据头尾 BPM 与节拍网格，将切歌重叠时长对齐至 4 拍或 8 拍整小节")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("基准交叉淡入淡出时长")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                    Spacer()
                    Text(env.crossfadeDuration <= 0 ? "关闭" : String(format: "%.1f 秒", env.crossfadeDuration))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                Slider(
                    value: Binding(
                        get: { env.crossfadeDuration },
                        set: { val in
                            env.crossfadeDuration = (val * 2).rounded() / 2
                        }
                    ),
                    in: 0...8
                )
                .tint(AppTheme.accentPrimary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Beat-Aligned Crossfade Preview

    private func transitionPreviewCard(
        outgoingTrack: Track?,
        incomingTrack: Track?,
        outgoingAnalysis: TrackBPMAnalysis?,
        incomingAnalysis: TrackBPMAnalysis?,
        plan: SmartDJCrossfadePlan
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("混音过渡预览", systemImage: "waveform.path.ecg.rectangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                if plan.alignedBeats > 0 {
                    GlassBadge(text: "\(plan.alignedBeats) 拍对齐", tint: AppTheme.accentMint)
                }
            }

            HStack(spacing: 10) {
                deckSlot(role: "切出 (Deck A)", track: outgoingTrack, analysis: outgoingAnalysis, tint: AppTheme.accentPrimary)
                Image(systemName: "arrow.right")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.textTertiary)
                deckSlot(role: "切入 (Deck B)", track: incomingTrack, analysis: incomingAnalysis, tint: AppTheme.accentMint)
            }

            // Visual overlap bar
            VStack(alignment: .leading, spacing: 6) {
                Text(plan.compatibilityDescription)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(plan.enabled ? AppTheme.accentMint : AppTheme.textSecondary)

                GeometryReader { geo in
                    let w = geo.size.width
                    let overlapW = max(48, min(w * 0.42, w * CGFloat(plan.overlapSeconds / 12.0)))
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AppTheme.accentPrimary.opacity(0.32))
                            .frame(width: (w + overlapW) * 0.5, height: 14)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(AppTheme.accentMint.opacity(0.36))
                            .frame(width: (w + overlapW) * 0.5, height: 14)
                            .offset(x: (w - overlapW) * 0.5)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.75), lineWidth: 1)
                            .frame(width: overlapW, height: 16)
                            .offset(x: (w - overlapW) * 0.5)
                    }
                }
                .frame(height: 18)

                HStack(spacing: 10) {
                    metricPill(title: "切出点", value: formatTime(plan.cueOutSeconds))
                    metricPill(title: "重叠混音", value: String(format: "%.2fs", plan.overlapSeconds))
                    metricPill(title: "切入首拍", value: formatTime(plan.cueInSeconds))
                    metricPill(title: "速度比", value: String(format: "%.2fx", plan.tempoRatio))
                }
            }

            if let outTrack = outgoingTrack {
                Button {
                    let targets = [outTrack, incomingTrack].compactMap { $0 }
                    analyzeTracks(targets)
                } label: {
                    Label(
                        isAnalyzing ? (analyzeStatusText.isEmpty ? "正在检测 BPM…" : analyzeStatusText) : "立即检测预览曲目 BPM",
                        systemImage: "metronome.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppTheme.accentInk, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isAnalyzing)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func deckSlot(
        role: String,
        track: Track?,
        analysis: TrackBPMAnalysis?,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(role)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
            Text(track?.title ?? "未选择曲目")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
            Text(track?.artist ?? "—")
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            if let analysis, analysis.bpm > 0 {
                Text(String(format: "%.1f BPM · %.0f%%", analysis.bpm, analysis.confidence * 100))
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundStyle(analysis.isReliable ? tint : AppTheme.textTertiary)
            } else {
                Text("未检测 BPM")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func metricPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(AppTheme.textTertiary)
            Text(value)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Local / Downloaded BPM Library

    private func libraryBPMCard(tracks: [Track], currentTrack: Track?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("离线曲库 BPM 列表 (\(tracks.count))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("点选「A / B」可预览任意两首曲目的节拍对齐混音方案")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Button {
                    analyzeTracks(Array(tracks.prefix(40)))
                } label: {
                    Text(isAnalyzing ? "分析中…" : "批量检测")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                .disabled(isAnalyzing || tracks.isEmpty)
            }

            if tracks.isEmpty {
                Text("暂无本地或已下载音频。导入本地歌曲或离线下载后即可分析 BPM。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
                    .padding(.vertical, 8)
            } else {
                ForEach(tracks.prefix(40), id: \.id) { track in
                    let key = trackKey(track)
                    let analysis = analysisByKey[key]
                    let isOut = selectedOutgoingKey == key || (selectedOutgoingKey == nil && currentTrack.map(trackKey) == key)
                    let isIn = selectedIncomingKey == key

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()

                        if let analysis, analysis.bpm > 0 {
                            GlassBadge(
                                text: String(format: "%.0f BPM", analysis.bpm),
                                tint: analysis.isReliable ? AppTheme.accentMint : AppTheme.textTertiary
                            )
                        } else {
                            Button {
                                analyzeTracks([track])
                            } label: {
                                Text("测速")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(AppTheme.surfacePill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isAnalyzing)
                        }

                        HStack(spacing: 4) {
                            deckAssignButton(label: "A", active: isOut, tint: AppTheme.accentPrimary) {
                                selectedOutgoingKey = key
                            }
                            deckAssignButton(label: "B", active: isIn, tint: AppTheme.accentMint) {
                                selectedIncomingKey = key
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func deckAssignButton(label: String, active: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.bold())
                .foregroundStyle(active ? .white : AppTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(active ? tint : AppTheme.surfacePill, in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    private func collectAnalyzableTracks() -> [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        if let cur = env.playerService.currentTrack, seen.insert(trackKey(cur)).inserted {
            result.append(cur)
        }
        for track in env.localLibraryManager.allTracks {
            if seen.insert(trackKey(track)).inserted {
                result.append(track)
            }
        }
        for record in env.downloadManager.downloadedRecords {
            guard let track = record.decodedTrack() else { continue }
            if seen.insert(trackKey(track)).inserted {
                result.append(track)
            }
        }
        return result
    }

    private func resolveNextQueueTrack(after current: Track?) -> Track? {
        guard let current else { return env.playerService.queue.first }
        let queue = env.playerService.queue
        if let idx = queue.firstIndex(where: { $0.id == current.id && $0.sourceId == current.sourceId }),
           idx + 1 < queue.count {
            return queue[idx + 1]
        }
        return nil
    }

    private func hydrateCachedAnalyses(for tracks: [Track], current: Track?, next: Track?) {
        var loaded = analysisByKey
        for track in tracks {
            let key = trackKey(track)
            if let cached = BPMAndBeatMixAnalyzer.shared.cache.analysis(forKey: key) {
                loaded[key] = cached
            }
        }
        analysisByKey = loaded
        if selectedOutgoingKey == nil, let current {
            selectedOutgoingKey = trackKey(current)
        }
        if selectedIncomingKey == nil, let next {
            selectedIncomingKey = trackKey(next)
        }
    }

    private func analyzeTracks(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        analyzeTask?.cancel()
        isAnalyzing = true
        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        let localManager = env.localLibraryManager
        let downloadManager = env.downloadManager
        let streamCache = env.streamCacheManager

        analyzeTask = Task {
            for (idx, track) in tracks.enumerated() {
                if Task.isCancelled { break }
                let key = "\(track.sourceId)::\(track.id)"
                await MainActor.run {
                    analyzeStatusText = "检测中 (\(idx + 1)/\(tracks.count))：\(track.title)"
                }
                do {
                    let result: TrackBPMAnalysis?
                    if track.sourceKind == .local {
                        result = try await localManager.withTransientLocalURL(for: track, downloadIfNeeded: false) { url in
                            try await BPMAndBeatMixAnalyzer.shared.analyzeAndCache(fileURL: url, cacheKey: key)
                        }
                    } else if let source = await MainActor.run(body: {
                        downloadManager.localMediaSource(for: track)
                            ?? streamCache.completeCachedSource(for: track, quality: quality)
                    }) {
                        result = try await BPMAndBeatMixAnalyzer.shared.analyzeAndCache(fileURL: source.url, cacheKey: key)
                    } else {
                        result = nil
                    }
                    if let result {
                        await MainActor.run {
                            analysisByKey[key] = result
                        }
                    }
                } catch {
                    continue
                }
            }
            await MainActor.run {
                isAnalyzing = false
                analyzeStatusText = ""
            }
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
