import SwiftUI
import PhotosUI
import UIKit
import MusicCore

struct CustomThemeEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CustomThemeConfig = CustomThemeConfig()
    @State private var primaryColor: Color = .indigo
    @State private var secondaryColor: Color = .mint
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var wallpaperPreview: UIImage?
    @State private var importCodeInput = ""
    @State private var showImportAlert = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    Section {
                        Toggle("启用自定义主题与背景", isOn: Binding(
                            get: { draft.isEnabled },
                            set: { enabled in
                                draft.isEnabled = enabled
                                env.customThemeStore.update(draft)
                            }
                        ))
                        .tint(AppTheme.accentPrimary)

                        TextField("主题名称", text: $draft.name)
                            .onChange(of: draft.name) { _, _ in
                                env.customThemeStore.update(draft)
                            }
                    }

                    Section("主题预览") {
                        ZStack {
                            LinearGradient(
                                colors: [primaryColor.opacity(0.65), secondaryColor.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            if let wallpaperPreview {
                                Image(uiImage: wallpaperPreview)
                                    .resizable()
                                    .scaledToFill()
                                    .blur(radius: draft.backgroundBlurRadius * 0.4)
                                    .opacity(draft.backgroundImageOpacity)
                            }
                            VStack(spacing: 6) {
                                Text(draft.name.isEmpty ? "我的专属主题" : draft.name)
                                    .font(.headline.bold())
                                    .foregroundStyle(.white)
                                Text("\(draft.primaryHex) · \(draft.secondaryHex)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .frame(height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }

                    Section("配色与质感") {
                        ColorPicker("主光晕色（Primary）", selection: $primaryColor, supportsOpacity: false)
                            .onChange(of: primaryColor) { _, newColor in
                                draft.primaryHex = newColor.toHexString() ?? draft.primaryHex
                                draft.isEnabled = true
                                env.customThemeStore.update(draft)
                            }

                        ColorPicker("副光晕色（Secondary）", selection: $secondaryColor, supportsOpacity: false)
                            .onChange(of: secondaryColor) { _, newColor in
                                draft.secondaryHex = newColor.toHexString() ?? draft.secondaryHex
                                draft.isEnabled = true
                                env.customThemeStore.update(draft)
                            }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("背景模糊度：\(Int(draft.backgroundBlurRadius)) pt")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            Slider(value: $draft.backgroundBlurRadius, in: 0...60, step: 2)
                                .tint(AppTheme.accentPrimary)
                                .onChange(of: draft.backgroundBlurRadius) { _, _ in
                                    env.customThemeStore.update(draft)
                                }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("背景图不透明度：\(Int(draft.backgroundImageOpacity * 100))%")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            Slider(value: $draft.backgroundImageOpacity, in: 0.05...0.85, step: 0.05)
                                .tint(AppTheme.accentPrimary)
                                .onChange(of: draft.backgroundImageOpacity) { _, _ in
                                    env.customThemeStore.update(draft)
                                }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("色晕浓度：\(Int(draft.glassTintStrength * 100))%")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                            Slider(value: $draft.glassTintStrength, in: 0.0...0.6, step: 0.05)
                                .tint(AppTheme.accentPrimary)
                                .onChange(of: draft.glassTintStrength) { _, _ in
                                    env.customThemeStore.update(draft)
                                }
                        }
                    }

                    Section("自定义背景壁纸") {
                        let hasWallpaper = env.customThemeStore.hasWallpaper
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Label(hasWallpaper ? "更换背景壁纸照片" : "从相册选择背景壁纸", systemImage: "photo.on.rectangle.angled")
                        }
                        if hasWallpaper {
                            Button("清除自定义壁纸", role: .destructive) {
                                env.customThemeStore.removeWallpaper()
                                wallpaperPreview = nil
                                statusMessage = "已清除自定义壁纸"
                            }
                        }
                    }

                    Section {
                        Button {
                            var exportDraft = draft
                            exportDraft.layoutArchitecture = NowPlayingArchitectureStore.shared.layout
                            if let code = exportDraft.encodeShareCode() {
                                UIPasteboard.general.string = code
                                statusMessage = "已复制主题码（含「\(exportDraft.layoutArchitecture.displayName)」架构）到剪贴板"
                            }
                        } label: {
                            Label("复制主题码分享（XINRAN-THEME:...）", systemImage: "doc.on.doc")
                        }

                        Button {
                            importCodeInput = UIPasteboard.general.string ?? ""
                            showImportAlert = true
                        } label: {
                            Label("粘贴导入好友主题码", systemImage: "square.and.arrow.down")
                        }

                        Button("恢复默认主题", role: .destructive) {
                            env.customThemeStore.reset()
                            loadFromStore()
                            statusMessage = "已恢复默认主题"
                        }
                    } header: {
                        Text("主题码导入 / 导出")
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentMint)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("自定义主题编辑器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                loadFromStore()
            }
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                Task {
                    if let raw = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: raw),
                       let jpeg = img.jpegData(compressionQuality: 0.82) {
                        try? env.customThemeStore.saveWallpaperJPEG(jpeg)
                        draft.isEnabled = true
                        env.customThemeStore.update(draft)
                        wallpaperPreview = img
                        statusMessage = "背景壁纸已生效"
                    }
                }
            }
            .alert("粘贴主题码", isPresented: $showImportAlert) {
                TextField("XINRAN-THEME:...", text: $importCodeInput)
                Button("取消", role: .cancel) {}
                Button("导入并启用") {
                    if let decoded = CustomThemeConfig.decodeShareCode(importCodeInput) {
                        env.customThemeStore.update(decoded)
                        NowPlayingArchitectureStore.shared.syncFromTheme(decoded)
                        loadFromStore()
                        statusMessage = "已导入并启用主题「\(decoded.name)」（\(decoded.layoutArchitecture.displayName)）"
                    } else {
                        statusMessage = "主题码格式无效，请确认以 XINRAN-THEME: 开头"
                    }
                }
            }
        }
    }

    private func loadFromStore() {
        let cfg = env.customThemeStore.config
        draft = cfg
        primaryColor = Color(customHex: cfg.primaryHex) ?? AppTheme.accentPrimary
        secondaryColor = Color(customHex: cfg.secondaryHex) ?? AppTheme.accentMint
        if let url = env.customThemeStore.customWallpaperFileURL {
            wallpaperPreview = UIImage(contentsOfFile: url.path)
        } else {
            wallpaperPreview = nil
        }
    }
}

extension Color {
    init?(customHex: String) {
        let cleaned = customHex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    func toHexString() -> String? {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}
