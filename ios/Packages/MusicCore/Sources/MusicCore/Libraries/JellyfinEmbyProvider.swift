import Foundation

public enum JellyfinEmbyError: Error, LocalizedError, Sendable {
    case invalidURL
    case missingCredentials
    case authFailed(String)
    case httpError(Int, String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Jellyfin/Emby 服务器地址无效"
        case .missingCredentials: return "请填写 API Key 或用户名密码"
        case .authFailed(let msg): return "登录验证失败：\(msg)"
        case .httpError(let code, let detail): return "服务器返回 HTTP \(code)\(detail.isEmpty ? "" : "：\(detail)")"
        case .invalidResponse: return "服务器返回的数据格式异常"
        }
    }
}

/// Native Jellyfin & Emby music server provider supporting both API Key and Username/Password auth.
public final class JellyfinEmbyProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities { [.search, .browse, .resolveMedia] }

    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let lock = NSLock()
    private var cachedAccessToken: String?
    private var cachedUserId: String?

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
        let auth = try await ensureAuth()
        let path = auth.userId.map { "/Users/\($0)/Views" } ?? "/System/Info/Public"
        _ = try await requestJSON(path: path, query: [], token: auth.token)
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchPage(tracks: [], isEnd: true) }
        let auth = try await ensureAuth()
        let limit = 30
        let startIndex = max(0, page - 1) * limit
        let path = auth.userId.map { "/Users/\($0)/Items" } ?? "/Items"
        let json = try await requestJSON(
            path: path,
            query: [
                URLQueryItem(name: "SearchTerm", value: trimmed),
                URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "Fields", value: "Album,Artists,AlbumArtist,RunTimeTicks,Path"),
                URLQueryItem(name: "StartIndex", value: "\(startIndex)"),
                URLQueryItem(name: "Limit", value: "\(limit)")
            ],
            token: auth.token
        )
        let items = json["Items"] as? [[String: Any]] ?? []
        let total = (json["TotalRecordCount"] as? Int) ?? items.count
        let tracks = items.compactMap { parseTrack($0, token: auth.token) }
        return SearchPage(tracks: tracks, isEnd: startIndex + tracks.count >= total)
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    public func browse(path: String?) async throws -> [BrowseItem] {
        let auth = try await ensureAuth()
        let trimmed = (path ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            return [
                .directory(id: "albums", name: "全部专辑", path: "albums"),
                .directory(id: "artists", name: "全部歌手", path: "artists"),
                .directory(id: "playlists", name: "服务器歌单", path: "playlists"),
                .directory(id: "songs", name: "全部曲目（最近添加）", path: "songs")
            ]
        }

        let itemsPath = auth.userId.map { "/Users/\($0)/Items" } ?? "/Items"
        if trimmed == "albums" {
            let json = try await requestJSON(
                path: itemsPath,
                query: [
                    URLQueryItem(name: "IncludeItemTypes", value: "MusicAlbum"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "SortBy", value: "DateCreated"),
                    URLQueryItem(name: "SortOrder", value: "Descending"),
                    URLQueryItem(name: "Limit", value: "80")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { item in
                guard let id = str(item["Id"]), let name = str(item["Name"]) else { return nil }
                let artist = str(item["AlbumArtist"]) ?? (item["Artists"] as? [String])?.first
                let display = artist.map { "\(name) · \($0)" } ?? name
                return .directory(id: id, name: display, path: "parent:\(id)")
            }
        }

        if trimmed == "artists" {
            let json = try await requestJSON(
                path: "/Artists/AlbumArtists",
                query: [
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "Limit", value: "100")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { item in
                guard let id = str(item["Id"]), let name = str(item["Name"]) else { return nil }
                return .directory(id: id, name: name, path: "artist:\(id)")
            }
        }

        if trimmed == "playlists" {
            let json = try await requestJSON(
                path: itemsPath,
                query: [
                    URLQueryItem(name: "IncludeItemTypes", value: "Playlist"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "Limit", value: "80")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { item in
                guard let id = str(item["Id"]), let name = str(item["Name"]) else { return nil }
                return .directory(id: id, name: name, path: "parent:\(id)")
            }
        }

        if trimmed == "songs" {
            let json = try await requestJSON(
                path: itemsPath,
                query: [
                    URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "SortBy", value: "DateCreated"),
                    URLQueryItem(name: "SortOrder", value: "Descending"),
                    URLQueryItem(name: "Fields", value: "Album,Artists,AlbumArtist,RunTimeTicks"),
                    URLQueryItem(name: "Limit", value: "100")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { parseTrack($0, token: auth.token) }.map { .track($0) }
        }

        if trimmed.hasPrefix("parent:") {
            let parentId = String(trimmed.dropFirst("parent:".count))
            let json = try await requestJSON(
                path: itemsPath,
                query: [
                    URLQueryItem(name: "ParentId", value: parentId),
                    URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "SortBy", value: "ParentIndexNumber,IndexNumber,SortName"),
                    URLQueryItem(name: "Fields", value: "Album,Artists,AlbumArtist,RunTimeTicks"),
                    URLQueryItem(name: "Limit", value: "200")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { parseTrack($0, token: auth.token) }.map { .track($0) }
        }

        if trimmed.hasPrefix("artist:") {
            let artistId = String(trimmed.dropFirst("artist:".count))
            let json = try await requestJSON(
                path: itemsPath,
                query: [
                    URLQueryItem(name: "ArtistIds", value: artistId),
                    URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "Fields", value: "Album,Artists,AlbumArtist,RunTimeTicks"),
                    URLQueryItem(name: "Limit", value: "200")
                ],
                token: auth.token
            )
            let items = json["Items"] as? [[String: Any]] ?? []
            return items.compactMap { parseTrack($0, token: auth.token) }.map { .track($0) }
        }

        return []
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let auth = try await ensureAuth()
        let url = try buildURL(
            path: "/Audio/\(track.id)/stream",
            query: [
                URLQueryItem(name: "static", value: "true"),
                URLQueryItem(name: "api_key", value: auth.token)
            ]
        )
        return ResolvedMediaSource(
            url: url,
            headers: ["X-Emby-Token": auth.token],
            quality: quality,
            isLocalFile: false,
            resolverId: sourceId
        )
    }

    // MARK: - Auth & Helpers

    private func ensureAuth() async throws -> (token: String, userId: String?) {
        let cached: (String?, String?) = lock.withLock { (cachedAccessToken, cachedUserId) }
        if let token = cached.0, !token.isEmpty {
            return (token, cached.1)
        }
        let secret = (try? secretStore.get(forKey: "remote.\(config.id).password")) ?? ""
        let trimmedUser = config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            throw JellyfinEmbyError.missingCredentials
        }
        // Empty username -> treat secret directly as Jellyfin/Emby API Key
        if trimmedUser.isEmpty {
            lock.withLock {
                cachedAccessToken = secret
                cachedUserId = nil
            }
            return (secret, nil)
        }
        // Otherwise authenticate via Username + Password
        let url = try buildURL(path: "/Users/AuthenticateByName", query: [])
        let payload: [String: String] = ["Username": trimmedUser, "Pw": secret]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let req = HTTPBridgeRequest(
            url: url,
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Accept": "application/json",
                "X-Emby-Authorization": "MediaBrowser Client=\"Xinran\", Device=\"iPhone\", DeviceId=\"\(config.id)\", Version=\"1.0.0\""
            ],
            body: bodyData
        )
        let resp = try await httpClient.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw JellyfinEmbyError.authFailed("HTTP \(resp.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any],
              let token = str(json["AccessToken"]), !token.isEmpty else {
            throw JellyfinEmbyError.authFailed("未返回 AccessToken")
        }
        let userId = (json["User"] as? [String: Any]).flatMap { str($0["Id"]) }
        lock.withLock {
            cachedAccessToken = token
            cachedUserId = userId
        }
        return (token, userId)
    }

    private func requestJSON(path: String, query: [URLQueryItem], token: String) async throws -> [String: Any] {
        var allQuery = query
        allQuery.append(URLQueryItem(name: "api_key", value: token))
        let url = try buildURL(path: path, query: allQuery)
        let req = HTTPBridgeRequest(
            url: url,
            method: "GET",
            headers: [
                "Accept": "application/json",
                "X-Emby-Token": token
            ]
        )
        let resp = try await httpClient.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw JellyfinEmbyError.httpError(resp.statusCode, String(resp.body.prefix(160)))
        }
        guard let json = try? JSONSerialization.jsonObject(with: Data(resp.body.utf8)) as? [String: Any] else {
            throw JellyfinEmbyError.invalidResponse
        }
        return json
    }

    private func buildURL(path: String, query: [URLQueryItem]) throws -> URL {
        guard var comps = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw JellyfinEmbyError.invalidURL
        }
        let basePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        comps.path = basePath + cleanPath
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else { throw JellyfinEmbyError.invalidURL }
        return url
    }

    private func parseTrack(_ item: [String: Any], token: String) -> Track? {
        guard let id = str(item["Id"]), let title = str(item["Name"]), !title.isEmpty else { return nil }
        let artists = (item["Artists"] as? [String])?.filter { !$0.isEmpty } ?? []
        let artist = artists.isEmpty ? (str(item["AlbumArtist"]) ?? "未知歌手") : artists.joined(separator: " / ")
        let album = str(item["Album"])
        let ticks = (item["RunTimeTicks"] as? NSNumber)?.doubleValue
        let duration = ticks.map { $0 / 10_000_000.0 }
        let imageItemId = str(item["AlbumId"]) ?? id
        let artworkURL = try? buildURL(
            path: "/Items/\(imageItemId)/Images/Primary",
            query: [
                URLQueryItem(name: "maxWidth", value: "500"),
                URLQueryItem(name: "api_key", value: token)
            ]
        )
        return Track(
            id: id,
            sourceId: sourceId,
            sourceKind: .jellyfin,
            platformCode: nil,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            duration: duration,
            rawPayload: ["serverKind": .string(config.kind.rawValue)]
        )
    }

    private func str(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
