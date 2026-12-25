import Foundation

public enum PlexError: Error, LocalizedError, Sendable {
    case invalidURL
    case missingToken
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Plex 服务器地址无效"
        case .missingToken: return "请填写 X-Plex-Token"
        case .httpError(let code, let detail): return "Plex 返回 HTTP \(code)\(detail.isEmpty ? "" : "：\(detail)")"
        case .invalidResponse: return "Plex 返回数据解析失败"
        }
    }
}

/// Native Plex Media Server music library provider via X-Plex-Token JSON API.
public final class PlexProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities { [.search, .browse, .resolveMedia] }

    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient

    public init(
        config: RemoteSourceConfig,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.config = config
        self.secretStore = secretStore
        self.httpClient = httpClient
    }

    public func testConnection() async throws {
        let token = try requireToken()
        _ = try await requestJSON(path: "/library/sections", query: [], token: token)
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, page == 1 else { return SearchPage(tracks: [], isEnd: true) }
        let token = try requireToken()
        let json = try await requestJSON(
            path: "/hubs/search",
            query: [
                URLQueryItem(name: "query", value: trimmed),
                URLQueryItem(name: "limit", value: "30")
            ],
            token: token
        )
        let container = json["MediaContainer"] as? [String: Any] ?? [:]
        let hubs = container["Hub"] as? [[String: Any]] ?? []
        var tracks: [Track] = []
        for hub in hubs where (hub["type"] as? String) == "track" {
            let meta = hub["Metadata"] as? [[String: Any]] ?? []
            tracks.append(contentsOf: meta.compactMap { parseTrack($0, token: token) })
        }
        return SearchPage(tracks: tracks, isEnd: true)
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    public func browse(path: String?) async throws -> [BrowseItem] {
        let token = try requireToken()
        let trimmed = (path ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            let json = try await requestJSON(path: "/library/sections", query: [], token: token)
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let dirs = container["Directory"] as? [[String: Any]] ?? []
            let musicDirs = dirs.filter { ($0["type"] as? String) == "artist" }
            var items: [BrowseItem] = musicDirs.compactMap { dir in
                guard let key = str(dir["key"]), let title = str(dir["title"]) else { return nil }
                return .directory(id: "sec-\(key)", name: "音乐库 · \(title)", path: "section:\(key)")
            }
            items.append(.directory(id: "playlists", name: "Plex 播放列表", path: "playlists"))
            return items
        }

        if trimmed == "playlists" {
            let json = try await requestJSON(
                path: "/playlists",
                query: [URLQueryItem(name: "playlistType", value: "audio")],
                token: token
            )
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let list = container["Metadata"] as? [[String: Any]] ?? []
            return list.compactMap { item in
                guard let key = str(item["ratingKey"]), let title = str(item["title"]) else { return nil }
                return .directory(id: "pl-\(key)", name: title, path: "playlist:\(key)")
            }
        }

        if trimmed.hasPrefix("section:") {
            let key = String(trimmed.dropFirst("section:".count))
            let json = try await requestJSON(
                path: "/library/sections/\(key)/all",
                query: [
                    URLQueryItem(name: "type", value: "9"), // Albums
                    URLQueryItem(name: "X-Plex-Container-Start", value: "0"),
                    URLQueryItem(name: "X-Plex-Container-Size", value: "100")
                ],
                token: token
            )
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let albums = container["Metadata"] as? [[String: Any]] ?? []
            return albums.compactMap { item in
                guard let ratingKey = str(item["ratingKey"]), let title = str(item["title"]) else { return nil }
                let artist = str(item["parentTitle"])
                let display = artist.map { "\(title) · \($0)" } ?? title
                return .directory(id: "alb-\(ratingKey)", name: display, path: "album:\(ratingKey)")
            }
        }

        if trimmed.hasPrefix("album:") {
            let key = String(trimmed.dropFirst("album:".count))
            let json = try await requestJSON(path: "/library/metadata/\(key)/children", query: [], token: token)
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let tracks = (container["Metadata"] as? [[String: Any]] ?? []).compactMap { parseTrack($0, token: token) }
            return tracks.map { .track($0) }
        }

        if trimmed.hasPrefix("playlist:") {
            let key = String(trimmed.dropFirst("playlist:".count))
            let json = try await requestJSON(path: "/playlists/\(key)/items", query: [], token: token)
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let tracks = (container["Metadata"] as? [[String: Any]] ?? []).compactMap { parseTrack($0, token: token) }
            return tracks.map { .track($0) }
        }

        return []
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        try await resolveMedia(
            track: track,
            quality: quality,
            transcodeSetting: RemoteTranscodePolicyStore.activeSharedTranscodeSetting()
        )
    }

    public func resolveMedia(
        track: Track,
        quality: AudioQuality,
        transcodeSetting: RemoteTranscodeSetting?
    ) async throws -> ResolvedMediaSource {
        let token = try requireToken()
        if let transcodeSetting, transcodeSetting.codec != .original {
            let transcodeURL = try RemoteTranscodeURLBuilder.buildPlexTranscodeURL(
                baseURL: config.baseURL,
                ratingKey: track.id,
                partKey: track.rawPayload?["partKey"]?.stringValue,
                token: token,
                clientIdentifier: "Xinran-\(config.id)",
                codec: transcodeSetting.codec,
                bitrateKbps: transcodeSetting.bitrateKbps
            )
            return ResolvedMediaSource(
                url: transcodeURL,
                headers: ["X-Plex-Token": token],
                quality: transcodeSetting.mappedAudioQuality,
                isLocalFile: false,
                resolverId: sourceId
            )
        }

        let partKey: String
        if let direct = track.rawPayload?["partKey"]?.stringValue, !direct.isEmpty {
            partKey = direct
        } else {
            let json = try await requestJSON(path: "/library/metadata/\(track.id)", query: [], token: token)
            let container = json["MediaContainer"] as? [String: Any] ?? [:]
            let first = (container["Metadata"] as? [[String: Any]])?.first
            guard let resolvedKey = extractPartKey(from: first ?? [:]) else {
                throw PlexError.invalidResponse
            }
            partKey = resolvedKey
        }
        let url = try buildURL(path: partKey, query: [URLQueryItem(name: "X-Plex-Token", value: token)])
        return ResolvedMediaSource(
            url: url,
            headers: ["X-Plex-Token": token],
            quality: quality,
            isLocalFile: false,
            resolverId: sourceId
        )
    }

    /// Replays a queued offline playback/favorite event back to Plex Media Server.
    public func syncOfflineEvent(_ event: RemoteOfflineSyncEvent) async throws {
        let token = try requireToken()
        let key = event.trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw PlexError.invalidResponse }

        switch event.action {
        case .scrobblePlay:
            try await sendStatusRequest(
                path: "/:/scrobble",
                query: [
                    URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                    URLQueryItem(name: "key", value: key)
                ],
                token: token
            )
        case .favorite:
            try await sendStatusRequest(
                path: "/:/rate",
                query: [
                    URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                    URLQueryItem(name: "key", value: key),
                    URLQueryItem(name: "rating", value: "10")
                ],
                token: token
            )
        case .unfavorite:
            try await sendStatusRequest(
                path: "/:/rate",
                query: [
                    URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                    URLQueryItem(name: "key", value: key),
                    URLQueryItem(name: "rating", value: "-1")
                ],
                token: token
            )
        case .progress(let seconds):
            let ms = Int(max(0, seconds) * 1000)
            try await sendStatusRequest(
                path: "/:/timeline",
                query: [
                    URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                    URLQueryItem(name: "ratingKey", value: key),
                    URLQueryItem(name: "key", value: "/library/metadata/\(key)"),
                    URLQueryItem(name: "state", value: "paused"),
                    URLQueryItem(name: "time", value: "\(ms)")
                ],
                token: token
            )
        }
    }

    private func sendStatusRequest(path: String, query: [URLQueryItem], token: String) async throws {
        var allQuery = query
        allQuery.append(URLQueryItem(name: "X-Plex-Token", value: token))
        let url = try buildURL(path: path, query: allQuery)
        let req = HTTPBridgeRequest(
            url: url,
            method: "GET",
            headers: [
                "Accept": "application/json",
                "X-Plex-Token": token
            ]
        )
        let resp = try await httpClient.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw PlexError.httpError(resp.statusCode, String(resp.body.prefix(160)))
        }
    }

    // MARK: - Helpers

    private func requireToken() throws -> String {
        let token = ((try? secretStore.get(forKey: "remote.\(config.id).password")) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw PlexError.missingToken }
        return token
    }

    private func requestJSON(path: String, query: [URLQueryItem], token: String) async throws -> [String: Any] {
        var allQuery = query
        allQuery.append(URLQueryItem(name: "X-Plex-Token", value: token))
        let url = try buildURL(path: path, query: allQuery)
        let req = HTTPBridgeRequest(
            url: url,
            method: "GET",
            headers: [
                "Accept": "application/json",
                "X-Plex-Token": token
            ]
        )
        let resp = try await httpClient.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw PlexError.httpError(resp.statusCode, String(resp.body.prefix(160)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any] else {
            throw PlexError.invalidResponse
        }
        return json
    }

    private func buildURL(path: String, query: [URLQueryItem]) throws -> URL {
        guard var comps = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw PlexError.invalidURL
        }
        let basePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        comps.path = basePath + cleanPath
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else { throw PlexError.invalidURL }
        return url
    }

    private func parseTrack(_ item: [String: Any], token: String) -> Track? {
        guard let ratingKey = str(item["ratingKey"]),
              let title = str(item["title"]) else {
            return nil
        }
        let artist = str(item["originalTitle"]) ?? str(item["grandparentTitle"]) ?? "未知歌手"
        let album = str(item["parentTitle"])
        let durMs = (item["duration"] as? NSNumber)?.doubleValue
        let duration = durMs.map { $0 / 1000.0 }
        let thumbPath = str(item["thumb"]) ?? str(item["parentThumb"])
        let artworkURL = thumbPath.flatMap { try? buildURL(path: $0, query: [URLQueryItem(name: "X-Plex-Token", value: token)]) }
        var payload: [String: JSONValue] = [:]
        if let pk = extractPartKey(from: item) {
            payload["partKey"] = .string(pk)
        }
        return Track(
            id: ratingKey,
            sourceId: sourceId,
            sourceKind: .plex,
            platformCode: nil,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            duration: duration,
            rawPayload: payload.isEmpty ? nil : payload
        )
    }

    private func extractPartKey(from item: [String: Any]) -> String? {
        guard let media = (item["Media"] as? [[String: Any]])?.first,
              let part = (media["Part"] as? [[String: Any]])?.first else {
            return nil
        }
        return str(part["key"])
    }

    private func str(_ raw: Any?) -> String? {
        if let s = raw as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let n = raw as? NSNumber {
            return n.stringValue
        }
        return nil
    }
}
