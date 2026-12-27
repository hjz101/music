import CryptoKit
import Foundation

/// Parsed automation route triggered via `xinran://` or `musicapp://` external URL schemes.
public enum ExternalAutomationRoute: Equatable, Sendable {
    case search(query: String, platform: PlatformCode?)
    case playURL(url: URL, title: String?, artist: String?)
    case playTrack(sourceId: String, trackId: String)
    case importPlugin(url: URL)
    case importPlaylist(url: URL)
    case openCommand(commandId: String)

    public var summaryDescription: String {
        switch self {
        case .search(let query, let platform):
            if let platform {
                return "搜索「\(query)」（\(platform.displayName)）"
            }
            return "聚合搜索「\(query)」"
        case .playURL(let url, let title, let artist):
            let label = title ?? url.lastPathComponent
            if let artist, !artist.isEmpty {
                return "播放直链：\(label) - \(artist)"
            }
            return "播放直链：\(label)"
        case .playTrack(let sourceId, let trackId):
            return "播放曲目：\(sourceId) / \(trackId)"
        case .importPlugin(let url):
            return "导入音源：\(url.absoluteString)"
        case .importPlaylist(let url):
            return "导入歌单：\(url.absoluteString)"
        case .openCommand(let commandId):
            return "打开工具：\(commandId)"
        }
    }
}

/// Strict URL scheme parser and builder for Apple Shortcuts, Safari Bookmarklets, and external automations.
/// Supports `xinran://` and `musicapp://` while intentionally skipping reserved widget, NFC, and OAuth hosts.
public enum ExternalURLSchemeRouter: Sendable {
    public enum Command: Equatable, Sendable {
        case tool(QuickCommandID), driving, recognition, toggleRadio
    }

    public static func command(_ name: String) -> Command? {
        switch name.lowercased() {
        case "lan-handoff": .tool(.lanHandoff)
        case "wifi-transfer": .tool(.wifiTransfer)
        case "lan-web-remote": .tool(.lanWebRemote)
        case "offline", "toggle-offline": .tool(.toggleOfflineMode)
        case "bedside", "bedside-clock": .tool(.bedsideClock)
        case "driving-mode", "driving": .driving
        case "song-recognition", "shazam": .recognition
        case "radio", "auto-queue-radio": .toggleRadio
        default: nil
        }
    }

    public static func streamID(_ url: URL) -> String {
        "url-" + SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static let defaultScheme = "xinran"
    public static let supportedSchemes: Set<String> = ["xinran", "musicapp"]
    /// Hosts owned by existing Widget, NFC Vinyl, and OAuth handlers that this router must never intercept.
    public static let reservedHosts: Set<String> = [
        "action",
        "widget",
        "nfc",
        "oauth",
        "oauth-callback",
        "callback"
    ]

    public static func isReservedURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), supportedSchemes.contains(scheme) else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        return reservedHosts.contains(host)
    }

    /// Parses an incoming automation URL, returning `nil` for reserved hosts (`nfc`, `action`, `widget`, `oauth`)
    /// or unsafe/malformed payloads (e.g. non-HTTP/HTTPS URLs in `play`, `import-plugin`, or `import-playlist`).
    public static func parse(_ url: URL) -> ExternalAutomationRoute? {
        guard let scheme = url.scheme?.lowercased(),
              supportedSchemes.contains(scheme) else {
            return nil
        }

        guard let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty,
              !reservedHosts.contains(host) else {
            return nil
        }

        let queryMap = lowercasedQueryMap(from: url)

        switch host {
        case "search":
            guard let query = trimmedNonEmpty(queryMap["q"] ?? queryMap["query"]) else {
                return nil
            }
            let platform = trimmedNonEmpty(queryMap["platform"]).map { PlatformCode.normalize($0) }
            return .search(query: query, platform: platform)

        case "play":
            if let rawMediaURL = queryMap["url"] {
                guard let validURL = validatedHTTPURL(rawMediaURL) else {
                    return nil
                }
                let title = trimmedNonEmpty(queryMap["title"])
                let artist = trimmedNonEmpty(queryMap["artist"])
                return .playURL(url: validURL, title: title, artist: artist)
            }
            if let sourceId = trimmedNonEmpty(queryMap["source"] ?? queryMap["sourceid"]),
               let trackId = trimmedNonEmpty(queryMap["trackid"] ?? queryMap["id"]) {
                return .playTrack(sourceId: sourceId, trackId: trackId)
            }
            return nil

        case "import-plugin":
            guard let validURL = validatedHTTPURL(queryMap["url"]) else {
                return nil
            }
            return .importPlugin(url: validURL)

        case "import-playlist":
            guard let validURL = validatedHTTPURL(queryMap["url"]) else {
                return nil
            }
            return .importPlaylist(url: validURL)

        case "command":
            guard let commandId = validatedCommandIdentifier(queryMap["name"] ?? queryMap["id"]) else {
                return nil
            }
            return .openCommand(commandId: commandId)

        default:
            return nil
        }
    }

    /// Builds a canonical `xinran://` (or `musicapp://`) URL suitable for Shortcuts and Safari Bookmarklets.
    public static func buildURL(
        for route: ExternalAutomationRoute,
        scheme: String = defaultScheme
    ) -> URL? {
        let normalizedScheme = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard supportedSchemes.contains(normalizedScheme) else { return nil }

        var components = URLComponents()
        components.scheme = normalizedScheme

        switch route {
        case .search(let query, let platform):
            guard let cleanQuery = trimmedNonEmpty(query) else { return nil }
            components.host = "search"
            var items = [URLQueryItem(name: "q", value: cleanQuery)]
            if let platform {
                items.append(URLQueryItem(name: "platform", value: platform.code))
            }
            components.queryItems = items

        case .playURL(let url, let title, let artist):
            guard isSafeHTTPURL(url) else { return nil }
            components.host = "play"
            var items = [URLQueryItem(name: "url", value: url.absoluteString)]
            if let cleanTitle = trimmedNonEmpty(title) {
                items.append(URLQueryItem(name: "title", value: cleanTitle))
            }
            if let cleanArtist = trimmedNonEmpty(artist) {
                items.append(URLQueryItem(name: "artist", value: cleanArtist))
            }
            components.queryItems = items

        case .playTrack(let sourceId, let trackId):
            guard let cleanSource = trimmedNonEmpty(sourceId),
                  let cleanTrack = trimmedNonEmpty(trackId) else {
                return nil
            }
            components.host = "play"
            components.queryItems = [
                URLQueryItem(name: "source", value: cleanSource),
                URLQueryItem(name: "trackId", value: cleanTrack)
            ]

        case .importPlugin(let url):
            guard isSafeHTTPURL(url) else { return nil }
            components.host = "import-plugin"
            components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]

        case .importPlaylist(let url):
            guard isSafeHTTPURL(url) else { return nil }
            components.host = "import-playlist"
            components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]

        case .openCommand(let commandId):
            guard let cleanId = validatedCommandIdentifier(commandId) else { return nil }
            components.host = "command"
            components.queryItems = [URLQueryItem(name: "name", value: cleanId)]
        }

        return components.url
    }

    /// Generates a Safari bookmarklet snippet that forwards the active browser page URL into Xinran.
    public static func safariBookmarklet(hostAction: String, scheme: String = defaultScheme) -> String? {
        let normalizedScheme = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowedActions: Set<String> = ["import-playlist", "import-plugin", "play"]
        guard supportedSchemes.contains(normalizedScheme), allowedActions.contains(hostAction) else {
            return nil
        }
        return "javascript:location.href='\(normalizedScheme)://\(hostAction)?url='+encodeURIComponent(location.href);"
    }

    /// Strictly validates that a URL uses `http` or `https` and contains a non-empty host.
    public static func isSafeHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            return false
        }
        return true
    }

    // MARK: - Private Helpers

    private static func lowercasedQueryMap(from url: URL) -> [String: String] {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return [:]
        }
        var map: [String: String] = [:]
        for item in items {
            let key = item.name.lowercased()
            if map[key] == nil, let value = item.value {
                map[key] = value
            }
        }
        return map
    }

    private static func trimmedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func validatedHTTPURL(_ raw: String?) -> URL? {
        guard let trimmed = trimmedNonEmpty(raw) else { return nil }
        // Reject embedded control characters or unencoded whitespace.
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return nil
        }
        guard let parsed = URL(string: trimmed), isSafeHTTPURL(parsed) else {
            return nil
        }
        return parsed
    }

    private static func validatedCommandIdentifier(_ raw: String?) -> String? {
        guard let trimmed = trimmedNonEmpty(raw), trimmed.count <= 64 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return trimmed
    }
}
