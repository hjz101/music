import MusicCore
import SwiftUI

enum PlayerVisualStyle: String, CaseIterable, Identifiable {
    case frostedCover
    case vinyl
    case cassette
    case pulseHalo
    case polaroidFilm
    case goldenOrb

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .frostedCover: return "毛玻璃"
        case .vinyl: return "黑胶"
        case .cassette: return "磁带"
        case .pulseHalo: return "脉冲声环"
        case .polaroidFilm: return "拍立得"
        case .goldenOrb: return "星轨光球"
        }
    }

    var systemImage: String {
        switch self {
        case .frostedCover: return "square.stack.3d.up.fill"
        case .vinyl: return "opticaldisc.fill"
        case .cassette: return "recordingtape"
        case .pulseHalo: return "circle.dotted.and.circle"
        case .polaroidFilm: return "photo.artframe"
        case .goldenOrb: return "sparkles"
        }
    }

    var next: PlayerVisualStyle {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .frostedCover }
        return all[(idx + 1) % all.count]
    }
}

struct PlayerVisualStageView: View {
    let style: PlayerVisualStyle
    let track: Track?
    let player: AudioPlayerService
    let isPlaying: Bool
    let isSceneActive: Bool
    let playbackRate: Float
    let size: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color
    var qualityBadge: String? = nil
    var tapImpulseDate: Date? = nil

    var body: some View {
        switch style {
        case .frostedCover:
            frostedCoverView
        case .vinyl:
            SpinningVinylStageView(
                track: track,
                isSpinning: isPlaying && isSceneActive,
                playbackRate: playbackRate,
                size: size,
                accentPrimary: accentPrimary
            )
        case .cassette:
            RetroCassetteStageView(
                track: track,
                isSpinning: isPlaying && isSceneActive,
                playbackRate: playbackRate,
                width: min(size * 1.14, 336),
                accentPrimary: accentPrimary,
                accentSecondary: accentSecondary
            )
        case .pulseHalo:
            PulseHaloStageView(
                track: track,
                player: player,
                isAnimating: isPlaying && isSceneActive,
                size: size,
                accentPrimary: accentPrimary,
                accentSecondary: accentSecondary
            )
        case .polaroidFilm:
            PolaroidFilmStageView(
                track: track,
                isPlaying: isPlaying,
                size: size,
                accentPrimary: accentPrimary,
                accentSecondary: accentSecondary,
                qualityBadge: qualityBadge
            )
        case .goldenOrb:
            GoldenOrbStageView(
                player: player,
                isPlaying: isPlaying,
                isSceneActive: isSceneActive,
                playbackRate: playbackRate,
                size: size,
                tapImpulseDate: tapImpulseDate
            )
        }
    }

    private var frostedCoverView: some View {
        ArtworkView(
            url: track?.artworkURL,
            seed: "\(track?.title ?? "music")-\(track?.artist ?? "")",
            cornerRadius: size < 200 ? 22 : 26,
            icon: "music.note",
            iconSize: size < 200 ? 46 : 68,
            ambientShadow: true
        )
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size < 200 ? 22 : 26, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accentPrimary.opacity(0.45), accentSecondary.opacity(0.25), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
        )
        .scaleEffect(isPlaying ? 1.0 : 0.93)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: isPlaying)
    }
}

private struct SpinningVinylStageView: View {
    let track: Track?
    let isSpinning: Bool
    let playbackRate: Float
    let size: CGFloat
    let accentPrimary: Color

    @State private var accumulatedAngle: Double = 0
    @State private var lastTickDate: Date?

    var body: some View {
        let discSize = size * 0.94
        let labelSize = discSize * 0.44

        ZStack(alignment: .topTrailing) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isSpinning)) { timeline in
                let angle = currentAngle(at: timeline.date)
                ZStack {
                    // Vinyl disc base with realistic grooves & radial sheen
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.14, green: 0.14, blue: 0.17),
                                    Color(red: 0.05, green: 0.05, blue: 0.07),
                                    Color(red: 0.11, green: 0.11, blue: 0.14),
                                    Color(red: 0.04, green: 0.04, blue: 0.06)
                                ],
                                center: .center,
                                startRadius: labelSize * 0.48,
                                endRadius: discSize * 0.5
                            )
                        )
                        .frame(width: discSize, height: discSize)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1.2)
                        }
                        .overlay {
                            // Subtle light sweep sheen
                            AngularGradient(
                                colors: [
                                    .clear,
                                    Color.white.opacity(0.14),
                                    .clear,
                                    Color.white.opacity(0.09),
                                    .clear
                                ],
                                center: .center
                            )
                            .clipShape(Circle())
                        }
                        .overlay {
                            ForEach([0.62, 0.72, 0.82, 0.91], id: \.self) { ratio in
                                Circle()
                                    .stroke(Color.white.opacity(0.055), lineWidth: 0.6)
                                    .frame(width: discSize * ratio, height: discSize * ratio)
                            }
                        }
                        .shadow(color: accentPrimary.opacity(0.28), radius: 22, y: 10)
                        .shadow(color: Color.black.opacity(0.32), radius: 14, y: 6)

                    // Center album art label
                    ArtworkView(
                        url: track?.artworkURL,
                        seed: "\(track?.title ?? "vinyl")-\(track?.artist ?? "")",
                        cornerRadius: labelSize * 0.5,
                        icon: "music.note",
                        iconSize: labelSize * 0.34
                    )
                    .frame(width: labelSize, height: labelSize)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5))

                    // Spindle hole
                    Circle()
                        .fill(Color.black.opacity(0.85))
                        .frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                }
                .rotationEffect(.degrees(angle))
            }
            .frame(width: size, height: size)

            // Stylized metallic tonearm pivoting onto/off the disc
            tonearmView
                .offset(x: -size * 0.04, y: -size * 0.02)
        }
        .frame(width: size, height: size)
        .onChange(of: isSpinning) { oldVal, newVal in
            let now = Date()
            if oldVal && !newVal, let last = lastTickDate {
                let dt = max(0, now.timeIntervalSince(last))
                accumulatedAngle = (accumulatedAngle + dt * 36.0 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
                lastTickDate = nil
            } else if !oldVal && newVal {
                lastTickDate = now
            }
        }
        .onChange(of: playbackRate) { oldRate, _ in
            guard isSpinning, let last = lastTickDate else { return }
            let now = Date()
            let dt = max(0, now.timeIntervalSince(last))
            accumulatedAngle = (accumulatedAngle + dt * 36.0 * Double(oldRate)).truncatingRemainder(dividingBy: 360.0)
            lastTickDate = now
        }
        .onAppear {
            lastTickDate = isSpinning ? Date() : nil
        }
    }

    private func currentAngle(at date: Date) -> Double {
        guard isSpinning, let last = lastTickDate else { return accumulatedAngle }
        let dt = max(0, date.timeIntervalSince(last))
        return (accumulatedAngle + dt * 36.0 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
    }

    private var tonearmView: some View {
        ZStack(alignment: .top) {
            // Pivot base
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.9), Color.gray.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 24, height: 24)
                .shadow(color: Color.black.opacity(0.25), radius: 4, y: 2)

            // Arm stem + cartridge head
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.92), Color.gray.opacity(0.65)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: 4.5, height: size * 0.30)

                RoundedRectangle(cornerRadius: 3)
                    .fill(accentPrimary)
                    .frame(width: 11, height: 18)
                    .rotationEffect(.degrees(16))
                    .offset(x: -2, y: -2)
            }
            .offset(y: 12)
        }
        .rotationEffect(.degrees(isSpinning ? 24 : 2), anchor: UnitPoint(x: 0.5, y: 0.10))
        .animation(.spring(response: 0.52, dampingFraction: 0.78), value: isSpinning)
    }
}

private struct RetroCassetteStageView: View {
    let track: Track?
    let isSpinning: Bool
    let playbackRate: Float
    let width: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color

    @State private var leftAccumulatedAngle: Double = 0
    @State private var rightAccumulatedAngle: Double = 0
    @State private var lastTickDate: Date?

    var body: some View {
        let height = width * 0.66
        let reelSize = height * 0.28

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isSpinning)) { timeline in
            let angles = currentAngles(at: timeline.date)

            ZStack {
                // Translucent frosted cassette shell
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accentPrimary.opacity(0.20), accentSecondary.opacity(0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(AppTheme.borderHairline, lineWidth: 1.1)
                    )
                    .shadow(color: accentPrimary.opacity(0.22), radius: 20, y: 10)

                VStack(spacing: 12) {
                    // Top printed cassette label sticker
                    HStack(spacing: 10) {
                        ArtworkView(
                            url: track?.artworkURL,
                            seed: "\(track?.title ?? "tape")-\(track?.artist ?? "")",
                            cornerRadius: 8,
                            icon: "recordingtape",
                            iconSize: 16
                        )
                        .frame(width: 36, height: 36)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track?.title ?? "SIDE A · MUSIC")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(track?.artist ?? "Hi-Fi Chrome Type II")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("SIDE A")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                LinearGradient(colors: [accentPrimary, accentSecondary], startPoint: .leading, endPoint: .trailing),
                                in: Capsule()
                            )
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.surfaceRowActive, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Central tape window with two spinning hubs
                    HStack(spacing: width * 0.14) {
                        tapeReel(size: reelSize, angle: angles.left)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.black.opacity(0.55))
                            .frame(width: width * 0.20, height: reelSize * 0.56)
                            .overlay(
                                HStack(spacing: 3) {
                                    ForEach(0..<5, id: \.self) { _ in
                                        Capsule()
                                            .fill(Color.white.opacity(0.22))
                                            .frame(width: 2, height: reelSize * 0.30)
                                    }
                                }
                            )
                        tapeReel(size: reelSize, angle: angles.right)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.22), in: Capsule())

                    // Bottom magnetic tape head trapezoid bar
                    HStack {
                        Circle().fill(AppTheme.textTertiary.opacity(0.5)).frame(width: 7, height: 7)
                        Spacer()
                        Capsule()
                            .fill(
                                LinearGradient(colors: [accentPrimary.opacity(0.75), accentSecondary.opacity(0.75)], startPoint: .leading, endPoint: .trailing)
                            )
                            .frame(width: width * 0.34, height: 5)
                        Spacer()
                        Circle().fill(AppTheme.textTertiary.opacity(0.5)).frame(width: 7, height: 7)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(14)
            }
            .frame(width: width, height: height)
        }
        .onChange(of: isSpinning) { oldVal, newVal in
            let now = Date()
            if oldVal && !newVal, let last = lastTickDate {
                bakeAngles(until: now, rate: playbackRate, from: last)
                lastTickDate = nil
            } else if !oldVal && newVal {
                lastTickDate = now
            }
        }
        .onChange(of: playbackRate) { oldRate, _ in
            guard isSpinning, let last = lastTickDate else { return }
            let now = Date()
            bakeAngles(until: now, rate: oldRate, from: last)
            lastTickDate = now
        }
        .onAppear {
            lastTickDate = isSpinning ? Date() : nil
        }
    }

    private func bakeAngles(until now: Date, rate: Float, from last: Date) {
        let dt = max(0, now.timeIntervalSince(last))
        leftAccumulatedAngle = (leftAccumulatedAngle + dt * 95.0 * Double(rate)).truncatingRemainder(dividingBy: 360.0)
        rightAccumulatedAngle = (rightAccumulatedAngle + dt * 109.25 * Double(rate)).truncatingRemainder(dividingBy: 360.0)
    }

    private func tapeReel(size: CGFloat, angle: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.72))
                .frame(width: size, height: size)
            Circle()
                .strokeBorder(Color.white.opacity(0.65), lineWidth: 2)
                .frame(width: size * 0.62, height: size * 0.62)
            ForEach(0..<3, id: \.self) { i in
                Rectangle()
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 2.5, height: size * 0.56)
                    .rotationEffect(.degrees(Double(i) * 60.0))
            }
            Circle()
                .fill(Color.black.opacity(0.85))
                .frame(width: size * 0.24, height: size * 0.24)
        }
        .rotationEffect(.degrees(angle))
    }

    private func currentAngles(at date: Date) -> (left: Double, right: Double) {
        guard isSpinning, let last = lastTickDate else {
            return (leftAccumulatedAngle, rightAccumulatedAngle)
        }
        let dt = max(0, date.timeIntervalSince(last))
        let left = (leftAccumulatedAngle + dt * 95.0 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
        let right = (rightAccumulatedAngle + dt * 109.25 * Double(playbackRate)).truncatingRemainder(dividingBy: 360.0)
        return (left, right)
    }
}

private struct PulseHaloStageView: View {
    let track: Track?
    let player: AudioPlayerService
    let isAnimating: Bool
    let size: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color

    var body: some View {
        let discSize = size * 0.56
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating)) { timeline in
            let snapshot = isAnimating ? player.currentVisualizerSnapshot() : .silent(bandCount: 24)
            let bass = Self.bassEnergy(from: snapshot)
            let phase = timeline.date.timeIntervalSinceReferenceDate

            ZStack {
                Canvas { context, canvasSize in
                    let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                    let baseRadius = discSize * 0.5

                    // Ambient dual breathing halos
                    let outerGlowRadius = baseRadius + 24 + CGFloat(bass) * 28
                    let outerGlowRect = CGRect(
                        x: center.x - outerGlowRadius,
                        y: center.y - outerGlowRadius,
                        width: outerGlowRadius * 2,
                        height: outerGlowRadius * 2
                    )
                    context.fill(
                        Path(ellipseIn: outerGlowRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                accentPrimary.opacity(0.28 + Double(bass) * 0.24),
                                accentSecondary.opacity(0.14 + Double(bass) * 0.14),
                                .clear
                            ]),
                            center: center,
                            startRadius: baseRadius * 0.85,
                            endRadius: outerGlowRadius
                        )
                    )

                    // Expanding subtle resonance ring
                    let pulsePhase = CGFloat((phase * 0.55).truncatingRemainder(dividingBy: 1.0))
                    let pulseRadius = baseRadius + 10 + pulsePhase * (size * 0.20)
                    let pulseOpacity = Double(1.0 - pulsePhase) * (0.14 + Double(bass) * 0.26)
                    if isAnimating && pulseOpacity > 0.01 {
                        let pulseRect = CGRect(
                            x: center.x - pulseRadius,
                            y: center.y - pulseRadius,
                            width: pulseRadius * 2,
                            height: pulseRadius * 2
                        )
                        context.stroke(
                            Path(ellipseIn: pulseRect),
                            with: .color(accentSecondary.opacity(pulseOpacity)),
                            lineWidth: 1.2
                        )
                    }

                    // Inner glass halo ring
                    let ringRadius = baseRadius + 9
                    let ringRect = CGRect(
                        x: center.x - ringRadius,
                        y: center.y - ringRadius,
                        width: ringRadius * 2,
                        height: ringRadius * 2
                    )
                    context.stroke(
                        Path(ellipseIn: ringRect),
                        with: .conicGradient(
                            Gradient(colors: [
                                accentPrimary.opacity(0.72),
                                accentSecondary.opacity(0.68),
                                Color.white.opacity(0.45),
                                accentPrimary.opacity(0.72)
                            ]),
                            center: center
                        ),
                        lineWidth: 1.4
                    )

                    // 48-ray 360-degree radial spectrum bars around the cover
                    let rayCount = 48
                    let maxBarLen = max(14, size * 0.145)
                    let bands = snapshot.bands
                    let barStart = ringRadius + 4
                    let rayShading = GraphicsContext.Shading.conicGradient(
                        Gradient(colors: [
                            accentPrimary,
                            accentSecondary,
                            Color.white.opacity(0.88),
                            accentPrimary
                        ]),
                        center: center
                    )

                    for i in 0..<rayCount {
                        let angle = (Double(i) / Double(rayCount)) * Double.pi * 2.0 - Double.pi * 0.5
                        // Mirror 24 bands symmetrically around the circle for balanced visual flow
                        let bandIndex: Int
                        if bands.isEmpty {
                            bandIndex = 0
                        } else {
                            let mirrored = i < (rayCount / 2) ? i : (rayCount - 1 - i)
                            bandIndex = min(bands.count - 1, mirrored * bands.count / max(1, rayCount / 2))
                        }
                        let rawLevel = bands.isEmpty ? Float(0) : max(0, min(1, bands[bandIndex]))
                        let barLen = max(3.0, CGFloat(rawLevel) * maxBarLen)

                        let cosA = CGFloat(cos(angle))
                        let sinA = CGFloat(sin(angle))
                        let p0 = CGPoint(x: center.x + cosA * barStart, y: center.y + sinA * barStart)
                        let p1 = CGPoint(x: center.x + cosA * (barStart + barLen), y: center.y + sinA * (barStart + barLen))
                        var seg = Path()
                        seg.move(to: p0)
                        seg.addLine(to: p1)
                        context.stroke(
                            seg,
                            with: rayShading,
                            style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
                        )
                    }
                }
                .frame(width: size, height: size)

                // Suspended circular artwork disc breathing with bass energy
                ZStack {
                    ArtworkView(
                        url: track?.artworkURL,
                        seed: "\(track?.title ?? "halo")-\(track?.artist ?? "")",
                        cornerRadius: discSize * 0.5,
                        icon: "music.note",
                        iconSize: discSize * 0.30,
                        maxPixelSize: 520
                    )
                    .frame(width: discSize, height: discSize)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.62), accentPrimary.opacity(0.45), accentSecondary.opacity(0.35)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.6
                            )
                    )
                    .shadow(color: accentPrimary.opacity(0.36), radius: 22, y: 8)

                    // Subtle translucent spindle eyelet matching the Pulse Halo ring motif
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.2))
                        .overlay(Circle().fill(Color.black.opacity(0.58)).frame(width: 10, height: 10))
                }
                .scaleEffect(isAnimating ? (1.0 + CGFloat(bass) * 0.04) : 0.94)
                .animation(.easeOut(duration: 0.14), value: isAnimating)
            }
        }
        .frame(width: size, height: size)
    }

    private static func bassEnergy(from snapshot: AudioVisualizerSnapshot) -> Float {
        let lowCount = min(5, snapshot.bands.count)
        let bandAvg: Float
        if lowCount > 0 {
            bandAvg = snapshot.bands[0..<lowCount].reduce(0, +) / Float(lowCount)
        } else {
            bandAvg = 0
        }
        let rms = (snapshot.leftLevel + snapshot.rightLevel) * 0.5
        return min(1, max(0, bandAvg * 0.65 + rms * 0.35))
    }
}

private struct PolaroidFilmStageView: View {
    @Environment(\.colorScheme) private var colorScheme
    let track: Track?
    let isPlaying: Bool
    let size: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color
    let qualityBadge: String?

    var body: some View {
        let isDark = colorScheme == .dark
        let cardWidth = min(size * 0.86, 266)
        let border = max(10, cardWidth * 0.048)
        let bottomChin = max(38, cardWidth * 0.185)
        let photoSide = cardWidth - border * 2

        VStack(spacing: 0) {
            ZStack {
                ArtworkView(
                    url: track?.artworkURL,
                    seed: "\(track?.title ?? "polaroid")-\(track?.artist ?? "")",
                    cornerRadius: 6,
                    icon: "music.note",
                    iconSize: photoSide * 0.24,
                    maxPixelSize: 520
                )
                .frame(width: photoSide, height: photoSide)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), .clear, Color.black.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.black.opacity(isDark ? 0.35 : 0.10), lineWidth: 0.8)
                )
            }
            .padding(.top, border)
            .padding(.horizontal, border)

            VStack(spacing: 2) {
                Text(watermarkText)
                    .font(.system(size: max(10.5, cardWidth * 0.046), weight: .semibold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(isDark ? Color.white.opacity(0.76) : Color.black.opacity(0.68))
                    .lineLimit(1)
                if let artist = track?.artist, !artist.isEmpty, size >= 220 {
                    Text(artist)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.42))
                        .lineLimit(1)
                }
            }
            .frame(height: bottomChin)
            .padding(.horizontal, border)
        }
        .frame(width: cardWidth)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color.white.opacity(0.16), Color.white.opacity(0.08)]
                                    : [Color.white.opacity(0.94), Color(red: 0.96, green: 0.95, blue: 0.93).opacity(0.92)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(isDark ? 0.34 : 0.85), accentPrimary.opacity(0.28), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .shadow(color: accentPrimary.opacity(0.22), radius: 24, y: 14)
        .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.16), radius: 14, y: 8)
        .rotationEffect(.degrees(isPlaying ? -2.2 : -4.0))
        .scaleEffect(isPlaying ? 1.0 : 0.94)
        .animation(.spring(response: 0.48, dampingFraction: 0.78), value: isPlaying)
        .frame(width: size, height: size)
    }

    private var watermarkText: String {
        if let badge = qualityBadge?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            return badge.uppercased()
        }
        return "HI-FI · STEREO"
    }
}

// MARK: - 6. Golden Orbital Tunnel & 3D Spinning Note Stage (星轨光球)

private struct GoldenOrbStageView: View {
    let player: AudioPlayerService
    let isPlaying: Bool
    let isSceneActive: Bool
    let playbackRate: Float
    let size: CGFloat
    let tapImpulseDate: Date?

    private struct BokehParticle {
        let angle: Double
        let radiusFactor: Double
        let size: CGFloat
        let speed: Double
        let twinklePhase: Double
        let isWarmGold: Bool
    }

    private static let bokehParticles: [BokehParticle] = {
        var list: [BokehParticle] = []
        list.reserveCapacity(34)
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
        for i in 0..<34 {
            let baseAngle = (Double(i) / 34.0) * .pi * 2.0 + (nextUnit() - 0.5) * 0.25
            let radiusFactor = 0.44 + nextUnit() * 0.68
            let size = CGFloat(1.8 + pow(nextUnit(), 1.6) * 4.4)
            let speed = (nextUnit() > 0.5 ? 1.0 : -1.0) * (0.08 + nextUnit() * 0.18)
            let twinklePhase = nextUnit() * .pi * 2.0
            let isWarmGold = nextUnit() > 0.35
            list.append(
                BokehParticle(
                    angle: baseAngle,
                    radiusFactor: radiusFactor,
                    size: size,
                    speed: speed,
                    twinklePhase: twinklePhase,
                    isWarmGold: isWarmGold
                )
            )
        }
        return list
    }()

    private static let brightGold = Color(red: 1.0, green: 0.94, blue: 0.74)
    private static let champagneGold = Color(red: 0.92, green: 0.76, blue: 0.42)
    private static let deepAmber = Color(red: 0.58, green: 0.43, blue: 0.18)

    var body: some View {
        let stageDiameter = size * 1.16

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isSceneActive)) { timeline in
            let now = timeline.date
            let t = now.timeIntervalSinceReferenceDate
            let snapshot = isPlaying ? player.currentVisualizerSnapshot() : .silent(bandCount: 16)
            let energy = Double(audioEnergy(from: snapshot))
            let impulse = tapImpulse(at: now)
            let totalEnergy = min(1.0, energy + impulse * 0.55)
            let speedFactor = Double(max(0.5, playbackRate)) * (isPlaying ? 1.0 : 0.68)

            // ~75 deg/sec continuous horizontal Y-axis spin (matches ~2s half-turn in reference video)
            let noteSpinDegrees = (t * 76.0 * speedFactor + impulse * 110.0).truncatingRemainder(dividingBy: 360.0)
            let noteFloatY = CGFloat(sin(t * 1.45) * 3.5)
            let noteScale = CGFloat(1.0 + totalEnergy * 0.085)

            ZStack {
                Canvas { context, canvasSize in
                    let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    let maxR = min(canvasSize.width, canvasSize.height) * 0.44

                    // 1. Warm radial golden sphere bloom
                    let bloomR = maxR * (1.28 + CGFloat(totalEnergy) * 0.12)
                    let bloomRect = CGRect(
                        x: center.x - bloomR,
                        y: center.y - bloomR,
                        width: bloomR * 2,
                        height: bloomR * 2
                    )
                    context.fill(
                        Path(ellipseIn: bloomRect),
                        with: .radialGradient(
                            Gradient(stops: [
                                .init(color: Self.brightGold.opacity(0.28 + totalEnergy * 0.16), location: 0.0),
                                .init(color: Self.champagneGold.opacity(0.26 + totalEnergy * 0.12), location: 0.42),
                                .init(color: Self.deepAmber.opacity(0.14 + totalEnergy * 0.08), location: 0.72),
                                .init(color: .clear, location: 1.0)
                            ]),
                            center: center,
                            startRadius: 2,
                            endRadius: bloomR
                        )
                    )

                    // Inner soft luminous translucent orb core
                    let coreR = maxR * (0.94 + CGFloat(sin(t * 1.1)) * 0.02 + CGFloat(totalEnergy) * 0.04)
                    let coreRect = CGRect(
                        x: center.x - coreR,
                        y: center.y - coreR,
                        width: coreR * 2,
                        height: coreR * 2
                    )
                    context.fill(
                        Path(ellipseIn: coreRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Self.brightGold.opacity(0.20 + totalEnergy * 0.10),
                                Self.champagneGold.opacity(0.10),
                                Self.deepAmber.opacity(0.05),
                                .clear
                            ]),
                            center: CGPoint(x: center.x - coreR * 0.12, y: center.y - coreR * 0.10),
                            startRadius: 4,
                            endRadius: coreR
                        )
                    )

                    // 2. 10 Nested 3D Eccentric Golden Orbital Tunnel Rings
                    let ringCount = 10
                    let orbitPhase = t * 0.48 * speedFactor
                    for idx in 0..<ringCount {
                        let frac = Double(idx) / Double(ringCount - 1) // 0 = innermost, 1 = outermost
                        let bandIdx = snapshot.bands.isEmpty ? 0 : (idx * snapshot.bands.count / ringCount)
                        let bandBoost = snapshot.bands.isEmpty ? 0.0 : Double(snapshot.bands[bandIdx]) * 0.055

                        let rx = maxR * CGFloat(0.32 + frac * 0.66 + bandBoost + impulse * 0.05)
                        let aspect = 0.86 + 0.12 * sin(orbitPhase * 0.9 + frac * 2.4)
                        let ry = rx * CGFloat(aspect)

                        // Spiral eccentric center precession creates the signature 3D golden conch tunnel
                        let eccRadius = maxR * CGFloat((1.0 - frac) * 0.14 + 0.025)
                        let eccAngle = orbitPhase * 0.85 - frac * 1.45 - 0.6
                        let ringCenter = CGPoint(
                            x: center.x + CGFloat(cos(eccAngle)) * eccRadius,
                            y: center.y + CGFloat(sin(eccAngle)) * eccRadius
                        )

                        let tilt = orbitPhase * (idx % 2 == 0 ? 0.42 : -0.34) + frac * 1.15
                        var ringPath = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                        let transform = CGAffineTransform(translationX: ringCenter.x, y: ringCenter.y)
                            .rotated(by: tilt)
                        ringPath = ringPath.applying(transform)

                        let highlightAngle = Angle.radians(orbitPhase * 1.2 + frac * 1.8)
                        let highlightOpacity = (0.44 + (1.0 - frac) * 0.34 + totalEnergy * 0.16)
                        let ringGradient = Gradient(stops: [
                            .init(color: Self.brightGold.opacity(min(0.95, highlightOpacity)), location: 0.0),
                            .init(color: Self.champagneGold.opacity(highlightOpacity * 0.55), location: 0.28),
                            .init(color: Self.deepAmber.opacity(0.08), location: 0.60),
                            .init(color: Self.champagneGold.opacity(highlightOpacity * 0.45), location: 0.84),
                            .init(color: Self.brightGold.opacity(min(0.95, highlightOpacity)), location: 1.0)
                        ])
                        let conic = GraphicsContext.Shading.conicGradient(
                            ringGradient,
                            center: ringCenter,
                            angle: highlightAngle
                        )

                        // Soft golden bloom trail
                        context.stroke(
                            ringPath,
                            with: .color(Self.champagneGold.opacity(0.09 + (1.0 - frac) * 0.06 + totalEnergy * 0.06)),
                            lineWidth: 5.5
                        )
                        // Crisp metallic orbit line
                        let strokeW = CGFloat(1.0 + (1.0 - frac) * 0.9 + totalEnergy * 0.45)
                        context.stroke(ringPath, with: conic, lineWidth: strokeW)
                    }

                    // 3. Soft shimmering bokeh particles drifting around the orb
                    for particle in Self.bokehParticles {
                        let a = particle.angle + t * particle.speed * speedFactor
                        let radialBreath = 1.0 + sin(t * 0.9 + particle.twinklePhase) * 0.045 + totalEnergy * 0.06
                        let r = maxR * CGFloat(particle.radiusFactor * radialBreath)
                        let px = center.x + CGFloat(cos(a)) * r
                        let py = center.y + CGFloat(sin(a)) * r

                        let twinkle = 0.32 + 0.68 * (0.5 + 0.5 * sin(t * 1.7 + particle.twinklePhase))
                        let alpha = min(1.0, twinkle * (0.68 + totalEnergy * 0.32))
                        let baseColor = particle.isWarmGold ? Self.brightGold : Color.white

                        let haloSize = particle.size * 2.5
                        let haloRect = CGRect(x: px - haloSize / 2, y: py - haloSize / 2, width: haloSize, height: haloSize)
                        context.fill(
                            Path(ellipseIn: haloRect),
                            with: .radialGradient(
                                Gradient(colors: [baseColor.opacity(alpha * 0.52), .clear]),
                                center: CGPoint(x: px, y: py),
                                startRadius: 0,
                                endRadius: haloSize / 2
                            )
                        )

                        let coreRect = CGRect(
                            x: px - particle.size / 2,
                            y: py - particle.size / 2,
                            width: particle.size,
                            height: particle.size
                        )
                        context.fill(Path(ellipseIn: coreRect), with: .color(baseColor.opacity(alpha * 0.92)))
                    }
                }
                .frame(width: stageDiameter, height: stageDiameter)

                // 4. Center 3D Y-Axis Rotating Glowing Golden Eighth-Note (♪)
                ZStack {
                    // Ambient back-glow behind the spinning note
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Self.brightGold.opacity(0.32 + totalEnergy * 0.22),
                                    Self.champagneGold.opacity(0.10),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: size * 0.22
                            )
                        )
                        .frame(width: size * 0.44, height: size * 0.44)

                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.25, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color(red: 1.0, green: 0.97, blue: 0.85),
                                    Self.champagneGold,
                                    Color(red: 0.74, green: 0.56, blue: 0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: Self.brightGold.opacity(0.72), radius: 12, y: 0)
                        .shadow(color: Self.champagneGold.opacity(0.45), radius: 22, y: 4)
                        .rotation3DEffect(
                            .degrees(noteSpinDegrees),
                            axis: (x: 0, y: 1, z: 0),
                            perspective: 0.42
                        )
                        .scaleEffect(noteScale)
                        .offset(y: noteFloatY)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func audioEnergy(from snapshot: AudioVisualizerSnapshot) -> Float {
        let lowCount = min(5, snapshot.bands.count)
        let bandAvg: Float = lowCount > 0
            ? snapshot.bands[0..<lowCount].reduce(0, +) / Float(lowCount)
            : 0
        let levelAvg = (snapshot.leftLevel + snapshot.rightLevel) * 0.5
        return min(1.0, max(0.0, max(bandAvg, levelAvg)))
    }

    private func tapImpulse(at now: Date) -> Double {
        guard let tapImpulseDate else { return 0 }
        let elapsed = now.timeIntervalSince(tapImpulseDate)
        guard elapsed >= 0, elapsed < 0.75 else { return 0 }
        let t = elapsed / 0.75
        return pow(1.0 - t, 1.8)
    }
}
