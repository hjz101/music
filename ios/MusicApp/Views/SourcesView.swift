import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var showsDismissButton: Bool = false

    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var isRefreshingSubs = false
    @State private var importFeedback: String?
    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showAddRemoteSource = false
    @State private var showEqualizer = false
    @State private var showAppearanceSheet = false
    @State private var showSleepTimerSheet = false
    @State private var showFontAndLyricSheet = false
    @State private var showPlatformAccountsSheet = false
    @State private var showScrobbleSheet = false
    @State private var showPodcastRadioSheet = false
    @State private var showPluginSubscriptionHub = false
    @State private var showSmartPromptSheet = false
    @State private var showSyncRoomSheet = false
    @State private var showLayoutCustomizationSheet = false
    @State private var showCustomThemeSheet = false
    @State private var showDeviceAudioProfileSheet = false
    @State private var showEncryptedBackupSyncSheet = false
    @State private var showBedsideClockCover = false
    @State private var showAmbientMixerSheet = false
    @State private var showNFCVinylSheet = false
    @State private var showMusicAlarmSheet = false
    @State private var showPlayerGestureSettingsSheet = false
    @State private var showLANWebRemoteSheet = false
    @State private var showParametricEQSheet = false
    @State private var showBatchLoudnessSheet = false
    @State private var showSmartDJCrossfadeSheet = false
    @State private var showCreativeVisualHubSheet = false
    @State private var showQuickCommandPalette = false
    @State private var showPlaylistFoldersSheet = false
    @State private var showRemoteTranscodeSheet = false
    @State private var showNetworkProxySheet = false
    @State private var showAutoQueueRadioSheet = false
    @State private var showURLAutomationSheet = false
    @State private var showLANHandoffSheet = false
    @State private var showSpeechToLyricsSheet = false
    @State private var showLyricPhoneticsSheet = false
    @State private var showPitchAndABSheet = false
    @State private var showSmartRulePlaylistsSheet = false
    @State private var showDeduplicateSheet = false
    @State private var showOfflineBundleExportSheet = false
    @State private var isPlaybackDrawerExpanded = false
    @AppStorage("com.hjz101.music.playerVisualStyle") private var playerVisualStyleRaw: String = PlayerVisualStyle.frostedCover.rawValue
    @AppStorage("com.hjz101.music.visualizerStyle") private var visualizerStyleRaw: String = AudioVisualizerStyle.spectrum.rawValue
    @State private var isSystemDrawerExpanded = false
    @State private var isBatchHealthChecking = false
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
    @State private var healthRefreshTick: Int = 0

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
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .musicFree || $0.protocolKind == .cr3 }
    }

    private var resolverPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
    }

    private var enabledPluginsCount: Int {
        env.pluginManager.installedPlugins.filter(\.isEnabled).count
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

    private var cacheUsageRatio: Double {
        let capBytes = max(1.0, Double(cacheCapMB) * 1024.0 * 1024.0)
        return min(1.0, max(0.0, Double(cacheUsageBytes) / capBytes))
    }

    private var activeEQCurveGains: [Double] {
        if env.equalizerSettings.use10BandMode {
            return env.equalizerSettings.tenBandGainsDB
        }
        return env.equalizerSettings.bandGainsDB
    }

    private var currentIconChoice: AlternateIconChoice {
        Self.alternateIcons.first(where: { $0.iconName == activeAppIconName }) ?? Self.alternateIcons[0]
    }

    private var playbackSummaryText: String {
        var tags: [String] = []
        if env.allowMixWithOtherApps { tags.append("多应用混音") }
        if env.cacheWhilePlayingEnabled { tags.append("边听边存") }
        if env.crossfadeDuration > 0 {
            tags.append("淡入 \(String(format: "%.1fs", env.crossfadeDuration))")
        } else if env.gaplessPlaybackEnabled {
            tags.append("无缝")
        }
        if env.nextTrackPreloadEnabled { tags.append("预加载") }
        if env.spectrumVisualizerEnabled { tags.append("频谱") }
        return tags.isEmpty ? "默认播放行为" : tags.prefix(3).joined(separator: " · ")
    }

    private var activePlayerSkin: PlayerVisualStyle {
        PlayerVisualStyle(rawValue: playerVisualStyleRaw) ?? .frostedCover
    }

    private var activeVisualizerStyle: AudioVisualizerStyle {
        AudioVisualizerStyle(rawValue: visualizerStyleRaw) ?? .spectrum
    }

    private var systemSummaryText: String {
        let netCap = env.dataSaverSettings.cellularQualityCap?.displayName ?? "蜂窝不限"
        let wifiTag = env.dataSaverSettings.wifiOnlyDownloads ? "仅 Wi-Fi 下载" : "全网络下载"
        let spotTag = env.spotlightIndexer.isEnabled ? "Spotlight 开" : "Spotlight 关"
        return "\(netCap) · \(wifiTag) · \(spotTag)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SettingsBackdropView()

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        quickCommandAndOfflineBar

                        bentoDashboardGrid

                        accountAndAppearanceCard

                        ecosystemExtensionsCard

                        immersiveHardwareToolsCard

                        smartControlsAndBackupCard

                        playbackQuickTogglesCard

                        sourcesSummaryStrip

                        CollapsibleBentoDrawer(
                            title: "播放与设备交互",
                            subtitle: playbackSummaryText,
                            systemImage: "waveform.and.person.filled",
                            tint: AppTheme.accentLavender,
                            isExpanded: $isPlaybackDrawerExpanded
                        ) {
                            playbackInteractionDrawerContent
                        }

                        CollapsibleBentoDrawer(
                            title: "网络、备份与系统",
                            subtitle: systemSummaryText,
                            systemImage: "externaldrive.badge.icloud",
                            tint: AppTheme.accentMint,
                            isExpanded: $isSystemDrawerExpanded
                        ) {
                            networkBackupSystemDrawerContent
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 156)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    importFeedbackBanner
                }
            }
            .navigationTitle("控制与设置")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if showsDismissButton {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showQuickCommandPalette = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.body.weight(.semibold))
                        }
                        .accessibilityLabel("快捷指令与设置搜索")

                        importSourceToolbarMenu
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
            .sheet(isPresented: $showAppearanceSheet) {
                appearanceAndIconSheet
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSleepTimerSheet) {
                SleepEnhancementSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showFontAndLyricSheet) {
                FontAndLyricStyleSheet(initialSection: .globalFont)
                    .environment(env)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPlatformAccountsSheet) {
                PlatformAccountsView(showsDismissButton: true)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showScrobbleSheet) {
                ScrobbleSettingsSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPodcastRadioSheet) {
                PodcastRadioView()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPluginSubscriptionHub) {
                PluginSubscriptionHubSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSmartPromptSheet) {
                SmartPromptPlaylistSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSyncRoomSheet) {
                SyncRoomSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showLayoutCustomizationSheet) {
                UILayoutCustomizationSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showCustomThemeSheet) {
                CustomThemeEditorSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showDeviceAudioProfileSheet) {
                DeviceAudioProfileSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showEncryptedBackupSyncSheet) {
                EncryptedBackupSyncSheet(smartRuleStore: env.smartRuleStore)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .fullScreenCover(isPresented: $showBedsideClockCover) {
                BedsideVinylClockView()
                    .environment(env)
                    .preferredColorScheme(.dark)
                    .tint(AppTheme.accentInk)
            }
            .sheet(isPresented: $showAmbientMixerSheet) {
                AmbientMixerSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showNFCVinylSheet) {
                NFCVinylSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showMusicAlarmSheet) {
                MusicAlarmSheet(store: env.musicAlarmStore)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPlayerGestureSettingsSheet) {
                PlayerGestureSettingsSheet(store: env.playerGestureConfigStore)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showLANWebRemoteSheet) {
                LANWebRemoteSheet(server: env.lanWebRemoteServer)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showParametricEQSheet) {
                ParametricEQEditorSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showBatchLoudnessSheet) {
                BatchLoudnessScannerSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSmartDJCrossfadeSheet) {
                SmartDJCrossfadeSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showCreativeVisualHubSheet) {
                CreativeVisualHubView()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showQuickCommandPalette) {
                QuickCommandPaletteSheet(store: .shared) { commandID in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        handleQuickCommand(commandID)
                    }
                }
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPlaylistFoldersSheet) {
                PlaylistFoldersSheet(folderStore: .shared)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showRemoteTranscodeSheet) {
                RemoteTranscodeAndSyncSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showNetworkProxySheet) {
                NetworkProxyRoutingSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showAutoQueueRadioSheet) {
                AutoQueueRadioSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showURLAutomationSheet) {
                URLSchemeAutomationSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showLANHandoffSheet) {
                LANDeviceHandoffSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSpeechToLyricsSheet) {
                SpeechToLyricsSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showLyricPhoneticsSheet) {
                LyricPhoneticSettingsSheet(store: .shared)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showPitchAndABSheet) {
                PitchAndABControlSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showSmartRulePlaylistsSheet) {
                SmartRulePlaylistsSheet(store: env.smartRuleStore)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showDeduplicateSheet) {
                LibraryDeduplicateSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showOfflineBundleExportSheet) {
                OfflineBundleExportSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .onAppear {
                activeAppIconName = UIApplication.shared.alternateIconName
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

    // MARK: - Shared Toolbar & Feedback Banner

    @ViewBuilder
    private var importFeedbackBanner: some View {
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

    // MARK: - 2×2 Bento Dashboard Grid

    private var bentoDashboardGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return LazyVGrid(columns: columns, spacing: 12) {
            qualityBentoTile
            equalizerBentoTile
            cacheBentoTile
            appearanceBentoTile
        }
    }

    private var qualityBentoTile: some View {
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
            Divider()
            Button {
                let next = !env.playerService.preferExternalResolvers
                env.playerService.preferExternalResolvers = next
                env.downloadManager.preferExternalResolvers = next
            } label: {
                Label(
                    env.playerService.preferExternalResolvers ? "关闭 LX / QT 优先解析" : "开启 LX / QT 优先解析",
                    systemImage: env.playerService.preferExternalResolvers ? "bolt.slash" : "bolt.fill"
                )
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.accentLavender.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "hifispeaker.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.lavenderGradient)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .padding(6)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                }

                Spacer(minLength: 10)

                // Mini quality wave bars
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<7, id: \.self) { idx in
                        let heights: [CGFloat] = [8, 15, 22, 13, 25, 17, 11]
                        Capsule()
                            .fill(AppTheme.lavenderGradient)
                            .frame(width: 4, height: heights[idx])
                            .opacity(idx < 5 ? 0.92 : 0.45)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Circle()
                            .fill(env.playerService.preferExternalResolvers ? AppTheme.accentMint : AppTheme.textTertiary)
                            .frame(width: 6, height: 6)
                        Text(env.playerService.preferExternalResolvers ? "解析优先" : "目录直出")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.bottom, 10)

                Text("默认音质")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                Text(env.playerService.preferredQuality.displayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: AppTheme.accentLavender)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var equalizerBentoTile: some View {
        let isActive = env.equalizerSettings.isEffectivelyActive
        let eqModeLabel = env.equalizerSettings.use10BandMode ? "10 段 EQ" : "5 段 EQ"
        let statusText: String = {
            if !isActive { return "直通（已关闭）" }
            if env.equalizerSettings.headphoneProfile != .none {
                return "\(env.equalizerSettings.preset.displayName) · AutoEQ"
            }
            return env.equalizerSettings.preset.displayName
        }()

        return Button {
            showEqualizer = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.accentPrimary.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "slider.vertical.3")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.primaryGradient)
                    }
                    Spacer()
                    GlassBadge(
                        text: isActive ? "已启用" : "直通",
                        tint: isActive ? AppTheme.accentPrimary : AppTheme.textTertiary
                    )
                }

                Spacer(minLength: 8)

                BentoEQCurvePreview(
                    gainsDB: activeEQCurveGains,
                    isActive: isActive
                )
                .frame(height: 30)
                .padding(.bottom, 8)

                Text("\(eqModeLabel) · AutoEQ")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Text(statusText)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: AppTheme.accentPrimary)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var cacheBentoTile: some View {
        let capLabel = cacheCapMB >= 1024
            ? "\(cacheCapMB / 1024) GB"
            : "\(cacheCapMB) MB"

        return Menu {
            Button {
                env.cacheWhilePlayingEnabled.toggle()
            } label: {
                Label(
                    env.cacheWhilePlayingEnabled ? "关闭边听边存" : "开启边听边存",
                    systemImage: env.cacheWhilePlayingEnabled ? "internaldrive.fill" : "internaldrive"
                )
            }
            Divider()
            Section("流媒体缓存上限") {
                Button {
                    updateCacheCap(500)
                } label: {
                    if cacheCapMB == 500 {
                        Label("上限 500 MB", systemImage: "checkmark")
                    } else {
                        Text("上限 500 MB")
                    }
                }
                Button {
                    updateCacheCap(1024)
                } label: {
                    if cacheCapMB == 1024 {
                        Label("上限 1 GB", systemImage: "checkmark")
                    } else {
                        Text("上限 1 GB")
                    }
                }
                Button {
                    updateCacheCap(2048)
                } label: {
                    if cacheCapMB == 2048 {
                        Label("上限 2 GB", systemImage: "checkmark")
                    } else {
                        Text("上限 2 GB")
                    }
                }
            }
            Divider()
            offlineDownloadCapMenuSection
            Divider()
            Button("清空播放缓存", role: .destructive) {
                try? env.streamCacheManager.clearAll()
                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                importFeedback = "已清空播放缓存"
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.accentSecondary.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "internaldrive.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.skyGradient)
                    }
                    Spacer()
                    ZStack {
                        Circle()
                            .stroke(AppTheme.surfaceSubtle, lineWidth: 3.5)
                        Circle()
                            .trim(from: 0, to: max(0.06, cacheUsageRatio))
                            .stroke(
                                AppTheme.skyGradient,
                                style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((cacheUsageRatio * 100).rounded()))%")
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .frame(width: 34, height: 34)
                }

                Spacer(minLength: 10)

                Text("边听边存\(env.cacheWhilePlayingEnabled ? "开" : "关") · 上限 \(capLabel)")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
                    .padding(.bottom, 6)

                Text("缓存与离线（\(env.downloadManager.downloadedRecords.count) 首）")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                Text(formatByteSize(cacheUsageBytes))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: AppTheme.accentSecondary)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var appearanceBentoTile: some View {
        Button {
            showAppearanceSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.accentRose.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "paintpalette.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.roseGradient)
                    }
                    Spacer()
                    // Fanned Liquid Glass app icon preview
                    ZStack {
                        ForEach(Array(Self.alternateIcons.prefix(3).enumerated()), id: \.element.id) { idx, choice in
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: choice.colors,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 24, height: 24)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(.white.opacity(0.55), lineWidth: 0.7)
                                )
                                .rotationEffect(.degrees(Double(idx - 1) * 10))
                                .offset(x: CGFloat(idx - 1) * 8)
                        }
                    }
                    .frame(width: 44, height: 28)
                }

                Spacer(minLength: 10)

                HStack(spacing: 5) {
                    Circle()
                        .fill(env.dynamicArtworkThemeEnabled ? AppTheme.accentRose : AppTheme.textTertiary)
                        .frame(width: 6, height: 6)
                    Text(env.dynamicArtworkThemeEnabled ? "动态封面取色开" : "动态取色已关")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.bottom, 6)

                Text("皮肤与外观")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                Text("\(env.skinTheme.displayName) · \(env.appearanceMode.displayName)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: env.skinTheme.primaryColor)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - Split Core Settings Cards (Compact Cards inside LazyVStack for 120fps Scrolling)

    private var accountAndAppearanceCard: some View {
        let isAutoAppearance = env.appearanceMode == .system

        return VStack(spacing: 14) {
            // 0. 平台账号与官方播放
            Button {
                showPlatformAccountsSheet = true
            } label: {
                let loggedIn = env.platformAccountStore.loggedInPlatforms
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentRose.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("平台账号与官方播放")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(
                            loggedIn.isEmpty
                                ? "登录网易云 / QQ / 酷狗等账号，官方 API 播歌与导入歌单"
                                : "已登录 \(loggedIn.count) 个平台：\(loggedIn.map(\.displayName).joined(separator: "、"))"
                        )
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

            Divider().overlay(AppTheme.surfaceSubtle)

            // 自定义主题编辑器与主题码分享
            Button {
                showCustomThemeSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentPrimary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自定义主题编辑器与主题码")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(env.customThemeStore.config.isEnabled ? "已启用：\(env.customThemeStore.config.name)" : "自由调色、上传背景壁纸、导出/导入主题码")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            // 首页与播放页布局定制
            Button {
                showLayoutCustomizationSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.2.rectangle.and.arrow.trianglehead.2.clockwise.rotate.90")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentPrimary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("首页与播放页模块定制")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("自由排序/隐藏发现页卡片与播放页工具，一键精简界面")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            // 全局字体与歌词样式
            Button {
                showFontAndLyricSheet = true
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentPrimary.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "textformat")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局字体与歌词样式")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("当前字体：\(env.globalFontChoice.displayName(customFonts: env.customFontManager.importedFonts)) · 支持自定义 .ttf/.otf 与歌词改色")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            // 皮肤中心
            Button {
                showAppearanceSheet = true
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: env.skinTheme.previewColors,
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 34, height: 34)
                        Image(systemName: "paintpalette.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("个性皮肤与播放样式")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("\(env.skinTheme.displayName) · \(activePlayerSkin.displayName) · \(activeVisualizerStyle.displayName)")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            // 自动适应深浅色外观
            VStack(spacing: 10) {
                Toggle(
                    isOn: Binding(
                        get: { isAutoAppearance },
                        set: { auto in
                            env.appearanceMode = auto ? .system : .light
                        }
                    )
                ) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(AppTheme.accentLavender.opacity(0.16))
                                .frame(width: 34, height: 34)
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentLavender)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动适应深浅色外观")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text(isAutoAppearance ? "跟随系统日夜模式自动切换雾白 / 暗夜" : "当前手动锁定为「\(env.appearanceMode.displayName)」")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                }
                .tint(AppTheme.accentPrimary)

                if !isAutoAppearance {
                    Picker(
                        "手动外观",
                        selection: Binding(
                            get: { env.appearanceMode == .dark ? AppAppearanceMode.dark : AppAppearanceMode.light },
                            set: { env.appearanceMode = $0 }
                        )
                    ) {
                        Text("雾白浅色").tag(AppAppearanceMode.light)
                        Text("暗夜深色").tag(AppAppearanceMode.dark)
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private var ecosystemExtensionsCard: some View {
        VStack(spacing: 14) {
            Button {
                showSmartPromptSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentPrimary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 场景智能歌单")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("自然语言描述心情/场景一键生成歌单（开箱可用 + 可选大模型）")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            Button {
                showSyncRoomSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentMint)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentMint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一起听房间（Sync Room）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(env.syncRoomService.isActive ? "已加入 #\(env.syncRoomService.roomCode)（\(env.syncRoomService.connectedPeerNames.count + 1) 人）" : "同 Wi-Fi / 近场蓝牙零配置同步听歌，支持自定义异地中继")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            Button {
                showPluginSubscriptionHub = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentMint)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentMint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("音源订阅仓库与测速排序")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("管理 \(env.pluginManager.subscriptions.count) 个订阅 · 一键更新与按延迟自动排序")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            Button {
                showPodcastRadioSheet = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(width: 34, height: 34)
                        .background(AppTheme.accentPrimary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("播客 RSS 与网络广播")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("订阅播客 RSS、收听内置/自建网络电台（自动断点记忆）")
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

            Divider().overlay(AppTheme.surfaceSubtle)

            Button {
                showScrobbleSheet = true
            } label: {
                let scrobbler = env.scrobbleService
                let activeLabels = [
                    scrobbler.listenBrainzEnabled ? "ListenBrainz" : nil,
                    scrobbler.lastFmEnabled ? "Last.fm" : nil
                ].compactMap { $0 }
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentMint.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("听歌打卡（Scrobble）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(
                            activeLabels.isEmpty
                                ? "同步听歌记录到 ListenBrainz / Last.fm"
                                : "已启用：\(activeLabels.joined(separator: " + "))\(scrobbler.pendingEntries.isEmpty ? "" : " · 待传 \(scrobbler.pendingEntries.count)")"
                        )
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

    private func settingsFeatureRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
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

    private var quickCommandAndOfflineBar: some View {
        let modes = AppExperienceModesStore.shared
        return VStack(spacing: 10) {
            Button {
                showQuickCommandPalette = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                    Text("搜索设置项或快捷指令（PEQ / SMB / 代理 / 接力 / 离线…）")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text("⌘K")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(AppTheme.surfaceRow, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .glassCard(cornerRadius: 18)
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Toggle(
                    isOn: Binding(
                        get: { modes.pureOfflineModeEnabled },
                        set: { modes.pureOfflineModeEnabled = $0 }
                    )
                ) {
                    Label("纯享离线模式", systemImage: "airplane.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .tint(AppTheme.accentMint)

                Divider().frame(height: 18)

                Toggle(
                    isOn: Binding(
                        get: { modes.animatedArtworkEnabled },
                        set: { modes.animatedArtworkEnabled = $0 }
                    )
                ) {
                    Label("动态封面", systemImage: "sparkles.tv")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .tint(AppTheme.accentLavender)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 16)
        }
    }

    private func handleQuickCommand(_ commandID: QuickCommandID) {
        switch commandID {
        case .toggleOfflineMode:
            AppExperienceModesStore.shared.pureOfflineModeEnabled.toggle()
        case .equalizer:
            showEqualizer = true
        case .parametricEQ:
            showParametricEQSheet = true
        case .batchLUFS:
            showBatchLoudnessSheet = true
        case .smartDJ:
            showSmartDJCrossfadeSheet = true
        case .deviceAudioProfiles:
            showDeviceAudioProfileSheet = true
        case .pitchAndAB:
            showPitchAndABSheet = true
        case .sleepEnhancement:
            showSleepTimerSheet = true
        case .musicAlarm:
            showMusicAlarmSheet = true
        case .ambientMixer:
            showAmbientMixerSheet = true
        case .bedsideClock:
            showBedsideClockCover = true
        case .creativeVisuals:
            showCreativeVisualHubSheet = true
        case .playlistFolders:
            showPlaylistFoldersSheet = true
        case .smartRulePlaylists:
            showSmartRulePlaylistsSheet = true
        case .deduplicateLibrary:
            showDeduplicateSheet = true
        case .offlineBundleExport:
            showOfflineBundleExportSheet = true
        case .encryptedBackup:
            showEncryptedBackupSyncSheet = true
        case .remoteTranscode:
            showRemoteTranscodeSheet = true
        case .networkProxy:
            showNetworkProxySheet = true
        case .lanWebRemote:
            showLANWebRemoteSheet = true
        case .lanHandoff:
            showLANHandoffSheet = true
        case .nfcVinyl:
            showNFCVinylSheet = true
        case .urlAutomation:
            showURLAutomationSheet = true
        case .speechToLyrics:
            showSpeechToLyricsSheet = true
        case .lyricPhonetics:
            showLyricPhoneticsSheet = true
        case .autoQueueRadio:
            showAutoQueueRadioSheet = true
        case .addRemoteSource:
            showAddRemoteSource = true
        case .pluginHub:
            showPluginSubscriptionHub = true
        }
    }

    private var immersiveHardwareToolsCard: some View {
        VStack(spacing: 14) {
            settingsFeatureRow(
                icon: "headphones.circle",
                tint: AppTheme.accentPrimary,
                title: "分设备音频配置",
                subtitle: "按耳机 / 车载路由自动切换 AutoEQ、增益与静音裁切"
            ) {
                showDeviceAudioProfileSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "slider.vertical.3",
                tint: AppTheme.accentSecondary,
                title: "可视化参数均衡器（PEQ）与交叉馈送",
                subtitle: "拖拽频点/Q 值曲线 · 耳机交叉馈送 · 声道平衡与单声道"
            ) {
                showParametricEQSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "dial.medium.fill",
                tint: AppTheme.accentMint,
                title: "整库 / 整专辑批量 LUFS 响度扫描",
                subtitle: "后台批量计算单曲与专辑 Album Gain，拉平切歌响度"
            ) {
                showBatchLoudnessSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "dial.high.fill",
                tint: AppTheme.accentRose,
                title: "BPM 检测与智能 DJ 节拍混音",
                subtitle: "按拍点对齐淡入淡出过渡，预览双碟混音衔接"
            ) {
                showSmartDJCrossfadeSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "safari.fill",
                tint: AppTheme.accentLavender,
                title: "创意音乐视觉馆",
                subtitle: "情绪罗盘 · 3D 黑胶箱 · 音乐星图 · 声波胶片时间轴"
            ) {
                showCreativeVisualHubSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "clock.badge.checkmark",
                tint: AppTheme.accentLavender,
                title: "床头黑胶时钟（StandBy）",
                subtitle: "横屏大时钟、旋转黑胶唱片、OLED 防烧屏漂移与护眼红光"
            ) {
                showBedsideClockCover = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "waveform.circle",
                tint: AppTheme.accentMint,
                title: "环境混音与节拍触觉",
                subtitle: "5 层实时程序化雨声/壁炉/海浪白噪音 + CoreHaptics 节拍反馈"
            ) {
                showAmbientMixerSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "wave.3.right.circle",
                tint: AppTheme.accentSecondary,
                title: "NFC 黑胶贴纸与二维码卡",
                subtitle: "读写 NTAG215 实体黑胶贴纸，生成可打印黑胶二维码卡"
            ) {
                showNFCVinylSheet = true
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private var smartControlsAndBackupCard: some View {
        VStack(spacing: 14) {
            settingsFeatureRow(
                icon: "lock.icloud",
                tint: AppTheme.accentPrimary,
                title: "全量加密备份与云同步",
                subtitle: "AES-256-GCM 端到端加密，支持文件、iCloud 与 WebDAV 同步"
            ) {
                showEncryptedBackupSyncSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "alarm",
                tint: AppTheme.accentRose,
                title: "音乐闹钟与起床渐变",
                subtitle: "定时唤醒、渐强音量曲线与床头待机模式"
            ) {
                showMusicAlarmSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "moon.stars",
                tint: AppTheme.accentLavender,
                title: "睡眠曲目倒计时与摇一摇续期",
                subtitle: "播完 N 首停止 + 渐弱预警期闭眼摇一摇续期"
            ) {
                showSleepTimerSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "hand.tap",
                tint: AppTheme.accentSecondary,
                title: "播放页手势自定义",
                subtitle: "左右双击快退/快进、封面双击动作与边缘亮度/音量滑动"
            ) {
                showPlayerGestureSettingsSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "tv.and.mediabox",
                tint: AppTheme.accentMint,
                title: "局域网网页遥控与大屏歌词",
                subtitle: env.lanWebRemoteServer.isRunning ? "服务运行中 · 浏览器随时遥控与查看大屏歌词" : "同 Wi-Fi 下电脑/平板/电视浏览器遥控播放与同步大屏歌词"
            ) {
                showLANWebRemoteSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "laptopcomputer.and.iphone",
                tint: AppTheme.accentPrimary,
                title: "iPhone ↔ Mac 局域网接力控制",
                subtitle: "自动发现局域网 Mac 菜单栏端，带进度一键接力与互控"
            ) {
                showLANHandoffSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "antenna.radiowaves.left.and.right",
                tint: AppTheme.accentSecondary,
                title: "远端蜂窝转码与离线同步队列",
                subtitle: "Subsonic / Jellyfin / Plex 按网速转码 OPUS/AAC + 离线状态回传"
            ) {
                showRemoteTranscodeSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "network.badge.shield.half.filled",
                tint: AppTheme.accentLavender,
                title: "按源代理与自定义反代域名",
                subtitle: "独立配置 HTTP / SOCKS5 代理与镜像域名，无需全局 VPN"
            ) {
                showNetworkProxySheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "infinity",
                tint: AppTheme.accentRose,
                title: "相似曲风无限续播（Auto-Queue）",
                subtitle: "队列播完后按声学情绪与 BPM 自动续排匹配歌曲"
            ) {
                showAutoQueueRadioSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            settingsFeatureRow(
                icon: "link.badge.plus",
                tint: AppTheme.accentMint,
                title: "URL Scheme 与捷径自动化",
                subtitle: "一键复制 xinran:// 搜歌、播直链、导歌单、装音源链接"
            ) {
                showURLAutomationSheet = true
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private var playbackQuickTogglesCard: some View {
        VStack(spacing: 14) {
            // 1. 定时播放（独立子视图隔离倒计时每秒刷新，避免整页重绘）
            SettingsSleepTimerRow {
                showSleepTimerSheet = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            // 3. 允许多应用同时播放
            Toggle(
                isOn: Binding(
                    get: { env.allowMixWithOtherApps },
                    set: { env.allowMixWithOtherApps = $0 }
                )
            ) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentMint.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "speaker.wave.2.bubble.left.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentMint)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许多应用同时播放")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("开启后可与视频、导航、游戏等其他应用同时出声")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            // 4. 边听边存
            Toggle(
                isOn: Binding(
                    get: { env.cacheWhilePlayingEnabled },
                    set: { env.cacheWhilePlayingEnabled = $0 }
                )
            ) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AppTheme.accentSecondary.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "arrow.down.to.line.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentSecondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("边听边存")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(env.cacheWhilePlayingEnabled ? "播完自动缓存音频，重听与离线保存免重复耗流" : "已关闭，在线播歌不写入本地流媒体缓存")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
            }
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Middle Full-Width Sources Strip

    private var sourcesSummaryStrip: some View {
        VStack(spacing: 12) {
            Button {
                env.selectedTab = 2
                if showsDismissButton { dismiss() }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(AppTheme.primaryGradient)
                            .frame(width: 42, height: 42)
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("音源与远端曲库")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)
                            if let latency = fastestHealthyLatencyMs {
                                GlassBadge(text: "\(latency)ms", tint: AppTheme.accentMint)
                            }
                        }

                        HStack(spacing: 6) {
                            sourceStatusDots
                            Text(sourcesStripSubtitle)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(AppTheme.textTertiary)
                }
            }
            .buttonStyle(.plain)

            Divider().overlay(AppTheme.surfaceSubtle)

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

                if !env.pluginManager.subscriptions.isEmpty {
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
        }
        .padding(15)
        .glassCard(cornerRadius: 22, tint: AppTheme.accentPrimary)
    }

    private var sourcesStripSubtitle: String {
        let remoteCount = env.remoteLibraryManager.sources.count
        if totalSourcesCount == 0 {
            return "暂未配置插件或远端源，点击进入导入"
        }
        var parts: [String] = []
        parts.append("插件 \(enabledPluginsCount)/\(env.pluginManager.installedPlugins.count) 已启用")
        if remoteCount > 0 {
            parts.append("远端 \(remoteCount) 个")
        }
        if !env.pluginManager.subscriptions.isEmpty {
            parts.append("订阅 \(env.pluginManager.subscriptions.count)")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var sourceStatusDots: some View {
        let ids: [String] = Array(
            (env.pluginManager.installedPlugins.map(\.pluginId) + env.remoteLibraryManager.sources.map(\.sourceId))
                .prefix(4)
        )
        if !ids.isEmpty {
            HStack(spacing: 3) {
                ForEach(ids, id: \.self) { id in
                    let dotColor: Color = {
                        if let health = healthById[id] {
                            return health.isHealthy ? AppTheme.accentMint : AppTheme.accentRose
                        }
                        return AppTheme.accentPrimary.opacity(0.65)
                    }()
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
            }
        }
    }

    // MARK: - Dedicated Sources Detail Page

    private var sourcesManagementDetailView: some View {
        ZStack {
            PastelMeshBackground(
                artworkURL: env.playerService.currentTrack?.artworkURL,
                artworkOpacity: 0.14
            )

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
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

                    if !env.pluginManager.subscriptions.isEmpty {
                        subscriptionsSection
                    }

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
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                importFeedbackBanner
            }
        }
        .navigationTitle("音源与远端曲库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                importSourceToolbarMenu
            }
        }
    }

    // MARK: - Drawer 1: Playback & Device Interaction

    private var playbackInteractionDrawerContent: some View {
        VStack(spacing: 14) {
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
                .frame(maxWidth: 188)
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.gaplessPlaybackEnabled && env.crossfadeDuration <= 0 },
                    set: { enabled in
                        env.gaplessPlaybackEnabled = enabled
                        if enabled { env.nextTrackPreloadEnabled = true }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("真无缝播放（Gapless）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(env.crossfadeDuration > 0 ? "开启后将自动关闭淡入淡出，实现 Live / 古典曲目零停顿衔接" : "队列采样级预衔接，曲目过渡零缝隙（含沙盒本地音乐）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentMint)

            Divider().overlay(AppTheme.surfaceSubtle)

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

            Divider().overlay(AppTheme.surfaceSubtle)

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
                    Text("基于 Accelerate FFT 驱动播放页与驾驶模式频谱条（退后台自动休眠）")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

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

            Divider().overlay(AppTheme.surfaceSubtle)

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

            Divider().overlay(AppTheme.surfaceSubtle)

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

            Divider().overlay(AppTheme.surfaceSubtle)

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
    }

    // MARK: - Drawer 2: Network, Backup & System

    private var networkBackupSystemDrawerContent: some View {
        VStack(alignment: .leading, spacing: 14) {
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

            Divider().overlay(AppTheme.surfaceSubtle)

            VStack(spacing: 10) {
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

            Divider().overlay(AppTheme.surfaceSubtle)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地 JSON 备份与恢复")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("仅包含收藏、歌单、订阅链接及远端配置，绝不导出密码或 API Key")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                HStack(spacing: 10) {
                    Button {
                        prepareBackupExport()
                    } label: {
                        Label("生成备份", systemImage: "square.and.arrow.up")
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

                    Button {
                        DocumentPickerPresenter.shared.present(mode: .backupJSON) { urls in
                            if let url = urls.first {
                                handleBackupImport(url: url)
                            }
                        }
                    } label: {
                        Label("导入 JSON", systemImage: "square.and.arrow.down")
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
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            webDAVCloudSyncRow
        }
    }

    // MARK: - Appearance & App Icon Sheet

    private var appearanceAndIconSheet: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        // 1. Auto Light/Dark Appearance + Manual Mode
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle(
                                isOn: Binding(
                                    get: { env.appearanceMode == .system },
                                    set: { env.appearanceMode = $0 ? .system : .light }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("自动适应深浅色外观")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("随系统深浅色自动切换雾白玻璃 / 暗夜极光")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                            }
                            .tint(AppTheme.accentPrimary)

                            if env.appearanceMode != .system {
                                Picker(
                                    "主题",
                                    selection: Binding(
                                        get: { env.appearanceMode == .dark ? AppAppearanceMode.dark : AppAppearanceMode.light },
                                        set: { env.appearanceMode = $0 }
                                    )
                                ) {
                                    Text("雾白").tag(AppAppearanceMode.light)
                                    Text("暗夜").tag(AppAppearanceMode.dark)
                                }
                                .pickerStyle(.segmented)
                            }
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        // 2. App Global Skin Theme Palette
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("应用主题皮肤")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("自定义全局极光氛围背景与主题主色调")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(AppSkinTheme.allCases) { skin in
                                        let isSelected = env.skinTheme == skin
                                        Button {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                                env.skinTheme = skin
                                            }
                                        } label: {
                                            VStack(spacing: 6) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                        .fill(
                                                            LinearGradient(
                                                                colors: skin.previewColors,
                                                                startPoint: .topLeading,
                                                                endPoint: .bottomTrailing
                                                            )
                                                        )
                                                        .frame(width: 60, height: 48)
                                                        .overlay(
                                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                                .strokeBorder(
                                                                    isSelected ? AppTheme.textPrimary : Color.white.opacity(0.4),
                                                                    lineWidth: isSelected ? 2.2 : 0.8
                                                                )
                                                        )
                                                    if isSelected {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.subheadline.weight(.bold))
                                                            .foregroundStyle(.white)
                                                    }
                                                }
                                                Text(skin.displayName)
                                                    .font(.caption2.weight(isSelected ? .bold : .medium))
                                                    .foregroundStyle(isSelected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 66)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        // 3. Player Stage Skins (All 6 including 星轨光球)
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("播放器皮肤样式")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("同步应用到播放页中央舞台（含星轨光球）")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(PlayerVisualStyle.allCases) { style in
                                    let selected = activePlayerSkin == style
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        playerVisualStyleRaw = style.rawValue
                                    } label: {
                                        VStack(spacing: 6) {
                                            Image(systemName: style.systemImage)
                                                .font(.system(size: 18, weight: .semibold))
                                                .foregroundStyle(selected ? env.skinTheme.primaryColor : AppTheme.textSecondary)
                                            Text(style.displayName)
                                                .font(.caption2.weight(selected ? .bold : .medium))
                                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(
                                            selected ? env.skinTheme.primaryColor.opacity(0.16) : AppTheme.surfaceSubtle,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(
                                                    selected ? env.skinTheme.primaryColor.opacity(0.7) : Color.clear,
                                                    lineWidth: 1.2
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)

                        // 4. 360° Surround Visualizer Styles
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("360° 环绕律动")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("选择围绕封面播放的实时音频动效")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { env.spectrumVisualizerEnabled },
                                        set: { env.spectrumVisualizerEnabled = $0 }
                                    )
                                )
                                .labelsHidden()
                                .tint(AppTheme.accentPrimary)
                            }

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(AudioVisualizerStyle.allCases) { style in
                                    let selected = env.spectrumVisualizerEnabled && activeVisualizerStyle == style
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        if !env.spectrumVisualizerEnabled {
                                            env.spectrumVisualizerEnabled = true
                                        }
                                        visualizerStyleRaw = style.rawValue
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: style.systemImage)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(selected ? env.skinTheme.primaryColor : AppTheme.textSecondary)
                                            Text(style.displayName)
                                                .font(.system(size: 11, weight: selected ? .bold : .medium))
                                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(
                                            selected ? env.skinTheme.primaryColor.opacity(0.16) : AppTheme.surfaceSubtle,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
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

                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("桌面图标（Liquid Glass）")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("切换主屏幕应用图标风格")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }

                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 64), spacing: 12)],
                                spacing: 14
                            ) {
                                ForEach(Self.alternateIcons) { choice in
                                    let selected = activeAppIconName == choice.iconName
                                    Button {
                                        applyAlternateIcon(choice.iconName)
                                    } label: {
                                        VStack(spacing: 6) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                    .fill(
                                                        LinearGradient(
                                                            colors: choice.colors,
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    )
                                                    .frame(width: 56, height: 56)
                                                    .overlay(
                                                        Circle()
                                                            .fill(.white.opacity(0.18))
                                                            .frame(width: 36, height: 36)
                                                    )
                                                    .overlay(
                                                        Image(systemName: "music.note")
                                                            .font(.system(size: 21, weight: .bold))
                                                            .foregroundStyle(.white)
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                            .strokeBorder(
                                                                selected ? AppTheme.accentPrimary : Color.white.opacity(0.35),
                                                                lineWidth: selected ? 2.5 : 1
                                                            )
                                                    )
                                                if selected {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(.white, AppTheme.accentPrimary)
                                                        .offset(x: 22, y: -22)
                                                }
                                            }
                                            Text(choice.title)
                                                .font(.caption2.weight(selected ? .semibold : .regular))
                                                .foregroundStyle(selected ? AppTheme.textPrimary : AppTheme.textSecondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 20)
                    }
                    .padding(18)
                }
            }
            .navigationTitle("皮肤与外观")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        showAppearanceSheet = false
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - Plugin, Remote Source & Subscription Cards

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

    // MARK: - WebDAV Cloud Sync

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
                HStack(spacing: 10) {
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
                Text("在上方「音源与远端曲库」添加任意 WebDAV 源后即可启用云端同步。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
    }

    // MARK: - Actions & Helpers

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
                msg += " 可点击上方「更新订阅」同步订阅插件。"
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
                msg += " 新增远端源请在「音源与远端曲库」中长按补充 Keychain 密码。"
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

    @ViewBuilder
    private var offlineDownloadCapMenuSection: some View {
        let caps: [Int] = [0, 1024, 2048, 5120, 10240]
        Section("离线下载空间上限与智能清理") {
            ForEach(caps, id: \.self) { mb in
                Button {
                    setOfflineDownloadCap(mb)
                } label: {
                    let label = mb == 0 ? "离线下载：不限空间" : "离线下载上限：\(mb / 1024) GB"
                    if env.playlistOfflineSyncStore.maxDownloadStorageMB == mb {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
            Button {
                runManualOfflinePrune()
            } label: {
                Label("立即按上限清理最久下载", systemImage: "trash.slash")
            }
        }
    }

    private func setOfflineDownloadCap(_ mb: Int) {
        env.playlistOfflineSyncStore.maxDownloadStorageMB = mb
        guard mb > 0 else { return }
        let res = env.enforceOfflineDownloadStorageCap()
        if res.removedCount > 0 {
            importFeedback = "已清理 \(res.removedCount) 首最久未听下载，释放 \(formatByteSize(res.freedBytes))"
        }
    }

    private func runManualOfflinePrune() {
        let res = env.enforceOfflineDownloadStorageCap()
        let used = formatByteSize(env.downloadManager.totalDownloadedBytes())
        importFeedback = res.removedCount > 0
            ? "已释放 \(formatByteSize(res.freedBytes))（清理 \(res.removedCount) 首），当前占用 \(used)"
            : "当前离线下载共占用 \(used)，无需清理"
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

// MARK: - Bento Supporting Views

private struct BentoEQCurvePreview: View {
    let gainsDB: [Double]
    let isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            ZStack {
                // Zero dB baseline
                Path { path in
                    let midY = geo.size.height * 0.5
                    path.move(to: CGPoint(x: 0, y: midY))
                    path.addLine(to: CGPoint(x: geo.size.width, y: midY))
                }
                .stroke(AppTheme.surfaceSubtle, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if points.count >= 2 {
                    // Soft area fill under curve
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        path.addLine(to: points[0])
                        for idx in 1..<points.count {
                            let prev = points[idx - 1]
                            let cur = points[idx]
                            let midX = (prev.x + cur.x) * 0.5
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: midX, y: prev.y),
                                control2: CGPoint(x: midX, y: cur.y)
                            )
                        }
                        if let last = points.last {
                            path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                        }
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [
                                (isActive ? AppTheme.accentPrimary : AppTheme.textTertiary).opacity(0.26),
                                (isActive ? AppTheme.accentSecondary : AppTheme.textTertiary).opacity(0.02)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    // Smooth curve stroke
                    Path { path in
                        path.move(to: points[0])
                        for idx in 1..<points.count {
                            let prev = points[idx - 1]
                            let cur = points[idx]
                            let midX = (prev.x + cur.x) * 0.5
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: midX, y: prev.y),
                                control2: CGPoint(x: midX, y: cur.y)
                            )
                        }
                    }
                    .stroke(
                        isActive ? AnyShapeStyle(AppTheme.primaryGradient) : AnyShapeStyle(AppTheme.textTertiary.opacity(0.55)),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        let values = gainsDB.isEmpty ? [0, 0, 0, 0, 0] : gainsDB
        let count = max(2, values.count)
        let stepX = size.width / CGFloat(count - 1)
        let padY: CGFloat = 4
        let usableH = max(1, size.height - padY * 2)
        return values.enumerated().map { idx, db in
            let clamped = min(12.0, max(-12.0, db))
            let ratio = (clamped + 12.0) / 24.0
            let y = padY + usableH * CGFloat(1.0 - ratio)
            return CGPoint(x: CGFloat(idx) * stepX, y: y)
        }
    }
}

private struct CollapsibleBentoDrawer<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(tint.opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tint)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.down")
                        .font(.caption.bold())
                        .foregroundStyle(AppTheme.textTertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .frame(width: 28, height: 28)
                        .background(AppTheme.surfaceSubtle, in: Circle())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .overlay(AppTheme.surfaceSubtle)
                    .padding(.vertical, 14)

                content()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(15)
        .glassCard(cornerRadius: 22, tint: isExpanded ? tint : .clear)
    }
}

/// Isolated backdrop view so track switches do not invalidate SourcesView's entire scroll hierarchy.
private struct SettingsBackdropView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        PastelMeshBackground(
            artworkURL: env.playerService.currentTrack?.artworkURL,
            artworkOpacity: 0.14
        )
    }
}

/// Isolated sleep-timer row so per-second countdown ticks only redraw this single row.
private struct SettingsSleepTimerRow: View {
    @Environment(AppEnvironment.self) private var env
    let onTap: () -> Void

    private var summaryText: String {
        let player = env.playerService
        switch player.sleepTimerMode {
        case .off:
            return "未开启"
        case .endOfTrack:
            return "播完本曲暂停"
        case .countdown:
            let rem = max(0, Int((player.sleepTimerRemaining ?? 0).rounded(.up)))
            if rem >= 3600 {
                return String(format: "%d:%02d:%02d 后暂停", rem / 3600, (rem % 3600) / 60, rem % 60)
            }
            return String(format: "%02d:%02d 后暂停", rem / 60, rem % 60)
        }
    }

    var body: some View {
        let timerActive = env.playerService.sleepTimerMode.isActive
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.accentPrimary.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: timerActive ? "moon.zzz.fill" : "timer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("定时播放")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("设置倒计时或播完当前歌曲后自动暂停")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(summaryText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(timerActive ? AppTheme.accentPrimary : AppTheme.textTertiary)
                Image(systemName: "chevron.right")
                    .font(.caption2.bold())
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
