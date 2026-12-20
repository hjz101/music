import Foundation

/// Built-in official public catalog provider for all 6 platforms (KG, TX, WY, KW, MG, QS).
/// Fetches charts, new songs, new albums, curated playlists, lyrics, and search metadata from
/// official public endpoints while delegating audio playback URL resolution to LX / QT / CR3 plugins.
public struct OfficialCatalogProvider: MusicSourceProvider, Sendable {
    public static let sourceIdPrefix = "official::"
    public static let supportedPlatforms: [PlatformCode] = [.kg, .kw, .mg, .qs, .tx, .wy]

    public let platform: PlatformCode
    public let timeoutSeconds: TimeInterval
    let httpClient: any HTTPBridgeClient

    public init(
        platform: PlatformCode,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        timeoutSeconds: TimeInterval = 12
    ) {
        self.platform = platform
        self.httpClient = httpClient
        self.timeoutSeconds = timeoutSeconds
    }

    public var sourceId: String {
        "\(Self.sourceIdPrefix)\(platform.code)"
    }

    public var displayName: String {
        platform.displayName
    }

    public var capabilities: SourceCapabilities {
        switch platform {
        case .qs:
            return [.search, .topList, .recommendSheets, .sheetDetail, .lyric, .resolveMedia]
        case .kg, .tx, .wy, .kw, .mg:
            return [.search, .topList, .recommendSheets, .sheetDetail, .lyric]
        case .custom:
            return []
        }
    }

    public static func isOfficialSourceId(_ id: String) -> Bool {
        id.hasPrefix(sourceIdPrefix)
    }

    public static func platform(forOfficialSourceId id: String) -> PlatformCode? {
        guard id.hasPrefix(sourceIdPrefix) else { return nil }
        let raw = String(id.dropFirst(sourceIdPrefix.count))
        guard !raw.isEmpty else { return nil }
        return PlatformCode.normalize(raw)
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        if let rawPlayURL = track.rawPayload?["playUrl"]?.stringValue,
           let url = URL(string: rawPlayURL),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return ResolvedMediaSource(
                url: url,
                quality: .q128k,
                resolverId: sourceId
            )
        }
        throw PluginError.unsupportedCapability
    }

    // MARK: - MusicSourceProvider

    public func fetchTopLists() async throws -> [TopListGroup] {
        let groups: [TopListGroup]
        switch platform {
        case .kg: groups = try await fetchKugouTopLists()
        case .tx: groups = try await fetchQQTopLists()
        case .wy: groups = try await fetchNeteaseTopLists()
        case .kw: groups = try await fetchKuwoTopLists()
        case .mg: groups = try await fetchMiguTopLists()
        case .qs: groups = try await fetchQishuiTopLists()
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard groups.contains(where: { !$0.lists.isEmpty }) else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return groups
    }

    public func fetchTopListDetail(list: TopListSummary, page: Int = 1) async throws -> PlaylistDetailPage {
        let detail: PlaylistDetailPage
        switch platform {
        case .kg: detail = try await fetchKugouTopListDetail(list: list, page: page)
        case .tx: detail = try await fetchQQTopListDetail(list: list, page: page)
        case .wy: detail = try await fetchNeteasePlaylistDetail(id: list.id, page: page)
        case .kw: detail = try await fetchKuwoTopListDetail(list: list, page: page)
        case .mg: detail = try await fetchMiguTopListDetail(list: list, page: page)
        case .qs: detail = try await fetchQishuiTopListDetail(list: list, page: page)
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !detail.tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return detail
    }

    public func fetchRecommendSheets(tag: String? = nil, page: Int = 1) async throws -> PlaylistSearchPage {
        let result: PlaylistSearchPage
        switch platform {
        case .kg: result = try await fetchKugouRecommendSheets(page: page)
        case .tx: result = try await fetchQQRecommendSheets(page: page)
        case .wy: result = try await fetchNeteaseRecommendSheets(tag: tag, page: page)
        case .kw: result = try await fetchKuwoRecommendSheets(page: page)
        case .mg: result = try await fetchMiguRecommendSheets(page: page)
        case .qs: result = try await fetchQishuiRecommendSheets(page: page)
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !result.playlists.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return result
    }

    public func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int = 1) async throws -> PlaylistDetailPage {
        let detail: PlaylistDetailPage
        switch platform {
        case .kg: detail = try await fetchKugouPlaylistDetail(sheet: sheet, page: page)
        case .tx: detail = try await fetchQQPlaylistDetail(sheet: sheet, page: page)
        case .wy: detail = try await fetchNeteasePlaylistDetail(id: sheet.id, page: page)
        case .kw: detail = try await fetchKuwoPlaylistDetail(sheet: sheet, page: page)
        case .mg: detail = try await fetchMiguPlaylistDetail(sheet: sheet, page: page)
        case .qs: detail = try await fetchQishuiPlaylistDetail(sheet: sheet, page: page)
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !detail.tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return detail
    }

    public func search(query: String, page: Int = 1, type: SearchType = .music) async throws -> SearchPage {
        if type == .sheet {
            throw PluginError.unsupportedCapability
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchPage(tracks: [], isEnd: true)
        }
        let result: SearchPage
        switch platform {
        case .kg: result = try await searchKugou(query: trimmed, page: page)
        case .tx: result = try await searchQQ(query: trimmed, page: page)
        case .wy: result = try await searchNetease(query: trimmed, page: page)
        case .kw: result = try await searchKuwo(query: trimmed, page: page)
        case .mg: result = try await searchMigu(query: trimmed, page: page)
        case .qs: result = try await searchQishui(query: trimmed, page: page)
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !result.tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return result
    }

    public func searchSheets(query: String, page: Int = 1) async throws -> PlaylistSearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PlaylistSearchPage(playlists: [], isEnd: true)
        }
        let result: PlaylistSearchPage
        switch platform {
        case .wy:
            result = try await searchNeteaseSheets(query: trimmed, page: page)
        case .tx:
            result = try await searchQQSheets(query: trimmed, page: page)
        case .kg, .kw, .mg:
            let rec = try await fetchRecommendSheets(tag: trimmed, page: page)
            let matched = rec.playlists.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            result = PlaylistSearchPage(playlists: matched.isEmpty ? rec.playlists : matched, isEnd: rec.isEnd)
        case .qs, .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !result.playlists.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return result
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        switch platform {
        case .kg: return try? await fetchKugouLyric(track: track)
        case .tx: return try? await fetchQQLyric(track: track)
        case .wy: return try? await fetchNeteaseLyric(track: track)
        case .kw: return try? await fetchKuwoLyric(track: track)
        case .mg: return try? await fetchMiguLyric(track: track)
        case .qs, .custom: return nil
        }
    }

    public func fetchNewSongs() async throws -> [Track] {
        let tracks: [Track]
        switch platform {
        case .kg: tracks = try await fetchKugouNewSongs()
        case .tx: tracks = try await fetchQQNewSongs()
        case .wy: tracks = try await fetchNeteaseNewSongs()
        case .kw: tracks = try await fetchKuwoNewSongs()
        case .mg: tracks = try await fetchMiguNewSongs()
        case .qs: tracks = try await fetchQishuiNewSongs()
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return tracks
    }

    public func fetchNewAlbums() async throws -> [OfficialAlbumSummary] {
        let albums: [OfficialAlbumSummary]
        switch platform {
        case .kg: albums = try await fetchKugouNewAlbums()
        case .tx: albums = try await fetchQQNewAlbums()
        case .wy: albums = try await fetchNeteaseNewAlbums()
        case .kw: albums = try await fetchKuwoNewAlbums()
        case .mg: albums = try await fetchMiguNewAlbums()
        case .qs: albums = try await fetchQishuiNewAlbums()
        case .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !albums.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return albums
    }

    public func fetchAlbumTracks(album: OfficialAlbumSummary) async throws -> [Track] {
        let tracks: [Track]
        switch platform {
        case .kg: tracks = try await fetchKugouAlbumTracks(albumId: album.id)
        case .tx: tracks = try await fetchQQAlbumTracks(albumMid: album.id)
        case .wy: tracks = try await fetchNeteaseAlbumTracks(albumId: album.id)
        case .kw: tracks = try await fetchKuwoAlbumTracks(albumId: album.id)
        case .mg: tracks = try await fetchMiguAlbumTracks(albumId: album.id)
        case .qs, .custom:
            throw OfficialCatalogError.platformRequiresPluginFallback(platform)
        }
        guard !tracks.isEmpty else {
            throw OfficialCatalogError.emptyResult(platform: platform)
        }
        return tracks
    }
}

// MARK: - Shared HTTP & Parsing Helpers

extension OfficialCatalogProvider {
    static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    func buildEndpointURL(
        scheme: String = "https",
        host: String,
        path: String,
        query: [(String, String)] = []
    ) throws -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        guard let url = components.url else {
            throw OfficialCatalogError.invalidURL
        }
        return url
    }

    func sendRequest(
        url: URL,
        method: String = "GET",
        refererHost: String? = nil,
        extraHeaders: [String: String] = [:],
        body: Data? = nil
    ) async throws -> HTTPBridgeResponse {
        var headers: [String: String] = [
            "User-Agent": Self.defaultUserAgent,
            "Accept": "application/json, text/plain, */*"
        ]
        if let refererHost {
            let refScheme = url.scheme ?? "https"
            headers["Referer"] = "\(refScheme)://\(refererHost)/"
        }
        if let savedCookie = PlatformCookieVault.shared.cookieHeader(for: platform), !savedCookie.isEmpty {
            headers["Cookie"] = savedCookie
        }
        for (k, v) in extraHeaders {
            headers[k] = v
        }
        let req = HTTPBridgeRequest(
            url: url,
            method: method,
            headers: headers,
            body: body,
            timeoutSeconds: timeoutSeconds,
            maxResponseBytes: 8 * 1024 * 1024
        )
        let resp = try await httpClient.send(req)
        guard (200...299).contains(resp.statusCode) else {
            throw OfficialCatalogError.httpError(statusCode: resp.statusCode, platform: platform)
        }
        return resp
    }

    func sendJSONRequest(
        scheme: String = "https",
        host: String,
        path: String,
        query: [(String, String)] = [],
        method: String = "GET",
        refererHost: String? = nil,
        extraHeaders: [String: String] = [:],
        body: Data? = nil
    ) async throws -> [String: Any] {
        let url = try buildEndpointURL(scheme: scheme, host: host, path: path, query: query)
        let resp = try await sendRequest(
            url: url,
            method: method,
            refererHost: refererHost,
            extraHeaders: extraHeaders,
            body: body
        )
        if let dict = parseRelaxedJSONObject(data: resp.bodyData, fallbackText: resp.body) {
            return dict
        }
        throw OfficialCatalogError.invalidResponse(platform: platform)
    }

    func parseRelaxedJSONObject(data: Data, fallbackText: String? = nil) -> [String: Any]? {
        if let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return dict
        }
        let decodedText: String = {
            if let utf8 = String(data: data, encoding: .utf8), !utf8.isEmpty {
                return utf8
            }
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
            if let gbk = String(data: data, encoding: String.Encoding(rawValue: gbEnc)), !gbk.isEmpty {
                return gbk
            }
            return fallbackText ?? ""
        }()
        let trimmed = decodedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let candidate = unwrapJSONP(trimmed) ?? trimmed
        if let candData = candidate.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: candData)) as? [String: Any] {
            return dict
        }
        let normalized = Self.normalizeSingleQuotedJSON(candidate)
        if let normData = normalized.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: normData)) as? [String: Any] {
            return dict
        }
        return nil
    }

    /// Converts legacy single-quoted JS objects (such as Kuwo `r.s` / `q.k` responses) into valid RFC 8259 JSON
    /// without corrupting apostrophes inside song titles (e.g. `Don't Stop`).
    static func normalizeSingleQuotedJSON(_ input: String) -> String {
        let chars = Array(input)
        var out = String()
        out.reserveCapacity(chars.count + 32)
        var i = 0
        var inSingle = false
        var inDouble = false

        while i < chars.count {
            let ch = chars[i]
            if inDouble {
                out.append(ch)
                if ch == "\\" && i + 1 < chars.count {
                    i += 1
                    out.append(chars[i])
                } else if ch == "\"" {
                    inDouble = false
                }
                i += 1
                continue
            }
            if inSingle {
                if ch == "\\" && i + 1 < chars.count {
                    let next = chars[i + 1]
                    if next == "'" {
                        out.append("'")
                    } else {
                        out.append(ch)
                        out.append(next)
                    }
                    i += 2
                    continue
                }
                if ch == "\"" {
                    out.append("\\\"")
                    i += 1
                    continue
                }
                if ch == "'" {
                    // Check if this is a closing delimiter (followed by whitespace + one of `, } ] :`) or an inner apostrophe.
                    var look = i + 1
                    while look < chars.count && (chars[look] == " " || chars[look] == "\t" || chars[look] == "\r" || chars[look] == "\n") {
                        look += 1
                    }
                    if look >= chars.count || chars[look] == "," || chars[look] == "}" || chars[look] == "]" || chars[look] == ":" {
                        inSingle = false
                        out.append("\"")
                    } else {
                        out.append("'")
                    }
                    i += 1
                    continue
                }
                if ch == "\n" {
                    out.append("\\n")
                } else if ch == "\r" {
                    out.append("\\r")
                } else if ch == "\t" {
                    out.append("\\t")
                } else {
                    out.append(ch)
                }
                i += 1
                continue
            }

            if ch == "\"" {
                inDouble = true
                out.append(ch)
            } else if ch == "'" {
                inSingle = true
                out.append("\"")
            } else {
                out.append(ch)
            }
            i += 1
        }
        return out
    }

    func unwrapJSONP(_ text: String) -> String? {
        guard let firstBrace = text.firstIndex(of: "{"),
              let lastBrace = text.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }
        return String(text[firstBrace...lastBrace])
    }

    func cleanArtworkURL(_ raw: String?, kugouSize: String = "400") -> URL? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        value = value.replacingOccurrences(of: "{size}", with: kugouSize)
        if value.hasPrefix("//") {
            value = "https:" + value
        } else if value.hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        }
        return URL(string: value)
    }

    func stringVal(_ value: Any?) -> String? {
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let n = value as? NSNumber {
            return n.stringValue
        }
        return nil
    }

    func intVal(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    func doubleVal(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
