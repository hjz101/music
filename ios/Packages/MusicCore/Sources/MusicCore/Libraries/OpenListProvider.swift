import Foundation

public enum OpenListError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidPath
    case authFailed(String)
    case httpError(Int, String)
    case apiError(Int, String)
    case invalidResponse
    case missingStreamURL

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "OpenList / AList 服务器地址无效"
        case .invalidPath:
            return "OpenList / AList 目录路径无效或越界"
        case .authFailed(let msg):
            return "OpenList / AList 登录认证失败：\(LogRedactor.redact(msg))"
        case .httpError(let code, let detail):
            return "OpenList / AList 请求失败（HTTP \(code)）\(detail.isEmpty ? "" : "：\(LogRedactor.redact(detail))")"
        case .apiError(let code, let msg):
            return "OpenList / AList 接口错误（code \(code)）：\(LogRedactor.redact(msg))"
        case .invalidResponse:
            return "OpenList / AList 返回的数据格式无法解析"
        case .missingStreamURL:
            return "未能获取该文件的直链播放地址"
        }
    }
}

/// Native OpenList / AList v3 REST API cloud-drive provider (supports AliyunDrive, 115, Quark, 123Pan, etc.).
public final class OpenListProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let lock = NSLock()
    private var cachedToken: String?

    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities { [.browse, .search, .resolveMedia] }

    private static let supportedAudioExtensions: Set<String> = LocalLibraryManager.supportedExtensions.union(["m4b"])

    public init(
        config: RemoteSourceConfig,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.config = config
        self.secretStore = secretStore
        self.httpClient = httpClient
    }

    // MARK: - Connection Test

    public func testConnection() async throws {
        // 1. Verify OpenList / AList public settings endpoint
        let settingsURL = try buildURL(apiPath: "/api/public/settings")
        let settingsResp = try await httpClient.send(
            HTTPBridgeRequest(
                url: settingsURL,
                method: "GET",
                headers: ["Accept": "application/json"],
                timeoutSeconds: 15
            )
        )
        guard (200..<300).contains(settingsResp.statusCode) else {
            throw OpenListError.httpError(settingsResp.statusCode, String(settingsResp.body.prefix(160)))
        }
        guard let settingsJSON = parseJSONObject(settingsResp.bodyData),
              let code = intValue(settingsJSON["code"]), code == 200 else {
            throw OpenListError.invalidResponse
        }

        // 2. Verify auth & basePath access via /api/fs/list
        let basePath = try effectiveBasePath()
        _ = try await postAuthedJSON(
            apiPath: "/api/fs/list",
            body: [
                "path": basePath,
                "password": "",
                "page": 1,
                "per_page": 1,
                "refresh": false
            ]
        )
    }

    // MARK: - Browse

    public func browse(path: String?) async throws -> [BrowseItem] {
        let targetPath = try validatedTargetPath(path)
        let perPage = 100
        let maxPages = 10

        var directories: [BrowseItem] = []
        var tracks: [BrowseItem] = []

        var page = 1
        while page <= maxPages {
            let dataObj = try await postAuthedJSON(
                apiPath: "/api/fs/list",
                body: [
                    "path": targetPath,
                    "password": "",
                    "page": page,
                    "per_page": perPage,
                    "refresh": false
                ]
            )
            let content = dataObj["content"] as? [[String: Any]] ?? []
            let total = intValue(dataObj["total"]) ?? content.count

            for entry in content {
                guard let name = stringValue(entry["name"]), !name.isEmpty else { continue }
                let isDir = boolValue(entry["is_dir"]) ?? false
                let fullPath = Self.joinPath(targetPath, name)

                if isDir {
                    directories.append(
                        .directory(
                            id: "\(config.id)::\(fullPath)",
                            name: name,
                            path: fullPath
                        )
                    )
                } else {
                    if let track = makeTrack(from: entry, fullPath: fullPath) {
                        tracks.append(.track(track))
                    }
                }
            }

            if content.isEmpty || (page * perPage) >= total || content.count < perPage {
                break
            }
            page += 1
        }

        directories.sort {
            guard case .directory(_, let a, _) = $0, case .directory(_, let b, _) = $1 else { return false }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        tracks.sort {
            guard case .track(let a) = $0, case .track(let b) = $1 else { return false }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }

        return directories + tracks
    }

    // MARK: - Search

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return SearchPage(tracks: [], isEnd: true) }

        let basePath = try effectiveBasePath()
        let effectivePage = max(1, page)
        let perPage = 30

        do {
            let dataObj = try await postAuthedJSON(
                apiPath: "/api/fs/search",
                body: [
                    "parent": basePath,
                    "keywords": trimmed,
                    "scope": 4, // Audio files in OpenList / AList v3
                    "page": effectivePage,
                    "per_page": perPage,
                    "password": ""
                ]
            )
            let items = dataObj["content"] as? [[String: Any]] ?? []
            let total = intValue(dataObj["total"]) ?? items.count
            var tracks: [Track] = []
            for item in items {
                guard !(boolValue(item["is_dir"]) ?? false),
                      let name = stringValue(item["name"]), !name.isEmpty else { continue }
                let parent = stringValue(item["parent"]) ?? basePath
                let fullPath = Self.joinPath(parent, name)
                if let track = makeTrack(from: item, fullPath: fullPath) {
                    tracks.append(track)
                }
            }
            return SearchPage(
                tracks: tracks,
                isEnd: (effectivePage * perPage) >= total || items.count < perPage
            )
        } catch OpenListError.apiError(_, _), OpenListError.httpError(404, _), OpenListError.httpError(500, _) {
            // Graceful directory fallback when server-side search index is disabled
            guard effectivePage == 1 else {
                return SearchPage(tracks: [], isEnd: true)
            }
            let needle = trimmed.lowercased()
            let listed = try await browse(path: basePath)
            let matched = listed.compactMap { item -> Track? in
                guard case .track(let track) = item else { return nil }
                if track.title.lowercased().contains(needle)
                    || track.artist.lowercased().contains(needle)
                    || track.id.lowercased().contains(needle) {
                    return track
                }
                return nil
            }
            return SearchPage(tracks: matched, isEnd: true)
        }
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    // MARK: - Resolve Media

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let itemPath = track.rawPayload?["openlistPath"]?.stringValue ?? track.id
        let validatedPath = try validatedTargetPath(itemPath)

        let dataObj = try await postAuthedJSON(
            apiPath: "/api/fs/get",
            body: [
                "path": validatedPath,
                "password": ""
            ]
        )

        let rawURLString = stringValue(dataObj["raw_url"])
        let sign = stringValue(dataObj["sign"]) ?? track.rawPayload?["sign"]?.stringValue
        let streamURL: URL
        if let rawURLString, !rawURLString.isEmpty, let direct = URL(string: rawURLString) {
            streamURL = direct
        } else {
            // Fallback to OpenList /d/<path>?sign=<sign> direct download endpoint
            streamURL = try buildDirectDownloadURL(filePath: validatedPath, sign: sign)
        }

        var headers: [String: String] = [:]
        if let rawHeaders = (dataObj["header"] as? [String: Any]) ?? (dataObj["headers"] as? [String: Any]) {
            for (k, v) in rawHeaders {
                if let s = v as? String, !s.isEmpty {
                    headers[k] = s
                } else if let arr = v as? [String], let first = arr.first, !first.isEmpty {
                    headers[k] = first
                }
            }
        }

        let contentLength: Int64? = int64Value(dataObj["size"]) ?? {
            if case .number(let n)? = track.rawPayload?["contentLength"] {
                return Int64(n)
            }
            return nil
        }()

        let ext = (validatedPath as NSString).pathExtension.lowercased()
        let inferredQuality: AudioQuality = ["flac", "alac", "wav", "aiff", "aif"].contains(ext) ? .flac : .q320k

        return ResolvedMediaSource(
            url: streamURL,
            headers: headers,
            quality: inferredQuality,
            contentLength: contentLength,
            isLocalFile: false,
            resolverId: "openlist.\(config.id)"
        )
    }

    /// Convenience alias matching callers expecting `resolveStream(for:preferredQuality:)`.
    public func resolveStream(for track: Track, preferredQuality: AudioQuality) async throws -> ResolvedMediaSource {
        try await resolveMedia(track: track, quality: preferredQuality)
    }

    // MARK: - Auth & HTTP Helpers

    private var hasCredentials: Bool {
        let user = config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = currentPassword()
        return !user.isEmpty || !pass.isEmpty
    }

    private func currentPassword() -> String {
        (try? secretStore.get(forKey: "remote.\(config.id).password")) ?? ""
    }

    private func ensureToken(forceRefresh: Bool = false) async throws -> String? {
        guard hasCredentials else { return nil }
        if !forceRefresh, let existing = lock.withLock({ cachedToken }), !existing.isEmpty {
            return existing
        }

        let loginURL = try buildURL(apiPath: "/api/auth/login")
        let payload: [String: String] = [
            "username": config.username.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": currentPassword()
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let resp = try await httpClient.send(
            HTTPBridgeRequest(
                url: loginURL,
                method: "POST",
                headers: [
                    "Content-Type": "application/json",
                    "Accept": "application/json"
                ],
                body: bodyData,
                timeoutSeconds: 15
            )
        )
        guard (200..<300).contains(resp.statusCode) else {
            throw OpenListError.authFailed("HTTP \(resp.statusCode)")
        }
        guard let json = parseJSONObject(resp.bodyData) else {
            throw OpenListError.invalidResponse
        }
        let code = intValue(json["code"]) ?? 0
        guard code == 200,
              let dataObj = json["data"] as? [String: Any],
              let token = stringValue(dataObj["token"]), !token.isEmpty else {
            let msg = stringValue(json["message"]) ?? "未返回 JWT Token"
            throw OpenListError.authFailed(msg)
        }
        lock.withLock { cachedToken = token }
        return token
    }

    private func postAuthedJSON(apiPath: String, body: [String: Any]) async throws -> [String: Any] {
        let token = try await ensureToken(forceRefresh: false)
        do {
            return try await sendPostJSON(apiPath: apiPath, body: body, token: token)
        } catch OpenListError.httpError(401, _), OpenListError.apiError(401, _) {
            guard hasCredentials else {
                throw OpenListError.authFailed("访问受限，请配置用户名与密码")
            }
            lock.withLock { cachedToken = nil }
            let refreshedToken = try await ensureToken(forceRefresh: true)
            return try await sendPostJSON(apiPath: apiPath, body: body, token: refreshedToken)
        }
    }

    private func sendPostJSON(apiPath: String, body: [String: Any], token: String?) async throws -> [String: Any] {
        let url = try buildURL(apiPath: apiPath)
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json"
        ]
        if let token, !token.isEmpty {
            headers["Authorization"] = token
        }
        let resp = try await httpClient.send(
            HTTPBridgeRequest(
                url: url,
                method: "POST",
                headers: headers,
                body: bodyData,
                timeoutSeconds: 20
            )
        )
        if resp.statusCode == 401 {
            throw OpenListError.httpError(401, "Unauthorized")
        }
        guard (200..<300).contains(resp.statusCode) else {
            throw OpenListError.httpError(resp.statusCode, String(resp.body.prefix(160)))
        }
        guard let json = parseJSONObject(resp.bodyData) else {
            throw OpenListError.invalidResponse
        }
        let code = intValue(json["code"]) ?? 0
        guard code == 200 else {
            let msg = stringValue(json["message"]) ?? "未知错误"
            throw OpenListError.apiError(code, msg)
        }
        guard let dataObj = json["data"] as? [String: Any] else {
            throw OpenListError.invalidResponse
        }
        return dataObj
    }

    // MARK: - Track & Path Helpers

    private func makeTrack(from entry: [String: Any], fullPath: String) -> Track? {
        guard let name = stringValue(entry["name"]), !name.isEmpty else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        guard Self.supportedAudioExtensions.contains(ext) else { return nil }

        let title = (name as NSString).deletingPathExtension
        let parentDir = ((fullPath as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let thumbURL = stringValue(entry["thumb"]).flatMap { URL(string: $0) }
        var payload: [String: JSONValue] = [
            "openlistPath": .string(fullPath),
            "serverKind": .string(RemoteSourceKind.openlist.rawValue)
        ]
        if let size = int64Value(entry["size"]) {
            payload["contentLength"] = .number(Double(size))
        }
        if let sign = stringValue(entry["sign"]), !sign.isEmpty {
            payload["sign"] = .string(sign)
        }

        return Track(
            id: fullPath,
            sourceId: config.id,
            sourceKind: .webdav,
            platformCode: nil,
            title: title.isEmpty ? name : title,
            artist: parentDir.isEmpty || parentDir == "/" ? config.name : parentDir,
            album: parentDir.isEmpty || parentDir == "/" ? nil : parentDir,
            artworkURL: thumbURL,
            duration: nil,
            rawPayload: payload
        )
    }

    private func effectiveBasePath() throws -> String {
        guard WebDAVProvider.isSafePathString(config.basePath) else {
            throw OpenListError.invalidPath
        }
        return Self.normalizePath(config.basePath)
    }

    private func validatedTargetPath(_ rawPath: String?) throws -> String {
        let base = try effectiveBasePath()
        let trimmed = (rawPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            return base
        }
        guard WebDAVProvider.isSafePathString(trimmed) else {
            throw OpenListError.invalidPath
        }
        let normalized = Self.normalizePath(trimmed)
        if base != "/", normalized != base, !normalized.hasPrefix(base + "/") {
            throw OpenListError.invalidPath
        }
        return normalized
    }

    private func buildURL(apiPath: String) throws -> URL {
        guard var comps = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw OpenListError.invalidURL
        }
        let basePrefix = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        let cleanAPI = apiPath.hasPrefix("/") ? apiPath : "/\(apiPath)"
        comps.path = basePrefix + cleanAPI
        comps.query = nil
        comps.fragment = nil
        guard let url = comps.url else { throw OpenListError.invalidURL }
        return url
    }

    private func buildDirectDownloadURL(filePath: String, sign: String?) throws -> URL {
        guard var comps = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw OpenListError.invalidURL
        }
        let basePrefix = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        let normalizedFile = Self.normalizePath(filePath)
        comps.path = basePrefix + "/d" + normalizedFile
        if let sign, !sign.isEmpty {
            comps.queryItems = [URLQueryItem(name: "sign", value: sign)]
        }
        guard let url = comps.url else { throw OpenListError.missingStreamURL }
        return url
    }

    private static func normalizePath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        return parts.isEmpty ? "/" : "/" + parts.joined(separator: "/")
    }

    private static func joinPath(_ parent: String, _ name: String) -> String {
        let cleanParent = normalizePath(parent)
        let cleanName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleanParent == "/" { return "/\(cleanName)" }
        return "\(cleanParent)/\(cleanName)"
    }

    private func parseJSONObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func stringValue(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        return nil
    }

    private func int64Value(_ raw: Any?) -> Int64? {
        if let i = raw as? Int64 { return i }
        if let i = raw as? Int { return Int64(i) }
        if let n = raw as? NSNumber { return n.int64Value }
        return nil
    }

    private func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        return nil
    }
}
