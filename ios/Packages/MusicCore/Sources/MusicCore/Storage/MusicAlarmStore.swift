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
    public fileprivate(set) var oneShotFireDate: Date?
    fileprivate var armedAt: Date?
    fileprivate var lastTriggeredAt: Date?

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
            if let oneShotFireDate { return oneShotFireDate > referenceDate ? oneShotFireDate : nil }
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
    private var resetGain: (@MainActor () -> Void)?

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.hjz101.music.alarmSchedules.v1",
        now: Date = Date(), calendar: Calendar = .current
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([MusicAlarmSchedule].self, from: data) {
            self.schedules = decoded.map { item in
                var clean = Self.sanitized(item)
                clean.armedAt = item.armedAt
                clean.lastTriggeredAt = item.lastTriggeredAt
                if clean.weekdays.isEmpty {
                    // Older schedules did not have an absolute date. Anchor them once on migration.
                    clean.oneShotFireDate = item.oneShotFireDate ?? clean.nextFireDate(after: now, calendar: calendar)
                }
                return clean
            }
            if schedules != decoded { apply(schedules) }
            expireMissedOneShots(now: now)
        } else {
            self.schedules = []
        }
    }

    public func add(_ schedule: MusicAlarmSchedule, now: Date = Date(), calendar: Calendar = .current) {
        update(schedule, now: now, calendar: calendar)
    }

    public func update(_ schedule: MusicAlarmSchedule, now: Date = Date(), calendar: Calendar = .current) {
        var clean = Self.sanitized(schedule)
        clean.armedAt = now
        if clean.weekdays.isEmpty { clean.oneShotFireDate = clean.nextFireDate(after: now, calendar: calendar) }
        if activeRingingAlarmId == clean.id { stopActiveAlarm() }
        var next = schedules.filter { $0.id != schedule.id }
        next.append(clean)
        next.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        apply(next)
    }

    public func delete(id: UUID) {
        if activeRingingAlarmId == id { stopActiveAlarm() }
        apply(schedules.filter { $0.id != id })
    }

    public func toggleEnabled(id: UUID, now: Date = Date(), calendar: Calendar = .current) {
        guard var item = schedules.first(where: { $0.id == id }) else { return }
        item.isEnabled.toggle()
        update(item, now: now, calendar: calendar)
    }

    public func expireMissedOneShots(now: Date = Date()) {
        var next = schedules
        var changed = false
        for index in next.indices where next[index].isEnabled {
            if let fire = next[index].oneShotFireDate, now.timeIntervalSince(fire) >= 60 {
                next[index].isEnabled = false
                changed = true
            }
        }
        if changed { apply(next) }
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
        expireMissedOneShots(now: now)
        for schedule in schedules where schedule.isEnabled {
            guard let fire = schedule.nextFireDate(after: now.addingTimeInterval(-60), calendar: calendar),
                  fire <= now else { continue }
            if let alarm = consume(schedule, fire: fire) { return alarm }
        }
        return nil
    }

    /// A notification may be tapped after the app has expired the one-shot. Only its original
    /// delivery can still fire. Editing, disabling or deleting a schedule invalidates old alerts.
    public func consumeNotification(
        identifier: String, deliveredAt: Date, calendar: Calendar = .current
    ) -> MusicAlarmSchedule? {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "music", parts[1] == "alarm",
              let id = UUID(uuidString: String(parts[2])), let alarm = schedules.first(where: { $0.id == id }),
              deliveredAt >= (alarm.armedAt ?? .distantPast) else { return nil }
        if let fire = alarm.oneShotFireDate {
            guard parts[3] == "once", deliveredAt >= fire, calendar.isDate(deliveredAt, inSameDayAs: fire) else { return nil }
            return consume(alarm, fire: fire)
        }
        let weekday = calendar.component(.weekday, from: deliveredAt)
        guard alarm.isEnabled, alarm.weekdays.contains(weekday), parts[3] == "w\(weekday)",
              let fire = calendar.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: deliveredAt),
              fire <= deliveredAt else { return nil }
        return consume(alarm, fire: fire)
    }

    private func consume(_ alarm: MusicAlarmSchedule, fire: Date) -> MusicAlarmSchedule? {
        guard fire >= (alarm.armedAt ?? .distantPast), fire > (alarm.lastTriggeredAt ?? .distantPast),
              let index = schedules.firstIndex(where: { $0.id == alarm.id }) else { return nil }
        var next = schedules
        next[index].lastTriggeredAt = fire
        if alarm.weekdays.isEmpty { next[index].isEnabled = false }
        apply(next)
        return alarm
    }

    /// Runs a foreground gradual fade-in volume ramp for `schedule`.
    public func startFadeIn(
        for schedule: MusicAlarmSchedule,
        previousVolume: Float? = nil,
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

        if let previousVolume { resetGain = { applyVolume(previousVolume) } }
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

    public func stopActiveAlarm() {
        fadeTask?.cancel()
        fadeTask = nil
        activeRingingAlarmId = nil
        activeFadeProgress = 0
        let reset = resetGain
        resetGain = nil
        reset?()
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
