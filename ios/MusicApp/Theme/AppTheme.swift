import MusicCore
import SwiftUI
import UIKit

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light: return "雾白"
        case .dark: return "暗夜"
        case .system: return "跟随系统"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

enum AppSkinTheme: String, CaseIterable, Identifiable {
    case aurora
    case sakura
    case champagne
    case emerald
    case violet

    static let storageKey = "com.hjz101.music.appSkinTheme"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .aurora: return "极光靛蓝"
        case .sakura: return "绯樱粉霞"
        case .champagne: return "香槟流金"
        case .emerald: return "森语翡翠"
        case .violet: return "星海紫罗兰"
        }
    }

    var subtitle: String {
        switch self {
        case .aurora: return "通透云蓝"
        case .sakura: return "温柔霞光"
        case .champagne: return "轻奢暖金"
        case .emerald: return "清新薄荷"
        case .violet: return "梦幻霓虹"
        }
    }

    var primaryColor: Color {
        switch self {
        case .aurora: return Color(red: 0.45, green: 0.48, blue: 0.96)
        case .sakura: return Color(red: 0.96, green: 0.38, blue: 0.54)
        case .champagne: return Color(red: 0.88, green: 0.68, blue: 0.30)
        case .emerald: return Color(red: 0.16, green: 0.74, blue: 0.62)
        case .violet: return Color(red: 0.60, green: 0.38, blue: 0.96)
        }
    }

    var secondaryColor: Color {
        switch self {
        case .aurora: return Color(red: 0.25, green: 0.63, blue: 0.98)
        case .sakura: return Color(red: 0.99, green: 0.62, blue: 0.56)
        case .champagne: return Color(red: 0.96, green: 0.82, blue: 0.50)
        case .emerald: return Color(red: 0.24, green: 0.82, blue: 0.84)
        case .violet: return Color(red: 0.88, green: 0.42, blue: 0.82)
        }
    }

    var previewColors: [Color] {
        [primaryColor, secondaryColor]
    }

    func ambientOrbs(isDark: Bool) -> (Color, Color, Color) {
        switch self {
        case .aurora:
            return isDark
                ? (Color(red: 0.42, green: 0.36, blue: 0.95), Color(red: 0.14, green: 0.55, blue: 0.92), Color(red: 0.74, green: 0.28, blue: 0.62))
                : (Color(red: 1.0, green: 0.74, blue: 0.66), Color(red: 0.62, green: 0.84, blue: 1.0), Color(red: 0.80, green: 0.73, blue: 1.0))
        case .sakura:
            return isDark
                ? (Color(red: 0.84, green: 0.26, blue: 0.46), Color(red: 0.68, green: 0.30, blue: 0.72), Color(red: 0.92, green: 0.44, blue: 0.40))
                : (Color(red: 1.0, green: 0.72, blue: 0.80), Color(red: 1.0, green: 0.82, blue: 0.72), Color(red: 0.92, green: 0.74, blue: 0.98))
        case .champagne:
            return isDark
                ? (Color(red: 0.78, green: 0.58, blue: 0.22), Color(red: 0.54, green: 0.38, blue: 0.16), Color(red: 0.90, green: 0.74, blue: 0.38))
                : (Color(red: 1.0, green: 0.88, blue: 0.64), Color(red: 0.98, green: 0.80, blue: 0.66), Color(red: 0.96, green: 0.90, blue: 0.74))
        case .emerald:
            return isDark
                ? (Color(red: 0.10, green: 0.64, blue: 0.52), Color(red: 0.12, green: 0.54, blue: 0.78), Color(red: 0.24, green: 0.76, blue: 0.60))
                : (Color(red: 0.64, green: 0.94, blue: 0.84), Color(red: 0.64, green: 0.88, blue: 0.98), Color(red: 0.76, green: 0.96, blue: 0.78))
        case .violet:
            return isDark
                ? (Color(red: 0.52, green: 0.26, blue: 0.92), Color(red: 0.80, green: 0.28, blue: 0.68), Color(red: 0.30, green: 0.38, blue: 0.94))
                : (Color(red: 0.82, green: 0.72, blue: 1.0), Color(red: 0.98, green: 0.74, blue: 0.92), Color(red: 0.70, green: 0.82, blue: 1.0))
        }
    }
}

enum AppTheme {
    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    // Canvas colors (Light: pearl-white Concept C; Dark: obsidian Aurora Glass)
    static let canvasTop = adaptive(
        light: UIColor(red: 0.97, green: 0.975, blue: 0.99, alpha: 1),
        dark: UIColor(red: 0.055, green: 0.06, blue: 0.10, alpha: 1)
    )
    static let canvasBottom = adaptive(
        light: UIColor(red: 0.945, green: 0.955, blue: 0.98, alpha: 1),
        dark: UIColor(red: 0.03, green: 0.035, blue: 0.065, alpha: 1)
    )

    // Typography ink tokens
    static let textPrimary = adaptive(
        light: UIColor(red: 0.11, green: 0.12, blue: 0.16, alpha: 1),
        dark: UIColor(red: 0.95, green: 0.96, blue: 0.99, alpha: 1)
    )
    static let textSecondary = adaptive(
        light: UIColor(red: 0.40, green: 0.43, blue: 0.50, alpha: 1),
        dark: UIColor(red: 0.68, green: 0.72, blue: 0.80, alpha: 1)
    )
    static let textTertiary = adaptive(
        light: UIColor(red: 0.58, green: 0.61, blue: 0.68, alpha: 1),
        dark: UIColor(red: 0.48, green: 0.52, blue: 0.60, alpha: 1)
    )

    // Accent & adaptive interactive surface tokens
    static let accentInk = adaptive(
        light: UIColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1),
        dark: UIColor(red: 0.94, green: 0.95, blue: 0.99, alpha: 1)
    )
    static let accentInkForeground = adaptive(
        light: UIColor.white,
        dark: UIColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1)
    )
    static let surfacePill = adaptive(
        light: UIColor.white.withAlphaComponent(0.72),
        dark: UIColor.white.withAlphaComponent(0.12)
    )
    static let surfaceRow = adaptive(
        light: UIColor.white.withAlphaComponent(0.75),
        dark: UIColor.white.withAlphaComponent(0.08)
    )
    static let surfaceRowActive = adaptive(
        light: UIColor.white.withAlphaComponent(0.92),
        dark: UIColor.white.withAlphaComponent(0.15)
    )
    static let surfaceSubtle = adaptive(
        light: UIColor.black.withAlphaComponent(0.06),
        dark: UIColor.white.withAlphaComponent(0.10)
    )
    static let borderHairline = adaptive(
        light: UIColor.white.withAlphaComponent(0.90),
        dark: UIColor.white.withAlphaComponent(0.18)
    )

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
        colors: [
            adaptive(light: UIColor.white.withAlphaComponent(0.95), dark: UIColor.white.withAlphaComponent(0.22)),
            adaptive(light: UIColor.white.withAlphaComponent(0.42), dark: UIColor.white.withAlphaComponent(0.06))
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let softShadow = adaptive(
        light: UIColor(red: 0.38, green: 0.45, blue: 0.62, alpha: 0.11),
        dark: UIColor.black.withAlphaComponent(0.36)
    )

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

/// Adaptive liquid-glass canvas: Concept C airy pastel pearl in Light Mode, Aurora obsidian in Dark Mode.
struct PastelMeshBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppEnvironment.self) private var env: AppEnvironment?
    @AppStorage(AppSkinTheme.storageKey) private var skinRaw: String = AppSkinTheme.aurora.rawValue
    var artworkURL: URL? = nil
    var artworkOpacity: Double = 0.26
    var isNowPlaying: Bool = false
    var accentPrimary: Color? = nil
    var accentSecondary: Color? = nil
    var animateFluid: Bool = false

    private var activeSkin: AppSkinTheme {
        AppSkinTheme(rawValue: skinRaw) ?? .aurora
    }

    @State private var loadedArtwork: UIImage?
    @State private var loadedArtworkURL: URL?
    @State private var loadedCustomWallpaper: UIImage?

    private static let backdropMaxPixels = 160

    private var activeArtwork: UIImage? {
        guard let artworkURL else { return nil }
        if loadedArtworkURL == artworkURL, let loadedArtwork {
            return loadedArtwork
        }
        return ArtworkImageCache.shared.cachedImage(for: artworkURL, maxPixelSize: Self.backdropMaxPixels)
    }

    var body: some View {
        let isDark = colorScheme == .dark
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [AppTheme.canvasTop, AppTheme.canvasBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )

                if isNowPlaying {
                    fluidAmbientLayer(isDark: isDark, size: geo.size)
                } else {
                    staticAmbientOrbs(isDark: isDark, size: geo.size)
                }

                if let themeStore = env?.customThemeStore, themeStore.config.isEnabled {
                    let _ = themeStore.revision
                    let cfg = themeStore.config
                    let c1 = Color(customHex: cfg.primaryHex) ?? AppTheme.accentPrimary
                    let c2 = Color(customHex: cfg.secondaryHex) ?? AppTheme.accentMint
                    LinearGradient(
                        colors: [c1.opacity(cfg.glassTintStrength), c2.opacity(cfg.glassTintStrength * 0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .allowsHitTesting(false)

                    if let wpImage = loadedCustomWallpaper {
                        Image(uiImage: wpImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .blur(radius: cfg.backgroundBlurRadius)
                            .opacity(cfg.backgroundImageOpacity)
                            .allowsHitTesting(false)
                    }
                }

                if let image = activeArtwork {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: isNowPlaying ? 74 : 64)
                        .saturation(1.28)
                        .opacity(isDark ? artworkOpacity * 0.65 : artworkOpacity)
                        .allowsHitTesting(false)
                }

                LinearGradient(
                    colors: isDark
                        ? [
                            Color.black.opacity(isNowPlaying ? 0.30 : 0.24),
                            Color.black.opacity(isNowPlaying ? 0.58 : 0.52)
                        ]
                        : [
                            Color.white.opacity(isNowPlaying ? 0.26 : 0.18),
                            Color.white.opacity(isNowPlaying ? 0.48 : 0.52)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .drawingGroup(opaque: true)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: env?.customThemeStore.revision ?? -1) {
            guard let wpURL = env?.customThemeStore.customWallpaperFileURL else {
                loadedCustomWallpaper = nil
                return
            }
            let img = await Task.detached(priority: .utility) {
                UIImage(contentsOfFile: wpURL.path)
            }.value
            if !Task.isCancelled {
                loadedCustomWallpaper = img
            }
        }
        .task(id: artworkURL) {
            guard let artworkURL else {
                loadedArtwork = nil
                loadedArtworkURL = nil
                return
            }
            if let cached = ArtworkImageCache.shared.cachedImage(for: artworkURL, maxPixelSize: Self.backdropMaxPixels) {
                loadedArtwork = cached
                loadedArtworkURL = artworkURL
                return
            }
            let image = await ArtworkImageCache.shared.loadImage(from: artworkURL, maxPixelSize: Self.backdropMaxPixels)
            if !Task.isCancelled {
                loadedArtwork = image
                loadedArtworkURL = artworkURL
            }
        }
    }

    @ViewBuilder
    private func fluidAmbientLayer(isDark: Bool, size: CGSize) -> some View {
        let skinOrbs = activeSkin.ambientOrbs(isDark: isDark)
        let primary = accentPrimary ?? skinOrbs.0
        let secondary = accentSecondary ?? skinOrbs.1
        let tertiary = skinOrbs.2

        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !animateFluid)) { timeline in
            let t = animateFluid ? timeline.date.timeIntervalSinceReferenceDate * 0.24 : 0.0
            let dx = Float(sin(t) * 0.12)
            let dy = Float(cos(t * 0.8) * 0.10)
            if #available(iOS 18.0, *) {
                let baseTop = isDark ? Color(red: 0.06, green: 0.07, blue: 0.13) : Color(red: 0.96, green: 0.97, blue: 0.99)
                let baseBottom = isDark ? Color(red: 0.04, green: 0.05, blue: 0.09) : Color(red: 0.93, green: 0.95, blue: 0.98)
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        SIMD2(0.0, 0.0), SIMD2(0.5 + dx * 0.5, 0.0), SIMD2(1.0, 0.0),
                        SIMD2(0.0, 0.5 + dy * 0.6), SIMD2(0.5 - dx, 0.5 + dy), SIMD2(1.0, 0.5 - dy * 0.6),
                        SIMD2(0.0, 1.0), SIMD2(0.5 - dx * 0.5, 1.0), SIMD2(1.0, 1.0)
                    ],
                    colors: [
                        primary.opacity(isDark ? 0.42 : 0.45),
                        secondary.opacity(isDark ? 0.34 : 0.40),
                        baseTop,
                        tertiary.opacity(isDark ? 0.30 : 0.36),
                        primary.opacity(isDark ? 0.38 : 0.42),
                        secondary.opacity(isDark ? 0.36 : 0.44),
                        baseBottom,
                        tertiary.opacity(isDark ? 0.26 : 0.34),
                        baseBottom
                    ]
                )
                .frame(width: size.width, height: size.height)
            } else {
                ZStack {
                    Circle()
                        .fill(primary.opacity(isDark ? 0.34 : 0.50))
                        .frame(width: size.width * 0.96, height: size.width * 0.96)
                        .blur(radius: 82)
                        .offset(
                            x: -size.width * 0.24 + CGFloat(dx) * size.width * 0.5,
                            y: -size.height * 0.14 + CGFloat(dy) * size.height * 0.3
                        )

                    Circle()
                        .fill(secondary.opacity(isDark ? 0.32 : 0.52))
                        .frame(width: size.width * 0.92, height: size.width * 0.92)
                        .blur(radius: 82)
                        .offset(
                            x: size.width * 0.32 - CGFloat(dx) * size.width * 0.45,
                            y: -size.height * 0.04 - CGFloat(dy) * size.height * 0.3
                        )

                    Circle()
                        .fill(tertiary.opacity(isDark ? 0.24 : 0.42))
                        .frame(width: size.width * 0.84, height: size.width * 0.84)
                        .blur(radius: 90)
                        .offset(x: -size.width * 0.08, y: size.height * 0.22)
                }
            }
        }
    }

    private func staticAmbientOrbs(isDark: Bool, size: CGSize) -> some View {
        let orbs = activeSkin.ambientOrbs(isDark: isDark)
        return ZStack {
            Circle()
                .fill(orbs.0.opacity(isDark ? 0.26 : 0.48))
                .frame(width: size.width * 0.96, height: size.width * 0.96)
                .blur(radius: 82)
                .offset(x: -size.width * 0.26, y: -size.height * 0.14)

            Circle()
                .fill(orbs.1.opacity(isDark ? 0.24 : 0.52))
                .frame(width: size.width * 0.92, height: size.width * 0.92)
                .blur(radius: 82)
                .offset(x: size.width * 0.34, y: -size.height * 0.04)

            Circle()
                .fill(orbs.2.opacity(isDark ? 0.18 : 0.34))
                .frame(width: size.width * 0.84, height: size.width * 0.84)
                .blur(radius: 90)
                .offset(x: -size.width * 0.08, y: size.height * 0.22)
        }
    }
}

struct GlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 22
    var fillOpacity: Double = 0.56
    var tint: Color = .clear
    var liveBlur: Bool = false

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        content
            .background {
                if liveBlur {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.06) : Color.white.opacity(fillOpacity))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(isDark ? 0.09 : 0.055))
                        )
                } else {
                    // Composited frosted card over already-blurred backdrop: avoids per-frame CABackdropLayer
                    // offscreen blur passes that cause scrolling jank on multi-card pages.
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            isDark
                                ? Color(red: 0.11, green: 0.12, blue: 0.17).opacity(0.84)
                                : Color.white.opacity(min(0.92, max(0.76, fillOpacity + 0.22)))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(isDark ? 0.11 : 0.065))
                        )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(AppTheme.cardBorderGradient, lineWidth: 0.9)
            }
            .shadow(color: AppTheme.softShadow.opacity(0.75), radius: liveBlur ? 18 : 8, y: liveBlur ? 8 : 3)
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 22, fillOpacity: Double = 0.56, tint: Color = .clear, liveBlur: Bool = false) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, fillOpacity: fillOpacity, tint: tint, liveBlur: liveBlur))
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
    var maxPixelSize: Int? = nil

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?

    private var targetPixelSize: Int {
        if let maxPixelSize {
            return maxPixelSize
        }
        return ambientShadow ? 520 : 220
    }

    private var activeImage: UIImage? {
        guard let url else { return nil }
        if loadedURL == url, let loadedImage {
            return loadedImage
        }
        return ArtworkImageCache.shared.cachedImage(for: url, maxPixelSize: targetPixelSize)
    }

    var body: some View {
        let image = activeImage
        ZStack {
            if ambientShadow {
                Color.clear
                    .overlay { artworkCore(image: image) }
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .blur(radius: 18)
                    .opacity(0.42)
                    .scaleEffect(0.92)
                    .offset(y: 12)
                    .allowsHitTesting(false)
            }
            Color.clear
                .overlay { artworkCore(image: image) }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(AppTheme.borderHairline.opacity(0.6), lineWidth: 0.6)
                }
        }
        .task(id: url) {
            guard let url else {
                loadedImage = nil
                loadedURL = nil
                return
            }
            if let cached = ArtworkImageCache.shared.cachedImage(for: url, maxPixelSize: targetPixelSize) {
                loadedImage = cached
                loadedURL = url
                return
            }
            let fetched = await ArtworkImageCache.shared.loadImage(from: url, maxPixelSize: targetPixelSize)
            if !Task.isCancelled {
                loadedImage = fetched
                loadedURL = url
            }
        }
    }

    @ViewBuilder
    private func artworkCore(image: UIImage?) -> some View {
        if let image {
            Image(uiImage: image)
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
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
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
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 0.5))
    }
}

/// Minimalist adaptive glass scrubber.
struct GlassScrubber: View {
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>
    var accentColors: [Color]? = nil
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
                    .fill(AppTheme.surfaceSubtle)
                    .frame(height: trackHeight)

                Capsule()
                    .fill(
                        accentColors.map {
                            AnyShapeStyle(LinearGradient(colors: $0, startPoint: .leading, endPoint: .trailing))
                        } ?? AnyShapeStyle(AppTheme.accentInk.opacity(0.72))
                    )
                    .frame(width: max(trackHeight, width * progress), height: trackHeight)

                Circle()
                    .fill(AppTheme.accentInkForeground)
                    .frame(width: knobSize, height: knobSize)
                    .overlay(Circle().strokeBorder(AppTheme.accentInk.opacity(0.32), lineWidth: 0.8))
                    .shadow(color: AppTheme.softShadow, radius: 4, y: 1)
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
                        .fill(AppTheme.surfaceRowActive)
                        .frame(width: 48, height: 48)
                    Image(systemName: "waveform")
                        .font(.subheadline.bold())
                        .foregroundStyle(AppTheme.accentPrimary)
                        .symbolEffect(.variableColor.iterative)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .appFont(size: 15, weight: .semibold)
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
                        .appFont(size: 12, weight: .regular)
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
