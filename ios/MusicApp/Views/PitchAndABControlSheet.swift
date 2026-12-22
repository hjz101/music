import MusicCore
import SwiftUI

/// Controls independent ±12 semitone pitch shift (decoupled from playback speed),
/// A-B repeat interval looping with micro-nudging, and vDSP energy-envelope chorus peak jump.
struct PitchAndABControlSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    /// Optional shared engine supplied by Phase 2 integrator; falls back to an internal instance.
    @State private var engine: ABRepeatAndChorusEngine
    @State private var selectedMaxLoops: Int? = nil
    @State private var statusBanner: String?

    private let onPitchShiftChanged: ((PitchShiftSettings) -> Void)?
    private let onApplyABLoop: ((TimeInterval, TimeInterval, Int?) -> Void)?
    private let onClearABLoop: (() -> Void)?

    private let pitchPresets: [(label: String, semitones: Double)] = [
        ("-5 降纯四", -5),
        ("-2 降全音", -2),
        ("-1 降半音", -1),
        ("原调", 0),
        ("+1 升半音", 1),
        ("+2 升全音", 2),
        ("+3 升小三", 3),
        ("+5 升纯四", 5)
    ]

    private let speedPresets: [Float] = [0.75, 1.0, 1.25, 1.5]
    private let loopCountOptions: [(label: String, value: Int?)] = [
        ("无限", nil),
        ("3 次", 3),
        ("5 次", 5),
        ("10 次", 10)
    ]

    init(
        engine: ABRepeatAndChorusEngine? = nil,
        onPitchShiftChanged: ((PitchShiftSettings) -> Void)? = nil,
        onApplyABLoop: ((TimeInterval, TimeInterval, Int?) -> Void)? = nil,
        onClearABLoop: (() -> Void)? = nil
    ) {
        self._engine = State(initialValue: engine ?? ABRepeatAndChorusEngine())
        self.onPitchShiftChanged = onPitchShiftChanged
        self.onApplyABLoop = onApplyABLoop
        self.onClearABLoop = onClearABLoop
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let track = env.playerService.currentTrack {
                            currentTrackBanner(track)
                        }

                        pitchShiftCard
                        abRepeatCard
                        chorusPeakCard

                        if let statusBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accentMint)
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
            .navigationTitle("变调与 A-B 复读")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                syncFromPlayerABLoop()
            }
        }
    }

    // MARK: - Current Track Banner

    private func currentTrackBanner(_ track: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 12)
                .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text("\(track.artist) · \(formatTime(env.playerService.currentTime)) / \(formatTime(env.playerService.duration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if env.equalizerSettings.pitchShift.isActive {
                GlassBadge(text: env.equalizerSettings.pitchShift.formattedLabel, tint: AppTheme.accentPrimary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 18)
    }

    // MARK: - Independent Pitch Shift (±12 Semitones)

    private var pitchShiftCard: some View {
        let pitch = env.equalizerSettings.pitchShift
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("独立升降调（±12 半音）", systemImage: "tuningfork")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("与播放倍速完全解耦 · 频率倍率 \(String(format: "%.3fx", pitch.frequencyRatio))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Button("重置") {
                    updatePitch(.neutral)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(pitch.isActive ? AppTheme.accentPrimary : AppTheme.textTertiary)
                .disabled(!pitch.isActive)
            }

            HStack(spacing: 12) {
                Button {
                    updatePitch(PitchShiftSettings(
                        semitones: pitch.semitones - 1,
                        cents: pitch.cents,
                        overlap: pitch.overlap
                    ))
                } label: {
                    Image(systemName: "minus")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(pitch.semitones <= PitchShiftSettings.minSemitones)

                VStack(spacing: 4) {
                    Text(pitch.formattedLabel)
                        .font(.title3.monospacedDigit().weight(.bold))
                        .foregroundStyle(pitch.isActive ? AppTheme.accentPrimary : AppTheme.textPrimary)
                    Slider(
                        value: Binding(
                            get: { env.equalizerSettings.pitchShift.semitones },
                            set: { newVal in
                                let snapped = (newVal * 2).rounded() / 2
                                updatePitch(PitchShiftSettings(
                                    semitones: snapped,
                                    cents: env.equalizerSettings.pitchShift.cents,
                                    overlap: env.equalizerSettings.pitchShift.overlap
                                ))
                            }
                        ),
                        in: PitchShiftSettings.minSemitones...PitchShiftSettings.maxSemitones
                    )
                    .tint(AppTheme.accentPrimary)
                }

                Button {
                    updatePitch(PitchShiftSettings(
                        semitones: pitch.semitones + 1,
                        cents: pitch.cents,
                        overlap: pitch.overlap
                    ))
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(AppTheme.surfacePill, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(pitch.semitones >= PitchShiftSettings.maxSemitones)
            }

            // Fine cents trim
            HStack(spacing: 10) {
                Text("音分微调")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Slider(
                    value: Binding(
                        get: { env.equalizerSettings.pitchShift.cents },
                        set: { newVal in
                            updatePitch(PitchShiftSettings(
                                semitones: env.equalizerSettings.pitchShift.semitones,
                                cents: newVal.rounded(),
                                overlap: env.equalizerSettings.pitchShift.overlap
                            ))
                        }
                    ),
                    in: -50...50
                )
                .tint(AppTheme.accentMint)
                Text(String(format: "%+d¢", Int(pitch.cents.rounded())))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 44, alignment: .trailing)
            }

            // Quick semitone presets
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pitchPresets, id: \.label) { preset in
                        let selected = abs(pitch.semitones - preset.semitones) < 0.05 && abs(pitch.cents) < 1.0
                        Button {
                            updatePitch(PitchShiftSettings(semitones: preset.semitones, cents: 0, overlap: pitch.overlap))
                        } label: {
                            Text(preset.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(selected ? Color.clear : AppTheme.borderHairline, lineWidth: 0.7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.35)

            // Decoupled playback speed strip
            HStack(spacing: 8) {
                Text("独立倍速")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                ForEach(speedPresets, id: \.self) { rate in
                    let isSelected = abs(env.playbackRate - rate) < 0.02
                    Button {
                        env.playbackRate = rate
                    } label: {
                        Text(String(format: "%.2gx", rate))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(isSelected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - A-B Repeat Card

    private var abRepeatCard: some View {
        let state = engine.abState
        let duration = max(0, env.playerService.duration)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("A-B 区间复读", systemImage: "repeat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(abSummaryText(state))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                if state.isActive {
                    GlassBadge(
                        text: state.isLooping ? "循环中" : "已设 A 点",
                        tint: state.isLooping ? AppTheme.accentMint : AppTheme.accentPrimary
                    )
                }
            }

            // A / B endpoints with ±0.5s micro-nudging
            HStack(spacing: 10) {
                abPointControl(
                    title: "起点 A",
                    time: state.startTime,
                    onMark: {
                        let now = env.playerService.currentTime
                        engine.markA(at: now)
                        if env.playerService.abLoop?.end != nil {
                            env.playerService.clearABLoop()
                        }
                        if env.playerService.abLoop == nil {
                            env.playerService.cycleABLoop()
                        }
                    },
                    onNudge: { delta in
                        engine.nudgeA(by: delta, trackDuration: duration)
                        notifyLoopRangeChanged()
                    }
                )

                abPointControl(
                    title: "终点 B",
                    time: state.endTime,
                    onMark: {
                        let now = env.playerService.currentTime
                        if engine.markB(at: now, maxLoops: selectedMaxLoops) {
                            if env.playerService.abLoop?.end == nil {
                                env.playerService.cycleABLoop()
                            }
                            notifyLoopRangeChanged()
                            statusBanner = "已开启 A-B 循环（\(formatTime(engine.abState.startTime ?? 0)) – \(formatTime(now))）"
                        } else {
                            statusBanner = "请先设 A 点，且 B 点需晚于 A 点至少 0.5 秒"
                        }
                    },
                    onNudge: { delta in
                        engine.nudgeB(by: delta, trackDuration: duration)
                        notifyLoopRangeChanged()
                    }
                )
            }

            // Loop count selector + Clear button
            HStack(spacing: 8) {
                ForEach(loopCountOptions, id: \.label) { opt in
                    let active = selectedMaxLoops == opt.value
                    Button {
                        selectedMaxLoops = opt.value
                        engine.setMaxLoops(opt.value)
                        notifyLoopRangeChanged()
                    } label: {
                        Text(opt.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(active ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(active ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if state.isActive || env.playerService.abLoop != nil {
                    Button(role: .destructive) {
                        engine.clearAB()
                        env.playerService.clearABLoop()
                        onClearABLoop?()
                        statusBanner = "已清除 A-B 复读区间"
                    } label: {
                        Label("清除", systemImage: "xmark.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func abPointControl(
        title: String,
        time: TimeInterval?,
        onMark: @escaping () -> Void,
        onNudge: @escaping (TimeInterval) -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Button(action: onMark) {
                VStack(spacing: 3) {
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(time.map(formatTime) ?? "--:--")
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(time != nil ? AppTheme.accentPrimary : AppTheme.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button("-0.5s") { onNudge(-0.5) }
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(time == nil)

                Button("+0.5s") { onNudge(0.5) }
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .buttonStyle(.plain)
                    .disabled(time == nil)
            }
        }
    }

    // MARK: - Chorus Peak Jump Card

    private var chorusPeakCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("副歌高潮智能定位", systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("基于 Accelerate vDSP 滑动能量包络自动识别高潮段")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Button {
                    Task { await runChorusDetection() }
                } label: {
                    if engine.isAnalyzingChorus {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("扫描", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .disabled(engine.isAnalyzingChorus || env.playerService.currentTrack == nil)
            }

            if let chorus = engine.detectedChorus {
                chorusEnvelopeView(chorus)

                HStack(spacing: 10) {
                    Button {
                        env.playerService.seek(to: chorus.startTime)
                        statusBanner = "已跳转至副歌起点 \(formatTime(chorus.startTime))"
                    } label: {
                        Label("跳至副歌", systemImage: "forward.end.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        if engine.applyDetectedChorusAsABLoop(maxLoops: selectedMaxLoops) {
                            notifyLoopRangeChanged()
                            env.playerService.seek(to: chorus.startTime)
                            statusBanner = "已将副歌段设为 A-B 复读区间"
                        }
                    } label: {
                        Label("设为副歌循环", systemImage: "repeat")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else if let error = engine.analysisError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentRose)
            } else {
                Text("点击「扫描」即可分析当前本地/已缓存音频的能量曲线，一键定位并循环副歌高潮段落。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private func chorusEnvelopeView(_ chorus: ChorusSection) -> some View {
        let total = max(1.0, chorus.trackDurationSeconds)
        let startRatio = chorus.startTime / total
        let endRatio = chorus.endTime / total
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("副歌区间：\(formatTime(chorus.startTime)) – \(formatTime(chorus.endTime))")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                GlassBadge(
                    text: "峰值 \(formatTime(chorus.peakTime)) · 置信 \(Int((chorus.confidence * 100).rounded()))%",
                    tint: AppTheme.accentMint
                )
            }

            GeometryReader { geo in
                let bars = chorus.envelopeNormalized
                let count = max(1, bars.count)
                let barWidth = max(1.5, (geo.size.width - CGFloat(count - 1) * 1.5) / CGFloat(count))
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                        let pos = Double(idx) / Double(count)
                        let inChorus = pos >= startRatio && pos <= endRatio
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(inChorus ? AppTheme.accentPrimary : AppTheme.textTertiary.opacity(0.35))
                            .frame(width: barWidth, height: max(4, CGFloat(level) * geo.size.height))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: 58)
            .padding(8)
            .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Helpers

    private func updatePitch(_ nextPitch: PitchShiftSettings) {
        var next = env.equalizerSettings
        next.pitchShift = nextPitch
        env.equalizerSettings = next
        onPitchShiftChanged?(nextPitch)
    }

    private func syncFromPlayerABLoop() {
        guard let existing = env.playerService.abLoop else { return }
        if let end = existing.end, end > existing.start {
            engine.setABRange(start: existing.start, end: end, maxLoops: selectedMaxLoops)
        } else {
            engine.markA(at: existing.start)
        }
    }

    private func notifyLoopRangeChanged() {
        if let start = engine.abState.startTime, let end = engine.abState.endTime {
            onApplyABLoop?(start, end, engine.abState.maxLoops)
        }
    }

    private func runChorusDetection() async {
        guard let track = env.playerService.currentTrack else { return }
        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        do {
            let localURL: URL
            var stopAccess: (() -> Void)?
            if track.sourceKind == .local {
                let resolved = try env.localLibraryManager.resolveLocalMediaSource(for: track)
                localURL = resolved.url
                if localURL.startAccessingSecurityScopedResource() {
                    stopAccess = { localURL.stopAccessingSecurityScopedResource() }
                }
            } else if let dl = env.downloadManager.localMediaSource(for: track) {
                localURL = dl.url
            } else if let cached = env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                localURL = cached.url
            } else {
                statusBanner = "在线流媒体尚未缓存完整文件，请等待缓存完成或下载后再扫描副歌"
                return
            }
            defer { stopAccess?() }
            await engine.analyzeChorus(fileURL: localURL, trackKey: track.id)
        } catch {
            statusBanner = "无法读取本地音频文件：\(error.localizedDescription)"
        }
    }

    private func abSummaryText(_ state: ABRepeatState) -> String {
        switch state.phase {
        case .idle:
            return "未设置复读区间"
        case .markASet(let start):
            return "已标记起点 A：\(formatTime(start))，请继续标记终点 B"
        case .looping(let start, let end, let completed, let maxLoops):
            let loopInfo = maxLoops.map { "\(completed)/\($0) 次" } ?? "无限循环（已 \(completed) 次）"
            return "\(formatTime(start)) – \(formatTime(end)) · \(loopInfo)"
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
