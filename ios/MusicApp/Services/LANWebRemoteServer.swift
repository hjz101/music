import Darwin
import Foundation
import MusicCore
import Network
import Observation
import Security

/// Local-network HTTP server powering a desktop/mobile browser remote control and big-screen synced lyrics viewer.
/// Reuses `Network.NWListener` and `WiFiTransferPolicy` DNS-rebinding/CSRF hardening with optional 4-digit PIN auth.
@Observable
@MainActor
final class LANWebRemoteServer {
    static let shared = LANWebRemoteServer()

    private(set) var isRunning = false
    private(set) var boundPort: UInt16?
    private(set) var lanAddress: String?
    private(set) var statusError: String?
    private(set) var pinCode: String = ""
    private(set) var lastClientActivityAt: Date?
    private(set) var handledRequestCount: Int = 0
    private(set) var lastRemoteCommandDescription: String?

    var requirePIN: Bool = false {
        didSet { configBox.updateRequirePIN(requirePIN) }
    }

    var serverURLString: String? {
        guard isRunning, let host = lanAddress, let port = boundPort else { return nil }
        return "http://\(host):\(port)"
    }

    private let preferredPort: UInt16 = 8099
    private nonisolated static let maxControlBodyBytes: Int64 = 16 * 1024
    private let queue = DispatchQueue(label: "com.hjz101.music.lan-web-remote", qos: .userInitiated)
    private let configBox = RemoteConfigBox()
    private var listener: NWListener?
    private var didFallbackToEphemeralPort = false
    private var serverGeneration: UInt64 = 0
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private weak var environment: AppEnvironment?

    private enum PinCheckResult {
        case valid
        case invalid
        case locked(retryAfterSeconds: Int)
    }

    private final class RemoteConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pin: String = "0000"
        private var requirePIN: Bool = false
        private var port: UInt16?
        private var consecutiveFailures: Int = 0
        private var lockedUntil: Date?

        func update(pin: String, requirePIN: Bool) {
            lock.withLock {
                self.pin = pin
                self.requirePIN = requirePIN
                self.consecutiveFailures = 0
                self.lockedUntil = nil
            }
        }

        func updateRequirePIN(_ enabled: Bool) {
            lock.withLock {
                self.requirePIN = enabled
                self.consecutiveFailures = 0
                self.lockedUntil = nil
            }
        }

        func updatePort(_ port: UInt16?) {
            lock.withLock { self.port = port }
        }

        func snapshot() -> (pin: String, requirePIN: Bool, port: UInt16?) {
            lock.withLock { (pin, requirePIN, port) }
        }

        func verifyPin(_ candidate: String?) -> PinCheckResult {
            lock.withLock {
                guard requirePIN else { return .valid }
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
                if consecutiveFailures >= 5 {
                    lockedUntil = now.addingTimeInterval(30)
                    consecutiveFailures = 0
                    return .locked(retryAfterSeconds: 30)
                }
                return .invalid
            }
        }
    }

    private final class RemoteConnectionContext: @unchecked Sendable {
        private let lock = NSLock()
        private var lastActivityAt = Date()
        private var completed = false
        var headerBuffer = Data()
        var bodyBuffer = Data()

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
    }

    init() {
        regeneratePIN()
    }

    func start(environment: AppEnvironment) {
        stop()
        self.environment = environment
        didFallbackToEphemeralPort = false
        statusError = nil
        if pinCode.count != 4 {
            regeneratePIN()
        } else {
            configBox.update(pin: pinCode, requirePIN: requirePIN)
        }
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
        let next = String(format: "%04d", Int(rawValue % 10_000))
        pinCode = next
        configBox.update(pin: next, requirePIN: requirePIN)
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
                statusError = "无法启动局域网遥控服务：\(error.localizedDescription)"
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
        guard case .hostPort(let host, _) = connection.endpoint,
              WiFiTransferPolicy.isPrivateLANHost("\(host)") else {
            connection.cancel()
            return
        }
        guard activeConnections.count < 12 else {
            connection.cancel()
            return
        }

        let connId = ObjectIdentifier(connection)
        let ctx = RemoteConnectionContext()
        activeConnections[connId] = connection

        let watchdogTask = Task { [weak self, weak connection] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                if ctx.isCompleted { return }
                if ctx.idleSeconds() >= 15.0 {
                    let timedOut = connection
                    self?.queue.async {
                        timedOut?.cancel()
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

    // MARK: - HTTP Request Handling

    private nonisolated func receiveHeaders(
        on connection: NWConnection,
        ctx: RemoteConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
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
        ctx: RemoteConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        let cfg = configBox.snapshot()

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

        if head.hasTransferEncoding || head.hasDuplicateContentLength {
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "不支持分块编码或重复的 Content-Length")
            )
            return
        }

        if head.method == "GET" && (head.path == "/" || head.path == "/index.html") {
            let html = Data(Self.embeddedWebAppHTML(requirePIN: cfg.requirePIN).utf8)
            let response = WiFiHTTPResponseBuilder.make(
                status: 200,
                reason: "OK",
                contentType: "text/html; charset=utf-8",
                body: html
            )
            sendAndClose(connection, ctx: ctx, watchdogTask: watchdogTask, data: response)
            return
        }

        // Authenticate API routes when PIN protection is enabled.
        let providedPin = head.headers["x-remote-pin"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch configBox.verifyPin(providedPin) {
        case .valid:
            break
        case .invalid:
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: Self.jsonPayloadResponse(
                    status: 401,
                    reason: "Unauthorized",
                    object: ["ok": false, "requiresPin": true, "message": "PIN 码错误，请输入手机端 4 位数字 PIN"]
                )
            )
            return
        case .locked(let retryAfter):
            sendAndClose(
                connection,
                ctx: ctx,
                watchdogTask: watchdogTask,
                data: Self.jsonPayloadResponse(
                    status: 429,
                    reason: "Too Many Requests",
                    object: ["ok": false, "requiresPin": true, "message": "尝试次数过多，请 \(retryAfter) 秒后重试"],
                    extraHeaders: [("Retry-After", "\(retryAfter)")]
                )
            )
            return
        }

        if head.method == "GET" && head.path == "/api/state" {
            Task { @MainActor [weak self] in
                guard let self, self.serverGeneration == generation else {
                    connection.cancel()
                    return
                }
                self.lastClientActivityAt = Date()
                self.handledRequestCount += 1
                let body = self.buildStatePayloadData()
                let response = WiFiHTTPResponseBuilder.make(
                    status: 200,
                    reason: "OK",
                    contentType: "application/json; charset=utf-8",
                    body: body
                )
                self.queue.async {
                    self.sendAndClose(connection, ctx: ctx, watchdogTask: watchdogTask, data: response)
                }
            }
            return
        }

        if head.method == "POST" && head.path == "/api/control" {
            let expectedLength = head.contentLength ?? Int64(initialBody.count)
            guard expectedLength >= 0, expectedLength <= Self.maxControlBodyBytes else {
                sendAndClose(
                    connection,
                    ctx: ctx,
                    watchdogTask: watchdogTask,
                    data: WiFiHTTPResponseBuilder.json(status: 413, reason: "Payload Too Large", ok: false, message: "指令体过大")
                )
                return
            }
            ctx.bodyBuffer = initialBody
            receiveControlBody(
                expectedLength: Int(expectedLength),
                connection: connection,
                ctx: ctx,
                generation: generation,
                watchdogTask: watchdogTask
            )
            return
        }

        sendAndClose(
            connection,
            ctx: ctx,
            watchdogTask: watchdogTask,
            data: WiFiHTTPResponseBuilder.json(status: 404, reason: "Not Found", ok: false, message: "接口不存在")
        )
    }

    private nonisolated func receiveControlBody(
        expectedLength: Int,
        connection: NWConnection,
        ctx: RemoteConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        if ctx.bodyBuffer.count >= expectedLength {
            let body = ctx.bodyBuffer.prefix(expectedLength)
            handleControlBody(Data(body), connection: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            return
        }
        let remaining = expectedLength - ctx.bodyBuffer.count
        connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 16 * 1024)) { [weak self] data, _, isComplete, error in
            guard let self else {
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                watchdogTask.cancel()
                connection.cancel()
                return
            }
            if let data, !data.isEmpty {
                ctx.touch()
                ctx.bodyBuffer.append(data)
            }
            if ctx.bodyBuffer.count >= expectedLength || isComplete {
                let body = ctx.bodyBuffer.prefix(expectedLength)
                self.handleControlBody(Data(body), connection: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            } else {
                self.receiveControlBody(expectedLength: expectedLength, connection: connection, ctx: ctx, generation: generation, watchdogTask: watchdogTask)
            }
        }
    }

    private nonisolated func handleControlBody(
        _ body: Data,
        connection: NWConnection,
        ctx: RemoteConnectionContext,
        generation: UInt64,
        watchdogTask: Task<Void, Never>
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.serverGeneration == generation else {
                connection.cancel()
                return
            }
            self.lastClientActivityAt = Date()
            self.handledRequestCount += 1

            let responseData: Data
            if let dict = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
               let action = dict["action"] as? String {
                let ok = self.executeControlAction(action, payload: dict)
                if ok {
                    let stateData = self.buildStatePayloadData()
                    responseData = WiFiHTTPResponseBuilder.make(
                        status: 200,
                        reason: "OK",
                        contentType: "application/json; charset=utf-8",
                        body: stateData
                    )
                } else {
                    responseData = WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "未知或无效的控制指令")
                }
            } else {
                responseData = WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "JSON 格式错误")
            }

            self.queue.async {
                self.sendAndClose(connection, ctx: ctx, watchdogTask: watchdogTask, data: responseData)
            }
        }
    }

    // MARK: - Playback Bridge (@MainActor)

    private func executeControlAction(_ action: String, payload: [String: Any]) -> Bool {
        guard let env = environment else { return false }
        let player = env.playerService

        switch action {
        case "togglePlayPause":
            player.togglePlayPause()
            lastRemoteCommandDescription = player.status == .playing ? "继续播放" : "暂停播放"
            return true
        case "play":
            if player.status != .playing {
                player.togglePlayPause()
            }
            lastRemoteCommandDescription = "开始播放"
            return true
        case "pause":
            player.pause()
            lastRemoteCommandDescription = "暂停播放"
            return true
        case "next":
            player.next()
            lastRemoteCommandDescription = "下一首"
            return true
        case "previous":
            player.previous()
            lastRemoteCommandDescription = "上一首"
            return true
        case "cyclePlayMode":
            player.cyclePlayMode()
            lastRemoteCommandDescription = "切换模式：\(player.playMode.displayName)"
            return true
        case "toggleFavorite":
            if let track = player.currentTrack {
                env.toggleFavorite(track)
                lastRemoteCommandDescription = env.libraryStore.isFavorite(track) ? "已收藏当前曲目" : "已取消收藏"
            }
            return true
        case "seek":
            guard let target = payload["time"] as? Double, target.isFinite else { return false }
            player.seek(to: max(0, target))
            lastRemoteCommandDescription = String(format: "跳转至 %d:%02d", Int(target) / 60, Int(target) % 60)
            return true
        case "seekDelta":
            guard let delta = payload["delta"] as? Double, delta.isFinite else { return false }
            let target = max(0, player.currentTime + delta)
            player.seek(to: target)
            lastRemoteCommandDescription = delta >= 0 ? "快进 \(Int(delta)) 秒" : "快退 \(Int(abs(delta))) 秒"
            return true
        case "selectQueue":
            guard let index = payload["index"] as? Int, player.queue.indices.contains(index) else { return false }
            player.playTrackAt(index: index)
            lastRemoteCommandDescription = "切歌：\(player.queue[index].title)"
            return true
        default:
            return false
        }
    }

    private func buildStatePayloadData() -> Data {
        guard let env = environment else {
            return Data("{\"ok\":false,\"message\":\"环境未就绪\"}".utf8)
        }
        let player = env.playerService
        let currentTrack = player.currentTrack
        let statusName: String = {
            switch player.status {
            case .idle: return "idle"
            case .loading: return "loading"
            case .playing: return "playing"
            case .paused: return "paused"
            case .failed: return "failed"
            }
        }()

        var trackJSON: Any = NSNull()
        if let track = currentTrack {
            let safeTrack = track.sanitizedForPersistence()
            var obj: [String: Any] = [
                "id": safeTrack.id,
                "title": safeTrack.title,
                "artist": safeTrack.artist,
                "album": safeTrack.album ?? ""
            ]
            if let artwork = safeTrack.artworkURL?.absoluteString {
                obj["artworkURL"] = artwork
            }
            trackJSON = obj
        }

        let lyricsObj: [String: Any]
        if let doc = player.lyrics, !doc.lines.isEmpty {
            let activeIndex = doc.activeLineIndex(at: player.currentTime) ?? -1
            let lineObjs: [[String: Any]] = doc.lines.map { line in
                var entry: [String: Any] = [
                    "id": line.id,
                    "time": line.time,
                    "text": line.text
                ]
                if let trans = line.translation, !trans.isEmpty {
                    entry["translation"] = trans
                }
                return entry
            }
            lyricsObj = [
                "isSynced": doc.isSynced,
                "hasTranslation": doc.hasTranslation,
                "activeIndex": activeIndex,
                "lines": lineObjs
            ]
        } else {
            lyricsObj = [
                "isSynced": false,
                "hasTranslation": false,
                "activeIndex": -1,
                "lines": []
            ]
        }

        let maxQueueItems = 200
        let queueObjs: [[String: Any]] = player.queue.prefix(maxQueueItems).enumerated().map { idx, item in
            [
                "index": idx,
                "id": item.id,
                "title": item.title,
                "artist": item.artist,
                "duration": item.duration ?? 0,
                "isCurrent": idx == player.currentIndex
            ]
        }

        let payload: [String: Any] = [
            "ok": true,
            "requiresPin": requirePIN,
            "status": statusName,
            "isPlaying": player.status == .playing,
            "currentTime": player.currentTime,
            "duration": player.duration,
            "playMode": player.playMode.rawValue,
            "playModeLabel": player.playMode.displayName,
            "isFavorite": currentTrack.map { env.libraryStore.isFavorite($0) } ?? false,
            "quality": player.activeQuality?.rawValue.uppercased() ?? "",
            "queueCount": player.queue.count,
            "track": trackJSON,
            "lyrics": lyricsObj,
            "queue": queueObjs
        ]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":true}".utf8)
    }

    private nonisolated static func jsonPayloadResponse(
        status: Int,
        reason: String,
        object: [String: Any],
        extraHeaders: [(String, String)] = []
    ) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{\"ok\":false}".utf8)
        return WiFiHTTPResponseBuilder.make(
            status: status,
            reason: reason,
            contentType: "application/json; charset=utf-8",
            body: body,
            extraHeaders: extraHeaders
        )
    }

    private nonisolated func sendAndClose(
        _ connection: NWConnection,
        ctx: RemoteConnectionContext,
        watchdogTask: Task<Void, Never>,
        data: Data
    ) {
        _ = ctx.markCompleted()
        watchdogTask.cancel()
        let sendDeadline = Task { [weak connection] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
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

    // MARK: - Embedded Single-Page Web Remote & Big-Screen Lyrics App

    private nonisolated static func embeddedWebAppHTML(requirePIN: Bool) -> String {
        let initialPinRequired = requirePIN ? "true" : "false"
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width,initial-scale=1" />
          <title>Music 局域网遥控 · 大屏歌词</title>
          <style>
            :root {
              color-scheme: dark;
              --bg: #080b14;
              --card: rgba(255,255,255,0.06);
              --border: rgba(255,255,255,0.12);
              --accent: #737af5;
              --accent2: #40a0fa;
              --rose: #fa5e80;
              --text: #f4f6fc;
              --sub: #9ca7be;
            }
            * { box-sizing: border-box; }
            body {
              margin: 0; min-height: 100vh; color: var(--text);
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", sans-serif;
              background:
                radial-gradient(60vw 60vw at 12% 10%, rgba(115,122,245,0.22), transparent 60%),
                radial-gradient(50vw 50vw at 88% 85%, rgba(64,160,250,0.18), transparent 60%),
                var(--bg);
            }
            .shell {
              max-width: 1280px; margin: 0 auto; padding: 24px;
              display: grid; grid-template-columns: 380px 1fr; gap: 24px; min-height: 100vh;
            }
            body.fullscreen-lyrics .shell { grid-template-columns: 1fr; max-width: 1120px; }
            body.fullscreen-lyrics .left-panel { display: none; }
            .panel {
              background: var(--card); border: 1px solid var(--border);
              border-radius: 26px; padding: 22px; backdrop-filter: blur(22px);
              display: flex; flex-direction: column;
            }
            .art-wrap {
              width: 100%; aspect-ratio: 1; border-radius: 22px; overflow: hidden;
              background: linear-gradient(135deg, rgba(115,122,245,0.4), rgba(64,160,250,0.3));
              display: flex; align-items: center; justify-content: center;
              box-shadow: 0 22px 48px rgba(0,0,0,0.42); margin-bottom: 18px;
            }
            .art-wrap img { width: 100%; height: 100%; object-fit: cover; display: block; }
            .art-fallback { font-size: 64px; opacity: 0.7; }
            .meta { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; }
            .title { font-size: 21px; font-weight: 700; margin: 0; line-height: 1.25; }
            .artist { font-size: 14px; color: var(--sub); margin: 4px 0 0; }
            .badge {
              font-size: 11px; font-weight: 700; padding: 3px 8px; border-radius: 999px;
              background: rgba(115,122,245,0.22); color: #c7cbff; white-space: nowrap;
            }
            .progress { margin: 18px 0 12px; }
            input[type="range"] {
              width: 100%; accent-color: var(--accent); cursor: pointer; height: 6px;
            }
            .times {
              display: flex; justify-content: space-between; font-size: 12px;
              color: var(--sub); font-variant-numeric: tabular-nums; margin-top: 4px;
            }
            .controls {
              display: flex; align-items: center; justify-content: space-between; gap: 10px; margin: 10px 0 16px;
            }
            .btn {
              border: 1px solid var(--border); background: rgba(255,255,255,0.08);
              color: var(--text); border-radius: 999px; cursor: pointer;
              font-size: 15px; font-weight: 600; padding: 10px 14px; transition: transform .12s, background .15s;
            }
            .btn:hover { background: rgba(255,255,255,0.16); }
            .btn:active { transform: scale(0.95); }
            .btn.primary {
              width: 58px; height: 58px; font-size: 22px; padding: 0; border: none;
              background: linear-gradient(135deg, var(--accent), var(--accent2));
              box-shadow: 0 10px 26px rgba(115,122,245,0.45);
            }
            .btn.fav.on { color: var(--rose); border-color: rgba(250,94,128,0.45); background: rgba(250,94,128,0.15); }
            .toolbar { display: flex; justify-content: space-between; align-items: center; margin-bottom: 14px; gap: 10px; }
            .tabs { display: flex; gap: 8px; }
            .tab { padding: 7px 14px; border-radius: 999px; font-size: 13px; border: 1px solid var(--border); background: transparent; color: var(--sub); cursor: pointer; }
            .tab.active { background: rgba(115,122,245,0.25); color: #fff; border-color: rgba(115,122,245,0.55); }
            .lyrics-box {
              flex: 1; overflow-y: auto; padding: 26vh 16px; scroll-behavior: smooth;
              mask-image: linear-gradient(to bottom, transparent, black 14%, black 86%, transparent);
            }
            .lyric-line {
              text-align: center; padding: 12px 14px; border-radius: 16px; cursor: pointer;
              color: rgba(255,255,255,0.34); transition: all .28s ease; margin: 4px 0;
            }
            .lyric-line:hover { color: rgba(255,255,255,0.72); background: rgba(255,255,255,0.04); }
            .lyric-line .main { font-size: 24px; font-weight: 600; line-height: 1.4; }
            .lyric-line .trans { font-size: 15px; margin-top: 4px; opacity: 0.85; }
            .lyric-line.active {
              color: #ffffff; transform: scale(1.06);
              text-shadow: 0 6px 28px rgba(115,122,245,0.55);
            }
            body.fullscreen-lyrics .lyric-line .main { font-size: 36px; }
            body.fullscreen-lyrics .lyric-line .trans { font-size: 20px; }
            .queue-box { flex: 1; overflow-y: auto; display: none; }
            .queue-item {
              display: flex; align-items: center; justify-content: space-between;
              padding: 11px 14px; border-radius: 14px; cursor: pointer; margin-bottom: 6px;
              background: rgba(255,255,255,0.03); border: 1px solid transparent;
            }
            .queue-item:hover { background: rgba(255,255,255,0.08); }
            .queue-item.current { background: rgba(115,122,245,0.22); border-color: rgba(115,122,245,0.5); }
            .q-title { font-size: 14px; font-weight: 600; }
            .q-sub { font-size: 12px; color: var(--sub); margin-top: 2px; }
            .mini-bar {
              display: none; align-items: center; justify-content: space-between;
              gap: 12px; padding-top: 12px; border-top: 1px solid var(--border);
            }
            body.fullscreen-lyrics .mini-bar { display: flex; }
            .pin-mask {
              position: fixed; inset: 0; background: rgba(5,8,16,0.82); backdrop-filter: blur(18px);
              display: none; align-items: center; justify-content: center; z-index: 99; padding: 20px;
            }
            .pin-card {
              width: 100%; max-width: 360px; background: #141928; border: 1px solid var(--border);
              border-radius: 24px; padding: 24px; text-align: center;
            }
            .pin-input {
              width: 100%; font-size: 28px; text-align: center; letter-spacing: 10px;
              padding: 12px; border-radius: 14px; border: 1px solid var(--border);
              background: rgba(0,0,0,0.35); color: #fff; margin: 14px 0;
            }
            .hint { font-size: 12px; color: var(--sub); margin-top: 8px; }
            @media (max-width: 900px) {
              .shell { grid-template-columns: 1fr; padding: 14px; }
              .art-wrap { max-width: 240px; margin: 0 auto 14px; }
              .lyrics-box { min-height: 46vh; padding: 14vh 8px; }
              .lyric-line .main { font-size: 20px; }
            }
          </style>
        </head>
        <body>
          <div class="shell">
            <section class="panel left-panel">
              <div class="art-wrap" id="artWrap"><span class="art-fallback">♪</span></div>
              <div class="meta">
                <div style="min-width:0">
                  <h1 class="title" id="trackTitle">等待播放</h1>
                  <p class="artist" id="trackArtist">在手机上播放任意歌曲</p>
                </div>
                <span class="badge" id="qualityBadge" style="display:none"></span>
              </div>
              <div class="progress">
                <input id="seekSlider" type="range" min="0" max="100" step="0.5" value="0" />
                <div class="times"><span id="timeNow">0:00</span><span id="timeTotal">0:00</span></div>
              </div>
              <div class="controls">
                <button class="btn" id="modeBtn" title="切换播放模式">循环</button>
                <button class="btn" id="prevBtn" title="上一首 (P)">⏮</button>
                <button class="btn primary" id="playBtn" title="播放/暂停 (Space)">▶</button>
                <button class="btn" id="nextBtn" title="下一首 (N)">⏭</button>
                <button class="btn fav" id="favBtn" title="收藏">♥</button>
              </div>
              <div class="hint" id="connHint">快捷键：空格 播放/暂停 · ←/→ 快退/快进 · F 大屏歌词</div>
            </section>

            <section class="panel" style="min-height:72vh">
              <div class="toolbar">
                <div class="tabs">
                  <button class="tab active" id="tabLyrics">同步歌词</button>
                  <button class="tab" id="tabQueue">播放队列 (<span id="queueCount">0</span>)</button>
                </div>
                <button class="btn" id="fsBtn" style="padding:7px 13px;font-size:13px">大屏模式 (F)</button>
              </div>
              <div class="lyrics-box" id="lyricsBox">
                <div class="lyric-line active"><div class="main">暂无同步歌词</div></div>
              </div>
              <div class="queue-box" id="queueBox"></div>
              <div class="mini-bar">
                <div style="min-width:0"><strong id="miniTitle">—</strong> <span style="color:var(--sub)" id="miniArtist"></span></div>
                <div style="display:flex;gap:8px">
                  <button class="btn" onclick="sendAction('previous')">⏮</button>
                  <button class="btn" id="miniPlayBtn" onclick="sendAction('togglePlayPause')">▶</button>
                  <button class="btn" onclick="sendAction('next')">⏭</button>
                  <button class="btn" onclick="toggleFullscreen()">退出大屏</button>
                </div>
              </div>
            </section>
          </div>

          <div class="pin-mask" id="pinMask">
            <div class="pin-card">
              <h2 style="margin:0 0 6px;font-size:20px">输入 4 位局域网 PIN</h2>
              <p class="hint" id="pinError">请在手机端“局域网遥控”页面查看 PIN 码</p>
              <input class="pin-input" id="pinInput" maxlength="4" inputmode="numeric" placeholder="••••" />
              <button class="btn primary" style="width:100%;height:46px;font-size:16px" id="pinSubmit">解锁连接</button>
            </div>
          </div>

          <script>
            let pin = sessionStorage.getItem('lanRemotePin') || '';
            let requiresPin = \(initialPinRequired);
            let latestState = null;
            let lastPollAt = performance.now();
            let lastTrackId = null;
            let lastLyricsSig = '';
            let lastActiveLine = -2;
            let lastQueueSig = '';
            let isScrubbing = false;
            let activeTab = 'lyrics';

            const $ = id => document.getElementById(id);
            const fmt = s => {
              s = Math.max(0, Math.floor(s || 0));
              return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
            };
            const esc = s => String(s || '').replace(/[&<>"']/g, m => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));

            function headers(extra = {}) {
              const h = Object.assign({}, extra);
              if (pin) h['X-Remote-PIN'] = pin;
              return h;
            }

            function showPinMask(msg) {
              $('pinMask').style.display = 'flex';
              if (msg) $('pinError').textContent = msg;
              $('pinInput').focus();
            }
            function hidePinMask() { $('pinMask').style.display = 'none'; }

            async function pollState() {
              try {
                const res = await fetch('/api/state', { headers: headers() });
                const data = await res.json();
                if (res.status === 401 || res.status === 429) {
                  showPinMask(data.message || 'PIN 码验证失败');
                  return;
                }
                hidePinMask();
                applyState(data);
              } catch (e) {
                $('connHint').textContent = '连接中断，正在重试…';
              }
            }

            async function sendAction(action, extra = {}) {
              try {
                const res = await fetch('/api/control', {
                  method: 'POST',
                  headers: headers({ 'Content-Type': 'application/json' }),
                  body: JSON.stringify(Object.assign({ action }, extra))
                });
                const data = await res.json();
                if (res.status === 401 || res.status === 429) {
                  showPinMask(data.message || '需要输入 4 位 PIN');
                  return;
                }
                if (data.ok) applyState(data);
              } catch (e) {}
            }

            function applyState(s) {
              latestState = s;
              lastPollAt = performance.now();
              const tr = s.track;
              $('trackTitle').textContent = tr ? tr.title : '等待播放';
              $('trackArtist').textContent = tr ? (tr.artist + (tr.album ? ' · ' + tr.album : '')) : '在手机上播放任意歌曲';
              $('miniTitle').textContent = tr ? tr.title : '等待播放';
              $('miniArtist').textContent = tr ? tr.artist : '';

              if (s.quality) {
                $('qualityBadge').style.display = 'inline-block';
                $('qualityBadge').textContent = s.quality;
              } else {
                $('qualityBadge').style.display = 'none';
              }

              const newTrackId = tr ? (tr.id + '|' + (tr.artworkURL || '')) : 'none';
              if (newTrackId !== lastTrackId) {
                lastTrackId = newTrackId;
                $('artWrap').innerHTML = tr && tr.artworkURL
                  ? '<img src="' + esc(tr.artworkURL) + '" alt="cover" />'
                  : '<span class="art-fallback">♪</span>';
              }

              $('playBtn').textContent = s.isPlaying ? '⏸' : '▶';
              $('miniPlayBtn').textContent = s.isPlaying ? '⏸' : '▶';
              $('modeBtn').textContent = (s.playModeLabel || '循环').slice(0, 2);
              $('favBtn').classList.toggle('on', !!s.isFavorite);
              $('queueCount').textContent = s.queueCount || 0;

              if (!isScrubbing) {
                $('seekSlider').max = Math.max(1, s.duration || 1);
                $('seekSlider').value = s.currentTime || 0;
                $('timeNow').textContent = fmt(s.currentTime);
                $('timeTotal').textContent = fmt(s.duration);
              }

              renderLyrics(s.lyrics);
              renderQueue(s.queue || []);
              $('connHint').textContent = '已连接 · 空格播放/暂停 · ←/→ 快进退 · F 大屏歌词';
            }

            function renderLyrics(lyr) {
              const lines = (lyr && lyr.lines) || [];
              const sig = lines.length + ':' + (lines[0] ? lines[0].text : '') + ':' + (lines[lines.length - 1] ? lines[lines.length - 1].time : '');
              if (sig !== lastLyricsSig) {
                lastLyricsSig = sig;
                lastActiveLine = -2;
                if (!lines.length) {
                  $('lyricsBox').innerHTML = '<div class="lyric-line active"><div class="main">暂无同步歌词</div></div>';
                  return;
                }
                $('lyricsBox').innerHTML = lines.map((l, i) =>
                  '<div class="lyric-line" data-idx="' + i + '" data-time="' + l.time + '">' +
                  '<div class="main">' + esc(l.text) + '</div>' +
                  (l.translation ? '<div class="trans">' + esc(l.translation) + '</div>' : '') +
                  '</div>'
                ).join('');
                $('lyricsBox').querySelectorAll('.lyric-line').forEach(el => {
                  el.addEventListener('click', () => {
                    const t = parseFloat(el.dataset.time);
                    if (!isNaN(t)) sendAction('seek', { time: t });
                  });
                });
              }
              updateActiveLyricIndex(lyr ? lyr.activeIndex : -1);
            }

            function updateActiveLyricIndex(idx) {
              if (idx === lastActiveLine) return;
              lastActiveLine = idx;
              const nodes = $('lyricsBox').querySelectorAll('.lyric-line');
              nodes.forEach((n, i) => n.classList.toggle('active', i === idx));
              if (idx >= 0 && nodes[idx]) {
                nodes[idx].scrollIntoView({ behavior: 'smooth', block: 'center' });
              }
            }

            function renderQueue(items) {
              const sig = items.map(it => it.index + ':' + it.id + ':' + (it.isCurrent ? '1' : '0')).join('|');
              if (sig === lastQueueSig) return;
              lastQueueSig = sig;
              if (!items.length) {
                $('queueBox').innerHTML = '<p class="hint" style="text-align:center;padding:40px 0">播放队列为空</p>';
                return;
              }
              $('queueBox').innerHTML = items.map(it =>
                '<div class="queue-item' + (it.isCurrent ? ' current' : '') + '" data-index="' + it.index + '">' +
                '<div style="min-width:0"><div class="q-title">' + (it.index + 1) + '. ' + esc(it.title) + '</div>' +
                '<div class="q-sub">' + esc(it.artist) + '</div></div>' +
                '<div class="q-sub">' + (it.isCurrent ? '播放中' : fmt(it.duration)) + '</div></div>'
              ).join('');
              $('queueBox').querySelectorAll('.queue-item').forEach(el => {
                el.addEventListener('click', () => sendAction('selectQueue', { index: parseInt(el.dataset.index, 10) }));
              });
            }

            function toggleFullscreen() {
              document.body.classList.toggle('fullscreen-lyrics');
              $('fsBtn').textContent = document.body.classList.contains('fullscreen-lyrics') ? '退出大屏 (F)' : '大屏模式 (F)';
            }

            $('playBtn').onclick = () => sendAction('togglePlayPause');
            $('prevBtn').onclick = () => sendAction('previous');
            $('nextBtn').onclick = () => sendAction('next');
            $('modeBtn').onclick = () => sendAction('cyclePlayMode');
            $('favBtn').onclick = () => sendAction('toggleFavorite');
            $('fsBtn').onclick = toggleFullscreen;

            $('tabLyrics').onclick = () => {
              activeTab = 'lyrics';
              $('tabLyrics').classList.add('active');
              $('tabQueue').classList.remove('active');
              $('lyricsBox').style.display = 'block';
              $('queueBox').style.display = 'none';
            };
            $('tabQueue').onclick = () => {
              activeTab = 'queue';
              $('tabQueue').classList.add('active');
              $('tabLyrics').classList.remove('active');
              $('lyricsBox').style.display = 'none';
              $('queueBox').style.display = 'block';
            };

            $('seekSlider').addEventListener('input', e => {
              isScrubbing = true;
              $('timeNow').textContent = fmt(parseFloat(e.target.value));
            });
            $('seekSlider').addEventListener('change', e => {
              isScrubbing = false;
              sendAction('seek', { time: parseFloat(e.target.value) });
            });

            $('pinSubmit').onclick = () => {
              pin = $('pinInput').value.trim();
              sessionStorage.setItem('lanRemotePin', pin);
              pollState();
            };
            $('pinInput').addEventListener('keydown', e => { if (e.key === 'Enter') $('pinSubmit').click(); });

            window.addEventListener('keydown', e => {
              if (document.activeElement === $('pinInput')) return;
              if (e.code === 'Space') { e.preventDefault(); sendAction('togglePlayPause'); }
              else if (e.key === 'ArrowRight') { sendAction('seekDelta', { delta: 5 }); }
              else if (e.key === 'ArrowLeft') { sendAction('seekDelta', { delta: -5 }); }
              else if (e.key === 'n' || e.key === 'N') { sendAction('next'); }
              else if (e.key === 'p' || e.key === 'P') { sendAction('previous'); }
              else if (e.key === 'f' || e.key === 'F') { toggleFullscreen(); }
            });

            // Smooth 100ms interpolation between 750ms LAN polls for fluid big-screen synced lyrics.
            setInterval(() => {
              if (!latestState || !latestState.isPlaying || isScrubbing) return;
              const elapsed = (performance.now() - lastPollAt) / 1000;
              const est = Math.min(latestState.duration || 0, (latestState.currentTime || 0) + elapsed);
              $('seekSlider').value = est;
              $('timeNow').textContent = fmt(est);
              const lyr = latestState.lyrics;
              if (lyr && lyr.isSynced && lyr.lines && lyr.lines.length) {
                let idx = -1;
                for (let i = 0; i < lyr.lines.length; i++) {
                  if (lyr.lines[i].time <= est) idx = i; else break;
                }
                updateActiveLyricIndex(idx);
              }
            }, 100);

            if (requiresPin && !pin) showPinMask();
            pollState();
            setInterval(pollState, 750);
          </script>
        </body>
        </html>
        """
    }
}
