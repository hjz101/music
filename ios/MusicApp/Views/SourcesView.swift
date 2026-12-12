import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var isRefreshingSubs = false
    @State private var importFeedback: String?
    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showAddRemoteSource = false
    @State private var showEqualizer = false
    @State private var cacheUsageBytes: Int64 = 0
    @State private var cacheCapMB: Int = 1024
    @State private var healthById: [String: SourceHealthResult] = [:]
    @State private var checkingHealthIds: Set<String> = []
    @State private var exportedBackupURL: URL?
    @State private var passwordUpdateTarget: RemoteSourceRecord?
    @State private var updatedRemotePassword = ""
    @State private var selectedWebDAVSourceId: String?
    @State private var isSyncingWebDAV = false
    @State private var pendingWebDAVRestoreData: Data?
    @State private var pendingWebDAVRestorePreview: WebDAVBackupPreview?
    @State private var lastWebDAVSync: WebDAVBackupSyncRecord?
    @State private var activeAppIconName: String? = UIApplication.shared.alternateIconName
    @State private var isUpdatingAppIcon = false

    private struct AlternateIconChoice: Identifiable {
        let id: String
        let iconName: String?
        let title: String
        let colors: [Color]
    }

    private static let alternateIcons: [AlternateIconChoice] = [
        AlternateIconChoice(id: "default", iconName: nil, title: "晴空玻璃", colors: [Color(red: 0.72, green: 0.88, blue: 1.0), Color(red: 0.90, green: 0.76, blue: 0.98)]),
        AlternateIconChoice(id: "midnight", iconName: "AppIconMidnight", title: "午夜极光", colors: [Color(red: 0.06, green: 0.12, blue: 0.28), Color(red: 0.14, green: 0.44, blue: 0.68)]),
        AlternateIconChoice(id: "rose", iconName: "AppIconRose", title: "樱雾流光", colors: [Color(red: 0.44, green: 0.12, blue: 0.28), Color(red: 0.92, green: 0.52, blue: 0.48)]),
        AlternateIconChoice(id: "emerald", iconName: "AppIconEmerald", title: "翡翠黑胶", colors: [Color(red: 0.04, green: 0.24, blue: 0.20), Color(red: 0.20, green: 0.76, blue: 0.58)]),
        AlternateIconChoice(id: "obsidian", iconName: "AppIconObsidian", title: "黑曜流金", colors: [Color(red: 0.09, green: 0.09, blue: 0.11), Color(red: 0.86, green: 0.64, blue: 0.26)])
    ]

    private var catalogPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .musicFree }
    }

    private var resolverPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind != .musicFree }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        playbackAndCacheSection

                        if !env.pluginManager.subscriptions.isEmpty {
                            subscriptionsSection
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            GlassSectionHeader(
                                title: "目录 / 搜索插件",
                                subtitle: "MusicFree 协议，提供搜歌、歌单与歌词",
                                actionTitle: "导入",
                                action: { presentPluginFilePicker() }
                            )
                            if catalogPlugins.isEmpty {
                                emptyGlassHint("暂未导入目录插件，点击右上角 + 通过 URL 订阅或本地 .js 文件导入")
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(catalogPlugins, id: \.pluginId) { plugin in
                                        pluginCard(plugin, resolverIndex: nil, resolverTotal: 0)
                                    }
                                }
                            }
                        }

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

                        VStack(alignment: .leading, spacing: 10) {
                            GlassSectionHeader(
                                title: "远端曲库",
                                subtitle: "WebDAV（NAS/网盘）与 OpenSubsonic（Navidrome/Jellyfin）",
                                actionTitle: "添加",
                                action: { showAddRemoteSource = true }
                            )
                            if env.remoteLibraryManager.sources.isEmpty {
                                Button {
                                    showAddRemoteSource = true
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

                        backupAndRestoreSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isImporting || importFeedback != nil {
                        VStack(spacing: 8) {
                            if isImporting {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .tint(AppTheme.accentPrimary)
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
            }
            .navigationTitle("源管理")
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
                        Button {
                            showAddRemoteSource = true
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
            .onAppear {
                activeAppIconName = UIApplication.shared.alternateIconName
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
            .sheet(isPresented: $showEqualizer) {
                EqualizerSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .onAppear {
                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                cacheCapMB = max(500, Int(env.streamCacheManager.maxBytes / (1024 * 1024)))
                lastWebDAVSync = WebDAVBackupSyncService.loadLastSyncRecord()
                if selectedWebDAVSourceId == nil {
                    if let savedId = lastWebDAVSync?.sourceId,
                       env.remoteLibraryManager.webDAVSources.contains(where: { $0.sourceId == savedId }) {
                        selectedWebDAVSourceId = savedId
                    } else {
                        selectedWebDAVSourceId = env.remoteLibraryManager.webDAVSources.first?.sourceId
                    }
                }
            }
            .alert(
                "从 WebDAV 恢复备份",
                isPresented: Binding(
                    get: { pendingWebDAVRestorePreview != nil },
                    set: {
                        if !$0 {
                            pendingWebDAVRestorePreview = nil
                            pendingWebDAVRestoreData = nil
                        }
                    }
                )
            ) {
                Button("取消", role: .cancel) {
                    pendingWebDAVRestorePreview = nil
                    pendingWebDAVRestoreData = nil
                }
                Button("确认合并恢复") {
                    confirmWebDAVRestore()
                }
            } message: {
                if let preview = pendingWebDAVRestorePreview {
                    Text(webDAVPreviewMessage(preview))
                }
            }
        }
    }

    private var playbackAndCacheSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(AudioQuality.allCases, id: \.self) { quality in
                        Button {
                            env.playerService.preferredQuality = quality
                        } label: {
                            if quality == env.playerService.preferredQuality {
                                Label(quality.displayName, systemImage: "checkmark")
                            } else {
                                Text(quality.displayName)
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "hifispeaker.fill")
                                .foregroundStyle(AppTheme.lavenderGradient)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        Text("默认音质")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(env.playerService.preferredQuality.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 20)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "internaldrive.fill")
                            .foregroundStyle(AppTheme.skyGradient)
                        Spacer()
                        Menu {
                            Button("上限 500 MB") { updateCacheCap(500) }
                            Button("上限 1 GB") { updateCacheCap(1024) }
                            Button("上限 2 GB") { updateCacheCap(2048) }
                            Divider()
                            Button("清空播放缓存", role: .destructive) {
                                try? env.streamCacheManager.clearAll()
                                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    Text("离线 \(env.downloadManager.downloadedRecords.count) 首 · 缓存")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(formatByteSize(cacheUsageBytes))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 20)
            }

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
            .padding(14)
            .glassCard(cornerRadius: 20)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("界面主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("雾白玻璃 / 暗夜极光 / 跟随系统")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Picker(
                    "主题",
                    selection: Binding(
                        get: { env.appearanceMode },
                        set: { env.appearanceMode = $0 }
                    )
                ) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 196)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            Toggle(
                isOn: Binding(
                    get: { env.dynamicArtworkThemeEnabled },
                    set: { env.dynamicArtworkThemeEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("动态封面取色主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("实时提取当前封面主辅色调驱动播放页光晕与频谱渐变")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("桌面图标（Liquid Glass）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("切换主屏幕应用图标风格")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Self.alternateIcons) { choice in
                            let selected = activeAppIconName == choice.iconName
                            Button {
                                applyAlternateIcon(choice.iconName)
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: choice.colors,
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 52, height: 52)
                                            .overlay(
                                                Circle()
                                                    .fill(.white.opacity(0.18))
                                                    .frame(width: 34, height: 34)
                                            )
                                            .overlay(
                                                Image(systemName: "music.note")
                                                    .font(.system(size: 20, weight: .bold))
                                                    .foregroundStyle(.white)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(
                                                        selected ? AppTheme.accentPrimary : Color.white.opacity(0.35),
                                                        lineWidth: selected ? 2.5 : 1
                                                    )
                                            )
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.white, AppTheme.accentPrimary)
                                                .offset(x: 20, y: -20)
                                        }
                                    }
                                    Text(choice.title)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            Button {
                showEqualizer = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.vertical.3")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.primaryGradient)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("均衡器（5 段 EQ）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(env.equalizerSettings.isEffectivelyActive ? "已启用 · \(env.equalizerSettings.preset.displayName)" : "直通（已关闭）")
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

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("切歌淡入淡出")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(env.crossfadeDuration > 0 ? "曲尾与新歌平滑过渡 \(String(format: "%.1f", env.crossfadeDuration)) 秒" : "已关闭")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Picker(
                    "淡入淡出",
                    selection: Binding(
                        get: { env.crossfadeDuration },
                        set: { env.crossfadeDuration = $0 }
                    )
                ) {
                    Text("关").tag(0.0 as TimeInterval)
                    Text("1.5s").tag(1.5 as TimeInterval)
                    Text("3s").tag(3.0 as TimeInterval)
                    Text("5s").tag(5.0 as TimeInterval)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 196)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            Toggle(
                isOn: Binding(
                    get: { env.nextTrackPreloadEnabled },
                    set: { env.nextTrackPreloadEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("下一首智能预加载")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("曲尾 20 秒提前解析并预缓冲下一首，切歌几乎零停顿")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            Toggle(
                isOn: Binding(
                    get: { env.spectrumVisualizerEnabled },
                    set: { env.spectrumVisualizerEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时音频频谱可视化")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("基于 Accelerate FFT 实时驱动播放页与驾驶模式频谱条（退后台自动休眠）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            Toggle(
                isOn: Binding(
                    get: { env.shakeToSkipEnabled },
                    set: { env.shakeToSkipEnabled = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("摇一摇切歌")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("正在播放时晃动设备自动切换下一首（1.5 秒防抖）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            Toggle(
                isOn: Binding(
                    get: { env.keepScreenAwakeOnNowPlaying },
                    set: { env.keepScreenAwakeOnNowPlaying = $0 }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("播放页 / 歌词页防息屏常亮")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("展开播放页或看歌词时保持屏幕常亮（退出或切后台自动恢复）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            VStack(spacing: 12) {
                Toggle(
                    isOn: Binding(
                        get: { env.audioRoutePolicy.pauseOnHeadphonesDisconnect },
                        set: { enabled in
                            var next = env.audioRoutePolicy
                            next.pauseOnHeadphonesDisconnect = enabled
                            env.audioRoutePolicy = next
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("耳机/蓝牙断开时自动暂停")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("拔出有线耳机或断开蓝牙音频时避免外放")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentPrimary)

                Divider().opacity(0.35)

                Toggle(
                    isOn: Binding(
                        get: { env.audioRoutePolicy.resumeOnHeadphonesConnect },
                        set: { enabled in
                            var next = env.audioRoutePolicy
                            next.resumeOnHeadphonesConnect = enabled
                            env.audioRoutePolicy = next
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("连接耳机/蓝牙时自动续播")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("仅在已有暂停曲目且接入蓝牙/有线耳机或车载音频时自动恢复播放")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentPrimary)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("蜂窝网络音质上限")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            GlassBadge(
                                text: !env.networkMonitor.isConnected ? "离线" : (env.networkMonitor.isCellular ? "蜂窝" : "Wi-Fi"),
                                tint: env.networkMonitor.isCellular ? .orange : AppTheme.accentMint
                            )
                        }
                        Text("使用移动数据时自动限档，离线与本地文件不受影响")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    Menu {
                        Button {
                            var next = env.dataSaverSettings
                            next.cellularQualityCap = nil
                            env.dataSaverSettings = next
                        } label: {
                            if env.dataSaverSettings.cellularQualityCap == nil {
                                Label("不限制", systemImage: "checkmark")
                            } else {
                                Text("不限制")
                            }
                        }
                        ForEach([AudioQuality.flac, .q320k, .q128k], id: \.self) { cap in
                            Button {
                                var next = env.dataSaverSettings
                                next.cellularQualityCap = cap
                                env.dataSaverSettings = next
                            } label: {
                                if env.dataSaverSettings.cellularQualityCap == cap {
                                    Label(cap.displayName, systemImage: "checkmark")
                                } else {
                                    Text(cap.displayName)
                                }
                            }
                        }
                    } label: {
                        Text(env.dataSaverSettings.cellularQualityCap?.displayName ?? "不限制")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                }

                Divider().overlay(AppTheme.surfaceSubtle)

                Toggle(
                    isOn: Binding(
                        get: { env.dataSaverSettings.wifiOnlyDownloads },
                        set: { newVal in
                            var next = env.dataSaverSettings
                            next.wifiOnlyDownloads = newVal
                            env.dataSaverSettings = next
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("仅在 Wi-Fi 下离线下载")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("切换蜂窝网络时自动暂停下载，连接 Wi-Fi 后自动恢复")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentPrimary)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)

            VStack(spacing: 12) {
                Toggle(
                    isOn: Binding(
                        get: { env.spotlightIndexer.isEnabled },
                        set: { enabled in
                            env.spotlightIndexer.isEnabled = enabled
                            if enabled {
                                Task { await env.reindexSpotlightNow() }
                            }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Spotlight 桌面全局搜索")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("在主屏幕下拉直接搜收藏、本地歌曲与歌单并直达播放")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .tint(AppTheme.accentPrimary)

                if env.spotlightIndexer.isEnabled {
                    Divider().overlay(AppTheme.surfaceSubtle)
                    HStack {
                        Text(
                            !env.spotlightIndexer.isIndexingAvailable
                                ? "当前设备不支持 Spotlight 索引"
                                : (env.spotlightIndexer.lastErrorMessage != nil
                                    ? "索引异常：\(env.spotlightIndexer.lastErrorMessage ?? "")"
                                    : (env.spotlightIndexer.lastIndexedAt == nil
                                        ? "等待首次建立索引"
                                        : "已索引 \(env.spotlightIndexer.lastIndexedCount) 项"))
                        )
                        .font(.caption)
                        .foregroundStyle(env.spotlightIndexer.lastErrorMessage == nil ? AppTheme.textSecondary : Color.orange)
                        Spacer()
                        Button {
                            Task {
                                let ok = await env.reindexSpotlightNow()
                                if ok {
                                    importFeedback = "Spotlight 索引已更新（共 \(env.spotlightIndexer.lastIndexedCount) 项）。"
                                } else {
                                    importFeedback = "Spotlight 索引更新失败：\(env.spotlightIndexer.lastErrorMessage ?? "设备不支持索引")"
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if env.spotlightIndexer.isIndexing {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text("重建索引")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                        .disabled(env.spotlightIndexer.isIndexing)
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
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
                        tint: plugin.protocolKind == .musicFree ? AppTheme.accentSecondary : AppTheme.accentPrimary
                    )
                }
                HStack(spacing: 6) {
                    Text("v\(plugin.version)")
                    let platforms = plugin.decodedSupportedPlatforms()
                    if !platforms.isEmpty {
                        Text("· " + platforms.map { $0.uppercased() }.joined(separator: "/"))
                    }
                    if let health = healthById[plugin.pluginId] {
                        Text("· \(health.isHealthy ? "\(health.latencyMs)ms" : "异常")")
                            .foregroundStyle(health.isHealthy ? AppTheme.accentMint : AppTheme.accentRose)
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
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

    private var backupAndRestoreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassSectionHeader(
                title: "数据备份与恢复",
                subtitle: "仅包含收藏、歌单、订阅链接及远端配置，绝不导出密码或 API Key"
            )
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        prepareBackupExport()
                    } label: {
                        Label("生成备份", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        DocumentPickerPresenter.shared.present(mode: .backupJSON) { urls in
                            if let url = urls.first {
                                handleBackupImport(url: url)
                            }
                        }
                    } label: {
                        Label("导入 JSON", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                }

                if let exportedBackupURL {
                    ShareLink(item: exportedBackupURL) {
                        Label("分享 / 保存备份文件（\(exportedBackupURL.lastPathComponent)）", systemImage: "doc.badge.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(AppTheme.surfaceSubtle)

                webDAVCloudSyncRow
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    private var activeWebDAVSource: RemoteSourceRecord? {
        let sources = env.remoteLibraryManager.webDAVSources
        if let id = selectedWebDAVSourceId, let matched = sources.first(where: { $0.sourceId == id }) {
            return matched
        }
        return sources.first
    }

    @ViewBuilder
    private var webDAVCloudSyncRow: some View {
        let sources = env.remoteLibraryManager.webDAVSources
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.skyGradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("WebDAV 云端配置同步")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    if let last = lastWebDAVSync {
                        Text("上次\(last.direction)：\(last.syncedAt.formatted(date: .abbreviated, time: .shortened)) · \(last.sourceName)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text("将零密钥 JSON 备份直存到你的 NAS / WebDAV 网盘")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                Spacer()
                if sources.count > 1, let active = activeWebDAVSource {
                    Menu {
                        ForEach(sources, id: \.sourceId) { src in
                            Button {
                                selectedWebDAVSourceId = src.sourceId
                            } label: {
                                if src.sourceId == active.sourceId {
                                    Label(src.name, systemImage: "checkmark")
                                } else {
                                    Text(src.name)
                                }
                            }
                        }
                    } label: {
                        Text(active.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                } else if let active = activeWebDAVSource {
                    GlassBadge(text: active.name, tint: AppTheme.accentPrimary)
                }
            }

            if let active = activeWebDAVSource {
                HStack(spacing: 12) {
                    Button {
                        Task { await runWebDAVBackupUpload(source: active) }
                    } label: {
                        HStack(spacing: 6) {
                            if isSyncingWebDAV {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.up.to.line")
                            }
                            Text("上传云端")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingWebDAV)

                    Button {
                        Task { await runWebDAVBackupFetch(source: active) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line")
                            Text("从云端恢复")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingWebDAV)
                }
            } else {
                Text("在上方「远端曲库」添加任意 WebDAV 源后即可启用云端同步。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
            }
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

    private func prepareBackupExport() {
        do {
            let data = try LibraryBackupService.exportJSON(
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let filename = "music-backup-\(formatter.string(from: Date())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            exportedBackupURL = url
            importFeedback = "备份已生成（不含密码与密钥），请点击下方按钮保存或分享。"
        } catch {
            importFeedback = "导出备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func handleBackupImport(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
        }
        do {
            let data = try Data(contentsOf: url)
            let summary = try LibraryBackupService.importJSON(
                data,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            var parts: [String] = []
            parts.append("收藏 +\(summary.favoritesAdded)")
            parts.append("歌单 +\(summary.playlistsAdded)")
            parts.append("订阅 +\(summary.subscriptionsAdded)")
            parts.append("远端源 +\(summary.remoteSourcesAdded)")
            if let cm = summary.curationMerge, (cm.taggedTracksAdded + cm.ratingsAdded + cm.skippedEntriesAdded) > 0 {
                if cm.taggedTracksAdded > 0 { parts.append("标签 +\(cm.taggedTracksAdded)") }
                if cm.ratingsAdded > 0 { parts.append("评分 +\(cm.ratingsAdded)") }
                if cm.skippedEntriesAdded > 0 { parts.append("黑名单 +\(cm.skippedEntriesAdded)") }
            }
            var msg = "备份导入完成：" + parts.joined(separator: "、")
            if summary.remoteSourcesAdded > 0 {
                msg += "。请在远端源卡片长按补充 Keychain 密码。"
            }
            if summary.subscriptionsAdded > 0 {
                msg += " 可点击上方「全部更新」同步订阅插件。"
            }
            if !summary.pluginSourceURLs.isEmpty {
                msg += " 备份另含 \(summary.pluginSourceURLs.count) 个独立插件链接，可通过右上角「从 URL 导入」恢复。"
            }
            importFeedback = msg
        } catch {
            importFeedback = "导入备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func runWebDAVBackupUpload(source: RemoteSourceRecord) async {
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: source.sourceId) else {
            importFeedback = "所选 WebDAV 源不可用，请检查远端配置。"
            return
        }
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            let result = try await WebDAVBackupSyncService.uploadBackup(
                to: provider,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let record = WebDAVBackupSyncRecord(
                sourceId: result.sourceId,
                sourceName: result.sourceName,
                remotePath: result.remotePath,
                syncedAt: result.uploadedAt,
                direction: "上传"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastWebDAVSync = record
            importFeedback = "已上传零密钥备份到「\(result.sourceName)」（\(result.remotePath)，\(formatByteSize(Int64(result.byteCount)))）。"
        } catch {
            importFeedback = "上传云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func runWebDAVBackupFetch(source: RemoteSourceRecord) async {
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: source.sourceId) else {
            importFeedback = "所选 WebDAV 源不可用，请检查远端配置。"
            return
        }
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            let fetched = try await WebDAVBackupSyncService.fetchRemoteBackup(from: provider)
            pendingWebDAVRestoreData = fetched.data
            pendingWebDAVRestorePreview = fetched.preview
        } catch {
            importFeedback = "拉取云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func confirmWebDAVRestore() {
        guard let data = pendingWebDAVRestoreData, let preview = pendingWebDAVRestorePreview else { return }
        pendingWebDAVRestoreData = nil
        pendingWebDAVRestorePreview = nil
        do {
            let summary = try WebDAVBackupSyncService.applyRemoteBackup(
                data: data,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let record = WebDAVBackupSyncRecord(
                sourceId: preview.sourceId,
                sourceName: preview.sourceName,
                remotePath: preview.remotePath,
                syncedAt: Date(),
                direction: "恢复"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastWebDAVSync = record

            var msg = "已从「\(preview.sourceName)」合并恢复：收藏 +\(summary.favoritesAdded)、歌单 +\(summary.playlistsAdded)、订阅 +\(summary.subscriptionsAdded)、远端源 +\(summary.remoteSourcesAdded)。"
            if summary.remoteSourcesAdded > 0 {
                msg += " 新增远端源请在上方长按补充 Keychain 密码。"
            }
            importFeedback = msg
        } catch {
            importFeedback = "恢复云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func webDAVPreviewMessage(_ preview: WebDAVBackupPreview) -> String {
        let timeStr = preview.exportedAt.formatted(date: .abbreviated, time: .shortened)
        return "来源：\(preview.sourceName)\n备份时间：\(timeStr)\n内容：收藏 \(preview.favoritesCount) 首、歌单 \(preview.playlistsCount) 个、订阅 \(preview.subscriptionsCount) 条、远端源 \(preview.remoteSourcesCount) 个。\n合并恢复不会覆盖已有收藏，密码需另行补充。"
    }

    private func emptyGlassHint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 18, fillOpacity: 0.72)
    }

    private func updateCacheCap(_ newMB: Int) {
        cacheCapMB = newMB
        let bytes = Int64(newMB) * 1024 * 1024
        UserDefaults.standard.set(Int(bytes), forKey: AppEnvironment.streamCacheCapKey)
        env.streamCacheManager.maxBytes = bytes
        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
    }

    private func formatByteSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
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
            guard !urls.isEmpty else {
                importFeedback = "未选择任何文件"
                return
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

    private func applyAlternateIcon(_ iconName: String?) {
        guard !isUpdatingAppIcon else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            importFeedback = "当前系统不支持切换替代桌面图标"
            return
        }
        guard UIApplication.shared.alternateIconName != iconName else {
            activeAppIconName = iconName
            return
        }
        isUpdatingAppIcon = true
        UIApplication.shared.setAlternateIconName(iconName) { error in
            Task { @MainActor in
                isUpdatingAppIcon = false
                if let error {
                    importFeedback = "切换桌面图标失败：\(LogRedactor.redact(error.localizedDescription))"
                } else {
                    activeAppIconName = iconName
                }
            }
        }
    }
}
