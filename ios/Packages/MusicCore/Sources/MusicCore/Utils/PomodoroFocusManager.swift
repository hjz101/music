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
        config.durationSeconds(for: phase)
    }

    public var progress: Double {
        let total = max(1, phaseDurationSeconds)
        return max(0, min(1, 1.0 - (remainingSeconds / total)))
    }

    private let defaults: UserDefaults
    private var phaseDeadline: Date?
    private var tickTask: Task<Void, Never>?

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
            remainingSeconds = sanitized.durationSeconds(for: phase)
        }
    }

    public func start(now: Date = Date()) {
        guard !isRunning else { return }
        refreshDayIfNeeded(now: now)
        if remainingSeconds <= 0 {
            remainingSeconds = config.durationSeconds(for: phase)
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
        remainingSeconds = config.durationSeconds(for: phase)
    }

    public func skipToNextPhase(now: Date = Date(), countFocusIfCompleted: Bool = false) {
        refreshDayIfNeeded(now: now)
        let finished = phase
        if finished == .focus && countFocusIfCompleted {
            completedCyclesInRound += 1
            completedFocusCyclesToday += 1
            completedFocusMinutesToday += config.focusMinutes
            persistTodayStats(now: now)
        }
        advancePhase(after: finished, now: now, keepRunning: isRunning)
    }

    /// Wall-clock tick (safe to call on app resume or deterministically in unit tests).
    public func tick(now: Date = Date()) {
        guard isRunning, let deadline = phaseDeadline else { return }
        refreshDayIfNeeded(now: now)
        let rem = deadline.timeIntervalSince(now)
        if rem > 0 {
            remainingSeconds = rem
            return
        }
        let finished = phase
        if finished == .focus {
            completedCyclesInRound += 1
            completedFocusCyclesToday += 1
            completedFocusMinutesToday += config.focusMinutes
            persistTodayStats(now: now)
        }
        onPhaseCompleted?(finished)
        advancePhase(after: finished, now: now, keepRunning: true)
    }

    private func advancePhase(after finished: PomodoroPhase, now: Date, keepRunning: Bool) {
        let next: PomodoroPhase
        switch finished {
        case .focus:
            if completedCyclesInRound > 0 && completedCyclesInRound % config.cyclesPerLongBreak == 0 {
                next = .longBreak
            } else {
                next = .shortBreak
            }
        case .shortBreak, .longBreak:
            next = .focus
        }
        phase = next
        remainingSeconds = config.durationSeconds(for: next)
        if keepRunning {
            phaseDeadline = now.addingTimeInterval(remainingSeconds)
            if next == .focus && config.autoResumeMusicOnFocus {
                onShouldResumeMusic?()
            } else if next != .focus && config.autoPauseMusicOnBreak {
                onShouldPauseMusic?()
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
                guard !Task.isCancelled else { return }
                self?.tick(now: Date())
            }
        }
    }

    private func refreshDayIfNeeded(now: Date) {
        let today = Self.localDayKey(for: now)
        if let data = defaults.data(forKey: Self.statsDefaultsKey),
           let saved = try? JSONDecoder().decode(DailyStats.self, from: data),
           saved.dayKey == today {
            return
        }
        completedFocusCyclesToday = 0
        completedFocusMinutesToday = 0
        persistTodayStats(now: now)
    }

    private func loadTodayStats(now: Date) {
        let today = Self.localDayKey(for: now)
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
