import Foundation

// MARK: - Models

public struct TrackComment: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let author: String
    public let avatarURL: URL?
    public let content: String
    public let likedCount: Int
    public let timeMillis: Int64
    public let location: String?
    public let repliedAuthor: String?
    public let repliedContent: String?
    public let isHot: Bool

    public init(
        id: String,
        author: String,
        avatarURL: URL? = nil,
        content: String,
        likedCount: Int = 0,
        timeMillis: Int64 = 0,
        location: String? = nil,
        repliedAuthor: String? = nil,
        repliedContent: String? = nil,
        isHot: Bool = false
    ) {
        self.id = id
        self.author = author
        self.avatarURL = avatarURL
        self.content = content
        self.likedCount = likedCount
        self.timeMillis = timeMillis
        self.location = location
        self.repliedAuthor = repliedAuthor
        self.repliedContent = repliedContent
        self.isHot = isHot
    }
}

public struct TrackCommentPage: Equatable, Sendable {
    public let sourcePlatform: PlatformCode
    public let hotComments: [TrackComment]
    public let recentComments: [TrackComment]
    public let totalCount: Int
    public let hasMore: Bool

    public init(
        sourcePlatform: PlatformCode,
        hotComments: [TrackComment],
        recentComments: [TrackComment],
        totalCount: Int,
        hasMore: Bool
    ) {
        self.sourcePlatform = sourcePlatform
        self.hotComments = hotComments
        self.recentComments = recentComments
        self.totalCount = totalCount
        self.hasMore = hasMore
    }
}

public struct MusicVideoCandidate: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let platform: PlatformCode
    public let title: String
    public let artist: String
    public let coverURL: URL?
    public let durationSeconds: TimeInterval?
    public let playCount: Int?
    public let resolutions: [Int: URL]

    public init(
        id: String,
        platform: PlatformCode,
        title: String,
        artist: String,
        coverURL: URL? = nil,
        durationSeconds: TimeInterval? = nil,
        playCount: Int? = nil,
        resolutions: [Int: URL] = [:]
    ) {
        self.id = id
        self.platform = platform
        self.title = title
        self.artist = artist
        self.coverURL = coverURL
        self.durationSeconds = durationSeconds
        self.playCount = playCount
        self.resolutions = resolutions
    }

    public var sortedResolutions: [(quality: Int, url: URL)] {
        resolutions.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    public var bestPlayableURL: URL? {
        sortedResolutions.first?.url
    }
}

// MARK: - Service

/// Fetches song hot/recent comments and official MV stream URLs across platforms,
/// with automatic cross-platform matching for tracks from platforms without public comment/MV endpoints.
public struct TrackCommentsAndMVService: Sendable {
    private let httpClient: any HTTPBridgeClient

    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    public init(httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()) {
        self.httpClient = httpClient
    }

    // MARK: - Comments

    public func fetchComments(
        for track: Track,
        page: Int = 0,
        pageSize: Int = 20
    ) async throws -> TrackCommentPage {
        let safePage = max(0, page)
        let safeSize = min(50, max(5, pageSize))

        if track.platformCode == .wy, let wyId = numericNeteaseSongId(from: track) {
            return try await fetchNeteaseComments(songId: wyId, page: safePage, pageSize: safeSize)
        }

        if track.platformCode == .tx, let qqSongId = numericQQSongId(from: track) {
            if let qqPage = try? await fetchQQComments(songId: qqSongId, page: safePage, pageSize: safeSize),
               (!qqPage.hotComments.isEmpty || !qqPage.recentComments.isEmpty) {
                return qqPage
            }
        }

        // Cross-platform match to NetEase so tracks from KG/KW/MG/QS/Local still show rich hot comments.
        if let matchedWyId = await searchNeteaseSongId(for: track) {
            return try await fetchNeteaseComments(songId: matchedWyId, page: safePage, pageSize: safeSize)
        }

        return TrackCommentPage(
            sourcePlatform: track.platformCode ?? .wy,
            hotComments: [],
            recentComments: [],
            totalCount: 0,
            hasMore: false
        )
    }

    public func fetchNeteaseComments(
        songId: String,
        page: Int = 0,
        pageSize: Int = 20
    ) async throws -> TrackCommentPage {
        let offset = max(0, page) * max(1, pageSize)
        guard let url = URL(string: "https://music.163.com/api/v1/resource/comments/R_SO_4_\(songId)?limit=\(pageSize)&offset=\(offset)") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, referer: "https://music.163.com/", platform: .wy)
        let hotRaw = (json["hotComments"] as? [[String: Any]]) ?? []
        let recentRaw = (json["comments"] as? [[String: Any]]) ?? []
        let total = intVal(json["total"]) ?? (hotRaw.count + recentRaw.count)
        let more = (json["more"] as? Bool) ?? ((offset + recentRaw.count) < total)

        return TrackCommentPage(
            sourcePlatform: .wy,
            hotComments: hotRaw.compactMap { parseNeteaseComment($0, isHot: true) },
            recentComments: recentRaw.compactMap { parseNeteaseComment($0, isHot: false) },
            totalCount: total,
            hasMore: more
        )
    }

    public func fetchQQComments(
        songId: String,
        page: Int = 0,
        pageSize: Int = 20
    ) async throws -> TrackCommentPage {
        guard let url = URL(string: "https://c.y.qq.com/base/fcgi-bin/fcg_global_comment_h5.fcg?biztype=1&topid=\(songId)&cmd=8&pagenum=\(max(0, page))&pagesize=\(pageSize)&format=json") else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let json = try await sendJSON(url: url, referer: "https://y.qq.com/", platform: .tx)
        let hotList = ((json["hot_comment"] as? [String: Any])?["commentlist"] as? [[String: Any]]) ?? []
        let commentDict = json["comment"] as? [String: Any]
        let recentList = (commentDict?["commentlist"] as? [[String: Any]]) ?? []
        let total = intVal(commentDict?["commenttotal"]) ?? (hotList.count + recentList.count)
        let hasMore = ((page + 1) * pageSize) < total

        return TrackCommentPage(
            sourcePlatform: .tx,
            hotComments: hotList.compactMap { parseQQComment($0, isHot: true) },
            recentComments: recentList.compactMap { parseQQComment($0, isHot: false) },
            totalCount: total,
            hasMore: hasMore
        )
    }

    // MARK: - Music Videos (MV)

    public func resolveMusicVideos(for track: Track) async throws -> [MusicVideoCandidate] {
        var candidates: [MusicVideoCandidate] = []
        var seenIds = Set<String>()

        // 1. Direct MV ID lookup for NetEase tracks
        if track.platformCode == .wy,
           let wyId = numericNeteaseSongId(from: track),
           let directMvId = await fetchNeteaseDirectMVId(songId: wyId),
           let detail = try? await fetchNeteaseMVDetail(mvId: directMvId),
           detail.bestPlayableURL != nil {
            seenIds.insert(detail.id)
            candidates.append(detail)
        }

        // 2. Search NetEase MVs by title + artist and rank by similarity
        let cleanTitle = stripBrackets(track.title)
        let primaryArtist = EntityDetailAggregator.primaryArtistName(from: track.artist)
        let query = EntityDetailAggregator.isMeaningfulName(primaryArtist)
            ? "\(cleanTitle) \(primaryArtist)"
            : cleanTitle
        let searched = await searchNeteaseMVs(query: query, targetTitle: cleanTitle, targetArtist: primaryArtist)

        for item in searched where seenIds.insert(item.id).inserted {
            candidates.append(item)
        }

        // Hydrate stream URLs for the top candidate if it doesn't have resolutions yet
        if let first = candidates.first, first.bestPlayableURL == nil {
            if let hydrated = try? await fetchNeteaseMVDetail(mvId: first.id) {
                candidates[0] = hydrated
            }
        }
        return candidates
    }

    public func fetchNeteaseMVDetail(mvId: String) async throws -> MusicVideoCandidate {
        guard let url = URL(string: "https://music.163.com/api/mv/detail?id=\(mvId)&type=mp4") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, referer: "https://music.163.com/", platform: .wy)
        guard let data = json["data"] as? [String: Any] else {
            throw OfficialCatalogError.emptyResult(platform: .wy)
        }
        var resolutions: [Int: URL] = [:]
        if let brs = data["brs"] as? [String: Any] {
            for (k, v) in brs {
                if let q = Int(k),
                   let raw = stringVal(v), !raw.isEmpty,
                   let u = URL(string: raw.replacingOccurrences(of: "http://", with: "https://")) {
                    resolutions[q] = u
                }
            }
        }
        let title = stringVal(data["name"]) ?? "官方 MV"
        let artist = stringVal(data["artistName"]) ?? ""
        let cover = stringVal(data["cover"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        let durationSec = intVal(data["duration"]).map { TimeInterval($0) / 1000.0 }
        let playCount = intVal(data["playCount"])

        return MusicVideoCandidate(
            id: stringVal(data["id"]) ?? mvId,
            platform: .wy,
            title: title,
            artist: artist,
            coverURL: cover,
            durationSeconds: durationSec,
            playCount: playCount,
            resolutions: resolutions
        )
    }

    // MARK: - Helpers

    private func fetchNeteaseDirectMVId(songId: String) async -> String? {
        guard let url = URL(string: "https://music.163.com/api/song/detail?ids=%5B\(songId)%5D"),
              let json = try? await sendJSON(url: url, referer: "https://music.163.com/", platform: .wy),
              let songs = json["songs"] as? [[String: Any]],
              let first = songs.first,
              let mv = intVal(first["mvid"]), mv > 0 else {
            return nil
        }
        return String(mv)
    }

    private func searchNeteaseMVs(query: String, targetTitle: String, targetArtist: String) async -> [MusicVideoCandidate] {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.163.com/api/search/get?s=\(encoded)&type=1004&limit=12"),
              let json = try? await sendJSON(url: url, referer: "https://music.163.com/", platform: .wy),
              let result = json["result"] as? [String: Any],
              let mvs = result["mvs"] as? [[String: Any]] else {
            return []
        }

        let normTitle = targetTitle.lowercased()
        let normArtist = targetArtist.lowercased()

        let parsed: [(score: Int, candidate: MusicVideoCandidate)] = mvs.compactMap { item in
            guard let id = stringVal(item["id"]), let name = stringVal(item["name"]), !name.isEmpty else {
                return nil
            }
            let artist = stringVal(item["artistName"]) ?? ""
            let cover = stringVal(item["cover"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
            let durationSec = intVal(item["duration"]).map { TimeInterval($0) / 1000.0 }
            let playCount = intVal(item["playCount"])

            var score = 0
            let lowerName = name.lowercased()
            let lowerArtist = artist.lowercased()
            if lowerName == normTitle { score += 50 }
            else if lowerName.contains(normTitle) || normTitle.contains(lowerName) { score += 25 }
            if !normArtist.isEmpty {
                if lowerArtist == normArtist { score += 45 }
                else if lowerArtist.contains(normArtist) || normArtist.contains(lowerArtist) { score += 25 }
            }
            if let playCount, playCount > 100_000 { score += 10 }

            let cand = MusicVideoCandidate(
                id: id,
                platform: .wy,
                title: name,
                artist: artist,
                coverURL: cover,
                durationSeconds: durationSec,
                playCount: playCount
            )
            return (score, cand)
        }

        return parsed.sorted { $0.score > $1.score }.map(\.candidate)
    }

    private func searchNeteaseSongId(for track: Track) async -> String? {
        let query = LyricMatcher.buildSearchQuery(for: track)
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://music.163.com/api/search/get?s=\(encoded)&type=1&limit=5"),
              let json = try? await sendJSON(url: url, referer: "https://music.163.com/", platform: .wy),
              let result = json["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]], !songs.isEmpty else {
            return nil
        }

        let normTitle = LyricMatcher.normalizeTitle(track.title)
        let targetArtists = Set(LyricMatcher.primaryArtists(track.artist))

        var bestId: String?
        var bestScore = Int.min
        for song in songs {
            guard let id = stringVal(song["id"]) else { continue }
            let name = stringVal(song["name"]) ?? ""
            let artists = (song["artists"] as? [[String: Any]])?.compactMap { stringVal($0["name"]) } ?? []
            var score = 0
            if LyricMatcher.normalizeTitle(name) == normTitle { score += 40 }
            let songArtists = Set(artists.flatMap { LyricMatcher.primaryArtists($0) })
            if !targetArtists.isDisjoint(with: songArtists) { score += 40 }
            if let dur = track.duration, let ms = intVal(song["duration"]), ms > 0 {
                let diff = abs(Double(ms) / 1000.0 - dur)
                if diff <= 3.0 { score += 20 }
            }
            if score > bestScore {
                bestScore = score
                bestId = id
            }
        }
        return bestId
    }

    private func parseNeteaseComment(_ dict: [String: Any], isHot: Bool) -> TrackComment? {
        guard let content = stringVal(dict["content"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            return nil
        }
        let id = stringVal(dict["commentId"]) ?? UUID().uuidString
        let user = dict["user"] as? [String: Any]
        let author = stringVal(user?["nickname"]) ?? "网易云乐迷"
        let avatar = stringVal(user?["avatarUrl"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        let likes = intVal(dict["likedCount"]) ?? 0
        let timeMs = int64Val(dict["time"]) ?? 0
        let location = (dict["ipLocation"] as? [String: Any]).flatMap { stringVal($0["location"]) }
        let beReplied = (dict["beReplied"] as? [[String: Any]])?.first
        let repliedAuthor = (beReplied?["user"] as? [String: Any]).flatMap { stringVal($0["nickname"]) }
        let repliedContent = stringVal(beReplied?["content"])?.trimmingCharacters(in: .whitespacesAndNewlines)

        return TrackComment(
            id: "\(isHot ? "hot" : "rec")_\(id)",
            author: author,
            avatarURL: avatar,
            content: content,
            likedCount: likes,
            timeMillis: timeMs,
            location: (location?.isEmpty == false) ? location : nil,
            repliedAuthor: repliedAuthor,
            repliedContent: (repliedContent?.isEmpty == false) ? repliedContent : nil,
            isHot: isHot
        )
    }

    private func parseQQComment(_ dict: [String: Any], isHot: Bool) -> TrackComment? {
        guard let rawContent = stringVal(dict["rootcommentcontent"]) ?? stringVal(dict["middlecommentcontent"]),
              !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let cleaned = rawContent
            .replacingOccurrences(of: "\\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = stringVal(dict["commentid"]) ?? UUID().uuidString
        let author = stringVal(dict["nick"]) ?? "QQ音乐乐迷"
        let avatar = stringVal(dict["avatarurl"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        let likes = intVal(dict["praisenum"]) ?? 0
        let timeSec = int64Val(dict["time"]) ?? 0

        return TrackComment(
            id: "\(isHot ? "hot" : "rec")_\(id)",
            author: author,
            avatarURL: avatar,
            content: cleaned,
            likedCount: likes,
            timeMillis: timeSec > 10_000_000_000 ? timeSec : timeSec * 1000,
            isHot: isHot
        )
    }

    private func numericNeteaseSongId(from track: Track) -> String? {
        let candidate = track.resolverSongId.trimmingCharacters(in: .whitespacesAndNewlines)
        return (!candidate.isEmpty && candidate.allSatisfy(\.isNumber)) ? candidate : nil
    }

    private func numericQQSongId(from track: Track) -> String? {
        if let raw = track.rawPayload?["songid"]?.stringValue, !raw.isEmpty, raw.allSatisfy(\.isNumber) {
            return raw
        }
        if let raw = track.rawPayload?["id"]?.stringValue, !raw.isEmpty, raw.allSatisfy(\.isNumber) {
            return raw
        }
        if track.id.allSatisfy(\.isNumber), !track.id.isEmpty {
            return track.id
        }
        return nil
    }

    private func stripBrackets(_ title: String) -> String {
        title
            .replacingOccurrences(of: #"\s*[\(\[（【《<].*?[\)\]）】》>]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sendJSON(url: URL, referer: String, platform: PlatformCode) async throws -> [String: Any] {
        var headers: [String: String] = [
            "User-Agent": Self.desktopUA,
            "Referer": referer,
            "Accept": "application/json, text/plain, */*"
        ]
        if let cookie = PlatformCookieVault.shared.cookieHeader(for: platform), !cookie.isEmpty {
            headers["Cookie"] = cookie
        }
        let req = HTTPBridgeRequest(url: url, method: "GET", headers: headers, timeoutSeconds: 12)
        let resp = try await httpClient.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw OfficialCatalogError.httpError(statusCode: resp.statusCode, platform: platform)
        }
        guard let dict = (try? JSONSerialization.jsonObject(with: resp.bodyData)) as? [String: Any] else {
            throw OfficialCatalogError.invalidResponse(platform: platform)
        }
        return dict
    }

    private func stringVal(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private func intVal(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    private func int64Val(_ value: Any?) -> Int64? {
        if let i = value as? Int64 { return i }
        if let i = value as? Int { return Int64(i) }
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) }
        return nil
    }
}
