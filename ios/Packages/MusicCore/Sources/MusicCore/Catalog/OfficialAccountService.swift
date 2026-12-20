import Foundation

/// Authenticated official platform API service for verifying login sessions, fetching a user's
/// personal playlists, and resolving playable audio URLs via official logged-in endpoints.
public struct OfficialAccountService: Sendable {
    private let httpClient: any HTTPBridgeClient
    private let vault: PlatformCookieVault

    private static let defaultUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        vault: PlatformCookieVault = .shared
    ) {
        self.httpClient = httpClient
        self.vault = vault
    }

    // MARK: - 1. Verify Account Session from Cookie

    public func verifySession(platform: PlatformCode, cookieHeader: String) async -> PlatformAccountSession {
        let cleaned = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        switch platform {
        case .wy:
            if let profile = await fetchNeteaseProfile(cookie: cleaned) {
                return profile
            }
            return PlatformAccountSession(
                platform: .wy,
                userId: PlatformCookieVault.extractCookieValue(named: "uid", from: cleaned),
                nickname: "网易云音乐账号",
                isVIPHint: false
            )
        case .tx:
            let rawUin = PlatformCookieVault.extractCookieValue(named: "uin", from: cleaned)
                ?? PlatformCookieVault.extractCookieValue(named: "p_uin", from: cleaned)
                ?? PlatformCookieVault.extractCookieValue(named: "wxuin", from: cleaned)
            let numericUin = rawUin?.filter(\.isNumber)
            if let numericUin, !numericUin.isEmpty, let profile = await fetchQQProfile(uin: numericUin, cookie: cleaned) {
                return profile
            }
            return PlatformAccountSession(
                platform: .tx,
                userId: numericUin?.isEmpty == false ? numericUin : rawUin,
                nickname: (numericUin?.isEmpty == false) ? "QQ音乐 (\(numericUin!))" : "QQ 音乐账号",
                avatarURL: Self.qqFallbackAvatarURL(uin: numericUin),
                isVIPHint: false
            )
        case .kg:
            let uid = PlatformCookieVault.extractCookieValue(named: "KugooID", from: cleaned)
                ?? PlatformCookieVault.extractCookieValue(named: "userid", from: cleaned)
            return PlatformAccountSession(
                platform: .kg,
                userId: uid,
                nickname: uid.map { "酷狗账号 (\($0))" } ?? "酷狗音乐账号"
            )
        case .kw:
            let uid = PlatformCookieVault.extractCookieValue(named: "userid", from: cleaned)
                ?? PlatformCookieVault.extractCookieValue(named: "uid", from: cleaned)
            return PlatformAccountSession(
                platform: .kw,
                userId: uid,
                nickname: uid.map { "酷我账号 (\($0))" } ?? "酷我音乐账号"
            )
        case .mg:
            return PlatformAccountSession(platform: .mg, userId: nil, nickname: "咪咕音乐账号")
        case .qs:
            return PlatformAccountSession(platform: .qs, userId: nil, nickname: "汽水音乐账号")
        case .custom:
            return PlatformAccountSession(platform: platform, userId: nil, nickname: "自定义账号")
        }
    }

    // MARK: - 2. Fetch Logged-In User's Playlists

    public func fetchUserPlaylists(platform: PlatformCode, session: PlatformAccountSession) async throws -> [RemotePlaylist] {
        guard let cookie = vault.cookieHeader(for: platform), !cookie.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        switch platform {
        case .wy:
            return try await fetchNeteaseUserPlaylists(userId: session.userId, cookie: cookie)
        case .tx:
            return try await fetchQQUserPlaylists(userId: session.userId, cookie: cookie)
        case .kg, .kw, .mg, .qs, .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
    }

    // MARK: - 3. Official Playback URL Resolution (Authenticated)

    public func resolveOfficialMediaURL(
        platform: PlatformCode,
        track: Track,
        quality: AudioQuality
    ) async throws -> ResolvedMediaSource {
        if platform == .qs,
           let rawPlayURL = track.rawPayload?["playUrl"]?.stringValue,
           let url = URL(string: rawPlayURL),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return ResolvedMediaSource(url: url, quality: .q128k, resolverId: "official_account::qs")
        }

        guard let cookie = vault.cookieHeader(for: platform), !cookie.isEmpty else {
            throw PluginError.executionFailed("未登录\(platform.displayName)官方账号")
        }

        switch platform {
        case .wy:
            return try await resolveNeteaseOfficialURL(track: track, quality: quality, cookie: cookie)
        case .tx:
            return try await resolveQQOfficialURL(track: track, quality: quality, cookie: cookie)
        case .kg, .kw, .mg, .qs, .custom:
            throw PluginError.unsupportedCapability
        }
    }

    // MARK: - NetEase Official Account Endpoints

    private func fetchNeteaseProfile(cookie: String) async -> PlatformAccountSession? {
        guard let url = URL(string: "https://music.163.com/api/nuser/account/get") else { return nil }
        guard let json = try? await sendJSON(url: url, method: "POST", referer: "https://music.163.com/", cookie: cookie),
              let profile = json["profile"] as? [String: Any],
              let nickname = profile["nickname"] as? String, !nickname.isEmpty else {
            return nil
        }
        let uid = stringVal(profile["userId"]) ?? stringVal((json["account"] as? [String: Any])?["id"])
        let avatar = stringVal(profile["avatarUrl"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        let vipType = intVal(profile["vipType"]) ?? 0
        return PlatformAccountSession(
            platform: .wy,
            userId: uid,
            nickname: nickname,
            avatarURL: avatar,
            isVIPHint: vipType > 0
        )
    }

    private func fetchNeteaseUserPlaylists(userId: String?, cookie: String) async throws -> [RemotePlaylist] {
        var resolvedUid = userId
        if resolvedUid == nil || resolvedUid?.isEmpty == true {
            resolvedUid = await fetchNeteaseProfile(cookie: cookie)?.userId
        }
        guard let uid = resolvedUid, !uid.isEmpty,
              let url = URL(string: "https://music.163.com/api/user/playlist?uid=\(uid)&limit=100&offset=0") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, referer: "https://music.163.com/", cookie: cookie)
        guard let items = json["playlist"] as? [[String: Any]] else {
            throw OfficialCatalogError.emptyResult(platform: .wy)
        }
        return items.compactMap { item in
            guard let id = stringVal(item["id"]), let name = stringVal(item["name"]), !name.isEmpty else { return nil }
            let cover = stringVal(item["coverImgUrl"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
            let creator = (item["creator"] as? [String: Any]).flatMap { stringVal($0["nickname"]) }
            let count = intVal(item["trackCount"])
            return RemotePlaylist(
                id: id,
                sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)wy",
                platformCode: .wy,
                title: name,
                artist: creator,
                artworkURL: cover,
                description: count.map { "共 \($0) 首" }
            )
        }
    }

    private func resolveNeteaseOfficialURL(track: Track, quality: AudioQuality, cookie: String) async throws -> ResolvedMediaSource {
        let songId = track.resolverSongId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !songId.isEmpty, songId.allSatisfy(\.isNumber) else {
            throw PluginError.executionFailed("网易云歌曲 ID 无效")
        }
        let level: String = {
            switch quality {
            case .q128k: return "standard"
            case .q320k: return "exhigh"
            case .flac: return "lossless"
            case .flac24bit, .hires: return "hires"
            case .atmos, .atmosPlus: return "sky"
            case .master: return "jymaster"
            }
        }()
        let urlStr = "https://interface3.music.163.com/api/song/enhance/player/url/v1?ids=%5B\(songId)%5D&level=\(level)&encodeType=flac"
        guard let url = URL(string: urlStr) else {
            throw PluginError.executionFailed("无效接口地址")
        }
        let json = try await sendJSON(
            url: url,
            referer: "https://music.163.com/",
            cookie: "\(cookie); os=pc; appver=3.0.18",
            platform: .wy
        )
        guard let dataArr = json["data"] as? [[String: Any]], let first = dataArr.first,
              let rawURL = stringVal(first["url"]), !rawURL.isEmpty,
              let playURL = URL(string: rawURL.replacingOccurrences(of: "http://", with: "https://")) else {
            throw PluginError.executionFailed("网易云官方接口未返回可播直链")
        }
        // Reject 30s VIP preview clips so PlaybackResolver automatically falls back to plugins.
        if let trial = first["freeTrialInfo"], !(trial is NSNull) {
            throw PluginError.executionFailed("当前为试听片段，自动回退解析源")
        }
        let actualQuality: AudioQuality = {
            switch stringVal(first["level"])?.lowercased() {
            case "hires", "jymaster", "sky", "jyeffect": return .hires
            case "lossless": return .flac
            case "exhigh": return .q320k
            default: return .q128k
            }
        }()
        return ResolvedMediaSource(
            url: playURL,
            headers: ["Referer": "https://music.163.com/"],
            quality: actualQuality,
            resolverId: "official_account::wy"
        )
    }

    // MARK: - NetEase Personalized Daily Recommend, Personal FM, Cloud Drive & Like Sync

    public func fetchNeteaseDailyRecommend() async throws -> [Track] {
        guard let cookie = vault.cookieHeader(for: .wy), !cookie.isEmpty else {
            throw PluginError.executionFailed("请先登录网易云音乐账号")
        }
        guard let url = URL(string: "https://music.163.com/api/v3/discovery/recommend/songs") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, method: "POST", referer: "https://music.163.com/", cookie: cookie, platform: .wy)
        let dailySongs = ((json["data"] as? [String: Any])?["dailySongs"] as? [[String: Any]])
            ?? (json["recommend"] as? [[String: Any]])
            ?? []
        return dailySongs.compactMap { parseNeteaseSong($0) }
    }

    public func fetchNeteasePersonalFM() async throws -> [Track] {
        guard let cookie = vault.cookieHeader(for: .wy), !cookie.isEmpty else {
            throw PluginError.executionFailed("请先登录网易云音乐账号")
        }
        guard let url = URL(string: "https://music.163.com/api/v1/radio/get") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, method: "POST", referer: "https://music.163.com/", cookie: cookie, platform: .wy)
        let dataList = (json["data"] as? [[String: Any]]) ?? []
        return dataList.compactMap { parseNeteaseSong($0) }
    }

    public func fetchNeteaseCloudDrive(limit: Int = 100, offset: Int = 0) async throws -> [Track] {
        guard let cookie = vault.cookieHeader(for: .wy), !cookie.isEmpty else {
            throw PluginError.executionFailed("请先登录网易云音乐账号")
        }
        guard let url = URL(string: "https://music.163.com/api/v1/cloud/get?limit=\(min(200, max(10, limit)))&offset=\(max(0, offset))") else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let json = try await sendJSON(url: url, referer: "https://music.163.com/", cookie: cookie, platform: .wy)
        let items = (json["data"] as? [[String: Any]]) ?? []
        return items.compactMap { item -> Track? in
            if let simple = item["simpleSong"] as? [String: Any], let parsed = parseNeteaseSong(simple) {
                return parsed
            }
            guard let id = stringVal(item["songId"]),
                  let title = stringVal(item["songName"]), !title.isEmpty else {
                return nil
            }
            let artist = stringVal(item["artist"]) ?? "音乐云盘"
            let album = stringVal(item["album"])
            return Track(
                id: id,
                sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)wy",
                sourceKind: .plugin,
                platformCode: .wy,
                title: title,
                artist: artist,
                album: album?.isEmpty == false ? album : nil
            )
        }
    }

    @discardableResult
    public func syncNeteaseLike(track: Track, like: Bool) async -> Bool {
        guard track.platformCode == .wy,
              let cookie = vault.cookieHeader(for: .wy), !cookie.isEmpty else {
            return false
        }
        let songId = track.resolverSongId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !songId.isEmpty, songId.allSatisfy(\.isNumber),
              let url = URL(string: "https://music.163.com/api/radio/like?alg=itembased&trackId=\(songId)&like=\(like ? "true" : "false")&time=25") else {
            return false
        }
        guard let json = try? await sendJSON(url: url, method: "POST", referer: "https://music.163.com/", cookie: cookie, platform: .wy) else {
            return false
        }
        return (intVal(json["code"]) ?? 0) == 200
    }

    private func parseNeteaseSong(_ item: [String: Any]) -> Track? {
        guard let id = stringVal(item["id"]),
              let title = stringVal(item["name"]), !title.isEmpty else {
            return nil
        }
        let artistsArr = (item["ar"] as? [[String: Any]]) ?? (item["artists"] as? [[String: Any]]) ?? []
        let artist = artistsArr.compactMap { stringVal($0["name"]) }.joined(separator: " / ")
        let albumDict = (item["al"] as? [String: Any]) ?? (item["album"] as? [String: Any])
        let album = albumDict.flatMap { stringVal($0["name"]) }
        let pic = albumDict.flatMap { stringVal($0["picUrl"]) }
            .flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        let durMs = intVal(item["dt"]) ?? intVal(item["duration"])
        let duration = durMs.map { TimeInterval($0) / 1000.0 }
        return Track(
            id: id,
            sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: title,
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: album?.isEmpty == false ? album : nil,
            artworkURL: pic,
            duration: duration,
            rawPayload: ["id": .string(id)]
        )
    }

    // MARK: - QQ Music Official Account Endpoints

    private func fetchQQProfile(uin: String, cookie: String) async -> PlatformAccountSession? {
        guard let url = URL(string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?cid=205360838&ct=20&userid=\(uin)&reqfrom=1&format=json") else {
            return nil
        }
        guard let json = try? await sendJSON(url: url, referer: "https://y.qq.com/", cookie: cookie),
              let data = json["data"] as? [String: Any],
              let creator = data["creator"] as? [String: Any] else {
            return nil
        }
        let nick = stringVal(creator["nick"]) ?? "QQ音乐 (\(uin))"
        let avatar = stringVal(creator["headpic"])
            .flatMap { raw -> URL? in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return URL(string: trimmed.replacingOccurrences(of: "http://", with: "https://"))
            } ?? Self.qqFallbackAvatarURL(uin: uin)
        let vip = (intVal(creator["ifpic"]) ?? 0) > 0
        return PlatformAccountSession(
            platform: .tx,
            userId: uin,
            nickname: nick,
            avatarURL: avatar,
            isVIPHint: vip
        )
    }

    public static func qqFallbackAvatarURL(uin: String?) -> URL? {
        guard let digits = uin?.filter(\.isNumber), digits.count >= 5 else { return nil }
        return URL(string: "https://q1.qlogo.cn/g?b=qq&nk=\(digits)&s=140")
    }

    /// Standard QQ Music g_tk hash computed from p_skey / skey / qqmusic_key cookie.
    public static func qqGTK(from cookie: String) -> Int {
        let key = PlatformCookieVault.extractCookieValue(named: "p_skey", from: cookie)
            ?? PlatformCookieVault.extractCookieValue(named: "skey", from: cookie)
            ?? PlatformCookieVault.extractCookieValue(named: "qqmusic_key", from: cookie)
            ?? ""
        var hash: Int64 = 5381
        for scalar in key.unicodeScalars {
            hash = ((hash << 5) &+ hash &+ Int64(scalar.value)) & 0x7fffffff
        }
        return Int(hash & 0x7fffffff)
    }

    /// Fetches QQ Music personalized daily recommendation tracks using the logged-in cookie.
    public func fetchQQDailyRecommend() async throws -> [Track] {
        guard let cookie = vault.cookieHeader(for: .tx), !cookie.isEmpty else {
            throw PluginError.executionFailed("请先登录 QQ 音乐账号")
        }
        let gtk = Self.qqGTK(from: cookie)
        let uin = PlatformCookieVault.extractCookieValue(named: "uin", from: cookie)?.filter(\.isNumber)
            ?? PlatformCookieVault.extractCookieValue(named: "p_uin", from: cookie)?.filter(\.isNumber)
            ?? "0"
        let payload: [String: Any] = [
            "comm": ["ct": 24, "cv": 0, "uin": uin, "g_tk": gtk],
            "daily": [
                "module": "music.recommend.RecommendFeedServer",
                "method": "get_recommend_feed",
                "param": ["direction": 0, "page": 1, "v_cache": [], "v_uniq": []]
            ]
        ]
        guard let payloadData = try? JSONSerialization.data(withJSONObject: payload),
              let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg?g_tk=\(gtk)") else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let resp = try await httpClient.send(
            HTTPBridgeRequest(
                url: url,
                method: "POST",
                headers: [
                    "Referer": "https://y.qq.com/",
                    "Origin": "https://y.qq.com",
                    "Cookie": cookie,
                    "Content-Type": "application/json",
                    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
                ],
                body: payloadData
            )
        )
        var parsed: [Track] = []
        if (200..<300).contains(resp.statusCode),
           let root = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any],
           let dailyData = (root["daily"] as? [String: Any])?["data"] as? [String: Any],
           let shelves = dailyData["v_shelf"] as? [[String: Any]] {
            var seen = Set<String>()
            for shelf in shelves {
                let cards = (shelf["v_niche"] as? [[String: Any]])?.flatMap { $0["v_card"] as? [[String: Any]] ?? [] } ?? []
                for card in cards {
                    if let t = parseQQCardTrack(card), seen.insert(t.id).inserted {
                        parsed.append(t)
                    }
                }
            }
        }
        if !parsed.isEmpty {
            return parsed
        }
        // Fallback: fetch first "我喜欢" / user playlist tracks from official QQ playlists
        let playlists = try await fetchQQUserPlaylists(userId: uin, cookie: cookie)
        if let first = playlists.first,
           let detail = await OfficialCatalogService.shared.fetchPlaylistDetail(platform: .tx, sheet: first, page: 1, pluginProviders: []),
           !detail.value.tracks.isEmpty {
            return detail.value.tracks
        }
        throw OfficialCatalogError.emptyResult(platform: .tx)
    }

    /// Syncs a like/unlike action back to QQ Music's "我喜欢" (dirid 201) when logged in.
    @discardableResult
    public func syncQQLike(track: Track, like: Bool) async -> Bool {
        guard track.platformCode == .tx,
              let cookie = vault.cookieHeader(for: .tx), !cookie.isEmpty else {
            return false
        }
        let mid = (track.rawPayload?["songmid"]?.stringValue
            ?? track.rawPayload?["mid"]?.stringValue
            ?? track.resolverSongId).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mid.isEmpty else { return false }
        let gtk = Self.qqGTK(from: cookie)
        let uin = PlatformCookieVault.extractCookieValue(named: "uin", from: cookie)?.filter(\.isNumber)
            ?? PlatformCookieVault.extractCookieValue(named: "p_uin", from: cookie)?.filter(\.isNumber)
            ?? "0"
        let endpoint = like
            ? "https://c.y.qq.com/splcloud/fcgi-bin/fcg_music_add2songdir.fcg?g_tk=\(gtk)"
            : "https://c.y.qq.com/qzone/fcg-bin/fcg_music_del_song_from_dir.fcg?g_tk=\(gtk)"
        let formBody = like
            ? "loginUin=\(uin)&hostUin=0&format=json&inCharset=utf8&outCharset=utf-8&dirid=201&midlist=\(mid)&typelist=13&r2=0&r3=1&utf8=1"
            : "loginUin=\(uin)&hostUin=0&format=json&inCharset=utf8&outCharset=utf-8&dirid=201&ids=\(mid)&types=3"
        guard let endpointURL = URL(string: endpoint) else { return false }
        let resp = try? await httpClient.send(
            HTTPBridgeRequest(
                url: endpointURL,
                method: "POST",
                headers: [
                    "Referer": "https://y.qq.com/",
                    "Origin": "https://y.qq.com",
                    "Cookie": cookie,
                    "Content-Type": "application/x-www-form-urlencoded",
                    "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
                ],
                body: Data(formBody.utf8)
            )
        )
        guard let resp, (200..<300).contains(resp.statusCode),
              let json = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any] else {
            return false
        }
        return (intVal(json["code"]) ?? -1) == 0
    }

    private func parseQQCardTrack(_ card: [String: Any]) -> Track? {
        let mid = stringVal(card["songmid"]) ?? stringVal(card["mid"]) ?? stringVal(card["id"])
        guard let mid, !mid.isEmpty,
              let title = stringVal(card["title"]) ?? stringVal(card["name"]), !title.isEmpty else {
            return nil
        }
        let artist = stringVal(card["sub_title"]) ?? stringVal(card["singer"]) ?? "QQ 音乐"
        let cover = stringVal(card["cover"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
        return Track(
            id: mid,
            sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)tx",
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: artist,
            album: nil,
            artworkURL: cover,
            duration: nil,
            rawPayload: ["songmid": .string(mid)]
        )
    }

    private func fetchQQUserPlaylists(userId: String?, cookie: String) async throws -> [RemotePlaylist] {
        let uin = userId?.filter(\.isNumber)
            ?? PlatformCookieVault.extractCookieValue(named: "uin", from: cookie)?.filter(\.isNumber)
            ?? PlatformCookieVault.extractCookieValue(named: "p_uin", from: cookie)?.filter(\.isNumber)
        guard let uin, !uin.isEmpty,
              let url = URL(string: "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?cid=205360838&ct=20&userid=\(uin)&reqfrom=1&format=json") else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let json = try await sendJSON(url: url, referer: "https://y.qq.com/", cookie: cookie)
        guard let data = json["data"] as? [String: Any] else {
            throw OfficialCatalogError.emptyResult(platform: .tx)
        }
        var playlists: [RemotePlaylist] = []
        var seen = Set<String>()

        if let myMusic = data["mymusic"] as? [[String: Any]] {
            for item in myMusic {
                guard let id = stringVal(item["id"]), id != "0", seen.insert(id).inserted else { continue }
                let title = stringVal(item["title"]) ?? "我喜欢"
                let cover = stringVal(item["laypic"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
                let num = stringVal(item["num0"])
                playlists.append(
                    RemotePlaylist(
                        id: id,
                        sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)tx",
                        platformCode: .tx,
                        title: title,
                        artist: "QQ 音乐账号",
                        artworkURL: cover,
                        description: num.map { "共 \($0) 首" }
                    )
                )
            }
        }
        if let myDiss = (data["mydiss"] as? [String: Any])?["list"] as? [[String: Any]] {
            for item in myDiss {
                guard let id = stringVal(item["dissid"]), id != "0", seen.insert(id).inserted else { continue }
                let title = stringVal(item["title"]) ?? "自建歌单"
                let cover = stringVal(item["picurl"]).flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
                let subtitle = stringVal(item["subtitle"])
                playlists.append(
                    RemotePlaylist(
                        id: id,
                        sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)tx",
                        platformCode: .tx,
                        title: title,
                        artist: "QQ 音乐账号",
                        artworkURL: cover,
                        description: subtitle
                    )
                )
            }
        }
        guard !playlists.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: .tx)
        }
        return playlists
    }

    private func resolveQQOfficialURL(track: Track, quality: AudioQuality, cookie: String) async throws -> ResolvedMediaSource {
        let songmid = track.rawPayload?["songmid"]?.stringValue
            ?? track.rawPayload?["mid"]?.stringValue
            ?? track.resolverSongId
        let cleanMid = songmid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMid.isEmpty else {
            throw PluginError.executionFailed("QQ 音乐缺少 songmid")
        }
        let uin = PlatformCookieVault.extractCookieValue(named: "uin", from: cookie)?.filter(\.isNumber)
            ?? PlatformCookieVault.extractCookieValue(named: "p_uin", from: cookie)?.filter(\.isNumber)
            ?? "0"
        let authst = PlatformCookieVault.extractCookieValue(named: "qqmusic_key", from: cookie)
            ?? PlatformCookieVault.extractCookieValue(named: "qm_keyst", from: cookie)
            ?? ""

        // Only try standard unencrypted file prefixes playable by AVPlayer (fallback to plugins for DRM formats).
        let candidates: [(prefix: String, ext: String, quality: AudioQuality)] = {
            switch quality {
            case .master, .atmosPlus, .atmos, .hires, .flac24bit, .flac:
                return [("F000", "flac", .flac), ("M800", "mp3", .q320k), ("M500", "mp3", .q128k)]
            case .q320k:
                return [("M800", "mp3", .q320k), ("M500", "mp3", .q128k)]
            case .q128k:
                return [("M500", "mp3", .q128k)]
            }
        }()

        guard let endpoint = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else {
            throw PluginError.executionFailed("无效 QQ 接口地址")
        }

        for candidate in candidates {
            let filename = "\(candidate.prefix)\(cleanMid)\(cleanMid).\(candidate.ext)"
            let payload: [String: Any] = [
                "comm": [
                    "ct": "24",
                    "cv": "0",
                    "uin": uin,
                    "authst": authst
                ],
                "req_0": [
                    "module": "vkey.GetVkeyServer",
                    "method": "CgiGetVkey",
                    "param": [
                        "guid": "1429839143",
                        "songmid": [cleanMid],
                        "songtype": [0],
                        "uin": uin,
                        "loginflag": 1,
                        "platform": "20",
                        "filename": [filename]
                    ]
                ]
            ]
            guard let body = try? JSONSerialization.data(withJSONObject: payload),
                  let json = try? await sendJSON(
                      url: endpoint,
                      method: "POST",
                      referer: "https://y.qq.com/",
                      cookie: cookie,
                      body: body
                  ),
                  let req0 = json["req_0"] as? [String: Any],
                  let data = req0["data"] as? [String: Any],
                  let midurlinfo = data["midurlinfo"] as? [[String: Any]],
                  let first = midurlinfo.first,
                  let purl = stringVal(first["purl"]), !purl.isEmpty else {
                continue
            }
            let sipHost = (data["sip"] as? [String])?.first(where: { !$0.isEmpty }) ?? "https://ws.stream.qqmusic.qq.com/"
            let fullStr = purl.hasPrefix("http") ? purl : "\(sipHost)\(purl)"
            if let playURL = URL(string: fullStr.replacingOccurrences(of: "http://", with: "https://")) {
                return ResolvedMediaSource(
                    url: playURL,
                    headers: ["Referer": "https://y.qq.com/"],
                    quality: candidate.quality,
                    resolverId: "official_account::tx"
                )
            }
        }
        throw PluginError.executionFailed("QQ 音乐官方接口未返回可播直链，自动回退解析源")
    }

    // MARK: - HTTP Helper

    private func sendJSON(
        url: URL,
        method: String = "GET",
        referer: String,
        cookie: String,
        body: Data? = nil,
        platform: PlatformCode = .custom("account")
    ) async throws -> [String: Any] {
        var headers: [String: String] = [
            "User-Agent": Self.defaultUA,
            "Referer": referer,
            "Cookie": cookie,
            "Accept": "application/json, text/plain, */*"
        ]
        if body != nil {
            headers["Content-Type"] = "application/json"
        }
        let req = HTTPBridgeRequest(
            url: url,
            method: method,
            headers: headers,
            body: body,
            timeoutSeconds: 12
        )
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
}

/// Bridges logged-in official platform accounts directly into `PlaybackResolver` & `DownloadManager`.
public struct OfficialAccountMediaResolver: MediaURLResolver, Sendable {
    public let resolverId: String = "official_account"
    public let displayName: String = "官方账号直链"

    public let supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] = [
        .wy: [.q128k, .q320k, .flac, .flac24bit, .hires, .atmos, .master],
        .tx: [.q128k, .q320k, .flac],
        .qs: [.q128k]
    ]

    private let accountService: OfficialAccountService
    private let vault: PlatformCookieVault

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        vault: PlatformCookieVault = .shared
    ) {
        self.vault = vault
        self.accountService = OfficialAccountService(httpClient: httpClient, vault: vault)
    }

    public func resolveURL(
        platform: PlatformCode,
        track: Track,
        quality: AudioQuality
    ) async throws -> ResolvedMediaSource {
        if platform != .qs, !vault.hasCookie(for: platform) {
            throw PluginError.unsupportedCapability
        }
        return try await accountService.resolveOfficialMediaURL(
            platform: platform,
            track: track,
            quality: quality
        )
    }
}
