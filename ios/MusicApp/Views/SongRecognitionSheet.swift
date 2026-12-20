import AVFoundation
import MusicCore
import ShazamKit
import SwiftUI

/// Live microphone song recognition powered by Apple ShazamKit, with instant
/// cross-platform search & one-tap playback of the recognized track.
struct SongRecognitionSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var recognizer = ShazamLiveRecognizer()
    @State private var matchedTracks: [Track] = []
    @State private var isSearchingMatched = false
    @State private var wasPlayingBeforeListen = false

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: recognizer.matchedArtworkURL, artworkOpacity: 0.2)

                VStack(spacing: 22) {
                    Spacer(minLength: 10)

                    pulseButton

                    VStack(spacing: 6) {
                        Text(statusHeadline)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }

                    if let title = recognizer.matchedTitle {
                        matchedResultCard(
                            title: title,
                            artist: recognizer.matchedArtist ?? "",
                            artworkURL: recognizer.matchedArtworkURL
                        )
                        .padding(.horizontal, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    Spacer()
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("听歌识曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                wasPlayingBeforeListen = (env.playerService.status == .playing)
                if wasPlayingBeforeListen {
                    env.playerService.pause()
                }
                Task { await recognizer.startListening() }
            }
            .onDisappear {
                recognizer.stopListening()
                restorePlaybackAudioSession()
                if wasPlayingBeforeListen && matchedTracks.isEmpty && env.playerService.status == .paused {
                    env.playerService.togglePlayPause()
                }
            }
            .onChange(of: recognizer.matchedTitle) { _, newTitle in
                guard let newTitle, !newTitle.isEmpty else { return }
                Task { await searchPlayableMatches(title: newTitle, artist: recognizer.matchedArtist ?? "") }
            }
        }
    }

    private var pulseButton: some View {
        Button {
            if recognizer.state == .listening {
                recognizer.stopListening()
            } else {
                matchedTracks = []
                Task { await recognizer.startListening() }
            }
        } label: {
            ZStack {
                if recognizer.state == .listening {
                    ForEach(0..<3, id: \.self) { idx in
                        Circle()
                            .stroke(AppTheme.accentPrimary.opacity(0.28 - Double(idx) * 0.08), lineWidth: 2)
                            .frame(width: 120 + CGFloat(idx) * 34 + CGFloat(recognizer.micLevel) * 28,
                                   height: 120 + CGFloat(idx) * 34 + CGFloat(recognizer.micLevel) * 28)
                            .animation(.easeOut(duration: 0.16), value: recognizer.micLevel)
                    }
                }

                Circle()
                    .fill(AppTheme.primaryGradient)
                    .frame(width: 112, height: 112)
                    .shadow(color: AppTheme.accentPrimary.opacity(0.38), radius: 20, y: 8)

                Image(systemName: recognizer.state == .listening ? "waveform" : "shazam.logo.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: recognizer.state == .listening)
            }
            .frame(width: 210, height: 210)
        }
        .buttonStyle(.plain)
    }

    private var statusHeadline: String {
        switch recognizer.state {
        case .idle: return "轻点开始识曲"
        case .listening: return "正在聆听周围音乐..."
        case .matched: return "识别成功"
        case .noMatch: return "暂未识别到歌曲"
        case .error: return "无法开启识曲"
        }
    }

    private var statusSubtitle: String {
        switch recognizer.state {
        case .idle: return "靠近音源点击按钮，自动匹配全网可播版本"
        case .listening: return "请将手机靠近正在播放的音乐（保持 5–12 秒）"
        case .matched: return "已为你自动搜索全网音源，点击即可播放"
        case .noMatch: return "请确保环境声清晰或点击上方按钮重试"
        case .error(let msg): return msg
        }
    }

    private func matchedResultCard(title: String, artist: String, artworkURL: URL?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ArtworkView(url: artworkURL, seed: title, cornerRadius: 14, iconSize: 22)
                    .frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(artist.isEmpty ? "未知歌手" : artist)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                if !matchedTracks.isEmpty {
                    Button {
                        wasPlayingBeforeListen = false
                        restorePlaybackAudioSession()
                        env.playerService.play(tracks: matchedTracks, startIndex: 0)
                        dismiss()
                    } label: {
                        Label("立即播放", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if isSearchingMatched {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在匹配可播音源...")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }

                Button {
                    let q = artist.isEmpty ? title : "\(title) \(artist)"
                    env.pendingSearchQuery = q
                    env.openSearchTab()
                    dismiss()
                } label: {
                    Label("全网搜索", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    private func searchPlayableMatches(title: String, artist: String) async {
        isSearchingMatched = true
        defer { isSearchingMatched = false }
        let query = artist.isEmpty ? title : "\(title) \(artist)"
        let platforms: [PlatformCode] = [.wy, .tx, .kg]
        var found: [Track] = []
        await withTaskGroup(of: [Track].self) { group in
            for plat in platforms {
                let providers = env.pluginManager.catalogProviders(forPlatform: plat, preferredSourceId: nil)
                group.addTask {
                    let res = await OfficialCatalogService.shared.search(
                        platform: plat,
                        query: query,
                        page: 1,
                        pluginProviders: providers
                    )
                    return Array((res?.value.tracks ?? []).prefix(3))
                }
            }
            for await batch in group {
                found.append(contentsOf: batch)
            }
        }
        matchedTracks = found
    }

    private func restorePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = env.allowMixWithOtherApps ? [.mixWithOthers] : []
        try? session.setCategory(.playback, mode: .default, options: options)
        try? session.setActive(true)
    }
}

// MARK: - Live ShazamKit Session Controller

@Observable
@MainActor
private final class ShazamLiveRecognizer: NSObject, SHSessionDelegate {
    enum State: Equatable {
        case idle
        case listening
        case matched
        case noMatch
        case error(String)
    }

    var state: State = .idle
    var micLevel: Float = 0
    var matchedTitle: String?
    var matchedArtist: String?
    var matchedArtworkURL: URL?

    private var session: SHSession?
    private var audioEngine: AVAudioEngine?
    private var timeoutTask: Task<Void, Never>?

    func startListening() async {
        stopListening()
        matchedTitle = nil
        matchedArtist = nil
        matchedArtworkURL = nil

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            state = .error("未获得麦克风权限，请在系统设置中允许「欣然」使用麦克风")
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try audioSession.setActive(true)

            let shSession = SHSession()
            shSession.delegate = self
            self.session = shSession

            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                state = .error("当前设备麦克风暂不可用")
                return
            }

            inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self, weak shSession] buffer, when in
                shSession?.matchStreamingBuffer(buffer, at: when)
                let rms = Self.computeRMS(buffer)
                Task { @MainActor [weak self] in
                    self?.micLevel = min(1.0, rms * 6.0)
                }
            }

            engine.prepare()
            try engine.start()
            self.audioEngine = engine
            self.state = .listening

            timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(16))
                guard let self, !Task.isCancelled, self.state == .listening else { return }
                self.stopListening()
                self.state = .noMatch
            }
        } catch {
            stopListening()
            state = .error("启动麦克风识曲失败：\(error.localizedDescription)")
        }
    }

    func stopListening() {
        timeoutTask?.cancel()
        timeoutTask = nil
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        session = nil
        micLevel = 0
        if state == .listening {
            state = .idle
        }
    }

    private nonisolated static func computeRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0] else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frameCount {
            let s = channelData[i]
            sum += s * s
        }
        return sqrt(sum / Float(frameCount))
    }

    nonisolated func session(_ session: SHSession, didFind match: SHMatch) {
        let first = match.mediaItems.first
        let title = first?.title
        let artist = first?.artist
        let artwork = first?.artworkURL
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopListening()
            if let title, !title.isEmpty {
                self.matchedTitle = title
                self.matchedArtist = artist
                self.matchedArtworkURL = artwork
                self.state = .matched
            } else {
                self.state = .noMatch
            }
        }
    }

    nonisolated func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        let errDesc = error?.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.state == .listening else { return }
            if let errDesc {
                self.stopListening()
                self.state = .error("识曲失败：\(errDesc)")
            }
        }
    }
}
