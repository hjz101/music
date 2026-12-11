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

public enum WebDAVError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidPath
    case notFound
    case fileTooLarge(maxBytes: Int)
    case xmlParseFailed(String)
    case httpError(statusCode: Int, detail: String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "WebDAV 地址无效（仅支持不含账密前缀的 http/https 地址）"
        case .invalidPath:
            return "WebDAV 路径无效或越界"
        case .notFound:
            return "云端尚未存在备份文件，请先上传备份"
        case .fileTooLarge(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "远端备份文件超过上限（最大 \(mb) MB）"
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
        guard delegate.sawMultistatus else {
            throw WebDAVError.xmlParseFailed("响应不是有效的 WebDAV multistatus XML")
        }
        return delegate.entries
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var entries: [WebDAVEntry] = []
        var sawMultistatus = false

        private var inResponse = false
        private var inPropstat = false
        private var inProp = false
        private var inResourceType = false
        private var currentElement: String?
        private var currentText = ""

        // Response-level state
        private var href = ""
        private var displayName = ""
        private var isDirectory = false
        private var contentLength: Int64?
        private var contentType: String?

        // Per-propstat buffered state (applied only if status is empty or 2xx)
        private var propStatus = ""
        private var propDisplayName: String?
        private var propIsDirectory = false
        private var propContentLength: Int64?
        private var propContentType: String?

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
            case "multistatus":
                sawMultistatus = true
            case "response":
                inResponse = true
                inPropstat = false
                inProp = false
                inResourceType = false
                href = ""
                displayName = ""
                isDirectory = false
                contentLength = nil
                contentType = nil
            case "propstat" where inResponse:
                inPropstat = true
                inProp = false
                inResourceType = false
                propStatus = ""
                propDisplayName = nil
                propIsDirectory = false
                propContentLength = nil
                propContentType = nil
            case "prop" where inResponse && inPropstat:
                inProp = true
            case "resourcetype" where inResponse && inProp:
                inResourceType = true
            case "collection" where inResponse && inResourceType:
                propIsDirectory = true
            case "href" where inResponse && !inPropstat:
                currentElement = "href"
            case "status" where inResponse && inPropstat && !inProp:
                currentElement = "status"
            case "displayname", "getcontentlength", "getcontenttype":
                if inResponse && inProp {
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

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if currentElement != nil, let text = String(data: CDATABlock, encoding: .utf8) {
                currentText.append(text)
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
            case "href" where inResponse && !inPropstat && currentElement == "href":
                if !trimmed.isEmpty { href = trimmed }
                currentElement = nil
            case "status" where inResponse && inPropstat && currentElement == "status":
                if !trimmed.isEmpty { propStatus = trimmed }
                currentElement = nil
            case "displayname" where inResponse && inProp && currentElement == "displayname":
                if !trimmed.isEmpty { propDisplayName = trimmed }
                currentElement = nil
            case "getcontentlength" where inResponse && inProp && currentElement == "getcontentlength":
                if let length = Int64(trimmed) { propContentLength = length }
                currentElement = nil
            case "getcontenttype" where inResponse && inProp && currentElement == "getcontenttype":
                if !trimmed.isEmpty { propContentType = trimmed }
                currentElement = nil
            case "resourcetype" where inResponse:
                inResourceType = false
            case "prop" where inResponse && inPropstat:
                inProp = false
            case "propstat" where inResponse && inPropstat:
                inPropstat = false
                if Self.isPropstatSuccess(propStatus) {
                    if let name = propDisplayName, displayName.isEmpty {
                        displayName = name
                    }
                    if propIsDirectory {
                        isDirectory = true
                    }
                    if let length = propContentLength, contentLength == nil {
                        contentLength = length
                    }
                    if let type = propContentType, contentType == nil {
                        contentType = type
                    }
                }
            case "response" where inResponse:
                inResponse = false
                if !href.isEmpty {
                    let resolvedName = displayName.isEmpty ? Self.fallbackName(fromHref: href) : displayName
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

        private static func isPropstatSuccess(_ status: String) -> Bool {
            if status.isEmpty { return true }
            // Match "HTTP/1.1 200 OK" or "HTTP/2 200"
            let parts = status.split(separator: " ")
            if parts.count >= 2, let code = Int(parts[1]) {
                return (200..<300).contains(code)
            }
            return status.contains(" 200")
        }

        private static func fallbackName(fromHref href: String) -> String {
            let pathString = WebDAVProvider.decodedPath(fromHref: href)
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
                timeoutSeconds: 15,
                followMax: 0
            )
        )
        guard response.statusCode == 207 else {
            throw WebDAVError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
        _ = try WebDAVXMLParser.parse(xml: response.body)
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
                timeoutSeconds: 20,
                followMax: 0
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
            // Skip any entry outside effectiveBase or containing traversal segments.
            guard (try? validatedURL(forPath: entryKey)) != nil else {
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
                let displayExt = (entry.displayName as NSString).pathExtension.lowercased()
                let title = (displayExt == ext)
                    ? (entry.displayName as NSString).deletingPathExtension
                    : entry.displayName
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

    // MARK: - File Transfer (Backup Sync)

    public static let maxBackupDownloadBytes = 10 * 1024 * 1024

    public static func isSafePathString(_ raw: String) -> Bool {
        let singleDecoded = raw.removingPercentEncoding ?? raw
        let doubleDecoded = singleDecoded.removingPercentEncoding ?? singleDecoded
        for form in [raw, singleDecoded, doubleDecoded] {
            if form.contains("\\") {
                return false
            }
            let segments = form.split(separator: "/").map(String.init)
            if segments.contains("..") || segments.contains(".") {
                return false
            }
        }
        return true
    }

    public func resolveRelativePath(_ relativePath: String) throws -> (URL, String) {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.isSafePathString(trimmed) else {
            throw WebDAVError.invalidPath
        }
        let cleaned = trimmed.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        guard !cleaned.isEmpty else {
            throw WebDAVError.invalidPath
        }
        let base = try effectiveBasePath()
        let combined = base == "/" ? "/\(cleaned)" : "\(base)/\(cleaned)"
        return try validatedURL(forPath: combined)
    }

    public func ensureDirectory(relativePath: String) async throws {
        let (_, normalizedTarget) = try resolveRelativePath(relativePath)
        let base = try effectiveBasePath()
        let baseSegments = base.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let targetSegments = normalizedTarget.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard targetSegments.count > baseSegments.count else { return }

        let relativeSegments = Array(targetSegments.dropFirst(baseSegments.count))
        try await createCollectionChain(baseSegments: baseSegments, appendSegments: relativeSegments)
    }

    private func createCollectionChain(baseSegments: [String], appendSegments: [String]) async throws {
        var accumulated = baseSegments
        for segment in appendSegments {
            accumulated.append(segment)
            let fullPath = "/" + accumulated.joined(separator: "/")
            let (dirURL, _) = try validatedURL(forPath: fullPath, trailingSlash: true)
            var headers: [String: String] = [:]
            if let auth = basicAuthHeader() {
                headers["Authorization"] = auth
            }
            let response = try await httpClient.send(
                HTTPBridgeRequest(
                    url: dirURL,
                    method: "MKCOL",
                    headers: headers,
                    body: nil,
                    timeoutSeconds: 15,
                    followMax: 0
                )
            )
            // 200/201/204 created; 301/405 already exists on standard WebDAV servers (Nextcloud, Alist, Synology, Nginx).
            let acceptable: Set<Int> = [200, 201, 204, 301, 405]
            guard acceptable.contains(response.statusCode) else {
                throw WebDAVError.httpError(
                    statusCode: response.statusCode,
                    detail: String(response.body.prefix(200))
                )
            }
        }
    }

    @discardableResult
    public func uploadFile(
        relativePath: String,
        data: Data,
        contentType: String = "application/json; charset=utf-8"
    ) async throws -> String {
        let (fileURL, normalizedPath) = try resolveRelativePath(relativePath)
        let base = try effectiveBasePath()
        let baseSegments = base.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let fullSegments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if fullSegments.count > baseSegments.count + 1 {
            let parentRelSegments = Array(fullSegments.dropFirst(baseSegments.count).dropLast())
            try await createCollectionChain(baseSegments: baseSegments, appendSegments: parentRelSegments)
        }

        var headers: [String: String] = [
            "Content-Type": contentType
        ]
        if let auth = basicAuthHeader() {
            headers["Authorization"] = auth
        }
        let putRequest = HTTPBridgeRequest(
            url: fileURL,
            method: "PUT",
            headers: headers,
            body: data,
            timeoutSeconds: 25,
            followMax: 0
        )
        var response = try await httpClient.send(putRequest)
        if response.statusCode == 409, fullSegments.count > 1 {
            // Intermediate basePath directory may not exist yet; create full parent chain and retry once.
            try await createCollectionChain(baseSegments: [], appendSegments: Array(fullSegments.dropLast()))
            response = try await httpClient.send(putRequest)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw WebDAVError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
        return normalizedPath
    }

    public func downloadFile(
        relativePath: String,
        maxBytes: Int = WebDAVProvider.maxBackupDownloadBytes
    ) async throws -> Data {
        let effectiveMax = max(1, maxBytes)
        let (fileURL, _) = try resolveRelativePath(relativePath)
        var headers: [String: String] = [:]
        if let auth = basicAuthHeader() {
            headers["Authorization"] = auth
        }
        let response: HTTPBridgeResponse
        do {
            response = try await httpClient.send(
                HTTPBridgeRequest(
                    url: fileURL,
                    method: "GET",
                    headers: headers,
                    body: nil,
                    timeoutSeconds: 25,
                    followMax: 0,
                    maxResponseBytes: effectiveMax
                )
            )
        } catch HTTPBridgeError.responseTooLarge(let limit) {
            throw WebDAVError.fileTooLarge(maxBytes: limit)
        }
        if response.statusCode == 404 {
            throw WebDAVError.notFound
        }
        guard (200..<300).contains(response.statusCode) else {
            throw WebDAVError.httpError(
                statusCode: response.statusCode,
                detail: String(response.body.prefix(200))
            )
        }
        if let lengthStr = response.headers.first(where: { $0.key.lowercased() == "content-length" })?.value,
           let declaredLength = Int(lengthStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           declaredLength > effectiveMax {
            throw WebDAVError.fileTooLarge(maxBytes: effectiveMax)
        }
        let data = response.bodyData
        guard data.count <= effectiveMax else {
            throw WebDAVError.fileTooLarge(maxBytes: effectiveMax)
        }
        return data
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

    private func effectiveBasePath() throws -> String {
        guard Self.isSafePathString(config.baseURL.path), Self.isSafePathString(config.basePath) else {
            throw WebDAVError.invalidPath
        }
        let urlBase = Self.normalizePath(config.baseURL.path)
        let decodedCfg = config.basePath.removingPercentEncoding ?? config.basePath
        let cfgBase = Self.normalizePath(decodedCfg)
        if cfgBase == "/" {
            return urlBase
        }
        if urlBase == "/" || cfgBase == urlBase || cfgBase.hasPrefix(urlBase + "/") {
            return cfgBase
        }
        return Self.normalizePath(urlBase + "/" + cfgBase)
    }

    private func validatedURL(forPath rawPath: String?, trailingSlash: Bool = false) throws -> (URL, String) {
        let scheme = (config.baseURL.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https",
              let host = config.baseURL.host, !host.isEmpty,
              config.baseURL.user == nil, config.baseURL.password == nil else {
            throw WebDAVError.invalidURL
        }

        let normalizedBase = try effectiveBasePath()
        let candidateRaw = (rawPath?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? normalizedBase

        guard Self.isSafePathString(candidateRaw) else {
            throw WebDAVError.invalidPath
        }

        // Preserve logical filenames (e.g., literal "50%20off.mp3") without double-decoding.
        let normalizedCandidate = Self.normalizePath(candidateRaw)
        let basePrefix = normalizedBase == "/" ? "/" : normalizedBase + "/"
        if normalizedBase != "/",
           normalizedCandidate != normalizedBase,
           !normalizedCandidate.hasPrefix(basePrefix) {
            throw WebDAVError.invalidPath
        }

        guard var components = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false) else {
            throw WebDAVError.invalidURL
        }
        components.path = (trailingSlash && normalizedCandidate != "/") ? normalizedCandidate + "/" : normalizedCandidate
        components.query = nil
        components.fragment = nil
        guard let finalURL = components.url else {
            throw WebDAVError.invalidURL
        }
        return (finalURL, normalizedCandidate)
    }

    fileprivate static func decodedPath(fromHref href: String) -> String {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath: String
        if let components = URLComponents(string: trimmed), components.scheme != nil {
            rawPath = components.path
        } else if let schemeRange = trimmed.range(of: "://"),
                  ["http", "https"].contains(trimmed[..<schemeRange.lowerBound].lowercased()) {
            let afterScheme = trimmed[schemeRange.upperBound...]
            if let slashIdx = afterScheme.firstIndex(of: "/") {
                let extracted = String(afterScheme[slashIdx...])
                rawPath = extracted.removingPercentEncoding ?? extracted
            } else {
                rawPath = "/"
            }
        } else {
            rawPath = trimmed.removingPercentEncoding ?? trimmed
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
