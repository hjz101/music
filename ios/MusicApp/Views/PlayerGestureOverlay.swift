import AVFoundation
import MediaPlayer
import MusicCore
import SwiftUI
import UIKit

/// Non-interfering gesture overlay for `NowPlayingView`.
/// Respects horizontal 3-page `TabView(.page)` swipes by confining vertical brightness/volume drags
/// to narrow 42pt screen edges with strict vertical dominance (`|dy| > |dx| * 1.6`), and using
/// simultaneous double-tap gestures on left/right zones.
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
    @State private var isLeftVerticalDragActive = false
    @State private var isRightVerticalDragActive = false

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
            ZStack {
                if isEnabled {
                    // Left & right double-tap seek zones + optional center cover double-tap zone.
                    HStack(spacing: 0) {
                        Color.clear
                            .frame(width: proxy.size.width * 0.26)
                            .contentShape(Rectangle())
                            .allowsHitTesting(cfg.doubleTapSeekEnabled)
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    performSeek(delta: -cfg.doubleTapSeekSeconds.timeInterval)
                                }
                            )

                        if handleCenterCoverDoubleTap && cfg.coverDoubleTapAction != .none {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                                .simultaneousGesture(
                                    TapGesture(count: 2).onEnded {
                                        dispatchCoverDoubleTap(cfg.coverDoubleTapAction)
                                    }
                                )
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .allowsHitTesting(false)
                        }

                        Color.clear
                            .frame(width: proxy.size.width * 0.26)
                            .contentShape(Rectangle())
                            .allowsHitTesting(cfg.doubleTapSeekEnabled)
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    performSeek(delta: cfg.doubleTapSeekSeconds.timeInterval)
                                }
                            )
                    }

                    // Narrow vertical edge strips for brightness (left) and volume (right) so horizontal 3-page swipes stay untouched.
                    HStack(spacing: 0) {
                        if cfg.leftEdgeBrightnessSwipeEnabled {
                            Color.clear
                                .frame(width: 42)
                                .contentShape(Rectangle())
                                .simultaneousGesture(leftBrightnessDragGesture(height: proxy.size.height))
                        }
                        Spacer(minLength: 0)
                        if cfg.rightEdgeVolumeSwipeEnabled {
                            Color.clear
                                .frame(width: 42)
                                .contentShape(Rectangle())
                                .simultaneousGesture(rightVolumeDragGesture(height: proxy.size.height))
                        }
                    }
                }

                if let activeHUD {
                    hudPill(for: activeHUD)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.18), value: activeHUD)
        }
        .onDisappear {
            hudDismissTask?.cancel()
            hudDismissTask = nil
        }
    }

    // MARK: - Vertical Edge Drag Gestures

    private func leftBrightnessDragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                if !isLeftVerticalDragActive {
                    guard dy > dx * 1.6, dy > 10 else { return }
                    isLeftVerticalDragActive = true
                    dragStartBrightness = Self.currentScreenBrightness()
                }
                guard isLeftVerticalDragActive, let start = dragStartBrightness else { return }
                let span = max(160.0, Double(height) * 0.55)
                let next = PlayerGestureConfigStore.adjustedEdgeLevel(
                    initialLevel: start,
                    verticalDelta: Double(value.translation.height),
                    travelSpan: span
                )
                Self.setScreenBrightness(next)
                showHUD(.brightness(next), autoDismissAfter: nil)
            }
            .onEnded { _ in
                if isLeftVerticalDragActive {
                    isLeftVerticalDragActive = false
                    dragStartBrightness = nil
                    scheduleHUDDismiss(after: 0.6)
                }
            }
    }

    private func rightVolumeDragGesture(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                if !isRightVerticalDragActive {
                    guard dy > dx * 1.6, dy > 10 else { return }
                    isRightVerticalDragActive = true
                    dragStartVolume = GestureSystemVolumeBridge.shared.currentVolume()
                }
                guard isRightVerticalDragActive, let start = dragStartVolume else { return }
                let span = max(160.0, Double(height) * 0.55)
                let next = PlayerGestureConfigStore.adjustedEdgeLevel(
                    initialLevel: start,
                    verticalDelta: Double(value.translation.height),
                    travelSpan: span
                )
                GestureSystemVolumeBridge.shared.setVolume(next)
                showHUD(.volume(next), autoDismissAfter: nil)
            }
            .onEnded { _ in
                if isRightVerticalDragActive {
                    isRightVerticalDragActive = false
                    dragStartVolume = nil
                    scheduleHUDDismiss(after: 0.6)
                }
            }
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
