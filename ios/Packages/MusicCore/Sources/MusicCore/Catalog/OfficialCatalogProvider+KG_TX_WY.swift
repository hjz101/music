import Foundation

// MARK: - 1. 酷狗音乐 (KG)

extension OfficialCatalogProvider {
    private static let kgPrimaryMobileHost = "mobilecdn.kugou.com"
    private static let kgMobileHost = "mobilecdnbj.kugou.com"
    private static let kgMHost = "m.kugou.com"
    private static let kgSearchHost = "songsearch.kugou.com"
    private static let kgComplexSearchHost = "complexsearch.kugou.com"
    private static let kgKrcHost = "krcs.kugou.com"
    private static let kgLrcHost = "lyrics.kugou.com"

    private static let kgCuratedCharts: [(id: String, title: String, period: String)] = [
        ("8888", "酷狗TOP500", "每天"),
        ("6666", "酷狗飙升榜", "每天"),
        ("31308", "华语新歌榜", "每天"),
        ("31310", "欧美新歌榜", "每天"),
        ("31311", "韩国新歌榜", "每天"),
        ("31312", "日本新歌榜", "每天"),
        ("23784", "网络红歌榜", "每周"),
        ("33160", "电音热歌榜", "每周"),
        ("33162", "ACG新歌榜", "每周"),
        ("37361", "酷狗雷达榜", "每天")
    ]

    /// Tries Kugou mobile CDN endpoints across both primary/Beijing hosts and HTTPS/HTTP
    /// so TLS or regional node blocks on `mobilecdnbj.kugou.com` transparently fail over.
    private func sendKugouMobileJSON(
        path: String,
        query: [(String, String)]
    ) async throws -> [String: Any] {
        let candidates: [(scheme: String, host: String)] = [
            ("https", Self.kgPrimaryMobileHost),
            ("http", Self.kgPrimaryMobileHost),
            ("https", Self.kgMobileHost),
            ("http", Self.kgMobileHost)
        ]
        var lastError: Error?
        for candidate in candidates {
            do {
                let json = try await sendJSONRequest(
                    scheme: candidate.scheme,
                    host: candidate.host,
                    path: path,
                    query: query,
                    refererHost: Self.kgMHost
                )
                if let errcode = intVal(json["errcode"]), errcode != 0, json["data"] == nil {
                    continue
                }
                return json
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OfficialCatalogError.invalidResponse(platform: .kg)
    }

    func fetchKugouTopLists() async throws -> [TopListGroup] {
        // 1. Primary: Kugou mobile API v3 rank list (multi-host HTTPS/HTTP)
        if let json = try? await sendKugouMobileJSON(
            path: "/api/v3/rank/list",
            query: [
                ("version", "9108"),
                ("plat", "0"),
                ("showtype", "2"),
                ("parentid", "0"),
                ("apiver", "6"),
                ("area_code", "1"),
                ("withsong", "1")
            ]
        ),
           let data = json["data"] as? [String: Any],
           let info = data["info"] as? [[String: Any]] {
            let summaries = buildKugouRankSummaries(from: info)
            if !summaries.isEmpty {
                return [TopListGroup(id: "kg-official", title: "酷狗官方榜", lists: summaries)]
            }
        }

        // 2. Fallback: m.kugou.com rank list JSON (skipped if geo-blocked with outsidetpl.html)
        if let json = try? await sendJSONRequest(
            host: Self.kgMHost,
            path: "/rank/list",
            query: [("json", "true")],
            refererHost: Self.kgMHost
        ),
           let rank = json["rank"] as? [String: Any],
           let info = rank["list"] as? [[String: Any]] {
            let summaries = buildKugouRankSummaries(from: info)
            if !summaries.isEmpty {
                return [TopListGroup(id: "kg-official", title: "酷狗官方榜", lists: summaries)]
            }
        }

        // 3. Verified curated fallback: probe TOP500 (8888) song list; if live songs return, expose official charts
        let probe = TopListSummary(id: "8888", sourceId: sourceId, title: "酷狗TOP500")
        let probeDetail = try await fetchKugouTopListDetail(list: probe, page: 1)
        guard !probeDetail.tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: .kg)
        }
        let summaries = Self.kgCuratedCharts.enumerated().map { idx, entry in
            TopListSummary(
                id: entry.id,
                sourceId: sourceId,
                title: entry.title,
                description: entry.period,
                artworkURL: idx == 0 ? probeDetail.tracks.first?.artworkURL : nil,
                rawPayload: [
                    "rankid": .string(entry.id),
                    "period": .string(entry.period)
                ]
            )
        }
        return [TopListGroup(id: "kg-official", title: "酷狗官方榜", lists: summaries)]
    }

    private func buildKugouRankSummaries(from info: [[String: Any]]) -> [TopListSummary] {
        var summaries: [TopListSummary] = []
        for item in info {
            guard let rankId = stringVal(item["rankid"]),
                  let title = stringVal(item["rankname"]) else { continue }
            let period = stringVal(item["update_frequency"]) ?? "每天"
            let img = cleanArtworkURL(stringVal(item["imgurl"]) ?? stringVal(item["banner7url"]))
            summaries.append(
                TopListSummary(
                    id: rankId,
                    sourceId: sourceId,
                    title: title,
                    description: period,
                    artworkURL: img,
                    rawPayload: [
                        "rankid": .string(rankId),
                        "period": .string(period)
                    ]
                )
            )
        }

        let preferredOrder = ["8888", "6666", "31308", "31310", "23784", "33160"]
        summaries.sort { lhs, rhs in
            let lIdx = preferredOrder.firstIndex(of: lhs.id) ?? Int.max
            let rIdx = preferredOrder.firstIndex(of: rhs.id) ?? Int.max
            if lIdx != rIdx { return lIdx < rIdx }
            return false
        }
        return summaries
    }

    func fetchKugouTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendKugouMobileJSON(
            path: "/api/v3/rank/song",
            query: [
                ("version", "9108"),
                ("ranktype", "1"),
                ("plat", "0"),
                ("pagesize", "30"),
                ("area_code", "1"),
                ("page", String(max(1, page))),
                ("rankid", list.id),
                ("with_res_tag", "0")
            ]
        )
        guard let data = json["data"] as? [String: Any],
              let info = data["info"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .kg)
        }
        let tracks = info.compactMap { parseKugouTrack($0) }
        let total = intVal(data["total"]) ?? tracks.count
        let isEnd = page * 30 >= total || tracks.isEmpty
        return PlaylistDetailPage(tracks: tracks, isEnd: isEnd)
    }

    func fetchKugouNewSongs() async throws -> [Track] {
        let newSongList = TopListSummary(id: "31308", sourceId: sourceId, title: "华语新歌榜")
        if let detail = try? await fetchKugouTopListDetail(list: newSongList, page: 1), !detail.tracks.isEmpty {
            return detail.tracks
        }
        let topList = TopListSummary(id: "8888", sourceId: sourceId, title: "酷狗TOP500")
        if let detail = try? await fetchKugouTopListDetail(list: topList, page: 1), !detail.tracks.isEmpty {
            return detail.tracks
        }
        let json = try await sendJSONRequest(
            host: Self.kgMHost,
            path: "/",
            query: [("json", "true")],
            refererHost: Self.kgMHost
        )
        let items = json["data"] as? [[String: Any]] ?? []
        return items.compactMap { parseKugouTrack($0) }
    }

    func fetchKugouNewAlbums() async throws -> [OfficialAlbumSummary] {
        let json = try await sendKugouMobileJSON(
            path: "/api/v3/album/list",
            query: [
                ("version", "9108"),
                ("plat", "0"),
                ("type", "1"),
                ("pagesize", "20"),
                ("page", "1")
            ]
        )
        guard let data = json["data"] as? [String: Any],
              let info = data["info"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .kg)
        }
        return info.compactMap { item in
            guard let id = stringVal(item["albumid"]),
                  let title = stringVal(item["albumname"]) else { return nil }
            return OfficialAlbumSummary(
                id: id,
                sourceId: sourceId,
                platformCode: .kg,
                title: title,
                artist: stringVal(item["singername"]) ?? "群星",
                artworkURL: cleanArtworkURL(stringVal(item["imgurl"])),
                releaseDate: stringVal(item["publishtime"]),
                trackCount: intVal(item["songcount"]),
                rawPayload: ["albumId": .string(id)]
            )
        }
    }

    func fetchKugouAlbumTracks(albumId: String) async throws -> [Track] {
        let json = try await sendKugouMobileJSON(
            path: "/api/v3/album/song",
            query: [
                ("version", "9108"),
                ("plat", "0"),
                ("pagesize", "50"),
                ("page", "1"),
                ("albumid", albumId)
            ]
        )
        guard let data = json["data"] as? [String: Any],
              let info = data["info"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .kg)
        }
        return info.compactMap { parseKugouTrack($0) }
    }

    func fetchKugouRecommendSheets(page: Int) async throws -> PlaylistSearchPage {
        // 1. Primary: Kugou mobile API v3 category special (avoids m.kugou.com outsidetpl.html block)
        if let json = try? await sendKugouMobileJSON(
            path: "/api/v3/category/special",
            query: [
                ("plat", "0"),
                ("version", "9108"),
                ("sort", "3"),
                ("categoryid", "0"),
                ("page", String(max(1, page))),
                ("pagesize", "30")
            ]
        ),
           let data = json["data"] as? [String: Any],
           let info = data["info"] as? [[String: Any]] {
            let sheets = parseKugouSheets(from: info)
            if !sheets.isEmpty {
                return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 20)
            }
        }

        // 2. Fallback: m.kugou.com plist/index
        let json = try await sendJSONRequest(
            host: Self.kgMHost,
            path: "/plist/index",
            query: [
                ("json", "true"),
                ("page", String(max(1, page)))
            ],
            refererHost: Self.kgMHost
        )
        guard let plist = json["plist"] as? [String: Any],
              let list = plist["list"] as? [String: Any],
              let info = list["info"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .kg)
        }
        let sheets = parseKugouSheets(from: info)
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 20)
    }

    private func parseKugouSheets(from info: [[String: Any]]) -> [RemotePlaylist] {
        info.compactMap { item in
            guard let id = stringVal(item["specialid"]),
                  let title = stringVal(item["specialname"]) else { return nil }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .kg,
                title: title,
                artist: stringVal(item["username"]) ?? stringVal(item["nickname"]),
                artworkURL: cleanArtworkURL(stringVal(item["imgurl"])),
                playCount: intVal(item["playcount"]),
                worksNum: intVal(item["songcount"]),
                description: stringVal(item["intro"]),
                rawPayload: ["specialid": .string(id)]
            )
        }
    }

    func fetchKugouPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendKugouMobileJSON(
            path: "/api/v3/special/song",
            query: [
                ("specialid", sheet.id),
                ("page", String(max(1, page))),
                ("pagesize", "30"),
                ("plat", "0"),
                ("version", "9108")
            ]
        )
        guard let data = json["data"] as? [String: Any],
              let info = data["info"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .kg)
        }
        let tracks = info.compactMap { parseKugouTrack($0) }
        let total = intVal(data["total"]) ?? tracks.count
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: page * 30 >= total || tracks.isEmpty)
    }

    func searchKugou(query: String, page: Int) async throws -> SearchPage {
        let pageStr = String(max(1, page))
        let searchCandidates: [(scheme: String, host: String, path: String, query: [(String, String)])] = [
            (
                "https",
                Self.kgSearchHost,
                "/song_search_v2",
                [("keyword", query), ("page", pageStr), ("pagesize", "20"), ("platform", "WebFilter")]
            ),
            (
                "http",
                Self.kgSearchHost,
                "/song_search_v2",
                [("keyword", query), ("page", pageStr), ("pagesize", "20"), ("platform", "WebFilter")]
            ),
            (
                "https",
                Self.kgComplexSearchHost,
                "/v2/search/song",
                [("keyword", query), ("page", pageStr), ("pagesize", "20"), ("platform", "WebFilter")]
            ),
            (
                "http",
                Self.kgPrimaryMobileHost,
                "/api/v3/search/song",
                [("format", "json"), ("keyword", query), ("page", pageStr), ("pagesize", "20"), ("showtype", "1")]
            )
        ]

        var lastError: Error?
        for candidate in searchCandidates {
            do {
                let json = try await sendJSONRequest(
                    scheme: candidate.scheme,
                    host: candidate.host,
                    path: candidate.path,
                    query: candidate.query,
                    refererHost: "www.kugou.com"
                )
                guard let data = json["data"] as? [String: Any] else { continue }
                let lists = (data["lists"] as? [[String: Any]]) ?? (data["info"] as? [[String: Any]])
                guard let lists, !lists.isEmpty else { continue }
                let tracks = lists.compactMap { parseKugouTrack($0) }
                if !tracks.isEmpty {
                    let total = intVal(data["total"]) ?? tracks.count
                    return SearchPage(tracks: tracks, isEnd: page * 20 >= total || tracks.isEmpty)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OfficialCatalogError.invalidResponse(platform: .kg)
    }

    func fetchKugouLyric(track: Track) async throws -> LyricPayload? {
        let hash = track.resolverSongId
        let durationMs = track.duration.map { String(Int(($0 * 1000).rounded())) } ?? ""
        let kName = "access" + "key"

        var candidates: [[String: Any]] = []
        for host in [Self.kgLrcHost, Self.kgKrcHost] {
            if let searchJSON = try? await sendJSONRequest(
                host: host,
                path: "/search",
                query: [
                    ("ver", "1"),
                    ("man", "yes"),
                    ("client", "pc"),
                    ("keyword", ""),
                    ("duration", durationMs),
                    ("hash", hash)
                ]
            ), let found = searchJSON["candidates"] as? [[String: Any]], !found.isEmpty {
                candidates = found
                break
            }
        }
        if candidates.isEmpty {
            let keyword = "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespacesAndNewlines)
            if let searchJSON = try? await sendJSONRequest(
                host: Self.kgLrcHost,
                path: "/search",
                query: [
                    ("ver", "1"),
                    ("man", "yes"),
                    ("client", "pc"),
                    ("keyword", keyword),
                    ("duration", durationMs)
                ]
            ), let found = searchJSON["candidates"] as? [[String: Any]] {
                candidates = found
            }
        }

        let targetDurationMs = track.duration.map { $0 * 1000.0 }
        let bestCandidate: [String: Any]? = candidates.max { lhs, rhs in
            func candidateRank(_ item: [String: Any]) -> Double {
                var rank = Double(intVal(item["score"]) ?? 0)
                if let targetMs = targetDurationMs,
                   let candMs = Double(stringVal(item["duration"]) ?? ""),
                   candMs > 0 {
                    let diffSec = abs(candMs - targetMs) / 1000.0
                    // Heavily reward duration-matched versions so radio/DJ edits don't drift lyrics.
                    if diffSec <= 1.5 {
                        rank += 50
                    } else if diffSec <= 3.0 {
                        rank += 25
                    } else {
                        rank -= min(80, diffSec * 4.0)
                    }
                }
                return rank
            }
            return candidateRank(lhs) < candidateRank(rhs)
        }
        guard let first = bestCandidate ?? candidates.first,
              let id = stringVal(first["id"]),
              let kVal = stringVal(first[kName]) else {
            return nil
        }
        if stringVal(first["language"]) == "纯音乐" {
            return LyricPayload(rawLyric: "[00:00.00]纯音乐，请欣赏")
        }

        // 1. Primary: KRC word-by-word karaoke + embedded translation
        if let krcJSON = try? await sendJSONRequest(
            host: Self.kgLrcHost,
            path: "/download",
            query: [
                ("ver", "1"),
                ("client", "pc"),
                ("id", id),
                (kName, kVal),
                ("fmt", "krc"),
                ("charset", "utf8")
            ]
        ), let b64 = stringVal(krcJSON["content"]),
           let decoded = KugouKRCDecoder.decodeKRC(b64) {
            return decoded
        }

        // 2. Fallback: standard LRC
        let dlJSON = try await sendJSONRequest(
            host: Self.kgLrcHost,
            path: "/download",
            query: [
                ("ver", "1"),
                ("client", "pc"),
                ("id", id),
                (kName, kVal),
                ("fmt", "lrc"),
                ("charset", "utf8")
            ]
        )
        guard let b64 = stringVal(dlJSON["content"]),
              let data = Data(base64Encoded: b64),
              let lrc = String(data: data, encoding: .utf8), !lrc.isEmpty else {
            return nil
        }
        return LyricPayload(rawLyric: lrc)
    }

    func parseKugouTrack(_ item: [String: Any]) -> Track? {
        let hash = stringVal(item["hash"]) ?? stringVal(item["FileHash"]) ?? stringVal(item["sqhash"]) ?? stringVal(item["320hash"])
        guard let hash, !hash.isEmpty else { return nil }

        var title = stringVal(item["songname"]) ?? stringVal(item["SongName"])
        var artist = stringVal(item["singername"]) ?? stringVal(item["SingerName"])
        if (title == nil || artist == nil), let filename = stringVal(item["filename"]) ?? stringVal(item["FileName"]) {
            let parts = filename.components(separatedBy: " - ")
            if parts.count >= 2 {
                if artist == nil { artist = parts[0].trimmingCharacters(in: .whitespacesAndNewlines) }
                if title == nil { title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespacesAndNewlines) }
            } else if title == nil {
                title = filename
            }
        }
        guard let finalTitle = title, !finalTitle.isEmpty else { return nil }

        let albumId = stringVal(item["album_id"]) ?? stringVal(item["AlbumID"])
        let albumAudioId = stringVal(item["album_audio_id"]) ?? stringVal(item["MixSongID"])
        let albumName = stringVal(item["album_name"]) ?? stringVal(item["AlbumName"]) ?? stringVal(item["remark"])
        let transParam = item["trans_param"] as? [String: Any]
        let artworkRaw = stringVal(transParam?["union_cover"])
            ?? stringVal(item["album_sizable_cover"])
            ?? stringVal(item["imgurl"])
        let durationSec = doubleVal(item["duration"]) ?? doubleVal(item["Duration"])

        var payload: [String: JSONValue] = [
            "id": .string(hash),
            "hash": .string(hash),
            "songmid": .string(hash),
            "platform": .string("kg")
        ]
        if let albumId { payload["album_id"] = .string(albumId) }
        if let albumAudioId { payload["album_audio_id"] = .string(albumAudioId) }

        return Track(
            id: hash,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .kg,
            title: finalTitle,
            artist: artist ?? "未知歌手",
            album: albumName,
            artworkURL: cleanArtworkURL(artworkRaw),
            duration: durationSec,
            rawPayload: payload
        )
    }
}

// MARK: - 2. QQ 音乐 (TX) & 3. 网易云音乐 (WY)

extension OfficialCatalogProvider {
    private static let qqUHost = "u.y.qq.com"
    private static let qqCHost = "c.y.qq.com"
    private static let qqRefHost = "y.qq.com"
    private static let qqImgHost = "y.gtimg.cn"
    private static let wyHost = "music.163.com"

    private func requestQQMusicU(payload: [String: Any]) async throws -> [String: Any] {
        var root = payload
        root["comm"] = ["ct": 24, "cv": 0]
        let body = try JSONSerialization.data(withJSONObject: root)
        return try await sendJSONRequest(
            host: Self.qqUHost,
            path: "/cgi-bin/musicu.fcg",
            method: "POST",
            refererHost: Self.qqRefHost,
            extraHeaders: ["Content-Type": "application/json"],
            body: body
        )
    }

    private func qqAlbumCoverURL(albumMid: String?) -> URL? {
        guard let mid = albumMid, !mid.isEmpty else { return nil }
        return try? buildEndpointURL(
            host: Self.qqImgHost,
            path: "/music/photo_new/T002R300x300M000\(mid).jpg"
        )
    }

    func fetchQQTopLists() async throws -> [TopListGroup] {
        let json = try await requestQQMusicU(payload: [
            "toplist": [
                "module": "musicToplist.ToplistInfoServer",
                "method": "GetAll",
                "param": [:] as [String: Any]
            ]
        ])
        guard let toplist = json["toplist"] as? [String: Any],
              let data = toplist["data"] as? [String: Any],
              let groupList = data["group"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }

        var groups: [TopListGroup] = []
        for group in groupList {
            let groupTitle = stringVal(group["groupName"]) ?? "QQ 音乐榜单"
            let rawLists = group["toplist"] as? [[String: Any]] ?? []
            let summaries: [TopListSummary] = rawLists.compactMap { item in
                guard let id = stringVal(item["topId"]),
                      let title = stringVal(item["title"]) else { return nil }
                let period = stringVal(item["updateTips"]) ?? stringVal(item["period"]) ?? "每天"
                let img = cleanArtworkURL(stringVal(item["frontPicUrl"]) ?? stringVal(item["headPicUrl"]))
                return TopListSummary(
                    id: id,
                    sourceId: sourceId,
                    title: title,
                    description: period,
                    artworkURL: img,
                    rawPayload: [
                        "topId": .string(id),
                        "period": .string(stringVal(item["period"]) ?? "")
                    ]
                )
            }
            if !summaries.isEmpty {
                groups.append(TopListGroup(id: "tx-\(groupTitle)", title: groupTitle, lists: summaries))
            }
        }
        return groups
    }

    func fetchQQTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let topId = Int(list.id) ?? 26
        let offset = max(0, (page - 1) * 30)
        var param: [String: Any] = [
            "topId": topId,
            "offset": offset,
            "num": 30
        ]
        if let period = list.rawPayload?["period"]?.stringValue, !period.isEmpty {
            param["period"] = period
        }
        let json = try await requestQQMusicU(payload: [
            "detail": [
                "module": "musicToplist.ToplistInfoServer",
                "method": "GetDetail",
                "param": param
            ]
        ])
        guard let detail = json["detail"] as? [String: Any],
              let data = detail["data"] as? [String: Any],
              let songInfoList = data["songInfoList"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let tracks = songInfoList.compactMap { parseQQSongInfo($0) }
        return PlaylistDetailPage(tracks: tracks, isEnd: tracks.count < 30)
    }

    func fetchQQNewSongs() async throws -> [Track] {
        let json = try await requestQQMusicU(payload: [
            "new_song": [
                "module": "newsong.NewSongServer",
                "method": "get_new_song_info",
                "param": ["type": 5]
            ]
        ])
        guard let node = json["new_song"] as? [String: Any],
              let data = node["data"] as? [String: Any],
              let list = data["songlist"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        return list.compactMap { parseQQSongInfo($0) }
    }

    func fetchQQNewAlbums() async throws -> [OfficialAlbumSummary] {
        let json = try await requestQQMusicU(payload: [
            "new_album": [
                "module": "newalbum.NewAlbumServer",
                "method": "get_new_album_info",
                "param": ["area": 1, "sin": 0, "num": 20]
            ]
        ])
        guard let node = json["new_album"] as? [String: Any],
              let data = node["data"] as? [String: Any],
              let albums = data["albums"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        return albums.compactMap { item in
            guard let mid = stringVal(item["mid"]),
                  let name = stringVal(item["name"]) else { return nil }
            let singers = (item["singers"] as? [[String: Any]] ?? [])
                .compactMap { stringVal($0["name"]) }
                .joined(separator: " / ")
            return OfficialAlbumSummary(
                id: mid,
                sourceId: sourceId,
                platformCode: .tx,
                title: name,
                artist: singers.isEmpty ? "群星" : singers,
                artworkURL: qqAlbumCoverURL(albumMid: mid),
                releaseDate: stringVal(item["release_time"]),
                rawPayload: ["albummid": .string(mid)]
            )
        }
    }

    func fetchQQAlbumTracks(albumMid: String) async throws -> [Track] {
        let json = try await sendJSONRequest(
            host: Self.qqCHost,
            path: "/v8/fcg-bin/fcg_v8_album_info_cp.fcg",
            query: [
                ("albummid", albumMid),
                ("format", "json"),
                ("inCharset", "utf8"),
                ("outCharset", "utf-8")
            ],
            refererHost: Self.qqRefHost
        )
        guard let data = json["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        return list.compactMap { parseQQLegacySong($0) }
    }

    func fetchQQRecommendSheets(page: Int) async throws -> PlaylistSearchPage {
        let sin = max(0, (page - 1) * 30)
        let ein = sin + 29
        let json = try await sendJSONRequest(
            host: Self.qqCHost,
            path: "/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg",
            query: [
                ("picmid", "1"),
                ("rnd", "0.5"),
                ("g_tk", "5381"),
                ("loginUin", "0"),
                ("hostUin", "0"),
                ("format", "json"),
                ("inCharset", "utf8"),
                ("outCharset", "utf-8"),
                ("notice", "0"),
                ("platform", "yqq.json"),
                ("needNewCode", "0"),
                ("categoryId", "10000000"),
                ("sortId", "5"),
                ("sin", String(sin)),
                ("ein", String(ein))
            ],
            refererHost: Self.qqRefHost
        )
        guard let data = json["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let sheets: [RemotePlaylist] = list.compactMap { item in
            guard let id = stringVal(item["dissid"]),
                  let title = stringVal(item["dissname"]) else { return nil }
            let creator = (item["creator"] as? [String: Any]).flatMap { stringVal($0["name"]) }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .tx,
                title: title,
                artist: creator,
                artworkURL: cleanArtworkURL(stringVal(item["imgurl"])),
                playCount: intVal(item["listennum"]),
                rawPayload: ["disstid": .string(id)]
            )
        }
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 30)
    }

    func fetchQQPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendJSONRequest(
            host: Self.qqCHost,
            path: "/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg",
            query: [
                ("type", "1"),
                ("json", "1"),
                ("utf8", "1"),
                ("onlysong", "0"),
                ("disstid", sheet.id),
                ("format", "json"),
                ("inCharset", "utf8"),
                ("outCharset", "utf-8")
            ],
            refererHost: Self.qqRefHost
        )
        guard let cdlist = json["cdlist"] as? [[String: Any]],
              let first = cdlist.first,
              let songlist = first["songlist"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let tracks = songlist.compactMap { parseQQLegacySong($0) }
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: true)
    }

    func searchQQ(query: String, page: Int) async throws -> SearchPage {
        let json = try await requestQQMusicU(payload: [
            "req": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": query,
                    "page_num": max(1, page),
                    "num_per_page": 20,
                    "search_type": 0
                ]
            ]
        ])
        guard let req = json["req"] as? [String: Any],
              let data = req["data"] as? [String: Any],
              let body = data["body"] as? [String: Any],
              let song = body["song"] as? [String: Any],
              let list = song["list"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let tracks = list.compactMap { parseQQSongInfo($0) }
        return SearchPage(tracks: tracks, isEnd: tracks.count < 20)
    }

    func searchQQSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        let json = try await requestQQMusicU(payload: [
            "req": [
                "module": "music.search.SearchCgiService",
                "method": "DoSearchForQQMusicDesktop",
                "param": [
                    "query": query,
                    "page_num": max(1, page),
                    "num_per_page": 20,
                    "search_type": 3
                ]
            ]
        ])
        guard let req = json["req"] as? [String: Any],
              let data = req["data"] as? [String: Any],
              let body = data["body"] as? [String: Any],
              let songlist = body["songlist"] as? [String: Any],
              let list = songlist["list"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .tx)
        }
        let sheets: [RemotePlaylist] = list.compactMap { item in
            guard let id = stringVal(item["dissid"]),
                  let title = stringVal(item["dissname"]) else { return nil }
            let creator = (item["creator"] as? [String: Any]).flatMap { stringVal($0["name"]) }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .tx,
                title: title,
                artist: creator,
                artworkURL: cleanArtworkURL(stringVal(item["imgurl"])),
                playCount: intVal(item["listennum"]),
                worksNum: intVal(item["song_count"]),
                rawPayload: ["disstid": .string(id)]
            )
        }
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 20)
    }

    func fetchQQLyric(track: Track) async throws -> LyricPayload? {
        let mid = track.rawPayload?["songmid"]?.stringValue ?? track.id
        let numericSongId: Int? = {
            if let raw = track.rawPayload?["songid"]?.stringValue, let v = Int(raw), v > 0 { return v }
            if let raw = track.rawPayload?["id"]?.stringValue, let v = Int(raw), v > 0 { return v }
            return nil
        }()

        // 1. Primary: QQ PlayLyricInfo with QRC word-by-word karaoke + translation
        if let songId = numericSongId {
            for requestsQRC in [true, false] {
                let body: [String: Any] = [
                    "comm": ["ct": 11, "cv": "1003006", "uin": 0, "tmeAppID": "qqmusiclight"],
                    "req_0": [
                        "module": "music.musichallSong.PlayLyricInfo",
                        "method": "GetPlayLyricInfo",
                        "param": [
                            "songID": songId,
                            "songMID": mid,
                            "crypt": 1,
                            "ct": 19,
                            "cv": 2111,
                            "trans": 1,
                            "roma": 0,
                            "qrc": requestsQRC ? 1 : 0,
                            "qrc_t": 0,
                            "lrc_t": 0,
                            "trans_t": 0,
                            "type": 0
                        ]
                    ]
                ]
                if let dataBytes = try? JSONSerialization.data(withJSONObject: body),
                   let dataStr = String(data: dataBytes, encoding: .utf8),
                   let json = try? await sendJSONRequest(
                    host: Self.qqUHost,
                    path: "/cgi-bin/musicu.fcg",
                    query: [("data", dataStr)],
                    refererHost: Self.qqRefHost
                   ),
                   let req0 = json["req_0"] as? [String: Any],
                   let lrcDict = req0["data"] as? [String: Any],
                   let payload = parseQQLyricResponse(lrcDict, base64Encoded: true) {
                    return payload
                }
            }
        }

        // 2. Fallback: legacy fcg_query_lyric_new.fcg
        let json = try await sendJSONRequest(
            host: Self.qqCHost,
            path: "/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
            query: [
                ("songmid", mid),
                ("format", "json"),
                ("nobase64", "0"),
                ("g_tk", "5381"),
                ("platform", "yqq")
            ],
            refererHost: Self.qqRefHost
        )
        return parseQQLyricResponse(json, base64Encoded: true)
    }

    private func parseQQLyricResponse(_ json: [String: Any], base64Encoded: Bool) -> LyricPayload? {
        guard let rawOriginal = stringVal(json["lyric"]) else { return nil }
        func decodeField(_ text: String) -> String? {
            if !base64Encoded { return QQQRCDecoder.decodeEntities(text) }
            if let qrc = QQQRCDecoder.decode(text) { return qrc }
            guard let data = Data(base64Encoded: text),
                  let str = String(data: data, encoding: .utf8), !str.isEmpty else {
                return nil
            }
            return QQQRCDecoder.decodeEntities(str)
        }
        guard let decodedLrc = decodeField(rawOriginal), !decodedLrc.isEmpty else { return nil }
        if QQQRCDecoder.isInstrumental(decodedLrc) {
            return LyricPayload(rawLyric: "[00:00.00]纯音乐，请欣赏")
        }
        let cleanedTrans: String? = stringVal(json["trans"]).flatMap(decodeField).map { text in
            text.components(separatedBy: .newlines).filter { line in
                line.replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines) != "//"
            }.joined(separator: "\n")
        }
        let validTrans = (cleanedTrans?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? cleanedTrans : nil
        let normalizedYRC = QQQRCDecoder.normalizeQRCToYRC(decodedLrc)
        if !normalizedYRC.isEmpty {
            return LyricPayload(rawLyric: normalizedYRC, translation: validTrans)
        }
        return LyricPayload(rawLyric: decodedLrc, translation: validTrans)
    }

    private func parseQQSongInfo(_ item: [String: Any]) -> Track? {
        guard let mid = stringVal(item["mid"]) ?? stringVal(item["songmid"]),
              let title = stringVal(item["name"]) ?? stringVal(item["title"]) else {
            return nil
        }
        let songId = stringVal(item["id"]) ?? mid
        let singers = (item["singer"] as? [[String: Any]] ?? [])
            .compactMap { stringVal($0["name"]) }
            .joined(separator: " / ")
        let albumDict = item["album"] as? [String: Any]
        let albumName = stringVal(albumDict?["name"]) ?? stringVal(item["albumname"])
        let albumMid = stringVal(albumDict?["mid"]) ?? stringVal(item["albummid"])
        let fileDict = item["file"] as? [String: Any]
        let mediaMid = stringVal(fileDict?["media_mid"]) ?? mid
        var payload: [String: JSONValue] = [
            "id": .string(songId),
            "songid": .string(songId),
            "songmid": .string(mid),
            "strMediaMid": .string(mediaMid),
            "platform": .string("tx")
        ]
        if let albumMid, !albumMid.isEmpty {
            payload["albummid"] = .string(albumMid)
        }
        return Track(
            id: mid,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: singers.isEmpty ? "未知歌手" : singers,
            album: albumName,
            artworkURL: qqAlbumCoverURL(albumMid: albumMid),
            duration: doubleVal(item["interval"]),
            rawPayload: payload
        )
    }

    private func parseQQLegacySong(_ item: [String: Any]) -> Track? {
        guard let mid = stringVal(item["songmid"]),
              let title = stringVal(item["songname"]) else { return nil }
        let songId = stringVal(item["songid"]) ?? mid
        let singers = (item["singer"] as? [[String: Any]] ?? [])
            .compactMap { stringVal($0["name"]) }
            .joined(separator: " / ")
        let albumMid = stringVal(item["albummid"])
        let mediaMid = stringVal(item["strMediaMid"]) ?? mid
        var payload: [String: JSONValue] = [
            "id": .string(songId),
            "songid": .string(songId),
            "songmid": .string(mid),
            "strMediaMid": .string(mediaMid),
            "platform": .string("tx")
        ]
        if let albumMid, !albumMid.isEmpty {
            payload["albummid"] = .string(albumMid)
        }
        return Track(
            id: mid,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: singers.isEmpty ? "未知歌手" : singers,
            album: stringVal(item["albumname"]),
            artworkURL: qqAlbumCoverURL(albumMid: albumMid),
            duration: doubleVal(item["interval"]),
            rawPayload: payload
        )
    }

    // MARK: - Netease (WY)

    func fetchNeteaseTopLists() async throws -> [TopListGroup] {
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/toplist",
            refererHost: Self.wyHost
        )
        guard let list = json["list"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let summaries: [TopListSummary] = list.compactMap { item in
            guard let id = stringVal(item["id"]),
                  let title = stringVal(item["name"]) else { return nil }
            let period = stringVal(item["updateFrequency"]) ?? "每天"
            return TopListSummary(
                id: id,
                sourceId: sourceId,
                title: title,
                description: period,
                artworkURL: cleanArtworkURL(stringVal(item["coverImgUrl"])),
                rawPayload: [
                    "id": .string(id),
                    "period": .string(period)
                ]
            )
        }
        return [TopListGroup(id: "wy-official", title: "网易云官方榜", lists: summaries)]
    }

    func fetchNeteasePlaylistDetail(id: String, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/v6/playlist/detail",
            query: [("id", id), ("n", "100"), ("s", "0")],
            refererHost: Self.wyHost
        )
        guard let playlist = json["playlist"] as? [String: Any] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let rawTracks = playlist["tracks"] as? [[String: Any]] ?? []
        var tracks = rawTracks.compactMap { parseNeteaseTrack($0) }

        if tracks.count < 20, let trackIds = playlist["trackIds"] as? [[String: Any]], !trackIds.isEmpty {
            let ids = trackIds.prefix(80).compactMap { stringVal($0["id"]) }
            if let hydrated = try? await fetchNeteaseTracksByIds(ids), !hydrated.isEmpty {
                tracks = hydrated
            }
        }
        return PlaylistDetailPage(tracks: tracks, isEnd: true)
    }

    private func fetchNeteaseTracksByIds(_ ids: [String]) async throws -> [Track] {
        guard !ids.isEmpty else { return [] }
        let cArray = ids.map { "{\"id\":\($0)}" }.joined(separator: ",")
        var formComp = URLComponents()
        formComp.queryItems = [URLQueryItem(name: "c", value: "[\(cArray)]")]
        let formBody = (formComp.percentEncodedQuery ?? "").data(using: .utf8)
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/v3/song/detail",
            method: "POST",
            refererHost: Self.wyHost,
            extraHeaders: ["Content-Type": "application/x-www-form-urlencoded"],
            body: formBody
        )
        let songs = json["songs"] as? [[String: Any]] ?? []
        return songs.compactMap { parseNeteaseTrack($0) }
    }

    func fetchNeteaseNewSongs() async throws -> [Track] {
        if let json = try? await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/personalized/newsong",
            query: [("limit", "30")],
            refererHost: Self.wyHost
        ), let result = json["result"] as? [[String: Any]] {
            let parsed = result.compactMap { item -> Track? in
                let songObj = (item["song"] as? [String: Any]) ?? item
                return parseNeteaseTrack(songObj)
            }
            if !parsed.isEmpty { return parsed }
        }
        let fallbackJSON = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/v1/discovery/new/songs",
            query: [("type", "0")],
            refererHost: Self.wyHost
        )
        let data = fallbackJSON["data"] as? [[String: Any]] ?? []
        return data.prefix(40).compactMap { parseNeteaseTrack($0) }
    }

    func fetchNeteaseNewAlbums() async throws -> [OfficialAlbumSummary] {
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/album/new",
            query: [("area", "ALL"), ("limit", "20"), ("offset", "0")],
            refererHost: Self.wyHost
        )
        guard let albums = json["albums"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        return albums.compactMap { item in
            guard let id = stringVal(item["id"]),
                  let title = stringVal(item["name"]) else { return nil }
            let artists = (item["artists"] as? [[String: Any]] ?? [])
                .compactMap { stringVal($0["name"]) }
                .joined(separator: " / ")
            return OfficialAlbumSummary(
                id: id,
                sourceId: sourceId,
                platformCode: .wy,
                title: title,
                artist: artists.isEmpty ? "群星" : artists,
                artworkURL: cleanArtworkURL(stringVal(item["picUrl"])),
                trackCount: intVal(item["size"]),
                rawPayload: ["albumId": .string(id)]
            )
        }
    }

    func fetchNeteaseAlbumTracks(albumId: String) async throws -> [Track] {
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/v1/album/\(albumId)",
            refererHost: Self.wyHost
        )
        let songs = json["songs"] as? [[String: Any]] ?? []
        return songs.compactMap { parseNeteaseTrack($0) }
    }

    func fetchNeteaseRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        let offset = max(0, (page - 1) * 30)
        let cat = (tag?.isEmpty == false) ? tag! : "全部"
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/playlist/list",
            query: [
                ("cat", cat),
                ("order", "hot"),
                ("limit", "30"),
                ("offset", String(offset))
            ],
            refererHost: Self.wyHost
        )
        guard let playlists = json["playlists"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let sheets: [RemotePlaylist] = playlists.compactMap { item in
            guard let id = stringVal(item["id"]),
                  let title = stringVal(item["name"]) else { return nil }
            let creator = (item["creator"] as? [String: Any]).flatMap { stringVal($0["nickname"]) }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .wy,
                title: title,
                artist: creator,
                artworkURL: cleanArtworkURL(stringVal(item["coverImgUrl"])),
                playCount: intVal(item["playCount"]),
                worksNum: intVal(item["trackCount"]),
                description: stringVal(item["description"]),
                rawPayload: ["id": .string(id)]
            )
        }
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 30)
    }

    func searchNetease(query: String, page: Int) async throws -> SearchPage {
        let offset = max(0, (page - 1) * 20)
        var formComp = URLComponents()
        formComp.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/cloudsearch/pc",
            method: "POST",
            refererHost: Self.wyHost,
            extraHeaders: ["Content-Type": "application/x-www-form-urlencoded"],
            body: (formComp.percentEncodedQuery ?? "").data(using: .utf8)
        )
        guard let result = json["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let tracks = songs.compactMap { parseNeteaseTrack($0) }
        return SearchPage(tracks: tracks, isEnd: tracks.count < 20)
    }

    func searchNeteaseSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        let offset = max(0, (page - 1) * 20)
        var formComp = URLComponents()
        formComp.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1000"),
            URLQueryItem(name: "limit", value: "20"),
            URLQueryItem(name: "offset", value: String(offset))
        ]
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/cloudsearch/pc",
            method: "POST",
            refererHost: Self.wyHost,
            extraHeaders: ["Content-Type": "application/x-www-form-urlencoded"],
            body: (formComp.percentEncodedQuery ?? "").data(using: .utf8)
        )
        guard let result = json["result"] as? [String: Any],
              let playlists = result["playlists"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .wy)
        }
        let sheets: [RemotePlaylist] = playlists.compactMap { item in
            guard let id = stringVal(item["id"]),
                  let title = stringVal(item["name"]) else { return nil }
            let creator = (item["creator"] as? [String: Any]).flatMap { stringVal($0["nickname"]) }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .wy,
                title: title,
                artist: creator,
                artworkURL: cleanArtworkURL(stringVal(item["coverImgUrl"])),
                playCount: intVal(item["playCount"]),
                worksNum: intVal(item["trackCount"]),
                description: stringVal(item["description"]),
                rawPayload: ["id": .string(id)]
            )
        }
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 20)
    }

    func fetchNeteaseLyric(track: Track) async throws -> LyricPayload? {
        let id = track.resolverSongId
        // 1. Primary: NetEase EAPI /eapi/song/lyric/v1 for YRC word-by-word karaoke + translation
        if let numericId = Int(id), numericId > 0 {
            let header: [String: String] = [
                "os": "ios",
                "appver": "9.0.90",
                "osver": "18.0",
                "buildver": String(Int(Date().timeIntervalSince1970)),
                "channel": "distribution",
                "requestId": "\(Int(Date().timeIntervalSince1970 * 1000))_0000"
            ]
            let payload: [String: Any] = [
                "id": numericId,
                "cp": false,
                "tv": -1,
                "lv": -1,
                "rv": -1,
                "kv": -1,
                "yv": -1,
                "ytv": -1,
                "yrv": -1,
                "e_r": false,
                "header": header
            ]
            if let jsonBody = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
                let form = NeteaseEAPICrypto.eapi(apiPath: "/api/song/lyric/v1", payload: jsonBody)
                var formComp = URLComponents()
                formComp.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
                if let eapiJSON = try? await sendJSONRequest(
                    host: "interface.music.163.com",
                    path: "/eapi/song/lyric/v1",
                    method: "POST",
                    refererHost: Self.wyHost,
                    extraHeaders: ["Content-Type": "application/x-www-form-urlencoded"],
                    body: (formComp.percentEncodedQuery ?? "").data(using: .utf8)
                ) {
                    let yrc = (eapiJSON["yrc"] as? [String: Any]).flatMap { stringVal($0["lyric"]) }
                    let lrc = (eapiJSON["lrc"] as? [String: Any]).flatMap { stringVal($0["lyric"]) }
                    let ytlrc = (eapiJSON["ytlrc"] as? [String: Any]).flatMap { stringVal($0["lyric"]) }
                    let tlyric = (eapiJSON["tlyric"] as? [String: Any]).flatMap { stringVal($0["lyric"]) }
                    if let yrc, !yrc.isEmpty {
                        return LyricPayload(rawLyric: yrc, translation: ytlrc ?? tlyric)
                    }
                    if let lrc, !lrc.isEmpty {
                        return LyricPayload(rawLyric: lrc, translation: tlyric ?? ytlrc)
                    }
                }
            }
        }

        // 2. Fallback: public /api/song/lyric
        let json = try await sendJSONRequest(
            host: Self.wyHost,
            path: "/api/song/lyric",
            query: [("id", id), ("lv", "1"), ("tv", "1")],
            refererHost: Self.wyHost
        )
        guard let lrcDict = json["lrc"] as? [String: Any],
              let lrc = stringVal(lrcDict["lyric"]), !lrc.isEmpty else {
            return nil
        }
        let tlyric = (json["tlyric"] as? [String: Any]).flatMap { stringVal($0["lyric"]) }
        return LyricPayload(rawLyric: lrc, translation: tlyric)
    }

    private func parseNeteaseTrack(_ item: [String: Any]) -> Track? {
        guard let id = stringVal(item["id"]),
              let title = stringVal(item["name"]) else { return nil }
        let artistsArray = (item["ar"] as? [[String: Any]]) ?? (item["artists"] as? [[String: Any]]) ?? []
        let artist = artistsArray.compactMap { stringVal($0["name"]) }.joined(separator: " / ")
        let albumDict = (item["al"] as? [String: Any]) ?? (item["album"] as? [String: Any])
        let albumName = stringVal(albumDict?["name"])
        let albumId = stringVal(albumDict?["id"])
        let picRaw = stringVal(albumDict?["picUrl"])
        let durationMs = doubleVal(item["dt"]) ?? doubleVal(item["duration"])
        let durationSec = durationMs.map { $0 > 1000 ? $0 / 1000.0 : $0 }

        var payload: [String: JSONValue] = [
            "id": .string(id),
            "songmid": .string(id),
            "platform": .string("wy")
        ]
        if let albumId { payload["albumId"] = .string(albumId) }

        return Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .wy,
            title: title,
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: albumName,
            artworkURL: cleanArtworkURL(picRaw),
            duration: durationSec,
            rawPayload: payload
        )
    }
}
