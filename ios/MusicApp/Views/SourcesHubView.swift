import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct SourcesHubView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.colorScheme) private var colorScheme

    private enum DisplayMode: String, CaseIterable, Identifiable {
        case aggregated = "按平台聚合"
        case byPlugin = "按插件分组"
        var id: String { rawValue }
    }

    @AppStorage("com.hjz101.music.sourcesHubDisplayMode")
    private var displayModeRaw: String = DisplayMode.aggregated.rawValue

    @State private var collapsedSectionIds: Set<String> = []
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var isRefreshingSubs = false
    @State private var importFeedback: String?
    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showAddRemoteSource = false
    @State private var showManageListSheet = false
    @State private var selectedAggregatedTile: AggregatedPlatformItem?
    @State private var passwordUpdateTarget: RemoteSourceRecord?
    @State private var updatedRemotePassword = ""
    @State private var healthById: [String: SourceHealthResult] = [:]
    @State private var checkingHealthIds: Set<String> = []
    @State private var healthRefreshTick: Int = 0

    private var displayMode: DisplayMode {
        get { DisplayMode(rawValue: displayModeRaw) ?? .aggregated }
        nonmutating set { displayModeRaw = newValue.rawValue }
    }

    private struct AggregatedPlatformItem: Identifiable {
        struct Contributor: Identifiable {
            let id: String
            let plugin: InstalledPluginRecord
            let cr3ProviderId: String?
            let roleSummary: String
            let maxQuality: AudioQuality?
            let isEnabled: Bool
        }

        var id: String { platform.code }
        let platform: PlatformCode
        let displayName: String
        let maxQuality: AudioQuality?
        let hasCatalogSearch: Bool
        let hasExternalResolver: Bool
        let isAnyCatalogActive: Bool
        let contributors: [Contributor]
    }

    private struct PluginPlatformTileItem: Identifiable {
        let id: String
        let plugin: InstalledPluginRecord
        let platform: PlatformCode
        let title: String
        let subtitle: String
        let cr3ProviderId: String?
        let isActive: Bool
    }

    private var localTotalTracksCount: Int {
        env.localLibraryManager.singleTracks.count
            + env.localLibraryManager.folderTracksById.values.reduce(0) { $0 + $1.count }
    }

    private var libraryServiceSourceCount: Int {
        1 + env.remoteLibraryManager.sources.count
    }

    private var aggregatedPlatforms: [AggregatedPlatformItem] {
        _ = env.pluginManager.cr3PreferencesRevision
        let standardOrder: [PlatformCode] = [.kg, .kw, .mg, .qs, .tx, .wy]
        var buckets: [PlatformCode: [AggregatedPlatformItem.Contributor]] = [:]
        var namesByPlatform: [PlatformCode: String] = [:]
        var hasSearchByPlatform: [PlatformCode: Bool] = [:]
        var hasResolverByPlatform: [PlatformCode: Bool] = [:]
        var hasActiveSearchByPlatform: [PlatformCode: Bool] = [:]

        for plugin in env.pluginManager.installedPlugins {
            let qualityMap = plugin.decodedSupportedQualitiesByPlatform()
            switch plugin.protocolKind {
            case .cr3:
                let subItems = env.pluginManager.cr3SubProviders(forPluginId: plugin.pluginId)
                if !subItems.isEmpty {
                    for sub in subItems {
                        let p = sub.descriptor.platformCode
                        namesByPlatform[p] = namesByPlatform[p] ?? sub.descriptor.name
                        let bestQ = sub.descriptor.qualities.max() ?? qualityMap[p]?.max()
                        let isActive = plugin.isEnabled && sub.isEnabled
                        hasSearchByPlatform[p] = true
                        if isActive { hasActiveSearchByPlatform[p] = true }
                        if sub.descriptor.capabilities.contains(.resolveMedia) && isActive {
                            hasResolverByPlatform[p] = hasResolverByPlatform[p] ?? false
                        }
                        buckets[p, default: []].append(
                            .init(
                                id: "\(plugin.pluginId)::\(sub.id)",
                                plugin: plugin,
                                cr3ProviderId: sub.id,
                                roleSummary: "CR3 · 搜索 / 榜单 / 播放",
                                maxQuality: bestQ,
                                isEnabled: isActive
                            )
                        )
                    }
                } else {
                    for (p, qualities) in qualityMap {
                        namesByPlatform[p] = namesByPlatform[p] ?? p.displayName
                        hasSearchByPlatform[p] = true
                        if plugin.isEnabled { hasActiveSearchByPlatform[p] = true }
                        buckets[p, default: []].append(
                            .init(
                                id: "\(plugin.pluginId)::\(p.code)",
                                plugin: plugin,
                                cr3ProviderId: nil,
                                roleSummary: "CR3 · 目录与解析",
                                maxQuality: qualities.max(),
                                isEnabled: plugin.isEnabled
                            )
                        )
                    }
                }

            case .musicFree:
                let rawName = plugin.platformName ?? plugin.name
                let p = PlatformCode.normalize(rawName)
                namesByPlatform[p] = namesByPlatform[p] ?? p.displayName
                hasSearchByPlatform[p] = true
                if plugin.isEnabled { hasActiveSearchByPlatform[p] = true }
                let bestQ = qualityMap[p]?.max() ?? .flac
                buckets[p, default: []].append(
                    .init(
                        id: "\(plugin.pluginId)::mf",
                        plugin: plugin,
                        cr3ProviderId: nil,
                        roleSummary: "MusicFree · 搜索 / 歌单 / 歌词",
                        maxQuality: bestQ,
                        isEnabled: plugin.isEnabled
                    )
                )

            case .lxMusic, .qtPlugin:
                for (p, qualities) in qualityMap {
                    namesByPlatform[p] = namesByPlatform[p] ?? p.displayName
                    if plugin.isEnabled {
                        hasResolverByPlatform[p] = true
                    }
                    buckets[p, default: []].append(
                        .init(
                            id: "\(plugin.pluginId)::\(p.code)",
                            plugin: plugin,
                            cr3ProviderId: nil,
                            roleSummary: "\(plugin.protocolKind.displayBadge) · 高音质直链解析",
                            maxQuality: qualities.max(),
                            isEnabled: plugin.isEnabled
                        )
                    )
                }
            }
        }

        let allPlatforms = buckets.keys.sorted { lhs, rhs in
            let lIdx = standardOrder.firstIndex(of: lhs) ?? 999
            let rIdx = standardOrder.firstIndex(of: rhs) ?? 999
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.code < rhs.code
        }

        return allPlatforms.compactMap { platform in
            guard let contributors = buckets[platform], !contributors.isEmpty else { return nil }
            let hasCatalog = hasSearchByPlatform[platform] ?? false
            // Hide non-standard custom keys (e.g. LX pseudo-sources like "git", "local", "temp")
            // unless an actual catalog plugin (CR3 / MusicFree) provides directory data for them.
            if case .custom = platform, !hasCatalog {
                return nil
            }
            let enabledContributors = contributors.filter(\.isEnabled)
            let qualityPool = (enabledContributors.isEmpty ? contributors : enabledContributors).compactMap(\.maxQuality)
            let bestQ = qualityPool.max()
            return AggregatedPlatformItem(
                platform: platform,
                displayName: spacedPlatformTitle(for: platform, fallback: namesByPlatform[platform] ?? platform.displayName),
                maxQuality: bestQ,
                hasCatalogSearch: hasCatalog,
                hasExternalResolver: hasResolverByPlatform[platform] ?? false,
                isAnyCatalogActive: hasActiveSearchByPlatform[platform] ?? false,
                contributors: contributors
            )
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.10
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        modeSwitchBar

                        libraryAndServicesSection

                        if env.pluginManager.installedPlugins.isEmpty {
                            emptyPluginsCard
                        } else if displayMode == .aggregated {
                            aggregatedPlatformsSection
                        } else {
                            groupedByPluginSections
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    feedbackBanner
                }
            }
            .navigationTitle("音源")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    capsuleToolbarControl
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
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showManageListSheet) {
                managePluginsListSheet
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(item: $selectedAggregatedTile) { item in
                aggregatedPlatformDetailSheet(item)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    // MARK: - Top Capsule Toolbar & Mode Bar

    private var capsuleToolbarControl: some View {
        HStack(spacing: 0) {
            Button {
                showManageListSheet = true
            } label: {
                Image(systemName: "checklist")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .frame(width: 38, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("管理音源脚本")

            Divider()
                .frame(height: 16)
                .overlay(AppTheme.surfaceSubtle)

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
                    Label("从文件夹批量导入 .js", systemImage: "folder.badge.plus")
                }
                Divider()
                Button {
                    showAddRemoteSource = true
                } label: {
                    Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
                }
            } label: {
                Group {
                    if isImporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                }
                .frame(width: 38, height: 32)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(AppTheme.surfacePill, in: Capsule())
        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
        .shadow(color: AppTheme.softShadow, radius: 8, y: 3)
    }

    private var modeSwitchBar: some View {
        HStack(spacing: 8) {
            ForEach(DisplayMode.allCases) { mode in
                let selected = displayMode == mode
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        displayMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .aggregated ? "square.grid.2x2.fill" : "rectangle.stack.fill")
                            .font(.caption2.weight(.semibold))
                        Text(mode.rawValue)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(selected ? Color.clear : AppTheme.borderHairline, lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                let next = !env.playerService.preferExternalResolvers
                env.playerService.preferExternalResolvers = next
                env.downloadManager.preferExternalResolvers = next
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(env.playerService.preferExternalResolvers ? AppTheme.accentMint : AppTheme.textTertiary)
                        .frame(width: 6, height: 6)
                    Text(env.playerService.preferExternalResolvers ? "联合解析已开" : "仅原源解析")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AppTheme.surfacePill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Section 1: Library & Services (曲库与服务)

    private var libraryAndServicesSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("曲库与服务")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                Button {
                    showManageListSheet = true
                } label: {
                    Text("管理 \(libraryServiceSourceCount) 个来源")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color(red: 0.18, green: 0.54, blue: 0.44))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            LazyVGrid(columns: columns, spacing: 12) {
                NavigationLink {
                    LocalLibraryView()
                } label: {
                    SourceGradientTile(
                        title: "本机文件",
                        subtitle: localTotalTracksCount > 0
                            ? "已导入 \(localTotalTracksCount) 首音频"
                            : "添加音乐文件夹",
                        style: .localFiles,
                        isEnabled: true
                    )
                }
                .buttonStyle(TactileScaleButtonStyle())

                if env.remoteLibraryManager.sources.isEmpty {
                    Button {
                        showAddRemoteSource = true
                    } label: {
                        SourceGradientTile(
                            title: "云端与 NAS",
                            subtitle: "连接 WebDAV / Subsonic",
                            style: .remoteCloud,
                            isEnabled: true
                        )
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                } else {
                    ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                        NavigationLink {
                            RemoteLibraryBrowserView(
                                sourceId: source.sourceId,
                                title: source.name,
                                path: nil
                            )
                        } label: {
                            SourceGradientTile(
                                title: source.name,
                                subtitle: "\(source.kind.displayName) · 浏览曲库",
                                style: (source.kind == .webdav || source.kind == .openlist) ? .remoteCloud : .subsonicServer,
                                isEnabled: true
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                        .contextMenu {
                            Button {
                                updatedRemotePassword = ""
                                passwordUpdateTarget = source
                            } label: {
                                Label("更新密码（Keychain）", systemImage: "key.fill")
                            }
                            Button(role: .destructive) {
                                try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
                            } label: {
                                Label("删除远端源", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 2A: Aggregated Platform Grid (音源平台聚合)

    private var aggregatedPlatformsSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        let sectionId = "__aggregated__"
        let isCollapsed = collapsedSectionIds.contains(sectionId)

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("全网聚合音源（\(aggregatedPlatforms.count) 个平台 · \(env.pluginManager.installedPlugins.count) 个脚本协同）")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    toggleCollapse(sectionId)
                } label: {
                    Text(isCollapsed ? "展开" : "收起")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            if !isCollapsed {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(aggregatedPlatforms) { item in
                        NavigationLink {
                            PlatformPortalView(
                                platform: item.platform,
                                title: item.displayName,
                                preferredSourceId: nil,
                                onOpenSourceConfig: {
                                    selectedAggregatedTile = item
                                }
                            )
                        } label: {
                            SourceGradientTile(
                                title: item.displayName,
                                subtitle: aggregatedSubtitle(for: item),
                                badgeText: item.contributors.count > 1 ? "\(item.contributors.count)源聚合" : nil,
                                style: .platform(item.platform),
                                isEnabled: item.isAnyCatalogActive || (!item.hasCatalogSearch && item.hasExternalResolver)
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                        .contextMenu {
                            Button {
                                selectedAggregatedTile = item
                            } label: {
                                Label("管理参与该平台的脚本", systemImage: "slider.horizontal.3")
                            }
                        }
                    }
                }
            }
        }
    }

    private func aggregatedSubtitle(for item: AggregatedPlatformItem) -> String {
        let qText = qualityBadgeText(for: item.maxQuality, platform: item.platform)
        if item.hasCatalogSearch && item.hasExternalResolver {
            return item.isAnyCatalogActive ? qText : "已停用搜索"
        } else if item.hasCatalogSearch {
            return item.isAnyCatalogActive ? qText : "已停用"
        } else if item.hasExternalResolver {
            return "\(qText) · 仅解析"
        }
        return "未启用"
    }

    // MARK: - Section 2B: Per-Plugin Grouped Grid (按脚本分组展开，1:1 对应参考图)

    private var groupedByPluginSections: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 22) {
            ForEach(env.pluginManager.installedPlugins, id: \.pluginId) { plugin in
                let sectionId = "plugin::\(plugin.pluginId)"
                let isCollapsed = collapsedSectionIds.contains(sectionId)
                let tiles = tilesForPlugin(plugin)

                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        Button {
                            selectedPluginForConfig = plugin
                        } label: {
                            HStack(spacing: 6) {
                                Text(sectionTitle(for: plugin))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                                GlassBadge(
                                    text: plugin.protocolKind.displayBadge,
                                    tint: plugin.protocolKind == .cr3 ? AppTheme.accentMint : AppTheme.accentPrimary
                                )
                                if !plugin.isEnabled {
                                    GlassBadge(text: "已停用", tint: AppTheme.textTertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            toggleCollapse(sectionId)
                        } label: {
                            Text(isCollapsed ? "展开" : "收起")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 2)

                    if !isCollapsed {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(tiles) { tile in
                                let scopedSourceId: String? = {
                                    if tile.plugin.protocolKind == .cr3, let pid = tile.cr3ProviderId {
                                        return "\(tile.plugin.pluginId)::\(pid)"
                                    }
                                    if tile.plugin.protocolKind == .musicFree {
                                        return tile.plugin.pluginId
                                    }
                                    return nil
                                }()
                                NavigationLink {
                                    PlatformPortalView(
                                        platform: tile.platform,
                                        title: tile.title,
                                        preferredSourceId: scopedSourceId,
                                        onOpenSourceConfig: {
                                            selectedPluginForConfig = tile.plugin
                                        }
                                    )
                                } label: {
                                    SourceGradientTile(
                                        title: tile.title,
                                        subtitle: tile.subtitle,
                                        style: .platform(tile.platform),
                                        isEnabled: tile.isActive
                                    )
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                                .contextMenu {
                                    if let providerId = tile.cr3ProviderId {
                                        Button {
                                            env.pluginManager.setCR3SubProviderEnabled(
                                                pluginId: plugin.pluginId,
                                                providerId: providerId,
                                                isEnabled: !tile.isActive
                                            )
                                        } label: {
                                            Label(
                                                tile.isActive ? "停用该平台搜索" : "启用该平台搜索",
                                                systemImage: tile.isActive ? "pause.circle" : "play.circle"
                                            )
                                        }
                                    }
                                    Button {
                                        selectedPluginForConfig = plugin
                                    } label: {
                                        Label("插件详情与排序", systemImage: "slider.horizontal.3")
                                    }
                                    Button {
                                        Task {
                                            try? await env.pluginManager.setEnabled(!plugin.isEnabled, forPluginId: plugin.pluginId)
                                        }
                                    } label: {
                                        Label(plugin.isEnabled ? "停用整包脚本" : "启用整包脚本", systemImage: "power")
                                    }
                                    Button(role: .destructive) {
                                        try? env.pluginManager.deletePlugin(id: plugin.pluginId)
                                    } label: {
                                        Label("删除脚本", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func tilesForPlugin(_ plugin: InstalledPluginRecord) -> [PluginPlatformTileItem] {
        _ = env.pluginManager.cr3PreferencesRevision
        let standardOrder: [PlatformCode] = [.kg, .kw, .mg, .qs, .tx, .wy]
        let qualityMap = plugin.decodedSupportedQualitiesByPlatform()

        switch plugin.protocolKind {
        case .cr3:
            let subs = env.pluginManager.cr3SubProviders(forPluginId: plugin.pluginId)
            if !subs.isEmpty {
                return subs.map { sub in
                    let p = sub.descriptor.platformCode
                    let bestQ = sub.descriptor.qualities.max() ?? qualityMap[p]?.max()
                    let active = plugin.isEnabled && sub.isEnabled
                    return PluginPlatformTileItem(
                        id: "\(plugin.pluginId)::\(sub.id)",
                        plugin: plugin,
                        platform: p,
                        title: spacedPlatformTitle(for: p, fallback: sub.descriptor.name),
                        subtitle: active ? qualityBadgeText(for: bestQ, platform: p) : "已停用",
                        cr3ProviderId: sub.id,
                        isActive: active
                    )
                }
            }

        case .musicFree:
            let p = PlatformCode.normalize(plugin.platformName ?? plugin.name)
            let bestQ = qualityMap[p]?.max() ?? .flac
            return [
                PluginPlatformTileItem(
                    id: "\(plugin.pluginId)::mf",
                    plugin: plugin,
                    platform: p,
                    title: spacedPlatformTitle(for: p, fallback: plugin.platformName ?? plugin.name),
                    subtitle: plugin.isEnabled ? qualityBadgeText(for: bestQ, platform: p) : "已停用",
                    cr3ProviderId: nil,
                    isActive: plugin.isEnabled
                )
            ]

        case .lxMusic, .qtPlugin:
            break
        }

        let visiblePlatforms: [PlatformCode] = {
            let keys = Array(qualityMap.keys)
            if plugin.protocolKind == .lxMusic || plugin.protocolKind == .qtPlugin {
                let standardOnly = keys.filter {
                    if case .custom = $0 { return false }
                    return true
                }
                if !standardOnly.isEmpty { return standardOnly }
            }
            return keys
        }()
        let sortedPlatforms = visiblePlatforms.sorted { lhs, rhs in
            let lIdx = standardOrder.firstIndex(of: lhs) ?? 999
            let rIdx = standardOrder.firstIndex(of: rhs) ?? 999
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.code < rhs.code
        }
        if sortedPlatforms.isEmpty {
            let fallback = PlatformCode.normalize(plugin.platformName ?? plugin.name)
            return [
                PluginPlatformTileItem(
                    id: "\(plugin.pluginId)::default",
                    plugin: plugin,
                    platform: fallback,
                    title: plugin.name,
                    subtitle: plugin.isEnabled ? "此来源最高音质" : "已停用",
                    cr3ProviderId: nil,
                    isActive: plugin.isEnabled
                )
            ]
        }

        return sortedPlatforms.map { p in
            let bestQ = qualityMap[p]?.max()
            return PluginPlatformTileItem(
                id: "\(plugin.pluginId)::\(p.code)",
                plugin: plugin,
                platform: p,
                title: spacedPlatformTitle(for: p, fallback: p.displayName),
                subtitle: plugin.isEnabled ? qualityBadgeText(for: bestQ, platform: p) : "已停用",
                cr3ProviderId: nil,
                isActive: plugin.isEnabled
            )
        }
    }

    private func handlePluginTileTap(_ tile: PluginPlatformTileItem) {
        if tile.plugin.protocolKind == .cr3, tile.plugin.isEnabled, let providerId = tile.cr3ProviderId {
            env.pluginManager.setCR3SubProviderEnabled(
                pluginId: tile.plugin.pluginId,
                providerId: providerId,
                isEnabled: !tile.isActive
            )
        } else {
            selectedPluginForConfig = tile.plugin
        }
    }

    private var emptyPluginsCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(AppTheme.primaryGradient)
            Text("暂未导入音源脚本")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            Text("点击右上角 + 导入 CR3、MusicFree、LX Music 或 QT 的 .js 脚本，即可自动展开各平台无损音源卡片。")
                .font(.footnote)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button {
                    presentPluginFilePicker()
                } label: {
                    Label("导入本地 .js", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(AppTheme.accentInk, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    importURLString = ""
                    showURLImport = true
                } label: {
                    Label("从 URL 导入", systemImage: "link")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 24)
    }

    // MARK: - Aggregated Platform Inspector Sheet

    private func aggregatedPlatformDetailSheet(_ item: AggregatedPlatformItem) -> some View {
        let liveItem = aggregatedPlatforms.first(where: { $0.id == item.id }) ?? item
        return NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    Section {
                        HStack(spacing: 14) {
                            SourcePlatformIconBadge(style: .platform(liveItem.platform), size: 46)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(liveItem.displayName)
                                    .font(.headline)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text(qualityBadgeText(for: liveItem.maxQuality, platform: liveItem.platform) + " · 共 \(liveItem.contributors.count) 个脚本协同")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section {
                        ForEach(liveItem.contributors) { contrib in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(contrib.plugin.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        GlassBadge(
                                            text: contrib.plugin.protocolKind.displayBadge,
                                            tint: contrib.plugin.protocolKind == .cr3 ? AppTheme.accentMint : AppTheme.accentPrimary
                                        )
                                    }
                                    Text(
                                        contrib.roleSummary
                                        + (contrib.maxQuality.map { " · 最高 \($0.displayName)" } ?? "")
                                    )
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                }

                                Spacer()

                                Button {
                                    selectedAggregatedTile = nil
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                        selectedPluginForConfig = contrib.plugin
                                    }
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .frame(width: 30, height: 30)
                                        .background(AppTheme.surfaceSubtle, in: Circle())
                                }
                                .buttonStyle(.plain)

                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { contrib.isEnabled },
                                        set: { newVal in
                                            if let cr3ProviderId = contrib.cr3ProviderId, contrib.plugin.isEnabled {
                                                env.pluginManager.setCR3SubProviderEnabled(
                                                    pluginId: contrib.plugin.pluginId,
                                                    providerId: cr3ProviderId,
                                                    isEnabled: newVal
                                                )
                                            } else {
                                                Task {
                                                    try? await env.pluginManager.setEnabled(newVal, forPluginId: contrib.plugin.pluginId)
                                                }
                                            }
                                        }
                                    )
                                )
                                .labelsHidden()
                                .tint(AppTheme.accentPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    } header: {
                        Text("参与该平台的音源脚本")
                    } footer: {
                        Text("搜索与榜单由 CR3 / MusicFree 提供；播放时若开启联合解析，会优先走 LX / QT 高音质直链并在失败时自动回退。")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(liveItem.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        selectedAggregatedTile = nil
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Manage Plugins Sheet (右上角列表按钮)

    private var managePluginsListSheet: some View {
        let resolvers = env.pluginManager.installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
        let catalogs = env.pluginManager.installedPlugins.filter { $0.protocolKind == .cr3 || $0.protocolKind == .musicFree }

        return NavigationStack {
            ZStack {
                PastelMeshBackground()
                List {
                    if !env.pluginManager.subscriptions.isEmpty {
                        Section {
                            ForEach(env.pluginManager.subscriptions, id: \.urlString) { sub in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(sub.name)
                                            .font(.subheadline.weight(.semibold))
                                        Text(sub.urlString)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        Task { await refreshSingleSubscription(sub) }
                                    } label: {
                                        Image(systemName: "arrow.triangle.2.circlepath")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                                .swipeActions {
                                    Button("删除", role: .destructive) {
                                        try? env.pluginManager.deleteSubscription(urlString: sub.urlString)
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                Text("订阅源")
                                Spacer()
                                Button(isRefreshingSubs ? "更新中..." : "全部更新") {
                                    Task { await refreshAllSubscriptions() }
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(isRefreshingSubs)
                            }
                        }
                    }

                    Section("搜索与目录音源（CR3 / MusicFree）") {
                        if catalogs.isEmpty {
                            Text("暂无目录插件")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(catalogs, id: \.pluginId) { plugin in
                                managePluginRow(plugin, resolverIndex: nil, resolverTotal: 0)
                            }
                        }
                    }

                    Section("高音质直链解析源（LX / QT 优先级排序）") {
                        if resolvers.isEmpty {
                            Text("暂无独立直链解析源")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(Array(resolvers.enumerated()), id: \.element.pluginId) { idx, plugin in
                                managePluginRow(plugin, resolverIndex: idx, resolverTotal: resolvers.count)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("管理全部来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showManageListSheet = false }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func managePluginRow(_ plugin: InstalledPluginRecord, resolverIndex: Int?, resolverTotal: Int) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    GlassBadge(
                        text: plugin.protocolKind.displayBadge,
                        tint: plugin.protocolKind == .cr3 ? AppTheme.accentMint : AppTheme.accentPrimary
                    )
                }
                HStack(spacing: 6) {
                    Text("v\(plugin.version)")
                    if let health = healthById[plugin.pluginId] {
                        Text("· \(health.isHealthy ? "\(health.latencyMs)ms" : "异常")")
                            .foregroundStyle(health.isHealthy ? AppTheme.accentMint : AppTheme.accentRose)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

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
                                    .foregroundStyle(.secondary)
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
                                .buttonStyle(.borderless)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .lineLimit(1)
                    }
                }
            }

            Spacer()

            if let idx = resolverIndex, resolverTotal > 1 {
                HStack(spacing: 4) {
                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: max(0, idx - 1))
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption2.bold())
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .disabled(idx == 0)

                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: min(resolverTotal, idx + 2))
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .disabled(idx >= resolverTotal - 1)
                }
            }

            Button {
                Task { await runPluginHealthCheck(pluginId: plugin.pluginId) }
            } label: {
                if checkingHealthIds.contains(plugin.pluginId) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "waveform.path.ecg")
                }
            }
            .buttonStyle(.borderless)

            Button {
                showManageListSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    selectedPluginForConfig = plugin
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.borderless)

            Toggle(
                "",
                isOn: Binding(
                    get: { plugin.isEnabled },
                    set: { enabled in
                        Task {
                            try? await env.pluginManager.setEnabled(enabled, forPluginId: plugin.pluginId)
                        }
                    }
                )
            )
            .labelsHidden()
            .tint(AppTheme.accentPrimary)
        }
        .listRowBackground(AppTheme.surfaceRow)
        .swipeActions {
            Button("删除", role: .destructive) {
                try? env.pluginManager.deletePlugin(id: plugin.pluginId)
            }
        }
    }

    // MARK: - Feedback Banner & Helpers

    @ViewBuilder
    private var feedbackBanner: some View {
        if isImporting || importFeedback != nil {
            VStack(spacing: 8) {
                if isImporting {
                    HStack(spacing: 10) {
                        ProgressView().tint(AppTheme.accentPrimary)
                        Text("正在解析并导入音源插件...")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                    }
                    .padding(12)
                    .glassCard(cornerRadius: 16)
                }
                if let importFeedback {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text(importFeedback)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Button {
                            self.importFeedback = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .glassCard(cornerRadius: 18)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 6)
        }
    }

    private func toggleCollapse(_ id: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            if collapsedSectionIds.contains(id) {
                collapsedSectionIds.remove(id)
            } else {
                collapsedSectionIds.insert(id)
            }
        }
    }

    private func sectionTitle(for plugin: InstalledPluginRecord) -> String {
        if let urlStr = plugin.sourceURLString,
           let host = URL(string: urlStr)?.host,
           !host.isEmpty {
            return host
        }
        if let author = plugin.author,
           author.contains(".") && !author.contains(" ") {
            return author
        }
        return plugin.name
    }

    private func spacedPlatformTitle(for platform: PlatformCode, fallback: String) -> String {
        switch platform {
        case .tx: return "QQ 音乐"
        case .wy: return "网易云音乐"
        case .kg: return "酷狗音乐"
        case .kw: return "酷我音乐"
        case .mg: return "咪咕音乐"
        case .qs: return "汽水音乐"
        case .custom: return fallback
        }
    }

    private func qualityBadgeText(for quality: AudioQuality?, platform: PlatformCode) -> String {
        if platform == .qs && (quality == nil || quality == .q320k) {
            return "此来源最高音质"
        }
        guard let quality else { return "此来源最高音质" }
        switch quality {
        case .master: return "臻品母带 · Master"
        case .atmos, .atmosPlus: return "全景声 · Atmos"
        case .hires: return "高解析 · Hi-Res"
        case .flac24bit: return "无损 · 24bit FLAC"
        case .flac: return "无损 · FLAC"
        case .q320k: return "高品 · 320k"
        case .q128k: return "标准 · 128k"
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

    private func runURLImport() async {
        let trimmed = importURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            importFeedback = "URL 格式无效"
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            let records = try await env.pluginManager.importFromURL(url)
            importFeedback = "成功导入 \(records.count) 个插件：\(records.map(\.name).joined(separator: "、"))"
        } catch {
            importFeedback = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func presentPluginFilePicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginScripts) { urls in
            Task { await handleFileImport(.success(urls)) }
        }
    }

    private func presentPluginFolderPicker() {
        DocumentPickerPresenter.shared.present(mode: .pluginFolder) { urls in
            Task { await handleFileImport(.success(urls)) }
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) async {
        isImporting = true
        defer { isImporting = false }
        switch result {
        case .failure(let err):
            importFeedback = LogRedactor.redact(err.localizedDescription)
        case .success(let urls):
            guard !urls.isEmpty else { return }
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
                    targetFiles = Self.collectScriptFiles(in: url)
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
                        let rec = try await env.pluginManager.importPlugin(code: code, sourceURL: nil)
                        importedNames.append(rec.name)
                    } catch {
                        errors.append("\(fileURL.lastPathComponent): \(LogRedactor.redact(error.localizedDescription))")
                    }
                }
            }
            if !importedNames.isEmpty && errors.isEmpty {
                importFeedback = "已导入 \(importedNames.count) 个插件：\(importedNames.joined(separator: "、"))"
            } else if !errors.isEmpty {
                importFeedback = (importedNames.isEmpty ? "" : "成功：\(importedNames.joined(separator: "、"))\n") + errors.joined(separator: "\n")
            }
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

// MARK: - Mireo-Inspired Pastel Gradient Tile & Platform Icon Badges

private enum SourceTileVisualStyle {
    case localFiles
    case remoteCloud
    case subsonicServer
    case platform(PlatformCode)

    func gradientColors(isDark: Bool) -> [Color] {
        switch self {
        case .localFiles:
            return isDark
                ? [Color(red: 0.16, green: 0.14, blue: 0.12), Color(red: 0.28, green: 0.20, blue: 0.11)]
                : [Color(red: 0.96, green: 0.95, blue: 0.94), Color(red: 0.98, green: 0.90, blue: 0.80)]
        case .remoteCloud, .subsonicServer:
            return isDark
                ? [Color(red: 0.11, green: 0.18, blue: 0.16), Color(red: 0.13, green: 0.26, blue: 0.20)]
                : [Color(red: 0.94, green: 0.97, blue: 0.95), Color(red: 0.83, green: 0.94, blue: 0.87)]
        case .platform(let p):
            switch p {
            case .kg:
                return isDark
                    ? [Color(red: 0.12, green: 0.15, blue: 0.24), Color(red: 0.14, green: 0.23, blue: 0.36)]
                    : [Color(red: 0.95, green: 0.96, blue: 0.98), Color(red: 0.84, green: 0.90, blue: 0.98)]
            case .kw:
                return isDark
                    ? [Color(red: 0.18, green: 0.15, blue: 0.11), Color(red: 0.28, green: 0.21, blue: 0.12)]
                    : [Color(red: 0.96, green: 0.96, blue: 0.95), Color(red: 0.98, green: 0.91, blue: 0.81)]
            case .mg:
                return isDark
                    ? [Color(red: 0.22, green: 0.12, blue: 0.18), Color(red: 0.31, green: 0.14, blue: 0.23)]
                    : [Color(red: 0.96, green: 0.95, blue: 0.96), Color(red: 0.98, green: 0.85, blue: 0.91)]
            case .qs:
                return isDark
                    ? [Color(red: 0.10, green: 0.20, blue: 0.19), Color(red: 0.12, green: 0.28, blue: 0.25)]
                    : [Color(red: 0.94, green: 0.97, blue: 0.97), Color(red: 0.82, green: 0.95, blue: 0.93)]
            case .tx:
                return isDark
                    ? [Color(red: 0.18, green: 0.18, blue: 0.11), Color(red: 0.26, green: 0.24, blue: 0.12)]
                    : [Color(red: 0.96, green: 0.96, blue: 0.94), Color(red: 0.97, green: 0.92, blue: 0.80)]
            case .wy:
                return isDark
                    ? [Color(red: 0.23, green: 0.12, blue: 0.13), Color(red: 0.32, green: 0.14, blue: 0.15)]
                    : [Color(red: 0.97, green: 0.95, blue: 0.95), Color(red: 0.97, green: 0.85, blue: 0.86)]
            case .custom:
                return isDark
                    ? [Color(red: 0.15, green: 0.14, blue: 0.23), Color(red: 0.21, green: 0.18, blue: 0.32)]
                    : [Color(red: 0.95, green: 0.95, blue: 0.98), Color(red: 0.88, green: 0.87, blue: 0.98)]
            }
        }
    }
}

private struct SourceGradientTile: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let subtitle: String
    var badgeText: String? = nil
    let style: SourceTileVisualStyle
    let isEnabled: Bool

    var body: some View {
        let isDark = colorScheme == .dark
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                SourcePlatformIconBadge(style: style, size: 36)
            }

            Spacer(minLength: 18)

            HStack(spacing: 6) {
                Text(subtitle)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(isDark ? 0.26 : 0.05), in: Capsule())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: style.gradientColors(isDark: isDark),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isDark ? Color.white.opacity(0.10) : Color.white.opacity(0.85),
                    lineWidth: 1
                )
        )
        .shadow(color: AppTheme.softShadow.opacity(0.65), radius: 10, y: 4)
        .opacity(isEnabled ? 1.0 : 0.48)
    }
}

private struct SourcePlatformIconBadge: View {
    let style: SourceTileVisualStyle
    var size: CGFloat = 36

    var body: some View {
        switch style {
        case .localFiles:
            Image(systemName: "folder.fill")
                .font(.system(size: size * 0.72, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(red: 1.0, green: 0.69, blue: 0.24), Color(red: 0.95, green: 0.52, blue: 0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: size, height: size)

        case .remoteCloud, .subsonicServer:
            Image(systemName: "globe")
                .font(.system(size: size * 0.74, weight: .regular))
                .foregroundStyle(Color(red: 0.22, green: 0.74, blue: 0.40))
                .frame(width: size, height: size)

        case .platform(let p):
            switch p {
            case .kg:
                roundedSquareBadge(
                    colors: [Color(red: 0.16, green: 0.56, blue: 0.98), Color(red: 0.11, green: 0.44, blue: 0.92)]
                ) {
                    ZStack {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.8)
                            .frame(width: size * 0.64, height: size * 0.64)
                        Text("K")
                            .font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }
                }

            case .kw:
                roundedSquareBadge(
                    colors: [Color(red: 1.0, green: 0.75, blue: 0.18), Color(red: 0.96, green: 0.54, blue: 0.12)]
                ) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: size * 0.48, weight: .bold))
                        .foregroundStyle(.white)
                }

            case .mg:
                roundedSquareBadge(
                    colors: [Color(red: 0.93, green: 0.16, blue: 0.52), Color(red: 0.80, green: 0.10, blue: 0.42)]
                ) {
                    Image(systemName: "headphones")
                        .font(.system(size: size * 0.48, weight: .bold))
                        .foregroundStyle(.white)
                }

            case .qs:
                roundedSquareBadge(
                    colors: [Color(red: 0.08, green: 0.09, blue: 0.11), Color(red: 0.14, green: 0.16, blue: 0.19)]
                ) {
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.50, weight: .heavy))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 0.22, green: 0.96, blue: 0.58), Color(red: 0.14, green: 0.82, blue: 0.76)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

            case .tx:
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.99, green: 0.82, blue: 0.16), Color(red: 0.96, green: 0.69, blue: 0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: size, height: size)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.52, weight: .heavy))
                        .foregroundStyle(Color(red: 0.10, green: 0.68, blue: 0.42))
                }

            case .wy:
                roundedSquareBadge(
                    colors: [Color(red: 0.92, green: 0.21, blue: 0.19), Color(red: 0.82, green: 0.13, blue: 0.14)]
                ) {
                    ZStack {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.8)
                            .frame(width: size * 0.58, height: size * 0.58)
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.30, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }

            case .custom(let raw):
                roundedSquareBadge(
                    colors: [AppTheme.accentPrimary, AppTheme.accentLavender]
                ) {
                    Text(String(raw.prefix(1)).uppercased())
                        .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
    }

    private func roundedSquareBadge<Content: View>(
        colors: [Color],
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
            content()
        }
    }
}
