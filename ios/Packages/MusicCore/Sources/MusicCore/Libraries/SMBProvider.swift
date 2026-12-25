import Foundation
import Network

// MARK: - HTTP Byte-Range Helper

public struct HTTPByteRange: Equatable, Sendable {
    public let start: Int64
    public let end: Int64

    public var length: Int64 { max(0, end - start + 1) }

    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }

    /// Parses an HTTP `Range: bytes=...` header value against `totalLength`.
    public static func parse(_ headerValue: String, totalLength: Int64) -> HTTPByteRange? {
        guard totalLength > 0 else { return nil }
        let trimmed = headerValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = String(trimmed.dropFirst("bytes=".count))
            .split(separator: ",").first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }

        let startPart = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let endPart = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)

        if startPart.isEmpty {
            // Suffix range: bytes=-500
            guard let suffix = Int64(endPart), suffix > 0 else { return nil }
            let clampedStart = max(0, totalLength - suffix)
            return HTTPByteRange(start: clampedStart, end: totalLength - 1)
        }

        guard let start = Int64(startPart), start >= 0, start < totalLength else {
            return nil
        }

        if endPart.isEmpty {
            return HTTPByteRange(start: start, end: totalLength - 1)
        }

        guard let requestedEnd = Int64(endPart), requestedEnd >= start else {
            return nil
        }
        return HTTPByteRange(start: start, end: min(requestedEnd, totalLength - 1))
    }
}

// MARK: - Embedded Loopback HTTP Streaming Server

/// Loopback-only (`127.0.0.1`) HTTP Range streaming proxy bridging `AVPlayer` to `SMB2Client` chunked `READ`s.
public final class SMBLocalHTTPStreamServer: @unchecked Sendable {
    public struct StreamDescriptor: Sendable {
        public let endpoint: SMB2Endpoint
        public let username: String
        public let password: String
        public let relativePath: String
        public let knownSize: Int64?
        public let fileExtension: String

        public init(
            endpoint: SMB2Endpoint,
            username: String,
            password: String,
            relativePath: String,
            knownSize: Int64?,
            fileExtension: String
        ) {
            self.endpoint = endpoint
            self.username = username
            self.password = password
            self.relativePath = relativePath
            self.knownSize = knownSize
            self.fileExtension = fileExtension
        }
    }

    public static let shared = SMBLocalHTTPStreamServer()

    private let queue = DispatchQueue(label: "com.hjz101.music.smb.httpproxy", attributes: .concurrent)
    private let lock = NSLock()
    private var listener: NWListener?
    private var activePort: UInt16 = 0
    private var streamsByToken: [String: StreamDescriptor] = [:]
    private let maxRegisteredStreams = 64
    private var tokenOrder: [String] = []

    public init() {}

    /// Registers an SMB audio file and returns a local `http://127.0.0.1:<port>/s/<token>.<ext>` URL with HTTP Range support.
    public func registerStream(_ descriptor: StreamDescriptor) async throws -> URL {
        try await ensureStarted()
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let port: UInt16 = lock.withLock {
            streamsByToken[token] = descriptor
            tokenOrder.append(token)
            if tokenOrder.count > maxRegisteredStreams {
                let evicted = tokenOrder.removeFirst()
                streamsByToken.removeValue(forKey: evicted)
            }
            return activePort
        }
        guard port > 0 else {
            throw SMB2Error.connectionFailed("本地 SMB 流媒体代理端口启动失败")
        }
        let ext = descriptor.fileExtension.isEmpty ? "mp3" : descriptor.fileExtension.lowercased()
        guard let url = URL(string: "http://127.0.0.1:\(port)/s/\(token).\(ext)") else {
            throw SMB2Error.invalidEndpoint("无法构造本地代理流地址")
        }
        return url
    }

    public func stop() {
        let existing: NWListener? = lock.withLock {
            let l = listener
            listener = nil
            activePort = 0
            streamsByToken.removeAll()
            tokenOrder.removeAll()
            return l
        }
        existing?.cancel()
    }

    private func ensureStarted() async throws {
        let alreadyRunning = lock.withLock { listener != nil && activePort > 0 }
        if alreadyRunning { return }

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let newListener = try NWListener(using: params)
        newListener.newConnectionHandler = { [weak self] conn in
            self?.handle(connection: conn)
        }

        final class Gate: @unchecked Sendable {
            private let l = NSLock()
            private var done = false
            func fire() -> Bool { l.withLock { if done { return false }; done = true; return true } }
        }
        let gate = Gate()

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard gate.fire() else { return }
                    cont.resume(returning: newListener.port?.rawValue ?? 0)
                case .failed(let error):
                    guard gate.fire() else { return }
                    cont.resume(throwing: SMB2Error.connectionFailed(error.localizedDescription))
                case .cancelled:
                    guard gate.fire() else { return }
                    cont.resume(throwing: SMB2Error.connectionFailed("本地 SMB 代理已停止"))
                default:
                    break
                }
            }
            newListener.start(queue: queue)
        }

        lock.withLock {
            self.listener = newListener
            self.activePort = port
        }
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, !data.isEmpty,
                  let reqText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let lines = reqText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                connection.cancel()
                return
            }
            let parts = requestLine.split(separator: " ").map(String.init)
            guard parts.count >= 2 else {
                connection.cancel()
                return
            }
            let method = parts[0].uppercased()
            let targetPath = parts[1]
            guard method == "GET" || method == "HEAD" else {
                self.sendSimpleStatus(connection, status: "405 Method Not Allowed")
                return
            }

            // Parse token from /s/<token>.<ext>
            let cleanedPath = targetPath.split(separator: "?").first.map(String.init) ?? targetPath
            guard cleanedPath.hasPrefix("/s/") else {
                self.sendSimpleStatus(connection, status: "404 Not Found")
                return
            }
            let filePart = String(cleanedPath.dropFirst("/s/".count))
            let token = filePart.split(separator: ".").first.map(String.init) ?? filePart
            guard let descriptor = self.lock.withLock({ self.streamsByToken[token] }) else {
                self.sendSimpleStatus(connection, status: "404 Not Found")
                return
            }

            var rangeHeader: String?
            for line in lines.dropFirst() {
                if let colonIdx = line.firstIndex(of: ":") {
                    let key = line[..<colonIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if key == "range" {
                        rangeHeader = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                        break
                    }
                }
            }

            Task.detached(priority: .userInitiated) {
                await self.serve(
                    connection: connection,
                    method: method,
                    descriptor: descriptor,
                    rangeHeader: rangeHeader
                )
            }
        }
    }

    private func serve(
        connection: NWConnection,
        method: String,
        descriptor: StreamDescriptor,
        rangeHeader: String?
    ) async {
        let client = SMB2Client(
            endpoint: descriptor.endpoint,
            username: descriptor.username,
            password: descriptor.password,
            timeoutSeconds: 20
        )
        do {
            try await client.connect()
            let opened = try await client.openFile(relativePath: descriptor.relativePath)
            let totalSize = opened.fileSize > 0 ? opened.fileSize : (descriptor.knownSize ?? 0)
            let mime = Self.mimeType(for: descriptor.fileExtension)

            let byteRange: HTTPByteRange
            let statusLine: String
            var extraHeaders = ""

            if let rangeHeader, !rangeHeader.isEmpty {
                guard let parsed = HTTPByteRange.parse(rangeHeader, totalLength: totalSize) else {
                    try? await client.closeFile(fileId: opened.fileId)
                    await client.disconnect()
                    let resp = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(totalSize)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    _ = await sendAsync(connection: connection, data: Data(resp.utf8))
                    connection.cancel()
                    return
                }
                byteRange = parsed
                statusLine = "HTTP/1.1 206 Partial Content"
                extraHeaders = "Content-Range: bytes \(parsed.start)-\(parsed.end)/\(totalSize)\r\n"
            } else {
                byteRange = HTTPByteRange(start: 0, end: max(0, totalSize - 1))
                statusLine = "HTTP/1.1 200 OK"
            }

            let contentLength = totalSize > 0 ? byteRange.length : 0
            let responseHead = "\(statusLine)\r\nContent-Type: \(mime)\r\nAccept-Ranges: bytes\r\n\(extraHeaders)Content-Length: \(contentLength)\r\nConnection: close\r\n\r\n"
            let headSent = await sendAsync(connection: connection, data: Data(responseHead.utf8))
            guard headSent else {
                try? await client.closeFile(fileId: opened.fileId)
                await client.disconnect()
                connection.cancel()
                return
            }

            if method == "GET" && contentLength > 0 {
                let chunkSize = 131_072 // 128 KB chunks for smooth AVPlayer seeking
                var cursor = byteRange.start
                let endInclusive = byteRange.end
                while cursor <= endInclusive {
                    let toRead = Int(min(Int64(chunkSize), endInclusive - cursor + 1))
                    let chunk = try await client.readChunk(
                        fileId: opened.fileId,
                        offset: UInt64(cursor),
                        length: toRead
                    )
                    if chunk.isEmpty { break }
                    let ok = await sendAsync(connection: connection, data: chunk)
                    if !ok { break }
                    cursor += Int64(chunk.count)
                }
            }

            try? await client.closeFile(fileId: opened.fileId)
            await client.disconnect()
            connection.cancel()
        } catch {
            await client.disconnect()
            sendSimpleStatus(connection, status: "502 Bad Gateway")
        }
    }

    private func sendSimpleStatus(_ connection: NWConnection, status: String) {
        let resp = Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        connection.send(content: resp, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendAsync(connection: NWConnection, data: Data) async -> Bool {
        await withCheckedContinuation { cont in
            connection.send(content: data, completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "flac": return "audio/flac"
        case "m4a", "m4b", "mp4", "aac": return "audio/mp4"
        case "wav": return "audio/wav"
        case "aiff", "aif": return "audio/aiff"
        case "ogg", "opus": return "audio/ogg"
        case "alac": return "audio/mp4"
        default: return "audio/mpeg"
        }
    }
}

// MARK: - SMBProvider

/// Native SMB2/3 direct NAS provider conforming to `MusicSourceProvider`.
public final class SMBProvider: MusicSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let secretStore: any SecretStore
    private let streamServer: SMBLocalHTTPStreamServer
    private let lock = NSLock()
    private var indexedTracksByDir: [String: [Track]] = [:]

    public var sourceId: String { config.id }
    public var displayName: String { config.name }
    public var capabilities: SourceCapabilities { [.browse, .search, .resolveMedia] }

    private static let supportedAudioExtensions: Set<String> = LocalLibraryManager.supportedExtensions.union(["m4b"])

    public init(
        config: RemoteSourceConfig,
        secretStore: any SecretStore,
        streamServer: SMBLocalHTTPStreamServer = .shared
    ) {
        self.config = config
        self.secretStore = secretStore
        self.streamServer = streamServer
    }

    public func testConnection() async throws {
        let endpoint = try SMB2Endpoint.parse(baseURL: config.baseURL, basePath: config.basePath)
        let client = makeClient(endpoint: endpoint)
        defer { Task { await client.disconnect() } }
        try await client.connect()
        _ = try await client.listDirectory(relativePath: endpoint.baseSubpath)
    }

    public func browse(path: String?) async throws -> [BrowseItem] {
        let endpoint = try SMB2Endpoint.parse(baseURL: config.baseURL, basePath: config.basePath)
        let targetRel = try resolveRelativeDirectoryPath(path, endpoint: endpoint)
        let client = makeClient(endpoint: endpoint)
        defer { Task { await client.disconnect() } }
        try await client.connect()
        let entries = try await client.listDirectory(relativePath: targetRel)

        var directories: [BrowseItem] = []
        var tracks: [Track] = []

        for entry in entries {
            // Skip macOS AppleDouble / hidden metadata files
            if entry.name.hasPrefix("._") || entry.name == ".DS_Store" || entry.name == "Thumbs.db" {
                continue
            }
            let childPath = targetRel.isEmpty ? entry.name : "\(targetRel)/\(entry.name)"
            if entry.isDirectory {
                directories.append(
                    .directory(
                        id: "\(config.id)::\(childPath)",
                        name: entry.name,
                        path: childPath
                    )
                )
            } else {
                let ext = (entry.name as NSString).pathExtension.lowercased()
                guard Self.supportedAudioExtensions.contains(ext) else { continue }
                let title = (entry.name as NSString).deletingPathExtension
                let parentFolder = targetRel.split(separator: "/").last.map(String.init) ?? endpoint.share
                let track = Track(
                    id: childPath,
                    sourceId: config.id,
                    sourceKind: .webdav,
                    platformCode: nil,
                    title: title.isEmpty ? entry.name : title,
                    artist: parentFolder.isEmpty ? config.name : parentFolder,
                    album: parentFolder == endpoint.share ? nil : parentFolder,
                    artworkURL: nil,
                    duration: nil,
                    rawPayload: [
                        "smbPath": .string(childPath),
                        "serverKind": .string(RemoteSourceKind.smb.rawValue),
                        "contentLength": .number(Double(entry.size))
                    ]
                )
                tracks.append(track)
            }
        }

        directories.sort {
            guard case .directory(_, let a, _) = $0, case .directory(_, let b, _) = $1 else { return false }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        tracks.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        lock.withLock {
            indexedTracksByDir[targetRel] = tracks
        }

        return directories + tracks.map { .track($0) }
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, page <= 1 else {
            return SearchPage(tracks: [], isEnd: true)
        }

        var cached = lock.withLock { indexedTracksByDir.values.flatMap { $0 } }
        if cached.isEmpty {
            // Seed index with root + first-level subdirectories on first search
            let rootItems = try await browse(path: nil)
            let subDirs = rootItems.compactMap { item -> String? in
                if case .directory(_, _, let p) = item { return p }
                return nil
            }.prefix(8)
            for dir in subDirs {
                _ = try? await browse(path: dir)
            }
            cached = lock.withLock { indexedTracksByDir.values.flatMap { $0 } }
        }

        let needle = trimmed.lowercased()
        let matched = cached.filter { track in
            track.title.lowercased().contains(needle)
                || track.artist.lowercased().contains(needle)
                || (track.album?.lowercased().contains(needle) ?? false)
                || track.id.lowercased().contains(needle)
        }
        return SearchPage(tracks: matched, isEnd: true)
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        nil
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        let endpoint = try SMB2Endpoint.parse(baseURL: config.baseURL, basePath: config.basePath)
        let rawPath = track.rawPayload?["smbPath"]?.stringValue ?? track.id
        let relPath = try resolveRelativeFilePath(rawPath, endpoint: endpoint)
        let ext = (relPath as NSString).pathExtension.lowercased()

        let knownSize: Int64? = {
            if case .number(let n)? = track.rawPayload?["contentLength"] {
                return Int64(n)
            }
            return nil
        }()

        let password = currentPassword()
        let proxyURL = try await streamServer.registerStream(
            SMBLocalHTTPStreamServer.StreamDescriptor(
                endpoint: endpoint,
                username: config.username,
                password: password,
                relativePath: relPath,
                knownSize: knownSize,
                fileExtension: ext
            )
        )

        let inferredQuality: AudioQuality = ["flac", "alac", "wav", "aiff", "aif"].contains(ext) ? .flac : .q320k
        return ResolvedMediaSource(
            url: proxyURL,
            headers: [:],
            quality: inferredQuality,
            contentLength: knownSize,
            isLocalFile: false,
            resolverId: "smb.\(config.id)"
        )
    }

    /// Convenience alias matching callers expecting `resolveStream(for:preferredQuality:)`.
    public func resolveStream(for track: Track, preferredQuality: AudioQuality) async throws -> ResolvedMediaSource {
        try await resolveMedia(track: track, quality: preferredQuality)
    }

    // MARK: - Helpers

    private func currentPassword() -> String {
        (try? secretStore.get(forKey: "remote.\(config.id).password")) ?? ""
    }

    private func makeClient(endpoint: SMB2Endpoint) -> SMB2Client {
        SMB2Client(
            endpoint: endpoint,
            username: config.username,
            password: currentPassword()
        )
    }

    private func resolveRelativeDirectoryPath(_ rawPath: String?, endpoint: SMB2Endpoint) throws -> String {
        guard let rawPath else { return endpoint.baseSubpath }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" {
            return endpoint.baseSubpath
        }
        guard WebDAVProvider.isSafePathString(trimmed) else {
            throw SMB2Error.invalidPath
        }
        let cleaned = trimmed.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        if !endpoint.baseSubpath.isEmpty,
           cleaned != endpoint.baseSubpath,
           !cleaned.hasPrefix(endpoint.baseSubpath + "/") {
            throw SMB2Error.invalidPath
        }
        return cleaned
    }

    private func resolveRelativeFilePath(_ rawPath: String, endpoint: SMB2Endpoint) throws -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, WebDAVProvider.isSafePathString(trimmed) else {
            throw SMB2Error.invalidPath
        }
        let cleaned = trimmed.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        guard !cleaned.isEmpty else { throw SMB2Error.invalidPath }
        if !endpoint.baseSubpath.isEmpty,
           cleaned != endpoint.baseSubpath,
           !cleaned.hasPrefix(endpoint.baseSubpath + "/") {
            throw SMB2Error.invalidPath
        }
        return cleaned
    }
}
