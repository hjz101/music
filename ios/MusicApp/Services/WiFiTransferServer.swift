import Darwin
import Foundation
import MusicCore
import Network
import Observation
import Security

struct WiFiTransferLogItem: Identifiable, Sendable {
    let id = UUID()
    let timestamp: Date
    let fileName: String
    let succeeded: Bool
    let message: String
}

/// Lightweight local-network-only HTTP upload server powered by `Network.framework` (`NWListener`).
/// Streams uploaded payloads directly to disk with DNS-rebinding defense, PIN rate-limiting, and idle watchdogs.
@Observable
@MainActor
final class WiFiTransferServer {
    private(set) var isRunning = false
    private(set) var boundPort: UInt16?
    private(set) var pinCode: String = ""
    private(set) var lanAddress: String?
    private(set) var statusError: String?
    private(set) var logs: [WiFiTransferLogItem] = []
    var allowPluginScripts: Bool = false {
        didSet { configBox.updateAllowPlugins(allowPluginScripts) }
    }

    var serverURLString: String? {
        guard isRunning, let host = lanAddress, let port = boundPort else { return nil }
        return "http://\(host):\(port)"
    }

    private let preferredPort: UInt16 = 8088
    private let queue = DispatchQueue(label: "com.hjz101.music.wifi-transfer", qos: .userInitiated)
    private let configBox = ServerConfigBox()
    private var listener: NWListener?
    private var didFallbackToEphemeralPort = false
    private var serverGeneration: UInt64 = 0
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private weak var environment: AppEnvironment?

    private enum PinCheckResult {
        case valid
        case invalid
        case locked(retryAfterSeconds: Int)
        case rotatedAndLocked(retryAfterSeconds: Int)
    }

    private final class ServerConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pin: String = ""
        private var allowPlugins: Bool = false
        private var port: UInt16?
        private var consecutiveFailures: Int = 0
        private var lockedUntil: Date?

        func update(pin: String, allowPlugins: Bool) {
            lock.withLock {
                self.pin = pin
                self.allowPlugins = allowPlugins
                self.consecutiveFailures = 0
                self.lockedUntil = nil
            }
        }

        func updateAllowPlugins(_ allow: Bool) {
            lock.withLock { self.allowPlugins = allow }
        }

        func updatePort(_ port: UInt16?) {
            lock.withLock { self.port = port }
        }

        func snapshot() -> (pin: String, allowPlugins: Bool, port: UInt16?) {
            lock.withLock { (pin, allowPlugins, port) }
        }

        func verifyPin(_ candidate: String?) -> PinCheckResult {
            lock.withLock {
                let now = Date()
                if let lockedUntil, lockedUntil > now {
                    let remaining = max(1, Int(ceil(lockedUntil.timeIntervalSince(now))))
                    return .locked(retryAfterSeconds: remaining)
                }
                if let candidate, WiFiTransferPolicy.constantTimeEquals(candidate, pin) {
                    consecutiveFailures = 0
                    lockedUntil = nil
                    return .valid
                }
                consecutiveFailures += 1
                if consecutiveFailures >= 10 {
                    consecutiveFailures = 0
                    lockedUntil = now.addingTimeInterval(30)
                    return .rotatedAndLocked(retryAfterSeconds: 30)
                }
                if consecutiveFailures >= 5 {
                    lockedUntil = now.addingTimeInterval(30)
                    return .locked(retryAfterSeconds: 30)
                }
                return .invalid
            }
        }
    }

    /// Queue-confined mutable state for a single HTTP connection (eliminates non-Sendable `FileHandle` capture races).
    private final class UploadConnectionContext: @unchecked Sendable {
        private let lock = NSLock()
        private var lastActivityAt: Date = Date()
        private var completed = false
        var headerBuffer = Data()
        var fileHandle: FileHandle?
        var tempURL: URL?
        var safeName: String = ""
        var uploadKind: WiFiUploadKind?
        var receivedBytes: Int64 = 0
        var expectedBytes: Int64 = 0

        func touch() {
            lock.withLock { lastActivityAt = Date() }
        }

        func idleSeconds(now: Date = Date()) -> TimeInterval {
            lock.withLock { now.timeIntervalSince(lastActivityAt) }
        }

        func markCompleted() -> Bool {
            lock.withLock {
                if completed { return false }
                completed = true
                return true
            }
        }

        var isCompleted: Bool {
            lock.withLock { completed }
        }

        func closeAndDeleteTemp() {
            try? fileHandle?.close()
            fileHandle = nil
            if let url = tempURL {
                try? FileManager.default.removeItem(at: url)
                tempURL = nil
            }
        }

        func takeTempURLAfterClose() -> URL? {
            try? fileHandle?.close()
            fileHandle = nil
            let url = tempURL
            tempURL = nil
            return url
        }
    }

    func start(environment: AppEnvironment) {
        stop()
        self.environment = environment
        didFallbackToEphemeralPort = false
        statusError = nil
        regeneratePIN()
        lanAddress = Self.resolveWiFiIPv4Address()
        startListener(port: NWEndpoint.Port(rawValue: preferredPort))
    }

    func stop() {
        serverGeneration &+= 1
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        for conn in activeConnections.values {
            conn.cancel()
        }
        activeConnections.removeAll()
        isRunning = false
        boundPort = nil
        configBox.updatePort(nil)
    }

    func regeneratePIN() {
        var bytes = [UInt8](repeating: 0, count: 4)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let rawValue: UInt32
        if status == errSecSuccess {
            rawValue = bytes.withUnsafeBytes { $0.load(as: UInt32.self) }
        } else {
            rawValue = UInt32.random(in: 0...UInt32.max)
        }
        let next = String(format: "%06d", Int(rawValue % 1_000_000))
        pinCode = next
        configBox.update(pin: next, allowPlugins: allowPluginScripts)
    }

    func refreshAddress() {
        lanAddress = Self.resolveWiFiIPv4Address()
    }

    // MARK: - Listener Setup

    private func startListener(port: NWEndpoint.Port?) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true

        do {
            let created = try NWListener(using: params, on: port ?? .any)
            attachListener(created)
        } catch {
            if !didFallbackToEphemeralPort && port != nil {
                didFallbackToEphemeralPort = true
                startListener(port: nil)
            } else {
                statusError = "无法启动局域网服务：\(error.localizedDescription)"
            }
        }
    }

    private func attachListener(_ created: NWListener) {
        let generation = serverGeneration
        listener = created
        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.serverGeneration == generation else { return }
                switch state {
                case .ready:
                    let actualPort = created.port?.rawValue
                    self.boundPort = actualPort
                    self.configBox.updatePort(actualPort)
                    self.lanAddress = Self.resolveWiFiIPv4Address()
                    self.isRunning = true
                    self.statusError = nil
                case .waiting(let error):
                    self.statusError = "等待本地网络权限或 Wi-Fi 就绪：\(error.localizedDescription)"
                case .failed(let error):
                    if !self.isRunning && !self.didFallbackToEphemeralPort {
                        self.didFallbackToEphemeralPort = true
                        created.stateUpdateHandler = nil
                        created.newConnectionHandler = nil
                        created.cancel()
                        self.listener = nil
                        self.startListener(port: nil)
                    } else {
                        self.statusError = "服务启动失败：\(error.localizedDescription)"
                        self.stop()
                    }
                case .cancelled:
                    self.isRunning = false
                    self.boundPort = nil
                    self.configBox.updatePort(nil)
                default:
                    break
                }
            }
        }
        created.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.serverGeneration == generation else {
                    connection.cancel()
                    return
                }
                self.accept(connection, generation: generation)
            }
        }
        created.start(queue: queue)
    }

    private func accept(_ connection: NWConnection, generation: UInt64) {
        // Fail closed: require an explicit private LAN / loopback hostPort peer.
        guard case .hostPort(let host, _) = connection.endpoint,
              WiFiTransferPolicy.isPrivateLANHost("\(host)") else {
            connection.cancel()
            return
        }

        // Never send on an unstarted `.setup` connection when at capacity.
        guard activeConnections.count < 4 else {
            connection.cancel()
            return
        }

        let connId = ObjectIdentifier(connection)
        let ctx = UploadConnectionContext()
        activeConnections[connId] = connection

        let watchdogTask = Task { [weak self, weak connection] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                if ctx.isCompleted { return }
                if ctx.idleSeconds() >= 20.0 {
                    let timedOutConn = connection
                    self?.queue.async {
                        ctx.closeAndDeleteTemp()
                        timedOutConn?.cancel()
                    }
                    return
                }
            }
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                _ = ctx.markCompleted()
                watchdogTask.cancel()
                self?.queue.async {
                    ctx.closeAndDeleteTemp()
                }
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connId)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHeaders(on: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
    }

    // MARK: - HTTP Request Streaming

    private nonisolated func receiveHeaders(
        on connection: NWConnection,
        ctx: UploadConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                ctx.closeAndDeleteTemp()
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                ctx.closeAndDeleteTemp()
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if let data, !data.isEmpty {
                ctx.touch()
                ctx.headerBuffer.append(data)
            }
            if let head = WiFiHTTPRequestHead.parse(from: ctx.headerBuffer) {
                let trailingBody = ctx.headerBuffer.subdata(in: head.bodyOffset..<ctx.headerBuffer.endIndex)
                ctx.headerBuffer = Data()
                self.routeRequest(
                    head: head,
                    initialBody: trailingBody,
                    connection: connection,
                    ctx: ctx,
                    generation: generation,
                    watchdogTask: watchdogTask
                )
                return
            }
            if ctx.headerBuffer.count > WiFiTransferPolicy.maxHeaderBytes || isComplete {
                self.sendAndClose(
                    connection,
                    ctx: ctx,
                    watchdogTask: watchdogTask,
                    data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "无效的 HTTP 请求头")
                )
                return
            }
            self.receiveHeaders(on: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
        }
    }

    private nonisolated func routeRequest(
        head: WiFiHTTPRequestHead,
        initialBody: Data,
        connection: NWConnection,
        ctx: UploadConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        let cfg = configBox.snapshot()

        // Defense against DNS rebinding & cross-site CSRF.
        guard WiFiTransferPolicy.isAllowedHostHeader(head.headers["host"], expectedPort: cfg.port),
              WiFiTransferPolicy.isAllowedOriginAndFetchSite(
                  origin: head.headers["origin"],
                  secFetchSite: head.headers["sec-fetch-site"]
              ) else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 403, reason: "Forbidden", ok: false, message: "已拒绝非局域网 Host 或跨站请求")
            )
            return
        }

        guard !head.hasTransferEncoding, !head.hasDuplicateContentLength else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "不支持分块编码或重复的 Content-Length")
            )
            return
        }

        if head.method == "GET" && (head.path == "/" || head.path == "/index.html") {
            let html = WiFiHTTPResponseBuilder.uploadPageHTML(allowPluginScripts: cfg.allowPlugins)
            sendAndClose(connection, ctx: ctx, watchdogTask: watchdogTask, data: html)
            return
        }

        guard head.method == "POST" && head.path == "/upload" else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 404, reason: "Not Found", ok: false, message: "接口不存在")
            )
            return
        }

        switch configBox.verifyPin(head.transferPin) {
        case .valid:
            break
        case .invalid:
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 401, reason: "Unauthorized", ok: false, message: "PIN 码错误，请核对手机端 6 位 PIN 码")
            )
            return
        case .locked(let retry):
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(
                    status: 429,
                    reason: "Too Many Requests",
                    ok: false,
                    message: "PIN 码连续错误次数过多，请 \(retry) 秒后再试",
                    extraHeaders: [("Retry-After", "\(retry)")]
                )
            )
            return
        case .rotatedAndLocked(let retry):
            Task { @MainActor [weak self] in
                guard let self, self.serverGeneration == generation else { return }
                self.regeneratePIN()
            }
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(
                    status: 429,
                    reason: "Too Many Requests",
                    ok: false,
                    message: "PIN 码错误过多，手机端已自动刷新新 PIN 码，请 \(retry) 秒后再试",
                    extraHeaders: [("Retry-After", "\(retry)")]
                )
            )
            return
        }

        guard let rawName = head.decodedFileName,
              let safeName = WiFiTransferPolicy.sanitizeFileName(rawName),
              let kind = WiFiTransferPolicy.classifyUpload(fileName: safeName, allowPluginScripts: cfg.allowPlugins) else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 415, reason: "Unsupported Media Type", ok: false, message: "不支持的文件类型（或未开启 .js 插件接收开关）")
            )
            return
        }

        guard head.hasContentLengthHeader else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 411, reason: "Length Required", ok: false, message: "缺少 Content-Length 请求头")
            )
            return
        }

        guard let expectedLength = head.contentLength, expectedLength > 0 else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "上传文件不能为空")
            )
            return
        }

        guard expectedLength <= kind.maxAllowedBytes else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 413, reason: "Payload Too Large", ok: false, message: "文件超过大小上限")
            )
            return
        }

        // Fixed-length temp filename avoids POSIX NAME_MAX (255 bytes) overflow on long CJK filenames.
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifi-upload-\(UUID().uuidString).part")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil) else {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "无法创建临时存储文件")
            )
            return
        }
        guard let handle = try? FileHandle(forWritingTo: tempURL) else {
            try? FileManager.default.removeItem(at: tempURL)
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "无法打开临时存储文件")
            )
            return
        }

        ctx.tempURL = tempURL
        ctx.fileHandle = handle
        ctx.safeName = safeName
        ctx.uploadKind = kind
        ctx.expectedBytes = expectedLength
        ctx.receivedBytes = 0

        let initialSlice = initialBody.count > Int(expectedLength)
            ? initialBody.prefix(Int(expectedLength))
            : initialBody
        if !initialSlice.isEmpty {
            do {
                try handle.write(contentsOf: initialSlice)
                ctx.receivedBytes = Int64(initialSlice.count)
                ctx.touch()
            } catch {
                ctx.closeAndDeleteTemp()
                sendAndClose(
                    connection,
                    ctx: ctx,
                    watchdogTask: watchdogTask,
                    data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "写入临时文件失败")
                )
                return
            }
        }

        if ctx.receivedBytes >= expectedLength {
            finalizeUpload(connection: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            return
        }

        streamBody(on: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
    }

    private nonisolated func streamBody(
        on connection: NWConnection,
        ctx: UploadConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        let remaining = ctx.expectedBytes - ctx.receivedBytes
        let chunkLimit = Int(min(Int64(64 * 1024), max(1, remaining)))
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunkLimit) { [weak self] data, _, isComplete, error in
            guard let self else {
                ctx.closeAndDeleteTemp()
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                ctx.closeAndDeleteTemp()
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if let data, !data.isEmpty {
                ctx.touch()
                let rem = ctx.expectedBytes - ctx.receivedBytes
                let toWrite = Int64(data.count) > rem ? data.prefix(Int(rem)) : data
                do {
                    try ctx.fileHandle?.write(contentsOf: toWrite)
                    ctx.receivedBytes += Int64(toWrite.count)
                } catch {
                    ctx.closeAndDeleteTemp()
                    self.sendAndClose(
                        connection,
                        ctx: ctx,
                        watchdogTask: watchdogTask,
                        data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "磁盘写入失败")
                    )
                    return
                }
            }

            if ctx.receivedBytes >= ctx.expectedBytes {
                self.finalizeUpload(connection: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            } else if isComplete {
                ctx.closeAndDeleteTemp()
                self.sendAndClose(
                    connection,
                    ctx: ctx,
                    watchdogTask: watchdogTask,
                    data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "上传数据不完整")
                )
            } else {
                self.streamBody(on: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            }
        }
    }

    private nonisolated func finalizeUpload(
        connection: NWConnection,
        ctx: UploadConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        guard let tempURL = ctx.takeTempURLAfterClose(),
              let kind = ctx.uploadKind else {
            ctx.closeAndDeleteTemp()
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "上传上下文状态异常")
            )
            return
        }
        let safeName = ctx.safeName
        watchdogTask.cancel()

        Task { @MainActor [weak self] in
            guard let self,
                  self.serverGeneration == generation,
                  self.isRunning,
                  let env = self.environment else {
                try? FileManager.default.removeItem(at: tempURL)
                connection.cancel()
                return
            }
            let result = await self.importUploadedFile(tempURL: tempURL, safeName: safeName, kind: kind, env: env)
            guard self.serverGeneration == generation else {
                connection.cancel()
                return
            }
            self.logs.insert(
                WiFiTransferLogItem(timestamp: Date(), fileName: safeName, succeeded: result.ok, message: result.message),
                at: 0
            )
            if self.logs.count > 50 {
                self.logs.removeLast(self.logs.count - 50)
            }
            let response = WiFiHTTPResponseBuilder.json(
                status: result.ok ? 200 : 422,
                reason: result.ok ? "OK" : "Unprocessable Entity",
                ok: result.ok,
                message: result.message
            )
            self.sendAndClose(connection, ctx: ctx, watchdogTask: watchdogTask, data: response)
        }
    }

    private func importUploadedFile(
        tempURL: URL,
        safeName: String,
        kind: WiFiUploadKind,
        env: AppEnvironment
    ) async -> (ok: Bool, message: String) {
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let importsDir = supportDir.appendingPathComponent("WiFiImports", isDirectory: true)

        switch kind {
        case .audio:
            // Preserve the clean original filename inside a per-upload subdirectory so embedded/inferred tags stay clean.
            let batchDir = importsDir.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
            let destURL = batchDir.appendingPathComponent(safeName)
            do {
                try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: tempURL, to: destURL)
                let track = try await env.localLibraryManager.importFile(url: destURL)
                return (true, "已导入本地曲库：\(track.title)")
            } catch {
                try? FileManager.default.removeItem(at: destURL)
                try? FileManager.default.removeItem(at: batchDir)
                return (false, "音频导入失败：\(LogRedactor.redact(error.localizedDescription))")
            }

        case .lyric:
            do {
                let candidateTracks = env.localLibraryManager.allTracks + env.libraryStore.favorites
                if let matched = Self.matchLyricTrack(fileName: safeName, in: candidateTracks) {
                    _ = try env.lyricOverrideStore.saveLyric(fromFileURL: tempURL, for: matched)
                    if env.playerService.currentTrack?.id == matched.id,
                       env.playerService.currentTrack?.sourceId == matched.sourceId {
                        env.playerService.reloadCurrentLyrics()
                    }
                    return (true, "已关联歌词至《\(matched.title)》")
                } else {
                    let lyricsDir = importsDir.appendingPathComponent("Lyrics", isDirectory: true)
                    try FileManager.default.createDirectory(at: lyricsDir, withIntermediateDirectories: true)
                    let dest = lyricsDir.appendingPathComponent(safeName)
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try? FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.moveItem(at: tempURL, to: dest)
                    return (true, "已保存歌词文件（未自动匹配曲目，可在播放页手动关联）")
                }
            } catch {
                return (false, "歌词解析失败：\(LogRedactor.redact(error.localizedDescription))")
            }

        case .pluginScript:
            guard allowPluginScripts else {
                return (false, "未允许接收 .js 插件")
            }
            do {
                let data = try Data(contentsOf: tempURL)
                guard let code = String(data: data, encoding: .utf8), !code.isEmpty else {
                    return (false, "插件文件必须是 UTF-8 文本")
                }
                let record = try await env.pluginManager.importPlugin(code: code, sourceURL: nil)
                return (true, "已安装音源插件：\(record.name)")
            } catch {
                return (false, "插件安装失败：\(LogRedactor.redact(error.localizedDescription))")
            }
        }
    }

    /// Two-pass conservative lyric matching: exact normalized title/parsed-title first,
    /// falling back to substring match only for titles with >= 4 normalized characters.
    static func matchLyricTrack(fileName: String, in tracks: [Track]) -> Track? {
        let stem = (fileName as NSString).deletingPathExtension
        let normalizedStem = TrackNormalization.normalizeTitle(stem)
        let parsed = FilenameMetadataParser.parse(filename: fileName)
        let parsedTitle = parsed.map { TrackNormalization.normalizeTitle($0.title) } ?? ""
        let parsedArtist = parsed?.artist.map(TrackNormalization.normalizePrimaryArtist) ?? ""

        // Pass 1: exact title (+ artist preference if filename includes artist)
        if !parsedTitle.isEmpty, !parsedArtist.isEmpty,
           let exactWithArtist = tracks.first(where: { track in
               TrackNormalization.normalizeTitle(track.title) == parsedTitle
                   && TrackNormalization.normalizePrimaryArtist(track.artist) == parsedArtist
           }) {
            return exactWithArtist
        }
        if let exact = tracks.first(where: { track in
            let normTitle = TrackNormalization.normalizeTitle(track.title)
            guard !normTitle.isEmpty else { return false }
            return normTitle == normalizedStem || (!parsedTitle.isEmpty && normTitle == parsedTitle)
        }) {
            return exact
        }

        // Pass 2: long-title substring fallback (>= 4 chars prevents 1-2 char title hijacking)
        return tracks.first(where: { track in
            let normTitle = TrackNormalization.normalizeTitle(track.title)
            return normTitle.count >= 4 && normalizedStem.contains(normTitle)
        })
    }

    private nonisolated func sendAndClose(
        _ connection: NWConnection,
        ctx: UploadConnectionContext,
        watchdogTask: Task<Void, Never>,
        data: Data
    ) {
        _ = ctx.markCompleted()
        watchdogTask.cancel()
        let sendDeadline = Task { [weak connection] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            connection?.cancel()
        }
        connection.send(content: data, completion: .contentProcessed { _ in
            sendDeadline.cancel()
            connection.cancel()
        })
    }

    // MARK: - Local Wi-Fi IPv4 Resolution

    private static func resolveWiFiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallbackAddress: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = hostname.withUnsafeBufferPointer { buf -> String in
                        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                        return String(decoding: bytes, as: UTF8.self)
                    }
                    if WiFiTransferPolicy.isPrivateLANHost(ip) {
                        if name == "en0" {
                            return ip
                        }
                        if fallbackAddress == nil {
                            fallbackAddress = ip
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return fallbackAddress
    }
}
