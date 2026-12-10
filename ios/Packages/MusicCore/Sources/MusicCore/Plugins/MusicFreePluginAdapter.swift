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
            for item in items {
                guard case .object(let raw) = item else { continue }
                let id = raw["id"]?.stringValue ?? raw["songmid"]?.stringValue ?? UUID().uuidString
                let title = raw["title"]?.stringValue ?? raw["name"]?.stringValue ?? "未知曲目"
                let artist = raw["artist"]?.stringValue ?? raw["singer"]?.stringValue ?? "未知歌手"
                let album = raw["album"]?.stringValue
                let artwork = raw["artwork"]?.stringValue.flatMap(URL.init(string:))
                let duration = raw["duration"]?.doubleValue
                let rawPlatform = raw["platform"]?.stringValue ?? metadata.platformName ?? metadata.name
                tracks.append(
                    Track(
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
                )
            }
        }

        return SearchPage(tracks: tracks, isEnd: isEnd)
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
}
