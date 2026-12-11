import Foundation

public final class MusicFreePluginAdapter: MusicSourceProvider, @unchecked Sendable {
    public let sourceId: String
    public let metadata: PluginMetadata
    public let capabilities: SourceCapabilities
    private let runtime: JSPluginContext

    public var displayName: String { metadata.name }

    public init(
        pluginId: String,
        code: String,
        httpClient: any HTTPBridgeClient,
        userVariablesProvider: @escaping @Sendable () -> [String: String],
        timeoutSeconds: TimeInterval = 15
    ) async throws {
        self.sourceId = pluginId
        let ctx = try JSPluginContext(
            label: "mf.\(pluginId)",
            httpClient: httpClient,
            userVariablesProvider: userVariablesProvider,
            timeoutSeconds: timeoutSeconds
        )
        try ctx.loadBootstrap(named: "bootstrap-musicfree")
        let metaJson = try ctx.callFunctionSync("__loadMusicFreePlugin", arguments: [code])

        guard let data = metaJson.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let platform = dict["platform"] as? String else {
            throw PluginError.invalidScript("MusicFree 元数据解析失败")
        }

        let version = dict["version"] as? String ?? "0.0.0"
        let author = dict["author"] as? String
        let description = dict["description"] as? String

        var userVars: [PluginUserVariableSpec] = []
        if let rawVars = dict["userVariables"] as? [[String: Any]] {
            for item in rawVars {
                if let key = item["key"] as? String {
                    userVars.append(
                        PluginUserVariableSpec(
                            key: key,
                            name: item["name"] as? String,
                            hint: item["hint"] as? String
                        )
                    )
                }
            }
        }

        var caps: SourceCapabilities = []
        if let capNames = dict["capabilities"] as? [String] {
            if capNames.contains("search") { caps.insert(.search) }
            if capNames.contains("getMediaSource") { caps.insert(.resolveMedia) }
            if capNames.contains("getLyric") { caps.insert(.lyric) }
            if capNames.contains("importMusicSheet") { caps.insert(.importSheet) }
            if capNames.contains("getMusicSheetInfo") { caps.insert(.sheetDetail) }
            if capNames.contains("getTopLists") && capNames.contains("getTopListDetail") {
                caps.insert(.topList)
            }
            if capNames.contains("getRecommendSheetsByTag") { caps.insert(.recommendSheets) }
        }

        let platformCode = PlatformCode.normalize(platform)
        self.capabilities = caps
        self.metadata = PluginMetadata(
            id: pluginId,
            name: platform,
            version: version,
            author: author,
            description: description,
            protocolKind: .musicFree,
            platformName: platform,
            userVariables: userVars,
            supportedQualitiesByPlatform: [platformCode: [.q128k, .q320k, .flac, .flac24bit]]
        )
        self.runtime = ctx
    }

    public func recentLogs() -> [PluginLogEntry] {
        runtime.recentLogs()
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        guard capabilities.contains(.search) else {
            throw PluginError.unsupportedCapability
        }
        let args: [Any] = [query, page, type.rawValue]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["search", argsJson])

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("search 未返回对象")
        }

        let isEnd: Bool
        if case .bool(let flag) = dict["isEnd"] {
            isEnd = flag
        } else {
            isEnd = true
        }

        var tracks: [Track] = []
        if case .array(let items) = dict["data"] {
            tracks = items.compactMap { parseTrack(from: $0) }
        }

        return SearchPage(tracks: tracks, isEnd: isEnd)
    }

    public func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        guard capabilities.contains(.search) else {
            throw PluginError.unsupportedCapability
        }
        let args: [Any] = [query, page, SearchType.sheet.rawValue]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["search", argsJson])

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("sheet search 未返回对象")
        }
        let isEnd: Bool
        if case .bool(let flag) = dict["isEnd"] {
            isEnd = flag
        } else {
            isEnd = true
        }
        var playlists: [RemotePlaylist] = []
        if case .array(let items) = dict["data"] {
            playlists = items.compactMap { parseRemotePlaylist(from: $0) }
        }
        return PlaylistSearchPage(playlists: playlists, isEnd: isEnd)
    }

    public func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        guard capabilities.contains(.sheetDetail) else {
            throw PluginError.unsupportedCapability
        }
        var sheetObj: [String: Any] = [
            "id": sheet.id,
            "title": sheet.title,
            "platform": metadata.platformName ?? metadata.name
        ]
        if let artist = sheet.artist { sheetObj["artist"] = artist }
        if let artwork = sheet.artworkURL?.absoluteString { sheetObj["artwork"] = artwork }
        if let raw = sheet.rawPayload {
            for (k, v) in raw {
                sheetObj[k] = v.toFoundationObject()
            }
        }
        let args: [Any] = [sheetObj, page]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getMusicSheetInfo", argsJson])

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("getMusicSheetInfo 未返回对象")
        }
        let isEnd: Bool
        if case .bool(let flag) = dict["isEnd"] {
            isEnd = flag
        } else {
            isEnd = true
        }
        let updatedSheet = dict["sheetItem"].flatMap { parseRemotePlaylist(from: $0) }
        let listValue = dict["musicList"] ?? dict["tracks"] ?? dict["data"]
        var tracks: [Track] = []
        if case .array(let items) = listValue {
            tracks = items.compactMap { parseTrack(from: $0) }
        }
        return PlaylistDetailPage(playlist: updatedSheet, tracks: tracks, isEnd: isEnd)
    }

    public func importPlaylist(urlOrText: String) async throws -> ImportedPlaylist? {
        guard capabilities.contains(.importSheet) else {
            throw PluginError.unsupportedCapability
        }
        let args: [Any] = [urlOrText]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["importMusicSheet", argsJson])

        switch result {
        case .null:
            return nil
        case .array(let items):
            let tracks = items.compactMap { parseTrack(from: $0) }
            guard !tracks.isEmpty else { return nil }
            return ImportedPlaylist(title: "\(displayName)导入歌单", tracks: tracks)
        case .object(let dict):
            let title = dict["title"]?.stringValue ?? dict["name"]?.stringValue ?? "\(displayName)导入歌单"
            let listValue = dict["musicList"] ?? dict["tracks"] ?? dict["data"]
            guard case .array(let items) = listValue else { return nil }
            let tracks = items.compactMap { parseTrack(from: $0) }
            guard !tracks.isEmpty else { return nil }
            return ImportedPlaylist(title: title, tracks: tracks)
        default:
            throw PluginError.invalidResponse("importMusicSheet 返回格式不受支持")
        }
    }

    private func nonEmpty(_ value: JSONValue?) -> String? {
        guard let str = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else {
            return nil
        }
        return str
    }

    private func validatedHTTPURL(from raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    private func parseTrack(from value: JSONValue) -> Track? {
        guard case .object(let raw) = value else { return nil }
        let id = nonEmpty(raw["id"]) ?? nonEmpty(raw["songmid"]) ?? nonEmpty(raw["hash"]) ?? UUID().uuidString
        let title = nonEmpty(raw["title"]) ?? nonEmpty(raw["name"]) ?? "未知曲目"
        let artist = nonEmpty(raw["artist"]) ?? nonEmpty(raw["singer"]) ?? "未知歌手"
        let album = nonEmpty(raw["album"])
        let artwork = validatedHTTPURL(from: nonEmpty(raw["artwork"]))
        let duration = raw["duration"]?.doubleValue
        let rawPlatform = nonEmpty(raw["platform"]) ?? metadata.platformName ?? metadata.name
        return Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: PlatformCode.normalize(rawPlatform),
            title: title,
            artist: artist,
            album: album,
            artworkURL: artwork,
            duration: duration,
            rawPayload: raw
        )
    }

    private func parseRemotePlaylist(from value: JSONValue) -> RemotePlaylist? {
        guard case .object(let raw) = value else { return nil }
        guard let id = nonEmpty(raw["id"]) else { return nil }
        let title = nonEmpty(raw["title"]) ?? nonEmpty(raw["name"]) ?? "未知歌单"
        let artist = nonEmpty(raw["artist"]) ?? nonEmpty(raw["author"])
        let artwork = validatedHTTPURL(from: nonEmpty(raw["artwork"]) ?? nonEmpty(raw["coverImg"]))
        let playCount = raw["playCount"]?.doubleValue.map(Int.init)
        let worksNum = raw["worksNum"]?.doubleValue.map(Int.init)
        let desc = nonEmpty(raw["description"])
        let rawPlatform = nonEmpty(raw["platform"]) ?? metadata.platformName ?? metadata.name
        return RemotePlaylist(
            id: id,
            sourceId: sourceId,
            platformCode: PlatformCode.normalize(rawPlatform),
            title: title,
            artist: artist,
            artworkURL: artwork,
            playCount: playCount,
            worksNum: worksNum,
            description: desc,
            rawPayload: raw
        )
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        guard capabilities.contains(.resolveMedia) else {
            throw PluginError.unsupportedCapability
        }
        var musicObj: [String: Any] = [
            "id": track.id,
            "title": track.title,
            "artist": track.artist,
            "platform": metadata.platformName ?? metadata.name
        ]
        if let album = track.album { musicObj["album"] = album }
        if let raw = track.rawPayload {
            for (k, v) in raw {
                musicObj[k] = v.toFoundationObject()
            }
        }

        let args: [Any] = [musicObj, quality.musicFreeKey]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getMediaSource", argsJson])

        guard case .object(let dict) = result,
              let urlStr = dict["url"]?.stringValue,
              let url = URL(string: urlStr) else {
            throw PluginError.invalidResponse("getMediaSource 未返回有效 url")
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            if scheme.isEmpty {
                throw PluginError.invalidResponse("getMediaSource 返回的 url 缺少 http/https 协议")
            }
            throw PluginError.disallowedURLScheme(scheme)
        }

        var headers: [String: String] = [:]
        if case .object(let rawHeaders) = dict["headers"] {
            for (k, v) in rawHeaders {
                if let str = v.stringValue {
                    headers[k] = str
                }
            }
        }
        if let ua = dict["userAgent"]?.stringValue, headers["User-Agent"] == nil {
            headers["User-Agent"] = ua
        }
        let resolvedQuality = dict["quality"]?.stringValue.map(AudioQuality.fromMusicFree) ?? quality
        let contentLength = dict["size"]?.doubleValue.map(Int64.init)

        return ResolvedMediaSource(
            url: url,
            headers: headers,
            quality: resolvedQuality,
            contentLength: contentLength,
            isLocalFile: false,
            resolverId: sourceId
        )
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        guard capabilities.contains(.lyric) else {
            return nil
        }
        var musicObj: [String: Any] = [
            "id": track.id,
            "title": track.title,
            "artist": track.artist,
            "platform": metadata.platformName ?? metadata.name
        ]
        if let raw = track.rawPayload {
            for (k, v) in raw {
                musicObj[k] = v.toFoundationObject()
            }
        }

        let args: [Any] = [musicObj]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getLyric", argsJson])

        guard case .object(let dict) = result else { return nil }
        let rawLyric = dict["lyric"]?.stringValue ?? dict["rawLrc"]?.stringValue ?? dict["lrc"]?.stringValue
        guard let rawLyric, !rawLyric.isEmpty else { return nil }
        let translation = dict["tlyric"]?.stringValue ?? dict["translation"]?.stringValue
        return LyricPayload(rawLyric: rawLyric, translation: translation)
    }

    public func fetchTopLists() async throws -> [TopListGroup] {
        guard capabilities.contains(.topList) else {
            throw PluginError.unsupportedCapability
        }
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getTopLists", "[]"])
        guard case .array(let items) = result else {
            return []
        }

        var groups: [TopListGroup] = []
        var flatLists: [TopListSummary] = []

        for item in items {
            guard case .object(let dict) = item else { continue }
            if case .array(let subItems) = dict["data"] {
                let groupTitle = dict["title"]?.stringValue ?? dict["name"]?.stringValue ?? "排行榜"
                let lists = subItems.compactMap { parseTopListSummary(from: $0) }
                if !lists.isEmpty {
                    groups.append(TopListGroup(id: "\(sourceId)::\(groupTitle)::\(groups.count)", title: groupTitle, lists: lists))
                }
            } else if let summary = parseTopListSummary(from: item) {
                flatLists.append(summary)
            }
        }
        if !flatLists.isEmpty {
            groups.insert(TopListGroup(id: "\(sourceId)::all", title: "精选榜单", lists: flatLists), at: 0)
        }
        return groups
    }

    public func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        guard capabilities.contains(.topList) else {
            throw PluginError.unsupportedCapability
        }
        var listObj: [String: Any] = [
            "id": list.id,
            "title": list.title,
            "platform": metadata.platformName ?? metadata.name
        ]
        if let desc = list.description { listObj["description"] = desc }
        if let raw = list.rawPayload {
            for (k, v) in raw {
                listObj[k] = v.toFoundationObject()
            }
        }
        let args: [Any] = [listObj, page]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getTopListDetail", argsJson])

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("getTopListDetail 未返回对象")
        }
        let isEnd: Bool
        if case .bool(let flag) = dict["isEnd"] {
            isEnd = flag
        } else {
            isEnd = true
        }
        var tracks: [Track] = []
        if case .array(let listItems) = dict["musicList"] ?? dict["tracks"] ?? dict["data"] {
            tracks = listItems.compactMap { parseTrack(from: $0) }
        }
        return PlaylistDetailPage(playlist: nil, tracks: tracks, isEnd: isEnd)
    }

    public func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        guard capabilities.contains(.recommendSheets) else {
            throw PluginError.unsupportedCapability
        }
        let tagObj: [String: Any] = [
            "id": tag ?? "",
            "title": tag ?? "推荐"
        ]
        let args: [Any] = [tagObj, page]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction("__mfInvoke", argumentsPrefix: ["getRecommendSheetsByTag", argsJson])

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("getRecommendSheetsByTag 未返回对象")
        }
        let isEnd: Bool
        if case .bool(let flag) = dict["isEnd"] {
            isEnd = flag
        } else {
            isEnd = true
        }
        var playlists: [RemotePlaylist] = []
        if case .array(let items) = dict["data"] {
            playlists = items.compactMap { parseRemotePlaylist(from: $0) }
        }
        return PlaylistSearchPage(playlists: playlists, isEnd: isEnd)
    }

    private func parseTopListSummary(from value: JSONValue) -> TopListSummary? {
        guard case .object(let dict) = value else { return nil }
        let rawId = dict["id"]?.stringValue ?? dict["id"]?.doubleValue.map { String(Int($0)) } ?? ""
        let title = (dict["title"]?.stringValue ?? dict["name"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawId.isEmpty, !title.isEmpty else { return nil }
        let desc = dict["description"]?.stringValue
        let artStr = dict["coverImg"]?.stringValue ?? dict["artwork"]?.stringValue ?? dict["pic"]?.stringValue
        let artURL = validatedHTTPURL(from: artStr)
        return TopListSummary(
            id: rawId,
            sourceId: sourceId,
            title: title,
            description: desc,
            artworkURL: artURL,
            rawPayload: dict
        )
    }
}
