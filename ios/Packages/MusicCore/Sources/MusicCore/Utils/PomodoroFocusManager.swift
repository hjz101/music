import Foundation
import Observation

public enum PomodoroPhase: String, Codable, CaseIterable, Sendable {
    case focus
    case shortBreak
    case longBreak

    public var displayName: String {
        switch self {
        case .focus: return "专注中"
        case .shortBreak: return "短休息"
        case .longBreak: return "长休息"
        }
    }
}

public struct PomodoroConfig: Codable, Equatable, Sendable {
    public var focusMinutes: Int
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    public var cyclesPerLongBreak: Int
    public var autoPauseMusicOnBreak: Bool
    public var autoResumeMusicOnFocus: Bool

    public init(
        focusMinutes: Int = 25,
        shortBreakMinutes: Int = 5,
        longBreakMinutes: Int = 15,
        cyclesPerLongBreak: Int = 4,
        autoPauseMusicOnBreak: Bool = true,
        autoResumeMusicOnFocus: Bool = true
    ) {
        self.focusMinutes = max(5, min(90, focusMinutes))
        self.shortBreakMinutes = max(1, min(30, shortBreakMinutes))
        self.longBreakMinutes = max(5, min(45, longBreakMinutes))
        self.cyclesPerLongBreak = max(2, min(8, cyclesPerLongBreak))
        self.autoPauseMusicOnBreak = autoPauseMusicOnBreak
        self.autoResumeMusicOnFocus = autoResumeMusicOnFocus
    }

    public func durationSeconds(for phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .focus: return TimeInterval(focusMinutes * 60)
        case .shortBreak: return TimeInterval(shortBreakMinutes * 60)
        case .longBreak: return TimeInterval(longBreakMinutes * 60)
        }
    }
}

@Observable
@MainActor
public final class PomodoroFocusManager {
    private static let configDefaultsKey = "com.hjz101.music.pomodoroConfig"
    private static let statsDefaultsKey = "com.hjz101.music.pomodoroDailyStats"

    private struct DailyStats: Codable {
        var dayKey: String
        var cycles: Int
        var minutes: Int
    }

    public private(set) var config: PomodoroConfig
    public private(set) var phase: PomodoroPhase = .focus
    public private(set) var isRunning: Bool = false
    public private(set) var remainingSeconds: TimeInterval
    public private(set) var completedCyclesInRound: Int = 0
    public private(set) var completedFocusCyclesToday: Int = 0
    public private(set) var completedFocusMinutesToday: Int = 0

    public var onShouldPauseMusic: (@MainActor () -> Void)?
    public var onShouldResumeMusic: (@MainActor () -> Void)?
    public var onPhaseCompleted: (@MainActor (PomodoroPhase) -> Void)?

    public var phaseDurationSeconds: TimeInterval {
        activePhaseTotalSeconds
    }

    public var progress: Double {
        let total = max(1, phaseDurationSeconds)
        return max(0, min(1, 1.0 - (remainingSeconds / total)))
    }

    private let defaults: UserDefaults
    private var phaseDeadline: Date?
    private var activePhaseTotalSeconds: TimeInterval
    private var activeFocusMinutes: Int
    private var cachedDayKey: String = ""
    @ObservationIgnored private nonisolated(unsafe) var tickTask: Task<Void, Never>?

    deinit {
        tickTask?.cancel()
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedConfig: PomodoroConfig
        if let data = defaults.data(forKey: Self.configDefaultsKey),
           let decoded = try? JSONDecoder().decode(PomodoroConfig.self, from: data) {
            loadedConfig = PomodoroConfig(
                focusMinutes: decoded.focusMinutes,
                shortBreakMinutes: decoded.shortBreakMinutes,
                longBreakMinutes: decoded.longBreakMinutes,
                cyclesPerLongBreak: decoded.cyclesPerLongBreak,
                autoPauseMusicOnBreak: decoded.autoPauseMusicOnBreak,
                autoResumeMusicOnFocus: decoded.autoResumeMusicOnFocus
            )
        } else {
            loadedConfig = PomodoroConfig()
        }
        self.config = loadedConfig
        self.activePhaseTotalSeconds = loadedConfig.durationSeconds(for: .focus)
        self.activeFocusMinutes = loadedConfig.focusMinutes
        self.remainingSeconds = loadedConfig.durationSeconds(for: .focus)
        loadTodayStats(now: Date())
    }

    public func updateConfig(_ newConfig: PomodoroConfig) {
        let sanitized = PomodoroConfig(
            focusMinutes: newConfig.focusMinutes,
            shortBreakMinutes: newConfig.shortBreakMinutes,
            longBreakMinutes: newConfig.longBreakMinutes,
            cyclesPerLongBreak: newConfig.cyclesPerLongBreak,
            autoPauseMusicOnBreak: newConfig.autoPauseMusicOnBreak,
            autoResumeMusicOnFocus: newConfig.autoResumeMusicOnFocus
        )
        config = sanitized
        if let encoded = try? JSONEncoder().encode(sanitized) {
            defaults.set(encoded, forKey: Self.configDefaultsKey)
        }
        if !isRunning {
            activePhaseTotalSeconds = sanitized.durationSeconds(for: phase)
            activeFocusMinutes = sanitized.focusMinutes
            remainingSeconds = activePhaseTotalSeconds
        }
    }

    public func start(now: Date = Date()) {
        guard !isRunning else { return }
        refreshDayIfNeeded(now: now)
        if remainingSeconds <= 0 {
            activePhaseTotalSeconds = config.durationSeconds(for: phase)
            activeFocusMinutes = config.focusMinutes
            remainingSeconds = activePhaseTotalSeconds
        }
        isRunning = true
        phaseDeadline = now.addingTimeInterval(remainingSeconds)
        if phase == .focus && config.autoResumeMusicOnFocus {
            onShouldResumeMusic?()
        } else if phase != .focus && config.autoPauseMusicOnBreak {
            onShouldPauseMusic?()
        }
        startTickLoop()
    }

    public func pause(now: Date = Date()) {
        guard isRunning else { return }
        if let deadline = phaseDeadline {
            remainingSeconds = max(0, deadline.timeIntervalSince(now))
        }
        phaseDeadline = nil
        isRunning = false
        tickTask?.cancel()
        tickTask = nil
    }

    public func toggleStartPause(now: Date = Date()) {
        if isRunning {
            pause(now: now)
        } else {
            start(now: now)
        }
    }

    public func resetCurrentPhase() {
        tickTask?.cancel()
        tickTask = nil
        phaseDeadline = nil
        isRunning = false
        activePhaseTotalSeconds = config.durationSeconds(for: phase)
        activeFocusMinutes = config.focusMinutes
        remainingSeconds = activePhaseTotalSeconds
    }

    public func skipToNextPhase(now: Date = Date(), countFocusIfCompleted: Bool = false) {
        refreshDayIfNeeded(now: now)
        let finished = phase
        if finished == .focus && countFocusIfCompleted {
            completedCyclesInRound += 1
            completedFocusCyclesToday += 1
            completedFocusMinutesToday += activeFocusMinutes
            persistTodayStats(now: now)
        }
        advancePhase(after: finished, phaseStart: now, keepRunning: isRunning, triggerAudioCallback: true)
    }

    /// Wall-clock tick with multi-phase overshoot catch-up and stale-suspension safety.
    public func tick(now: Date = Date()) {
        guard isRunning, let deadline = phaseDeadline else { return }
        refreshDayIfNeeded(now: now)
        let rem = deadline.timeIntervalSince(now)
        if rem > 0 {
            remainingSeconds = rem
            return
        }

        // If app was suspended for hours (> 2 full focus+break rounds), finish at most the active phase and pause safely
        // rather than silently starting music hours later.
        let overshoot = now.timeIntervalSince(deadline)
        let maxCatchUpWindow = max(3600, config.durationSeconds(for: .focus) * 2)
        if overshoot > maxCatchUpWindow {
            let finished = phase
            if finished == .focus {
                completedCyclesInRound += 1
                completedFocusCyclesToday += 1
                completedFocusMinutesToday += activeFocusMinutes
                persistTodayStats(now: now)
            }
            onPhaseCompleted?(finished)
            isRunning = false
            tickTask?.cancel()
            tickTask = nil
            advancePhase(after: finished, phaseStart: now, keepRunning: false, triggerAudioCallback: false)
            return
        }

        var cursorDeadline = deadline
        var lastTransitionedPhase = phase
        var transitions = 0
        while cursorDeadline <= now && transitions < 16 {
            let finished = phase
            if finished == .focus {
                completedCyclesInRound += 1
                completedFocusCyclesToday += 1
                completedFocusMinutesToday += activeFocusMinutes
                persistTodayStats(now: now)
            }
            onPhaseCompleted?(finished)
            let next = nextPhase(after: finished)
            phase = next
            activePhaseTotalSeconds = config.durationSeconds(for: next)
            activeFocusMinutes = config.focusMinutes
            cursorDeadline = cursorDeadline.addingTimeInterval(activePhaseTotalSeconds)
            lastTransitionedPhase = next
            transitions += 1
        }

        phaseDeadline = cursorDeadline
        remainingSeconds = max(0, cursorDeadline.timeIntervalSince(now))

        // Trigger music pause/resume at most once for the final landed phase (skip unexpected resume after >2m wake lag).
        if lastTransitionedPhase == .focus {
            if config.autoResumeMusicOnFocus && overshoot < 120 {
                onShouldResumeMusic?()
            }
        } else if config.autoPauseMusicOnBreak {
            onShouldPauseMusic?()
        }
    }

    private func nextPhase(after finished: PomodoroPhase) -> PomodoroPhase {
        switch finished {
        case .focus:
            if completedCyclesInRound > 0 && completedCyclesInRound % config.cyclesPerLongBreak == 0 {
                return .longBreak
            }
            return .shortBreak
        case .shortBreak, .longBreak:
            return .focus
        }
    }

    private func advancePhase(after finished: PomodoroPhase, phaseStart: Date, keepRunning: Bool, triggerAudioCallback: Bool) {
        let next = nextPhase(after: finished)
        phase = next
        activePhaseTotalSeconds = config.durationSeconds(for: next)
        activeFocusMinutes = config.focusMinutes
        remainingSeconds = activePhaseTotalSeconds
        if keepRunning {
            phaseDeadline = phaseStart.addingTimeInterval(remainingSeconds)
            if triggerAudioCallback {
                if next == .focus && config.autoResumeMusicOnFocus {
                    onShouldResumeMusic?()
                } else if next != .focus && config.autoPauseMusicOnBreak {
                    onShouldPauseMusic?()
                }
            }
        } else {
            phaseDeadline = nil
        }
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.tick(now: Date())
            }
        }
    }

    private func refreshDayIfNeeded(now: Date) {
        let today = Self.localDayKey(for: now)
        if cachedDayKey == today {
            return
        }
        cachedDayKey = today
        if let data = defaults.data(forKey: Self.statsDefaultsKey),
           let saved = try? JSONDecoder().decode(DailyStats.self, from: data),
           saved.dayKey == today {
            completedFocusCyclesToday = max(0, saved.cycles)
            completedFocusMinutesToday = max(0, saved.minutes)
            return
        }
        completedFocusCyclesToday = 0
        completedFocusMinutesToday = 0
        persistTodayStats(now: now)
    }

    private func loadTodayStats(now: Date) {
        let today = Self.localDayKey(for: now)
        cachedDayKey = today
        guard let data = defaults.data(forKey: Self.statsDefaultsKey),
              let saved = try? JSONDecoder().decode(DailyStats.self, from: data),
              saved.dayKey == today else {
            completedFocusCyclesToday = 0
            completedFocusMinutesToday = 0
            return
        }
        completedFocusCyclesToday = max(0, saved.cycles)
        completedFocusMinutesToday = max(0, saved.minutes)
    }

    private func persistTodayStats(now: Date) {
        let stats = DailyStats(
            dayKey: Self.localDayKey(for: now),
            cycles: completedFocusCyclesToday,
            minutes: completedFocusMinutesToday
        )
        if let encoded = try? JSONEncoder().encode(stats) {
            defaults.set(encoded, forKey: Self.statsDefaultsKey)
        }
    }

    private static func localDayKey(for date: Date) -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }
}
