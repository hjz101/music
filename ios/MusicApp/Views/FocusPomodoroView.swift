import MusicCore
import SwiftUI

struct FocusPomodoroView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var showSettingsSheet = false
    @State private var cachedQuickPlaylists: [(id: String, name: String, tracks: [Track])] = []

    var body: some View {
        let pomo = env.pomodoroManager
        let accent: Color = pomo.phase == .focus ? AppTheme.accentPrimary : AppTheme.accentMint

        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.16)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 24) {
                    // Circular countdown ring
                    ZStack {
                        Circle()
                            .stroke(AppTheme.surfaceRowActive, lineWidth: 14)

                        Circle()
                            .trim(from: 0, to: pomo.progress)
                            .stroke(
                                accent,
                                style: StrokeStyle(lineWidth: 14, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.35), value: pomo.progress)

                        VStack(spacing: 8) {
                            Text(pomo.phase.displayName)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(accent.opacity(0.16), in: Capsule())
                                .foregroundStyle(accent)

                            Text(formatClock(pomo.remainingSeconds))
                                .font(.system(size: 46, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(AppTheme.textPrimary)

                            Text("今日已完成 \(pomo.completedFocusCyclesToday) 个番茄 · \(pomo.completedFocusMinutesToday) 分钟")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .frame(width: 248, height: 248)
                    .padding(.top, 16)

                    // Primary Controls
                    HStack(spacing: 16) {
                        Button {
                            pomo.resetCurrentPhase()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.title3.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .glassCard(cornerRadius: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("重置当前阶段")

                        Button {
                            pomo.toggleStartPause()
                        } label: {
                            Label(
                                pomo.isRunning ? "暂停专注" : (pomo.phase == .focus ? "开始专注" : "开始休息"),
                                systemImage: pomo.isRunning ? "pause.fill" : "play.fill"
                            )
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 15)
                            .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            pomo.skipToNextPhase()
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.title3.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .glassCard(cornerRadius: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("跳过当前阶段")
                    }

                    // Linked Playback Status Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("专注背景音乐", systemImage: "music.note")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text(pomo.config.autoPauseMusicOnBreak ? "休息自动暂停" : "休息保持播放")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        if let current = env.playerService.currentTrack {
                            HStack(spacing: 12) {
                                ArtworkView(url: current.artworkURL, seed: current.title, cornerRadius: 10, iconSize: 16)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(current.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text(current.artist)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    env.playerService.togglePlayPause()
                                } label: {
                                    Image(systemName: env.playerService.status == .playing ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            Text("当前未播放歌曲，可从下方一键启动专注歌单。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        if !cachedQuickPlaylists.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(cachedQuickPlaylists, id: \.id) { pl in
                                        Button {
                                            env.playerService.play(tracks: pl.tracks, startIndex: 0)
                                            if !pomo.isRunning && pomo.phase == .focus {
                                                pomo.start()
                                            }
                                        } label: {
                                            Label(pl.name, systemImage: "play.fill")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(AppTheme.surfaceRowActive, in: Capsule())
                                                .foregroundStyle(AppTheme.textPrimary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .glassCard(cornerRadius: 20)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 120)
            }
        }
        .navigationTitle("专注番茄钟")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("设置") { showSettingsSheet = true }
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            PomodoroConfigSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .onAppear {
            refreshQuickPlaylists()
        }
        .onChange(of: playlistsSignature) { _, _ in
            refreshQuickPlaylists()
        }
    }

    private var playlistsSignature: String {
        env.libraryStore.playlists.prefix(6)
            .map { "\($0.playlistId):\($0.updatedAt.timeIntervalSinceReferenceDate)" }
            .joined(separator: "|")
    }

    private func refreshQuickPlaylists() {
        cachedQuickPlaylists = env.libraryStore.playlists.prefix(6).compactMap { pl in
            let tracks = pl.decodedTracks()
            guard !tracks.isEmpty else { return nil }
            return (id: pl.playlistId, name: pl.name, tracks: tracks)
        }
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct PomodoroConfigSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var focusMinutes: Int = 25
    @State private var shortBreakMinutes: Int = 5
    @State private var longBreakMinutes: Int = 15
    @State private var cyclesPerLongBreak: Int = 4
    @State private var autoPauseOnBreak: Bool = true
    @State private var autoResumeOnFocus: Bool = true

    var body: some View {
        NavigationStack {
            Form {
                Section("时长设置") {
                    Stepper("专注时长：\(focusMinutes) 分钟", value: $focusMinutes, in: 5...90, step: 5)
                    Stepper("短休息：\(shortBreakMinutes) 分钟", value: $shortBreakMinutes, in: 1...30, step: 1)
                    Stepper("长休息：\(longBreakMinutes) 分钟", value: $longBreakMinutes, in: 5...45, step: 5)
                    Stepper("每 \(cyclesPerLongBreak) 轮进入长休息", value: $cyclesPerLongBreak, in: 2...8)
                }
                Section("音乐联动") {
                    Toggle("进入休息时自动暂停音乐", isOn: $autoPauseOnBreak)
                    Toggle("进入专注时自动恢复音乐", isOn: $autoResumeOnFocus)
                }
            }
            .navigationTitle("番茄钟设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        env.pomodoroManager.updateConfig(
                            PomodoroConfig(
                                focusMinutes: focusMinutes,
                                shortBreakMinutes: shortBreakMinutes,
                                longBreakMinutes: longBreakMinutes,
                                cyclesPerLongBreak: cyclesPerLongBreak,
                                autoPauseMusicOnBreak: autoPauseOnBreak,
                                autoResumeMusicOnFocus: autoResumeOnFocus
                            )
                        )
                        dismiss()
                    }
                }
            }
            .onAppear {
                let cfg = env.pomodoroManager.config
                focusMinutes = cfg.focusMinutes
                shortBreakMinutes = cfg.shortBreakMinutes
                longBreakMinutes = cfg.longBreakMinutes
                cyclesPerLongBreak = cfg.cyclesPerLongBreak
                autoPauseOnBreak = cfg.autoPauseMusicOnBreak
                autoResumeOnFocus = cfg.autoResumeMusicOnFocus
            }
        }
        .presentationDetents([.medium])
    }
}
