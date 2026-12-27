import MusicCore
import SwiftUI

struct SourcesView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    var showsDismissButton: Bool = false

    @State private var activeHubSheet: QuickCommandID?
    @State private var showQuickCommandPalette = false
    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var isImporting = false
    @State private var importFeedback: String?
    @State private var cacheUsageBytes: Int64 = 0

    private var enabledPluginsCount: Int {
        env.pluginManager.installedPlugins.filter(\.isEnabled).count
    }

    private var remoteSourcesCount: Int {
        env.remoteLibraryManager.sources.count
    }

    private var onlineSourcesCount: Int {
        enabledPluginsCount + remoteSourcesCount
    }

    private var activeEQCurveGains: [Double] {
        env.equalizerSettings.use10BandMode
            ? env.equalizerSettings.tenBandGainsDB
            : env.equalizerSettings.bandGainsDB
    }

    private var shortQualityLabel: String {
        switch env.playerService.preferredQuality {
        case .q128k: return "128k"
        case .q320k: return "320k"
        case .flac: return "FLAC"
        case .flac24bit: return "24bit"
        case .hires: return "Hi-Res"
        case .atmos: return "全景声"
        case .atmosPlus: return "臻品全景"
        case .master: return "母带"
        }
    }

    private var audioHeroPill: String {
        let bands = env.equalizerSettings.use10BandMode ? "10段 EQ" : "5段 EQ"
        return "\(bands) · \(shortQualityLabel)"
    }

    private var storageUsageRatio: Double {
        let cap = max(1.0, Double(env.streamCacheManager.maxBytes))
        return min(1.0, max(0.0, Double(cacheUsageBytes) / cap))
    }

    private var storageHeroPill: String {
        cacheUsageBytes > 0 ? SettingsFormatters.formatByteSize(cacheUsageBytes) : "已清理"
    }

    private var themeSwatchTriplet: (Color, Color, Color) {
        let orbs = env.skinTheme.ambientOrbs(isDark: colorScheme == .dark)
        return (env.skinTheme.primaryColor, env.skinTheme.secondaryColor, orbs.2)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SettingsBackdropView()

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        experienceModesCapsuleBar

                        planDHomeCardsStack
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
                    HStack(spacing: 10) {
                        Button {
                            showQuickCommandPalette = true
                        } label: {
                            circularGlassToolbarGlyph(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.plain)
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
            .quickCommandTools(palette: $showQuickCommandPalette, destination: $activeHubSheet)
        }
    }

    // MARK: - Top Slim Floating Capsule (Pure Offline | Animated Artwork)

    private var experienceModesCapsuleBar: some View {
        let modes = AppExperienceModesStore.shared
        return HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { modes.pureOfflineModeEnabled },
                    set: { modes.pureOfflineModeEnabled = $0 }
                )
            ) {
                Label("纯离线模式", systemImage: "airplane.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            .tint(AppTheme.accentMint)

            Divider()
                .frame(height: 18)
                .overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { modes.animatedArtworkEnabled },
                    set: { modes.animatedArtworkEnabled = $0 }
                )
            ) {
                Label("动态封面", systemImage: "sparkles.tv")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            .tint(AppTheme.accentLavender)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - 5 Spacious Plan D Full-Width Hero Visual Cards

    private var planDHomeCardsStack: some View {
        let swatches = themeSwatchTriplet

        return VStack(spacing: 16) {
            NavigationLink {
                SettingsAudioCategoryView()
            } label: {
                SettingsHeroVisualCard(
                    icon: "waveform.and.person.filled",
                    tint: AppTheme.accentPrimary,
                    title: "音频与声学",
                    pillText: audioHeroPill
                ) {
                    PlanDMiniEQWaveVisual(
                        gainsDB: activeEQCurveGains,
                        isActive: env.equalizerSettings.isEffectivelyActive
                    )
                }
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                SettingsSourcesCategoryView()
            } label: {
                SettingsHeroVisualCard(
                    icon: "externaldrive.connected.to.line.below.fill",
                    tint: AppTheme.accentMint,
                    title: "音源与网盘",
                    pillText: "\(onlineSourcesCount) 源在线",
                    pillActive: onlineSourcesCount > 0
                ) {
                    PlanDMiniStatusDotsVisual(onlineCount: onlineSourcesCount)
                }
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                SettingsAppearanceCategoryView()
            } label: {
                SettingsHeroVisualCard(
                    icon: "paintpalette.fill",
                    tint: AppTheme.accentLavender,
                    title: "外观与歌词",
                    pillText: NowPlayingArchitectureStore.shared.layout.displayName
                ) {
                    PlanDMiniThemeSwatchesVisual(
                        primary: swatches.0,
                        secondary: swatches.1,
                        tertiary: swatches.2
                    )
                }
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                SettingsLibraryBackupCategoryView()
            } label: {
                SettingsHeroVisualCard(
                    icon: "externaldrive.badge.icloud",
                    tint: AppTheme.accentRose,
                    title: "曲库与备份",
                    pillText: storageHeroPill
                ) {
                    PlanDMiniStorageRingVisual(ratio: storageUsageRatio)
                }
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                SettingsHardwareToolsCategoryView()
            } label: {
                SettingsHeroVisualCard(
                    icon: "sparkles.tv.fill",
                    tint: .indigo,
                    title: "硬件与实验室",
                    pillText: "接力 · IR · DSD"
                ) {
                    PlanDMiniDevicesClusterVisual()
                }
            }
            .buttonStyle(TactileScaleButtonStyle())
        }
    }

    // MARK: - Circular Frosted Toolbar Buttons & Import Menu

    private func circularGlassToolbarGlyph(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(AppTheme.textPrimary)
            .frame(width: 34, height: 34)
            .background(AppTheme.surfacePill, in: Circle())
            .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
            .shadow(color: AppTheme.softShadow, radius: 5, y: 2)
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
                activeHubSheet = .addRemoteSource
            } label: {
                Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
            }
        } label: {
            if isImporting {
                ProgressView()
                    .tint(AppTheme.accentInk)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfacePill, in: Circle())
            } else {
                circularGlassToolbarGlyph(systemName: "plus")
            }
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
