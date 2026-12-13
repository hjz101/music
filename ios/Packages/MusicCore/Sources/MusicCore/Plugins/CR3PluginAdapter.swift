import Foundation

public struct CR3ProviderDescriptor: Equatable, Sendable {
    public let id: String
    public let name: String
    public let platformCode: PlatformCode
    public let qualities: [AudioQuality]
    public let capabilities: SourceCapabilities

    public init(
        id: String,
        name: String,
        platformCode: PlatformCode,
        qualities: [AudioQuality],
        capabilities: SourceCapabilities
    ) {
        self.id = id
        self.name = name
        self.platformCode = platformCode
        self.qualities = qualities
        self.capabilities = capabilities
    }
}

public final class CR3PluginAdapter: MediaURLResolver, @unchecked Sendable {
    public let pluginId: String
    public let cr3PluginId: String
    public let metadata: PluginMetadata
    public let providerDescriptors: [CR3ProviderDescriptor]
    public let catalogProviders: [CR3ProviderHandle]

    private let runtime: JSPluginContext
    private let providerByPlatform: [PlatformCode: String]

    public var resolverId: String { pluginId }
    public var displayName: String { metadata.name }
    public var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] {
        metadata.supportedQualitiesByPlatform
    }

    public init(
        pluginId: String,
        code: String,
        httpClient: any HTTPBridgeClient,
        userVariablesProvider: @escaping @Sendable () -> [String: String] = { [:] },
        timeoutSeconds: TimeInterval = 15
    ) async throws {
        self.pluginId = pluginId
        let ctx = try JSPluginContext(
            label: "cr3.\(pluginId)",
            httpClient: httpClient,
            userVariablesProvider: userVariablesProvider,
            timeoutSeconds: timeoutSeconds
        )
        try ctx.loadBootstrap(named: "bootstrap-cr3")

        let loadResult = try await ctx.callAsyncFunction("__loadCR3Plugin", argumentsPrefix: [code])
        guard case .object(let dict) = loadResult else {
            throw PluginError.invalidScript("CR3 插件初始化未返回有效元数据")
        }

        let cr3Id = dict["id"]?.stringValue ?? pluginId
        let name = dict["name"]?.stringValue ?? cr3Id
        let version = dict["version"]?.stringValue ?? "1.0.0"
        let author = dict["author"]?.stringValue
        let description = dict["description"]?.stringValue

        var descriptors: [CR3ProviderDescriptor] = []
        var supportedByPlatform: [PlatformCode: [AudioQuality]] = [:]
        var platformToProviderId: [PlatformCode: String] = [:]

        if case .array(let rawProviders) = dict["providers"] {
            for item in rawProviders {
                guard case .object(let pDict) = item,
                      let pid = pDict["id"]?.stringValue, !pid.isEmpty else { continue }
                let rawName = pDict["name"]?.stringValue ?? pid
                let normalizedPlatform = PlatformCode.normalize(pid)
                let friendlyName = (rawName.lowercased() == pid.lowercased()) ? normalizedPlatform.displayName : rawName

                var caps: SourceCapabilities = []
                if case .array(let capItems) = pDict["capabilities"] {
                    let capSet = Set(capItems.compactMap(\.stringValue))
                    if capSet.contains("search") { caps.insert(.search) }
                    if capSet.contains("resolveMedia") { caps.insert(.resolveMedia) }
                    if capSet.contains("lyric") { caps.insert(.lyric) }
                    if capSet.contains("sheetDetail") { caps.insert(.sheetDetail) }
                    if capSet.contains("topList") { caps.insert(.topList) }
                    if capSet.contains("recommendSheets") { caps.insert(.recommendSheets) }
                }

                var qualities: [AudioQuality] = []
                if case .array(let qItems) = pDict["qualities"] {
                    let parsed = qItems.compactMap { $0.stringValue }.compactMap { AudioQuality(rawValue: $0.lowercased()) }
                    qualities = Array(Set(parsed)).sorted()
                }
                if qualities.isEmpty {
                    qualities = [.q128k, .q320k, .flac]
                }

                let descriptor = CR3ProviderDescriptor(
                    id: pid,
                    name: friendlyName,
                    platformCode: normalizedPlatform,
                    qualities: qualities,
                    capabilities: caps
                )
                descriptors.append(descriptor)

                if caps.contains(.resolveMedia), platformToProviderId[normalizedPlatform] == nil {
                    supportedByPlatform[normalizedPlatform] = qualities
                    platformToProviderId[normalizedPlatform] = pid
                }
            }
        }

        guard !descriptors.isEmpty else {
            throw PluginError.invalidScript("CR3 插件未注册任何音乐 Provider")
        }

        self.cr3PluginId = cr3Id
        self.providerDescriptors = descriptors
        self.providerByPlatform = platformToProviderId
        self.runtime = ctx
        self.metadata = PluginMetadata(
            id: pluginId,
            name: name,
            version: version,
            author: author,
            description: description,
            protocolKind: .cr3,
            platformName: descriptors.map(\.name).joined(separator: " / "),
            userVariables: [],
            supportedQualitiesByPlatform: supportedByPlatform
        )

        var handles: [CR3ProviderHandle] = []
        for desc in descriptors {
            let isCatalogCapable = desc.capabilities.contains(.search)
                || desc.capabilities.contains(.topList)
                || desc.capabilities.contains(.recommendSheets)
            guard isCatalogCapable else { continue }
            handles.append(
                CR3ProviderHandle(
                    pluginId: pluginId,
                    cr3PluginId: cr3Id,
                    descriptor: desc,
                    runtime: ctx
                )
            )
        }
        self.catalogProviders = handles
    }

    public func recentLogs() -> [PluginLogEntry] {
        runtime.recentLogs()
    }

    public func catalogProvider(forSourceId sourceId: String) -> CR3ProviderHandle? {
        if let exact = catalogProviders.first(where: { $0.sourceId == sourceId }) {
            return exact
        }
        if sourceId == pluginId {
            return catalogProviders.first
        }
        return nil
    }

    public func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        guard let providerId = providerByPlatform[platform] else {
            throw PluginError.unsupportedCapability
        }
        return try await resolveURL(providerId: providerId, track: track, quality: quality)
    }

    /// Capture the enabled routes for this playback request without mutating the shared JS runtime.
    func resolver(for orderedProviders: [CR3ProviderDescriptor]) -> any MediaURLResolver {
        let routes = Dictionary(orderedProviders.map { ($0.platformCode, $0) }, uniquingKeysWith: { first, _ in first })
        return ActiveResolver(adapter: self, routes: routes)
    }

    private struct ActiveResolver: MediaURLResolver {
        let adapter: CR3PluginAdapter
        let routes: [PlatformCode: CR3ProviderDescriptor]
        var resolverId: String { adapter.pluginId }
        var displayName: String { adapter.displayName }
        var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] { routes.mapValues(\.qualities) }

        func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
            guard let route = routes[platform] else { throw PluginError.unsupportedCapability }
            return try await adapter.resolveURL(providerId: route.id, track: track, quality: quality)
        }
    }

    private func resolveURL(providerId: String, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let ref = Self.buildTrackRef(
            track: track,
            defaultPluginId: cr3PluginId,
            defaultProviderId: providerId
        )
        return try await Self.invokeResolve(
            runtime: runtime,
            providerId: providerId,
            resolverId: pluginId,
            ref: ref,
            quality: quality
        )
    }

    // MARK: - Shared CR3 Invocation Helpers

    static func buildTrackRef(
        track: Track,
        defaultPluginId: String,
        defaultProviderId: String
    ) -> [String: Any] {
        if let rawRef = track.rawPayload?["cr3Ref"],
           case .object(let refObj) = rawRef {
            var dict: [String: Any] = [:]
            for (k, v) in refObj {
                dict[k] = v.toFoundationObject()
            }
            if dict["pluginId"] == nil { dict["pluginId"] = defaultPluginId }
            if dict["providerId"] == nil { dict["providerId"] = defaultProviderId }
            if dict["kind"] == nil { dict["kind"] = "track" }
            if dict["id"] == nil { dict["id"] = track.resolverSongId }
            return dict
        }
        var ref: [String: Any] = [
            "pluginId": defaultPluginId,
            "providerId": defaultProviderId,
            "kind": "track",
            "id": track.resolverSongId
        ]
        if let raw = track.rawPayload {
            var dataDict: [String: Any] = [:]
            for (k, v) in raw where k != "cr3Ref" {
                dataDict[k] = v.toFoundationObject()
            }
            if !dataDict.isEmpty {
                ref["data"] = dataDict
            }
        }
        return ref
    }

    static func invokeResolve(
        runtime: JSPluginContext,
        providerId: String,
        resolverId: String,
        ref: [String: Any],
        quality: AudioQuality
    ) async throws -> ResolvedMediaSource {
        let args: [Any] = [ref, quality.rawValue]
        let argsData = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: argsData, encoding: .utf8) ?? "[]"
        let result = try await runtime.callAsyncFunction(
            "__cr3Invoke",
            argumentsPrefix: [providerId, "tracks", "resolve", argsJson]
        )

        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("CR3 tracks.resolve 未返回对象")
        }

        if case .bool(false) = dict["ok"] {
            let errMsg: String = {
                if case .object(let errObj) = dict["error"] {
                    return errObj["message"]?.stringValue ?? errObj["code"]?.stringValue ?? "CR3 解析失败"
                }
                return dict["message"]?.stringValue ?? "CR3 解析失败"
            }()
            throw PluginError.executionFailed(errMsg)
        }

        guard let urlStr = dict["url"]?.stringValue,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw PluginError.invalidResponse("CR3 tracks.resolve 未返回有效 HTTP(S) 链接")
        }

        var headers: [String: String] = [:]
        if case .object(let rawHeaders) = dict["requestHeaders"] ?? dict["headers"] {
            for (k, v) in rawHeaders {
                if let str = v.stringValue {
                    headers[k] = str
                }
            }
        }

        let actualQuality: AudioQuality = {
            if let qStr = dict["quality"]?.stringValue?.lowercased(),
               let parsed = AudioQuality(rawValue: qStr) {
                return parsed
            }
            return quality
        }()

        return ResolvedMediaSource(
            url: url,
            headers: headers,
            quality: actualQuality,
            contentLength: nil,
            isLocalFile: false,
            resolverId: resolverId
        )
    }
}

public final class CR3ProviderHandle: MusicSourceProvider, @unchecked Sendable {
    public let sourceId: String
    public let displayName: String
    public let capabilities: SourceCapabilities
    public var providerId: String { descriptor.id }
    public var descriptorInfo: CR3ProviderDescriptor { descriptor }

    private let pluginId: String
    private let cr3PluginId: String
    private let descriptor: CR3ProviderDescriptor
    private let runtime: JSPluginContext
    private let cursorStore = CR3CursorStore()

    init(
        pluginId: String,
        cr3PluginId: String,
        descriptor: CR3ProviderDescriptor,
        runtime: JSPluginContext
    ) {
        self.pluginId = pluginId
        self.cr3PluginId = cr3PluginId
        self.descriptor = descriptor
        self.runtime = runtime
        self.sourceId = "\(pluginId)::\(descriptor.id)"
        self.displayName = descriptor.name
        self.capabilities = descriptor.capabilities
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        guard capabilities.contains(.search) else {
            throw PluginError.unsupportedCapability
        }
        let cursorKey = "track::\(query)"
        let cursor = page <= 1 ? nil : cursorStore.get(key: cursorKey, page: page)
        if page > 1 && cursor == nil {
            return SearchPage(tracks: [], isEnd: true)
        }

        var requestObj: [String: Any] = [
            "query": query,
            "kinds": ["track"],
            "filters": [:] as [String: Any],
            "limit": 30
        ]
        if let cursor {
            requestObj["cursor"] = cursor
        }
        let result = try await invoke(group: "tracks", method: "search", args: [requestObj])
        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("CR3 tracks.search 未返回对象")
        }
        let nextCursor = nonEmpty(dict["nextCursor"])
        if let nextCursor {
            cursorStore.set(key: cursorKey, page: page + 1, cursor: nextCursor)
        }
        var tracks: [Track] = []
        if case .array(let items) = dict["items"] ?? dict["data"] {
            tracks = items.compactMap { parseTrack(from: $0) }
        }
        return SearchPage(tracks: tracks, isEnd: nextCursor == nil || tracks.isEmpty)
    }

    public func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        let cursorKey = "sheet::\(query)"
        let cursor = page <= 1 ? nil : cursorStore.get(key: cursorKey, page: page)
        if page > 1 && cursor == nil {
            return PlaylistSearchPage(playlists: [], isEnd: true)
        }
        var requestObj: [String: Any] = [
            "query": query,
            "kinds": ["playlist"],
            "filters": [:] as [String: Any],
            "limit": 20
        ]
        if let cursor {
            requestObj["cursor"] = cursor
        }
        let result = try await invoke(group: "playlists", method: "search", args: [requestObj])
        guard case .object(let dict) = result else {
            return PlaylistSearchPage(playlists: [], isEnd: true)
        }
        let nextCursor = nonEmpty(dict["nextCursor"])
        if let nextCursor {
            cursorStore.set(key: cursorKey, page: page + 1, cursor: nextCursor)
        }
        var playlists: [RemotePlaylist] = []
        if case .array(let items) = dict["items"] ?? dict["data"] {
            playlists = items.compactMap { parseRemotePlaylist(from: $0) }
        }
        return PlaylistSearchPage(playlists: playlists, isEnd: nextCursor == nil || playlists.isEmpty)
    }

    public func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        guard capabilities.contains(.sheetDetail) else {
            throw PluginError.unsupportedCapability
        }
        let cursorKey = "playlistDetail::\(sheet.id)"
        let cursor = page <= 1 ? nil : cursorStore.get(key: cursorKey, page: page)
        if page > 1 && cursor == nil {
            return PlaylistDetailPage(playlist: nil, tracks: [], isEnd: true)
        }

        let ref = buildEntityRef(kind: "playlist", id: sheet.id, rawPayload: sheet.rawPayload)
        var args: [Any] = [ref]
        if let cursor { args.append(cursor) }

        let result = try await invoke(group: "playlists", method: "get", args: args)
        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("CR3 playlists.get 未返回对象")
        }
        let nextCursor = nonEmpty(dict["nextCursor"])
        if let nextCursor {
            cursorStore.set(key: cursorKey, page: page + 1, cursor: nextCursor)
        }
        var tracks: [Track] = []
        if case .array(let items) = dict["items"] ?? dict["tracks"] ?? dict["data"] {
            tracks = items.compactMap { parseTrack(from: $0) }
        }
        return PlaylistDetailPage(playlist: nil, tracks: tracks, isEnd: nextCursor == nil || tracks.isEmpty)
    }

    public func fetchTopLists() async throws -> [TopListGroup] {
        guard capabilities.contains(.topList) else {
            throw PluginError.unsupportedCapability
        }
        let result = try await invoke(group: "charts", method: "list", args: [])
        let items: [JSONValue]
        switch result {
        case .object(let dict):
            guard case .array(let parsed) = dict["items"] ?? dict["data"] else {
                return []
            }
            items = parsed
        case .array(let parsed):
            items = parsed
        default:
            return []
        }

        var grouped: [String: [TopListSummary]] = [:]
        var groupOrder: [String] = []
        for item in items {
            guard let summary = parseTopListSummary(from: item) else { continue }
            let groupTitle: String = {
                if case .object(let obj) = item,
                   case .object(let meta) = obj["metadata"],
                   let g = nonEmpty(meta["group"]) ?? nonEmpty(meta["category"]) {
                    return g
                }
                return "\(displayName)排行榜"
            }()
            if grouped[groupTitle] == nil {
                groupOrder.append(groupTitle)
                grouped[groupTitle] = []
            }
            grouped[groupTitle]?.append(summary)
        }

        return groupOrder.compactMap { title in
            guard let lists = grouped[title], !lists.isEmpty else { return nil }
            return TopListGroup(id: "\(sourceId)::\(title)", title: title, lists: lists)
        }
    }

    public func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        guard capabilities.contains(.topList) else {
            throw PluginError.unsupportedCapability
        }
        let cursorKey = "chart::\(list.id)"
        let cursor = page <= 1 ? nil : cursorStore.get(key: cursorKey, page: page)
        if page > 1 && cursor == nil {
            return PlaylistDetailPage(playlist: nil, tracks: [], isEnd: true)
        }

        let ref = buildEntityRef(kind: "chart", id: list.id, rawPayload: list.rawPayload)
        var args: [Any] = [ref]
        if let cursor { args.append(cursor) }

        let result = try await invoke(group: "charts", method: "getTracks", args: args)
        guard case .object(let dict) = result else {
            throw PluginError.invalidResponse("CR3 charts.getTracks 未返回对象")
        }
        let nextCursor = nonEmpty(dict["nextCursor"])
        if let nextCursor {
            cursorStore.set(key: cursorKey, page: page + 1, cursor: nextCursor)
        }
        var tracks: [Track] = []
        if case .array(let items) = dict["items"] ?? dict["tracks"] ?? dict["data"] {
            tracks = items.compactMap { parseTrack(from: $0) }
        }
        return PlaylistDetailPage(playlist: nil, tracks: tracks, isEnd: nextCursor == nil || tracks.isEmpty)
    }

    public func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        guard capabilities.contains(.recommendSheets) else {
            throw PluginError.unsupportedCapability
        }
        let cursorKey = "recommend::\(tag ?? "")"
        let cursor = page <= 1 ? nil : cursorStore.get(key: cursorKey, page: page)
        if page > 1 && cursor == nil {
            return PlaylistSearchPage(playlists: [], isEnd: true)
        }

        let categoryRef: [String: Any] = [
            "pluginId": cr3PluginId,
            "providerId": descriptor.id,
            "kind": "category",
            "id": tag ?? "hot"
        ]
        var args: [Any] = [categoryRef]
        if let cursor { args.append(cursor) }

        let result = try await invoke(group: "playlists", method: "list", args: args)
        guard case .object(let dict) = result else {
            return PlaylistSearchPage(playlists: [], isEnd: true)
        }
        let nextCursor = nonEmpty(dict["nextCursor"])
        if let nextCursor {
            cursorStore.set(key: cursorKey, page: page + 1, cursor: nextCursor)
        }
        var playlists: [RemotePlaylist] = []
        if case .array(let items) = dict["items"] ?? dict["data"] {
            playlists = items.compactMap { parseRemotePlaylist(from: $0) }
        }
        return PlaylistSearchPage(playlists: playlists, isEnd: nextCursor == nil || playlists.isEmpty)
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        guard capabilities.contains(.resolveMedia) else {
            throw PluginError.unsupportedCapability
        }
        let ref = CR3PluginAdapter.buildTrackRef(
            track: track,
            defaultPluginId: cr3PluginId,
            defaultProviderId: descriptor.id
        )
        return try await CR3PluginAdapter.invokeResolve(
            runtime: runtime,
            providerId: descriptor.id,
            resolverId: sourceId,
            ref: ref,
            quality: quality
        )
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        guard capabilities.contains(.lyric) else { return nil }
        let ref = CR3PluginAdapter.buildTrackRef(
            track: track,
            defaultPluginId: cr3PluginId,
            defaultProviderId: descriptor.id
        )
        let result = try await invoke(group: "tracks", method: "lyrics", args: [ref])
        guard case .object(let dict) = result else { return nil }

        if case .array(let lines) = dict["lines"], !lines.isEmpty {
            var lrcLines: [String] = []
            var transLines: [String] = []
            for entry in lines {
                guard case .object(let lineObj) = entry,
                      let startMs = lineObj["startTimeMs"]?.doubleValue,
                      let text = nonEmpty(lineObj["text"]) else { continue }
                let tag = formatLRCTimestamp(ms: startMs)
                lrcLines.append("\(tag)\(text)")
                if let trans = nonEmpty(lineObj["translation"]) ?? nonEmpty(lineObj["ttext"]) {
                    transLines.append("\(tag)\(trans)")
                }
            }
            if !lrcLines.isEmpty {
                return LyricPayload(
                    rawLyric: lrcLines.joined(separator: "\n"),
                    translation: transLines.isEmpty ? nil : transLines.joined(separator: "\n")
                )
            }
        }

        if let raw = nonEmpty(dict["rawLrc"]) ?? nonEmpty(dict["lyric"]) ?? nonEmpty(dict["plainText"]) {
            let trans = nonEmpty(dict["tlyric"]) ?? nonEmpty(dict["translation"])
            return LyricPayload(rawLyric: raw, translation: trans)
        }
        return nil
    }

    // MARK: - Helpers

    private func invoke(group: String, method: String, args: [Any]) async throws -> JSONValue {
        let data = try JSONSerialization.data(withJSONObject: args)
        let argsJson = String(data: data, encoding: .utf8) ?? "[]"
        return try await runtime.callAsyncFunction(
            "__cr3Invoke",
            argumentsPrefix: [descriptor.id, group, method, argsJson]
        )
    }

    private func buildEntityRef(kind: String, id: String, rawPayload: [String: JSONValue]?) -> [String: Any] {
        if let rawRef = rawPayload?["cr3Ref"],
           case .object(let refObj) = rawRef {
            var dict: [String: Any] = [:]
            for (k, v) in refObj {
                dict[k] = v.toFoundationObject()
            }
            return dict
        }
        return [
            "pluginId": cr3PluginId,
            "providerId": descriptor.id,
            "kind": kind,
            "id": id
        ]
    }

    private func parseTrack(from value: JSONValue) -> Track? {
        guard case .object(let obj) = value else { return nil }
        let refObj: [String: JSONValue]
        if case .object(let r) = obj["ref"] {
            refObj = r
        } else {
            refObj = [:]
        }
        let id = nonEmpty(refObj["id"]) ?? nonEmpty(obj["id"]) ?? UUID().uuidString
        let title = nonEmpty(obj["title"]) ?? nonEmpty(obj["name"]) ?? "未知曲目"

        let metaObj: [String: JSONValue]
        if case .object(let m) = obj["metadata"] {
            metaObj = m
        } else {
            metaObj = [:]
        }

        let artist: String = {
            if case .array(let artists) = metaObj["artists"] {
                let names = artists.compactMap { item -> String? in
                    if let s = nonEmpty(item) { return s }
                    if case .object(let aObj) = item { return nonEmpty(aObj["name"]) ?? nonEmpty(aObj["title"]) }
                    return nil
                }
                if !names.isEmpty { return names.joined(separator: " / ") }
            }
            return nonEmpty(obj["subtitle"]) ?? nonEmpty(obj["artist"]) ?? "未知歌手"
        }()

        let album: String? = {
            if case .object(let albObj) = metaObj["album"] {
                return nonEmpty(albObj["title"]) ?? nonEmpty(albObj["name"])
            }
            return nonEmpty(metaObj["album"]) ?? nonEmpty(obj["album"])
        }()

        let artwork = validatedURL(nonEmpty(metaObj["artworkUrl"]) ?? nonEmpty(obj["artworkUrl"]) ?? nonEmpty(obj["artwork"]))
        let durationMs = obj["durationMs"]?.doubleValue ?? metaObj["durationMs"]?.doubleValue
        let duration = durationMs.map { $0 > 1000 ? $0 / 1000.0 : $0 }

        let itemProviderId = nonEmpty(refObj["providerId"]) ?? descriptor.id
        let itemPlatform = PlatformCode.normalize(itemProviderId)

        let refDataObj: [String: JSONValue] = {
            if case .object(let d) = refObj["data"] { return d }
            return [:]
        }()

        func pickField(_ keys: [String]) -> String? {
            for key in keys {
                if let v = nonEmpty(refDataObj[key]) ?? nonEmpty(metaObj[key]) ?? nonEmpty(obj[key]) {
                    return v
                }
            }
            return nil
        }

        let resolvedSongmid = pickField(["songmid", "mid", "songMid", "mediaMid"]) ?? id
        let resolvedHash = pickField(["hash", "fileHash"]) ?? (itemPlatform == .kg ? id : nil)
        let resolvedCopyrightId = pickField(["copyrightId", "contentId"])

        var payload: [String: JSONValue] = [
            "id": .string(id),
            "songmid": .string(resolvedSongmid),
            "platform": .string(itemPlatform.code)
        ]
        for (k, v) in refDataObj where payload[k] == nil {
            payload[k] = v
        }
        if !refObj.isEmpty {
            payload["cr3Ref"] = .object(refObj)
        }
        if let hash = resolvedHash {
            payload["hash"] = .string(hash)
        }
        if let copyrightId = resolvedCopyrightId {
            payload["copyrightId"] = .string(copyrightId)
        }

        return Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .plugin,
            platformCode: itemPlatform,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artwork,
            duration: duration,
            rawPayload: payload
        )
    }

    private func parseRemotePlaylist(from value: JSONValue) -> RemotePlaylist? {
        guard case .object(let obj) = value else { return nil }
        let refObj: [String: JSONValue]
        if case .object(let r) = obj["ref"] {
            refObj = r
        } else {
            refObj = [:]
        }
        guard let id = nonEmpty(refObj["id"]) ?? nonEmpty(obj["id"]) else { return nil }
        let title = nonEmpty(obj["title"]) ?? nonEmpty(obj["name"]) ?? "未知歌单"

        let metaObj: [String: JSONValue] = {
            if case .object(let m) = obj["metadata"] { return m }
            return [:]
        }()
        let plMeta: [String: JSONValue] = {
            if case .object(let p) = obj["playlist"] { return p }
            if case .object(let p) = metaObj["playlist"] { return p }
            return metaObj
        }()

        let artist = nonEmpty(plMeta["author"]) ?? nonEmpty(obj["subtitle"])
        let artwork = validatedURL(nonEmpty(plMeta["artworkUrl"]) ?? nonEmpty(metaObj["artworkUrl"]) ?? nonEmpty(obj["artworkUrl"]))
        let worksNum = plMeta["trackCount"]?.doubleValue.map(Int.init)
        let desc = nonEmpty(plMeta["description"]) ?? nonEmpty(obj["description"])

        var raw: [String: JSONValue] = [:]
        if !refObj.isEmpty { raw["cr3Ref"] = .object(refObj) }

        return RemotePlaylist(
            id: id,
            sourceId: sourceId,
            platformCode: descriptor.platformCode,
            title: title,
            artist: artist,
            artworkURL: artwork,
            playCount: nil,
            worksNum: worksNum,
            description: desc,
            rawPayload: raw.isEmpty ? nil : raw
        )
    }

    private func parseTopListSummary(from value: JSONValue) -> TopListSummary? {
        guard case .object(let obj) = value else { return nil }
        let refObj: [String: JSONValue]
        if case .object(let r) = obj["ref"] {
            refObj = r
        } else {
            refObj = [:]
        }
        guard let id = nonEmpty(refObj["id"]) ?? nonEmpty(obj["id"]),
              let title = nonEmpty(obj["title"]) ?? nonEmpty(obj["name"]) else { return nil }

        let metaObj: [String: JSONValue] = {
            if case .object(let m) = obj["metadata"] { return m }
            return [:]
        }()
        let chartMeta: [String: JSONValue] = {
            if case .object(let c) = obj["chart"] { return c }
            if case .object(let c) = metaObj["chart"] { return c }
            return metaObj
        }()

        let desc = nonEmpty(chartMeta["period"]) ?? nonEmpty(chartMeta["updateFrequency"]) ?? nonEmpty(obj["subtitle"]) ?? nonEmpty(obj["description"])
        let artwork = validatedURL(nonEmpty(chartMeta["artworkUrl"]) ?? nonEmpty(metaObj["artworkUrl"]) ?? nonEmpty(obj["artworkUrl"]))

        var raw: [String: JSONValue] = [:]
        if !refObj.isEmpty { raw["cr3Ref"] = .object(refObj) }

        return TopListSummary(
            id: id,
            sourceId: sourceId,
            title: title,
            description: desc,
            artworkURL: artwork,
            rawPayload: raw.isEmpty ? nil : raw
        )
    }

    private func nonEmpty(_ value: JSONValue?) -> String? {
        guard let str = value?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty else {
            return nil
        }
        return str
    }

    private func validatedURL(_ raw: String?) -> URL? {
        guard var raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("//") { raw = "https:" + raw }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    private func formatLRCTimestamp(ms: Double) -> String {
        let totalSec = max(0, ms / 1000.0)
        let mins = Int(totalSec) / 60
        let secs = totalSec - Double(mins * 60)
        return String(format: "[%02d:%05.2f]", mins, secs)
    }
}

private final class CR3CursorStore: @unchecked Sendable {
    private let lock = NSLock()
    private var cursors: [String: String] = [:]

    func set(key: String, page: Int, cursor: String) {
        lock.withLock {
            cursors["\(key)#\(page)"] = cursor
        }
    }

    func get(key: String, page: Int) -> String? {
        lock.withLock {
            cursors["\(key)#\(page)"]
        }
    }
}
