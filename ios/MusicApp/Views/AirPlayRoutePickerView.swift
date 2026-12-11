import AVKit
import MusicCore
import SwiftUI
import UIKit

struct AirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = UIColor(red: 0.45, green: 0.48, blue: 0.96, alpha: 1)

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        if uiView.tintColor != tintColor {
            uiView.tintColor = tintColor
        }
        if uiView.activeTintColor != activeTintColor {
            uiView.activeTintColor = activeTintColor
        }
    }
}

struct SleepTimerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    private let presets: [(String, SleepTimerMode)] = [
        ("5 分钟后暂停", .countdown(5 * 60)),
        ("15 分钟后暂停", .countdown(15 * 60)),
        ("30 分钟后暂停", .countdown(30 * 60)),
        ("45 分钟后暂停", .countdown(45 * 60)),
        ("60 分钟后暂停", .countdown(60 * 60)),
        ("播完当前歌曲暂停", .endOfTrack)
    ]

    var body: some View {
        let player = env.playerService
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if player.sleepTimerMode.isActive {
                        Section {
                            HStack {
                                Label(activeSummary(player: player), systemImage: "moon.zzz.fill")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                Spacer()
                                if case .countdown = player.sleepTimerMode {
                                    Button("+10分") {
                                        player.extendSleepTimer(by: 10 * 60)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .padding(.trailing, 8)
                                }
                                Button("取消定时", role: .destructive) {
                                    player.cancelSleepTimer()
                                    dismiss()
                                }
                                .font(.caption.weight(.semibold))
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("结束方式") {
                        Toggle(
                            isOn: Binding(
                                get: { env.sleepTimerFadeOutEnabled },
                                set: { env.sleepTimerFadeOutEnabled = $0 }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("结束前 15 秒渐弱淡出")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("音量平滑渐弱后暂停，避免突兀静音")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle(
                            isOn: Binding(
                                get: { env.sleepTimerFinishCurrentTrack },
                                set: { env.sleepTimerFinishCurrentTrack = $0 }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("倒计时结束后播完本首再停")
                                    .foregroundStyle(AppTheme.textPrimary)
                                Text("到点后自动转为播完当前歌曲暂停")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("选择定时") {
                        ForEach(presets, id: \.0) { title, mode in
                            Button {
                                player.setSleepTimer(mode)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(title)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Spacer()
                                    if isSelected(mode, current: player.sleepTimerMode) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(AppTheme.accentPrimary)
                                            .fontWeight(.semibold)
                                    }
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("定时关闭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func isSelected(_ candidate: SleepTimerMode, current: SleepTimerMode) -> Bool {
        switch (candidate, current) {
        case (.endOfTrack, .endOfTrack):
            return true
        case (.countdown(let a), .countdown(let b)):
            return abs(a - b) < 1
        default:
            return false
        }
    }

    private func activeSummary(player: AudioPlayerService) -> String {
        switch player.sleepTimerMode {
        case .off:
            return "未开启"
        case .endOfTrack:
            return "播完当前歌曲后暂停"
        case .countdown:
            let secs = max(0, Int(ceil(player.sleepTimerRemaining ?? 0)))
            return String(format: "剩余 %d:%02d", secs / 60, secs % 60)
        }
    }
}
