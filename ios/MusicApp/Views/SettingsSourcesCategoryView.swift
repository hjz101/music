import MusicCore
import SwiftUI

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

struct SettingsSourcesCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case platformAccounts
        case pluginSubscriptionHub
        case pluginStudio
        case addRemoteSource
        case remoteTranscode
        case networkProxy
        case podcastRadio
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var isRefreshingSubs = false
    @State private var isBatchHealthChecking = false
    @State private var importFeedback: String?
    @State private var healthById: [String: SourceHealthResult] = [:]
    @State private var checkingHealthIds: Set<String> = []
    @State private var passwordUpdateTarget: RemoteSourceRecord?
    @State private var updatedRemotePassword = ""
    @State private var healthRefreshTick: Int = 0

    private var catalogPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .musicFree || $0.protocolKind == .cr3 }
    }

    private var resolverPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
    }

    private var totalSourcesCount: Int {
        env.pluginManager.installedPlugins.count + env.remoteLibraryManager.sources.count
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
                    platformAndServicesCard

                    quickHealthAndPriorityCard

                    if !env.pluginManager.subscriptions.isEmpty {
                        subscriptionsSection
                    }

                    catalogPluginsSection

                    resolverPluginsSection

                    remoteSourcesSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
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
                        importFeedback = "已更新「\(target.name)」密码"
                    } catch {
                        importFeedback = LogRedactor.redact(error.localizedDescription)
                    }
                }
                passwordUpdateTarget = nil
                updatedRemotePassword = ""
            }
        }
        .sheet(item: $selectedPluginForConfig) { plugin in
            PluginConfigSheet(plugin: plugin)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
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
                case .remoteTranscode:
                    RemoteTranscodeAndSyncSheet()
                case .networkProxy:
                    NetworkProxyRoutingSheet()
                case .podcastRadio:
                    PodcastRadioView()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Toolbar Menu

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

    // MARK: - Platform Accounts & Services

    private var platformAndServicesCard: some View {
        let loggedIn = env.platformAccountStore.loggedInPlatforms
        return VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "person.crop.circle.badge.checkmark",
                tint: AppTheme.accentRose,
                title: "平台账号与官方播放",
                subtitle: loggedIn.isEmpty
                    ? "登录网易云 / QQ / 酷狗等账号，官方 API 播歌与导入歌单"
                    : "已登录 \(loggedIn.count) 个平台：\(loggedIn.map(\.displayName).joined(separator: "、"))"
            ) {
                activeSheet = .platformAccounts
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "gauge.with.dots.needle.67percent",
                tint: AppTheme.accentMint,
                title: "音源订阅仓库与测速排序",
                subtitle: "管理 \(env.pluginManager.subscriptions.count) 个订阅 · 一键更新与按延迟自动排序"
            ) {
                activeSheet = .pluginSubscriptionHub
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "chevron.left.forwardslash.chevron.right",
                tint: AppTheme.accentLavender,
                title: "Plugin Studio 音源开发调试工作台",
                subtitle: "编辑 JS 音源 · MusicFree/LX/QT 校验 · 单步调试与 HTTP 抓包"
            ) {
                activeSheet = .pluginStudio
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "antenna.radiowaves.left.and.right",
                tint: AppTheme.accentSecondary,
                title: "远端蜂窝转码与离线同步队列",
                subtitle: "Subsonic / Jellyfin / Plex 按网速转码 OPUS/AAC + 离线状态回传"
            ) {
                activeSheet = .remoteTranscode
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "network.badge.shield.half.filled",
                tint: AppTheme.accentLavender,
                title: "按源代理与自定义反代域名",
                subtitle: "独立配置 HTTP / SOCKS5 代理与镜像域名，无需全局 VPN"
            ) {
                activeSheet = .networkProxy
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "dot.radiowaves.left.and.right",
                tint: AppTheme.accentPrimary,
                title: "播客 RSS 与网络广播",
                subtitle: "订阅播客 RSS、收听内置/自建网络电台（自动断点记忆）"
            ) {
                activeSheet = .podcastRadio
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            NavigationLink {
                WiFiTransferView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "wifi.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentMint)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentMint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Wi-Fi 局域网传歌")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            if env.wifiTransferServer.isRunning {
                                GlassBadge(text: "运行中", tint: AppTheme.accentMint)
                            }
                        }
                        Text("电脑/手机浏览器配对 PIN 码批量上传无损音频与 .lrc 歌词")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.caption2.bold())
                        .foregroundStyle(AppTheme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Quick Health Check & Resolver Priority

    private var quickHealthAndPriorityCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Button {
                    Task { await runAllHealthChecks() }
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
                .disabled(isBatchHealthChecking || totalSourcesCount == 0)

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
                    Text("开启后优先走直链解析脚本，失败自动回退原目录源")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Subscriptions, Plugins & Remote Sources

    private var subscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "插件订阅",
                subtitle: "一键拉取并原地更新，保留已配置的变量与优先级",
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
                    .glassCard(cornerRadius: 18)
                }
            }
        }
    }

    private var catalogPluginsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "目录 / 搜索插件",
                subtitle: "MusicFree / CR3 协议，提供搜歌、榜单、歌单与歌词",
                actionTitle: "导入",
                action: { presentPluginFilePicker() }
            )
            if catalogPlugins.isEmpty {
                emptyGlassHint("暂未导入目录插件，点击右上角 + 通过 URL 订阅、本地 .js 或文件夹导入")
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
                subtitle: "LX Music / QT 协议，按顺序优先尝试高音质解析"
            )
            if resolverPlugins.isEmpty {
                emptyGlassHint("暂未导入直链解析源，导入 .js 脚本后即可自动接管无损与 Hi-Res 解析")
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(resolverPlugins.enumerated()), id: \.element.pluginId) { idx, plugin in
                        pluginCard(plugin, resolverIndex: idx, resolverTotal: resolverPlugins.count)
                    }
                }
            }
        }
    }

    private var remoteSourcesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "远端曲库",
                subtitle: "WebDAV（NAS/网盘）与 OpenSubsonic（Navidrome/Jellyfin）",
                actionTitle: "添加",
                action: { activeSheet = .addRemoteSource }
            )
            if env.remoteLibraryManager.sources.isEmpty {
                Button {
                    activeSheet = .addRemoteSource
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(AppTheme.mintGradient)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("添加 WebDAV / OpenSubsonic 曲库")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("密码仅加密存储于系统 Keychain")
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
            } else {
                VStack(spacing: 10) {
                    ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                        remoteSourceCard(source)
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
        .glassCard(cornerRadius: 20)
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

            Button(role: .destructive) {
                try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
            } label: {
                Image(systemName: "trash")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.accentRose)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.accentRose.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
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

    private func emptyGlassHint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 18, fillOpacity: 0.72)
    }

    // MARK: - Actions

    private func runAllHealthChecks() async {
        guard !isBatchHealthChecking else { return }
        let pluginIds = env.pluginManager.installedPlugins.map(\.pluginId)
        let remoteIds = env.remoteLibraryManager.sources.map(\.sourceId)
        guard !pluginIds.isEmpty || !remoteIds.isEmpty else { return }

        isBatchHealthChecking = true
        defer { isBatchHealthChecking = false }

        var healthyCount = 0
        var totalCount = 0

        for pluginId in pluginIds {
            checkingHealthIds.insert(pluginId)
            let res = await env.pluginManager.checkHealth(pluginId: pluginId)
            healthById[pluginId] = res
            checkingHealthIds.remove(pluginId)
            totalCount += 1
            if res.isHealthy { healthyCount += 1 }
        }

        for sourceId in remoteIds {
            checkingHealthIds.insert(sourceId)
            let res = await env.remoteLibraryManager.checkHealth(sourceId: sourceId)
            healthById[sourceId] = res
            checkingHealthIds.remove(sourceId)
            totalCount += 1
            if res.isHealthy { healthyCount += 1 }
        }

        if let best = fastestHealthyLatencyMs {
            importFeedback = "测速完成：\(healthyCount)/\(totalCount) 可用，最快延迟 \(best) ms"
        } else {
            importFeedback = "测速完成：\(healthyCount)/\(totalCount) 可用"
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

    private func runRemoteHealthCheck(sourceId: String) async {
        checkingHealthIds.insert(sourceId)
        defer { checkingHealthIds.remove(sourceId) }
        let res = await env.remoteLibraryManager.checkHealth(sourceId: sourceId)
        healthById[sourceId] = res
        importFeedback = res.isHealthy
            ? "远端连接正常（\(res.latencyMs) ms）"
            : "远端连接异常：\(res.message)"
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
