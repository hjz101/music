import Foundation
import Observation

public enum SleepTrackCountdownState: Equatable, Sendable {
    case inactive
    case active(remainingTracks: Int, initialTracks: Int)

    public var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    public var remainingTracks: Int {
        if case .active(let remaining, _) = self { return remaining }
        return 0
    }
}

public enum SleepTrackCompletionAction: Equatable, Sendable {
    case continuePlayback(remainingTracks: Int)
    case stopNow
}

public enum SleepShakeExtendOutcome: Equatable, Sendable {
    case ignored(reason: String)
    case extendedTime(addedSeconds: TimeInterval)
    case extendedTracks(addedTracks: Int, newRemaining: Int)
}

/// Enhances sleep playback with stop-after-N-tracks countdown and eyes-closed shake-to-extend during fade-out pre-warning.
@Observable
@MainActor
public final class SleepEnhancementController {
    public static let shared = SleepEnhancementController()

    public static let minCountdownTracks = 1
    public static let maxCountdownTracks = 50
    public static let minPreWarningSeconds: TimeInterval = 10
    public static let maxPreWarningSeconds: TimeInterval = 120

    public private(set) var trackCountdown: SleepTrackCountdownState = .inactive
    public private(set) var lastShakeExtendedAt: Date?
    public private(set) var lastExtensionNotice: String?

    public var shakeToExtendEnabled: Bool {
        didSet { defaults.set(shakeToExtendEnabled, forKey: key("shakeToExtendEnabled")) }
    }

    /// Pre-warning window before timer/final-track ends during which a shake extends sleep playback without unlocking.
    public var preWarningWindowSeconds: TimeInterval {
        didSet {
            let clamped = Self.clampPreWarning(preWarningWindowSeconds)
            if preWarningWindowSeconds != clamped {
                preWarningWindowSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: key("preWarningWindowSeconds"))
        }
    }

    /// Minutes added when shaking during a time-based sleep countdown pre-warning window (default +10 min).
    public var shakeExtendMinutes: Int {
        didSet {
            let clamped = max(1, min(60, shakeExtendMinutes))
            if shakeExtendMinutes != clamped {
                shakeExtendMinutes = clamped
                return
            }
            defaults.set(clamped, forKey: key("shakeExtendMinutes"))
        }
    }

    /// Tracks added when shaking during a track-countdown pre-warning window (default +2 tracks).
    public var shakeExtendTracks: Int {
        didSet {
            let clamped = max(1, min(10, shakeExtendTracks))
            if shakeExtendTracks != clamped {
                shakeExtendTracks = clamped
                return
            }
            defaults.set(clamped, forKey: key("shakeExtendTracks"))
        }
    }

    public var shakeCooldownSeconds: TimeInterval = 2.0

    private let defaults: UserDefaults
    private let keyPrefix: String

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "com.hjz101.music.sleepEnhancement."
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix

        if defaults.object(forKey: keyPrefix + "shakeToExtendEnabled") != nil {
            self.shakeToExtendEnabled = defaults.bool(forKey: keyPrefix + "shakeToExtendEnabled")
        } else {
            self.shakeToExtendEnabled = true
        }

        let storedWindow = defaults.double(forKey: keyPrefix + "preWarningWindowSeconds")
        self.preWarningWindowSeconds = storedWindow > 0 ? Self.clampPreWarning(storedWindow) : 30.0

        let storedMinutes = defaults.integer(forKey: keyPrefix + "shakeExtendMinutes")
        self.shakeExtendMinutes = storedMinutes > 0 ? max(1, min(60, storedMinutes)) : 10

        let storedTracks = defaults.integer(forKey: keyPrefix + "shakeExtendTracks")
        self.shakeExtendTracks = storedTracks > 0 ? max(1, min(10, storedTracks)) : 2
    }

    private func key(_ suffix: String) -> String {
        keyPrefix + suffix
    }

    private static func clampPreWarning(_ raw: TimeInterval) -> TimeInterval {
        guard raw.isFinite else { return 30.0 }
        return max(minPreWarningSeconds, min(maxPreWarningSeconds, raw))
    }

    public var isTrackCountdownActive: Bool {
        trackCountdown.isActive
    }

    public var remainingTracksCount: Int {
        trackCountdown.remainingTracks
    }

    // MARK: - Stop After N Tracks

    public func controlLabel(for player: AudioPlayerService) -> String? {
        if isTrackCountdownActive { return "剩余 \(remainingTracksCount) 首" }
        switch player.sleepTimerMode {
        case .off: return nil
        case .endOfTrack: return "本曲结束"
        case .countdown(let seconds): return "定时 \(max(1, Int(ceil((player.sleepTimerRemaining ?? seconds) / 60)))) 分"
        }
    }

    public func setSleepControl(_ enabled: Bool, player: AudioPlayerService, minutes: Int = 30) {
        if enabled {
            guard !isTrackCountdownActive, player.sleepTimerMode == .off else { return }
            player.setSleepTimer(.countdown(TimeInterval(max(5, min(180, minutes)) * 60)))
        } else {
            cancelTrackCountdown()
            player.cancelSleepTimer()
        }
    }

    public func startTrackCountdown(tracks: Int) {
        let clamped = max(Self.minCountdownTracks, min(Self.maxCountdownTracks, tracks))
        trackCountdown = .active(remainingTracks: clamped, initialTracks: clamped)
        lastExtensionNotice = nil
    }

    public func cancelTrackCountdown() {
        trackCountdown = .inactive
    }

    @discardableResult
    public func extendTrackCountdown(by extraTracks: Int) -> Int {
        let delta = max(1, extraTracks)
        switch trackCountdown {
        case .inactive:
            let count = min(Self.maxCountdownTracks, delta)
            trackCountdown = .active(remainingTracks: count, initialTracks: count)
            return count
        case .active(let remaining, let initial):
            let updated = min(Self.maxCountdownTracks, remaining + delta)
            trackCountdown = .active(remainingTracks: updated, initialTracks: max(initial, updated))
            return updated
        }
    }

    /// Invoke when the current track plays to end.
    /// Returns `.stopNow` when the final counted track completes so the player pauses cleanly without advancing.
    public func handleTrackDidFinish() -> SleepTrackCompletionAction {
        switch trackCountdown {
        case .inactive:
            return .continuePlayback(remainingTracks: 0)
        case .active(let remaining, let initial):
            if remaining <= 1 {
                trackCountdown = .inactive
                return .stopNow
            }
            let nextRemaining = remaining - 1
            trackCountdown = .active(remainingTracks: nextRemaining, initialTracks: initial)
            return .continuePlayback(remainingTracks: nextRemaining)
        }
    }

    // MARK: - Pre-Warning Window & Shake-to-Extend

    /// Returns `true` when playback is approaching a sleep-timer stop (countdown fade-out window, end-of-track, or final N-track countdown).
    public func isInPreWarningWindow(
        sleepTimerMode: SleepTimerMode,
        sleepTimerRemaining: TimeInterval?,
        currentTrackTime: TimeInterval,
        currentTrackDuration: TimeInterval
    ) -> Bool {
        let window = preWarningWindowSeconds
        if case .active(let remainingTracks, _) = trackCountdown {
            guard remainingTracks == 1,
                  currentTrackDuration.isFinite,
                  currentTrackDuration > 0 else {
                return false
            }
            let trackRemaining = currentTrackDuration - max(0, currentTrackTime)
            return trackRemaining > 0 && trackRemaining <= window
        }

        switch sleepTimerMode {
        case .off:
            return false
        case .countdown:
            guard let remaining = sleepTimerRemaining, remaining.isFinite else { return false }
            return remaining > 0 && remaining <= window
        case .endOfTrack:
            guard currentTrackDuration.isFinite, currentTrackDuration > 0 else { return false }
            let trackRemaining = currentTrackDuration - max(0, currentTrackTime)
            return trackRemaining > 0 && trackRemaining <= window
        }
    }

    /// Smooth volume multiplier (`0.05...1.0`) for track-countdown final-track fade-out pre-warning.
    public func trackCountdownFadeVolumeFactor(
        currentTrackTime: TimeInterval,
        currentTrackDuration: TimeInterval,
        fadeOutSeconds: TimeInterval = 15.0
    ) -> Float {
        guard case .active(let remainingTracks, _) = trackCountdown,
              remainingTracks == 1,
              fadeOutSeconds.isFinite,
              fadeOutSeconds > 0,
              currentTrackDuration.isFinite,
              currentTrackDuration > 0 else {
            return 1.0
        }
        let remaining = currentTrackDuration - max(0, currentTrackTime)
        guard remaining > 0, remaining <= fadeOutSeconds else {
            return remaining <= 0 ? 0.05 : 1.0
        }
        let linear = max(0.0, min(1.0, Float(remaining / fadeOutSeconds)))
        return max(0.05, linear * linear)
    }

    /// Processes a physical shake event during sleep playback.
    /// When `requirePreWarningWindow == true` (default), shakes only extend inside the fade-out pre-warning window to prevent pocket/bedside false triggers.
    @discardableResult
    public func handleShake(
        sleepTimerMode: SleepTimerMode,
        sleepTimerRemaining: TimeInterval?,
        currentTrackTime: TimeInterval,
        currentTrackDuration: TimeInterval,
        requirePreWarningWindow: Bool = true,
        now: Date = Date(),
        onExtendTime: (TimeInterval) -> Void
    ) -> SleepShakeExtendOutcome {
        guard shakeToExtendEnabled else {
            return .ignored(reason: "disabled")
        }
        if let last = lastShakeExtendedAt, now.timeIntervalSince(last) < shakeCooldownSeconds {
            return .ignored(reason: "cooldown")
        }
        let hasActiveSleep = trackCountdown.isActive || sleepTimerMode.isActive
        guard hasActiveSleep else {
            return .ignored(reason: "noActiveTimer")
        }

        if requirePreWarningWindow {
            let inWindow = isInPreWarningWindow(
                sleepTimerMode: sleepTimerMode,
                sleepTimerRemaining: sleepTimerRemaining,
                currentTrackTime: currentTrackTime,
                currentTrackDuration: currentTrackDuration
            )
            guard inWindow else {
                return .ignored(reason: "outsidePreWarningWindow")
            }
        }

        lastShakeExtendedAt = now
        if trackCountdown.isActive {
            let added = shakeExtendTracks
            let newRemaining = extendTrackCountdown(by: added)
            lastExtensionNotice = "摇一摇已续期 +\(added) 首（剩余 \(newRemaining) 首）"
            return .extendedTracks(addedTracks: added, newRemaining: newRemaining)
        } else {
            let addedSeconds = TimeInterval(shakeExtendMinutes * 60)
            onExtendTime(addedSeconds)
            lastExtensionNotice = "摇一摇已续期 +\(shakeExtendMinutes) 分钟"
            return .extendedTime(addedSeconds: addedSeconds)
        }
    }

    /// Convenience bridge wired directly against `AudioPlayerService`.
    @discardableResult
    public func handleShake(
        player: AudioPlayerService,
        requirePreWarningWindow: Bool = true,
        now: Date = Date()
    ) -> SleepShakeExtendOutcome {
        handleShake(
            sleepTimerMode: player.sleepTimerMode,
            sleepTimerRemaining: player.sleepTimerRemaining,
            currentTrackTime: player.currentTime,
            currentTrackDuration: player.duration,
            requirePreWarningWindow: requirePreWarningWindow,
            now: now,
            onExtendTime: { extraSeconds in
                player.extendSleepTimer(by: extraSeconds)
            }
        )
    }

    public func clearExtensionNotice() {
        lastExtensionNotice = nil
    }
}
