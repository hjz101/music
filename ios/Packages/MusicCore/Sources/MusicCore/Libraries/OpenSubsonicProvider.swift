import CryptoKit
import Foundation

public enum OpenSubsonicError: Error, LocalizedError, Sendable {
    case invalidURL
    case httpError(statusCode: Int, detail: String)
    case apiError(code: Int, message: String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "OpenSubsonic 服务器地址无效（仅支持 http/https）"
        case .httpError(let statusCode, let detail):
            return "OpenSubsonic 请求失败（HTTP \(statusCode)）：\(LogRedactor.redact(detail))"
        case .apiError(let code, let message):
            return "OpenSubsonic API 错误（\(code)）：\(LogRedactor.redact(message))"
        case .invalidResponse(let detail):
            return "OpenSubsonic 响应无效：\(LogRedactor.redact(detail))"
        }
    }
}

public final class OpenSubsonicProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let saltGenerator: @Sendable () -> String

    private static let apiVersion = "1.16.1"
    private static let clientName = "MusicPlayeriOS"
    private static let pageSize = 30

    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities {
        [.search, .resolveMedia, .lyric, .browse, .sheetDetail]
    }

    public init(
        config: RemoteSourceConfig,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        saltGenerator: @escaping @Sendable () -> String = OpenSubsonicProvider.defaultSalt
    ) {
        self.config = config
        self.secretStore = secretStore
        self.httpClient = httpClient
        self.saltGenerator = saltGenerator
    }

    public static func defaultSalt() -> String {
        let value = UInt64.random(in: 0..<0x1_0000_0000_0000)
        return String(format: "%012llx", value)
    }

    public func testConnection() async throws {
        _ = try await requestJSON(endpoint: "ping.view")
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let offset = max(0, (page - 1) * Self.pageSize)
        let response = try await requestJSON(
            endpoint: "search3.view",
            query: [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "songCount", value: "\(Self.pageSize)"),
                URLQueryItem(name: "songOffset", value: "\(offset)"),
                URLQueryItem(name: "artistCount", value: "0"),
                URLQueryItem(name: "albumCount", value: "0")
            ]
        )
        let searchResult = response["searchResult3"] as? [String: Any]
        let rawSongs = searchResult?["song"] as? [[String: Any]] ?? []
        let tracks = rawSongs.compactMap { parseTrack(from: $0) }
        return SearchPage(tracks: tracks, isEnd: rawSongs.count < Self.pageSize)
    }

    public func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        let response = try await requestJSON(endpoint: "getPlaylists.view")
        let playlistsDict = response["playlists"] as? [String: Any]
        let rawPlaylists = playlistsDict?["playlist"] as? [[String: Any]] ?? []
        let all = rawPlaylists.compactMap { parsePlaylist(from: $0) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered: [RemotePlaylist]
        if trimmed.isEmpty {
            filtered = all
        } else {
            filtered = all.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed)
                    || ($0.artist?.localizedCaseInsensitiveContains(trimmed) ?? false)
            }
        }
        return PlaylistSearchPage(playlists: filtered, isEnd: true)
    }

    public func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        let response = try await requestJSON(
            endpoint: "getPlaylist.view",
            query: [URLQueryItem(name: "id", value: sheet.id)]
        )
        let playlistDict = response["playlist"] as? [String: Any]
        let rawEntries = playlistDict?["entry"] as? [[String: Any]] ?? []
        let tracks = rawEntries.compactMap { parseTrack(from: $0) }
        return PlaylistDetailPage(playlist: sheet, tracks: tracks, isEnd: true)
    }

    public func browse(path: String?) async throws -> [BrowseItem] {
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed == "/" {
            var items: [BrowseItem] = []

            let playlistsPage = try await searchSheets(query: "", page: 1)
            items.append(contentsOf: playlistsPage.playlists.map { .playlist($0) })

            let albumsResponse = try await requestJSON(
                endpoint: "getAlbumList2.view",
                query: [
                    URLQueryItem(name: "type", value: "newest"),
                    URLQueryItem(name: "size", value: "\(Self.pageSize)")
                ]
            )
            if let listDict = albumsResponse["albumList2"] as? [String: Any],
               let rawAlbums = listDict["album"] as? [[String: Any]] {
                for album in rawAlbums {
                    guard let id = stringValue(album["id"]), !id.isEmpty else { continue }
                    let name = stringValue(album["name"]) ?? stringValue(album["title"]) ?? id
                    items.append(.directory(id: "\(config.id)::album:\(id)", name: name, path: "album:\(id)"))
                }
            }

            return items
        }

        if trimmed.hasPrefix("album:") {
            let albumId = String(trimmed.dropFirst("album:".count))
            let response = try await requestJSON(
                endpoint: "getAlbum.view",
                query: [URLQueryItem(name: "id", value: albumId)]
            )
            let albumDict = response["album"] as? [String: Any]
            let rawSongs = albumDict?["song"] as? [[String: Any]] ?? []
            return rawSongs.compactMap { parseTrack(from: $0) }.map { .track($0) }
        }

        return []
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        if let response = try? await requestJSON(
            endpoint: "getLyricsBySongId.view",
            query: [URLQueryItem(name: "id", value: track.id)]
        ),
           let lyricsList = response["lyricsList"] as? [String: Any],
           let structured = lyricsList["structuredLyrics"] as? [[String: Any]],
           !structured.isEmpty {
            let chosen = structured.first(where: { ($0["synced"] as? Bool) == true }) ?? structured[0]
            if let lines = chosen["line"] as? [[String: Any]], !lines.isEmpty {
                let formatted = formatStructuredLyrics(lines)
                if !formatted.isEmpty {
                    return LyricPayload(rawLyric: formatted, translation: nil)
                }
            }
        }

        if let fallback = try? await requestJSON(
            endpoint: "getLyrics.view",
            query: [
                URLQueryItem(name: "artist", value: track.artist),
                URLQueryItem(name: "title", value: track.title)
            ]
        ),
           let lyricsDict = fallback["lyrics"] as? [String: Any],
           let text = stringValue(lyricsDict["value"]),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return LyricPayload(rawLyric: text, translation: nil)
        }

        return nil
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
        var extraQuery = [URLQueryItem(name: "id", value: track.id)]
        let resolvedQuality: AudioQuality
        if let transcodeSetting, transcodeSetting.codec != .original {
            extraQuery.append(contentsOf: RemoteTranscodeURLBuilder.subsonicTranscodeQueryItems(
                codec: transcodeSetting.codec,
                bitrateKbps: transcodeSetting.bitrateKbps
            ))
            resolvedQuality = transcodeSetting.mappedAudioQuality
        } else {
            let suffix = track.rawPayload?["suffix"]?.stringValue?.lowercased() ?? ""
            resolvedQuality = ["flac", "alac", "wav", "aiff"].contains(suffix) ? .flac : quality
        }
        let streamURL = try buildEndpointURL(
            "stream.view",
            extraQuery: extraQuery
        )
        return ResolvedMediaSource(
            url: streamURL,
            headers: [:],
            quality: resolvedQuality,
            contentLength: nil,
            isLocalFile: false,
            resolverId: "opensubsonic.\(config.id)"
        )
    }

    /// Replays a queued offline playback/favorite event back to OpenSubsonic/Navidrome.
    public func syncOfflineEvent(_ event: RemoteOfflineSyncEvent) async throws {
        let trackId = event.trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trackId.isEmpty else {
            throw OpenSubsonicError.invalidResponse("歌曲 ID 不能为空")
        }
        let epochMs = Int64(event.createdAt.timeIntervalSince1970 * 1000)
        switch event.action {
        case .favorite:
            try await star(songId: trackId)
        case .unfavorite:
            try await unstar(songId: trackId)
        case .scrobblePlay:
            _ = try await requestJSON(
                endpoint: "scrobble.view",
                query: [
                    URLQueryItem(name: "id", value: trackId),
                    URLQueryItem(name: "submission", value: "true"),
                    URLQueryItem(name: "time", value: "\(epochMs)")
                ]
            )
        case .progress(let seconds):
            _ = try await requestJSON(
                endpoint: "scrobble.view",
                query: [
                    URLQueryItem(name: "id", value: trackId),
                    URLQueryItem(name: "submission", value: "false"),
                    URLQueryItem(name: "time", value: "\(epochMs)"),
                    URLQueryItem(name: "position", value: "\(Int(max(0, seconds) * 1000))")
                ]
            )
        }
    }

    // MARK: - M15.1 Two-Way Star & Playlist Sync

    public func star(songId: String) async throws {
        let trimmed = songId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OpenSubsonicError.invalidResponse("歌曲 ID 不能为空") }
        _ = try await requestJSON(endpoint: "star.view", query: [URLQueryItem(name: "id", value: trimmed)])
    }

    public func unstar(songId: String) async throws {
        let trimmed = songId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OpenSubsonicError.invalidResponse("歌曲 ID 不能为空") }
        _ = try await requestJSON(endpoint: "unstar.view", query: [URLQueryItem(name: "id", value: trimmed)])
    }

    public func fetchStarredTracks() async throws -> [Track] {
        let response = try await requestJSON(endpoint: "getStarred2.view")
        let starredDict = response["starred2"] as? [String: Any]
        let rawSongs = starredDict?["song"] as? [[String: Any]] ?? []
        return rawSongs.compactMap { parseTrack(from: $0) }
    }

    @discardableResult
    public func createRemotePlaylist(name: String, songIds: [String]) async throws -> RemotePlaylist? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw OpenSubsonicError.invalidResponse("歌单名称不能为空") }
        let cleanIds = songIds
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let batchSize = 40
        var query = [URLQueryItem(name: "name", value: trimmedName)]
        for id in cleanIds.prefix(batchSize) {
            query.append(URLQueryItem(name: "songId", value: id))
        }
        let response = try await requestJSON(endpoint: "createPlaylist.view", query: query)
        let created = (response["playlist"] as? [String: Any]).flatMap { parsePlaylist(from: $0) }
        if cleanIds.count > batchSize, let created {
            try await updateRemotePlaylist(
                playlistId: created.id,
                songIdsToAdd: Array(cleanIds.dropFirst(batchSize))
            )
        }
        return created
    }

    /// Re-signs a fresh coverArt URL from persisted `rawPayload["coverArt"]` (survives persistence token stripping).
    public func coverArtURL(for track: Track) -> URL? {
        guard let coverArt = track.rawPayload?["coverArt"]?.stringValue, !coverArt.isEmpty else {
            return track.artworkURL
        }
        return try? buildEndpointURL(
            "getCoverArt.view",
            extraQuery: [URLQueryItem(name: "id", value: coverArt)]
        )
    }

    public func updateRemotePlaylist(
        playlistId: String,
        name: String? = nil,
        songIdsToAdd: [String] = [],
        songIndexesToRemove: [Int] = []
    ) async throws {
        let trimmedId = playlistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OpenSubsonicError.invalidResponse("歌单 ID 不能为空") }

        let cleanAddIds = songIdsToAdd
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let sortedRemoveIdx = songIndexesToRemove.filter { $0 >= 0 }.sorted(by: >)
        let batchSize = 40

        // First request handles rename + removals + first chunk of additions so URLs stay well under 414 URI limits.
        let firstAddChunk = Array(cleanAddIds.prefix(batchSize))
        var firstQuery = [URLQueryItem(name: "playlistId", value: trimmedId)]
        if let name {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty {
                firstQuery.append(URLQueryItem(name: "name", value: trimmedName))
            }
        }
        for id in firstAddChunk {
            firstQuery.append(URLQueryItem(name: "songIdToAdd", value: id))
        }
        for idx in sortedRemoveIdx {
            firstQuery.append(URLQueryItem(name: "songIndexToRemove", value: "\(idx)"))
        }
        _ = try await requestJSON(endpoint: "updatePlaylist.view", query: firstQuery)

        // Subsequent chunks for large playlists (>40 added tracks)
        var offset = batchSize
        while offset < cleanAddIds.count {
            let chunk = cleanAddIds[offset..<min(offset + batchSize, cleanAddIds.count)]
            var q = [URLQueryItem(name: "playlistId", value: trimmedId)]
            for id in chunk {
                q.append(URLQueryItem(name: "songIdToAdd", value: id))
            }
            _ = try await requestJSON(endpoint: "updatePlaylist.view", query: q)
            offset += batchSize
        }
    }

    public func deleteRemotePlaylist(playlistId: String) async throws {
        let trimmedId = playlistId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OpenSubsonicError.invalidResponse("歌单 ID 不能为空") }
        _ = try await requestJSON(endpoint: "deletePlaylist.view", query: [URLQueryItem(name: "id", value: trimmedId)])
    }

    // MARK: - Helpers

    private func buildEndpointURL(_ endpoint: String, extraQuery: [URLQueryItem] = []) throws -> URL {
        let scheme = (config.baseURL.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https",
              let host = config.baseURL.host, !host.isEmpty,
              config.baseURL.user == nil, config.baseURL.password == nil else {
            throw OpenSubsonicError.invalidURL
        }
        guard var components = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw OpenSubsonicError.invalidURL
        }

        let trimmedBase = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = "\(trimmedBase)/rest/\(endpoint)"

        let password = (try? secretStore.get(forKey: "remote.\(config.id).password")) ?? ""
        let salt = saltGenerator()
        let token = Self.md5Hex(password + salt)

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "u", value: config.username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: Self.apiVersion),
            URLQueryItem(name: "c", value: Self.clientName),
            URLQueryItem(name: "f", value: "json")
        ]
        queryItems.append(contentsOf: extraQuery)
        components.queryItems = queryItems

        guard let url = components.url else {
            throw OpenSubsonicError.invalidURL
        }
        return url
    }

    private func requestJSON(endpoint: String, query: [URLQueryItem] = []) async throws -> [String: Any] {
        let url = try buildEndpointURL(endpoint, extraQuery: query)
        let response = try await httpClient.send(
            HTTPBridgeRequest(url: url, method: "GET", headers: [:], timeoutSeconds: 15)
        )
        guard (200..<300).contains(response.statusCode) else {
            throw OpenSubsonicError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
        guard let data = response.body.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let subsonic = root["subsonic-response"] as? [String: Any] else {
            throw OpenSubsonicError.invalidResponse("缺少 subsonic-response 字段")
        }

        let status = (subsonic["status"] as? String)?.lowercased() ?? ""
        if status != "ok" {
            let errObj = subsonic["error"] as? [String: Any]
            let code = (errObj?["code"] as? Int) ?? -1
            let message = (errObj?["message"] as? String) ?? "未知错误"
            throw OpenSubsonicError.apiError(code: code, message: message)
        }
        return subsonic
    }

    private func parseTrack(from dict: [String: Any]) -> Track? {
        guard let id = stringValue(dict["id"]), !id.isEmpty else { return nil }
        let title = stringValue(dict["title"]) ?? id
        let artist = stringValue(dict["artist"]) ?? "未知歌手"
        let album = stringValue(dict["album"])
        let duration: TimeInterval? = {
            if let num = dict["duration"] as? Double { return num }
            if let num = dict["duration"] as? Int { return TimeInterval(num) }
            return nil
        }()

        var artworkURL: URL?
        if let coverArt = stringValue(dict["coverArt"]), !coverArt.isEmpty {
            artworkURL = try? buildEndpointURL(
                "getCoverArt.view",
                extraQuery: [URLQueryItem(name: "id", value: coverArt)]
            )
        }

        var payload: [String: JSONValue] = [:]
        if let suffix = stringValue(dict["suffix"]), !suffix.isEmpty {
            payload["suffix"] = .string(suffix)
        }
        if let coverArt = stringValue(dict["coverArt"]), !coverArt.isEmpty {
            payload["coverArt"] = .string(coverArt)
        }

        return Track(
            id: id,
            sourceId: config.id,
            sourceKind: .opensubsonic,
            platformCode: nil,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            duration: duration,
            rawPayload: payload.isEmpty ? nil : payload
        )
    }

    private func parsePlaylist(from dict: [String: Any]) -> RemotePlaylist? {
        guard let id = stringValue(dict["id"]), !id.isEmpty else { return nil }
        let title = stringValue(dict["name"]) ?? id
        let owner = stringValue(dict["owner"])
        let songCount = dict["songCount"] as? Int
        var artworkURL: URL?
        if let coverArt = stringValue(dict["coverArt"]), !coverArt.isEmpty {
            artworkURL = try? buildEndpointURL(
                "getCoverArt.view",
                extraQuery: [URLQueryItem(name: "id", value: coverArt)]
            )
        }
        return RemotePlaylist(
            id: id,
            sourceId: config.id,
            platformCode: nil,
            title: title,
            artist: owner,
            artworkURL: artworkURL,
            playCount: nil,
            worksNum: songCount,
            description: stringValue(dict["comment"])
        )
    }

    private func formatStructuredLyrics(_ lines: [[String: Any]]) -> String {
        var output: [String] = []
        for line in lines {
            let text = stringValue(line["value"]) ?? ""
            let startMs: Double? = {
                if let ms = line["start"] as? Double { return ms }
                if let ms = line["start"] as? Int { return Double(ms) }
                return nil
            }()
            if let ms = startMs {
                let clamped = max(0, ms)
                let totalSeconds = Int(clamped / 1000)
                let minutes = totalSeconds / 60
                let seconds = totalSeconds % 60
                let millis = Int(clamped.truncatingRemainder(dividingBy: 1000))
                output.append(String(format: "[%02d:%02d.%03d]%@", minutes, seconds, millis, text))
            } else if !text.isEmpty {
                output.append(text)
            }
        }
        return output.joined(separator: "\n")
    }

    private func stringValue(_ raw: Any?) -> String? {
        if let str = raw as? String { return str }
        if let num = raw as? Int { return String(num) }
        return nil
    }

    private static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
