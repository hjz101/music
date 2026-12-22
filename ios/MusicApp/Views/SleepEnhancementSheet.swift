import MusicCore
import SwiftUI
import UIKit

struct SleepEnhancementSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var controller: SleepEnhancementController
    @State private var customTrackCount: Int = 3

    private let trackPresets = [1, 2, 3, 5, 10]
    private let timePresets: [(String, SleepTimerMode)] = [
        ("15 分钟", .countdown(15 * 60)),
        ("30 分钟", .countdown(30 * 60)),
        ("45 分钟", .countdown(45 * 60)),
        ("60 分钟", .countdown(60 * 60)),
        ("播完本首", .endOfTrack)
    ]

    init(controller: SleepEnhancementController = .shared) {
        self._controller = State(initialValue: controller)
    }

    var body: some View {
        let player = env.playerService
        let inPreWarning = controller.isInPreWarningWindow(
            sleepTimerMode: player.sleepTimerMode,
            sleepTimerRemaining: player.sleepTimerRemaining,
            currentTrackTime: player.currentTime,
            currentTrackDuration: player.duration
        )

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: player.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if controller.isTrackCountdownActive || player.sleepTimerMode.isActive {
                        Section("当前助眠状态") {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label(activeSummary(player: player), systemImage: "moon.zzz.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.accentPrimary)
                                    Spacer()
                                    if inPreWarning {
                                        Text("摇一摇续期窗口")
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(AppTheme.accentMint.opacity(0.22), in: Capsule())
                                            .foregroundStyle(AppTheme.accentMint)
                                    }
                                }

                                HStack(spacing: 10) {
                                    if controller.isTrackCountdownActive {
                                        Button("+\(controller.shakeExtendTracks) 首") {
                                            controller.extendTrackCountdown(by: controller.shakeExtendTracks)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(AppTheme.accentPrimary)
                                    } else if case .countdown = player.sleepTimerMode {
                                        Button("+\(controller.shakeExtendMinutes) 分钟") {
                                            player.extendSleepTimer(by: TimeInterval(controller.shakeExtendMinutes * 60))
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(AppTheme.accentPrimary)
                                    }

                                    Spacer()

                                    Button("取消睡眠定时", role: .destructive) {
                                        controller.cancelTrackCountdown()
                                        player.cancelSleepTimer()
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    if let notice = controller.lastExtensionNotice {
                        Section {
                            HStack {
                                Image(systemName: "iphone.radiowaves.left.and.right")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text(notice)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button("清除") { controller.clearExtensionNotice() }
                                    .font(.caption)
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(trackPresets, id: \.self) { count in
                                    let isSelected = controller.remainingTracksCount == count && controller.isTrackCountdownActive
                                    Button {
                                        player.cancelSleepTimer()
                                        controller.startTrackCountdown(tracks: count)
                                        customTrackCount = count
                                    } label: {
                                        Text("播完 \(count) 首")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(
                                                isSelected ? AppTheme.accentPrimary : AppTheme.surfacePill,
                                                in: Capsule()
                                            )
                                            .foregroundStyle(isSelected ? .white : AppTheme.textPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        HStack {
                            Stepper("自定义曲目数：\(customTrackCount) 首", value: $customTrackCount, in: 1...30)
                                .font(.subheadline)
                            Button("启用") {
                                player.cancelSleepTimer()
                                controller.startTrackCountdown(tracks: customTrackCount)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)
                            .controlSize(.small)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    } header: {
                        Text("按曲目数停止（播完 N 首后暂停）")
                    } footer: {
                        Text("完整播完最后 1 首歌曲后平滑暂停，不再切入下一曲。")
                    }

                    Section("按时间定时关闭") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(timePresets, id: \.0) { title, mode in
                                    Button {
                                        controller.cancelTrackCountdown()
                                        player.setSleepTimer(mode)
                                    } label: {
                                        Text(title)
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(AppTheme.surfacePill, in: Capsule())
                                            .foregroundStyle(AppTheme.textPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle(isOn: Binding(
                            get: { env.sleepTimerFadeOutEnabled },
                            set: { env.sleepTimerFadeOutEnabled = $0 }
                        )) {
                            Text("结束前 15 秒渐弱淡出")
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle(isOn: Binding(
                            get: { env.sleepTimerFinishCurrentTrack },
                            set: { env.sleepTimerFinishCurrentTrack = $0 }
                        )) {
                            Text("倒计时结束后播完本首再停")
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section {
                        Toggle(isOn: Binding(
                            get: { controller.shakeToExtendEnabled },
                            set: { controller.shakeToExtendEnabled = $0 }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("闭眼摇一摇续期")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("音乐渐弱预警时轻摇手机，无需解锁即可延长播放")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        if controller.shakeToExtendEnabled {
                            Picker("渐弱预警窗口", selection: Binding(
                                get: { Int(controller.preWarningWindowSeconds) },
                                set: { controller.preWarningWindowSeconds = TimeInterval($0) }
                            )) {
                                Text("最后 15 秒").tag(15)
                                Text("最后 30 秒").tag(30)
                                Text("最后 45 秒").tag(45)
                                Text("最后 60 秒").tag(60)
                            }
                            .listRowBackground(AppTheme.surfaceRow)

                            Picker("按时间模式续期", selection: Binding(
                                get: { controller.shakeExtendMinutes },
                                set: { controller.shakeExtendMinutes = $0 }
                            )) {
                                Text("+5 分钟").tag(5)
                                Text("+10 分钟").tag(10)
                                Text("+15 分钟").tag(15)
                                Text("+20 分钟").tag(20)
                            }
                            .listRowBackground(AppTheme.surfaceRow)

                            Picker("按曲目模式续期", selection: Binding(
                                get: { controller.shakeExtendTracks },
                                set: { controller.shakeExtendTracks = $0 }
                            )) {
                                Text("+1 首").tag(1)
                                Text("+2 首").tag(2)
                                Text("+3 首").tag(3)
                                Text("+5 首").tag(5)
                            }
                            .listRowBackground(AppTheme.surfaceRow)

                            Button {
                                let outcome = controller.handleShake(player: player, requirePreWarningWindow: false)
                                switch outcome {
                                case .extendedTime, .extendedTracks:
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                case .ignored:
                                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                }
                            } label: {
                                Label("立即测试摇一摇续期反馈", systemImage: "iphone.gen3.radiowaves.left.and.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            .disabled(!controller.isTrackCountdownActive && !player.sleepTimerMode.isActive)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    } header: {
                        Text("防误触闭眼续期")
                    } footer: {
                        Text("仅在临近停止的渐弱预警窗口内响应摇一摇，避免日常翻身或放入口袋误触发。")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("睡眠定时增强")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func activeSummary(player: AudioPlayerService) -> String {
        if case .active(let remaining, let initial) = controller.trackCountdown {
            return "按曲目停止：剩余 \(remaining) / \(initial) 首"
        }
        switch player.sleepTimerMode {
        case .off:
            return "未开启"
        case .endOfTrack:
            return "播完当前歌曲后暂停"
        case .countdown:
            let secs = max(0, Int(ceil(player.sleepTimerRemaining ?? 0)))
            return String(format: "倒计时剩余 %d:%02d", secs / 60, secs % 60)
        }
    }
}
