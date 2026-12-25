import MusicCore
import SwiftUI

struct SourcesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    var showsDismissButton: Bool = false

    private enum HubActiveSheet: String, Identifiable {
        case equalizer, parametricEQ, batchLUFS, smartDJ, deviceAudioProfiles, pitchAndAB
        case sleepEnhancement, musicAlarm, ambientMixer, creativeVisuals
        case playlistFolders, smartRulePlaylists, deduplicateLibrary, offlineBundleExport, encryptedBackup
        case remoteTranscode, networkProxy, lanWebRemote, lanHandoff, nfcVinyl, urlAutomation
        case speechToLyrics, lyricPhonetics, autoQueueRadio, addRemoteSource, pluginHub
        var id: String { rawValue }
    }

    @State private var activeHubSheet: HubActiveSheet?
    @State private var showQuickCommandPalette = false
    @State private var showBedsideClockCover = false
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var importFeedback: String?
    @State private var cacheUsageBytes: Int64 = 0

    private var enabledPluginsCount: Int {
        env.pluginManager.installedPlugins.filter(\.isEnabled).count
    }

    private var totalPluginsCount: Int {
        env.pluginManager.installedPlugins.count
    }

    private var remoteSourcesCount: Int {
        env.remoteLibraryManager.sources.count
    }

    private var activeEQCurveGains: [Double] {
        env.equalizerSettings.use10BandMode
            ? env.equalizerSettings.tenBandGainsDB
            : env.equalizerSettings.bandGainsDB
    }

    // MARK: - Live Category Subtitles

    private var audioCategorySubtitle: String {
        let bands = env.equalizerSettings.use10BandMode ? "10段 EQ" : "5段 EQ"
        return "\(bands) · PEQ · 批量 LUFS · BPM 混音 · \(env.playerService.preferredQuality.displayName)"
    }

    private var sourcesCategorySubtitle: String {
        if totalPluginsCount == 0 && remoteSourcesCount == 0 {
            return "平台账号 · JS 插件 · 远端网盘 · 代理 · Wi-Fi 传歌"
        }
        return "插件 \(enabledPluginsCount)/\(totalPluginsCount) · 远端 \(remoteSourcesCount) 个 · 代理 · Wi-Fi 传歌"
    }

    private var appearanceCategorySubtitle: String {
        "\(env.skinTheme.displayName) · 字体 · 桌面图标 · 外语注音 · 语音转歌词"
    }

    private var libraryBackupCategorySubtitle: String {
        let cacheTag = cacheUsageBytes > 0 ? "缓存 \(SettingsFormatters.formatByteSize(cacheUsageBytes))" : "存储体检"
        return "\(cacheTag) · 加密备份 · 查重 · 规则歌单 · 车载导出"
    }

    private var hardwareToolsCategorySubtitle: String {
        let remoteTag = env.lanWebRemoteServer.isRunning ? "遥控运行中" : "网页遥控"
        return "定时闹钟 · 黑胶时钟 · NFC · \(remoteTag) · Mac 接力"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SettingsBackdropView()

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        quickCommandAndOfflineBar

                        bentoDashboardGrid

                        categoriesHubSection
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
            .onAppear {
                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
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
            .fullScreenCover(isPresented: $showBedsideClockCover) {
                BedsideVinylClockView()
                    .environment(env)
                    .preferredColorScheme(.dark)
                    .tint(AppTheme.accentInk)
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
            .sheet(item: $activeHubSheet) { sheet in
                hubSheetContent(for: sheet)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    // MARK: - Top Quick Command & Experience Mode Bar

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

    // MARK: - Compact 2-Column Bento Dashboard Grid

    private var bentoDashboardGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return LazyVGrid(columns: columns, spacing: 12) {
            equalizerBentoTile
            sourcesSummaryBentoTile
        }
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
            activeHubSheet = .equalizer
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

                BentoEQCurvePreview(gainsDB: activeEQCurveGains, isActive: isActive)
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
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: AppTheme.accentPrimary)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    private var sourcesSummaryBentoTile: some View {
        let subsCount = env.pluginManager.subscriptions.count
        let total = totalPluginsCount + remoteSourcesCount

        return NavigationLink {
            SettingsSourcesCategoryView()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.accentMint.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.mintGradient)
                    }
                    Spacer()
                    GlassBadge(
                        text: total > 0 ? "\(enabledPluginsCount + remoteSourcesCount) 在线" : "待配置",
                        tint: total > 0 ? AppTheme.accentMint : AppTheme.textTertiary
                    )
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Text("\(totalPluginsCount) 插件")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text("·")
                        .foregroundStyle(AppTheme.textTertiary)
                    Text("\(remoteSourcesCount) 远端")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                    if subsCount > 0 {
                        Text("· \(subsCount) 订阅")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .lineLimit(1)
                .padding(.bottom, 8)

                Text("音源与网盘")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                Text(total > 0 ? "管理插件与远端" : "导入插件或 NAS")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: AppTheme.accentMint)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - 5-Category Hub Cards

    private var categoriesHubSection: some View {
        VStack(spacing: 12) {
            categoryHubCard(
                icon: "waveform.and.person.filled",
                tint: AppTheme.accentPrimary,
                title: "音频与声学",
                subtitle: audioCategorySubtitle
            ) {
                SettingsAudioCategoryView()
            }

            categoryHubCard(
                icon: "externaldrive.connected.to.line.below.fill",
                tint: AppTheme.accentMint,
                title: "音源与网盘",
                subtitle: sourcesCategorySubtitle
            ) {
                SettingsSourcesCategoryView()
            }

            categoryHubCard(
                icon: "paintpalette.fill",
                tint: AppTheme.accentRose,
                title: "外观与歌词",
                subtitle: appearanceCategorySubtitle
            ) {
                SettingsAppearanceCategoryView()
            }

            categoryHubCard(
                icon: "externaldrive.badge.icloud",
                tint: AppTheme.accentSecondary,
                title: "曲库与备份",
                subtitle: libraryBackupCategorySubtitle
            ) {
                SettingsLibraryBackupCategoryView()
            }

            categoryHubCard(
                icon: "sparkles.tv.fill",
                tint: AppTheme.accentLavender,
                title: "硬件与效率",
                subtitle: hardwareToolsCategorySubtitle
            ) {
                SettingsHardwareToolsCategoryView()
            }
        }
    }

    private func categoryHubCard<Destination: View>(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
            .glassCard(cornerRadius: 22, tint: tint)
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - Toolbar Import Menu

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
                activeHubSheet = .addRemoteSource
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

    // MARK: - Quick Command Dispatch (All 28 QuickCommandID Cases)

    private func handleQuickCommand(_ commandID: QuickCommandID) {
        switch commandID {
        case .toggleOfflineMode: AppExperienceModesStore.shared.pureOfflineModeEnabled.toggle()
        case .equalizer: activeHubSheet = .equalizer
        case .parametricEQ: activeHubSheet = .parametricEQ
        case .batchLUFS: activeHubSheet = .batchLUFS
        case .smartDJ: activeHubSheet = .smartDJ
        case .deviceAudioProfiles: activeHubSheet = .deviceAudioProfiles
        case .pitchAndAB: activeHubSheet = .pitchAndAB
        case .sleepEnhancement: activeHubSheet = .sleepEnhancement
        case .musicAlarm: activeHubSheet = .musicAlarm
        case .ambientMixer: activeHubSheet = .ambientMixer
        case .bedsideClock: showBedsideClockCover = true
        case .creativeVisuals: activeHubSheet = .creativeVisuals
        case .playlistFolders: activeHubSheet = .playlistFolders
        case .smartRulePlaylists: activeHubSheet = .smartRulePlaylists
        case .deduplicateLibrary: activeHubSheet = .deduplicateLibrary
        case .offlineBundleExport: activeHubSheet = .offlineBundleExport
        case .encryptedBackup: activeHubSheet = .encryptedBackup
        case .remoteTranscode: activeHubSheet = .remoteTranscode
        case .networkProxy: activeHubSheet = .networkProxy
        case .lanWebRemote: activeHubSheet = .lanWebRemote
        case .lanHandoff: activeHubSheet = .lanHandoff
        case .nfcVinyl: activeHubSheet = .nfcVinyl
        case .urlAutomation: activeHubSheet = .urlAutomation
        case .speechToLyrics: activeHubSheet = .speechToLyrics
        case .lyricPhonetics: activeHubSheet = .lyricPhonetics
        case .autoQueueRadio: activeHubSheet = .autoQueueRadio
        case .addRemoteSource: activeHubSheet = .addRemoteSource
        case .pluginHub: activeHubSheet = .pluginHub
        }
    }

    @ViewBuilder
    private func hubSheetContent(for sheet: HubActiveSheet) -> some View {
        switch sheet {
        case .equalizer: EqualizerSheet()
        case .parametricEQ: ParametricEQEditorSheet()
        case .batchLUFS: BatchLoudnessScannerSheet()
        case .smartDJ: SmartDJCrossfadeSheet()
        case .deviceAudioProfiles: DeviceAudioProfileSheet()
        case .pitchAndAB: PitchAndABControlSheet()
        case .sleepEnhancement: SleepEnhancementSheet()
        case .musicAlarm: MusicAlarmSheet(store: env.musicAlarmStore)
        case .ambientMixer: AmbientMixerSheet()
        case .creativeVisuals: CreativeVisualHubView()
        case .playlistFolders: PlaylistFoldersSheet(folderStore: .shared)
        case .smartRulePlaylists: SmartRulePlaylistsSheet(store: env.smartRuleStore)
        case .deduplicateLibrary: LibraryDeduplicateSheet()
        case .offlineBundleExport: OfflineBundleExportSheet()
        case .encryptedBackup: EncryptedBackupSyncSheet(smartRuleStore: env.smartRuleStore)
        case .remoteTranscode: RemoteTranscodeAndSyncSheet()
        case .networkProxy: NetworkProxyRoutingSheet()
        case .lanWebRemote: LANWebRemoteSheet(server: env.lanWebRemoteServer)
        case .lanHandoff: LANDeviceHandoffSheet()
        case .nfcVinyl: NFCVinylSheet()
        case .urlAutomation: URLSchemeAutomationSheet()
        case .speechToLyrics: SpeechToLyricsSheet()
        case .lyricPhonetics: LyricPhoneticSettingsSheet(store: .shared)
        case .autoQueueRadio: AutoQueueRadioSheet()
        case .addRemoteSource: AddRemoteSourceSheet()
        case .pluginHub: PluginSubscriptionHubSheet()
        }
    }

    // MARK: - Import Actions

    private func runURLImport() async {
        isImporting = true
        defer { isImporting = false }
        importFeedback = await SettingsPluginImportHelper.runURLImport(
            urlString: importURLString,
            pluginManager: env.pluginManager
        )
    }

    private func presentPluginFilePicker() {
        presentPluginPicker(mode: .pluginScripts)
    }

    private func presentPluginFolderPicker() {
        presentPluginPicker(mode: .pluginFolder)
    }

    private func presentPluginPicker(mode: LocalDocumentPickerMode) {
        DocumentPickerPresenter.shared.present(mode: mode) { urls in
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

// MARK: - Hub Supporting Views

/// Isolated backdrop view so track switches do not invalidate settings scroll hierarchies.
struct SettingsBackdropView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        PastelMeshBackground(
            artworkURL: env.playerService.currentTrack?.artworkURL,
            artworkOpacity: 0.14
        )
    }
}

private struct BentoEQCurvePreview: View {
    let gainsDB: [Double]
    let isActive: Bool

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            ZStack {
                Path { path in
                    let midY = geo.size.height * 0.5
                    path.move(to: CGPoint(x: 0, y: midY))
                    path.addLine(to: CGPoint(x: geo.size.width, y: midY))
                }
                .stroke(AppTheme.surfaceSubtle, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                if points.count >= 2 {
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
