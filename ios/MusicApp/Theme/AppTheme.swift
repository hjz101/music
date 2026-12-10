import MusicCore
import SwiftUI

enum AppTheme {
    // Pearl-white airy canvas
    static let canvasTop = Color(red: 0.97, green: 0.975, blue: 0.99)
    static let canvasBottom = Color(red: 0.945, green: 0.955, blue: 0.98)

    // Ink typography tokens (high WCAG contrast on light frosted glass)
    static let textPrimary = Color(red: 0.11, green: 0.12, blue: 0.16)
    static let textSecondary = Color(red: 0.40, green: 0.43, blue: 0.50)
    static let textTertiary = Color(red: 0.58, green: 0.61, blue: 0.68)

    // Pastel & refined accent tokens matching Concept C
    static let accentInk = Color(red: 0.16, green: 0.17, blue: 0.21)        // Crisp dark play button & active ink
    static let accentPrimary = Color(red: 0.45, green: 0.48, blue: 0.96)    // Soft Periwinkle Indigo
    static let accentSecondary = Color(red: 0.25, green: 0.63, blue: 0.98)  // Airy Sky Blue
    static let accentRose = Color(red: 0.98, green: 0.37, blue: 0.50)       // Soft Coral Rose
    static let accentLavender = Color(red: 0.62, green: 0.47, blue: 0.98)   // Dreamy Lavender
    static let accentMint = Color(red: 0.18, green: 0.77, blue: 0.76)       // Fresh Turquoise Mint

    static let primaryGradient = LinearGradient(
        colors: [accentPrimary, accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let roseGradient = LinearGradient(
        colors: [Color(red: 1.0, green: 0.50, blue: 0.60), accentRose],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let skyGradient = LinearGradient(
        colors: [Color(red: 0.40, green: 0.74, blue: 1.0), accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let lavenderGradient = LinearGradient(
        colors: [Color(red: 0.73, green: 0.58, blue: 1.0), accentLavender],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let mintGradient = LinearGradient(
        colors: [Color(red: 0.34, green: 0.87, blue: 0.84), accentMint],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cardBorderGradient = LinearGradient(
        colors: [Color.white.opacity(0.95), Color.white.opacity(0.42)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let softShadow = Color(red: 0.38, green: 0.45, blue: 0.62).opacity(0.11)

    static func deterministicGradient(seed: String) -> LinearGradient {
        let palettes: [[Color]] = [
            [Color(red: 0.62, green: 0.82, blue: 0.98), Color(red: 0.96, green: 0.79, blue: 0.82)],
            [Color(red: 0.77, green: 0.72, blue: 0.98), Color(red: 0.63, green: 0.87, blue: 0.98)],
            [Color(red: 0.99, green: 0.80, blue: 0.70), Color(red: 0.95, green: 0.68, blue: 0.78)],
            [Color(red: 0.62, green: 0.89, blue: 0.86), Color(red: 0.67, green: 0.78, blue: 0.98)],
            [Color(red: 0.85, green: 0.78, blue: 0.98), Color(red: 0.99, green: 0.85, blue: 0.76)]
        ]
        var hash = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        let colors = palettes[abs(hash) % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func deterministicShadowColor(seed: String) -> Color {
        let colors: [Color] = [
            Color(red: 0.45, green: 0.68, blue: 0.95),
            Color(red: 0.68, green: 0.56, blue: 0.95),
            Color(red: 0.96, green: 0.58, blue: 0.64),
            Color(red: 0.38, green: 0.78, blue: 0.78),
            Color(red: 0.78, green: 0.62, blue: 0.92)
        ]
        var hash = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return colors[abs(hash) % colors.count]
    }
}

/// Tactile Apple-style press animation without shifting layout bounds.
struct TactileScaleButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.965

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// High-key airy pearl canvas with dreamy pastel peach, sky, and lavender mesh gradients + optional soft album cover wash.
struct PastelMeshBackground: View {
    var artworkURL: URL? = nil
    var artworkOpacity: Double = 0.26
    var isNowPlaying: Bool = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [AppTheme.canvasTop, AppTheme.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            GeometryReader { geo in
                ZStack {
                    // Warm pastel peach top-left wash (bleeds softly through frosted cards)
                    Circle()
                        .fill(Color(red: 1.0, green: 0.74, blue: 0.66).opacity(isNowPlaying ? 0.52 : 0.48))
                        .frame(width: geo.size.width * 0.96, height: geo.size.width * 0.96)
                        .blur(radius: 78)
                        .offset(x: -geo.size.width * 0.26, y: -geo.size.height * 0.14)

                    // Airy sky blue top-right wash
                    Circle()
                        .fill(Color(red: 0.62, green: 0.84, blue: 1.0).opacity(isNowPlaying ? 0.56 : 0.52))
                        .frame(width: geo.size.width * 0.92, height: geo.size.width * 0.92)
                        .blur(radius: 78)
                        .offset(x: geo.size.width * 0.34, y: -geo.size.height * 0.04)

                    // Delicate lavender mid wash
                    Circle()
                        .fill(Color(red: 0.80, green: 0.73, blue: 1.0).opacity(isNowPlaying ? 0.44 : 0.34))
                        .frame(width: geo.size.width * 0.84, height: geo.size.width * 0.84)
                        .blur(radius: 88)
                        .offset(x: -geo.size.width * 0.08, y: geo.size.height * 0.22)
                }
            }

            if let artworkURL {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: isNowPlaying ? 74 : 64)
                            .saturation(1.28)
                            .opacity(artworkOpacity)
                    }
                }
                .allowsHitTesting(false)
            }

            // Light airy pearl veil that preserves pastel bleed-through while keeping ink crisp
            LinearGradient(
                colors: [
                    Color.white.opacity(isNowPlaying ? 0.26 : 0.18),
                    Color.white.opacity(isNowPlaying ? 0.48 : 0.52)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var fillOpacity: Double = 0.56
    var tint: Color = .clear

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color.white.opacity(fillOpacity))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint.opacity(0.055))
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.cardBorderGradient, lineWidth: 1.0)
            }
            .shadow(color: AppTheme.softShadow, radius: 18, y: 8)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 22, fillOpacity: Double = 0.56, tint: Color = .clear) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, fillOpacity: fillOpacity, tint: tint))
    }
}

/// Crisp rounded artwork with optional colored diffused ambient shadow matching Concept C.
struct ArtworkView: View {
    let url: URL?
    let seed: String
    var cornerRadius: CGFloat = 14
    var icon: String = "music.note"
    var iconSize: CGFloat = 20
    var ambientShadow: Bool = false

    var body: some View {
        ZStack {
            if ambientShadow {
                artworkCore
                    .blur(radius: 18)
                    .opacity(0.42)
                    .scaleEffect(0.92)
                    .offset(y: 12)
                    .allowsHitTesting(false)
            }
            artworkCore
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 0.6)
                }
        }
    }

    @ViewBuilder
    private var artworkCore: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    AppTheme.deterministicGradient(seed: seed)
                    Image(systemName: icon)
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
            }
        }
    }
}

struct GlassSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            Spacer()
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.75), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.9), lineWidth: 0.7))
                        .shadow(color: AppTheme.softShadow, radius: 6, y: 2)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct GlassBadge: View {
    let text: String
    var tint: Color = AppTheme.accentPrimary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }
}

/// Minimalist pastel glass scrubber matching Concept C's ultra-clean light bar.
struct GlassScrubber: View {
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>
    let onEditingChanged: (Bool) -> Void

    @State private var isDragging = false

    private var progress: Double {
        let span = max(range.upperBound - range.lowerBound, 0.001)
        return min(1, max(0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let trackHeight: CGFloat = isDragging ? 6.5 : 4.0
            let knobSize: CGFloat = isDragging ? 15 : 10
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.09))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(AppTheme.accentInk.opacity(0.65))
                    .frame(width: max(trackHeight, width * progress), height: trackHeight)

                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .overlay(Circle().strokeBorder(AppTheme.accentInk.opacity(0.25), lineWidth: 0.8))
                    .shadow(color: Color.black.opacity(0.16), radius: 4, y: 1)
                    .offset(x: max(0, min(width - knobSize, width * progress - knobSize / 2)))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            withAnimation(.easeOut(duration: 0.14)) {
                                isDragging = true
                            }
                            onEditingChanged(true)
                        }
                        let ratio = min(1, max(0, gesture.location.x / width))
                        value = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { gesture in
                        let ratio = min(1, max(0, gesture.location.x / width))
                        value = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                        withAnimation(.easeOut(duration: 0.18)) {
                            isDragging = false
                        }
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 26)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
    }
}

/// Shared track row content used across Library, Search, Playlists, Local, and Remote views.
struct TrackRowContent: View {
    let track: Track
    var isPlaying: Bool = false
    var isDownloaded: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ArtworkView(
                    url: track.artworkURL,
                    seed: "\(track.title)-\(track.artist)",
                    cornerRadius: 11,
                    iconSize: 18
                )
                .frame(width: 48, height: 48)
                .shadow(color: AppTheme.softShadow, radius: 6, y: 3)

                if isPlaying {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.76))
                        .frame(width: 48, height: 48)
                    Image(systemName: "waveform")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.accentPrimary)
                        .symbolEffect(.variableColor.iterative)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isPlaying ? AppTheme.accentPrimary : AppTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let platform = track.platformCode {
                        GlassBadge(text: platform.code.uppercased(), tint: AppTheme.accentPrimary)
                    } else if track.sourceKind == .local {
                        GlassBadge(text: "本地", tint: AppTheme.accentLavender)
                    } else if track.sourceKind == .webdav {
                        GlassBadge(text: "WebDAV", tint: AppTheme.accentMint)
                    } else if track.sourceKind == .opensubsonic {
                        GlassBadge(text: "Subsonic", tint: AppTheme.accentRose)
                    }

                    Text(track.album.map { "\(track.artist) · \($0)" } ?? track.artist)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if isDownloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentSecondary)
            }
        }
        .contentShape(Rectangle())
    }
}
