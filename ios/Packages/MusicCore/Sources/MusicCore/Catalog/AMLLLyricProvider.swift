import Foundation

/// Fetches community word-timed TTML lyrics from `amll-ttml-db` mirrors (jsDelivr CDN + GitHub raw fallback).
public struct AMLLLyricProvider: Sendable {
    public enum Platform: String, Sendable, CaseIterable {
        case netease = "ncm-lyrics"
        case qq = "qq-lyrics"
    }

    public static let defaultMirrors: [URL] = [
        URL(string: "https://cdn.jsdelivr.net/gh/Steve-xmh/amll-ttml-db@main")!,
        URL(string: "https://raw.githubusercontent.com/Steve-xmh/amll-ttml-db/main")!
    ]

    public static let shared = AMLLLyricProvider()

    private let httpClient: any HTTPBridgeClient
    private let mirrorBaseURLs: [URL]
    private let timeoutSeconds: TimeInterval

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        mirrorBaseURLs: [URL] = AMLLLyricProvider.defaultMirrors,
        timeoutSeconds: TimeInterval = 5.0
    ) {
        self.httpClient = httpClient
        self.mirrorBaseURLs = mirrorBaseURLs.isEmpty ? Self.defaultMirrors : mirrorBaseURLs
        self.timeoutSeconds = max(1.0, timeoutSeconds)
    }

    /// Fetches a TTML lyric payload for a known NetEase or QQ track ID. Returns `nil` cleanly on 404 or network failure.
    public func fetchTTML(platform: Platform, trackId: String) async -> LyricPayload? {
        guard let safeId = sanitizedTrackId(trackId) else { return nil }

        for baseURL in mirrorBaseURLs {
            let url = baseURL
                .appendingPathComponent(platform.rawValue)
                .appendingPathComponent("\(safeId).ttml")
            let request = HTTPBridgeRequest(
                url: url,
                method: "GET",
                headers: [
                    "User-Agent": "XinranMusic/1.0 (iOS)",
                    "Accept": "application/ttml+xml, application/xml, text/xml, text/plain"
                ],
                timeoutSeconds: timeoutSeconds,
                maxResponseBytes: 2 * 1024 * 1024
            )

            do {
                let response = try await httpClient.send(request)
                if (200...299).contains(response.statusCode) {
                    let trimmed = response.body.trimmingCharacters(in: .whitespacesAndNewlines)
                    if TTMLLyricParser.looksLikeTTML(trimmed) {
                        return LyricPayload(rawLyric: trimmed, translation: nil)
                    }
                    continue
                }
                // Try the next mirror on 404 or transient upstream errors.
                continue
            } catch {
                continue
            }
        }
        return nil
    }

    /// Infers NetEase (`ncm-lyrics`) or QQ (`qq-lyrics`) from `Track` metadata and fetches TTML lyrics if available.
    public func fetchLyric(for track: Track) async -> LyricPayload? {
        guard let resolved = resolvePlatformAndIds(for: track) else { return nil }
        for candidateId in resolved.candidateIds {
            if let payload = await fetchTTML(platform: resolved.platform, trackId: candidateId) {
                return payload
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func resolvePlatformAndIds(for track: Track) -> (platform: Platform, candidateIds: [String])? {
        let platform: Platform?
        switch track.platformCode {
        case .wy:
            platform = .netease
        case .tx:
            platform = .qq
        default:
            let lowerSource = track.sourceId.lowercased()
            if lowerSource.contains("wy") || lowerSource.contains("netease") || lowerSource.contains("163") {
                platform = .netease
            } else if lowerSource.contains("tx") || lowerSource.contains("qq") {
                platform = .qq
            } else {
                platform = nil
            }
        }

        guard let platform else { return nil }

        var rawCandidates: [String] = []
        switch platform {
        case .netease:
            if let songId = track.rawPayload?["songId"]?.stringValue { rawCandidates.append(songId) }
            if let id = track.rawPayload?["id"]?.stringValue { rawCandidates.append(id) }
            rawCandidates.append(track.id)
        case .qq:
            if let songid = track.rawPayload?["songid"]?.stringValue { rawCandidates.append(songid) }
            if let songId = track.rawPayload?["songId"]?.stringValue { rawCandidates.append(songId) }
            if let songmid = track.rawPayload?["songmid"]?.stringValue { rawCandidates.append(songmid) }
            if let mid = track.rawPayload?["mid"]?.stringValue { rawCandidates.append(mid) }
            rawCandidates.append(track.id)
        }

        var seen = Set<String>()
        let unique = rawCandidates.compactMap(sanitizedTrackId).filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return nil }
        return (platform, unique)
    }

    private func sanitizedTrackId(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return trimmed
    }
}
