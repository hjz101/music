import CoreGraphics
import CoreText
import Foundation
import Observation
import SwiftUI
import UIKit

public struct CustomFontRecord: Codable, Equatable, Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let postScriptName: String
    public let fileName: String
    public let importedAt: Date

    public init(
        id: String = UUID().uuidString,
        displayName: String,
        postScriptName: String,
        fileName: String,
        importedAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.postScriptName = postScriptName
        self.fileName = fileName
        self.importedAt = importedAt
    }
}

enum BuiltInFontPreset: String, CaseIterable, Identifiable {
    case system
    case rounded
    case serif
    case kaiti
    case monospaced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "系统默认"
        case .rounded: return "圆润雅致"
        case .serif: return "文艺宋体"
        case .kaiti: return "手写楷体"
        case .monospaced: return "极客等宽"
        }
    }

    var previewSample: String {
        switch self {
        case .system: return "轻盈清晰 · 苹方"
        case .rounded: return "柔和灵动 · 圆体"
        case .serif: return "诗意典雅 · 宋体"
        case .kaiti: return "墨韵手写 · 楷体"
        case .monospaced: return "精密律动 · 等宽"
        }
    }

    var fontDesign: Font.Design? {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .kaiti: return .serif
        case .monospaced: return .monospaced
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .system:
            return .system(size: size, weight: weight, design: .default)
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .serif:
            if UIFont(name: "STSongti-SC-Regular", size: size) != nil {
                let name = (weight == .bold || weight == .semibold || weight == .heavy)
                    ? "STSongti-SC-Bold"
                    : "STSongti-SC-Regular"
                if UIFont(name: name, size: size) != nil {
                    return .custom(name, size: size)
                }
            }
            return .system(size: size, weight: weight, design: .serif)
        case .kaiti:
            for candidate in ["STKaitiSC-Regular", "Kaiti SC", "DFKaiShu-SB-Estd-BF"] {
                if UIFont(name: candidate, size: size) != nil {
                    return .custom(candidate, size: size)
                }
            }
            return .system(size: size, weight: weight, design: .serif)
        case .monospaced:
            return .system(size: size, weight: weight, design: .monospaced)
        }
    }
}

enum AppFontChoice: Equatable, Hashable {
    static let followGlobalToken = "followGlobal"
    static let customPrefix = "custom::"

    case preset(BuiltInFontPreset)
    case custom(postScriptName: String)

    init(storedId: String) {
        if storedId.hasPrefix(Self.customPrefix) {
            let psName = String(storedId.dropFirst(Self.customPrefix.count))
            if !psName.isEmpty {
                self = .custom(postScriptName: psName)
                return
            }
        }
        self = .preset(BuiltInFontPreset(rawValue: storedId) ?? .system)
    }

    var storedId: String {
        switch self {
        case .preset(let p): return p.rawValue
        case .custom(let ps): return "\(Self.customPrefix)\(ps)"
        }
    }

    var fontDesign: Font.Design? {
        switch self {
        case .preset(let p): return p.fontDesign
        case .custom: return nil
        }
    }

    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .preset(let p):
            return p.font(size: size, weight: weight)
        case .custom(let psName):
            if UIFont(name: psName, size: size) != nil {
                return .custom(psName, size: size)
            }
            return .system(size: size, weight: weight)
        }
    }

    /// Optional global SwiftUI `.environment(\.font, ...)` override for custom/named typefaces.
    var environmentBodyFont: Font? {
        switch self {
        case .preset(.system), .preset(.rounded), .preset(.monospaced):
            return nil
        case .preset(.serif):
            return BuiltInFontPreset.serif.font(size: 16)
        case .preset(.kaiti):
            return BuiltInFontPreset.kaiti.font(size: 16)
        case .custom(let psName):
            guard UIFont(name: psName, size: 16) != nil else { return nil }
            return .custom(psName, size: 16)
        }
    }

    func displayName(customFonts: [CustomFontRecord]) -> String {
        switch self {
        case .preset(let p):
            return p.displayName
        case .custom(let ps):
            return customFonts.first(where: { $0.postScriptName == ps })?.displayName ?? ps
        }
    }

    func uiFont(size: CGFloat, weight: UIFont.Weight = .regular) -> UIFont? {
        switch self {
        case .preset(.system):
            return nil
        case .preset(.rounded):
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: desc, size: size)
            }
            return base
        case .preset(.serif):
            let name = (weight.rawValue >= UIFont.Weight.semibold.rawValue) ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
            if let f = UIFont(name: name, size: size) { return f }
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.serif) { return UIFont(descriptor: desc, size: size) }
            return base
        case .preset(.kaiti):
            for candidate in ["STKaitiSC-Regular", "Kaiti SC", "DFKaiShu-SB-Estd-BF"] {
                if let f = UIFont(name: candidate, size: size) { return f }
            }
            return nil
        case .preset(.monospaced):
            return UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .custom(let psName):
            return UIFont(name: psName, size: size)
        }
    }

    @MainActor
    func applySystemBarAppearance() {
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithDefaultBackground()
        if let titleFont = uiFont(size: 17, weight: .semibold) {
            navAppearance.titleTextAttributes = [.font: titleFont]
        }
        if let largeFont = uiFont(size: 32, weight: .bold) {
            navAppearance.largeTitleTextAttributes = [.font: largeFont]
        }
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance

        let tabAppearance = UITabBarItem.appearance()
        if let tabFont = uiFont(size: 10, weight: .medium) {
            tabAppearance.setTitleTextAttributes([.font: tabFont], for: .normal)
            tabAppearance.setTitleTextAttributes([.font: tabFont], for: .selected)
        } else {
            tabAppearance.setTitleTextAttributes(nil, for: .normal)
            tabAppearance.setTitleTextAttributes(nil, for: .selected)
        }
    }
}

private struct AppGlobalFontModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(env.globalFontChoice.font(size: size, weight: weight))
    }
}

extension View {
    /// Applies the user's chosen global typeface (including imported `.ttf`/`.otf` files) at a specific point size & weight.
    func appFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(AppGlobalFontModifier(size: size, weight: weight))
    }
}

enum LyricColorPreset: String, CaseIterable, Identifiable {
    case followArtwork
    case pureWhite
    case champagneGold
    case sakuraPink
    case emeraldMint
    case glacierBlue
    case violetGlow
    case custom

    static let presetStorageKey = "com.hjz101.music.lyricColorPreset"
    static let customHexStorageKey = "com.hjz101.music.lyricCustomColorHex"
    static let lyricFontIdStorageKey = "com.hjz101.music.lyricFontId"
    static let lyricFontScaleStorageKey = "com.hjz101.music.lyricFontScale"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .followArtwork: return "跟随主题"
        case .pureWhite: return "极光纯白"
        case .champagneGold: return "香槟流金"
        case .sakuraPink: return "樱花粉霞"
        case .emeraldMint: return "翡翠薄荷"
        case .glacierBlue: return "冰川晴蓝"
        case .violetGlow: return "星海紫光"
        case .custom: return "自定义"
        }
    }

    func resolvedColor(customHex: String, fallback: Color) -> Color {
        switch self {
        case .followArtwork:
            return fallback
        case .pureWhite:
            return Color.white
        case .champagneGold:
            return Color(red: 0.98, green: 0.85, blue: 0.50)
        case .sakuraPink:
            return Color(red: 1.0, green: 0.52, blue: 0.68)
        case .emeraldMint:
            return Color(red: 0.24, green: 0.88, blue: 0.76)
        case .glacierBlue:
            return Color(red: 0.36, green: 0.74, blue: 1.0)
        case .violetGlow:
            return Color(red: 0.76, green: 0.56, blue: 1.0)
        case .custom:
            return Self.color(fromHex: customHex) ?? fallback
        }
    }

    static func color(fromHex hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func hexString(from color: Color) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return "#737AF5"
        }
        return String(
            format: "#%02X%02X%02X",
            Int((max(0, min(1, r)) * 255).rounded()),
            Int((max(0, min(1, g)) * 255).rounded()),
            Int((max(0, min(1, b)) * 255).rounded())
        )
    }
}

enum CustomFontError: Error, LocalizedError {
    case invalidFontFile
    case registrationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidFontFile:
            return "无法识别为有效的 .ttf / .otf 字体文件"
        case .registrationFailed(let detail):
            return "字体注册失败：\(detail)"
        }
    }
}

@Observable
@MainActor
final class CustomFontManager {
    private let directory: URL
    private let indexURL: URL
    private(set) var importedFonts: [CustomFontRecord] = []

    init(directory: URL) {
        self.directory = directory
        self.indexURL = directory.appendingPathComponent("fonts.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadAndRegisterAll()
    }

    func importFont(from sourceURL: URL) throws -> CustomFontRecord {
        let ext = sourceURL.pathExtension.lowercased()
        guard ["ttf", "otf", "ttc"].contains(ext) || ext.isEmpty else {
            throw CustomFontError.invalidFontFile
        }
        guard let provider = CGDataProvider(url: sourceURL as CFURL),
              let cgFont = CGFont(provider),
              let postScriptCF = cgFont.postScriptName else {
            throw CustomFontError.invalidFontFile
        }
        let postScriptName = postScriptCF as String
        let displayName = (cgFont.fullName as String?)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? sourceURL.deletingPathExtension().lastPathComponent

        if let existing = importedFonts.first(where: { $0.postScriptName == postScriptName }) {
            let existingURL = directory.appendingPathComponent(existing.fileName)
            registerFontIfNeeded(at: existingURL)
            return existing
        }

        let safeExt = ext.isEmpty ? "ttf" : ext
        let fileName = "\(UUID().uuidString).\(safeExt)"
        let destURL = directory.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        var regError: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(destURL as CFURL, .process, &regError)
        if !ok, UIFont(name: postScriptName, size: 16) == nil {
            try? FileManager.default.removeItem(at: destURL)
            let msg = regError?.takeRetainedValue().localizedDescription ?? "CoreText 注册失败"
            throw CustomFontError.registrationFailed(msg)
        }

        let record = CustomFontRecord(
            displayName: displayName.isEmpty ? postScriptName : displayName,
            postScriptName: postScriptName,
            fileName: fileName
        )
        importedFonts.insert(record, at: 0)
        persistIndex()
        return record
    }

    func deleteFont(_ record: CustomFontRecord) {
        let fileURL = directory.appendingPathComponent(record.fileName)
        CTFontManagerUnregisterFontsForURL(fileURL as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: fileURL)
        importedFonts.removeAll { $0.id == record.id }
        persistIndex()
    }

    private func loadAndRegisterAll() {
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([CustomFontRecord].self, from: data) else {
            importedFonts = []
            return
        }
        var valid: [CustomFontRecord] = []
        for record in records {
            let fileURL = directory.appendingPathComponent(record.fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { continue }
            registerFontIfNeeded(at: fileURL)
            valid.append(record)
        }
        importedFonts = valid
    }

    private func registerFontIfNeeded(at url: URL) {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    private func persistIndex() {
        if let data = try? JSONEncoder().encode(importedFonts) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
