import MusicCore
import SwiftUI
import UIKit

/// Multi-platform playlist importer supporting direct share links, short URLs, and raw IDs
/// across all 6 official music platforms (NetEase, QQ, Kugou, Kuwo, Migu, Qishui) plus
/// logged-in account sync and MusicFree plugin fallback.
struct ImportPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPlatformCode: String = "auto"
    @State private var urlOrText: String = ""
    @State private var customName: String = ""
    @State private var isImporting = false
    @State private var statusText: String?
    @State private var errorMessage: String?
    @State private var showAccountCenter = false

    private let importer = PlatformPlaylistImporter()

    private var hintPlatform: PlatformCode? {
        guard selectedPlatformCode != "auto" else { return nil }
        return PlatformCode.normalize(selectedPlatformCode)
    }

    private var detectedPreview: ParsedPlaylistLink? {
        PlatformPlaylistImporter.parseDirectLink(urlOrText, hintPlatform: hintPlatform)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Platform selector strip
                        VStack(alignment: .leading, spacing: 10) {
                            Text("支持 6 大平台歌单直导（免插件）")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("支持网易云 / QQ / 酷狗 / 酷我 / 咪咕 / 汽水的分享文案、短链接、网页链接或纯歌单 ID")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    platformTag(code: "auto", title: "自动识别", colors: [AppTheme.accentPrimary, AppTheme.accentSecondary])
                                    ForEach(DiscoverPlatformChoice.all) { choice in
                                        platformTag(code: choice.code.code, title: choice.shortTitle, colors: choice.gradient)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        // Link / ID input card
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("歌单分享链接或 ID")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button {
                                    if let pasted = UIPasteboard.general.string {
                                        urlOrText = pasted
                                        if customName.isEmpty,
                                           let extracted = PlatformPlaylistImporter.extractTitleFromShareCopy(pasted) {
                                            customName = extracted
                                        }
                                    }
                                } label: {
                                    Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(AppTheme.surfaceSubtle, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            TextField("粘贴完整分享口令、链接或纯数字歌单 ID", text: $urlOrText, axis: .vertical)
                                .lineLimit(3...5)
                                .font(.subheadline)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                            if let detected = detectedPreview {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.accentMint)
                                    Text("已识别：\(detected.platform.displayName) · 歌单 ID \(detected.playlistId)")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(AppTheme.accentMint)
                                }
                            }

                            TextField("自定义歌单名称（可选，留空自动提取）", text: $customName)
                                .font(.subheadline)
                                .padding(12)
                                .background(AppTheme.surfaceSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(AppTheme.accentRose)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassCard(cornerRadius: 16, tint: AppTheme.accentRose)
                        }

                        // Primary import button
                        Button {
                            Task { await performImport() }
                        } label: {
                            HStack(spacing: 8) {
                                if isImporting {
                                    ProgressView()
                                        .tint(AppTheme.accentInkForeground)
                                    Text(statusText ?? "正在解析并导入歌单...")
                                        .font(.subheadline.weight(.bold))
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                    Text("开始导入歌单")
                                        .font(.subheadline.weight(.bold))
                                }
                            }
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                        .disabled(isImporting || urlOrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(urlOrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)

                        // Logged-in account sync shortcut
                        Button {
                            showAccountCenter = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentPrimary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("从已登录平台账号一键同步歌单")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text(
                                        env.platformAccountStore.loggedInPlatforms.isEmpty
                                            ? "登录网易云 / QQ 音乐账号即可直接同步「我喜欢」与自建歌单"
                                            : "已登录：\(env.platformAccountStore.loggedInPlatforms.map(\.displayName).joined(separator: "、"))"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(14)
                            .glassCard(cornerRadius: 20)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(18)
                }
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("导入平台歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(isPresented: $showAccountCenter) {
                PlatformAccountsView(showsDismissButton: true)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    private func platformTag(code: String, title: String, colors: [Color]) -> some View {
        let selected = selectedPlatformCode == code
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selectedPlatformCode = code
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 7, height: 7)
                Text(title)
                    .font(.caption.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(selected ? colors[0].opacity(0.16) : AppTheme.surfacePill, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    selected ? colors[0].opacity(0.6) : AppTheme.borderHairline,
                    lineWidth: selected ? 1.1 : 0.7
                )
            )
        }
        .buttonStyle(.plain)
    }

    private func performImport() async {
        let input = urlOrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        isImporting = true
        statusText = "正在解析短链与歌单曲目..."
        errorMessage = nil
        defer {
            isImporting = false
            statusText = nil
        }

        let plugins = env.pluginManager.enabledCatalogProviders()
        do {
            let imported = try await importer.importPlaylist(
                urlOrText: input,
                hintPlatform: hintPlatform,
                pluginProviders: plugins,
                maxPages: 5
            )
            let finalName = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? imported.title
                : customName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard env.libraryStore.importPlaylist(name: finalName, tracks: imported.tracks) != nil else { return }
            dismiss()
        } catch {
            errorMessage = "未解析到歌曲：请确认链接为公开歌单，或手动选中对应平台后粘贴歌单 ID。（\(LogRedactor.redact(error.localizedDescription))）"
        }
    }
}
