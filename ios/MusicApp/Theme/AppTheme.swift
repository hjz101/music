import MusicCore
import SwiftUI

enum AppTheme {
    // Deep midnight canvas
    static let canvasTop = Color(red: 0.04, green: 0.05, blue: 0.11)
    static let canvasBottom = Color(red: 0.03, green: 0.03, blue: 0.07)

    // Aurora gradient accents
    static let accentPrimary = Color(red: 0.56, green: 0.42, blue: 0.98)   // Soft Violet #8F6BFA
    static let accentSecondary = Color(red: 0.22, green: 0.74, blue: 0.97) // Luminous Sky #38BDF8
    static let accentRose = Color(red: 0.96, green: 0.40, blue: 0.62)      // Warm Rose #F5669E
    static let accentEmerald = Color(red: 0.20, green: 0.83, blue: 0.60)   // Hi-Fi Emerald #34D399

    static let primaryGradient = LinearGradient(
        colors: [accentPrimary, accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let roseGradient = LinearGradient(
        colors: [accentRose, Color(red: 0.68, green: 0.34, blue: 0.95)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let emeraldGradient = LinearGradient(
        colors: [accentEmerald, accentSecondary],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let surfaceFill = Color.white.opacity(0.075)
    static let surfaceElevated = Color.white.opacity(0.11)
    static let borderGradient = LinearGradient(
        colors: [Color.white.opacity(0.24), Color.white.opacity(0.05)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let textPrimary = Color(red: 0.97, green: 0.98, blue: 1.0)
    static let textSecondary = Color.white.opacity(0.66)
    static let textTertiary = Color.white.opacity(0.45)

    static func deterministicGradient(seed: String) -> LinearGradient {
        let palettes: [[Color]] = [
            [Color(red: 0.44, green: 0.32, blue: 0.92), Color(red: 0.16, green: 0.58, blue: 0.86)],
            [Color(red: 0.86, green: 0.28, blue: 0.54), Color(red: 0.46, green: 0.24, blue: 0.82)],
            [Color(red: 0.14, green: 0.66, blue: 0.64), Color(red: 0.22, green: 0.38, blue: 0.86)],
            [Color(red: 0.88, green: 0.46, blue: 0.28), Color(red: 0.68, green: 0.24, blue: 0.58)],
            [Color(red: 0.30, green: 0.48, blue: 0.94), Color(red: 0.58, green: 0.30, blue: 0.88)]
        ]
        var hash = 5381
        for byte in seed.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        let colors = palettes[abs(hash) % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Immersive dark gradient backdrop with subtle aurora light orbs and optional blurred album art atmosphere.
struct AuroraBackground: View {
    var artworkURL: URL? = nil
    var artworkIntensity: Double = 0.24

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [AppTheme.canvasTop, AppTheme.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Soft aurora orbs
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(AppTheme.accentPrimary.opacity(0.24))
                        .frame(width: geo.size.width * 0.95, height: geo.size.width * 0.95)
                        .blur(radius: 90)
                        .offset(x: -geo.size.width * 0.28, y: -geo.size.height * 0.18)

                    Circle()
                        .fill(AppTheme.accentSecondary.opacity(0.16))
                        .frame(width: geo.size.width * 0.85, height: geo.size.width * 0.85)
                        .blur(radius: 95)
                        .offset(x: geo.size.width * 0.38, y: geo.size.height * 0.14)

                    Circle()
                        .fill(AppTheme.accentRose.opacity(0.11))
                        .frame(width: geo.size.width * 0.75, height: geo.size.width * 0.75)
                        .blur(radius: 100)
                        .offset(x: -geo.size.width * 0.15, y: geo.size.height * 0.48)
                }
            }

            if let artworkURL {
                AsyncImage(url: artworkURL) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 72)
                            .saturation(1.35)
                            .opacity(artworkIntensity)
                    }
                }
                .allowsHitTesting(false)
            }

            // Subtle top-to-bottom legibility scrim
            LinearGradient(
                colors: [Color.black.opacity(0.12), Color.black.opacity(0.42)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    var fillOpacity: Double = 0.075

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .opacity(0.55)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color.white.opacity(fillOpacity))
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.borderGradient, lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(0.24), radius: 14, y: 6)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 20, fillOpacity: Double = 0.075) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, fillOpacity: fillOpacity))
    }
}

struct ArtworkView: View {
    let url: URL?
    let seed: String
    var cornerRadius: CGFloat = 12
    var icon: String = "music.note"
    var iconSize: CGFloat = 20

    var body: some View {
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
                        .foregroundStyle(Color.white.opacity(0.88))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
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
                        .foregroundStyle(AppTheme.accentSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct GlassBadge: View {
    let text: String
    var tint: Color = AppTheme.accentSecondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.18), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.5))
    }
}

/// Custom thin-track luminous scrubber that avoids the heavy default UISlider chrome.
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
            let trackHeight: CGFloat = isDragging ? 7 : 4.5
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(AppTheme.primaryGradient)
                    .frame(width: max(trackHeight, width * progress), height: trackHeight)
                    .shadow(color: AppTheme.accentPrimary.opacity(0.45), radius: isDragging ? 8 : 3)

                Circle()
                    .fill(Color.white)
                    .frame(width: isDragging ? 16 : 11, height: isDragging ? 16 : 11)
                    .shadow(color: Color.black.opacity(0.35), radius: 4, y: 1)
                    .offset(x: max(0, min(width - (isDragging ? 16 : 11), width * progress - (isDragging ? 8 : 5.5))))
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
        .frame(height: 28)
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
                    cornerRadius: 10,
                    iconSize: 18
                )
                .frame(width: 48, height: 48)

                if isPlaying {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 48, height: 48)
                    Image(systemName: "waveform")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.accentSecondary)
                        .symbolEffect(.variableColor.iterative)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isPlaying ? AppTheme.accentSecondary : AppTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let platform = track.platformCode {
                        GlassBadge(text: platform.code.uppercased(), tint: AppTheme.accentPrimary)
                    } else if track.sourceKind == .local {
                        GlassBadge(text: "本地", tint: AppTheme.accentSecondary)
                    } else if track.sourceKind == .webdav {
                        GlassBadge(text: "WebDAV", tint: AppTheme.accentEmerald)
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
                    .foregroundStyle(AppTheme.accentEmerald)
            }
        }
        .contentShape(Rectangle())
    }
}
