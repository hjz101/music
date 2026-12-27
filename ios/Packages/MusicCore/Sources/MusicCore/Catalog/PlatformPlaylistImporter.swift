import Foundation

public struct ParsedPlaylistLink: Equatable, Sendable {
    public let platform: PlatformCode
    public let playlistId: String
    public let resolvedURL: URL?

    public init(platform: PlatformCode, playlistId: String, resolvedURL: URL? = nil) {
        self.platform = platform
        self.playlistId = playlistId
        self.resolvedURL = resolvedURL
    }
}

/// Multi-platform playlist share-link parser and importer supporting all 6 built-in official platforms
/// (NetEase, QQ Music, Kugou, Kuwo, Migu, Qishui) with automatic short-link redirect resolution,
/// multi-page track fetching, and plugin fallback.
public struct PlatformPlaylistImporter: Sendable {
    private let catalogService: OfficialCatalogService
    private let redirectResolver: @Sendable (URL) async -> URL?

    public init(
        catalogService: OfficialCatalogService = .shared,
        redirectResolver: (@Sendable (URL) async -> URL?)? = nil
    ) {
        self.catalogService = catalogService
        self.redirectResolver = redirectResolver ?? Self.defaultResolveRedirect
    }

    // MARK: - Link Parsing

    /// Extracts URL from arbitrary Chinese share copy (e.g. `分享歌单: https://163cn.tv/xxxx (@网易云音乐)`).
    public static func extractFirstURL(from text: String) -> URL? {
        let pattern = #"https?://[^\s\u4e00-\u9fff"'<>《》【】（）()]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let swiftRange = Range(match.range, in: text) else {
            return nil
        }
        var raw = String(text[swiftRange])
        while let last = raw.last, [".", ",", ";", "!", "?", "。", "，", "；"].contains(String(last)) {
            raw.removeLast()
        }
        return URL(string: raw)
    }

    /// Synchronously parses standard playlist URLs or raw numeric IDs without network calls.
    public static func parseDirectLink(_ input: String, hintPlatform: PlatformCode? = nil) -> ParsedPlaylistLink? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Raw numeric playlist ID when user explicitly selected a platform
        if trimmed.allSatisfy(\.isNumber), trimmed.count >= 4, let hintPlatform, isBuiltInPlatform(hintPlatform) {
            return ParsedPlaylistLink(platform: hintPlatform, playlistId: trimmed, resolvedURL: nil)
        }

        if let url = extractFirstURL(from: trimmed) ?? URL(string: trimmed),
           let parsed = parseURL(url, hintPlatform: hintPlatform) {
            return parsed
        }

        // Fallback: Kugou / QQ share text mentioning numeric playlist id
        if let hintPlatform, isBuiltInPlatform(hintPlatform),
           let id = firstRegexGroup(in: trimmed, pattern: #"(?:id|disstid|specialid|pid|playlist_id)\s*[:=]\s*(\d{4,})"#) {
            return ParsedPlaylistLink(platform: hintPlatform, playlistId: id, resolvedURL: nil)
        }
        return nil
    }

    private static func isBuiltInPlatform(_ platform: PlatformCode) -> Bool {
        if case .custom = platform { return false }
        return true
    }

    public static func parseURL(_ url: URL, hintPlatform: PlatformCode? = nil) -> ParsedPlaylistLink? {
        let abs = url.absoluteString
        let host = (url.host ?? "").lowercased()
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        func queryParam(_ names: [String]) -> String? {
            for name in names {
                if let val = queryItems.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value,
                   !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return val.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return nil
        }

        // 1. NetEase Cloud Music
        if host.contains("163.com") || host.contains("163cn.tv") {
            if let id = queryParam(["id"])
                ?? firstRegexGroup(in: abs, pattern: #"/playlist/(?:detail/)?(\d+)"#)
                ?? firstRegexGroup(in: abs, pattern: #"playlist\?[^#]*id=(\d+)"#) {
                return ParsedPlaylistLink(platform: .wy, playlistId: id, resolvedURL: url)
            }
        }

        // 2. QQ Music
        if host.contains("qq.com") {
            if let id = queryParam(["id", "disstid", "tid"])
                ?? firstRegexGroup(in: abs, pattern: #"/playlist/(\d+)"#)
                ?? firstRegexGroup(in: abs, pattern: #"/details/(\d+)"#) {
                return ParsedPlaylistLink(platform: .tx, playlistId: id, resolvedURL: url)
            }
        }

        // 3. Kugou Music
        if host.contains("kugou.com") {
            if let id = queryParam(["specialid", "global_collection_id", "gcid", "id"])
                ?? firstRegexGroup(in: abs, pattern: #"/special/single/(\d+)"#)
                ?? firstRegexGroup(in: abs, pattern: #"collection_([0-9_]+)"#) {
                return ParsedPlaylistLink(platform: .kg, playlistId: id, resolvedURL: url)
            }
        }

        // 4. Kuwo Music
        if host.contains("kuwo.cn") {
            if let id = queryParam(["pid", "id"])
                ?? firstRegexGroup(in: abs, pattern: #"/playlist_detail/(\d+)"#)
                ?? firstRegexGroup(in: abs, pattern: #"/playlist/(\d+)"#) {
                return ParsedPlaylistLink(platform: .kw, playlistId: id, resolvedURL: url)
            }
        }

        // 5. Migu Music
        if host.contains("migu.cn") {
            if let id = queryParam(["id", "playlistId"])
                ?? firstRegexGroup(in: abs, pattern: #"/playlist/(\d+)"#) {
                return ParsedPlaylistLink(platform: .mg, playlistId: id, resolvedURL: url)
            }
        }

        // 6. Qishui / Douyin Music
        if host.contains("douyin.com") || host.contains("qishui") {
            if let id = queryParam(["playlist_id", "id"])
                ?? firstRegexGroup(in: abs, pattern: #"/playlist/(\d+)"#) {
                return ParsedPlaylistLink(platform: .qs, playlistId: id, resolvedURL: url)
            }
        }

        if let hintPlatform, isBuiltInPlatform(hintPlatform),
           let id = queryParam(["id", "disstid", "pid", "specialid", "playlist_id"])
               ?? firstRegexGroup(in: abs, pattern: #"/(\d{5,})(?:[/?#.]|$)"#) {
            return ParsedPlaylistLink(platform: hintPlatform, playlistId: id, resolvedURL: url)
        }
        return nil
    }

    public func resolveAndParse(_ input: String, hintPlatform: PlatformCode? = nil) async -> ParsedPlaylistLink? {
        if let direct = Self.parseDirectLink(input, hintPlatform: hintPlatform) {
            return direct
        }
        if let url = Self.extractFirstURL(from: input),
           let redirected = await redirectResolver(url),
           let parsed = Self.parseURL(redirected, hintPlatform: hintPlatform) {
            return parsed
        }
        return nil
    }

    // MARK: - Full Multi-Page Import

    public func importPlaylist(
        urlOrText: String,
        hintPlatform: PlatformCode? = nil,
        pluginProviders: [any MusicSourceProvider] = [],
        maxPages: Int = 5
    ) async throws -> ImportedPlaylist {
        let trimmed = urlOrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OfficialCatalogError.invalidURL
        }

        if let parsed = await resolveAndParse(trimmed, hintPlatform: hintPlatform) {
            let matchingPlugins = pluginProviders.sorted { lhs, rhs in
                let leftMatch = PlatformCode.normalize(lhs.displayName) == parsed.platform
                let rightMatch = PlatformCode.normalize(rhs.displayName) == parsed.platform
                return leftMatch && !rightMatch
            }
            let placeholderSheet = RemotePlaylist(
                id: parsed.playlistId,
                sourceId: "\(OfficialCatalogProvider.sourceIdPrefix)\(parsed.platform.code)",
                platformCode: parsed.platform,
                title: "\(parsed.platform.displayName)导入歌单"
            )

            var allTracks: [Track] = []
            var seenKeys = Set<String>()
            for page in 1...max(1, maxPages) {
                guard let result = await catalogService.fetchPlaylistDetail(
                    platform: parsed.platform,
                    sheet: placeholderSheet,
                    page: page,
                    pluginProviders: matchingPlugins
                ) else {
                    break
                }
                var addedCount = 0
                for track in result.value.tracks {
                    let key = "\(track.sourceId)::\(track.id)"
                    if seenKeys.insert(key).inserted {
                        allTracks.append(track)
                        addedCount += 1
                    }
                }
                if result.value.isEnd || addedCount == 0 {
                    break
                }
            }

            if !allTracks.isEmpty {
                let extractedTitle = Self.extractTitleFromShareCopy(trimmed)
                    ?? "\(parsed.platform.displayName)歌单 \(parsed.playlistId)"
                return ImportedPlaylist(title: extractedTitle, tracks: allTracks)
            }
        }

        // Fallback to any MusicFree plugin implementing `importMusicSheet`
        for provider in pluginProviders where provider.capabilities.contains(.importSheet) {
            if let imported = try? await provider.importPlaylist(urlOrText: trimmed), !imported.tracks.isEmpty {
                return imported
            }
        }

        throw OfficialCatalogError.emptyResult(platform: hintPlatform ?? .custom("unknown"))
    }

    public static func extractTitleFromShareCopy(_ text: String) -> String? {
        for pattern in [#"「([^」]{1,60})」"#, #"《([^》]{1,60})》"#, #"【([^】]{1,60})】"#] {
            if let matched = firstRegexGroup(in: text, pattern: pattern) {
                let cleaned = matched.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    private static func firstRegexGroup(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    private static func defaultResolveRedirect(url: URL) async -> URL? {
        guard !AppExperienceModesStore.isOffline else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            return response.url
        } catch {
            return nil
        }
    }
}
