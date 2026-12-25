import MusicCore
import SwiftUI

struct SettingsHardwareToolsCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case sleepTimer
        case musicAlarm
        case ambientMixer
        case nfcVinyl
        case playerGestures
        case lanWebRemote
        case lanHandoff
        case syncRoom
        case autoQueueRadio
        case urlAutomation
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var showBedsideClockCover = false
    @State private var feedbackMessage: String?

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    sleepAndAmbienceCard

                    hardwareAndMultiDeviceCard

                    automationAndRadioCard

                    networkAndSpotlightCard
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
        .navigationTitle("硬件与效率")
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
                case .nfcVinyl:
                    NFCVinylSheet()
                case .playerGestures:
                    PlayerGestureSettingsSheet(store: env.playerGestureConfigStore)
                case .lanWebRemote:
                    LANWebRemoteSheet(server: env.lanWebRemoteServer)
                case .lanHandoff:
                    LANDeviceHandoffSheet()
                case .syncRoom:
                    SyncRoomSheet()
                case .autoQueueRadio:
                    AutoQueueRadioSheet()
                case .urlAutomation:
                    URLSchemeAutomationSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    // MARK: - Sleep, Alarm & Ambience

    private var sleepAndAmbienceCard: some View {
        VStack(spacing: 14) {
            SettingsSleepTimerRow {
                activeSheet = .sleepTimer
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "moon.stars",
                tint: AppTheme.accentLavender,
                title: "睡眠曲目倒计时与摇一摇续期",
                subtitle: "播完 N 首停止 + 渐弱预警期闭眼摇一摇续期"
            ) {
                activeSheet = .sleepTimer
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "alarm",
                tint: AppTheme.accentRose,
                title: "音乐闹钟与起床渐变",
                subtitle: "定时唤醒、渐强音量曲线与床头待机模式"
            ) {
                activeSheet = .musicAlarm
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "clock.badge.checkmark",
                tint: AppTheme.accentLavender,
                title: "床头黑胶时钟（StandBy）",
                subtitle: "横屏大时钟、旋转黑胶唱片、OLED 防烧屏漂移与护眼红光"
            ) {
                showBedsideClockCover = true
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "waveform.circle",
                tint: AppTheme.accentMint,
                title: "环境混音与节拍触觉",
                subtitle: "5 层实时程序化雨声/壁炉/海浪白噪音 + CoreHaptics 节拍反馈"
            ) {
                activeSheet = .ambientMixer
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Hardware, Gestures & Multi-Device Control

    private var hardwareAndMultiDeviceCard: some View {
        VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "wave.3.right.circle",
                tint: AppTheme.accentSecondary,
                title: "NFC 黑胶贴纸与二维码卡",
                subtitle: "读写 NTAG215 实体黑胶贴纸，生成可打印黑胶二维码卡"
            ) {
                activeSheet = .nfcVinyl
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "hand.tap",
                tint: AppTheme.accentSecondary,
                title: "播放页手势自定义",
                subtitle: "左右双击快退/快进、封面双击动作与边缘亮度/音量滑动"
            ) {
                activeSheet = .playerGestures
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "tv.and.mediabox",
                tint: AppTheme.accentMint,
                title: "局域网网页遥控与大屏歌词",
                subtitle: env.lanWebRemoteServer.isRunning
                    ? "服务运行中 · 浏览器随时遥控与查看大屏歌词"
                    : "同 Wi-Fi 下电脑/平板/电视浏览器遥控播放与同步大屏歌词"
            ) {
                activeSheet = .lanWebRemote
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "laptopcomputer.and.iphone",
                tint: AppTheme.accentPrimary,
                title: "iPhone ↔ Mac 局域网接力控制",
                subtitle: "自动发现局域网 Mac 菜单栏端，带进度一键接力与互控"
            ) {
                activeSheet = .lanHandoff
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "person.2.wave.2.fill",
                tint: AppTheme.accentMint,
                title: "一起听房间（Sync Room）",
                subtitle: env.syncRoomService.isActive
                    ? "已加入 #\(env.syncRoomService.roomCode)（\(env.syncRoomService.connectedPeerNames.count + 1) 人）"
                    : "同 Wi-Fi / 近场蓝牙零配置同步听歌，支持自定义异地中继"
            ) {
                activeSheet = .syncRoom
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Auto-Queue Radio & Automation

    private var automationAndRadioCard: some View {
        VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "infinity",
                tint: AppTheme.accentRose,
                title: "相似曲风无限续播（Auto-Queue）",
                subtitle: "队列播完后按声学情绪与 BPM 自动续排匹配歌曲"
            ) {
                activeSheet = .autoQueueRadio
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "link.badge.plus",
                tint: AppTheme.accentMint,
                title: "URL Scheme 与捷径自动化",
                subtitle: "一键复制 xinran:// 搜歌、播直链、导歌单、装音源链接"
            ) {
                activeSheet = .urlAutomation
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - System Network & Spotlight

    private var networkAndSpotlightCard: some View {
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
        .padding(14)
        .glassCard(cornerRadius: 22)
    }
}

/// Isolated sleep-timer row so per-second countdown ticks only redraw this single row.
struct SettingsSleepTimerRow: View {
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
