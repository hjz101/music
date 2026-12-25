import MusicCore
import SwiftUI

struct SettingsHardwareToolsCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case sleepTimer
        case musicAlarm
        case ambientMixer
        case autoQueueRadio
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var showBedsideClockCover = false
    @State private var feedbackMessage: String?

    private var gridColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]
    }

    private var activeAlarmsCount: Int {
        env.musicAlarmStore.schedules.filter(\.isEnabled).count
    }

    private var multiDeviceBadge: String? {
        if env.syncRoomService.isActive {
            return "一起听中"
        }
        if env.lanWebRemoteServer.isRunning {
            return "遥控运行"
        }
        return nil
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    topSleepAndClockRow

                    multiDeviceHubCard

                    ambienceAndInteractionRow

                    alarmAndRadioRow

                    networkAndSystemDrawer
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(isLoading: false, message: feedbackMessage) {
                    feedbackMessage = nil
                }
            }
        }
        .navigationTitle("硬件与实验室")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $showBedsideClockCover) {
            BedsideVinylClockView()
                .environment(env)
                .preferredColorScheme(.dark)
                .tint(AppTheme.accentInk)
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .sleepTimer:
                    SleepEnhancementSheet()
                case .musicAlarm:
                    MusicAlarmSheet(store: env.musicAlarmStore)
                case .ambientMixer:
                    AmbientMixerSheet()
                case .autoQueueRadio:
                    AutoQueueRadioSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Top 2-Column Large Visual Tiles (Sleep Timer + Bedside Vinyl Clock)

    private var topSleepAndClockRow: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            SettingsSleepTimerBentoTile {
                activeSheet = .sleepTimer
            }

            Button {
                showBedsideClockCover = true
            } label: {
                SettingsBentoSquareCard(
                    icon: "clock.badge.checkmark.fill",
                    tint: .orange,
                    title: "床头黑胶钟",
                    pillText: "StandBy",
                    minHeight: 128
                )
            }
            .buttonStyle(TactileScaleButtonStyle())
        }
    }

    // MARK: - Middle Full-Width Tag Strip Card (Multi-Device Hub)

    private var multiDeviceHubCard: some View {
        NavigationLink {
            SettingsMultiDeviceHubView()
        } label: {
            SettingsTagPillStripCard(
                icon: "laptopcomputer.and.iphone",
                tint: AppTheme.accentPrimary,
                title: "多端互联与遥控",
                tags: ["Mac 接力", "网页遥控", "一起听"],
                badgeText: multiDeviceBadge
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }

    // MARK: - Bottom 2-Column Large Visual Tiles (Ambient Noise + Gestures & NFC)

    private var ambienceAndInteractionRow: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            Button {
                activeSheet = .ambientMixer
            } label: {
                SettingsBentoSquareCard(
                    icon: "waveform.circle.fill",
                    tint: AppTheme.accentMint,
                    title: "环境白噪音",
                    pillText: "5 层混音",
                    minHeight: 116
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

            NavigationLink {
                SettingsInteractionAutomationView()
            } label: {
                SettingsBentoSquareCard(
                    icon: "hand.tap.fill",
                    tint: AppTheme.accentRose,
                    title: "手势与 NFC",
                    pillText: "自定义",
                    minHeight: 116
                )
            }
            .buttonStyle(TactileScaleButtonStyle())
        }
    }

    // MARK: - Second 2-Column Row (Music Alarm + Auto-Queue Radio)

    private var alarmAndRadioRow: some View {
        LazyVGrid(columns: gridColumns, spacing: 14) {
            Button {
                activeSheet = .musicAlarm
            } label: {
                SettingsBentoSquareCard(
                    icon: "alarm.fill",
                    tint: .orange,
                    title: "音乐闹钟",
                    pillText: activeAlarmsCount > 0 ? "\(activeAlarmsCount) 个已开" : "渐强唤醒",
                    pillActive: activeAlarmsCount > 0,
                    minHeight: 108
                )
            }
            .buttonStyle(TactileScaleButtonStyle())

            Button {
                activeSheet = .autoQueueRadio
            } label: {
                SettingsBentoSquareCard(
                    icon: "infinity",
                    tint: AppTheme.accentSecondary,
                    title: "相似曲风续播",
                    pillText: AutoQueueRadioStore.shared.isEnabled ? "已开启" : "无限电台",
                    pillActive: AutoQueueRadioStore.shared.isEnabled,
                    minHeight: 108
                )
            }
            .buttonStyle(TactileScaleButtonStyle())
        }
    }

    // MARK: - Compact Collapsible Drawer: Network & System

    private var networkAndSystemDrawer: some View {
        let networkPill = !env.networkMonitor.isConnected
            ? "离线"
            : (env.networkMonitor.isCellular ? "蜂窝" : "Wi-Fi")

        return CollapsibleSettingsDrawer(
            icon: "antenna.radiowaves.left.and.right",
            tint: AppTheme.accentMint,
            title: "网络与系统",
            pillText: networkPill
        ) {
            HStack {
                HStack(spacing: 6) {
                    Text("蜂窝音质上限")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    GlassBadge(
                        text: networkPill,
                        tint: env.networkMonitor.isCellular ? .orange : AppTheme.accentMint
                    )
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
                    SettingsCompactPill(
                        text: env.dataSaverSettings.cellularQualityCap?.displayName ?? "不限制",
                        tint: AppTheme.accentPrimary
                    )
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
                Text("仅 Wi-Fi 离线下载")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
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
                    Text("Spotlight 桌面全局搜索")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .tint(AppTheme.accentPrimary)

                if env.spotlightIndexer.isEnabled {
                    HStack {
                        Text(
                            !env.spotlightIndexer.isIndexingAvailable
                                ? "设备不支持索引"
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
                                    feedbackMessage = "Spotlight 索引已更新（共 \(env.spotlightIndexer.lastIndexedCount) 项）。"
                                } else {
                                    feedbackMessage = "Spotlight 索引更新失败：\(env.spotlightIndexer.lastErrorMessage ?? "设备不支持索引")"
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
        }
    }
}

// MARK: - Multi-Device Hub Sub-View

struct SettingsMultiDeviceHubView: View {
    @Environment(AppEnvironment.self) private var env

    private enum HubSheet: String, Identifiable {
        case lanHandoff
        case lanWebRemote
        case syncRoom
        var id: String { rawValue }
    }

    @State private var activeSheet: HubSheet?

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 16) {
                    Button {
                        activeSheet = .lanHandoff
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "laptopcomputer.and.iphone",
                            tint: AppTheme.accentPrimary,
                            title: "Mac 局域网接力",
                            pillText: "进度互控",
                            showsChevron: true
                        ) {
                            PlanDMiniDevicesClusterVisual()
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        activeSheet = .lanWebRemote
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "tv.and.mediabox",
                            tint: AppTheme.accentMint,
                            title: "局域网网页遥控",
                            pillText: env.lanWebRemoteServer.isRunning ? "运行中" : "大屏歌词",
                            pillActive: env.lanWebRemoteServer.isRunning,
                            showsChevron: true
                        ) {
                            Image(systemName: "globe")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(env.lanWebRemoteServer.isRunning ? AppTheme.accentMint : AppTheme.textTertiary)
                                .frame(width: 52, height: 44)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        activeSheet = .syncRoom
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "person.2.wave.2.fill",
                            tint: AppTheme.accentLavender,
                            title: "一起听房间",
                            pillText: env.syncRoomService.isActive
                                ? "#\(env.syncRoomService.roomCode)"
                                : "近场同步",
                            pillActive: env.syncRoomService.isActive,
                            showsChevron: true
                        ) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(env.syncRoomService.isActive ? AppTheme.accentLavender : AppTheme.textTertiary)
                                .frame(width: 52, height: 44)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("多端互联与遥控")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .lanHandoff:
                    LANDeviceHandoffSheet()
                case .lanWebRemote:
                    LANWebRemoteSheet(server: env.lanWebRemoteServer)
                case .syncRoom:
                    SyncRoomSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }
}

// MARK: - Interaction & Automation Sub-View (Gestures, NFC, URL Scheme)

struct SettingsInteractionAutomationView: View {
    @Environment(AppEnvironment.self) private var env

    private enum InteractionSheet: String, Identifiable {
        case playerGestures
        case nfcVinyl
        case urlAutomation
        var id: String { rawValue }
    }

    @State private var activeSheet: InteractionSheet?

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 16) {
                    Button {
                        activeSheet = .playerGestures
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "hand.tap.fill",
                            tint: AppTheme.accentRose,
                            title: "播放页手势",
                            pillText: "自定义动作",
                            showsChevron: true
                        ) {
                            Image(systemName: "hand.draw.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(AppTheme.accentRose.opacity(0.85))
                                .frame(width: 52, height: 44)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        activeSheet = .nfcVinyl
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "wave.3.right.circle.fill",
                            tint: AppTheme.accentLavender,
                            title: "NFC 黑胶贴纸",
                            pillText: "NTAG215",
                            showsChevron: true
                        ) {
                            Image(systemName: "opticaldisc.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(AppTheme.accentLavender.opacity(0.85))
                                .frame(width: 52, height: 44)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        activeSheet = .urlAutomation
                    } label: {
                        SettingsHeroVisualCard(
                            icon: "link.badge.plus",
                            tint: AppTheme.accentMint,
                            title: "URL 与捷径",
                            pillText: "xinran://",
                            showsChevron: true
                        ) {
                            Image(systemName: "bolt.circle.fill")
                                .font(.system(size: 25, weight: .semibold))
                                .foregroundStyle(AppTheme.accentMint.opacity(0.85))
                                .frame(width: 52, height: 44)
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
        }
        .navigationTitle("手势与 NFC")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .playerGestures:
                    PlayerGestureSettingsSheet(store: env.playerGestureConfigStore)
                case .nfcVinyl:
                    NFCVinylSheet()
                case .urlAutomation:
                    URLSchemeAutomationSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }
}

// MARK: - Isolated Sleep Timer Tile (Per-Second Tick Isolation)

/// Isolated sleep-timer tile so `sleepTimerRemaining` per-second ticks only invalidate this single tile.
struct SettingsSleepTimerBentoTile: View {
    @Environment(AppEnvironment.self) private var env
    let onTap: () -> Void

    private var isActive: Bool {
        env.playerService.sleepTimerMode.isActive || env.sleepEnhancementController.isTrackCountdownActive
    }

    private var statusPillText: String {
        if env.sleepEnhancementController.isTrackCountdownActive {
            return "剩 \(env.sleepEnhancementController.remainingTracksCount) 首"
        }
        switch env.playerService.sleepTimerMode {
        case .off:
            return "未开启"
        case .endOfTrack:
            return "本曲后停"
        case .countdown:
            let rem = max(0, Int((env.playerService.sleepTimerRemaining ?? 0).rounded(.up)))
            if rem >= 3600 {
                return String(format: "%d:%02d:%02d", rem / 3600, (rem % 3600) / 60, rem % 60)
            }
            return String(format: "%02d:%02d", rem / 60, rem % 60)
        }
    }

    var body: some View {
        Button(action: onTap) {
            SettingsBentoSquareCard(
                icon: isActive ? "moon.zzz.fill" : "moon.stars.fill",
                tint: .indigo,
                title: "睡眠定时",
                pillText: statusPillText,
                pillActive: isActive,
                monospacedPill: isActive,
                minHeight: 128
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
    }
}
