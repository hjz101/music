import MusicCore
import SwiftUI
import UIKit

enum SettingsPluginImportHelper {
    @MainActor
    static func runURLImport(
        urlString: String,
        pluginManager: PluginManager
    ) async -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            return "URL 格式无效"
        }
        do {
            let records = try await pluginManager.importFromURL(url)
            return "成功导入 \(records.count) 个插件：\(records.map(\.name).joined(separator: "、"))"
        } catch {
            return LogRedactor.redact(error.localizedDescription)
        }
    }

    @MainActor
    static func handleFileImport(
        _ result: Result<[URL], Error>,
        pluginManager: PluginManager
    ) async -> String? {
        switch result {
        case .failure(let err):
            return LogRedactor.redact(err.localizedDescription)
        case .success(let urls):
            guard !urls.isEmpty else {
                return "未选择任何文件"
            }
            let maxScriptBytes = 5 * 1024 * 1024
            var importedNames: [String] = []
            var errors: [String] = []
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                    DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
                }

                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
                let targetFiles: [URL]
                if isDirectory {
                    targetFiles = collectScriptFiles(in: url)
                    if targetFiles.isEmpty {
                        errors.append("\(url.lastPathComponent): 文件夹内未找到 .js 插件文件")
                        continue
                    }
                } else {
                    targetFiles = [url]
                }

                for fileURL in targetFiles {
                    do {
                        if let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                           fileSize > maxScriptBytes {
                            errors.append("\(fileURL.lastPathComponent): 文件超过 5 MB 上限")
                            continue
                        }
                        let data = try Data(contentsOf: fileURL)
                        guard data.count <= maxScriptBytes else {
                            errors.append("\(fileURL.lastPathComponent): 文件超过 5 MB 上限")
                            continue
                        }
                        guard var code = LyricOverrideStore.decodeText(from: data) else {
                            errors.append("\(fileURL.lastPathComponent): 无法识别文本编码")
                            continue
                        }
                        if code.hasPrefix("\u{FEFF}") {
                            code.removeFirst()
                        }
                        let rec = try await pluginManager.importPlugin(code: code, sourceURL: nil)
                        importedNames.append(rec.name)
                    } catch {
                        errors.append("\(fileURL.lastPathComponent): \(LogRedactor.redact(error.localizedDescription))")
                    }
                }
            }
            if !importedNames.isEmpty && errors.isEmpty {
                return "已导入 \(importedNames.count) 个插件：\(importedNames.joined(separator: "、"))"
            } else if !errors.isEmpty {
                return (importedNames.isEmpty ? "" : "成功：\(importedNames.joined(separator: "、"))\n") + errors.joined(separator: "\n")
            }
            return nil
        }
    }

    private static func collectScriptFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [URL] = []
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension.lowercased() == "js" {
                results.append(fileURL)
            }
        }
        return results.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
}

// MARK: - Plan D Hub: Sources & Remote Storage

struct SettingsSourcesCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case platformAccounts
        case pluginSubscriptionHub
        case pluginStudio
        case addRemoteSource
        case podcastRadio
        var id: String { rawValue }
    }

    private let twoColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    @State private var activeSheet: ActiveSheet?
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var importFeedback: String?

    private var enabledPluginsCount: Int {
        env.pluginManager.installedPlugins.filter(\.isEnabled).count
    }

    private var totalPluginsCount: Int {
        env.pluginManager.installedPlugins.count
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 15) {
                    topAccountsAndSubsGrid
                    installedPluginsHeroCard
                    remoteLibraryHeroCard
                    studioAndNetworkGrid
                    podcastAndTransferGrid
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(
                    isLoading: isImporting,
                    loadingText: "正在解析并导入音源插件...",
                    message: importFeedback
                ) {
                    importFeedback = nil
                }
            }
        }
        .navigationTitle("音源与网盘")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                importSourceToolbarMenu
            }
        }
        .alert("输入插件或订阅 URL", isPresented: $showURLImport) {
            TextField("https://.../plugin.js 或 plugins.json", text: $importURLString)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("导入") {
                Task { await runURLImport() }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .platformAccounts:
                    PlatformAccountsView(showsDismissButton: true)
                case .pluginSubscriptionHub:
                    PluginSubscriptionHubSheet()
                case .pluginStudio:
                    PluginStudioSheet()
                case .addRemoteSource:
                    AddRemoteSourceSheet()
                case .podcastRadio:
                    PodcastRadioView()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Top 2-Column Tiles

    private var topAccountsAndSubsGrid: some View {
        let loggedInCount = env.platformAccountStore.loggedInPlatforms.count
        let subsCount = env.pluginManager.subscriptions.count
        return LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .platformAccounts
            } label: {
                SourcesPlanDTileLabel(
                    icon: "person.crop.circle.badge.checkmark",
                    title: "平台账号登录",
                    pill: loggedInCount == 0 ? "未登录" : "已登 \(loggedInCount) 个",
                    tint: AppTheme.accentSecondary,
                    minHeight: 122
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .pluginSubscriptionHub
            } label: {
                SourcesPlanDTileLabel(
                    icon: "gauge.with.dots.needle.67percent",
                    title: "音源订阅与测速",
                    pill: "\(subsCount) 个订阅",
                    tint: AppTheme.accentMint,
                    minHeight: 122
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Installed Plugins Hero Card

    private var installedPluginsHeroCard: some View {
        NavigationLink {
            SettingsInstalledPluginsView()
        } label: {
            HStack(spacing: 14) {
                SourcesPlanDEmblem(icon: "puzzlepiece.extension.fill", tint: AppTheme.accentSecondary, size: 46)

                VStack(alignment: .leading, spacing: 7) {
                    Text("已装音源插件管理")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    SourcesPlanDPill(
                        text: "\(enabledPluginsCount)/\(totalPluginsCount) 已启用",
                        tint: AppTheme.accentSecondary
                    )
                }

                Spacer(minLength: 8)

                pluginGlowingDots

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
            .sourcesPlanDSurface(tint: AppTheme.accentSecondary)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var pluginGlowingDots: some View {
        let dotStates: [Bool] = {
            let plugins = env.pluginManager.installedPlugins
            if plugins.isEmpty {
                return [false, false, false]
            }
            return Array(plugins.prefix(4).map(\.isEnabled))
        }()

        return HStack(spacing: 6) {
            ForEach(Array(dotStates.enumerated()), id: \.offset) { _, isActive in
                Circle()
                    .fill(isActive ? AppTheme.accentMint : AppTheme.textTertiary.opacity(0.35))
                    .frame(width: 9, height: 9)
                    .shadow(color: isActive ? AppTheme.accentMint.opacity(0.65) : .clear, radius: 4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AppTheme.accentSecondary.opacity(0.10), in: Capsule())
    }

    // MARK: - Remote Library & NAS Hero Card

    private var remoteLibraryHeroCard: some View {
        let remoteCount = env.remoteLibraryManager.sources.count
        return NavigationLink {
            SettingsRemoteSourcesView()
        } label: {
            HStack(spacing: 14) {
                SourcesPlanDEmblem(icon: "server.rack", tint: AppTheme.accentMint, size: 46)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text("远端曲库与 NAS")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)

                        SourcesPlanDPill(text: "\(remoteCount) 个已连", tint: AppTheme.accentMint)
                    }

                    HStack(spacing: 5) {
                        ForEach(["SMB", "OpenList", "WebDAV", "Jellyfin"], id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppTheme.accentMint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(AppTheme.accentMint.opacity(0.13), in: Capsule())
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
            .sourcesPlanDSurface(tint: AppTheme.accentMint)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Plugin Studio & Network Proxy/Transcode Grid

    private var studioAndNetworkGrid: some View {
        LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .pluginStudio
            } label: {
                SourcesPlanDTileLabel(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Plugin Studio IDE",
                    pill: "调试·抓包",
                    tint: AppTheme.accentLavender,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                SettingsProxyAndTranscodeView()
            } label: {
                SourcesPlanDTileLabel(
                    icon: "network.badge.shield.half.filled",
                    title: "代理与蜂窝转码",
                    pill: "分流·OPUS",
                    tint: AppTheme.accentPrimary,
                    minHeight: 116
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Podcast & Wi-Fi Transfer Grid

    private var podcastAndTransferGrid: some View {
        LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .podcastRadio
            } label: {
                SourcesPlanDTileLabel(
                    icon: "dot.radiowaves.left.and.right",
                    title: "播客与电台",
                    pill: "RSS·电台",
                    tint: AppTheme.accentRose,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)

            NavigationLink {
                WiFiTransferView()
            } label: {
                SourcesPlanDTileLabel(
                    icon: "wifi.circle.fill",
                    title: "Wi-Fi 传歌",
                    pill: env.wifiTransferServer.isRunning ? "运行中" : "局域网",
                    tint: AppTheme.accentMint,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Toolbar & Quick Import

    private var importSourceToolbarMenu: some View {
        Menu {
            Button {
                importURLString = ""
                showURLImport = true
            } label: {
                Label("从 URL / 订阅导入", systemImage: "link")
            }
            Button {
                presentPluginFilePicker()
            } label: {
                Label("导入本地 .js 文件", systemImage: "doc")
            }
            Button {
                presentPluginFolderPicker()
            } label: {
                Label("从文件夹导入 .js 插件", systemImage: "folder.badge.plus")
            }
            Button {
                activeSheet = .addRemoteSource
            } label: {
                Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
            }
        } label: {
            if isImporting {
                ProgressView().tint(AppTheme.accentInk)
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
        }
    }

    private func runURLImport() async {
        isImporting = true
        defer { isImporting = false }
        importFeedback = await SettingsPluginImportHelper.runURLImport(
            urlString: importURLString,
            pluginManager: env.pluginManager
        )
    }

    private func presentPluginFilePicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginScripts) { urls in
            Task {
                isImporting = true
                defer { isImporting = false }
                importFeedback = await SettingsPluginImportHelper.handleFileImport(
                    .success(urls),
                    pluginManager: env.pluginManager
                )
            }
        }
    }

    private func presentPluginFolderPicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginFolder) { urls in
            Task {
                isImporting = true
                defer { isImporting = false }
                importFeedback = await SettingsPluginImportHelper.handleFileImport(
                    .success(urls),
                    pluginManager: env.pluginManager
                )
            }
        }
    }
}

// MARK: - Pushed Subview: Installed Plugins Management

struct SettingsInstalledPluginsView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var isRefreshingSubs = false
    @State private var isBatchHealthChecking = false
    @State private var importFeedback: String?
    @State private var healthById: [String: SourceHealthResult] = [:]
    @State private var checkingHealthIds: Set<String> = []
    @State private var healthRefreshTick: Int = 0

    private var catalogPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .musicFree || $0.protocolKind == .cr3 }
    }

    private var resolverPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
    }

    private var fastestHealthyLatencyMs: Int? {
        healthById.values
            .filter(\.isHealthy)
            .map(\.latencyMs)
            .min()
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    quickHealthAndPriorityCard

                    if !env.pluginManager.subscriptions.isEmpty {
                        subscriptionsSection
                    }

                    catalogPluginsSection
                    resolverPluginsSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(
                    isLoading: isImporting,
                    loadingText: "正在解析并导入音源插件...",
                    message: importFeedback
                ) {
                    importFeedback = nil
                }
            }
        }
        .navigationTitle("已装音源插件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        importURLString = ""
                        showURLImport = true
                    } label: {
                        Label("从 URL / 订阅导入", systemImage: "link")
                    }
                    Button {
                        presentPluginFilePicker()
                    } label: {
                        Label("导入本地 .js 文件", systemImage: "doc")
                    }
                    Button {
                        presentPluginFolderPicker()
                    } label: {
                        Label("从文件夹导入 .js 插件", systemImage: "folder.badge.plus")
                    }
                } label: {
                    if isImporting {
                        ProgressView().tint(AppTheme.accentInk)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
            }
        }
        .alert("输入插件或订阅 URL", isPresented: $showURLImport) {
            TextField("https://.../plugin.js 或 plugins.json", text: $importURLString)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("导入") {
                Task { await runURLImport() }
            }
        }
        .sheet(item: $selectedPluginForConfig) { plugin in
            PluginConfigSheet(plugin: plugin)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private var quickHealthAndPriorityCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Button {
                    Task { await runAllPluginHealthChecks() }
                } label: {
                    HStack(spacing: 5) {
                        if isBatchHealthChecking {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                        }
                        Text(isBatchHealthChecking ? "测速中..." : "一键测速")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(isBatchHealthChecking || env.pluginManager.installedPlugins.isEmpty)

                Button {
                    presentPluginFilePicker()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.badge.plus")
                        Text("导入 .js")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(AppTheme.surfacePill, in: Capsule())
                    .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                Spacer()

                if let best = fastestHealthyLatencyMs {
                    GlassBadge(text: "最快 \(best)ms", tint: AppTheme.accentMint)
                } else if !env.pluginManager.subscriptions.isEmpty {
                    Button {
                        guard !isRefreshingSubs else { return }
                        Task { await refreshAllSubscriptions() }
                    } label: {
                        HStack(spacing: 4) {
                            if isRefreshingSubs {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text("更新订阅")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefreshingSubs)
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.playerService.preferExternalResolvers },
                    set: { newValue in
                        env.playerService.preferExternalResolvers = newValue
                        env.downloadManager.preferExternalResolvers = newValue
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("优先使用独立解析源（LX / QT）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("直链解析失败时自动回退原目录源")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(16)
        .sourcesPlanDSurface(tint: AppTheme.accentSecondary)
    }

    private var subscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "插件订阅",
                subtitle: "一键拉取并原地更新",
                actionTitle: isRefreshingSubs ? "更新中..." : "全部更新",
                action: {
                    guard !isRefreshingSubs else { return }
                    Task { await refreshAllSubscriptions() }
                }
            )
            VStack(spacing: 10) {
                ForEach(env.pluginManager.subscriptions, id: \.urlString) { sub in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(sub.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                            Text(sub.urlString)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Task { await refreshSingleSubscription(sub) }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.accentPrimary)
                                .frame(width: 32, height: 32)
                                .background(AppTheme.surfaceSubtle, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isRefreshingSubs)

                        Button(role: .destructive) {
                            try? env.pluginManager.deleteSubscription(urlString: sub.urlString)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.accentRose)
                                .frame(width: 32, height: 32)
                                .background(AppTheme.accentRose.opacity(0.10), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .glassCard(cornerRadius: 20)
                }
            }
        }
    }

    private var catalogPluginsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "目录 / 搜索插件",
                subtitle: "MusicFree / CR3 协议",
                actionTitle: "导入",
                action: { presentPluginFilePicker() }
            )
            if catalogPlugins.isEmpty {
                emptyHint("暂未导入目录插件，点击右上角 + 通过 URL、.js 文件或文件夹导入")
            } else {
                VStack(spacing: 10) {
                    ForEach(catalogPlugins, id: \.pluginId) { plugin in
                        pluginCard(plugin, resolverIndex: nil, resolverTotal: 0)
                    }
                }
            }
        }
    }

    private var resolverPluginsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "直链解析源",
                subtitle: "LX Music / QT 协议，按顺序优先解析"
            )
            if resolverPlugins.isEmpty {
                emptyHint("暂未导入直链解析源，导入 .js 脚本后自动接管无损解析")
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(resolverPlugins.enumerated()), id: \.element.pluginId) { idx, plugin in
                        pluginCard(plugin, resolverIndex: idx, resolverTotal: resolverPlugins.count)
                    }
                }
            }
        }
    }

    private func pluginCard(
        _ plugin: InstalledPluginRecord,
        resolverIndex: Int?,
        resolverTotal: Int
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(plugin.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    GlassBadge(
                        text: plugin.protocolKind.displayBadge,
                        tint: plugin.protocolKind == .cr3 ? AppTheme.accentMint : (plugin.protocolKind == .musicFree ? AppTheme.accentSecondary : AppTheme.accentPrimary)
                    )
                }
                HStack(spacing: 6) {
                    Text("v\(plugin.version)")
                    if plugin.protocolKind == .cr3, plugin.isEnabled {
                        let subItems = env.pluginManager.cr3SubProviders(forPluginId: plugin.pluginId)
                        if !subItems.isEmpty {
                            let activeCodes = subItems.filter(\.isEnabled).map { $0.descriptor.platformCode.code.uppercased() }
                            if activeCodes.isEmpty {
                                Text("· 子平台已全部关闭")
                                    .foregroundStyle(AppTheme.accentRose)
                            } else {
                                Text("· \(activeCodes.count)/\(subItems.count) 平台 (" + activeCodes.joined(separator: "/") + ")")
                            }
                        }
                    } else {
                        let platforms = plugin.decodedSupportedPlatforms()
                        if !platforms.isEmpty {
                            Text("· " + platforms.map { $0.uppercased() }.joined(separator: "/"))
                        }
                    }
                    if let health = healthById[plugin.pluginId] {
                        Text("· \(health.isHealthy ? "\(health.latencyMs)ms" : "异常")")
                            .foregroundStyle(health.isHealthy ? AppTheme.accentMint : AppTheme.accentRose)
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)

                if resolverIndex != nil {
                    let _ = healthRefreshTick
                    let runtimeHealth = ResolverHealthTracker.shared.snapshot(for: plugin.pluginId)
                    if runtimeHealth.totalAttempts > 0 || runtimeHealth.isCoolingDown() {
                        HStack(spacing: 6) {
                            let pct = Int((runtimeHealth.successRate * 100).rounded())
                            Text("成功率 \(pct)%")
                                .foregroundStyle(pct >= 70 ? AppTheme.accentMint : (pct >= 40 ? Color.orange : AppTheme.accentRose))
                            if runtimeHealth.averageLatencyMs > 0 {
                                Text("· 均耗 \(runtimeHealth.averageLatencyMs)ms")
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            if runtimeHealth.isCoolingDown() {
                                GlassBadge(text: "熔断冷却", tint: AppTheme.accentRose)
                                Button {
                                    ResolverHealthTracker.shared.reset(resolverId: plugin.pluginId)
                                    healthRefreshTick &+= 1
                                    importFeedback = "已重置「\(plugin.name)」熔断与健康统计"
                                } label: {
                                    Text("恢复")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(AppTheme.surfaceSubtle, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            if let idx = resolverIndex, resolverTotal > 1 {
                HStack(spacing: 4) {
                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: max(0, idx - 1))
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption2.bold())
                            .foregroundStyle(idx > 0 ? AppTheme.textPrimary : AppTheme.textTertiary)
                            .frame(width: 26, height: 26)
                            .background(AppTheme.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(idx == 0)

                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: min(resolverTotal, idx + 2))
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .foregroundStyle(idx < resolverTotal - 1 ? AppTheme.textPrimary : AppTheme.textTertiary)
                            .frame(width: 26, height: 26)
                            .background(AppTheme.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(idx >= resolverTotal - 1)
                }
            }

            Button {
                Task { await runPluginHealthCheck(pluginId: plugin.pluginId) }
            } label: {
                if checkingHealthIds.contains(plugin.pluginId) {
                    ProgressView()
                        .scaleEffect(0.7)
                        .frame(width: 32, height: 32)
                } else {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("检测延迟")

            Button {
                selectedPluginForConfig = plugin
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceSubtle, in: Circle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { plugin.isEnabled },
                set: { newVal in
                    Task {
                        do {
                            try await env.pluginManager.setEnabled(newVal, forPluginId: plugin.pluginId)
                        } catch {
                            importFeedback = LogRedactor.redact(error.localizedDescription)
                        }
                    }
                }
            ))
            .labelsHidden()
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
        .contextMenu {
            if plugin.sourceURLString != nil {
                Button {
                    Task { await refreshSinglePlugin(plugin) }
                } label: {
                    Label("从原链接检查更新", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            Button {
                Task { await runPluginHealthCheck(pluginId: plugin.pluginId) }
            } label: {
                Label("诊断测速", systemImage: "waveform.path.ecg")
            }
            Button {
                selectedPluginForConfig = plugin
            } label: {
                Label("插件配置 / 变量", systemImage: "slider.horizontal.3")
            }
            Button(role: .destructive) {
                try? env.pluginManager.deletePlugin(id: plugin.pluginId)
            } label: {
                Label("删除插件", systemImage: "trash")
            }
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .glassCard(cornerRadius: 20, fillOpacity: 0.72)
    }

    // MARK: - Actions

    private func runAllPluginHealthChecks() async {
        guard !isBatchHealthChecking else { return }
        let pluginIds = env.pluginManager.installedPlugins.map(\.pluginId)
        guard !pluginIds.isEmpty else { return }

        isBatchHealthChecking = true
        defer { isBatchHealthChecking = false }

        var healthyCount = 0
        for pluginId in pluginIds {
            checkingHealthIds.insert(pluginId)
            let res = await env.pluginManager.checkHealth(pluginId: pluginId)
            healthById[pluginId] = res
            checkingHealthIds.remove(pluginId)
            if res.isHealthy { healthyCount += 1 }
        }

        if let best = fastestHealthyLatencyMs {
            importFeedback = "测速完成：\(healthyCount)/\(pluginIds.count) 可用，最快延迟 \(best) ms"
        } else {
            importFeedback = "测速完成：\(healthyCount)/\(pluginIds.count) 可用"
        }
    }

    private func runPluginHealthCheck(pluginId: String) async {
        checkingHealthIds.insert(pluginId)
        defer { checkingHealthIds.remove(pluginId) }
        let res = await env.pluginManager.checkHealth(pluginId: pluginId)
        healthById[pluginId] = res
        importFeedback = res.isHealthy
            ? "诊断正常：\(res.message)（\(res.latencyMs) ms）"
            : "诊断异常：\(res.message)"
    }

    private func refreshAllSubscriptions() async {
        isRefreshingSubs = true
        defer { isRefreshingSubs = false }
        let res = await env.pluginManager.refreshAllSubscriptions()
        importFeedback = "订阅更新完成：更新 \(res.updatedPlugins) 个插件" + (res.failedCount > 0 ? "，\(res.failedCount) 个订阅失败" : "")
    }

    private func refreshSingleSubscription(_ sub: PluginSubscriptionRecord) async {
        isRefreshingSubs = true
        defer { isRefreshingSubs = false }
        do {
            let count = try await env.pluginManager.refreshSubscription(urlString: sub.urlString)
            importFeedback = "已更新「\(sub.name)」（\(count) 个插件）"
        } catch {
            importFeedback = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func refreshSinglePlugin(_ plugin: InstalledPluginRecord) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let updated = try await env.pluginManager.updatePluginFromSource(pluginId: plugin.pluginId)
            importFeedback = "已更新「\(updated.name)」至 v\(updated.version)"
        } catch {
            importFeedback = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func runURLImport() async {
        isImporting = true
        defer { isImporting = false }
        importFeedback = await SettingsPluginImportHelper.runURLImport(
            urlString: importURLString,
            pluginManager: env.pluginManager
        )
    }

    private func presentPluginFilePicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginScripts) { urls in
            Task {
                isImporting = true
                defer { isImporting = false }
                importFeedback = await SettingsPluginImportHelper.handleFileImport(
                    .success(urls),
                    pluginManager: env.pluginManager
                )
            }
        }
    }

    private func presentPluginFolderPicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginFolder) { urls in
            Task {
                isImporting = true
                defer { isImporting = false }
                importFeedback = await SettingsPluginImportHelper.handleFileImport(
                    .success(urls),
                    pluginManager: env.pluginManager
                )
            }
        }
    }
}

// MARK: - Pushed Subview: Remote Sources & NAS Management

struct SettingsRemoteSourcesView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showAddRemoteSource = false
    @State private var isBatchChecking = false
    @State private var feedbackMessage: String?
    @State private var healthById: [String: SourceHealthResult] = [:]
    @State private var checkingHealthIds: Set<String> = []
    @State private var passwordUpdateTarget: RemoteSourceRecord?
    @State private var updatedRemotePassword = ""

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    remoteActionsHeaderCard

                    if env.remoteLibraryManager.sources.isEmpty {
                        Button {
                            showAddRemoteSource = true
                        } label: {
                            HStack(spacing: 14) {
                                SourcesPlanDEmblem(icon: "plus", tint: AppTheme.accentMint, size: 42)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("添加 WebDAV / OpenSubsonic / NAS")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    SourcesPlanDPill(text: "Keychain 加密", tint: AppTheme.accentMint)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                            .padding(16)
                            .sourcesPlanDSurface(tint: AppTheme.accentMint)
                        }
                        .buttonStyle(.plain)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                                remoteSourceCard(source)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(isLoading: false, message: feedbackMessage) {
                    feedbackMessage = nil
                }
            }
        }
        .navigationTitle("远端曲库与 NAS")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddRemoteSource = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
            }
        }
        .sheet(isPresented: $showAddRemoteSource) {
            AddRemoteSourceSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .alert(
            "更新远端密码",
            isPresented: Binding(
                get: { passwordUpdateTarget != nil },
                set: { if !$0 { passwordUpdateTarget = nil } }
            )
        ) {
            SecureField("输入新密码（存储于 Keychain）", text: $updatedRemotePassword)
            Button("取消", role: .cancel) {
                passwordUpdateTarget = nil
                updatedRemotePassword = ""
            }
            Button("保存") {
                if let target = passwordUpdateTarget {
                    do {
                        try env.remoteLibraryManager.updatePassword(updatedRemotePassword, forSourceId: target.sourceId)
                        feedbackMessage = "已更新「\(target.name)」密码"
                    } catch {
                        feedbackMessage = LogRedactor.redact(error.localizedDescription)
                    }
                }
                passwordUpdateTarget = nil
                updatedRemotePassword = ""
            }
        }
    }

    private var remoteActionsHeaderCard: some View {
        HStack(spacing: 10) {
            Button {
                showAddRemoteSource = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text("添加远端源")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accentMint)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }
            .buttonStyle(.plain)

            Button {
                Task { await runAllRemoteHealthChecks() }
            } label: {
                HStack(spacing: 6) {
                    if isBatchChecking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                    }
                    Text(isBatchChecking ? "检测中..." : "全部测速")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accentPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .disabled(isBatchChecking || env.remoteLibraryManager.sources.isEmpty)

            Spacer()

            SourcesPlanDPill(text: "\(env.remoteLibraryManager.sources.count) 个源", tint: AppTheme.accentMint)
        }
        .padding(14)
        .sourcesPlanDSurface(tint: AppTheme.accentMint)
    }

    private func remoteSourceCard(_ source: RemoteSourceRecord) -> some View {
        HStack(spacing: 10) {
            Image(systemName: source.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack")
                .font(.title3.weight(.semibold))
                .foregroundStyle(source.kind == .webdav ? AppTheme.mintGradient : AppTheme.roseGradient)
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    GlassBadge(
                        text: source.kind.displayName,
                        tint: source.kind == .webdav ? AppTheme.accentMint : AppTheme.accentRose
                    )
                    if let health = healthById[source.sourceId] {
                        GlassBadge(
                            text: health.isHealthy ? "\(health.latencyMs)ms" : "异常",
                            tint: health.isHealthy ? AppTheme.accentMint : AppTheme.accentRose
                        )
                    }
                }
                Text(source.baseURLString)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                Task { await runRemoteHealthCheck(sourceId: source.sourceId) }
            } label: {
                if checkingHealthIds.contains(source.sourceId) {
                    ProgressView()
                        .scaleEffect(0.7)
                        .frame(width: 32, height: 32)
                } else {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("检测连接")

            Button {
                updatedRemotePassword = ""
                passwordUpdateTarget = source
            } label: {
                Image(systemName: "key.fill")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.accentPrimary)
                    .frame(width: 32, height: 32)
                    .background(AppTheme.surfaceSubtle, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("更新密码")

            Button(role: .destructive) {
                try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
            } label: {
                Image(systemName: "trash")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.accentRose)
                    .frame(width: 32, height: 32)
                    .background(AppTheme.accentRose.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
        .contextMenu {
            Button {
                updatedRemotePassword = ""
                passwordUpdateTarget = source
            } label: {
                Label("更新密码（Keychain）", systemImage: "key.fill")
            }
            Button {
                Task { await runRemoteHealthCheck(sourceId: source.sourceId) }
            } label: {
                Label("测试连接与延迟", systemImage: "waveform.path.ecg")
            }
            Button(role: .destructive) {
                try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
            } label: {
                Label("删除远端源", systemImage: "trash")
            }
        }
    }

    private func runAllRemoteHealthChecks() async {
        guard !isBatchChecking else { return }
        let ids = env.remoteLibraryManager.sources.map(\.sourceId)
        guard !ids.isEmpty else { return }

        isBatchChecking = true
        defer { isBatchChecking = false }

        var healthyCount = 0
        for id in ids {
            checkingHealthIds.insert(id)
            let res = await env.remoteLibraryManager.checkHealth(sourceId: id)
            healthById[id] = res
            checkingHealthIds.remove(id)
            if res.isHealthy { healthyCount += 1 }
        }
        feedbackMessage = "远端连接检测完成：\(healthyCount)/\(ids.count) 可用"
    }

    private func runRemoteHealthCheck(sourceId: String) async {
        checkingHealthIds.insert(sourceId)
        defer { checkingHealthIds.remove(sourceId) }
        let res = await env.remoteLibraryManager.checkHealth(sourceId: sourceId)
        healthById[sourceId] = res
        feedbackMessage = res.isHealthy
            ? "远端连接正常（\(res.latencyMs) ms）"
            : "远端连接异常：\(res.message)"
    }
}

// MARK: - Pushed Compact 2-Card Subview: Proxy Routing & Cellular Transcode

struct SettingsProxyAndTranscodeView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case networkProxy
        case remoteTranscode
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 15) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeSheet = .networkProxy
                    } label: {
                        HStack(spacing: 14) {
                            SourcesPlanDEmblem(icon: "network.badge.shield.half.filled", tint: AppTheme.accentLavender, size: 46)
                            VStack(alignment: .leading, spacing: 7) {
                                Text("按源代理与反代域名")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                SourcesPlanDPill(text: "HTTP·SOCKS5", tint: AppTheme.accentLavender)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
                        .sourcesPlanDSurface(tint: AppTheme.accentLavender)
                        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        activeSheet = .remoteTranscode
                    } label: {
                        HStack(spacing: 14) {
                            SourcesPlanDEmblem(icon: "antenna.radiowaves.left.and.right", tint: AppTheme.accentSecondary, size: 46)
                            VStack(alignment: .leading, spacing: 7) {
                                Text("远端蜂窝转码与离线同步")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                SourcesPlanDPill(text: "OPUS·AAC", tint: AppTheme.accentSecondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
                        .sourcesPlanDSurface(tint: AppTheme.accentSecondary)
                        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("代理与蜂窝转码")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .networkProxy:
                    NetworkProxyRoutingSheet()
                case .remoteTranscode:
                    RemoteTranscodeAndSyncSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }
}

// MARK: - Plan D Self-Contained Card Primitives

fileprivate struct SourcesPlanDEmblem: View {
    let icon: String
    let tint: Color
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: tint.opacity(0.24), radius: 6, y: 3)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

fileprivate struct SourcesPlanDPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.6))
    }
}

fileprivate struct SourcesPlanDTileLabel: View {
    let icon: String
    let title: String
    let pill: String
    let tint: Color
    var minHeight: CGFloat = 116

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                SourcesPlanDEmblem(icon: icon, tint: tint, size: 40)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                SourcesPlanDPill(text: pill, tint: tint)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .sourcesPlanDSurface(tint: tint)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

fileprivate extension View {
    func sourcesPlanDSurface(tint: Color, cornerRadius: CGFloat = 26) -> some View {
        self
            .background(
                LinearGradient(
                    colors: [tint.opacity(0.14), tint.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .glassCard(cornerRadius: cornerRadius, tint: tint)
    }
}
