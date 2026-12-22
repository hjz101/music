import Foundation
import Observation

public enum MusicAlarmTargetSource: Codable, Equatable, Hashable, Sendable {
    case daily
    case favorites
    case playlist(id: String, name: String)

    public var displayName: String {
        switch self {
        case .daily:
            return "每日推荐"
        case .favorites:
            return "我喜欢的音乐"
        case .playlist(_, let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "指定歌单" : trimmed
        }
    }

    public var systemImage: String {
        switch self {
        case .daily:
            return "sparkles"
        case .favorites:
            return "heart.fill"
        case .playlist:
            return "music.note.list"
        }
    }

    public var playlistId: String? {
        if case .playlist(let id, _) = self {
            return id
        }
        return nil
    }
}

public struct MusicAlarmSchedule: Codable, Equatable, Hashable, Identifiable, Sendable {
    public static let minFadeInSeconds: TimeInterval = 15
    public static let maxFadeInSeconds: TimeInterval = 180

    public let id: UUID
    public var label: String
    public var hour: Int
    public var minute: Int
    /// Gregorian weekday numbers (1 = Sunday ... 7 = Saturday). Empty means one-shot next occurrence.
    public var weekdays: Set<Int>
    public var fadeInDurationSeconds: TimeInterval
    public var targetSource: MusicAlarmTargetSource
    public var isEnabled: Bool
    public var maxVolume: Float

    public init(
        id: UUID = UUID(),
        label: String = "音乐闹钟",
        hour: Int = 7,
        minute: Int = 30,
        weekdays: Set<Int> = [],
        fadeInDurationSeconds: TimeInterval = 60,
        targetSource: MusicAlarmTargetSource = .daily,
        isEnabled: Bool = true,
        maxVolume: Float = 0.85
    ) {
        self.id = id
        self.label = label
        self.hour = max(0, min(23, hour))
        self.minute = max(0, min(59, minute))
        self.weekdays = Set(weekdays.filter { (1...7).contains($0) })
        self.fadeInDurationSeconds = Self.clampedFadeDuration(fadeInDurationSeconds)
        self.targetSource = targetSource
        self.isEnabled = isEnabled
        self.maxVolume = Self.clampedMaxVolume(maxVolume)
    }

    public static func clampedFadeDuration(_ raw: TimeInterval) -> TimeInterval {
        guard raw.isFinite else { return 60 }
        return max(minFadeInSeconds, min(maxFadeInSeconds, raw))
    }

    public static func clampedMaxVolume(_ raw: Float) -> Float {
        guard raw.isFinite else { return 0.85 }
        return max(0.1, min(1.0, raw))
    }

    public var formattedTime: String {
        String(format: "%02d:%02d", max(0, min(23, hour)), max(0, min(59, minute)))
    }

    public var weekdaySummary: String {
        let valid = Set(weekdays.filter { (1...7).contains($0) })
        if valid.isEmpty { return "仅一次" }
        if valid.count == 7 { return "每天" }
        if valid == Set([2, 3, 4, 5, 6]) { return "工作日" }
        if valid == Set([1, 7]) { return "周末" }
        let names: [Int: String] = [
            1: "周日", 2: "周一", 3: "周二", 4: "周三", 5: "周四", 6: "周五", 7: "周六"
        ]
        let order = [2, 3, 4, 5, 6, 7, 1]
        return order.filter { valid.contains($0) }.compactMap { names[$0] }.joined(separator: " ")
    }

    /// Computes the next fire date strictly after `referenceDate`.
    /// Returns `nil` when `requireEnabled == true` and `isEnabled == false`.
    public func nextFireDate(
        after referenceDate: Date = Date(),
        calendar: Calendar = .current,
        requireEnabled: Bool = true
    ) -> Date? {
        if requireEnabled && !isEnabled {
            return nil
        }

        let safeHour = max(0, min(23, hour))
        let safeMinute = max(0, min(59, minute))
        let validWeekdays = Set(weekdays.filter { (1...7).contains($0) })

        if validWeekdays.isEmpty {
            var components = DateComponents()
            components.hour = safeHour
            components.minute = safeMinute
            components.second = 0
            return calendar.nextDate(
                after: referenceDate,
                matching: components,
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward
            )
        }

        var earliest: Date?
        for weekday in validWeekdays.sorted() {
            var components = DateComponents()
            components.weekday = weekday
            components.hour = safeHour
            components.minute = safeMinute
            components.second = 0
            if let candidate = calendar.nextDate(
                after: referenceDate,
                matching: components,
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward
            ) {
                if let current = earliest {
                    if candidate < current {
                        earliest = candidate
                    }
                } else {
                    earliest = candidate
                }
            }
        }
        return earliest
    }

    /// Computes gradual ease-in wake-up volume at `elapsed` seconds into this alarm's fade-in window.
    public func volume(atElapsed elapsed: TimeInterval, startVolume: Float = 0.02) -> Float {
        Self.fadeInVolume(
            elapsed: elapsed,
            duration: fadeInDurationSeconds,
            startVolume: startVolume,
            targetVolume: maxVolume
        )
    }

    /// Smooth perceptual ease-in quadratic curve (`start + (target - start) * t^2`), matching sleep fade-out physics.
    public static func fadeInVolume(
        elapsed: TimeInterval,
        duration: TimeInterval,
        startVolume: Float = 0.02,
        targetVolume: Float = 1.0
    ) -> Float {
        let clampedTarget = max(0.0, min(1.0, targetVolume.isFinite ? targetVolume : 1.0))
        let clampedStart = max(0.0, min(clampedTarget, startVolume.isFinite ? startVolume : 0.02))
        let clampedDuration = clampedFadeDuration(duration)

        guard elapsed.isFinite, elapsed > 0 else {
            return clampedStart
        }
        if elapsed >= clampedDuration {
            return clampedTarget
        }
        let t = Float(elapsed / clampedDuration)
        let eased = t * t
        return clampedStart + (clampedTarget - clampedStart) * eased
    }

    /// Generates evenly spaced volume samples across `[0, duration]` for UI curve previews and diagnostics.
    public static func volumeRampSamples(
        duration: TimeInterval,
        stepCount: Int = 12,
        startVolume: Float = 0.02,
        targetVolume: Float = 1.0
    ) -> [Float] {
        let count = max(2, stepCount)
        let safeDuration = clampedFadeDuration(duration)
        return (0..<count).map { index in
            let progress = Double(index) / Double(count - 1)
            return fadeInVolume(
                elapsed: progress * safeDuration,
                duration: safeDuration,
                startVolume: startVolume,
                targetVolume: targetVolume
            )
        }
    }
}

@Observable
@MainActor
public final class MusicAlarmStore {
    public static let shared = MusicAlarmStore()

    public private(set) var schedules: [MusicAlarmSchedule]
    public private(set) var activeRingingAlarmId: UUID?
    public private(set) var activeFadeProgress: Double = 0
    public var isStandbyModeActive: Bool = false

    private let defaults: UserDefaults
    private let storageKey: String
    private var fadeTask: Task<Void, Never>?
    private var lastTriggeredMinuteKeyById: [UUID: String] = [:]

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.alarmSchedules.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([MusicAlarmSchedule].self, from: data) {
            self.schedules = decoded.map { Self.sanitized($0) }
        } else {
            self.schedules = []
        }
    }

    public func add(_ schedule: MusicAlarmSchedule) {
        var next = schedules
        next.append(Self.sanitized(schedule))
        next.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        apply(next)
    }

    public func update(_ schedule: MusicAlarmSchedule) {
        let clean = Self.sanitized(schedule)
        var next = schedules
        if let index = next.firstIndex(where: { $0.id == clean.id }) {
            next[index] = clean
        } else {
            next.append(clean)
        }
        next.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        apply(next)
    }

    public func delete(id: UUID) {
        if activeRingingAlarmId == id {
            stopActiveAlarm()
        }
        lastTriggeredMinuteKeyById.removeValue(forKey: id)
        var next = schedules
        next.removeAll { $0.id == id }
        apply(next)
    }

    public func toggleEnabled(id: UUID) {
        guard let index = schedules.firstIndex(where: { $0.id == id }) else { return }
        var next = schedules
        next[index].isEnabled.toggle()
        if !next[index].isEnabled && activeRingingAlarmId == id {
            stopActiveAlarm()
        }
        apply(next)
    }

    public func nextScheduledAlarm(
        after referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> (schedule: MusicAlarmSchedule, fireDate: Date)? {
        var best: (schedule: MusicAlarmSchedule, fireDate: Date)?
        for schedule in schedules where schedule.isEnabled {
            guard let fireDate = schedule.nextFireDate(after: referenceDate, calendar: calendar, requireEnabled: true) else {
                continue
            }
            if let current = best {
                if fireDate < current.fireDate {
                    best = (schedule, fireDate)
                }
            } else {
                best = (schedule, fireDate)
            }
        }
        return best
    }

    /// Checks whether any enabled alarm matches `now`'s exact hour/minute/weekday and hasn't fired in this minute yet.
    /// Auto-disables one-shot schedules (`weekdays.isEmpty`) once triggered.
    public func checkDueAlarm(now: Date = Date(), calendar: Calendar = .current) -> MusicAlarmSchedule? {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: now)
        guard let year = comps.year,
              let month = comps.month,
              let day = comps.day,
              let hour = comps.hour,
              let minute = comps.minute,
              let weekday = comps.weekday else {
            return nil
        }

        let minuteKey = "\(year)-\(month)-\(day)-\(hour)-\(minute)"
        for index in schedules.indices {
            let schedule = schedules[index]
            guard schedule.isEnabled,
                  schedule.hour == hour,
                  schedule.minute == minute else {
                continue
            }
            if !schedule.weekdays.isEmpty && !schedule.weekdays.contains(weekday) {
                continue
            }
            if lastTriggeredMinuteKeyById[schedule.id] == minuteKey {
                continue
            }

            lastTriggeredMinuteKeyById[schedule.id] = minuteKey
            if schedule.weekdays.isEmpty {
                var next = schedules
                next[index].isEnabled = false
                apply(next)
            }
            return schedule
        }
        return nil
    }

    /// Runs a foreground gradual fade-in volume ramp for `schedule`.
    public func startFadeIn(
        for schedule: MusicAlarmSchedule,
        startVolume: Float = 0.02,
        stepIntervalSeconds: TimeInterval = 0.25,
        applyVolume: @escaping @MainActor (Float) -> Void,
        onStartPlayback: @escaping @MainActor (MusicAlarmTargetSource) -> Void,
        onCompleted: (@MainActor () -> Void)? = nil
    ) {
        stopActiveAlarm()
        let clean = Self.sanitized(schedule)
        activeRingingAlarmId = clean.id
        activeFadeProgress = 0

        let initial = clean.volume(atElapsed: 0, startVolume: startVolume)
        applyVolume(initial)
        onStartPlayback(clean.targetSource)

        let startedAt = Date()
        let duration = clean.fadeInDurationSeconds
        let tick = max(0.05, min(1.0, stepIntervalSeconds))

        fadeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(tick * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                let elapsed = Date().timeIntervalSince(startedAt)
                let progress = max(0.0, min(1.0, elapsed / duration))
                let volume = clean.volume(atElapsed: elapsed, startVolume: startVolume)
                self.activeFadeProgress = progress
                applyVolume(volume)
                if elapsed >= duration {
                    self.fadeTask = nil
                    onCompleted?()
                    return
                }
            }
        }
    }

    public func stopActiveAlarm(restoreVolume: (@MainActor (Float) -> Void)? = nil) {
        fadeTask?.cancel()
        fadeTask = nil
        activeRingingAlarmId = nil
        activeFadeProgress = 0
        restoreVolume?(1.0)
    }

    private static func sanitized(_ raw: MusicAlarmSchedule) -> MusicAlarmSchedule {
        MusicAlarmSchedule(
            id: raw.id,
            label: raw.label,
            hour: raw.hour,
            minute: raw.minute,
            weekdays: raw.weekdays,
            fadeInDurationSeconds: raw.fadeInDurationSeconds,
            targetSource: raw.targetSource,
            isEnabled: raw.isEnabled,
            maxVolume: raw.maxVolume
        )
    }

    private func apply(_ next: [MusicAlarmSchedule]) {
        schedules = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
