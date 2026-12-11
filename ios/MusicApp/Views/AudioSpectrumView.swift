import MusicCore
import SwiftUI

enum AudioVisualizerStyle: String, CaseIterable, Identifiable {
    case spectrum
    case waveform
    case vuMeter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spectrum: return "频谱"
        case .waveform: return "波形"
        case .vuMeter: return "VU"
        }
    }

    var next: AudioVisualizerStyle {
        switch self {
        case .spectrum: return .waveform
        case .waveform: return .vuMeter
        case .vuMeter: return .spectrum
        }
    }
}

struct AudioSpectrumView: View {
    let player: AudioPlayerService
    let isActive: Bool
    var barCount: Int = 24
    var height: CGFloat = 26
    var luminous: Bool = false
    var accentColors: [Color]? = nil

    @AppStorage("com.hjz101.music.visualizerStyle") private var styleRaw: String = AudioVisualizerStyle.spectrum.rawValue

    private var style: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: styleRaw) ?? .spectrum
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { _ in
            let snapshot = isActive ? player.currentVisualizerSnapshot() : .silent(bandCount: max(4, barCount))
            Canvas { context, size in
                let defaultColors = luminous
                    ? [
                        Color(red: 0.45, green: 0.56, blue: 1.0),
                        Color(red: 0.36, green: 0.88, blue: 0.84)
                    ]
                    : [
                        AppTheme.accentPrimary.opacity(0.88),
                        Color(red: 0.30, green: 0.68, blue: 0.96).opacity(0.82),
                        AppTheme.accentMint.opacity(0.85)
                    ]
                let gradient = Gradient(colors: (accentColors?.isEmpty == false) ? accentColors! : defaultColors)
                let shading = GraphicsContext.Shading.linearGradient(
                    gradient,
                    startPoint: CGPoint(x: 0, y: size.height),
                    endPoint: CGPoint(x: size.width, y: 0)
                )

                switch style {
                case .spectrum:
                    drawSpectrum(in: &context, size: size, bands: snapshot.bands, shading: shading)
                case .waveform:
                    drawWaveform(in: &context, size: size, waveform: snapshot.waveform, shading: shading)
                case .vuMeter:
                    drawVUMeter(in: &context, size: size, snapshot: snapshot, shading: shading)
                }
            }
            .frame(height: height)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            styleRaw = style.next.rawValue
        }
        .accessibilityLabel("音频可视化：\(style.displayName)，轻点切换样式")
    }

    private func drawSpectrum(
        in context: inout GraphicsContext,
        size: CGSize,
        bands: [Float],
        shading: GraphicsContext.Shading
    ) {
        let count = min(max(4, barCount), bands.count)
        guard count > 0 else { return }
        let spacing: CGFloat = luminous ? 4 : 3
        let totalSpacing = spacing * CGFloat(count - 1)
        let barWidth = max(2, (size.width - totalSpacing) / CGFloat(count))
        let minBarHeight: CGFloat = 3

        for i in 0..<count {
            let level = CGFloat(min(1.0, max(0.0, bands[i])))
            let barHeight = max(minBarHeight, level * size.height)
            let x = CGFloat(i) * (barWidth + spacing)
            let y = size.height - barHeight
            let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
            context.fill(Path(roundedRect: rect, cornerRadius: barWidth * 0.5), with: shading)
        }
    }

    private func drawWaveform(
        in context: inout GraphicsContext,
        size: CGSize,
        waveform: [Float],
        shading: GraphicsContext.Shading
    ) {
        guard waveform.count >= 2 else { return }
        let midY = size.height * 0.5
        let amp = max(2, size.height * 0.45)
        let stepX = size.width / CGFloat(waveform.count - 1)

        // Subtle center baseline
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: midY))
        baseline.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(baseline, with: .color(.secondary.opacity(0.18)), lineWidth: 1)

        var wavePath = Path()
        for i in waveform.indices {
            let x = CGFloat(i) * stepX
            let sample = CGFloat(min(1.0, max(-1.0, waveform[i])))
            let y = midY - sample * amp
            if i == 0 {
                wavePath.move(to: CGPoint(x: x, y: y))
            } else {
                wavePath.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.stroke(
            wavePath,
            with: shading,
            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawVUMeter(
        in context: inout GraphicsContext,
        size: CGSize,
        snapshot: AudioVisualizerSnapshot,
        shading: GraphicsContext.Shading
    ) {
        let rowSpacing: CGFloat = max(4, size.height * 0.2)
        let barHeight = max(5, (size.height - rowSpacing) * 0.5)
        let channels: [(level: Float, peak: Float, y: CGFloat)] = [
            (snapshot.leftLevel, snapshot.leftPeak, 0),
            (snapshot.rightLevel, snapshot.rightPeak, barHeight + rowSpacing)
        ]

        for ch in channels {
            let trackRect = CGRect(x: 0, y: ch.y, width: size.width, height: barHeight)
            context.fill(
                Path(roundedRect: trackRect, cornerRadius: barHeight * 0.5),
                with: .color(.secondary.opacity(luminous ? 0.22 : 0.14))
            )

            let lvlW = max(barHeight, CGFloat(min(1.0, max(0.0, ch.level))) * size.width)
            let fillRect = CGRect(x: 0, y: ch.y, width: lvlW, height: barHeight)
            context.fill(
                Path(roundedRect: fillRect, cornerRadius: barHeight * 0.5),
                with: shading
            )

            let peakX = min(size.width - 3, max(0, CGFloat(min(1.0, max(0.0, ch.peak))) * size.width))
            if ch.peak > 0.05 {
                let peakColor: Color = ch.peak > 0.88 ? .red : (ch.peak > 0.72 ? .orange : .white.opacity(0.9))
                let peakRect = CGRect(x: peakX, y: ch.y, width: 3, height: barHeight)
                context.fill(Path(roundedRect: peakRect, cornerRadius: 1.5), with: .color(peakColor))
            }
        }
    }
}
