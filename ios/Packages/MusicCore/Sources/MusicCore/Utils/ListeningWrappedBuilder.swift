import Foundation

public struct ListeningWrappedReport: Equatable, Sendable {
    public let periodLabel: String
    public let totalPlays: Int
    public let uniqueTrackCount: Int
    public let totalMinutes: Int
    public let equivalentMovies: Double
    public let topTrack: TopTrackStat?
    public let topArtist: TopArtistStat?
    public let topFiveTracks: [TopTrackStat]
    /// 24 elements for hours 0...23
    public let hourlyPlays: [Int]
    public let peakHour: Int
    public let peakHourPeriodLabel: String
    public let personaTitle: String
    public let personaSubtitle: String
    public let personaBadges: [String]

    public init(
        periodLabel: String,
        totalPlays: Int,
        uniqueTrackCount: Int,
        totalMinutes: Int,
        equivalentMovies: Double,
        topTrack: TopTrackStat?,
        topArtist: TopArtistStat?,
        topFiveTracks: [TopTrackStat],
        hourlyPlays: [Int],
        peakHour: Int,
        peakHourPeriodLabel: String,
        personaTitle: String,
        personaSubtitle: String,
        personaBadges: [String]
    ) {
        self.periodLabel = periodLabel
        self.totalPlays = totalPlays
        self.uniqueTrackCount = uniqueTrackCount
        self.totalMinutes = totalMinutes
        self.equivalentMovies = equivalentMovies
        self.topTrack = topTrack
        self.topArtist = topArtist
        self.topFiveTracks = topFiveTracks
        self.hourlyPlays = hourlyPlays
        self.peakHour = peakHour
        self.peakHourPeriodLabel = peakHourPeriodLabel
        self.personaTitle = personaTitle
        self.personaSubtitle = personaSubtitle
        self.personaBadges = personaBadges
    }
}

public enum ListeningWrappedBuilder {
    public static func build(
        periodLabel: String,
        stats: ListeningStats,
        playDates: [Date],
        calendar: Calendar = .current
    ) -> ListeningWrappedReport {
        var hourly = [Int](repeating: 0, count: 24)
        for date in playDates {
            let h = calendar.component(.hour, from: date)
            if (0..<24).contains(h) {
                hourly[h] += 1
            }
        }
        let peakHour = hourly.enumerated().max(by: { $0.element < $1.element })?.offset ?? 21
        let peakLabel = hourPeriodName(for: peakHour)
        let totalMinutes = max(0, Int((stats.totalListenSeconds / 60.0).rounded()))
        let movies = (Double(totalMinutes) / 110.0 * 10.0).rounded() / 10.0

        let (personaTitle, personaSubtitle, badges) = computePersona(
            stats: stats,
            peakHour: peakHour,
            peakLabel: peakLabel,
            totalMinutes: totalMinutes
        )

        return ListeningWrappedReport(
            periodLabel: periodLabel,
            totalPlays: stats.totalPlays,
            uniqueTrackCount: stats.uniqueTrackCount,
            totalMinutes: totalMinutes,
            equivalentMovies: movies,
            topTrack: stats.topTracks.first,
            topArtist: stats.topArtists.first,
            topFiveTracks: Array(stats.topTracks.prefix(5)),
            hourlyPlays: hourly,
            peakHour: peakHour,
            peakHourPeriodLabel: peakLabel,
            personaTitle: personaTitle,
            personaSubtitle: personaSubtitle,
            personaBadges: badges
        )
    }

    private static func hourPeriodName(for hour: Int) -> String {
        switch hour {
        case 0...4: return "凌晨深夜（\(hour):00）"
        case 5...8: return "清晨微光（\(hour):00）"
        case 9...11: return "上午专注（\(hour):00）"
        case 12...14: return "午后漫游（\(hour):00）"
        case 15...18: return "黄昏通勤（\(hour):00）"
        case 19...21: return "晚间黄金（\(hour):00）"
        default: return "深夜独享（\(hour):00）"
        }
    }

    private static func computePersona(
        stats: ListeningStats,
        peakHour: Int,
        peakLabel: String,
        totalMinutes: Int
    ) -> (String, String, [String]) {
        var badges: [String] = []
        if peakHour >= 22 || peakHour <= 4 {
            badges.append("深夜听觉动物")
        } else if peakHour >= 5 && peakHour <= 9 {
            badges.append("早起元气派")
        } else {
            badges.append("白昼陪伴者")
        }

        let localRatio = stats.totalPlays > 0 ? Double(stats.sourceCounts[.local] ?? 0) / Double(stats.totalPlays) : 0
        if localRatio >= 0.4 {
            badges.append("无损收藏家")
        } else if stats.uniqueTrackCount >= 30 {
            badges.append("曲库探索家")
        } else {
            badges.append("专情循环派")
        }

        if totalMinutes >= 600 {
            badges.append("沉浸 10h+")
        } else {
            badges.append(stats.recapPersonaTag)
        }

        if peakHour >= 22 || peakHour <= 4 {
            return (
                "深夜微光巡航者",
                "你的黄金听歌时段落在 \(peakLabel)，戴上耳机就是独属自己的宇宙。",
                Array(badges.prefix(3))
            )
        }
        if let first = stats.topTracks.first, stats.totalPlays >= 5, Double(first.playCount) / Double(stats.totalPlays) >= 0.3 {
            return (
                "深情单曲循环家",
                "遇到心头好绝不松手，一首歌足以撑起一整段记忆。",
                Array(badges.prefix(3))
            )
        }
        if localRatio >= 0.5 {
            return (
                "无损母带鉴赏家",
                "对音质与私藏曲库有着极高执念，偏爱掌控自己的离线音乐世界。",
                Array(badges.prefix(3))
            )
        }
        return (
            "全天候旋律漫游者",
            "在 \(peakLabel) 最常与音乐相遇，\(stats.uniqueTrackCount) 首不同曲目勾勒出你的日常声景。",
            Array(badges.prefix(3))
        )
    }
}
