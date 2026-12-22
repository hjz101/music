import Foundation

// MARK: - Credits Models

public enum CreditRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case lyricist
    case composer
    case arranger
    case producer
    case mixing
    case mastering
    case recording
    case performer
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lyricist: return "作词"
        case .composer: return "作曲"
        case .arranger: return "编曲"
        case .producer: return "制作人"
        case .mixing: return "混音"
        case .mastering: return "母带"
        case .recording: return "录音"
        case .performer: return "演奏 / 和声"
        case .other: return "制作信息"
        }
    }

    public var systemImage: String {
        switch self {
        case .lyricist: return "pencil.line"
        case .composer: return "music.quarternote.3"
        case .arranger: return "pianokeys"
        case .producer: return "slider.horizontal.3"
        case .mixing: return "waveform.path.ecg"
        case .mastering: return "dial.high.fill"
        case .recording: return "mic.fill"
        case .performer: return "guitars.fill"
        case .other: return "info.circle"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .lyricist: return 0
        case .composer: return 1
        case .arranger: return 2
        case .producer: return 3
        case .mixing: return 4
        case .mastering: return 5
        case .recording: return 6
        case .performer: return 7
        case .other: return 8
        }
    }
}

public struct TrackCreditEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let role: CreditRole
    public let roleLabel: String
    public let names: [String]

    public init(role: CreditRole, roleLabel: String? = nil, names: [String]) {
        let label = roleLabel ?? role.displayName
        self.id = "\(role.rawValue)::\(label)"
        self.role = role
        self.roleLabel = label
        self.names = names
    }
}

public struct TrackCreditsSummary: Equatable, Sendable {
    public let trackTitle: String
    public let artist: String
    public let album: String?
    public let releaseYear: Int?
    public let releaseDateText: String?
    public let entries: [TrackCreditEntry]

    public var isEmpty: Bool { entries.isEmpty }

    public init(
        trackTitle: String,
        artist: String,
        album: String? = nil,
        releaseYear: Int? = nil,
        releaseDateText: String? = nil,
        entries: [TrackCreditEntry]
    ) {
        self.trackTitle = trackTitle
        self.artist = artist
        self.album = album
        self.releaseYear = releaseYear
        self.releaseDateText = releaseDateText
        self.entries = entries
    }
}

// MARK: - Artist Discography Timeline Models

public struct DiscographyAlbumGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let albumTitle: String
    public let releaseYear: Int?
    public let releaseDateText: String?
    public let artworkURL: URL?
    public let tracks: [Track]

    public init(
        id: String,
        albumTitle: String,
        releaseYear: Int? = nil,
        releaseDateText: String? = nil,
        artworkURL: URL? = nil,
        tracks: [Track]
    ) {
        self.id = id
        self.albumTitle = albumTitle
        self.releaseYear = releaseYear
        self.releaseDateText = releaseDateText
        self.artworkURL = artworkURL
        self.tracks = tracks
    }
}

public struct DiscographyYearSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let year: Int?
    public let albums: [DiscographyAlbumGroup]

    public var trackCount: Int {
        albums.reduce(0) { $0 + $1.tracks.count }
    }

    public var displayTitle: String {
        year.map { "\($0)" } ?? "未知年份"
    }

    public init(year: Int?, albums: [DiscographyAlbumGroup]) {
        self.id = year.map(String.init) ?? "unknown"
        self.year = year
        self.albums = albums
    }
}

public struct ArtistDiscographyTimeline: Equatable, Sendable {
    public let artistName: String
    public let totalTracks: Int
    public let totalAlbums: Int
    public let yearRangeText: String?
    public let sections: [DiscographyYearSection]

    public init(
        artistName: String,
        totalTracks: Int,
        totalAlbums: Int,
        yearRangeText: String? = nil,
        sections: [DiscographyYearSection]
    ) {
        self.artistName = artistName
        self.totalTracks = totalTracks
        self.totalAlbums = totalAlbums
        self.yearRangeText = yearRangeText
        self.sections = sections
    }
}

// MARK: - Service

public enum TrackCreditsAndTimelineService {
    private static let roleAliases: [(keywords: [String], role: CreditRole)] = [
        (["作词", "填词", "词", "lyricist", "lyrics by", "lyrics", "words by", "words"], .lyricist),
        (["作曲", "谱曲", "曲", "composer", "composed by", "music by", "music"], .composer),
        (["编曲", "编配", "arranger", "arranged by", "arrangement"], .arranger),
        (["制作人", "出品人", "监制", "联合制作人", "执行制作人", "producer", "produced by", "executive producer"], .producer),
        (["混音", "混音师", "混音工程", "缩混", "mixing", "mixed by", "mixing engineer", "mix"], .mixing),
        (["母带", "母带处理", "母带工程师", "mastering", "mastered by", "mastering engineer"], .mastering),
        (["录音", "录音师", "人声录音", "recording", "recorded by", "recording engineer"], .recording),
        (["吉他", "钢琴", "贝斯", "鼓", "弦乐", "和声", "配唱", "guitar", "piano", "bass", "drums", "vocals", "backing vocals"], .performer)
    ]

    public static func parseCredits(
        fromRawLyric rawLyric: String?,
        track: Track? = nil
    ) -> TrackCreditsSummary {
        var namesByRole: [CreditRole: [String]] = [:]
        var seenByRole: [CreditRole: Set<String>] = [:]

        func appendCredit(role: CreditRole, rawNames: String) {
            let names = splitPersonNames(rawNames)
            guard !names.isEmpty else { return }
            var list = namesByRole[role] ?? []
            var seen = seenByRole[role] ?? []
            for name in names {
                let norm = name.lowercased()
                if seen.insert(norm).inserted {
                    list.append(name)
                }
            }
            namesByRole[role] = list
            seenByRole[role] = seen
        }

        if let payload = track?.rawPayload {
            let fieldMap: [(keys: [String], role: CreditRole)] = [
                (["lyricist", "lyrics", "作词"], .lyricist),
                (["composer", "music", "作曲"], .composer),
                (["arranger", "arrangement", "编曲"], .arranger),
                (["producer", "制作人"], .producer),
                (["mixing", "mixer", "混音"], .mixing),
                (["mastering", "母带"], .mastering),
                (["recording", "录音"], .recording)
            ]
            for (keys, role) in fieldMap {
                for key in keys {
                    if let val = payload[key]?.stringValue {
                        appendCredit(role: role, rawNames: val)
                    } else if case .array(let arr)? = payload[key] {
                        let joined = arr.compactMap(\.stringValue).joined(separator: " / ")
                        appendCredit(role: role, rawNames: joined)
                    }
                }
            }
            if let creditsText = payload["credits"]?.stringValue {
                parseCreditLines(creditsText, into: appendCredit)
            }
        }

        if let rawLyric, !rawLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parseCreditLines(rawLyric, into: appendCredit)
        }

        let entries = namesByRole
            .map { role, names in
                TrackCreditEntry(role: role, roleLabel: role.displayName, names: names)
            }
            .sorted { $0.role.sortOrder < $1.role.sortOrder }

        let releaseInfo: (year: Int?, dateText: String?) = track.map { extractReleaseYear(from: $0, rawLyric: rawLyric) } ?? (year: nil, dateText: nil)
        return TrackCreditsSummary(
            trackTitle: track?.title ?? "",
            artist: track?.artist ?? "",
            album: track?.album,
            releaseYear: releaseInfo.year,
            releaseDateText: releaseInfo.dateText,
            entries: entries
        )
    }

    public static func extractReleaseYear(
        from track: Track,
        rawLyric: String? = nil
    ) -> (year: Int?, dateText: String?) {
        if let payload = track.rawPayload {
            let numericYearKeys = ["year", "releaseYear", "release_year", "albumYear"]
            for key in numericYearKeys {
                if let num = payload[key]?.doubleValue {
                    let y = Int(num)
                    if (1900...2100).contains(y) {
                        return (y, "\(y)")
                    }
                }
                if let str = payload[key]?.stringValue,
                   let parsed = parseYearAndDate(from: str) {
                    return parsed
                }
            }

            let dateKeys = ["releaseDate", "release_date", "time_public", "publishDate", "date", "publishTime", "publish_time", "albumPublishTime"]
            for key in dateKeys {
                if let str = payload[key]?.stringValue,
                   let parsed = parseYearAndDate(from: str) {
                    return parsed
                }
                if let num = payload[key]?.doubleValue, num > 0 {
                    if let parsed = parseTimestamp(num) {
                        return parsed
                    }
                }
            }
        }

        if let album = track.album, let parsed = extractBracketedYear(from: album) {
            return (parsed, "\(parsed)")
        }
        if let rawLyric, let parsed = extractBracketedYear(from: rawLyric) {
            return (parsed, "\(parsed)")
        }
        return (nil, nil)
    }

    public static func buildDiscographyTimeline(
        artistName: String,
        tracks: [Track]
    ) -> ArtistDiscographyTimeline {
        let cleanArtist = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanArtist.isEmpty else {
            return ArtistDiscographyTimeline(
                artistName: artistName,
                totalTracks: 0,
                totalAlbums: 0,
                yearRangeText: nil,
                sections: []
            )
        }

        let targetLower = cleanArtist.lowercased()
        let artistMatches: [Track] = tracks.filter { track in
            let full = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if full == targetLower { return true }
            return EntityDetailAggregator.splitArtistNames(track.artist).contains {
                $0.lowercased() == targetLower
            }
        }

        var seenTrackKeys: Set<String> = []
        var seenTitleAlbum: Set<String> = []
        var uniqueTracks: [Track] = []

        for track in artistMatches {
            let key = "\(track.sourceId)::\(track.id)"
            guard seenTrackKeys.insert(key).inserted else { continue }
            let normTitle = TrackNormalization.normalizeTitle(track.title)
            let normAlbum = (track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let contentKey = "\(normTitle)|\(normAlbum)"
            if !normTitle.isEmpty && !seenTitleAlbum.insert(contentKey).inserted {
                continue
            }
            uniqueTracks.append(track)
        }

        struct AlbumBucket {
            let albumTitle: String
            var releaseYear: Int?
            var releaseDateText: String?
            var artworkURL: URL?
            var tracks: [Track]
        }

        var bucketsByKey: [String: AlbumBucket] = [:]
        for track in uniqueTracks {
            let rawAlbum = track.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let albumTitle = EntityDetailAggregator.isMeaningfulName(rawAlbum) ? rawAlbum : "单曲 / 精选"
            let (year, dateText) = extractReleaseYear(from: track)
            let bucketKey = albumTitle.lowercased()

            if var existing = bucketsByKey[bucketKey] {
                existing.tracks.append(track)
                if existing.artworkURL == nil { existing.artworkURL = track.artworkURL }
                if existing.releaseYear == nil, let year {
                    existing.releaseYear = year
                    existing.releaseDateText = dateText
                } else if let existingDate = existing.releaseDateText,
                          let newDate = dateText,
                          newDate.count > existingDate.count {
                    existing.releaseDateText = newDate
                }
                bucketsByKey[bucketKey] = existing
            } else {
                bucketsByKey[bucketKey] = AlbumBucket(
                    albumTitle: albumTitle,
                    releaseYear: year,
                    releaseDateText: dateText,
                    artworkURL: track.artworkURL,
                    tracks: [track]
                )
            }
        }

        var albumsByYear: [Int?: [DiscographyAlbumGroup]] = [:]
        for (key, bucket) in bucketsByKey {
            let sortedTracks = bucket.tracks.sorted { lhs, rhs in
                let lt = lhs.rawPayload?["trackNumber"]?.doubleValue ?? Double.greatestFiniteMagnitude
                let rt = rhs.rawPayload?["trackNumber"]?.doubleValue ?? Double.greatestFiniteMagnitude
                if lt != rt { return lt < rt }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            let group = DiscographyAlbumGroup(
                id: "\(bucket.releaseYear.map(String.init) ?? "unknown")::\(key)",
                albumTitle: bucket.albumTitle,
                releaseYear: bucket.releaseYear,
                releaseDateText: bucket.releaseDateText,
                artworkURL: bucket.artworkURL,
                tracks: sortedTracks
            )
            albumsByYear[bucket.releaseYear, default: []].append(group)
        }

        let knownYears = albumsByYear.keys.compactMap { $0 }.sorted(by: >)
        var sections: [DiscographyYearSection] = []
        for year in knownYears {
            let albums = (albumsByYear[year] ?? []).sorted { lhs, rhs in
                if let ld = lhs.releaseDateText, let rd = rhs.releaseDateText, ld != rd {
                    return ld > rd
                }
                return lhs.albumTitle.localizedCaseInsensitiveCompare(rhs.albumTitle) == .orderedAscending
            }
            sections.append(DiscographyYearSection(year: year, albums: albums))
        }
        if let unknownAlbums = albumsByYear[nil], !unknownAlbums.isEmpty {
            let sorted = unknownAlbums.sorted {
                $0.albumTitle.localizedCaseInsensitiveCompare($1.albumTitle) == .orderedAscending
            }
            sections.append(DiscographyYearSection(year: nil, albums: sorted))
        }

        let yearRangeText: String? = {
            guard let newest = knownYears.first, let oldest = knownYears.last else { return nil }
            return newest == oldest ? "\(newest)" : "\(oldest) — \(newest)"
        }()

        return ArtistDiscographyTimeline(
            artistName: cleanArtist,
            totalTracks: uniqueTracks.count,
            totalAlbums: bucketsByKey.count,
            yearRangeText: yearRangeText,
            sections: sections
        )
    }

    // MARK: - Private Parsing Helpers

    private static func parseCreditLines(
        _ rawText: String,
        into appendCredit: (CreditRole, String) -> Void
    ) {
        let normalizedNewlines = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for rawLine in normalizedNewlines.components(separatedBy: "\n") {
            let stripped = stripLRCMarkers(from: rawLine)
            guard !stripped.isEmpty, stripped.count <= 160 else { continue }

            let segments = splitCompoundCreditSegments(stripped)
            for segment in segments {
                parseSingleCreditSegment(segment, into: appendCredit)
            }
        }
    }

    private static func stripLRCMarkers(from line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("["), s.hasSuffix("]"),
           let colonIdx = s.firstIndex(of: ":") {
            let tag = String(s[s.index(after: s.startIndex)..<colonIdx]).lowercased()
            if ["ti", "ar", "al", "by", "offset", "re", "ve", "length"].contains(tag) {
                return ""
            }
        }
        s = s.replacingOccurrences(of: "\\[\\d{1,3}:\\d{2}(?:[.:]\\d{1,3})?\\]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "<\\d{1,3}:\\d{2}(?:[.:]\\d{1,3})?>", with: "", options: .regularExpression)
        if s.hasPrefix("{"), s.hasSuffix("}") { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitCompoundCreditSegments(_ line: String) -> [String] {
        let separators = [" / ", " | ", "；", "; "]
        for sep in separators {
            if line.contains(sep) {
                let parts = line.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                let colonCount = parts.filter { $0.contains(":") || $0.contains("：") }.count
                if colonCount >= 2 {
                    return parts
                }
            }
        }
        return [line]
    }

    private static func parseSingleCreditSegment(
        _ segment: String,
        into appendCredit: (CreditRole, String) -> Void
    ) {
        let colonRange = segment.range(of: "：") ?? segment.range(of: ":")
        guard let colonRange else { return }

        let rawLabel = String(segment[..<colonRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawValue = String(segment[colonRange.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawLabel.isEmpty, !rawValue.isEmpty else { return }
        guard rawLabel.count <= 28 else { return }

        let lowerLabel = rawLabel.lowercased()
        if lowerLabel == "词曲" || lowerLabel == "作词作曲" || lowerLabel == "词/曲" || lowerLabel == "词、曲" {
            appendCredit(.lyricist, rawValue)
            appendCredit(.composer, rawValue)
            return
        }

        let roleParts = rawLabel
            .replacingOccurrences(of: "、", with: "/")
            .replacingOccurrences(of: "&", with: "/")
            .replacingOccurrences(of: "＆", with: "/")
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var matchedAny = false
        for part in roleParts {
            if let role = matchRole(forLabel: part) {
                appendCredit(role, rawValue)
                matchedAny = true
            }
        }
        if !matchedAny, let role = matchRole(forLabel: rawLabel) {
            appendCredit(role, rawValue)
        }
    }

    private static func matchRole(forLabel label: String) -> CreditRole? {
        let clean = label
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard !clean.isEmpty else { return nil }

        for entry in roleAliases {
            for keyword in entry.keywords {
                if clean == keyword || clean.hasPrefix(keyword + " ") || clean.hasSuffix(" " + keyword) {
                    return entry.role
                }
                if keyword.count >= 2 && clean.contains(keyword) {
                    return entry.role
                }
            }
        }
        return nil
    }

    private static func splitPersonNames(_ raw: String) -> [String] {
        let cleaned = raw
            .replacingOccurrences(of: "、", with: "/")
            .replacingOccurrences(of: "，", with: "/")
            .replacingOccurrences(of: ",", with: "/")
            .replacingOccurrences(of: "&", with: "/")
            .replacingOccurrences(of: "＆", with: "/")
            .replacingOccurrences(of: "；", with: "/")
            .replacingOccurrences(of: ";", with: "/")
            .replacingOccurrences(of: "｜", with: "/")
            .replacingOccurrences(of: "|", with: "/")

        var seen: Set<String> = []
        var result: [String] = []
        for part in cleaned.split(separator: "/") {
            let trimmed = part.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "()（）[]【】")))
            guard !trimmed.isEmpty, trimmed.count <= 48 else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func parseYearAndDate(from raw: String) -> (year: Int, dateText: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.allSatisfy(\.isNumber), trimmed.count >= 9, let num = Double(trimmed) {
            return parseTimestamp(num)
        }

        if let range = trimmed.range(of: "(?:19|20)\\d{2}(?:[-/.]\\d{1,2}(?:[-/.]\\d{1,2})?)?", options: .regularExpression) {
            let matched = String(trimmed[range])
            let yearStr = String(matched.prefix(4))
            if let y = Int(yearStr), (1900...2100).contains(y) {
                let normalizedDate = matched
                    .replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ".", with: "-")
                return (y, normalizedDate)
            }
        }
        return nil
    }

    private static func parseTimestamp(_ value: Double) -> (year: Int, dateText: String)? {
        let seconds = value > 100_000_000_000 ? (value / 1000.0) : value
        guard seconds > 0 else { return nil }
        let date = Date(timeIntervalSince1970: seconds)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, (1950...2100).contains(y),
              let m = comps.month, let d = comps.day else {
            return nil
        }
        return (y, String(format: "%04d-%02d-%02d", y, m, d))
    }

    private static func extractBracketedYear(from text: String) -> Int? {
        if let range = text.range(of: "[\\(（\\[【]((?:19|20)\\d{2})[\\)）\\]】]", options: .regularExpression) {
            let digits = text[range].filter(\.isNumber)
            if let y = Int(digits), (1950...2100).contains(y) {
                return y
            }
        }
        return nil
    }
}
