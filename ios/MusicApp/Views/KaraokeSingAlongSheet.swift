import SwiftUI
import AVFoundation
import MusicCore

struct KaraokeSingAlongSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var isMicActive = false
    @State private var accompanimentMode = true
    @State private var previousEQSnapshot: EqualizerSettings?
    @State private var latestSample: VocalPitchSample?
    @State private var pitchHistory: [VocalPitchSample?] = Array(repeating: nil, count: 60)
    @State private var detectedSamples: [VocalPitchSample] = []
    @State private var micError: String?

    @State private var audioEngine = AVAudioEngine()

    private var player: AudioPlayerService { env.playerService }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: player.currentTrack?.artworkURL, artworkOpacity: 0.28)

                VStack(spacing: 16) {
                    if let track = player.currentTrack {
                        HStack(spacing: 12) {
                            ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 10)
                                .frame(width: 46, height: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            GlassBadge(
                                text: accompanimentMode ? "伴奏模式" : "原唱模式",
                                tint: accompanimentMode ? AppTheme.accentMint : AppTheme.accentPrimary
                            )
                        }
                        .padding(12)
                        .glassCard(cornerRadius: 16)
                    }

                    // Live scrolling lyrics synced with playback
                    TimelineView(.periodic(from: .now, by: 0.1)) { timeline in
                        let t = player.lyricPlaybackTime(at: timeline.date)
                        karaokeLyricPanel(at: t)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .glassCard(cornerRadius: 20)

                    // Real-time pitch curve canvas
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("实时人声音高曲线", systemImage: "mic.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isMicActive ? AppTheme.accentMint : AppTheme.textSecondary)
                            Spacer()
                            if let sample = latestSample {
                                Text("\(sample.noteName) · \(Int(sample.frequencyHz))Hz · \(String(format: "%+.0f¢", sample.centsOffset))")
                                    .font(.caption.monospacedDigit().weight(.bold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            } else {
                                Text(isMicActive ? "请对着麦克风哼唱…" : "未开启麦克风")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textTertiary)
                            }
                        }

                        PitchCurveCanvas(history: pitchHistory)
                            .frame(height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
                            )

                        HStack {
                            Text("音准稳定度：\(KaraokePitchEstimator.stabilityScore(for: detectedSamples)) 分")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Text("已捕捉 \(detectedSamples.count) 个有效乐音")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .padding(14)
                    .glassCard(cornerRadius: 20)

                    if let micError {
                        Text(micError)
                            .font(.caption)
                            .foregroundStyle(AppTheme.accentRose)
                    }

                    // Bottom controls
                    HStack(spacing: 12) {
                        Button {
                            accompanimentMode.toggle()
                            applyVocalRemoval(accompanimentMode)
                        } label: {
                            Label(accompanimentMode ? "切回原唱" : "开启伴奏", systemImage: accompanimentMode ? "person.wave.2" : "music.mic")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.status == .playing ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .frame(width: 52, height: 44)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            if isMicActive {
                                stopMic()
                            } else {
                                startMic()
                            }
                        } label: {
                            Label(isMicActive ? "停麦" : "开麦跟唱", systemImage: isMicActive ? "mic.slash.fill" : "mic.fill")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                        .tint(isMicActive ? AppTheme.accentRose : AppTheme.accentMint)
                    }
                }
                .padding(18)
            }
            .navigationTitle("伴奏跟唱 · K 歌模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("退出") { dismiss() }
                }
            }
            .onAppear {
                previousEQSnapshot = env.equalizerSettings
                applyVocalRemoval(true)
            }
            .onDisappear {
                stopMic()
                if let prev = previousEQSnapshot {
                    env.equalizerSettings = prev
                }
            }
        }
    }

    @ViewBuilder
    private func karaokeLyricPanel(at time: TimeInterval) -> some View {
        if let doc = player.lyrics, !doc.lines.isEmpty {
            let activeIdx = doc.activeLineIndex(at: time) ?? 0
            VStack(spacing: 10) {
                if doc.lines.indices.contains(activeIdx - 1) {
                    Text(doc.lines[activeIdx - 1].text)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(1)
                }
                if doc.lines.indices.contains(activeIdx) {
                    Text(doc.lines[activeIdx].text)
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.accentPrimary)
                        .multilineTextAlignment(.center)
                }
                if doc.lines.indices.contains(activeIdx + 1) {
                    Text(doc.lines[activeIdx + 1].text)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 92)
        } else {
            Text("暂无同步歌词，可直接跟着伴奏自由哼唱")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(minHeight: 72)
        }
    }

    private func applyVocalRemoval(_ enabled: Bool) {
        var next = env.equalizerSettings
        next.vocalRemovalEnabled = enabled
        if enabled {
            next.vocalBoostEnabled = false
            next.isEnabled = true
        }
        env.equalizerSettings = next
    }

    private func startMic() {
        micError = nil
        Task {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard granted else {
                micError = "请在系统设置中允许「欣然」使用麦克风以显示实时音高曲线"
                return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
                try session.setActive(true)

                let input = audioEngine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0 else {
                    micError = "当前设备无法采集麦克风音频"
                    return
                }
                input.removeTap(onBus: 0)
                let sr = format.sampleRate
                input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
                    guard let ch = buffer.floatChannelData?[0] else { return }
                    let count = Int(buffer.frameLength)
                    let samples = Array(UnsafeBufferPointer(start: ch, count: count))
                    let sample = KaraokePitchEstimator.estimate(samples: samples, sampleRate: sr)
                    Task { @MainActor in
                        self.latestSample = sample
                        self.pitchHistory.append(sample)
                        if self.pitchHistory.count > 60 {
                            self.pitchHistory.removeFirst(self.pitchHistory.count - 60)
                        }
                        if let sample {
                            self.detectedSamples.append(sample)
                            if self.detectedSamples.count > 300 {
                                self.detectedSamples.removeFirst(self.detectedSamples.count - 300)
                            }
                        }
                    }
                }
                try audioEngine.start()
                isMicActive = true
            } catch {
                micError = "麦克风启动失败：\(error.localizedDescription)"
            }
        }
    }

    private func stopMic() {
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        isMicActive = false
    }
}

private struct PitchCurveCanvas: View {
    let history: [VocalPitchSample?]

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.28)))

            // Horizontal pitch guide lines (C3=48, C4=60, C5=72)
            let minMidi = 44.0
            let maxMidi = 78.0
            for guide in [48.0, 60.0, 72.0] {
                let y = size.height * CGFloat(1.0 - (guide - minMidi) / (maxMidi - minMidi))
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(Color.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }

            let stepX = size.width / CGFloat(max(1, history.count - 1))
            var path = Path()
            var isPenDown = false

            for (idx, item) in history.enumerated() {
                guard let sample = item else {
                    isPenDown = false
                    continue
                }
                let x = CGFloat(idx) * stepX
                let norm = max(0.0, min(1.0, (sample.midiNote - minMidi) / (maxMidi - minMidi)))
                let y = size.height * CGFloat(1.0 - norm)
                if !isPenDown {
                    path.move(to: CGPoint(x: x, y: y))
                    isPenDown = true
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                let dotRect = CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5)
                let inTune = abs(sample.centsOffset) <= 25
                ctx.fill(Path(ellipseIn: dotRect), with: .color(inTune ? AppTheme.accentMint : Color.orange))
            }

            ctx.stroke(path, with: .color(AppTheme.accentPrimary), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
    }
}
