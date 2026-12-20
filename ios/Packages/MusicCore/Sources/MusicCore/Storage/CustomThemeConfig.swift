import Foundation
import Observation

public struct CustomThemeConfig: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var name: String
    public var primaryHex: String
    public var secondaryHex: String
    public var backgroundBlurRadius: Double
    public var backgroundImageOpacity: Double
    public var glassTintStrength: Double

    public static let sharePrefix = "XINRAN-THEME:"

    public init(
        isEnabled: Bool = false,
        name: String = "我的专属主题",
        primaryHex: String = "#6C7BFF",
        secondaryHex: String = "#34D399",
        backgroundBlurRadius: Double = 28,
        backgroundImageOpacity: Double = 0.35,
        glassTintStrength: Double = 0.24
    ) {
        self.isEnabled = isEnabled
        self.name = name
        self.primaryHex = Self.normalizedHex(primaryHex, fallback: "#6C7BFF")
        self.secondaryHex = Self.normalizedHex(secondaryHex, fallback: "#34D399")
        self.backgroundBlurRadius = max(0, min(60, backgroundBlurRadius))
        self.backgroundImageOpacity = max(0.05, min(0.85, backgroundImageOpacity))
        self.glassTintStrength = max(0.0, min(0.60, glassTintStrength))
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
            glassTintStrength: decoded.glassTintStrength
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
