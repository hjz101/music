import MusicCore
import SwiftUI

enum PlayerVisualStyle: String, CaseIterable, Identifiable {
    case frostedCover
    case vinyl
    case cassette

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .frostedCover: return "毛玻璃"
        case .vinyl: return "黑胶"
        case .cassette: return "磁带"
        }
    }

    var systemImage: String {
        switch self {
        case .frostedCover: return "square.stack.3d.up.fill"
        case .vinyl: return "opticaldisc.fill"
        case .cassette: return "recordingtape"
        }
    }

    var next: PlayerVisualStyle {
        switch self {
        case .frostedCover: return .vinyl
        case .vinyl: return .cassette
        case .cassette: return .frostedCover
        }
    }
}

struct PlayerVisualStageView: View {
    let style: PlayerVisualStyle
    let track: Track?
    let isPlaying: Bool
    let isSceneActive: Bool
    let playbackRate: Float
    let size: CGFloat
    let accentPrimary: Color
    let accentSecondary: Color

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
