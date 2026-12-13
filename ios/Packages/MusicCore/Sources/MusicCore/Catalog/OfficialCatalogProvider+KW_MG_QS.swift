import Foundation

// MARK: - 4. 酷我音乐 (KW), 5. 咪咕音乐 (MG) & 6. 汽水音乐 (QS)

extension OfficialCatalogProvider {
    private static let kwQukuHost = "qukudata.kuwo.cn"
    private static let kwBangHost = "kbangserver.kuwo.cn"
    private static let kwWapiHost = "wapi.kuwo.cn"
    private static let kwPlHost = "nplserver.kuwo.cn"
    private static let kwSearchHost = "search.kuwo.cn"
    private static let kwMHost = "m.kuwo.cn"
    private static let kwRefHost = "www.kuwo.cn"

    private static let mgAppHost = "app.c.nf.migu.cn"
    private static let mgMHost = "m.music.migu.cn"
    private static let mgPdHost = "pd.musicapp.migu.cn"
    private static let mgWebHost = "music.migu.cn"

    private static let qsShareHost = "music.douyin.com"
    private static let qsChartHost = "aweme.snssdk.com"

    // MARK: - Kuwo (KW)

    private static let kwCuratedCharts: [(id: String, title: String, period: String)] = [
        ("93", "酷我飙升榜", "每天"),
        ("17", "酷我新歌榜", "每天"),
        ("16", "酷我热歌榜", "每天"),
        ("158", "抖音热歌榜", "每天"),
        ("292", "会员畅听榜", "每天"),
        ("284", "酷我热评榜", "每天"),
        ("242", "华语榜", "每周"),
        ("22", "欧美榜", "每周"),
        ("23", "日韩榜", "每周"),
        ("145", "怀旧金曲榜", "每周")
    ]

    private func sendKuwoJSON(
        host: String,
        path: String,
        query: [(String, String)],
        preferHTTPS: Bool = true,
        refererHost: String = Self.kwRefHost
    ) async throws -> [String: Any] {
        let schemes = preferHTTPS ? ["https", "http"] : ["http", "https"]
        var lastError: Error?
        for scheme in schemes {
            do {
                return try await sendJSONRequest(
                    scheme: scheme,
                    host: host,
                    path: path,
                    query: query,
                    refererHost: refererHost
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OfficialCatalogError.invalidResponse(platform: .kw)
    }

    func fetchKuwoTopLists() async throws -> [TopListGroup] {
        // 1. Primary: Kuwo mobile H5 rank directory API (HTTPS JSON, no CSRF required)
        if let json = try? await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5app/api/mobile/v1/typelist/rank",
            query: [],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        ),
           let groups = parseKuwoMobileTopLists(json), !groups.isEmpty {
            return groups
        }

        // 2. Fallback: legacy qukudata tree API (HTTP/HTTPS with relaxed JSON parser)
        if let json = try? await sendKuwoJSON(
            host: Self.kwQukuHost,
            path: "/q.k",
            query: [
                ("op", "query"),
                ("cont", "tree"),
                ("node", "2"),
                ("pn", "0"),
                ("rn", "100"),
                ("fmt", "json"),
                ("level", "2")
            ],
            preferHTTPS: false
        ),
           let child = json["child"] as? [[String: Any]] {
            var summaries: [TopListSummary] = []
            for item in child {
                guard let sourceIdRaw = stringVal(item["sourceid"]),
                      let name = stringVal(item["name"]) else { continue }
                let period = stringVal(item["info"]) ?? "每天"
                summaries.append(
                    TopListSummary(
                        id: sourceIdRaw,
                        sourceId: sourceId,
                        title: name,
                        description: period,
                        artworkURL: cleanArtworkURL(stringVal(item["pic"])),
                        rawPayload: [
                            "bangId": .string(sourceIdRaw),
                            "period": .string(period)
                        ]
                    )
                )
            }
            if !summaries.isEmpty {
                return [TopListGroup(id: "kw-official", title: "酷我官方榜", lists: summaries)]
            }
        }

        // 3. Verified curated fallback: probe 酷我飙升榜 (93) or 酷我热歌榜 (16) live songs
        for probeId in ["93", "16", "17"] {
            let probe = TopListSummary(id: probeId, sourceId: sourceId, title: "酷我官方榜")
            if let detail = try? await fetchKuwoTopListDetail(list: probe, page: 1), !detail.tracks.isEmpty {
                let summaries = Self.kwCuratedCharts.enumerated().map { idx, entry in
                    TopListSummary(
                        id: entry.id,
                        sourceId: sourceId,
                        title: entry.title,
                        description: entry.period,
                        artworkURL: idx == 0 ? detail.tracks.first?.artworkURL : nil,
                        rawPayload: [
                            "bangId": .string(entry.id),
                            "period": .string(entry.period)
                        ]
                    )
                }
                return [TopListGroup(id: "kw-official", title: "酷我官方榜", lists: summaries)]
            }
        }

        throw OfficialCatalogError.invalidResponse(platform: .kw)
    }

    private func parseKuwoMobileTopLists(_ json: [String: Any]) -> [TopListGroup]? {
        let rawList: [[String: Any]]? = {
            if let arr = json["data"] as? [[String: Any]] { return arr }
            if let data = json["data"] as? [String: Any] {
                return (data["list"] as? [[String: Any]]) ?? (data["rankList"] as? [[String: Any]])
            }
            return nil
        }()
        guard let rawList, !rawList.isEmpty else { return nil }

        var groups: [TopListGroup] = []
        var flatSummaries: [TopListSummary] = []

        for entry in rawList {
            if let children = entry["list"] as? [[String: Any]], !children.isEmpty {
                let groupTitle = stringVal(entry["name"]) ?? "酷我官方榜"
                let lists: [TopListSummary] = children.compactMap { item in
                    guard let id = stringVal(item["sourceid"]) ?? stringVal(item["id"]) ?? stringVal(item["bangId"]),
                          let name = stringVal(item["name"]) else { return nil }
                    let period = stringVal(item["pub"]) ?? stringVal(item["info"]) ?? "每天"
                    return TopListSummary(
                        id: id,
                        sourceId: sourceId,
                        title: name,
                        description: period,
                        artworkURL: cleanArtworkURL(stringVal(item["pic"]) ?? stringVal(item["pic2"])),
                        rawPayload: ["bangId": .string(id), "period": .string(period)]
                    )
                }
                if !lists.isEmpty {
                    groups.append(TopListGroup(id: "kw-\(groupTitle)", title: groupTitle, lists: lists))
                }
            } else if let id = stringVal(entry["sourceid"]) ?? stringVal(entry["id"]) ?? stringVal(entry["bangId"]),
                      let name = stringVal(entry["name"]) {
                let period = stringVal(entry["pub"]) ?? stringVal(entry["info"]) ?? "每天"
                flatSummaries.append(
                    TopListSummary(
                        id: id,
                        sourceId: sourceId,
                        title: name,
                        description: period,
                        artworkURL: cleanArtworkURL(stringVal(entry["pic"]) ?? stringVal(entry["pic2"])),
                        rawPayload: ["bangId": .string(id), "period": .string(period)]
                    )
                )
            }
        }
        if !groups.isEmpty { return groups }
        if !flatSummaries.isEmpty {
            return [TopListGroup(id: "kw-official", title: "酷我官方榜", lists: flatSummaries)]
        }
        return nil
    }

    func fetchKuwoTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let pn0 = max(0, page - 1)
        let pn1 = max(1, page)

        // 1. Primary: kbangserver.kuwo.cn/ksong.s (no login/CSRF required, try HTTP & HTTPS)
        if let json = try? await sendKuwoJSON(
            host: Self.kwBangHost,
            path: "/ksong.s",
            query: [
                ("from", "pc"),
                ("fmt", "json"),
                ("pn", String(pn0)),
                ("rn", "30"),
                ("type", "bang"),
                ("data", "content"),
                ("id", list.id),
                ("show_copyright_off", "0"),
                ("pcmp4", "1"),
                ("isbang", "1")
            ],
            preferHTTPS: false
        ),
           let musicList = json["musiclist"] as? [[String: Any]] {
            let tracks = musicList.compactMap { parseKuwoTrack($0) }
            if !tracks.isEmpty {
                return PlaylistDetailPage(tracks: tracks, isEnd: tracks.count < 30)
            }
        }

        // 2. Fallback: m.kuwo.cn mobile rank music endpoint
        let mobileJSON = try await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5app/api/mobile/v1/music/rank",
            query: [
                ("bangId", list.id),
                ("pn", String(pn1)),
                ("rn", "30")
            ],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        )
        let data = mobileJSON["data"] as? [String: Any]
        let musicList = (data?["musicList"] as? [[String: Any]])
            ?? (data?["list"] as? [[String: Any]])
            ?? (mobileJSON["musiclist"] as? [[String: Any]])
        guard let musicList else {
            throw OfficialCatalogError.invalidResponse(platform: .kw)
        }
        let tracks = musicList.compactMap { parseKuwoTrack($0) }
        return PlaylistDetailPage(tracks: tracks, isEnd: tracks.count < 30)
    }

    func fetchKuwoNewSongs() async throws -> [Track] {
        for (id, title) in [("17", "酷我新歌榜"), ("93", "酷我飙升榜"), ("16", "酷我热歌榜")] {
            let list = TopListSummary(id: id, sourceId: sourceId, title: title)
            if let detail = try? await fetchKuwoTopListDetail(list: list, page: 1), !detail.tracks.isEmpty {
                return detail.tracks
            }
        }
        throw OfficialCatalogError.emptyResult(platform: .kw)
    }

    func fetchKuwoNewAlbums() async throws -> [OfficialAlbumSummary] {
        let json = try await sendKuwoJSON(
            host: Self.kwSearchHost,
            path: "/r.s",
            query: [
                ("pn", "0"),
                ("rn", "20"),
                ("stype", "albumlist"),
                ("sortby", "1"),
                ("outformat", "json"),
                ("encoding", "utf8"),
                ("rformat", "json")
            ],
            preferHTTPS: false
        )
        guard let albumlist = json["albumlist"] as? [[String: Any]], !albumlist.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: .kw)
        }
        return albumlist.compactMap { item in
            guard let id = stringVal(item["albumid"]),
                  let title = stringVal(item["name"]) ?? stringVal(item["album"]) else { return nil }
            let pic = stringVal(item["pic"]).flatMap { raw -> URL? in
                if raw.hasPrefix("http") { return cleanArtworkURL(raw) }
                return try? buildEndpointURL(host: "img4.kuwo.cn", path: "/star/albumcover/\(raw)")
            }
            return OfficialAlbumSummary(
                id: id,
                sourceId: sourceId,
                platformCode: .kw,
                title: title,
                artist: stringVal(item["artist"]) ?? "群星",
                artworkURL: pic,
                releaseDate: stringVal(item["pub"]),
                rawPayload: ["albumId": .string(id)]
            )
        }
    }

    func fetchKuwoAlbumTracks(albumId: String) async throws -> [Track] {
        let json = try await sendKuwoJSON(
            host: Self.kwSearchHost,
            path: "/r.s",
            query: [
                ("pn", "0"),
                ("rn", "50"),
                ("stype", "albuminfo"),
                ("albumid", albumId),
                ("encoding", "utf8"),
                ("rformat", "json")
            ],
            preferHTTPS: false
        )
        let musiclist = json["musiclist"] as? [[String: Any]] ?? []
        return musiclist.compactMap { parseKuwoTrack($0) }
    }

    func fetchKuwoRecommendSheets(page: Int) async throws -> PlaylistSearchPage {
        // 1. Primary: wapi.kuwo.cn (try HTTPS then HTTP)
        if let json = try? await sendKuwoJSON(
            host: Self.kwWapiHost,
            path: "/api/pc/classify/playlist/getRcmPlayList",
            query: [
                ("loginUid", "0"),
                ("loginSid", "0"),
                ("appUid", "76039576"),
                ("pn", String(max(1, page))),
                ("rn", "30"),
                ("order", "hot")
            ],
            preferHTTPS: true
        ),
           let data = json["data"] as? [String: Any],
           let list = data["data"] as? [[String: Any]] {
            let sheets = parseKuwoSheets(from: list)
            if !sheets.isEmpty {
                return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 30)
            }
        }

        // 2. Fallback: m.kuwo.cn mobile recommended playlists
        let mobileJSON = try await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5app/api/mobile/v1/typelist/playlist",
            query: [
                ("order", "hot"),
                ("pn", String(max(1, page))),
                ("rn", "30")
            ],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        )
        let data = mobileJSON["data"] as? [String: Any]
        let list = (data?["data"] as? [[String: Any]])
            ?? (data?["list"] as? [[String: Any]])
            ?? (mobileJSON["data"] as? [[String: Any]])
        guard let list else {
            throw OfficialCatalogError.invalidResponse(platform: .kw)
        }
        let sheets = parseKuwoSheets(from: list)
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 30)
    }

    private func parseKuwoSheets(from list: [[String: Any]]) -> [RemotePlaylist] {
        list.compactMap { item in
            guard let id = stringVal(item["id"]) ?? stringVal(item["pid"]),
                  let title = stringVal(item["name"]) else { return nil }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .kw,
                title: title,
                artist: stringVal(item["uname"]) ?? stringVal(item["userName"]),
                artworkURL: cleanArtworkURL(stringVal(item["img"]) ?? stringVal(item["pic"])),
                playCount: intVal(item["listencnt"]) ?? intVal(item["playCnt"]),
                worksNum: intVal(item["total"]) ?? intVal(item["songNum"]),
                description: stringVal(item["desc"]) ?? stringVal(item["info"]),
                rawPayload: ["pid": .string(id)]
            )
        }
    }

    func fetchKuwoPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let pn0 = max(0, page - 1)
        let pn1 = max(1, page)

        // 1. Primary: nplserver.kuwo.cn/pl.svc (HTTP/HTTPS)
        if let json = try? await sendKuwoJSON(
            host: Self.kwPlHost,
            path: "/pl.svc",
            query: [
                ("op", "getlistinfo"),
                ("pid", sheet.id),
                ("pn", String(pn0)),
                ("rn", "30"),
                ("encode", "utf8"),
                ("identity", "kuwo"),
                ("pcmp4", "1"),
                ("vipver", "MUSIC_9.0.5.0_W1"),
                ("newver", "1")
            ],
            preferHTTPS: false
        ),
           let musicList = json["musiclist"] as? [[String: Any]] {
            let tracks = musicList.compactMap { parseKuwoTrack($0) }
            if !tracks.isEmpty {
                return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: tracks.count < 30)
            }
        }

        // 2. Fallback: m.kuwo.cn mobile playlist detail
        let mobileJSON = try await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5app/api/mobile/v1/music/playlist/\(sheet.id)",
            query: [("pn", String(pn1)), ("rn", "30")],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        )
        let data = mobileJSON["data"] as? [String: Any]
        let musicList = (data?["musicList"] as? [[String: Any]])
            ?? (data?["list"] as? [[String: Any]])
            ?? (mobileJSON["musiclist"] as? [[String: Any]])
        guard let musicList else {
            throw OfficialCatalogError.invalidResponse(platform: .kw)
        }
        let tracks = musicList.compactMap { parseKuwoTrack($0) }
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: tracks.count < 30)
    }

    func searchKuwo(query: String, page: Int) async throws -> SearchPage {
        let pn0 = max(0, page - 1)
        let pn1 = max(1, page)

        // 1. Primary: search.kuwo.cn/r.s (HTTP/HTTPS, supports relaxed single-quoted JSON)
        if let json = try? await sendKuwoJSON(
            host: Self.kwSearchHost,
            path: "/r.s",
            query: [
                ("client", "kt"),
                ("all", query),
                ("pn", String(pn0)),
                ("rn", "20"),
                ("uid", "794762570"),
                ("ver", "kwplayer_ar_9.2.2.1"),
                ("vipver", "1"),
                ("show_copyright_off", "1"),
                ("newver", "1"),
                ("ft", "music"),
                ("cluster", "0"),
                ("strategy", "2012"),
                ("encoding", "utf8"),
                ("rformat", "json"),
                ("vermerge", "1"),
                ("mobi", "1"),
                ("issubtitle", "1")
            ],
            preferHTTPS: false
        ),
           let abslist = json["abslist"] as? [[String: Any]] {
            let tracks = abslist.compactMap { parseKuwoTrack($0) }
            if !tracks.isEmpty {
                return SearchPage(tracks: tracks, isEnd: tracks.count < 20)
            }
        }

        // 2. Fallback: m.kuwo.cn mobile search API
        let mobileJSON = try await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5app/api/mobile/v1/search/all",
            query: [
                ("key", query),
                ("pn", String(pn1)),
                ("rn", "20")
            ],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        )
        let data = mobileJSON["data"] as? [String: Any]
        let list = (data?["list"] as? [[String: Any]])
            ?? (data?["musicList"] as? [[String: Any]])
            ?? (mobileJSON["abslist"] as? [[String: Any]])
        guard let list else {
            throw OfficialCatalogError.invalidResponse(platform: .kw)
        }
        let tracks = list.compactMap { parseKuwoTrack($0) }
        return SearchPage(tracks: tracks, isEnd: tracks.count < 20)
    }

    func fetchKuwoLyric(track: Track) async throws -> LyricPayload? {
        let rid = track.rawPayload?["rid"]?.stringValue ?? track.id
        let json = try await sendKuwoJSON(
            host: Self.kwMHost,
            path: "/newh5/singles/songinfoandlrc",
            query: [("musicId", rid)],
            preferHTTPS: true,
            refererHost: Self.kwMHost
        )
        guard let data = json["data"] as? [String: Any],
              let lrclist = data["lrclist"] as? [[String: Any]], !lrclist.isEmpty else {
            return nil
        }
        var lines: [String] = []
        for entry in lrclist {
            guard let sec = doubleVal(entry["time"]),
                  let text = stringVal(entry["lineLyric"]) else { continue }
            let mins = Int(max(0, sec)) / 60
            let rem = max(0, sec) - Double(mins * 60)
            lines.append(String(format: "[%02d:%05.2f]%@", mins, rem, text))
        }
        guard !lines.isEmpty else { return nil }
        return LyricPayload(rawLyric: lines.joined(separator: "\n"))
    }

    private func parseKuwoTrack(_ item: [String: Any]) -> Track? {
        let rawId = stringVal(item["id"]) ?? stringVal(item["rid"]) ?? stringVal(item["MUSICRID"])
        guard let rawId else { return nil }
        let rid = rawId.replacingOccurrences(of: "MUSIC_", with: "")
        guard !rid.isEmpty,
              let title = stringVal(item["name"]) ?? stringVal(item["SONGNAME"]) ?? stringVal(item["NAME"]) else {
            return nil
        }
        let artist = (stringVal(item["artist"]) ?? stringVal(item["ARTIST"]) ?? "未知歌手")
            .replacingOccurrences(of: "&", with: " / ")
        let album = stringVal(item["album"]) ?? stringVal(item["ALBUM"])
        let artworkURL: URL? = {
            guard let direct = stringVal(item["pic"]) ?? stringVal(item["albumpic"]) ?? stringVal(item["web_albumpic_short"]) else {
                return nil
            }
            if direct.hasPrefix("http") || direct.hasPrefix("//") {
                return cleanArtworkURL(direct)
            }
            return try? buildEndpointURL(host: "img4.kuwo.cn", path: "/star/albumcover/\(direct)")
        }()
        let duration = doubleVal(item["duration"]) ?? doubleVal(item["DURATION"])
        let payload: [String: JSONValue] = [
            "id": .string(rid),
            "rid": .string(rid),
            "songmid": .string(rid),
            "platform": .string("kw")
        ]
        return Track(
            id: rid,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .kw,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            duration: duration,
            rawPayload: payload
        )
    }

    // MARK: - Migu (MG)

    func fetchMiguTopLists() async throws -> [TopListGroup] {
        let curated: [(id: String, title: String, period: String)] = [
            ("27553319", "尖叫新歌榜", "每天"),
            ("27186466", "尖叫热歌榜", "每天"),
            ("27553408", "尖叫原创榜", "每周"),
            ("23189399", "内地榜", "每周"),
            ("23189800", "港台榜", "每周"),
            ("19190036", "欧美榜", "每周"),
            ("23195484", "日韩榜", "每周")
        ]
        let probe = TopListSummary(id: "27553319", sourceId: sourceId, title: "尖叫新歌榜")
        let probeDetail = try await fetchMiguTopListDetail(list: probe, page: 1)
        guard !probeDetail.tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: .mg)
        }
        let summaries = curated.enumerated().map { idx, entry in
            TopListSummary(
                id: entry.id,
                sourceId: sourceId,
                title: entry.title,
                description: entry.period,
                artworkURL: idx == 0 ? probeDetail.tracks.first?.artworkURL : nil,
                rawPayload: [
                    "columnId": .string(entry.id),
                    "period": .string(entry.period)
                ]
            )
        }
        return [TopListGroup(id: "mg-official", title: "咪咕官方榜", lists: summaries)]
    }

    func fetchMiguTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendJSONRequest(
            host: Self.mgAppHost,
            path: "/MIGUM2.0/v1.0/content/querycontentbyId.do",
            query: [("columnId", list.id), ("needAll", "0")],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let columnInfo = json["columnInfo"] as? [String: Any],
              let contents = columnInfo["contents"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        let tracks = contents.compactMap { entry -> Track? in
            let info = (entry["objectInfo"] as? [String: Any]) ?? entry
            return parseMiguTrack(info)
        }
        return PlaylistDetailPage(tracks: tracks, isEnd: true)
    }

    func fetchMiguNewSongs() async throws -> [Track] {
        let newList = TopListSummary(id: "27553319", sourceId: sourceId, title: "尖叫新歌榜")
        return try await fetchMiguTopListDetail(list: newList, page: 1).tracks
    }

    func fetchMiguNewAlbums() async throws -> [OfficialAlbumSummary] {
        let json = try await sendJSONRequest(
            host: Self.mgMHost,
            path: "/migu/remoting/cms_list_tag",
            query: [("nid", "23854016"), ("pageSize", "20"), ("pageNo", "0")],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let result = json["result"] as? [String: Any],
              let results = result["results"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        return results.compactMap { entry in
            let data = (entry["albumData"] as? [String: Any]) ?? entry
            guard let id = stringVal(data["albumId"]) ?? stringVal(data["id"]),
                  let title = stringVal(data["albumName"]) ?? stringVal(data["title"]) else { return nil }
            return OfficialAlbumSummary(
                id: id,
                sourceId: sourceId,
                platformCode: .mg,
                title: title,
                artist: stringVal(data["singerName"]) ?? "群星",
                artworkURL: cleanArtworkURL(stringVal(data["picM"]) ?? stringVal(data["picL"])),
                releaseDate: stringVal(data["publishDate"]),
                rawPayload: ["albumId": .string(id)]
            )
        }
    }

    func fetchMiguAlbumTracks(albumId: String) async throws -> [Track] {
        let json = try await sendJSONRequest(
            host: Self.mgAppHost,
            path: "/MIGUM2.0/v1.0/content/resourceinfo.do",
            query: [
                ("needSimple", "00"),
                ("resourceId", albumId),
                ("resourceType", "2003")
            ],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let resources = json["resource"] as? [[String: Any]],
              let first = resources.first,
              let songItems = first["songItems"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        return songItems.compactMap { parseMiguTrack($0) }
    }

    func fetchMiguRecommendSheets(page: Int) async throws -> PlaylistSearchPage {
        let startIndex = max(0, (page - 1) * 20)
        let json = try await sendJSONRequest(
            host: Self.mgMHost,
            path: "/migu/remoting/playlist_bycolumnid_tag",
            query: [
                ("playListType", "2"),
                ("type", "1"),
                ("columnId", "15127272"),
                ("tagId", ""),
                ("startIndex", String(startIndex))
            ],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let retMsg = json["retMsg"] as? [String: Any],
              let playlist = retMsg["playlist"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        let sheets: [RemotePlaylist] = playlist.compactMap { item in
            guard let id = stringVal(item["playListId"]),
                  let title = stringVal(item["playListName"]) else { return nil }
            return RemotePlaylist(
                id: id,
                sourceId: sourceId,
                platformCode: .mg,
                title: title,
                artist: stringVal(item["createName"]),
                artworkURL: cleanArtworkURL(stringVal(item["image"])),
                playCount: intVal(item["playCount"]),
                worksNum: intVal(item["contentCount"]),
                description: stringVal(item["summary"]),
                rawPayload: ["playListId": .string(id)]
            )
        }
        return PlaylistSearchPage(playlists: sheets, isEnd: sheets.count < 20)
    }

    func fetchMiguPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let json = try await sendJSONRequest(
            host: Self.mgAppHost,
            path: "/MIGUM2.0/v1.0/content/resourceinfo.do",
            query: [
                ("needSimple", "00"),
                ("resourceId", sheet.id),
                ("resourceType", "2021")
            ],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let resources = json["resource"] as? [[String: Any]],
              let first = resources.first,
              let songItems = first["songItems"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        let tracks = songItems.compactMap { parseMiguTrack($0) }
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: true)
    }

    func searchMigu(query: String, page: Int) async throws -> SearchPage {
        let json = try await sendJSONRequest(
            host: Self.mgPdHost,
            path: "/MIGUM3.0/v1.0/content/search_all.do",
            query: [
                ("text", query),
                ("pageNo", String(max(1, page))),
                ("pageSize", "20"),
                ("searchSwitch", "{\"song\":1}")
            ],
            refererHost: Self.mgMHost,
            extraHeaders: ["channel": "0146951"]
        )
        guard let songResult = json["songResultData"] as? [String: Any],
              let results = songResult["result"] as? [[String: Any]] else {
            throw OfficialCatalogError.invalidResponse(platform: .mg)
        }
        let tracks = results.compactMap { parseMiguTrack($0) }
        return SearchPage(tracks: tracks, isEnd: tracks.count < 20)
    }

    func fetchMiguLyric(track: Track) async throws -> LyricPayload? {
        if let lrcURLStr = track.rawPayload?["lyricUrl"]?.stringValue,
           let lrcURL = cleanArtworkURL(lrcURLStr) {
            let resp = try await sendRequest(url: lrcURL, refererHost: Self.mgMHost)
            if !resp.body.isEmpty {
                return LyricPayload(rawLyric: resp.body)
            }
        }
        let cid = track.rawPayload?["copyrightId"]?.stringValue ?? track.id
        let json = try await sendJSONRequest(
            host: Self.mgWebHost,
            path: "/v3/api/music/audioPlayer/getLyric",
            query: [("copyrightId", cid)],
            refererHost: Self.mgWebHost
        )
        guard let lrc = stringVal(json["lyric"]), !lrc.isEmpty else { return nil }
        return LyricPayload(rawLyric: lrc)
    }

    private func parseMiguTrack(_ item: [String: Any]) -> Track? {
        let copyrightId = stringVal(item["copyrightId"])
        let songId = stringVal(item["songId"]) ?? stringVal(item["id"])
        guard let primaryId = copyrightId ?? songId, !primaryId.isEmpty,
              let title = stringVal(item["songName"]) ?? stringVal(item["name"]) else {
            return nil
        }
        let artist: String = {
            if let s = stringVal(item["singer"]) ?? stringVal(item["singerName"]) {
                return s
            }
            if let arr = item["singers"] as? [[String: Any]] {
                let joined = arr.compactMap { stringVal($0["name"]) }.joined(separator: " / ")
                if !joined.isEmpty { return joined }
            }
            return "未知歌手"
        }()
        let album: String? = {
            if let direct = stringVal(item["album"]) ?? stringVal(item["albumName"]) {
                return direct
            }
            if let albums = item["albums"] as? [[String: Any]] {
                return stringVal(albums.first?["name"])
            }
            return nil
        }()
        let artworkRaw: String? = {
            if let imgs = item["albumImgs"] as? [[String: Any]], let img = stringVal(imgs.first?["img"]) {
                return img
            }
            if let imgs = item["imgItems"] as? [[String: Any]], let img = stringVal(imgs.first?["img"]) {
                return img
            }
            return stringVal(item["cover"]) ?? stringVal(item["picM"])
        }()
        var payload: [String: JSONValue] = [
            "id": .string(primaryId),
            "songmid": .string(primaryId),
            "platform": .string("mg")
        ]
        if let copyrightId { payload["copyrightId"] = .string(copyrightId) }
        if let contentId = stringVal(item["contentId"]) { payload["contentId"] = .string(contentId) }
        if let lyricUrl = stringVal(item["lyricUrl"]) { payload["lyricUrl"] = .string(lyricUrl) }

        return Track(
            id: primaryId,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: .mg,
            title: title,
            artist: artist,
            album: album,
            artworkURL: cleanArtworkURL(artworkRaw),
            duration: doubleVal(item["length"]),
            rawPayload: payload
        )
    }

    // MARK: - Qishui (QS)

    func fetchQishuiTopLists() async throws -> [TopListGroup] {
        let probe = try await fetchQishuiPublicHotTracks()
        guard !probe.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        let curated: [(id: String, title: String, period: String)] = [
            ("hot", "汽水热歌榜", "每天"),
            ("rising", "汽水飙升榜", "每天"),
            ("new", "汽水新歌榜", "每天")
        ]
        let lists = curated.enumerated().map { idx, item in
            TopListSummary(
                id: item.id,
                sourceId: sourceId,
                title: item.title,
                description: item.period,
                artworkURL: probe.indices.contains(idx) ? probe[idx].artworkURL : probe.first?.artworkURL,
                rawPayload: ["period": .string(item.period)]
            )
        }
        return [TopListGroup(id: "qs-official", title: "汽水官方榜", lists: lists)]
    }

    func fetchQishuiTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        let tracks = try await fetchQishuiPublicHotTracks()
        guard !tracks.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        return PlaylistDetailPage(tracks: tracks, isEnd: true)
    }

    func fetchQishuiNewSongs() async throws -> [Track] {
        let tracks = try await fetchQishuiPublicHotTracks()
        guard !tracks.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        return tracks
    }

    func fetchQishuiNewAlbums() async throws -> [OfficialAlbumSummary] {
        throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
    }

    func fetchQishuiRecommendSheets(page: Int) async throws -> PlaylistSearchPage {
        throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
    }

    func fetchQishuiPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let url = try buildEndpointURL(
            host: Self.qsShareHost,
            path: "/qishui/share/playlist",
            query: [("playlist_id", sheet.id)]
        )
        let resp = try await sendRequest(url: url, refererHost: Self.qsShareHost)
        guard let routerJSON = extractBalancedJSON(after: "_ROUTER_DATA = ", in: resp.body),
              let tracks = parseQishuiTracksFromRouterData(routerJSON),
              !tracks.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: true)
    }

    func searchQishui(query: String, page: Int) async throws -> SearchPage {
        throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
    }

    private func fetchQishuiPublicHotTracks() async throws -> [Track] {
        guard let json = try? await sendJSONRequest(
            host: Self.qsChartHost,
            path: "/aweme/v1/chart/music/list/",
            query: [
                ("chart_id", "6853972723954146568"),
                ("count", "30"),
                ("cursor", "0")
            ]
        ), let musicList = json["music_list"] as? [[String: Any]], !musicList.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        let tracks: [Track] = musicList.compactMap { entry in
            let info = (entry["music_info"] as? [String: Any]) ?? entry
            guard let id = stringVal(info["id_str"]) ?? stringVal(info["id"]),
                  let title = stringVal(info["title"]) else { return nil }
            let artist = stringVal(info["author"]) ?? "未知歌手"
            let coverDict = (info["cover_large"] as? [String: Any]) ?? (info["cover_medium"] as? [String: Any])
            let coverURL = (coverDict?["url_list"] as? [String])?.first
            let playURLDict = info["play_url"] as? [String: Any]
            let playURL = (playURLDict?["url_list"] as? [String])?.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                ?? stringVal(playURLDict?["uri"])
            var payload: [String: JSONValue] = [
                "id": .string(id),
                "songmid": .string(id),
                "platform": .string("qs")
            ]
            if let playURL {
                payload["playUrl"] = .string(playURL)
            }
            return Track(
                id: id,
                sourceId: sourceId,
                sourceKind: .plugin,
                platformCode: .qs,
                title: title,
                artist: artist,
                album: stringVal(info["album"]),
                artworkURL: cleanArtworkURL(coverURL),
                duration: doubleVal(info["duration"]),
                rawPayload: payload
            )
        }
        guard !tracks.isEmpty else {
            throw OfficialCatalogError.platformRequiresPluginFallback(.qs)
        }
        return tracks
    }

    private func extractBalancedJSON(after marker: String, in text: String) -> [String: Any]? {
        guard let markerRange = text.range(of: marker) else { return nil }
        let slice = text[markerRange.upperBound...]
        guard let startIdx = slice.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var endIdx: String.Index?

        var idx = startIdx
        while idx < slice.endIndex {
            let ch = slice[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        endIdx = idx
                        break
                    }
                }
            }
            idx = slice.index(after: idx)
        }
        guard let endIdx else { return nil }
        let jsonStr = String(slice[startIdx...endIdx])
        guard let data = jsonStr.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func parseQishuiTracksFromRouterData(_ router: [String: Any]) -> [Track]? {
        guard let loaderData = router["loaderData"] as? [String: Any] else { return nil }
        for value in loaderData.values {
            guard let pageObj = value as? [String: Any],
                  let trackList = pageObj["trackList"] as? [[String: Any]] else { continue }
            let tracks: [Track] = trackList.compactMap { item in
                guard let id = stringVal(item["id"]),
                      let title = stringVal(item["name"]) else { return nil }
                let artists = (item["artists"] as? [[String: Any]] ?? [])
                    .compactMap { stringVal($0["name"]) }
                    .joined(separator: " / ")
                let albumDict = item["album"] as? [String: Any]
                let cover = (albumDict?["url_cover"] as? [String: Any]).flatMap { dict -> String? in
                    guard let urls = dict["urls"] as? [String], let first = urls.first,
                          let uri = stringVal(dict["uri"]) else { return nil }
                    return "\(first)\(uri)~c5_400x400.jpeg"
                }
                let durationMs = doubleVal(item["duration"])
                return Track(
                    id: id,
                    sourceId: sourceId,
                    sourceKind: .plugin,
                    platformCode: .qs,
                    title: title,
                    artist: artists.isEmpty ? "未知歌手" : artists,
                    album: stringVal(albumDict?["name"]),
                    artworkURL: cleanArtworkURL(cover),
                    duration: durationMs.map { $0 > 1000 ? $0 / 1000.0 : $0 },
                    rawPayload: [
                        "id": .string(id),
                        "songmid": .string(id),
                        "platform": .string("qs")
                    ]
                )
            }
            if !tracks.isEmpty { return tracks }
        }
        return nil
    }
}
