import MusicCore
import SwiftUI
import UIKit

struct URLSchemeAutomationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    enum PresetKind: String, CaseIterable, Identifiable {
        case search = "搜歌"
        case playURL = "播直链"
        case importPlaylist = "导歌单"
        case importPlugin = "装音源"
        case openCommand = "开工具"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .search: return "magnifyingglass"
            case .playURL: return "play.circle"
            case .importPlaylist: return "music.note.list"
            case .importPlugin: return "puzzlepiece.extension"
            case .openCommand: return "terminal"
            }
        }
    }

    private static let commandPresets: [(id: String, label: String)] = [
        ("auto-queue-radio", "无限相似电台"),
        ("lan-handoff", "局域网接力"),
        ("driving-mode", "驾驶模式"),
        ("song-recognition", "听歌识曲"),
        ("wifi-transfer", "Wi-Fi 传歌")
    ]

    @State private var selectedPreset: PresetKind = .search
    @State private var searchQuery: String = "晴天"
    @State private var selectedPlatformCode: String = ""
    @State private var streamURLInput: String = "https://example.com/audio/demo.mp3"
    @State private var streamTitle: String = "示例直链音频"
    @State private var streamArtist: String = "在线电台"
    @State private var playlistURLInput: String = "https://music.163.com/playlist?id=3778678"
    @State private var pluginURLInput: String = "https://example.com/plugins/music-source.js"
    @State private var selectedCommandId: String = "auto-queue-radio"

    @State private var testerInput: String = ""
    @State private var copiedBadge: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    presetPickerSection
                    parametersSection
                    generatedOutputSection
                    testerSection
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("URL Scheme 自动化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if testerInput.isEmpty, let initial = generatedURL?.absoluteString {
                    testerInput = initial
                }
            }
        }
    }

    private var generatedRoute: ExternalAutomationRoute? {
        switch selectedPreset {
        case .search:
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nil }
            let platform = selectedPlatformCode.isEmpty ? nil : PlatformCode.normalize(selectedPlatformCode)
            return .search(query: q, platform: platform)
        case .playURL:
            guard let url = URL(string: streamURLInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                  ExternalURLSchemeRouter.isSafeHTTPURL(url) else {
                return nil
            }
            let t = streamTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let a = streamArtist.trimmingCharacters(in: .whitespacesAndNewlines)
            return .playURL(url: url, title: t.isEmpty ? nil : t, artist: a.isEmpty ? nil : a)
        case .importPlaylist:
            guard let url = URL(string: playlistURLInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                  ExternalURLSchemeRouter.isSafeHTTPURL(url) else {
                return nil
            }
            return .importPlaylist(url: url)
        case .importPlugin:
            guard let url = URL(string: pluginURLInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                  ExternalURLSchemeRouter.isSafeHTTPURL(url) else {
                return nil
            }
            return .importPlugin(url: url)
        case .openCommand:
            return .openCommand(commandId: selectedCommandId)
        }
    }

    private var generatedURL: URL? {
        guard let route = generatedRoute else { return nil }
        return ExternalURLSchemeRouter.buildURL(for: route)
    }

    private var bookmarkletSnippet: String? {
        switch selectedPreset {
        case .importPlaylist:
            return ExternalURLSchemeRouter.safariBookmarklet(hostAction: "import-playlist")
        case .importPlugin:
            return ExternalURLSchemeRouter.safariBookmarklet(hostAction: "import-plugin")
        case .playURL:
            return ExternalURLSchemeRouter.safariBookmarklet(hostAction: "play")
        case .search, .openCommand:
            return nil
        }
    }

    @ViewBuilder
    private var presetPickerSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PresetKind.allCases) { kind in
                        Button {
                            selectedPreset = kind
                            copiedBadge = nil
                        } label: {
                            Label(kind.rawValue, systemImage: kind.systemImage)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    selectedPreset == kind ? AppTheme.accentPrimary : AppTheme.surfaceRowActive,
                                    in: Capsule()
                                )
                                .foregroundStyle(selectedPreset == kind ? .white : AppTheme.textPrimary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            Text("快捷指令 / 自动化动作")
        } footer: {
            Text("支持 xinran:// 与 musicapp:// 双协议；已自动避让 NFC 黑胶、桌面小组件与 OAuth 回调路由。")
        }
    }

    @ViewBuilder
    private var parametersSection: some View {
        Section("参数配置") {
            switch selectedPreset {
            case .search:
                TextField("搜索关键词（如：周杰伦 晴天）", text: $searchQuery)
                    .listRowBackground(AppTheme.surfaceRow)
                Picker("指定平台（可选）", selection: $selectedPlatformCode) {
                    Text("全网聚合").tag("")
                    Text("QQ音乐 (tx)").tag("tx")
                    Text("网易云音乐 (wy)").tag("wy")
                    Text("酷狗音乐 (kg)").tag("kg")
                    Text("酷我音乐 (kw)").tag("kw")
                    Text("咪咕音乐 (mg)").tag("mg")
                }
                .listRowBackground(AppTheme.surfaceRow)

            case .playURL:
                TextField("音频直链（仅限 http/https）", text: $streamURLInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .listRowBackground(AppTheme.surfaceRow)
                TextField("显示标题（可选）", text: $streamTitle)
                    .listRowBackground(AppTheme.surfaceRow)
                TextField("歌手/来源（可选）", text: $streamArtist)
                    .listRowBackground(AppTheme.surfaceRow)

            case .importPlaylist:
                TextField("歌单分享链接（仅限 http/https）", text: $playlistURLInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .listRowBackground(AppTheme.surfaceRow)

            case .importPlugin:
                TextField("音源插件或订阅链接（仅限 http/https）", text: $pluginURLInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .listRowBackground(AppTheme.surfaceRow)

            case .openCommand:
                Picker("目标功能", selection: $selectedCommandId) {
                    ForEach(Self.commandPresets, id: \.id) { preset in
                        Text("\(preset.label) (\(preset.id))").tag(preset.id)
                    }
                }
                .listRowBackground(AppTheme.surfaceRow)
            }
        }
    }

    @ViewBuilder
    private var generatedOutputSection: some View {
        Section("生成链接与书签脚本") {
            if let url = generatedURL {
                VStack(alignment: .leading, spacing: 10) {
                    Text(url.absoluteString)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = url.absoluteString
                            copiedBadge = "已复制 URL Scheme"
                        } label: {
                            Label("复制快捷指令链接", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)

                        Button {
                            testerInput = url.absoluteString
                        } label: {
                            Label("填入测试器", systemImage: "arrow.down.doc")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(AppTheme.surfaceRow)
            } else {
                Text("请输入合法的必填参数（直链、歌单与音源链接仅允许 http/https 协议）。")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .listRowBackground(AppTheme.surfaceRow)
            }

            if let snippet = bookmarkletSnippet {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Safari 书签脚本（Bookmarklet）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(snippet)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = snippet
                        copiedBadge = "已复制 Safari 书签脚本"
                    } label: {
                        Label("复制 Safari 书签脚本", systemImage: "safari")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
                .listRowBackground(AppTheme.surfaceRow)
            }

            if let copiedBadge {
                Label(copiedBadge, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accentPrimary)
                    .listRowBackground(AppTheme.surfaceRow)
            }
        }
    }

    @ViewBuilder
    private var testerSection: some View {
        Section("内置 URL 解析测试器") {
            TextField("粘贴任意 xinran:// 或 musicapp:// 链接", text: $testerInput)
                .font(.system(.caption, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .listRowBackground(AppTheme.surfaceRow)

            let evaluation = evaluateTesterInput()
            HStack(spacing: 8) {
                Image(systemName: evaluation.icon)
                    .foregroundStyle(evaluation.color)
                Text(evaluation.message)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .listRowBackground(AppTheme.surfaceRow)

            if let validURL = URL(string: testerInput.trimmingCharacters(in: .whitespacesAndNewlines)),
               ExternalURLSchemeRouter.parse(validURL) != nil {
                Button {
                    UIApplication.shared.open(validURL)
                } label: {
                    Label("通过系统 OpenURL 唤起测试", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .listRowBackground(AppTheme.surfaceRow)
            }
        }
    }

    private func evaluateTesterInput() -> (icon: String, color: Color, message: String) {
        let trimmed = testerInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ("info.circle", AppTheme.textTertiary, "输入链接即可实时验证路由与安全策略")
        }
        guard let url = URL(string: trimmed) else {
            return ("xmark.octagon.fill", .red, "URL 语法无效")
        }
        if ExternalURLSchemeRouter.isReservedURL(url) {
            return ("shield.lefthalf.filled", .orange, "保留路由（NFC / Widget / OAuth），不会被自动化路由器拦截")
        }
        if let route = ExternalURLSchemeRouter.parse(url) {
            if case .openCommand(let id) = route, ExternalURLSchemeRouter.command(id) == nil {
                return ("exclamationmark.triangle.fill", .orange, "不支持的快捷指令：\(id)")
            }
            return ("checkmark.seal.fill", .green, "校验通过 → \(route.summaryDescription)")
        }
        return ("exclamationmark.triangle.fill", .red, "已拒绝：协议不支持、缺少参数或包含非 http/https 危险链接")
    }
}
