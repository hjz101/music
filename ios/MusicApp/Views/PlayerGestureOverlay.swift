import AVFoundation
import MediaPlayer
import MusicCore
import SwiftUI
import UIKit

/// Non-interfering gesture overlay for `NowPlayingView`.
/// Respects horizontal 3-page `TabView(.page)` swipes by confining vertical brightness/volume drags
/// and double-tap seek to narrow, vertically inset edge strips (`min(54, width * 0.16)`) with
/// orientation locking on the first decisive movement (`|dy| >= |dx| * 1.45`).
struct PlayerGestureOverlay: View {
    @Environment(AppEnvironment.self) private var env

    @State private var store: PlayerGestureConfigStore
    let isEnabled: Bool
    let handleCenterCoverDoubleTap: Bool
    let onToggleFavorite: (() -> Void)?
    let onTogglePlayPause: (() -> Void)?
    let onOpenLyricCard: (() -> Void)?

    @State private var activeHUD: GestureHUDState?
    @State private var hudDismissTask: Task<Void, Never>?
    @State private var dragStartBrightness: Float?
    @State private var dragStartVolume: Float?
    @State private var leftDragLock: EdgeDragLock = .undecided
    @State private var rightDragLock: EdgeDragLock = .undecided

    private enum EdgeDragLock: Equatable {
        case undecided
        case vertical
        case rejectedHorizontal
    }

    private enum GestureHUDState: Equatable {
        case seekBackward(Int)
        case seekForward(Int)
        case brightness(Float)
        case volume(Float)
        case actionBadge(icon: String, title: String)
    }

    init(
        store: PlayerGestureConfigStore = .shared,
        isEnabled: Bool = true,
        handleCenterCoverDoubleTap: Bool = false,
        onToggleFavorite: (() -> Void)? = nil,
        onTogglePlayPause: (() -> Void)? = nil,
        onOpenLyricCard: (() -> Void)? = nil
    ) {
        self._store = State(initialValue: store)
        self.isEnabled = isEnabled
        self.handleCenterCoverDoubleTap = handleCenterCoverDoubleTap
        self.onToggleFavorite = onToggleFavorite
        self.onTogglePlayPause = onTogglePlayPause
        self.onOpenLyricCard = onOpenLyricCard
    }

    var body: some View {
        let cfg = store.config
        GeometryReader { proxy in
            let edgeWidth = min(54.0, proxy.size.width * 0.16)
            let topInset = min(72.0, proxy.size.height * 0.14)
            let bottomInset = min(84.0, proxy.size.height * 0.16)
            let activeHeight = max(120.0, proxy.size.height - topInset - bottomInset)

            ZStack {
                if isEnabled {
                    HStack(spacing: 0) {
                        leftEdgeStrip(cfg: cfg, width: edgeWidth, activeHeight: activeHeight)

                        if handleCenterCoverDoubleTap && cfg.coverDoubleTapAction != .none {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        dispatchCoverDoubleTap(cfg.coverDoubleTapAction)
                                    }
                                )
                        } else {
                            Spacer(minLength: 0)
                        }

                        rightEdgeStrip(cfg: cfg, width: edgeWidth, activeHeight: activeHeight)
                    }
                    .padding(.top, topInset)
                    .padding(.bottom, bottomInset)
                }

                if let activeHUD {
                    hudPill(for: activeHUD)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.18), value: activeHUD)
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                resetGestureState()
            }
        }
        .onDisappear {
            resetGestureState()
        }
    }

    // MARK: - Narrow Inset Edge Strips

    @ViewBuilder
    private func leftEdgeStrip(cfg: PlayerGestureConfig, width: CGFloat, activeHeight: CGFloat) -> some View {
        let wantsTap = cfg.doubleTapSeekEnabled
        let wantsDrag = cfg.leftEdgeBrightnessSwipeEnabled
        if wantsTap || wantsDrag {
            Color.clear
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        guard wantsTap, isEnabled else { return }
                        performSeek(delta: -cfg.doubleTapSeekSeconds.timeInterval)
                    },
                    isEnabled: wantsTap
                )
                .simultaneousGesture(
                    leftBrightnessDragGesture(height: activeHeight),
                    isEnabled: wantsDrag
                )
        } else {
            Color.clear
                .frame(width: width)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func rightEdgeStrip(cfg: PlayerGestureConfig, width: CGFloat, activeHeight: CGFloat) -> some View {
        let wantsTap = cfg.doubleTapSeekEnabled
        let wantsDrag = cfg.rightEdgeVolumeSwipeEnabled
        if wantsTap || wantsDrag {
            Color.clear
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        guard wantsTap, isEnabled else { return }
                        performSeek(delta: cfg.doubleTapSeekSeconds.timeInterval)
                    },
                    isEnabled: wantsTap
                )
                .simultaneousGesture(
                    rightVolumeDragGesture(height: activeHeight),
                    isEnabled: wantsDrag
                )
        } else {
            Color.clear
                .frame(width: width)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Vertical Edge Drag Gestures

    private func leftBrightnessDragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard isEnabled else { return }
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                switch leftDragLock {
                case .rejectedHorizontal:
                    return
                case .undecided:
                    guard hypot(dx, dy) >= 16 else { return }
                    if dy >= dx * 1.45 {
                        leftDragLock = .vertical
                        dragStartBrightness = Self.currentScreenBrightness()
                    } else {
                        leftDragLock = .rejectedHorizontal
                        return
                    }
                case .vertical:
                    break
                }
                guard let start = dragStartBrightness else { return }
                let span = max(160.0, Double(height) * 0.65)
                let next = PlayerGestureConfigStore.adjustedEdgeLevel(
                    initialLevel: start,
                    verticalDelta: Double(value.translation.height),
                    travelSpan: span
                )
                Self.setScreenBrightness(next)
                showHUD(.brightness(next), autoDismissAfter: nil)
            }
            .onEnded { _ in
                if leftDragLock == .vertical {
                    scheduleHUDDismiss(after: 0.6)
                }
                leftDragLock = .undecided
                dragStartBrightness = nil
            }
    }

    private func rightVolumeDragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard isEnabled else { return }
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                switch rightDragLock {
                case .rejectedHorizontal:
                    return
                case .undecided:
                    guard hypot(dx, dy) >= 16 else { return }
                    if dy >= dx * 1.45 {
                        rightDragLock = .vertical
                        dragStartVolume = GestureSystemVolumeBridge.shared.currentVolume()
                    } else {
                        rightDragLock = .rejectedHorizontal
                        return
                    }
                case .vertical:
                    break
                }
                guard let start = dragStartVolume else { return }
                let span = max(160.0, Double(height) * 0.65)
                let next = PlayerGestureConfigStore.adjustedEdgeLevel(
                    initialLevel: start,
                    verticalDelta: Double(value.translation.height),
                    travelSpan: span
                )
                GestureSystemVolumeBridge.shared.setVolume(next)
                showHUD(.volume(next), autoDismissAfter: nil)
            }
            .onEnded { _ in
                if rightDragLock == .vertical {
                    scheduleHUDDismiss(after: 0.6)
                }
                rightDragLock = .undecided
                dragStartVolume = nil
            }
    }

    private func resetGestureState() {
        leftDragLock = .undecided
        rightDragLock = .undecided
        dragStartBrightness = nil
        dragStartVolume = nil
        hudDismissTask?.cancel()
        hudDismissTask = nil
        activeHUD = nil
    }

    // MARK: - Actions

    private func performSeek(delta: TimeInterval) {
        let player = env.playerService
        guard player.currentTrack != nil else { return }
        let target = max(0, player.currentTime + delta)
        player.seek(to: target)
        triggerHaptic(.light)
        let seconds = Int(abs(delta))
        showHUD(delta >= 0 ? .seekForward(seconds) : .seekBackward(seconds), autoDismissAfter: 0.7)
    }

    private func dispatchCoverDoubleTap(_ action: CoverDoubleTapAction) {
        switch action {
        case .none:
            return
        case .favorite:
            if let onToggleFavorite {
                onToggleFavorite()
            } else if let track = env.playerService.currentTrack {
                env.toggleFavorite(track)
                let fav = env.libraryStore.isFavorite(track)
                showHUD(.actionBadge(icon: fav ? "heart.fill" : "heart.slash.fill", title: fav ? "已收藏" : "已取消收藏"), autoDismissAfter: 0.7)
            }
            triggerHaptic(.medium)
        case .playPause:
            if let onTogglePlayPause {
                onTogglePlayPause()
            } else {
                env.playerService.togglePlayPause()
            }
            let playing = env.playerService.status == .playing
            showHUD(.actionBadge(icon: playing ? "play.fill" : "pause.fill", title: playing ? "继续播放" : "已暂停"), autoDismissAfter: 0.7)
            triggerHaptic(.light)
        case .lyricCard:
            triggerHaptic(.medium)
            if let onOpenLyricCard {
                onOpenLyricCard()
            } else {
                showHUD(.actionBadge(icon: "rectangle.portrait.and.arrow.right", title: "歌词分享卡"), autoDismissAfter: 0.7)
            }
        }
    }

    private func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard store.config.hapticFeedbackEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func showHUD(_ state: GestureHUDState, autoDismissAfter seconds: TimeInterval?) {
        hudDismissTask?.cancel()
        hudDismissTask = nil
        activeHUD = state
        if let seconds {
            scheduleHUDDismiss(after: seconds)
        }
    }

    private func scheduleHUDDismiss(after seconds: TimeInterval) {
        hudDismissTask?.cancel()
        hudDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            activeHUD = nil
        }
    }

    // MARK: - HUD View

    @ViewBuilder
    private func hudPill(for state: GestureHUDState) -> some View {
        switch state {
        case .seekBackward(let secs):
            HStack(spacing: 8) {
                Image(systemName: "gobackward")
                    .font(.title3.weight(.bold))
                Text("-\(secs)s")
                    .font(.headline.monospacedDigit())
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glassCard(cornerRadius: 20)

        case .seekForward(let secs):
            HStack(spacing: 8) {
                Text("+\(secs)s")
                    .font(.headline.monospacedDigit())
                Image(systemName: "goforward")
                    .font(.title3.weight(.bold))
            }
            .foregroundStyle(AppTheme.textPrimary)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glassCard(cornerRadius: 20)

        case .brightness(let level):
            levelHUD(icon: "sun.max.fill", title: "亮度", level: level, tint: .orange)

        case .volume(let level):
            let icon = level <= 0.01 ? "speaker.slash.fill" : (level < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
            levelHUD(icon: icon, title: "音量", level: level, tint: AppTheme.accentPrimary)

        case .actionBadge(let icon, let title):
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(AppTheme.accentPrimary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 18)
        }
    }

    private func levelHUD(icon: String, title: String, level: Float, tint: Color) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(AppTheme.surfaceSubtle)
                    Capsule()
                        .fill(tint)
                        .frame(height: max(4, geo.size.height * CGFloat(level)))
                }
            }
            .frame(width: 8, height: 96)
            Text("\(title) \(Int((level * 100).rounded()))%")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .glassCard(cornerRadius: 20)
    }

    // MARK: - Screen Brightness Helpers

    private static var activeWindowScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })?.screen
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.screen
    }

    private static func currentScreenBrightness() -> Float {
        Float(activeWindowScreen?.brightness ?? 0.5)
    }

    private static func setScreenBrightness(_ value: Float) {
        activeWindowScreen?.brightness = CGFloat(max(0.0, min(1.0, value)))
    }
}

@MainActor
private final class GestureSystemVolumeBridge {
    static let shared = GestureSystemVolumeBridge()
    private let volumeView = MPVolumeView(frame: .zero)

    func currentVolume() -> Float {
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            return slider.value
        }
        return AVAudioSession.sharedInstance().outputVolume
    }

    func setVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            slider.value = clamped
        }
    }
}
