import CryptoKit
import Foundation

// MARK: - 365-Day Listening Calendar Heatmap

public struct ListeningHeatmapCell: Identifiable, Equatable, Sendable {
    public let id: String
    public let dayStart: Date
    public let playCount: Int
    public let listenSeconds: TimeInterval
    /// Intensity bucket 0 (inactive) through 4 (peak activity).
    public let level: Int

    public init(id: String, dayStart: Date, playCount: Int, listenSeconds: TimeInterval, level: Int) {
        self.id = id
        self.dayStart = dayStart
        self.playCount = playCount
        self.listenSeconds = listenSeconds
        self.level = level
    }
}

public struct ListeningHeatmapSummary: Equatable, Sendable {
    public let cells: [ListeningHeatmapCell]
    /// Number of blank leading weekday slots (0 = Sunday .. 6 = Saturday) for calendar row alignment.
    public let leadingWeekdayOffset: Int
    public let activeDays: Int
    public let currentStreakDays: Int
    public let longestStreakDays: Int
    public let totalPlays: Int
    public let totalListenSeconds: TimeInterval

    public init(
        cells: [ListeningHeatmapCell],
        leadingWeekdayOffset: Int = 0,
        activeDays: Int,
        currentStreakDays: Int,
        longestStreakDays: Int,
        totalPlays: Int,
        totalListenSeconds: TimeInterval
    ) {
        self.cells = cells
        self.leadingWeekdayOffset = max(0, min(6, leadingWeekdayOffset))
        self.activeDays = activeDays
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.totalPlays = totalPlays
        self.totalListenSeconds = totalListenSeconds
    }
}

public enum ListeningHeatmapBuilder {
    public static func build365DayHeatmap(
        dailyEntries: [(dayStart: Date, playCount: Int, listenSeconds: TimeInterval)],
        relativeTo now: Date = Date()
    ) -> ListeningHeatmapSummary {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt

        func dayKey(_ date: Date) -> String {
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
        }

        let todayComps = cal.dateComponents([.year, .month, .day], from: now)
        let todayStart = cal.date(from: todayComps) ?? now

        var aggregated: [String: (plays: Int, seconds: TimeInterval)] = [:]
        for item in dailyEntries {
            guard item.playCount > 0 || item.listenSeconds > 0 else { continue }
            let key = dayKey(item.dayStart)
            var cur = aggregated[key] ?? (0, 0)
            cur.plays += max(0, item.playCount)
            cur.seconds += max(0, item.listenSeconds)
            aggregated[key] = cur
        }

        var rawDays: [(key: String, date: Date, plays: Int, seconds: TimeInterval)] = []
        rawDays.reserveCapacity(365)
        for offset in stride(from: 364, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: todayStart) else { continue }
            let key = dayKey(day)
            let stats = aggregated[key] ?? (0, 0)
            rawDays.append((key, day, stats.plays, stats.seconds))
        }

        let maxPlays = rawDays.map(\.plays).max() ?? 0
        var activeDays = 0
        var totalPlays = 0
        var totalSeconds: TimeInterval = 0
        var longestStreak = 0
        var runningStreak = 0
        var cells: [ListeningHeatmapCell] = []
        cells.reserveCapacity(rawDays.count)

        for entry in rawDays {
            let active = entry.plays > 0 || entry.seconds > 0
            if active {
                activeDays += 1
                runningStreak += 1
                if runningStreak > longestStreak { longestStreak = runningStreak }
            } else {
                runningStreak = 0
            }
            totalPlays += entry.plays
            totalSeconds += entry.seconds

            let level: Int
            if !active {
                level = 0
            } else if entry.plays == 0 {
                // Listen-only day (e.g. continuing a track across midnight) still registers as active level 1.
                level = 1
            } else if maxPlays <= 3 {
                level = min(4, entry.plays)
            } else {
                let ratio = Double(entry.plays) / Double(maxPlays)
                switch ratio {
                case ...0.25: level = 1
                case ...0.50: level = 2
                case ...0.75: level = 3
                default: level = 4
                }
            }
            cells.append(ListeningHeatmapCell(
                id: entry.key,
                dayStart: entry.date,
                playCount: entry.plays,
                listenSeconds: entry.seconds,
                level: level
            ))
        }

        // Current streak counts consecutive active days ending today (or yesterday if today hasn't started yet).
        var currentStreak = 0
        if let last = cells.last {
            var idx = cells.count - 1
            if last.level == 0 && idx > 0 && cells[idx - 1].level > 0 {
                idx -= 1
            }
            while idx >= 0 && cells[idx].level > 0 {
                currentStreak += 1
                idx -= 1
            }
        }

        let leadingOffset: Int
        if let firstDate = cells.first?.dayStart {
            // Gregorian weekday: 1 = Sunday ... 7 = Saturday -> 0...6
            leadingOffset = max(0, (cal.component(.weekday, from: firstDate) - 1) % 7)
        } else {
            leadingOffset = 0
        }

        return ListeningHeatmapSummary(
            cells: cells,
            leadingWeekdayOffset: leadingOffset,
            activeDays: activeDays,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            totalPlays: totalPlays,
            totalListenSeconds: totalSeconds
        )
    }
}

// MARK: - Forgotten Tracks Daily Recommender

public struct ForgottenTrackPick: Identifiable, Equatable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let dormantDays: Int?
    public let pastPlayCount: Int
    public let reasonText: String

    public init(track: Track, dormantDays: Int?, pastPlayCount: Int, reasonText: String) {
        self.track = track
        self.dormantDays = dormantDays
        self.pastPlayCount = pastPlayCount
        self.reasonText = reasonText
    }
}

public enum ForgottenTracksRecommender {
    public static func recommend(
        candidates: [Track],
        lastPlayedAtByKey: [String: Date],
        playCountByKey: [String: Int],
        ratingByKey: [String: Int] = [:],
        minDormantDays: Int = 30,
        limit: Int = 8,
        referenceDate: Date = Date()
    ) -> [ForgottenTrackPick] {
        guard !candidates.isEmpty, limit > 0 else { return [] }

        let comps = Calendar.current.dateComponents([.year, .month, .day], from: referenceDate)
        let daySeed = String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)

        var seen = Set<String>()
        var dormantScored: [(pick: ForgottenTrackPick, score: Double)] = []
        var unplayedScored: [(pick: ForgottenTrackPick, score: Double)] = []

        for track in candidates {
            let key = "\(track.sourceId)::\(track.id)"
            guard seen.insert(key).inserted else { continue }

            let pastPlays = playCountByKey[key] ?? 0
            let rating = ratingByKey[key] ?? 0
            let dailyJitter = deterministicUnitHash(seed: "\(daySeed)|\(key)")

            if let lastPlayed = lastPlayedAtByKey[key] {
                let elapsedDays = Int(referenceDate.timeIntervalSince(lastPlayed) / 86400.0)
                guard elapsedDays >= minDormantDays else { continue }
                let affinity = Double(min(30, pastPlays)) * 1.6 + Double(rating) * 4.0 + min(12.0, Double(elapsedDays) / 15.0)
                let score = affinity + dailyJitter * 10.0
                let reason = pastPlays > 1
                    ? "已沉睡 \(elapsedDays) 天 · 曾听 \(pastPlays) 次"
                    : "已沉睡 \(elapsedDays) 天"
                dormantScored.append((
                    ForgottenTrackPick(track: track, dormantDays: elapsedDays, pastPlayCount: pastPlays, reasonText: reason),
                    score
                ))
            } else {
                let score = Double(rating) * 4.0 + dailyJitter * 10.0
                unplayedScored.append((
                    ForgottenTrackPick(track: track, dormantDays: nil, pastPlayCount: 0, reasonText: "曲库珍藏 · 尚未播放"),
                    score
                ))
            }
        }

        dormantScored.sort { $0.score > $1.score }
        unplayedScored.sort { $0.score > $1.score }

        var result = dormantScored.prefix(limit).map(\.pick)
        if result.count < limit {
            let needed = limit - result.count
            result.append(contentsOf: unplayedScored.prefix(needed).map(\.pick))
        }
        return result
    }

    private static func deterministicUnitHash(seed: String) -> Double {
        let digest = SHA256.hash(data: Data(seed.utf8))
        var value: UInt64 = 0
        for byte in digest.prefix(8) {
            value = (value << 8) | UInt64(byte)
        }
        return Double(value % 10_000) / 10_000.0
    }
}
