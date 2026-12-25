import AVFoundation
import MusicCore
import SwiftUI
import UIKit

/// Renders animated looping video artwork with automatic crossfade over `ArtworkView`,
/// respecting `AppExperienceModesStore`, Low Power Mode, playback state, and app backgrounding.
struct AnimatedArtworkView: View {
    let track: Track?
    let isPlaying: Bool
    var cornerRadius: CGFloat = 14
    var icon: String = "music.note"
    var iconSize: CGFloat = 20
    var ambientShadow: Bool = false
    var maxPixelSize: Int? = nil
    var localFileURL: URL? = nil
    var localLibraryManager: LocalLibraryManager? = nil
    var experienceModes: AppExperienceModesStore = .shared

    @Environment(\.scenePhase) private var scenePhase
    @State private var isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var resolvedVideoURL: URL?
    @State private var isVideoReady = false

    private var canAnimate: Bool {
        experienceModes.shouldRenderAnimatedArtwork(isLowPowerMode: isLowPowerMode)
    }

    private var shouldPlayVideo: Bool {
        canAnimate && isPlaying && scenePhase == .active
    }

    private var resolveTaskKey: String {
        let trackKey = track.map { "\($0.sourceId)::\($0.id)" } ?? "none"
        let localKey = localFileURL?.path ?? ""
        return "\(trackKey)|\(localKey)|\(experienceModes.animatedArtworkEnabled)|\(experienceModes.disableAnimatedArtworkInLowPower)|\(experienceModes.pureOfflineModeEnabled)|\(isLowPowerMode)"
    }

    var body: some View {
        ZStack {
            ArtworkView(
                url: track?.artworkURL,
                seed: track?.title ?? "artwork",
                cornerRadius: cornerRadius,
                icon: icon,
                iconSize: iconSize,
                ambientShadow: ambientShadow,
                maxPixelSize: maxPixelSize
            )

            if canAnimate, let videoURL = resolvedVideoURL {
                LoopingArtworkVideoPlayerView(
                    url: videoURL,
                    shouldPlay: shouldPlayVideo,
                    onReadyForDisplay: { ready in
                        if isVideoReady != ready {
                            withAnimation(.easeInOut(duration: 0.45)) {
                                isVideoReady = ready
                            }
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .opacity(isVideoReady ? 1 : 0)
                .allowsHitTesting(false)
            }
        }
        .task(id: resolveTaskKey) {
            isVideoReady = false
            let url = await AnimatedArtworkService.shared.resolveAnimatedArtworkURL(
                for: track,
                localFileURL: localFileURL,
                localLibraryManager: localLibraryManager,
                experienceModes: experienceModes,
                isLowPowerMode: isLowPowerMode
            )
            if !Task.isCancelled {
                resolvedVideoURL = url
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            if !canAnimate {
                isVideoReady = false
            }
        }
    }
}

// MARK: - Looping AVPlayerLayer Representable

private struct LoopingArtworkVideoPlayerView: UIViewRepresentable {
    let url: URL
    let shouldPlay: Bool
    let onReadyForDisplay: @MainActor (Bool) -> Void

    func makeUIView(context: Context) -> LoopingPlayerUIView {
        let view = LoopingPlayerUIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onReadyChanged = onReadyForDisplay
        view.configure(url: url, shouldPlay: shouldPlay)
        return view
    }

    func updateUIView(_ uiView: LoopingPlayerUIView, context: Context) {
        uiView.onReadyChanged = onReadyForDisplay
        uiView.configure(url: url, shouldPlay: shouldPlay)
    }

    static func dismantleUIView(_ uiView: LoopingPlayerUIView, coordinator: ()) {
        uiView.teardown()
    }
}

@MainActor
private final class LoopingPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var onReadyChanged: (@MainActor (Bool) -> Void)?

    private var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    private var currentURL: URL?
    private var queuePlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readyObservation: NSKeyValueObservation?

    override init(frame: CGRect) {
        super.init(frame: frame)
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        playerLayer.videoGravity = .resizeAspectFill
    }

    func configure(url: URL, shouldPlay: Bool) {
        if currentURL != url {
            teardown()
            currentURL = url

            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.actionAtItemEnd = .none

            let playerLooper = AVPlayerLooper(player: player, templateItem: item)
            queuePlayer = player
            looper = playerLooper
            playerLayer.player = player

            readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                Task { @MainActor [weak self] in
                    self?.onReadyChanged?(ready)
                }
            }
        }

        if shouldPlay {
            queuePlayer?.play()
        } else {
            queuePlayer?.pause()
        }
    }

    func teardown() {
        readyObservation?.invalidate()
        readyObservation = nil
        queuePlayer?.pause()
        looper?.disableLooping()
        looper = nil
        queuePlayer?.removeAllItems()
        queuePlayer = nil
        playerLayer.player = nil
        currentURL = nil
        onReadyChanged?(false)
    }
}
