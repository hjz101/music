import Foundation
import Observation

public enum NowPlayingArchitectureLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case xinranClassic
    case appleMusicFluid
    case classicVinylDeck
    case retroTTPlayer
    case editorialMagazine

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .xinranClassic: return "欣然流体三页"
        case .appleMusicFluid: return "Apple Music 流体全屏"
        case .classicVinylDeck: return "经典黑胶唱机"
        case .retroTTPlayer: return "千千静听 · 复古迷你"
        case .editorialMagazine: return "极简杂志大封面"
        }
    }

    public var subtitle: String {
        switch self {
        case .xinranClassic: return "经典 推荐·歌曲·歌词 三页交互"
        case .appleMusicFluid: return "大字左对齐 · 实时双行词 · 粗胶囊滑块"
        case .classicVinylDeck: return "金属唱盘 · 可摆动唱臂 · 转速频闪"
        case .retroTTPlayer: return "LED 点阵跑马灯 · LCD 码率 · 实时迷你频谱"
        case .editorialMagazine: return "62% 满幅海报封面 · 杂志衬线大标题"
        }
    }

    public var systemImage: String {
        switch self {
        case .xinranClassic: return "rectangle.3.group"
        case .appleMusicFluid: return "sparkles.rectangle.stack"
        case .classicVinylDeck: return "opticaldisc"
        case .retroTTPlayer: return "waveform.badge.magnifyingglass"
        case .editorialMagazine: return "book.pages"
        }
    }
}

public struct CustomThemeConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var name: String
    public var primaryHex: String
    public var secondaryHex: String
    public var backgroundBlurRadius: Double
    public var backgroundImageOpacity: Double
    public var glassTintStrength: Double
    public var layoutArchitecture: NowPlayingArchitectureLayout

    public static let sharePrefix = "XINRAN-THEME:"

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case name
        case primaryHex
        case secondaryHex
        case backgroundBlurRadius
        case backgroundImageOpacity
        case glassTintStrength
        case layoutArchitecture
    }

    public init(
        isEnabled: Bool = false,
        name: String = "我的专属主题",
        primaryHex: String = "#6C7BFF",
        secondaryHex: String = "#34D399",
        backgroundBlurRadius: Double = 28,
        backgroundImageOpacity: Double = 0.35,
        glassTintStrength: Double = 0.24,
        layoutArchitecture: NowPlayingArchitectureLayout = .xinranClassic
    ) {
        self.isEnabled = isEnabled
        self.name = name
        self.primaryHex = Self.normalizedHex(primaryHex, fallback: "#6C7BFF")
        self.secondaryHex = Self.normalizedHex(secondaryHex, fallback: "#34D399")
        self.backgroundBlurRadius = max(0, min(60, backgroundBlurRadius))
        self.backgroundImageOpacity = max(0.05, min(0.85, backgroundImageOpacity))
        self.glassTintStrength = max(0.0, min(0.60, glassTintStrength))
        self.layoutArchitecture = layoutArchitecture
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        let name = try container.decodeIfPresent(String.self, forKey: .name) ?? "我的专属主题"
        let primaryHex = try container.decodeIfPresent(String.self, forKey: .primaryHex) ?? "#6C7BFF"
        let secondaryHex = try container.decodeIfPresent(String.self, forKey: .secondaryHex) ?? "#34D399"
        let blur = try container.decodeIfPresent(Double.self, forKey: .backgroundBlurRadius) ?? 28
        let opacity = try container.decodeIfPresent(Double.self, forKey: .backgroundImageOpacity) ?? 0.35
        let tint = try container.decodeIfPresent(Double.self, forKey: .glassTintStrength) ?? 0.24
        let rawLayout = try container.decodeIfPresent(String.self, forKey: .layoutArchitecture)
        let layout = rawLayout.flatMap(NowPlayingArchitectureLayout.init(rawValue:)) ?? .xinranClassic

        self.init(
            isEnabled: isEnabled,
            name: name,
            primaryHex: primaryHex,
            secondaryHex: secondaryHex,
            backgroundBlurRadius: blur,
            backgroundImageOpacity: opacity,
            glassTintStrength: tint,
            layoutArchitecture: layout
        )
    }

    public func encodeShareCode() -> String? {
        var shareable = self
        shareable.isEnabled = true
        guard let data = try? JSONEncoder().encode(shareable) else { return nil }
        return Self.sharePrefix + data.base64EncodedString()
    }

    public static func decodeShareCode(_ raw: String) -> CustomThemeConfig? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(sharePrefix) else { return nil }
        let b64 = String(trimmed.dropFirst(sharePrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: b64),
              let decoded = try? JSONDecoder().decode(CustomThemeConfig.self, from: data) else {
            return nil
        }
        return CustomThemeConfig(
            isEnabled: true,
            name: decoded.name.isEmpty ? "导入主题" : String(decoded.name.prefix(32)),
            primaryHex: decoded.primaryHex,
            secondaryHex: decoded.secondaryHex,
            backgroundBlurRadius: decoded.backgroundBlurRadius,
            backgroundImageOpacity: decoded.backgroundImageOpacity,
            glassTintStrength: decoded.glassTintStrength,
            layoutArchitecture: decoded.layoutArchitecture
        )
    }

    public static func normalizedHex(_ raw: String, fallback: String) -> String {
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) else {
            return fallback
        }
        return "#\(hex)"
    }
}

@Observable
@MainActor
public final class NowPlayingArchitectureStore {
    public static let shared = NowPlayingArchitectureStore()

    public static let storageKey = "com.hjz101.music.nowPlayingArchitectureLayout.v1"

    public private(set) var layout: NowPlayingArchitectureLayout
    public private(set) var revision: Int = 0

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.storageKey),
           let stored = NowPlayingArchitectureLayout(rawValue: raw) {
            self.layout = stored
        } else {
            self.layout = .xinranClassic
        }
    }

    public func select(_ next: NowPlayingArchitectureLayout) {
        guard layout != next else {
            defaults.set(next.rawValue, forKey: Self.storageKey)
            return
        }
        layout = next
        defaults.set(next.rawValue, forKey: Self.storageKey)
        revision &+= 1
    }

    public func syncFromTheme(_ config: CustomThemeConfig) {
        select(config.layoutArchitecture)
    }

    public func reset() {
        select(.xinranClassic)
    }
}

@Observable
@MainActor
public final class CustomThemeStore {
    public private(set) var config: CustomThemeConfig
    public private(set) var hasWallpaper: Bool = false
    public private(set) var revision: Int = 0

    private let defaults: UserDefaults
    private let storageKey = "com.hjz101.music.customThemeConfig.v1"
    private let wallpaperURL: URL

    public init(
        defaults: UserDefaults = .standard,
        directory: URL? = nil
    ) {
        self.defaults = defaults
        let baseDir = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let themeDir = baseDir.appendingPathComponent("CustomTheme", isDirectory: true)
        try? FileManager.default.createDirectory(at: themeDir, withIntermediateDirectories: true)
        self.wallpaperURL = themeDir.appendingPathComponent("wallpaper.jpg")
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(CustomThemeConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = CustomThemeConfig()
        }
        self.hasWallpaper = FileManager.default.fileExists(atPath: wallpaperURL.path)
    }

    public var customWallpaperFileURL: URL? {
        hasWallpaper ? wallpaperURL : nil
    }

    public func update(_ next: CustomThemeConfig) {
        config = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: storageKey)
        }
        revision &+= 1
    }

    public func saveWallpaperJPEG(_ data: Data) throws {
        try data.write(to: wallpaperURL, options: .atomic)
        hasWallpaper = true
        revision &+= 1
    }

    public func removeWallpaper() {
        try? FileManager.default.removeItem(at: wallpaperURL)
        hasWallpaper = false
        revision &+= 1
    }

    public func reset() {
        removeWallpaper()
        update(CustomThemeConfig())
    }
}
