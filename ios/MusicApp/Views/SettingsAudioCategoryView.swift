import MusicCore
import SwiftUI

struct SettingsAudioCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showEqualizerSheet = false

    private var activeEQCurveGains: [Double] {
        env.equalizerSettings.use10BandMode
            ? env.equalizerSettings.tenBandGainsDB
            : env.equalizerSettings.bandGainsDB
    }

    private var eqPillText: String {
        let eq = env.equalizerSettings
        let bands = eq.use10BandMode ? "10段" : "5段"
        guard eq.isEffectivelyActive else { return "\(bands) · 直通" }
        if eq.headphoneProfile != .none {
            return "\(bands) · AutoEQ"
        }
        return "\(bands) · \(eq.preset.displayName)"
    }

    private var longAudioThresholdMinutes: Int {
        Int((env.longAudioBookmarkStore.autoThresholdSeconds / 60.0).rounded())
    }

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    equalizerHeroCard

                    coreAudioBentoGrid

                    acousticLabStripCard

                    morePlaybackBehaviorDrawer
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("音频与声学")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showEqualizerSheet) {
            EqualizerSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Top Hero: Equalizer & AutoEQ

    private var equalizerHeroCard: some View {
        Button {
            showEqualizerSheet = true
        } label: {
            SettingsHeroVisualCard(
                icon: "slider.horizontal.3",
                tint: AppTheme.accentPrimary,
                title: "均衡器与 AutoEQ",
                pillText: eqPillText,
                pillActive: env.equalizerSettings.isEffectivelyActive,
                showsChevron: true
            ) {
                PlanDMiniEQWaveVisual(
                    gainsDB: activeEQCurveGains,
                    isActive: env.equalizerSettings.isEffectivelyActive
                )
            }
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - 2x2 Bento Grid (Quality Menu + 3 Core Toggles)

    private var coreAudioBentoGrid: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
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
                SettingsBentoSquareCard(
                    icon: "hifispeaker.fill",
                    tint: AppTheme.accentLavender,
                    title: "默认在线音质",
                    pillText: env.playerService.preferredQuality.displayName,
                    minHeight: 110,
                    trailingSymbol: "chevron.up.chevron.down"
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

            SettingsBentoToggleTile(
                icon: "speaker.wave.2.fill",
                tint: AppTheme.accentPrimary,
                title: "多应用混音",
                isOn: Binding(
                    get: { env.allowMixWithOtherApps },
                    set: { env.allowMixWithOtherApps = $0 }
                )
            )

            SettingsBentoToggleTile(
                icon: "arrow.down.circle.fill",
                tint: AppTheme.accentMint,
                title: "边听边存",
                isOn: Binding(
                    get: { env.cacheWhilePlayingEnabled },
                    set: { env.cacheWhilePlayingEnabled = $0 }
                )
            )

            SettingsBentoToggleTile(
                icon: "infinity.circle.fill",
                tint: AppTheme.accentSecondary,
                title: "无缝播放",
                isOn: Binding(
                    get: { env.gaplessPlaybackEnabled && env.crossfadeDuration <= 0 },
                    set: { enabled in
                        env.gaplessPlaybackEnabled = enabled
                        if enabled { env.nextTrackPreloadEnabled = true }
                    }
                )
            )
        }
    }

    // MARK: - Stratified Acoustic Lab Entry

    private var acousticLabStripCard: some View {
        NavigationLink {
            SettingsAcousticLabView()
        } label: {
            SettingsTagPillStripCard(
                icon: "waveform.badge.magnifyingglass",
                tint: .indigo,
                title: "发烧声学实验室",
                tags: ["PEQ", "IR 卷积", "DSD", "4 轨分轨"],
                badgeText: "8 项引擎"
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - Compact Collapsible Drawer: More Playback Behavior

    private var morePlaybackBehaviorDrawer: some View {
        CollapsibleSettingsDrawer(
            icon: "gearshape.2.fill",
            tint: AppTheme.accentPrimary,
            title: "更多播放行为",
            pillText: "9 项"
        ) {
            Toggle(
                isOn: Binding(
                    get: { env.playerService.preferExternalResolvers },
                    set: { newValue in
                        env.playerService.preferExternalResolvers = newValue
                        env.downloadManager.preferExternalResolvers = newValue
                    }
                )
            ) {
                Text("优先使用独立解析源（LX / QT）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack {
                Text("切歌淡入淡出")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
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
                    get: { env.nextTrackPreloadEnabled },
                    set: { env.nextTrackPreloadEnabled = $0 }
                )
            ) {
                Text("下一首智能预加载")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.spectrumVisualizerEnabled },
                    set: { env.spectrumVisualizerEnabled = $0 }
                )
            ) {
                Text("实时音频频谱可视化")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack {
                Text("长音频自动断点阈值")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer(minLength: 6)
                Menu {
                    ForEach([5, 10, 15, 30, 60], id: \.self) { minutes in
                        let seconds = TimeInterval(minutes * 60)
                        Button {
                            env.longAudioBookmarkStore.autoThresholdSeconds = seconds
                        } label: {
                            if longAudioThresholdMinutes == minutes {
                                Label("\(minutes) 分钟", systemImage: "checkmark")
                            } else {
                                Text("\(minutes) 分钟")
                            }
                        }
                    }
                } label: {
                    SettingsCompactPill(text: "\(longAudioThresholdMinutes) 分钟", tint: AppTheme.accentPrimary)
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.shakeToSkipEnabled },
                    set: { env.shakeToSkipEnabled = $0 }
                )
            ) {
                Text("摇一摇切歌")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(AppTheme.accentPrimary)

            Divider().overlay(AppTheme.surfaceSubtle)

            Toggle(
                isOn: Binding(
                    get: { env.keepScreenAwakeOnNowPlaying },
                    set: { env.keepScreenAwakeOnNowPlaying = $0 }
                )
            ) {
                Text("播放页 / 歌词页防息屏常亮")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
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
                Text("耳机/蓝牙断开时自动暂停")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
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
                Text("连接耳机/蓝牙时自动续播")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .tint(AppTheme.accentPrimary)
        }
    }
}

// MARK: - Acoustic Lab Sub-View (2-Column Large Visual Tiles)

struct SettingsAcousticLabView: View {
    @Environment(AppEnvironment.self) private var env

    private enum LabSheet: String, Identifiable {
        case parametricEQ
        case convolverSpatial
        case hiResFormatDecoder
        case stemsMixer
        case deviceAudioProfiles
        case batchLoudness
        case smartDJCrossfade
        case pitchAndAB
        var id: String { rawValue }
    }

    @State private var activeSheet: LabSheet?

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
    }

    private var peqPillText: String {
        let eq = env.equalizerSettings
        guard eq.parametricEQEnabled else { return "参数曲线" }
        let activeCount = eq.parametricBands.filter(\.isActive).count
        return activeCount > 0 ? "\(activeCount) 频点" : "已启用"
    }

    private var convolverPillText: String {
        let store = ConvolverAndSpatialStore.shared
        if store.convolverEnabled || store.headTrackingEnabled {
            return "运行中"
        }
        return "4 套 IR"
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    labTile(
                        icon: "slider.vertical.3",
                        tint: AppTheme.accentPrimary,
                        title: "参数均衡 PEQ",
                        pillText: peqPillText,
                        pillActive: env.equalizerSettings.parametricEQEnabled,
                        sheet: .parametricEQ
                    )

                    labTile(
                        icon: "airpodspro.chargingcase.wireless.fill",
                        tint: AppTheme.accentLavender,
                        title: "IR 卷积与追踪",
                        pillText: convolverPillText,
                        pillActive: ConvolverAndSpatialStore.shared.convolverEnabled || ConvolverAndSpatialStore.shared.headTrackingEnabled,
                        sheet: .convolverSpatial
                    )

                    labTile(
                        icon: "waveform.badge.magnifyingglass",
                        tint: AppTheme.accentMint,
                        title: "DSD 软解内核",
                        pillText: LosslessDecoderConfigStore.shared.dsdOutputSampleRate.shortLabel,
                        sheet: .hiResFormatDecoder
                    )

                    labTile(
                        icon: "slider.horizontal.below.square.and.square.filled",
                        tint: AppTheme.accentRose,
                        title: "4 轨 AI 分轨",
                        pillText: StemsConfigurationStore.shared.backendMode.shortLabel,
                        sheet: .stemsMixer
                    )

                    labTile(
                        icon: "headphones.circle.fill",
                        tint: .indigo,
                        title: "分设备配置",
                        pillText: "路由预设",
                        sheet: .deviceAudioProfiles
                    )

                    labTile(
                        icon: "dial.medium.fill",
                        tint: .orange,
                        title: "批量 LUFS",
                        pillText: "响度平衡",
                        sheet: .batchLoudness
                    )

                    labTile(
                        icon: "dial.high.fill",
                        tint: AppTheme.accentSecondary,
                        title: "智能 DJ 混音",
                        pillText: "BPM 衔接",
                        sheet: .smartDJCrossfade
                    )

                    labTile(
                        icon: "tuningfork",
                        tint: AppTheme.accentRose,
                        title: "升降调与 A-B",
                        pillText: "移调复读",
                        sheet: .pitchAndAB
                    )
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("发烧声学实验室")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .parametricEQ:
                    ParametricEQEditorSheet()
                case .convolverSpatial:
                    ConvolverAndSpatialSheet()
                case .hiResFormatDecoder:
                    HiResFormatDecoderSheet()
                case .stemsMixer:
                    StemsMixerSheet()
                case .deviceAudioProfiles:
                    DeviceAudioProfileSheet()
                case .batchLoudness:
                    BatchLoudnessScannerSheet()
                case .smartDJCrossfade:
                    SmartDJCrossfadeSheet()
                case .pitchAndAB:
                    PitchAndABControlSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func labTile(
        icon: String,
        tint: Color,
        title: String,
        pillText: String,
        pillActive: Bool = true,
        sheet: LabSheet
    ) -> some View {
        Button {
            activeSheet = sheet
        } label: {
            SettingsBentoSquareCard(
                icon: icon,
                tint: tint,
                title: title,
                pillText: pillText,
                pillActive: pillActive,
                minHeight: 124
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }
}

// MARK: - Shared Settings Components (Preserved for Sibling Category Views)

enum SettingsFormatters {
    static func formatByteSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct SettingsFeatureRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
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
}

struct SettingsFeedbackBanner: View {
    let isLoading: Bool
    var loadingText: String = "正在处理..."
    let message: String?
    let onDismiss: () -> Void

    var body: some View {
        if isLoading || message != nil {
            VStack(spacing: 8) {
                if isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(AppTheme.accentPrimary)
                        Text(loadingText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                    }
                    .padding(12)
                    .glassCard(cornerRadius: 16)
                }
                if let message {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(AppTheme.accentPrimary)
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.textPrimary)
                        Spacer()
                        Button(action: onDismiss) {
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
