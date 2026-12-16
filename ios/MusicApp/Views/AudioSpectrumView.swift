import MusicCore
import SwiftUI

enum AudioVisualizerStyle: String, CaseIterable, Identifiable {
    case spectrum
    case waveform
    case vuMeter
    case mirrorBars
    case auroraWave
    case floatingDots
    case beatPulse
    case neonRibbon

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spectrum: return "频谱"
        case .waveform: return "波形"
        case .vuMeter: return "VU"
        case .mirrorBars: return "镜像声波"
        case .auroraWave: return "极光波带"
        case .floatingDots: return "跃动粒子"
        case .beatPulse: return "心跳脉冲"
        case .neonRibbon: return "霓虹残影"
        }
    }

    var systemImage: String {
        switch self {
        case .spectrum: return "chart.bar.fill"
        case .waveform: return "waveform.path"
        case .vuMeter: return "slider.horizontal.2.square"
        case .mirrorBars: return "waveform"
        case .auroraWave: return "water.waves"
        case .floatingDots: return "circle.grid.3x3.fill"
        case .beatPulse: return "dot.radiowaves.left.and.right"
        case .neonRibbon: return "scribble.variable"
        }
    }

    var next: AudioVisualizerStyle {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .spectrum }
        return all[(idx + 1) % all.count]
    }
}

/// Lightweight mutable peak-hold tracker isolated from SwiftUI `@State` so Canvas frames stay warning-free.
@MainActor
private final class VisualizerPeakTracker {
    private var caps: [Float] = []

    func updatedCaps(for bands: [Float], count: Int) -> [Float] {
        if caps.count != count {
            caps = Array(repeating: 0, count: count)
        }
        for i in 0..<count {
            let level = i < bands.count ? min(1.0, max(0.0, bands[i])) : 0
            caps[i] = max(level, max(0, caps[i] - 0.026))
        }
        return caps
    }

    func reset() {
        for i in caps.indices {
            caps[i] = 0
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
    @State private var peakTracker = VisualizerPeakTracker()
    @State private var toastName: String?
    @State private var toastTask: Task<Void, Never>?

    private var style: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: styleRaw) ?? .spectrum
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let snapshot = isActive ? player.currentVisualizerSnapshot() : .silent(bandCount: max(4, barCount))
            let phase = timeline.date.timeIntervalSinceReferenceDate
            let caps = style == .floatingDots
                ? peakTracker.updatedCaps(for: snapshot.bands, count: min(max(4, barCount), max(4, snapshot.bands.count)))
                : []

            Canvas { context, size in
                let defaultColors = luminous
                    ? [
                        Color(red: 0.45, green: 0.56, blue: 1.0),
                        Color(red: 0.36, green: 0.88, blue: 0.84)
                    ]
                    : [
                        AppTheme.accentPrimary.opacity(0.90),
                        Color(red: 0.30, green: 0.68, blue: 0.96).opacity(0.84),
                        AppTheme.accentMint.opacity(0.86)
                    ]
                let palette = (accentColors?.isEmpty == false) ? accentColors! : defaultColors
                let primaryColor = palette.first ?? AppTheme.accentPrimary
                let secondaryColor = palette.last ?? AppTheme.accentSecondary
                let gradient = Gradient(colors: palette)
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
                case .mirrorBars:
                    drawMirrorBars(in: &context, size: size, bands: snapshot.bands, primary: primaryColor, shading: shading)
                case .auroraWave:
                    drawAuroraWave(in: &context, size: size, snapshot: snapshot, phase: phase, primary: primaryColor, secondary: secondaryColor)
                case .floatingDots:
                    drawFloatingDots(in: &context, size: size, bands: snapshot.bands, caps: caps, primary: primaryColor, shading: shading)
                case .beatPulse:
                    drawBeatPulse(in: &context, size: size, snapshot: snapshot, phase: phase, primary: primaryColor, secondary: secondaryColor)
                case .neonRibbon:
                    drawNeonRibbon(in: &context, size: size, waveform: snapshot.waveform, primary: primaryColor, secondary: secondaryColor, shading: shading)
                }
            }
            .frame(height: height)
        }
        .overlay {
            if let toastName {
                Text(toastName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            let nextStyle = style.next
            styleRaw = nextStyle.rawValue
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toastTask?.cancel()
            withAnimation(.easeOut(duration: 0.16)) {
                toastName = nextStyle.displayName
            }
            toastTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    toastName = nil
                }
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                peakTracker.reset()
            }
        }
        .onDisappear {
            toastTask?.cancel()
        }
        .accessibilityLabel("音频可视化：\(style.displayName)，轻点切换样式")
    }

    // MARK: - Classic Renderers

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

    // MARK: - New Rhythm Renderers

    private func drawMirrorBars(
        in context: inout GraphicsContext,
        size: CGSize,
        bands: [Float],
        primary: Color,
        shading: GraphicsContext.Shading
    ) {
        let count = min(max(8, barCount), bands.count)
        guard count > 0 else { return }
        let midY = size.height * 0.5
        let spacing: CGFloat = luminous ? 4.5 : 3.5
        let barWidth = max(2.4, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))

        var axis = Path()
        axis.move(to: CGPoint(x: 0, y: midY))
        axis.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(axis, with: .color(primary.opacity(0.22)), lineWidth: 1)

        // Symmetrical center-weighted frequency layout so the middle punches hardest.
        let half = max(1, count / 2)
        for i in 0..<count {
            let distFromCenter = abs(i - half)
            let bandIdx = min(bands.count - 1, distFromCenter * bands.count / half)
            let level = CGFloat(min(1.0, max(0.0, bands[bandIdx])))
            let totalH = max(4.0, level * size.height * 0.94)
            let x = CGFloat(i) * (barWidth + spacing)
            let rect = CGRect(x: x, y: midY - totalH * 0.5, width: barWidth, height: totalH)
            let pill = Path(roundedRect: rect, cornerRadius: barWidth * 0.5)
            context.fill(pill, with: shading)
        }
    }

    private func drawAuroraWave(
        in context: inout GraphicsContext,
        size: CGSize,
        snapshot: AudioVisualizerSnapshot,
        phase: TimeInterval,
        primary: Color,
        secondary: Color
    ) {
        let waveform = snapshot.waveform
        guard waveform.count >= 4 else { return }
        let midY = size.height * 0.5
        let rms = CGFloat((snapshot.leftLevel + snapshot.rightLevel) * 0.5)
        let amp = max(4.0, size.height * 0.44)

        let layerConfigs: [(shift: Double, scale: CGFloat, color: Color, fillAlpha: Double, lineWidth: CGFloat)] = [
            (0.0, 1.0, primary, 0.22, 2.0),
            (1.7, 0.72, secondary, 0.16, 1.4)
        ]

        for cfg in layerConfigs {
            let points = smoothWavePoints(
                waveform: waveform,
                size: size,
                midY: midY,
                amp: amp * cfg.scale,
                phase: phase * 2.4 + cfg.shift,
                rmsFloor: max(0.06, rms * 0.35)
            )
            let curve = quadraticSmoothPath(points: points)

            var fillPath = curve
            fillPath.addLine(to: CGPoint(x: size.width, y: midY))
            fillPath.addLine(to: CGPoint(x: 0, y: midY))
            fillPath.closeSubpath()

            context.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [cfg.color.opacity(cfg.fillAlpha), cfg.color.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.stroke(
                curve,
                with: .linearGradient(
                    Gradient(colors: [cfg.color.opacity(0.35), cfg.color.opacity(0.95), secondary.opacity(0.85), cfg.color.opacity(0.35)]),
                    startPoint: CGPoint(x: 0, y: midY),
                    endPoint: CGPoint(x: size.width, y: midY)
                ),
                style: StrokeStyle(lineWidth: cfg.lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }

    private func drawFloatingDots(
        in context: inout GraphicsContext,
        size: CGSize,
        bands: [Float],
        caps: [Float],
        primary: Color,
        shading: GraphicsContext.Shading
    ) {
        let count = min(max(4, barCount), bands.count)
        guard count > 0 else { return }
        let slotW = size.width / CGFloat(count)
        let dotR = min(4.2, max(2.4, slotW * 0.28))
        let usableH = max(dotR * 2, size.height - dotR * 2 - 4)

        for i in 0..<count {
            let level = CGFloat(min(1.0, max(0.0, bands[i])))
            let cap = i < caps.count ? CGFloat(min(1.0, max(0.0, caps[i]))) : level
            let cx = slotW * (CGFloat(i) + 0.5)
            let cy = size.height - dotR - 2 - level * usableH

            // Faint vertical track column
            let colRect = CGRect(x: cx - dotR * 0.55, y: 2, width: dotR * 1.1, height: size.height - 4)
            context.fill(Path(roundedRect: colRect, cornerRadius: dotR * 0.55), with: .color(.secondary.opacity(0.09)))

            // Soft orb halo
            let haloR = dotR * 1.85
            let haloRect = CGRect(x: cx - haloR, y: cy - haloR, width: haloR * 2, height: haloR * 2)
            context.fill(Path(ellipseIn: haloRect), with: .color(primary.opacity(0.18 + Double(level) * 0.22)))

            // Bright core orb
            let dotRect = CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2)
            context.fill(Path(ellipseIn: dotRect), with: shading)

            // Gravity-decaying peak cap
            let capY = max(1.5, size.height - dotR - 2 - cap * usableH - dotR - 2.5)
            let capW = max(4.0, slotW * 0.52)
            let capRect = CGRect(x: cx - capW * 0.5, y: capY, width: capW, height: 2.0)
            context.fill(
                Path(roundedRect: capRect, cornerRadius: 1.0),
                with: .color(Color.white.opacity(0.55 + Double(cap) * 0.35))
            )
        }
    }

    private func drawBeatPulse(
        in context: inout GraphicsContext,
        size: CGSize,
        snapshot: AudioVisualizerSnapshot,
        phase: TimeInterval,
        primary: Color,
        secondary: Color
    ) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let lowCount = min(5, snapshot.bands.count)
        let bass = lowCount > 0
            ? CGFloat(snapshot.bands[0..<lowCount].reduce(0, +) / Float(lowCount))
            : 0
        let rms = CGFloat((snapshot.leftLevel + snapshot.rightLevel) * 0.5)
        let energy = min(1.0, max(0.0, bass * 0.65 + rms * 0.35))

        // Horizontal tapered energy beam
        var beam = Path()
        beam.move(to: CGPoint(x: 0, y: center.y))
        beam.addLine(to: CGPoint(x: size.width, y: center.y))
        context.stroke(
            beam,
            with: .linearGradient(
                Gradient(colors: [.clear, primary.opacity(0.28 + Double(energy) * 0.35), Color.white.opacity(0.75), secondary.opacity(0.28 + Double(energy) * 0.35), .clear]),
                startPoint: CGPoint(x: 0, y: center.y),
                endPoint: CGPoint(x: size.width, y: center.y)
            ),
            lineWidth: 1.4 + energy * 1.4
        )

        // 4 expanding concentric pulse rings radiating outward
        let ringCount = 4
        let maxRx = size.width * 0.42
        let maxRy = size.height * 0.46
        for i in 0..<ringCount {
            let p = CGFloat((phase * 0.72 + Double(i) / Double(ringCount)).truncatingRemainder(dividingBy: 1.0))
            let rx = max(6, p * maxRx * (0.65 + energy * 0.45))
            let ry = max(4, p * maxRy * (0.72 + energy * 0.35))
            let alpha = Double(1.0 - p) * (0.18 + Double(energy) * 0.58)
            guard alpha > 0.01 else { continue }
            let ringRect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
            context.stroke(
                Path(ellipseIn: ringRect),
                with: .color((i.isMultiple(of: 2) ? primary : secondary).opacity(alpha)),
                lineWidth: max(1.0, (1.0 - p) * 2.2)
            )
        }

        // Luminous beating center core
        let haloR = max(8, size.height * (0.28 + energy * 0.24))
        let haloRect = CGRect(x: center.x - haloR, y: center.y - haloR, width: haloR * 2, height: haloR * 2)
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [Color.white.opacity(0.85), primary.opacity(0.55), .clear]),
                center: center,
                startRadius: 1,
                endRadius: haloR
            )
        )
        let coreR = max(3.5, size.height * (0.12 + energy * 0.09))
        let coreRect = CGRect(x: center.x - coreR, y: center.y - coreR, width: coreR * 2, height: coreR * 2)
        context.fill(Path(ellipseIn: coreRect), with: .color(.white.opacity(0.95)))
    }

    private func drawNeonRibbon(
        in context: inout GraphicsContext,
        size: CGSize,
        waveform: [Float],
        primary: Color,
        secondary: Color,
        shading: GraphicsContext.Shading
    ) {
        guard waveform.count >= 4 else { return }
        let midY = size.height * 0.5
        let amp = max(4, size.height * 0.44)

        // Two phase-shifted ghost trail ribbons
        let ghost1 = quadraticSmoothPath(points: shiftedWaveformPoints(waveform: waveform, size: size, midY: midY, amp: amp * 0.78, sampleShift: 4, invert: true))
        let ghost2 = quadraticSmoothPath(points: shiftedWaveformPoints(waveform: waveform, size: size, midY: midY, amp: amp * 0.54, sampleShift: 9, invert: false))

        context.stroke(ghost2, with: .color(secondary.opacity(0.24)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        context.stroke(ghost1, with: .color(primary.opacity(0.42)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

        // Main neon ribbon with soft outer bloom stroke + crisp inner core
        let mainPath = quadraticSmoothPath(points: shiftedWaveformPoints(waveform: waveform, size: size, midY: midY, amp: amp, sampleShift: 0, invert: false))
        context.stroke(mainPath, with: .color(primary.opacity(0.22)), style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
        context.stroke(mainPath, with: shading, style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
    }

    // MARK: - Curve Geometry Helpers

    private func smoothWavePoints(
        waveform: [Float],
        size: CGSize,
        midY: CGFloat,
        amp: CGFloat,
        phase: Double,
        rmsFloor: CGFloat
    ) -> [CGPoint] {
        let count = waveform.count
        let stepX = size.width / CGFloat(max(1, count - 1))
        var pts: [CGPoint] = []
        pts.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(max(1, count - 1))
            // Hanning window tapers edges cleanly to center line.
            let window = sin(t * .pi)
            let sample = CGFloat(min(1.0, max(-1.0, waveform[i])))
            let carrier = CGFloat(sin(Double(t) * .pi * 3.0 + phase)) * rmsFloor
            let y = midY - (sample * 0.85 + carrier) * amp * window
            pts.append(CGPoint(x: CGFloat(i) * stepX, y: y))
        }
        return pts
    }

    private func shiftedWaveformPoints(
        waveform: [Float],
        size: CGSize,
        midY: CGFloat,
        amp: CGFloat,
        sampleShift: Int,
        invert: Bool
    ) -> [CGPoint] {
        let count = waveform.count
        let stepX = size.width / CGFloat(max(1, count - 1))
        var pts: [CGPoint] = []
        pts.reserveCapacity(count)
        for i in 0..<count {
            let t = CGFloat(i) / CGFloat(max(1, count - 1))
            let window = sin(t * .pi)
            let srcIdx = (i + sampleShift) % count
            let raw = CGFloat(min(1.0, max(-1.0, waveform[srcIdx])))
            let signed = invert ? -raw : raw
            pts.append(CGPoint(x: CGFloat(i) * stepX, y: midY - signed * amp * window))
        }
        return pts
    }

    private func quadraticSmoothPath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
            path.addQuadCurve(to: mid, control: prev)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}
