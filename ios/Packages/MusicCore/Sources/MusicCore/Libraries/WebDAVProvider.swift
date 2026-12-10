import Foundation

public struct WebDAVEntry: Equatable, Sendable {
    public let href: String
    public let displayName: String
    public let isDirectory: Bool
    public let contentLength: Int64?
    public let contentType: String?

    public init(
        href: String,
        displayName: String,
        isDirectory: Bool,
        contentLength: Int64? = nil,
        contentType: String? = nil
    ) {
        self.href = href
        self.displayName = displayName
        self.isDirectory = isDirectory
        self.contentLength = contentLength
        self.contentType = contentType
    }
}

public enum WebDAVError: Error, LocalizedError, Sendable {
    case invalidURL
    case invalidPath
    case xmlParseFailed(String)
    case httpError(statusCode: Int, detail: String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "WebDAV 地址无效（仅支持 http/https）"
        case .invalidPath:
            return "WebDAV 路径无效或越界"
        case .xmlParseFailed(let msg):
            return "WebDAV 目录解析失败：\(LogRedactor.redact(msg))"
        case .httpError(let statusCode, let detail):
            return "WebDAV 请求失败（HTTP \(statusCode)）：\(LogRedactor.redact(detail))"
        }
    }
}

public enum WebDAVXMLParser {
    public static func parse(xml: String) throws -> [WebDAVEntry] {
        guard let data = xml.data(using: .utf8) else {
            throw WebDAVError.xmlParseFailed("无法解码 UTF-8 响应")
        }
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "未知 XML 错误"
            throw WebDAVError.xmlParseFailed(reason)
        }
        return delegate.entries
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var entries: [WebDAVEntry] = []

        private var inResponse = false
        private var inResourceType = false
        private var currentElement: String?
        private var currentText = ""

        private var href = ""
        private var displayName = ""
        private var isDirectory = false
        private var contentLength: Int64?
        private var contentType: String?

        private static func localName(_ qName: String) -> String {
            (qName.split(separator: ":").last.map(String.init) ?? qName).lowercased()
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let name = Self.localName(elementName)
            currentText = ""

            switch name {
            case "response":
                inResponse = true
                inResourceType = false
                href = ""
                displayName = ""
                isDirectory = false
                contentLength = nil
                contentType = nil
            case "resourcetype" where inResponse:
                inResourceType = true
            case "collection" where inResponse && inResourceType:
                isDirectory = true
            case "href", "displayname", "getcontentlength", "getcontenttype":
                if inResponse {
                    currentElement = name
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if currentElement != nil {
                currentText.append(string)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = Self.localName(elementName)
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

            switch name {
            case "href" where inResponse:
                if !trimmed.isEmpty { href = trimmed }
                currentElement = nil
            case "displayname" where inResponse:
                if !trimmed.isEmpty { displayName = trimmed }
                currentElement = nil
            case "getcontentlength" where inResponse:
                if let length = Int64(trimmed) { contentLength = length }
                currentElement = nil
            case "getcontenttype" where inResponse:
                if !trimmed.isEmpty { contentType = trimmed }
                currentElement = nil
            case "resourcetype" where inResponse:
                inResourceType = false
            case "response" where inResponse:
                inResponse = false
                if !href.isEmpty {
                    let resolvedName: String
                    if !displayName.isEmpty {
                        resolvedName = displayName
                    } else {
                        resolvedName = Self.fallbackName(fromHref: href)
                    }
                    entries.append(
                        WebDAVEntry(
                            href: href,
                            displayName: resolvedName,
                            isDirectory: isDirectory,
                            contentLength: contentLength,
                            contentType: contentType
                        )
                    )
                }
            default:
                if currentElement == name {
                    currentElement = nil
                }
            }
            currentText = ""
        }

        private static func fallbackName(fromHref href: String) -> String {
            let pathString: String
            if let url = URL(string: href), url.scheme != nil {
                pathString = url.path
            } else {
                pathString = href.removingPercentEncoding ?? href
            }
            let stripped = pathString.hasSuffix("/") ? String(pathString.dropLast()) : pathString
            return (stripped as NSString).lastPathComponent
        }
    }
}

public final class WebDAVProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient

    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities { [.browse, .resolveMedia] }

    private static let propfindBody = Data("""
    <?xml version="1.0" encoding="utf-8" ?>
    <D:propfind xmlns:D="DAV:">
      <D:prop>
        <D:displayname/>
        <D:resourcetype/>
        <D:getcontentlength/>
        <D:getcontenttype/>
      </D:prop>
    </D:propfind>
    """.utf8)

    public init(
        config: RemoteSourceConfig,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.config = config
        self.secretStore = secretStore
        self.httpClient = httpClient
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        throw PluginError.unsupportedCapability
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    public func testConnection() async throws {
        let (url, _) = try validatedURL(forPath: nil)
        var headers: [String: String] = [
            "Depth": "0",
            "Content-Type": "application/xml; charset=utf-8"
        ]
        if let auth = basicAuthHeader() {
            headers["Authorization"] = auth
        }
        let response = try await httpClient.send(
            HTTPBridgeRequest(
                url: url,
                method: "PROPFIND",
                headers: headers,
                body: Self.propfindBody,
                timeoutSeconds: 15
            )
        )
        guard (200..<300).contains(response.statusCode) else {
            throw WebDAVError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
    }

    public func browse(path: String?) async throws -> [BrowseItem] {
        let (requestURL, normalizedRequestPath) = try validatedURL(forPath: path)
        var headers: [String: String] = [
            "Depth": "1",
            "Content-Type": "application/xml; charset=utf-8"
        ]
        if let auth = basicAuthHeader() {
            headers["Authorization"] = auth
        }
        let response = try await httpClient.send(
            HTTPBridgeRequest(
                url: requestURL,
                method: "PROPFIND",
                headers: headers,
                body: Self.propfindBody,
                timeoutSeconds: 20
            )
        )
        guard (200..<300).contains(response.statusCode) else {
            throw WebDAVError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }

        let entries = try WebDAVXMLParser.parse(xml: response.body)
        let selfKey = Self.stripTrailingSlash(normalizedRequestPath)

        var directories: [BrowseItem] = []
        var tracks: [BrowseItem] = []

        for entry in entries {
            let entryPath = Self.decodedPath(fromHref: entry.href)
            let entryKey = Self.stripTrailingSlash(entryPath)
            if entryKey == selfKey {
                continue
            }

            if entry.isDirectory {
                directories.append(
                    .directory(
                        id: "\(config.id)::\(entryKey)",
                        name: entry.displayName,
                        path: entryKey
                    )
                )
            } else {
                let ext = (entryKey as NSString).pathExtension.lowercased()
                guard LocalLibraryManager.supportedExtensions.contains(ext) else {
                    continue
                }
                let title = (entry.displayName as NSString).deletingPathExtension
                let parentName = ((entryKey as NSString).deletingLastPathComponent as NSString).lastPathComponent
                var payload: [String: JSONValue] = [
                    "webdavPath": .string(entryKey)
                ]
                if let length = entry.contentLength {
                    payload["contentLength"] = .number(Double(length))
                }
                let track = Track(
                    id: entryKey,
                    sourceId: config.id,
                    sourceKind: .webdav,
                    platformCode: nil,
                    title: title.isEmpty ? entry.displayName : title,
                    artist: parentName.isEmpty || parentName == "/" ? config.name : parentName,
                    album: nil,
                    artworkURL: nil,
                    duration: nil,
                    rawPayload: payload
                )
                tracks.append(.track(track))
            }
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

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let rawPath = track.rawPayload?["webdavPath"]?.stringValue ?? track.id
        let (url, normalizedPath) = try validatedURL(forPath: rawPath)

        var headers: [String: String] = [:]
        if let auth = basicAuthHeader() {
            headers["Authorization"] = auth
        }

        let contentLength: Int64? = {
            if case .number(let n)? = track.rawPayload?["contentLength"] {
                return Int64(n)
            }
            return nil
        }()

        let ext = (normalizedPath as NSString).pathExtension.lowercased()
        let inferredQuality: AudioQuality = ["flac", "alac", "wav", "aiff", "aif"].contains(ext) ? .flac : .q320k

        return ResolvedMediaSource(
            url: url,
            headers: headers,
            quality: inferredQuality,
            contentLength: contentLength,
            isLocalFile: false,
            resolverId: "webdav.\(config.id)"
        )
    }

    // MARK: - Helpers

    private func basicAuthHeader() -> String? {
        let password = (try? secretStore.get(forKey: "remote.\(config.id).password")) ?? ""
        if config.username.isEmpty && password.isEmpty {
            return nil
        }
        let token = Data("\(config.username):\(password)".utf8).base64EncodedString()
        return "Basic \(token)"
    }

    private func validatedURL(forPath rawPath: String?) throws -> (URL, String) {
        let scheme = (config.baseURL.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            throw WebDAVError.invalidURL
        }

        let normalizedBase = Self.normalizePath(config.basePath)
        let candidateRaw = (rawPath?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? normalizedBase

        // Reject traversal in both raw and percent-decoded forms.
        let decodedCandidate = candidateRaw.removingPercentEncoding ?? candidateRaw
        for form in [candidateRaw, decodedCandidate] {
            if form.contains("\\") {
                throw WebDAVError.invalidPath
            }
            let segments = form.split(separator: "/").map(String.init)
            if segments.contains("..") || segments.contains(".") {
                throw WebDAVError.invalidPath
            }
        }

        let normalizedCandidate = Self.normalizePath(decodedCandidate)
        let basePrefix = normalizedBase == "/" ? "/" : normalizedBase + "/"
        if normalizedBase != "/",
           normalizedCandidate != normalizedBase,
           !normalizedCandidate.hasPrefix(basePrefix) {
            throw WebDAVError.invalidPath
        }

        guard var components = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw WebDAVError.invalidURL
        }
        components.path = normalizedCandidate
        components.query = nil
        components.fragment = nil
        guard let finalURL = components.url else {
            throw WebDAVError.invalidURL
        }
        return (finalURL, normalizedCandidate)
    }

    private static func decodedPath(fromHref href: String) -> String {
        let rawPath: String
        if let url = URL(string: href), url.scheme != nil {
            rawPath = url.path
        } else {
            rawPath = href.removingPercentEncoding ?? href
        }
        return normalizePath(rawPath)
    }

    private static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        if parts.isEmpty { return "/" }
        return "/" + parts.joined(separator: "/")
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
