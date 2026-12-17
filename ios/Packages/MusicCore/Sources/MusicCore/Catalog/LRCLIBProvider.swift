import Foundation

/// Open-source public synced lyrics provider backed by LRCLIB (`https://lrclib.net/api/search`).
/// Requires no authentication and serves as a cross-source lyric fallback for international and indie tracks.
public struct LRCLIBProvider: MusicSourceProvider, Sendable {
    public let sourceId: String = "builtin::lrclib"
    public let displayName: String = "LRCLIB"
    public let capabilities: SourceCapabilities = [.search, .lyric]

    private let httpClient: any HTTPBridgeClient
    private let timeoutSeconds: TimeInterval

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        timeoutSeconds: TimeInterval = 10
    ) {
        self.httpClient = httpClient
        self.timeoutSeconds = timeoutSeconds
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        guard type == .music, page <= 1 else {
            return SearchPage(tracks: [], isEnd: true)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchPage(tracks: [], isEnd: true)
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "lrclib.net"
        components.path = "/api/search"
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        guard let url = components.url else {
            return SearchPage(tracks: [], isEnd: true)
        }

        let request = HTTPBridgeRequest(
            url: url,
            method: "GET",
            headers: [
                "User-Agent": "XinranMusic/1.0 (iOS)",
                "Accept": "application/json"
            ],
            timeoutSeconds: timeoutSeconds,
            maxResponseBytes: 2 * 1024 * 1024
        )
        let response = try await httpClient.send(request)
        guard (200...299).contains(response.statusCode),
              let items = (try? JSONSerialization.jsonObject(with: response.bodyData)) as? [[String: Any]] else {
            return SearchPage(tracks: [], isEnd: true)
        }

        let tracks: [Track] = items.compactMap { item in
            let idVal: String = {
                if let s = item["id"] as? String { return s }
                if let n = item["id"] as? NSNumber { return n.stringValue }
                return UUID().uuidString
            }()
            guard let trackName = (item["trackName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trackName.isEmpty else {
                return nil
            }
            let artistName = (item["artistName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "未知歌手"
            let albumName = (item["albumName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let duration = (item["duration"] as? NSNumber)?.doubleValue
            let instrumental = (item["instrumental"] as? Bool) == true
            let syncedLyrics = (item["syncedLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let plainLyrics = (item["plainLyrics"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let effectiveLyric: String?
            if instrumental {
                effectiveLyric = "[00:00.00]纯音乐，请欣赏"
            } else if let syncedLyrics, !syncedLyrics.isEmpty {
                effectiveLyric = syncedLyrics
            } else if let plainLyrics, !plainLyrics.isEmpty {
                effectiveLyric = plainLyrics
            } else {
                return nil
            }

            return Track(
                id: idVal,
                sourceId: sourceId,
                sourceKind: .plugin,
                platformCode: .custom("lrclib"),
                title: trackName,
                artist: artistName,
                album: albumName?.isEmpty == false ? albumName : nil,
                duration: duration,
                rawPayload: [
                    "id": .string(idVal),
                    "lrclib_lyric": .string(effectiveLyric ?? "")
                ]
            )
        }

        return SearchPage(tracks: tracks, isEnd: true)
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        throw PluginError.unsupportedCapability
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        if let cached = track.rawPayload?["lrclib_lyric"]?.stringValue,
           !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return LyricPayload(rawLyric: cached)
        }
        return nil
    }
}
