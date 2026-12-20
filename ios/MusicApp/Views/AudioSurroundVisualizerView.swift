import MusicCore
import SwiftUI

/// Renders all 8 `AudioVisualizerStyle` modes in a 360-degree surround halo directly around
/// the NowPlaying artwork stage, adapting its base contour to each `PlayerVisualStyle`.
struct AudioSurroundVisualizerView: View {
    let player: AudioPlayerService
    let visualStyle: PlayerVisualStyle
    let isActive: Bool
    let stageSize: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color
    /// Timestamp of the latest user cover-tap shockwave to briefly boost 360° aura energy.
    let tapImpulseDate: Date?

    @AppStorage("com.hjz101.music.visualizerStyle") private var styleRaw: String = AudioVisualizerStyle.spectrum.rawValue
    @State private var peakTracker = SurroundPeakTracker()
    @State private var toastName: String?
    @State private var toastTask: Task<Void, Never>?

    private var style: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: styleRaw) ?? .spectrum
    }

    private var outerPadding: CGFloat {
        stageSize < 200 ? 28 : 46
    }

    private var canvasWidth: CGFloat {
        let baseW = visualStyle == .cassette ? min(stageSize * 1.14, 336) : stageSize
        return baseW + outerPadding * 2
    }

    private var canvasHeight: CGFloat {
        let baseH: CGFloat = {
            switch visualStyle {
            case .cassette: return min(stageSize * 1.14, 336) * 0.64
            case .polaroidFilm: return stageSize * 1.06
            default: return stageSize
            }
        }()
        return baseH + outerPadding * 2
    }

    private var contourExponent: Double {
        switch visualStyle {
        case .vinyl, .pulseHalo, .goldenOrb: return 2.0
        case .frostedCover, .polaroidFilm: return 6.0
        case .cassette: return 8.0
        }
    }

    private var baseRadii: (rx: CGFloat, ry: CGFloat) {
        switch visualStyle {
        case .vinyl:
            let r = stageSize * 0.48
            return (r, r)
        case .pulseHalo:
            let r = stageSize * 0.44
            return (r, r)
        case .goldenOrb:
            let r = stageSize * 0.54
            return (r, r)
        case .cassette:
            let w = min(stageSize * 1.14, 336)
            return (w * 0.51, w * 0.33)
        case .polaroidFilm:
            return (stageSize * 0.52, stageSize * 0.55)
        case .frostedCover:
            let r = stageSize * 0.515
            return (r, r)
        }
    }

    var body: some View {
        let shouldAnimate = isActive || isTapImpulseFresh(at: Date())

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldAnimate)) { timeline in
            let now = timeline.date
            let phase = now.timeIntervalSinceReferenceDate
            let impulse = tapImpulseStrength(at: now)
            let snapshot = isActive ? player.currentVisualizerSnapshot() : .silent(bandCount: 24)
            let caps = style == .floatingDots
                ? peakTracker.updatedCaps(for: snapshot.bands, count: 48, boost: Float(impulse * 0.45))
                : []

            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radii = baseRadii
                let maxReach = max(18, outerPadding - 6)
                let exp = contourExponent
                let bands = boostedBands(snapshot.bands, impulse: Float(impulse))
                let avgLevel = CGFloat((snapshot.leftLevel + snapshot.rightLevel) * 0.5)
                let energy = min(1.0, avgLevel + CGFloat(impulse) * 0.55)

                let palette = [accentPrimary, accentSecondary, accentPrimary]
                let angularShading = GraphicsContext.Shading.conicGradient(
                    Gradient(colors: palette),
                    center: center,
                    angle: .radians(phase * 0.35)
                )

                // Expanding shockwave ring on user cover tap
                if impulse > 0.01 {
                    let waveProgress = 1.0 - impulse
                    let extra = CGFloat(waveProgress) * (maxReach + 12)
                    let shockPath = contourPath(
                        center: center,
                        rx: radii.rx + extra,
                        ry: radii.ry + extra,
                        exponent: exp,
                        samples: 72
                    )
                    context.stroke(
                        shockPath,
                        with: .color(accentPrimary.opacity(impulse * 0.62)),
                        lineWidth: 1.5 + CGFloat(impulse) * 2.5
                    )
                }

                switch style {
                case .spectrum:
                    drawSurroundSpectrum(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        bands: bands,
                        shading: angularShading
                    )
                case .waveform:
                    drawSurroundWaveform(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        waveform: snapshot.waveform,
                        impulse: CGFloat(impulse),
                        phase: phase,
                        shading: angularShading
                    )
                case .vuMeter:
                    drawSurroundVUMeter(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        bands: bands,
                        energy: energy
                    )
                case .mirrorBars:
                    drawSurroundMirrorBars(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        bands: bands,
                        shading: angularShading
                    )
                case .auroraWave:
                    drawSurroundAurora(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        bands: bands,
                        energy: energy,
                        phase: phase
                    )
                case .floatingDots:
                    drawSurroundFloatingDots(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        bands: bands,
                        caps: caps,
                        phase: phase
                    )
                case .beatPulse:
                    drawSurroundBeatPulse(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        energy: energy,
                        phase: phase
                    )
                case .neonRibbon:
                    drawSurroundNeonRibbon(
                        in: &context,
                        center: center,
                        rx: radii.rx,
                        ry: radii.ry,
                        exponent: exp,
                        maxReach: maxReach,
                        waveform: snapshot.waveform,
                        energy: energy,
                        phase: phase,
                        shading: angularShading
                    )
                }
            }
            .frame(width: canvasWidth, height: canvasHeight)
        }
        .overlay(alignment: .bottom) {
            if let toastName {
                Text("环绕动效 · \(toastName)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            cycleVisualizerStyle()
        }
        .onChange(of: isActive) { _, active in
            if !active { peakTracker.reset() }
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
        }
    }

    private func cycleVisualizerStyle() {
        let nextStyle = style.next
        styleRaw = nextStyle.rawValue
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            toastName = nextStyle.displayName
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                toastName = nil
            }
        }
    }

    private func isTapImpulseFresh(at now: Date) -> Bool {
        guard let tapImpulseDate else { return false }
        return now.timeIntervalSince(tapImpulseDate) < 0.72
    }

    private func tapImpulseStrength(at now: Date) -> Double {
        guard let tapImpulseDate else { return 0 }
        let elapsed = now.timeIntervalSince(tapImpulseDate)
        guard elapsed >= 0, elapsed < 0.68 else { return 0 }
        let t = elapsed / 0.68
        return pow(1.0 - t, 1.8)
    }

    private func boostedBands(_ raw: [Float], impulse: Float) -> [Float] {
        guard impulse > 0.005 else { return raw }
        return raw.map { min(1.0, $0 + impulse * 0.42) }
    }

    // MARK: - Superellipse Contour Geometry

    private func contourPoint(
        angle: Double,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent n: Double,
        offset: CGFloat = 0
    ) -> CGPoint {
        let c = cos(angle)
        let s = sin(angle)
        let denom = pow(pow(abs(c), n) + pow(abs(s), n), 1.0 / n)
        let safeDenom = max(0.0001, denom)
        let baseX = (c / safeDenom) * Double(rx)
        let baseY = (s / safeDenom) * Double(ry)
        let len = max(0.0001, hypot(baseX, baseY))
        let nx = baseX / len
        let ny = baseY / len
        return CGPoint(
            x: center.x + CGFloat(baseX + nx * Double(offset)),
            y: center.y + CGFloat(baseY + ny * Double(offset))
        )
    }

    private func contourPath(
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent n: Double,
        samples: Int
    ) -> Path {
        var path = Path()
        for i in 0..<samples {
            let angle = (Double(i) / Double(samples)) * .pi * 2.0 - .pi / 2.0
            let pt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: n)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    private func sampledLevel(at index: Int, total: Int, from bands: [Float]) -> CGFloat {
        guard !bands.isEmpty else { return 0.06 }
        // Mirror around the ring so the seam at 12 o'clock is seamless.
        let half = max(1, total / 2)
        let folded = index < half ? index : (total - 1 - index)
        let normalized = Double(folded) / Double(max(1, half - 1))
        let bandIdx = min(bands.count - 1, max(0, Int((normalized * Double(bands.count - 1)).rounded())))
        return CGFloat(min(1.0, max(0.04, bands[bandIdx])))
    }

    // MARK: - 1. 360° Spectrum Rays

    private func drawSurroundSpectrum(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        bands: [Float],
        shading: GraphicsContext.Shading
    ) {
        let rayCount = 64
        for i in 0..<rayCount {
            let angle = (Double(i) / Double(rayCount)) * .pi * 2.0 - .pi / 2.0
            let level = sampledLevel(at: i, total: rayCount, from: bands)
            let rayLen = 4.0 + level * (maxReach - 4.0)
            let p0 = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: 4)
            let p1 = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: 4 + rayLen)
            var ray = Path()
            ray.move(to: p0)
            ray.addLine(to: p1)
            context.stroke(
                ray,
                with: shading,
                style: StrokeStyle(lineWidth: 2.8, lineCap: .round)
            )
        }
    }

    // MARK: - 2. 360° Closed Waveform Ring

    private func drawSurroundWaveform(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        waveform: [Float],
        impulse: CGFloat,
        phase: Double,
        shading: GraphicsContext.Shading
    ) {
        let samples = 96
        var path = Path()
        for i in 0..<samples {
            let t = Double(i) / Double(samples)
            let angle = t * .pi * 2.0 - .pi / 2.0
            let wfVal: CGFloat = {
                guard !waveform.isEmpty else { return 0 }
                let idx = Int(t * Double(waveform.count)) % waveform.count
                return CGFloat(waveform[idx])
            }()
            let ripple = sin(angle * 6.0 + phase * 3.0) * 0.14 * Double(impulse)
            let disp = 12.0 + (abs(wfVal) * 0.85 + CGFloat(ripple) + impulse * 0.35) * (maxReach - 14.0)
            let pt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: disp)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        context.stroke(path, with: .color(accentPrimary.opacity(0.28)), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
        context.stroke(path, with: shading, style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
    }

    // MARK: - 3. 360° Segmented VU Meter Rings

    private func drawSurroundVUMeter(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        bands: [Float],
        energy: CGFloat
    ) {
        let segments = 36
        let tiers = 4
        let tierStep = (maxReach - 8.0) / CGFloat(tiers)
        for i in 0..<segments {
            let a0 = (Double(i) / Double(segments)) * .pi * 2.0 - .pi / 2.0
            let a1 = (Double(i) + 0.62) / Double(segments) * .pi * 2.0 - .pi / 2.0
            let level = sampledLevel(at: i, total: segments, from: bands) * 0.72 + energy * 0.28
            let litTiers = max(1, Int((level * CGFloat(tiers)).rounded()))
            for tier in 0..<tiers {
                let isLit = tier < litTiers
                let offset = 6.0 + CGFloat(tier) * tierStep
                let p0 = contourPoint(angle: a0, center: center, rx: rx, ry: ry, exponent: exponent, offset: offset)
                let p1 = contourPoint(angle: a1, center: center, rx: rx, ry: ry, exponent: exponent, offset: offset)
                var seg = Path()
                seg.move(to: p0)
                seg.addLine(to: p1)
                let tierColor: Color = {
                    if !isLit { return Color.white.opacity(0.10) }
                    if tier == tiers - 1 { return AppTheme.accentRose.opacity(0.92) }
                    if tier == tiers - 2 { return accentSecondary.opacity(0.90) }
                    return accentPrimary.opacity(0.85)
                }()
                context.stroke(seg, with: .color(tierColor), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
            }
        }
    }

    // MARK: - 4. 360° Mirror Petals

    private func drawSurroundMirrorBars(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        bands: [Float],
        shading: GraphicsContext.Shading
    ) {
        let count = 48
        let midOffset: CGFloat = 14.0
        for i in 0..<count {
            let angle = (Double(i) / Double(count)) * .pi * 2.0 - .pi / 2.0
            let level = sampledLevel(at: i, total: count, from: bands)
            let halfSpan = 2.5 + level * ((maxReach - 14.0) * 0.85)
            let inner = max(2.0, midOffset - halfSpan * 0.42)
            let outer = min(maxReach + 2, midOffset + halfSpan)
            let p0 = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: inner)
            let p1 = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: outer)
            var bar = Path()
            bar.move(to: p0)
            bar.addLine(to: p1)
            context.stroke(bar, with: shading, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        }
    }

    // MARK: - 5. 360° Aurora Silk Ribbons

    private func drawSurroundAurora(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        bands: [Float],
        energy: CGFloat,
        phase: Double
    ) {
        let layers: [(speed: Double, freq: Double, baseOff: CGFloat, width: CGFloat, color: Color)] = [
            (0.9, 3.0, 10, 11, accentPrimary.opacity(0.24)),
            (-1.3, 5.0, 15, 6.5, accentSecondary.opacity(0.32)),
            (1.7, 4.0, 12, 2.2, Color.white.opacity(0.55))
        ]
        let samples = 96
        for layer in layers {
            var path = Path()
            for i in 0..<samples {
                let angle = (Double(i) / Double(samples)) * .pi * 2.0 - .pi / 2.0
                let level = sampledLevel(at: i, total: samples, from: bands)
                let wave = sin(angle * layer.freq + phase * layer.speed)
                let amp = (0.35 + energy * 0.65) * (maxReach - 16.0) * 0.45
                let offset = layer.baseOff + level * 12.0 + CGFloat(wave) * amp
                let pt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: max(3, offset))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            context.stroke(path, with: .color(layer.color), style: StrokeStyle(lineWidth: layer.width, lineJoin: .round))
        }
    }

    // MARK: - 6. 360° Orbiting Floating Dots + Peak Caps

    private func drawSurroundFloatingDots(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        bands: [Float],
        caps: [Float],
        phase: Double
    ) {
        let count = 48
        let drift = phase * 0.14
        for i in 0..<count {
            let angle = (Double(i) / Double(count)) * .pi * 2.0 - .pi / 2.0 + drift
            let level = sampledLevel(at: i, total: count, from: bands)
            let cap = i < caps.count ? CGFloat(caps[i]) : level

            let dotOff = 6.0 + level * (maxReach - 12.0)
            let dotPt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: dotOff)
            let dotSize: CGFloat = 3.2 + level * 2.8
            let dotRect = CGRect(x: dotPt.x - dotSize / 2, y: dotPt.y - dotSize / 2, width: dotSize, height: dotSize)
            context.fill(Path(ellipseIn: dotRect), with: .color(accentPrimary.opacity(0.62 + level * 0.35)))

            let capOff = 10.0 + cap * (maxReach - 10.0)
            let capPt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: capOff)
            let capRect = CGRect(x: capPt.x - 1.8, y: capPt.y - 1.8, width: 3.6, height: 3.6)
            context.fill(Path(ellipseIn: capRect), with: .color(accentSecondary.opacity(0.92)))
        }
    }

    // MARK: - 7. 360° Beat Pulse Rings

    private func drawSurroundBeatPulse(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        energy: CGFloat,
        phase: Double
    ) {
        let ringCount = 3
        for idx in 0..<ringCount {
            let progress = (phase * 0.55 + Double(idx) / Double(ringCount)).truncatingRemainder(dividingBy: 1.0)
            let reach = 4.0 + CGFloat(progress) * (maxReach * (0.65 + energy * 0.45))
            let opacity = (1.0 - progress) * Double(0.32 + energy * 0.52)
            let path = contourPath(
                center: center,
                rx: rx + reach,
                ry: ry + reach,
                exponent: exponent,
                samples: 72
            )
            let color = idx % 2 == 0 ? accentPrimary : accentSecondary
            context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: 1.6 + CGFloat(1.0 - progress) * 2.0)
        }

        let coreBreath = 4.0 + energy * 10.0
        let corePath = contourPath(
            center: center,
            rx: rx + coreBreath,
            ry: ry + coreBreath,
            exponent: exponent,
            samples: 72
        )
        context.stroke(corePath, with: .color(accentPrimary.opacity(0.28 + Double(energy) * 0.38)), lineWidth: 5.5)
    }

    // MARK: - 8. 360° Neon Triple-Trail Ribbon

    private func drawSurroundNeonRibbon(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        exponent: Double,
        maxReach: CGFloat,
        waveform: [Float],
        energy: CGFloat,
        phase: Double,
        shading: GraphicsContext.Shading
    ) {
        let samples = 96
        func ribbonPath(phaseShift: Double, scale: CGFloat) -> Path {
            var p = Path()
            for i in 0..<samples {
                let t = Double(i) / Double(samples)
                let angle = t * .pi * 2.0 - .pi / 2.0
                let wf: CGFloat = {
                    guard !waveform.isEmpty else { return 0 }
                    let idx = Int(t * Double(waveform.count)) % waveform.count
                    return CGFloat(waveform[idx])
                }()
                let harmonic = sin(angle * 4.0 + phase * 2.4 + phaseShift) * 0.35
                let disp = 12.0 + (abs(wf) * 0.75 + CGFloat(harmonic) * (0.3 + energy * 0.7)) * (maxReach - 15.0) * scale
                let pt = contourPoint(angle: angle, center: center, rx: rx, ry: ry, exponent: exponent, offset: max(4, disp))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }

        let outer = ribbonPath(phaseShift: 0.7, scale: 1.05)
        let mid = ribbonPath(phaseShift: 0.0, scale: 1.0)
        context.stroke(outer, with: .color(accentSecondary.opacity(0.25)), style: StrokeStyle(lineWidth: 10, lineJoin: .round))
        context.stroke(mid, with: shading, style: StrokeStyle(lineWidth: 3.4, lineJoin: .round))
        context.stroke(mid, with: .color(Color.white.opacity(0.62)), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
    }
}

@MainActor
private final class SurroundPeakTracker {
    private var caps: [Float] = []

    func updatedCaps(for bands: [Float], count: Int, boost: Float) -> [Float] {
        if caps.count != count {
            caps = Array(repeating: 0, count: count)
        }
        let half = max(1, count / 2)
        for i in 0..<count {
            let folded = i < half ? i : (count - 1 - i)
            let norm = Double(folded) / Double(max(1, half - 1))
            let bIdx = bands.isEmpty ? 0 : min(bands.count - 1, max(0, Int((norm * Double(bands.count - 1)).rounded())))
            let level = bands.isEmpty ? 0 : min(1.0, max(0.0, bands[bIdx] + boost))
            caps[i] = max(level, max(0, caps[i] - 0.022))
        }
        return caps
    }

    func reset() {
        for i in caps.indices { caps[i] = 0 }
    }
}

// MARK: - Interactive Cover Tap Bursts (Ripples + Floating Notes)

struct CoverTapBurst: Identifiable {
    let id = UUID()
    let origin: CGPoint
    let createdAt: Date
    let isHeart: Bool
    let tint: Color
}

struct CoverTapInteractionOverlay: View {
    let bursts: [CoverTapBurst]

    private static let symbols = ["music.note", "sparkle", "music.quarternote.3", "star.fill", "music.note", "sparkle"]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: bursts.isEmpty)) { timeline in
            let now = timeline.date
            ZStack {
                ForEach(bursts) { burst in
                    let elapsed = now.timeIntervalSince(burst.createdAt)
                    let progress = min(1.0, max(0.0, elapsed / 0.82))
                    if progress < 1.0 {
                        // Luminous expanding tap ripple
                        Circle()
                            .strokeBorder(
                                burst.tint.opacity((1.0 - progress) * 0.72),
                                lineWidth: 2.2 * (1.0 - progress) + 0.6
                            )
                            .frame(width: 26 + progress * 146, height: 26 + progress * 146)
                            .position(burst.origin)

                        // Floating note / heart particles radiating from tap point
                        ForEach(0..<6, id: \.self) { idx in
                            let angle = (Double(idx) / 6.0) * .pi * 2.0 - .pi / 2.0 + Double(burst.id.hashValue % 17) * 0.1
                            let dist = 16.0 + progress * (54.0 + Double(idx % 3) * 14.0)
                            let dx = cos(angle) * dist
                            let dy = sin(angle) * dist - progress * 22.0
                            let alpha = progress < 0.2 ? (progress / 0.2) : (1.0 - (progress - 0.2) / 0.8)
                            let symbol = burst.isHeart ? (idx % 2 == 0 ? "heart.fill" : "sparkle") : Self.symbols[idx]

                            Image(systemName: symbol)
                                .font(.system(size: burst.isHeart ? 13 : 12, weight: .bold))
                                .foregroundStyle(burst.tint.opacity(alpha * 0.92))
                                .scaleEffect(0.65 + (1.0 - progress) * 0.55)
                                .position(x: burst.origin.x + dx, y: burst.origin.y + dy)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}
