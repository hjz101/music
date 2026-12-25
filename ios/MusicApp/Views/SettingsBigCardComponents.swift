import SwiftUI

// MARK: - Plan D Liquid Glass Shared Components

/// Soft pastel wash layered behind Plan D cards while keeping `.glassCard(liveBlur: false)` silky fast.
private struct PlanDPastelCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let tint: Color

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isDark ? 0.16 : 0.12),
                                tint.opacity(isDark ? 0.05 : 0.03),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .glassCard(cornerRadius: cornerRadius, tint: tint)
    }
}

private extension View {
    func planDCardSurface(cornerRadius: CGFloat = 26, tint: Color) -> some View {
        modifier(PlanDPastelCardModifier(cornerRadius: cornerRadius, tint: tint))
    }
}

/// Compact frosted status pill (2–6 chars ideal) used across all Plan D cards.
struct SettingsCompactPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    var tint: Color = AppTheme.accentPrimary
    var isActive: Bool = true
    var monospacedDigit: Bool = false

    var body: some View {
        let isDark = colorScheme == .dark
        let foreground = isActive ? tint : AppTheme.textSecondary
        let fillColor = isActive
            ? tint.opacity(isDark ? 0.22 : 0.13)
            : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
        let strokeColor = isActive
            ? tint.opacity(isDark ? 0.34 : 0.24)
            : AppTheme.borderHairline.opacity(0.6)

        Text(text)
            .font(monospacedDigit ? .caption2.weight(.semibold).monospacedDigit() : .caption2.weight(.semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(fillColor, in: Capsule())
            .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 0.6))
    }
}

/// Bold rounded icon emblem with soft pastel gradient fill.
struct SettingsIconEmblem: View {
    @Environment(\.colorScheme) private var colorScheme
    let icon: String
    let tint: Color
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 14

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(isDark ? 0.28 : 0.20),
                            tint.opacity(isDark ? 0.14 : 0.10)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(tint.opacity(isDark ? 0.34 : 0.22), lineWidth: 0.7)
                )
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
    }
}

/// Plan D full-width hero visual card: 44x44 icon emblem, bold title + 1 compact pill, right mini visual widget.
struct SettingsHeroVisualCard<TrailingVisual: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let pillText: String
    var pillActive: Bool = true
    var showsChevron: Bool = false
    @ViewBuilder let trailingVisual: () -> TrailingVisual

    var body: some View {
        HStack(spacing: 14) {
            SettingsIconEmblem(icon: icon, tint: tint, size: 44, cornerRadius: 14)

            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                SettingsCompactPill(
                    text: pillText,
                    tint: tint,
                    isActive: pillActive
                )
            }
            .layoutPriority(1)

            Spacer(minLength: 6)

            trailingVisual()

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .planDCardSurface(cornerRadius: 26, tint: tint)
    }
}

/// Plan D 2-column square/tall visual bento tile.
struct SettingsBentoSquareCard: View {
    let icon: String
    let tint: Color
    let title: String
    let pillText: String
    var pillActive: Bool = true
    var monospacedPill: Bool = false
    var minHeight: CGFloat = 122
    var trailingSymbol: String? = "chevron.right"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                SettingsIconEmblem(icon: icon, tint: tint, size: 40, cornerRadius: 13)
                Spacer(minLength: 6)
                if let trailingSymbol {
                    Image(systemName: trailingSymbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .padding(.top, 4)
                }
            }

            Spacer(minLength: 14)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                SettingsCompactPill(
                    text: pillText,
                    tint: tint,
                    isActive: pillActive,
                    monospacedDigit: monospacedPill
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .planDCardSurface(cornerRadius: 26, tint: tint)
    }
}

/// Plan D 2-column interactive toggle tile with top-row icon + native Toggle and bottom title + short status label.
struct SettingsBentoToggleTile: View {
    let icon: String
    let tint: Color
    let title: String
    @Binding var isOn: Bool
    var activeLabel: String = "已开启"
    var inactiveLabel: String = "已关闭"
    var minHeight: CGFloat = 110

    var body: some View {
        let activeTint = isOn ? tint : AppTheme.textTertiary

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                SettingsIconEmblem(icon: icon, tint: activeTint, size: 38, cornerRadius: 12)
                Spacer(minLength: 4)
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .tint(tint)
                    .scaleEffect(0.92, anchor: .trailing)
            }

            Spacer(minLength: 12)

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)

                SettingsCompactPill(
                    text: isOn ? activeLabel : inactiveLabel,
                    tint: tint,
                    isActive: isOn
                )
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .planDCardSurface(cornerRadius: 26, tint: isOn ? tint : .clear)
    }
}

/// Plan D full-width tag-pill strip card for stratified hubs (e.g. Acoustic Lab, Multi-Device Hub).
struct SettingsTagPillStripCard: View {
    let icon: String
    let tint: Color
    let title: String
    let tags: [String]
    var badgeText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SettingsIconEmblem(icon: icon, tint: tint, size: 42, cornerRadius: 13)

                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let badgeText {
                    SettingsCompactPill(text: badgeText, tint: tint, isActive: true)
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            HStack(spacing: 7) {
                ForEach(tags, id: \.self) { tag in
                    SettingsCompactPill(text: tag, tint: tint, isActive: true)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .planDCardSurface(cornerRadius: 26, tint: tint)
    }
}

/// Compact collapsible drawer keeping secondary settings accessible without cluttering primary visual hierarchy.
struct CollapsibleSettingsDrawer<Content: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let pillText: String
    @ViewBuilder let content: () -> Content

    @State private var isExpanded: Bool

    init(
        icon: String,
        tint: Color,
        title: String,
        pillText: String,
        initiallyExpanded: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.pillText = pillText
        self.content = content
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    SettingsIconEmblem(icon: icon, tint: tint, size: 36, cornerRadius: 11)

                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)

                    Spacer(minLength: 6)

                    SettingsCompactPill(text: pillText, tint: tint, isActive: isExpanded)

                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .overlay(AppTheme.surfaceSubtle)
                    .padding(.horizontal, 16)

                VStack(alignment: .leading, spacing: 14) {
                    content()
                }
                .padding(16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .glassCard(cornerRadius: 26, tint: isExpanded ? tint : .clear)
    }
}

// MARK: - 5 Plan D Home Mini Visual Widgets

/// 1. Smooth cubic Bezier glowing EQ wave + faint coordinate grid.
struct PlanDMiniEQWaveVisual: View {
    let gainsDB: [Double]
    let isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            let waveTint = isActive ? AppTheme.accentPrimary : AppTheme.textTertiary

            ZStack {
                // Faint coordinate grid
                Path { path in
                    let h = geo.size.height
                    let w = geo.size.width
                    for row in [0.25, 0.5, 0.75] {
                        let y = h * row
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: w, y: y))
                    }
                    for col in [0.25, 0.5, 0.75] {
                        let x = w * col
                        path.move(to: CGPoint(x: x, y: 2))
                        path.addLine(to: CGPoint(x: x, y: h - 2))
                    }
                }
                .stroke(AppTheme.surfaceSubtle, style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))

                if points.count >= 2 {
                    // Soft under-curve glow fill
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        path.addLine(to: points[0])
                        for idx in 1..<points.count {
                            let prev = points[idx - 1]
                            let cur = points[idx]
                            let midX = (prev.x + cur.x) * 0.5
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: midX, y: prev.y),
                                control2: CGPoint(x: midX, y: cur.y)
                            )
                        }
                        if let last = points.last {
                            path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                        }
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                waveTint.opacity(isActive ? 0.30 : 0.14),
                                waveTint.opacity(0.01)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // Crisp glowing cubic Bezier stroke
                    Path { path in
                        path.move(to: points[0])
                        for idx in 1..<points.count {
                            let prev = points[idx - 1]
                            let cur = points[idx]
                            let midX = (prev.x + cur.x) * 0.5
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: midX, y: prev.y),
                                control2: CGPoint(x: midX, y: cur.y)
                            )
                        }
                    }
                    .stroke(
                        isActive ? AnyShapeStyle(AppTheme.primaryGradient) : AnyShapeStyle(AppTheme.textTertiary.opacity(0.6)),
                        style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: waveTint.opacity(isActive ? 0.45 : 0), radius: 4, y: 1)
                }
            }
        }
        .frame(width: 82, height: 46)
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        let base: [Double]
        if gainsDB.isEmpty || gainsDB.allSatisfy({ abs($0) < 0.05 }) {
            // Subtle calm harmonic preview when flat so the visual stays crisp and alive.
            base = isActive ? [1.6, 3.2, 0.8, 2.4, 3.6, 1.4] : [0, 0.6, -0.4, 0.5, -0.3, 0]
        } else {
            base = gainsDB
        }
        let count = max(2, base.count)
        let stepX = size.width / CGFloat(count - 1)
        let padY: CGFloat = 6
        let usableH = max(1, size.height - padY * 2)
        return base.enumerated().map { idx, db in
            let clamped = min(12.0, max(-12.0, db))
            let ratio = (clamped + 12.0) / 24.0
            let y = padY + usableH * CGFloat(1.0 - ratio)
            return CGPoint(x: CGFloat(idx) * stepX, y: y)
        }
    }
}

/// 2. 3 glowing status dots + crisp cloud glyph.
struct PlanDMiniStatusDotsVisual: View {
    let onlineCount: Int

    var body: some View {
        let litDots = min(3, max(0, onlineCount))
        VStack(spacing: 6) {
            Image(systemName: onlineCount > 0 ? "icloud.fill" : "icloud")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(onlineCount > 0 ? AnyShapeStyle(AppTheme.mintGradient) : AnyShapeStyle(AppTheme.textTertiary))
                .shadow(color: AppTheme.accentMint.opacity(onlineCount > 0 ? 0.35 : 0), radius: 5, y: 1)

            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { index in
                    let isLit = index < litDots
                    Circle()
                        .fill(isLit ? AppTheme.accentMint : AppTheme.textTertiary.opacity(0.32))
                        .frame(width: 7, height: 7)
                        .shadow(color: isLit ? AppTheme.accentMint.opacity(0.7) : .clear, radius: 3)
                }
            }
        }
        .frame(width: 72, height: 46)
    }
}

/// 3. 3 overlapping white-rimmed pastel theme swatches.
struct PlanDMiniThemeSwatchesVisual: View {
    @Environment(\.colorScheme) private var colorScheme
    let primary: Color
    let secondary: Color
    let tertiary: Color

    var body: some View {
        let rimColor = colorScheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.22) : Color.white
        HStack(spacing: -11) {
            swatchCircle(color: primary, rim: rimColor)
            swatchCircle(color: secondary, rim: rimColor)
            swatchCircle(color: tertiary, rim: rimColor)
        }
        .frame(width: 76, height: 46, alignment: .trailing)
    }

    private func swatchCircle(color: Color, rim: Color) -> some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [color.opacity(0.95), color.opacity(0.72)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 28, height: 28)
            .overlay(Circle().strokeBorder(rim, lineWidth: 2.2))
            .shadow(color: color.opacity(0.28), radius: 4, y: 2)
    }
}

/// 4. Crisp circular storage usage ring + XX% monospaced label.
struct PlanDMiniStorageRingVisual: View {
    let ratio: Double

    var body: some View {
        let clamped = min(1.0, max(0.0, ratio.isFinite ? ratio : 0))
        let displayProgress = clamped > 0 ? max(0.06, clamped) : 0.04
        let percent = Int((clamped * 100).rounded())

        ZStack {
            Circle()
                .stroke(AppTheme.accentRose.opacity(0.16), lineWidth: 4.5)

            Circle()
                .trim(from: 0, to: displayProgress)
                .stroke(
                    AppTheme.roseGradient,
                    style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: AppTheme.accentRose.opacity(0.32), radius: 3)

            Text("\(percent)%")
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .frame(width: 46, height: 46)
        .frame(width: 64, height: 46, alignment: .trailing)
    }
}

/// 5. Clean Mac + iPhone + AirPods SF Symbol cluster.
struct PlanDMiniDevicesClusterVisual: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.indigo.opacity(0.12))
                .frame(width: 50, height: 50)
                .offset(x: 4, y: 0)

            HStack(alignment: .bottom, spacing: 4) {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color.indigo)

                VStack(spacing: 3) {
                    Image(systemName: "airpodspro")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AppTheme.accentLavender)

                    Image(systemName: "iphone")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
            }
        }
        .frame(width: 72, height: 46, alignment: .trailing)
    }
}
