import SwiftUI
import MusicCore

struct LosslessSpectrogramSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track

    @State private var result: AudioSpectrogramResult?
    @State private var isAnalyzing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        HStack(spacing: 12) {
                            ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 12)
                                .frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 18)

                        if isAnalyzing {
                            VStack(spacing: 10) {
                                ProgressView()
                                Text("正在采样全曲 40 帧执行 Accelerate FFT 频谱分析…")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(28)
                            .glassCard(cornerRadius: 20)
                        } else if let res = result {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(res.verdict.rawValue)
                                        .font(.headline)
                                        .foregroundStyle(verdictColor(res.verdict))
                                    Spacer()
                                    GlassBadge(
                                        text: String(format: "%.1f kHz", res.sampleRate / 1000.0),
                                        tint: verdictColor(res.verdict)
                                    )
                                }
                                Text(res.verdict.summary)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)

                                HStack(spacing: 12) {
                                    metricChip("有效高频截止", value: res.estimatedCutoffHz > 0
                                        ? String(format: "%.1f kHz", res.estimatedCutoffHz / 1000.0) : "未测得")
                                    if res.nyquistHz >= 20000 {
                                        metricChip("16–20kHz 均值", value: String(format: "%.0f dB", res.energyAbove16kDB))
                                    }
                                    metricChip("容器格式", value: res.fileExtension.uppercased())
                                }
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 20)

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("时频声谱热力图（0 Hz – \(String(format: "%.1f", res.nyquistHz / 1000.0)) kHz）")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    if res.nyquistHz > 16000 {
                                        Text(res.nyquistHz > 20000 ? "虚线：16 / 20 kHz" : "虚线：16 kHz")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                }

                                SpectrogramHeatmapCanvas(result: res)
                                    .frame(height: 240)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
                                    )
                            }
                            .padding(16)
                            .glassCard(cornerRadius: 20)
                        } else if let errorMessage {
                            VStack(spacing: 10) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.largeTitle)
                                    .foregroundStyle(AppTheme.accentRose)
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .glassCard(cornerRadius: 20)
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("真假无损频谱鉴定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                await runAnalysis()
            }
        }
    }

    private func verdictColor(_ verdict: LosslessAuthenticityVerdict) -> Color {
        switch verdict {
        case .inconclusive: return AppTheme.textSecondary
        case .hiResAuthentic, .cdLosslessAuthentic: return AppTheme.accentMint
        case .suspected320kTranscode: return Color.orange
        case .suspectedLowBitrateTranscode: return AppTheme.accentRose
        case .lossySource: return AppTheme.accentPrimary
        }
    }

    private func metricChip(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(AppTheme.textTertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(AppTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func runAnalysis() async {
        isAnalyzing = true
        errorMessage = nil
        defer { isAnalyzing = false }

        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        func analyze(_ url: URL) async throws -> AudioSpectrogramResult {
            try await Task.detached(priority: .userInitiated) {
                try AudioSpectrogramAnalyzer.analyze(fileURL: url)
            }.value
        }
        do {
            if track.sourceKind == .local {
                result = try await env.localLibraryManager.withTransientLocalURL(
                    for: track, downloadIfNeeded: true, analyze
                )
            } else if let source = env.downloadManager.localMediaSource(for: track)
                ?? env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                result = try await analyze(source.url)
            } else {
                errorMessage = "频谱鉴定需要读取完整音频文件。请先下载本曲，或完整播放一次触发「边听边存」后再鉴定。"
            }
        } catch {
            errorMessage = "无法解析该音频频谱：\(error.localizedDescription)"
        }
    }
}

private struct SpectrogramHeatmapCanvas: View {
    let result: AudioSpectrogramResult

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.04, green: 0.04, blue: 0.08)))
            let cols = result.columns
            guard !cols.isEmpty, let rows = cols.first?.count, rows > 0 else { return }

            let cellW = size.width / CGFloat(cols.count)
            let cellH = size.height / CGFloat(rows)

            for (cIdx, col) in cols.enumerated() {
                let x = CGFloat(cIdx) * cellW
                for (rIdx, val) in col.enumerated() {
                    let y = size.height - CGFloat(rIdx + 1) * cellH
                    let rect = CGRect(x: x, y: y, width: cellW + 0.6, height: cellH + 0.6)
                    ctx.fill(Path(rect), with: .color(magmaColor(for: Double(val))))
                }
            }

            // Reference frequency lines at 16 kHz and 20 kHz
            let refFreqs: [(hz: Double, label: String, color: Color)] = [
                (16000, "16kHz", Color.yellow.opacity(0.85)),
                (20000, "20kHz", Color.cyan.opacity(0.85))
            ]
            for ref in refFreqs where ref.hz < result.nyquistHz {
                let ratio = ref.hz / result.nyquistHz
                let y = size.height * (1.0 - CGFloat(ratio))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(ref.color), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ctx.draw(
                    Text(ref.label).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(ref.color),
                    at: CGPoint(x: size.width - 26, y: max(10, y - 8))
                )
            }
        }
    }

    private func magmaColor(for v: Double) -> Color {
        let t = max(0, min(1, v))
        if t < 0.25 {
            let p = t / 0.25
            return Color(red: 0.04 + 0.24 * p, green: 0.03 + 0.04 * p, blue: 0.10 + 0.34 * p)
        } else if t < 0.55 {
            let p = (t - 0.25) / 0.30
            return Color(red: 0.28 + 0.52 * p, green: 0.07 + 0.15 * p, blue: 0.44 + 0.06 * p)
        } else if t < 0.82 {
            let p = (t - 0.55) / 0.27
            return Color(red: 0.80 + 0.18 * p, green: 0.22 + 0.44 * p, blue: 0.50 - 0.32 * p)
        } else {
            let p = (t - 0.82) / 0.18
            return Color(red: 0.98 + 0.02 * p, green: 0.66 + 0.32 * p, blue: 0.18 + 0.64 * p)
        }
    }
}
