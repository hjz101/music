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
/// Streams uploaded payloads directly to disk to keep memory bounded even for large lossless FLAC/WAV files.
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
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private weak var environment: AppEnvironment?

    private final class ServerConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pin: String = ""
        private var allowPlugins: Bool = false

        func update(pin: String, allowPlugins: Bool) {
            lock.withLock {
                self.pin = pin
                self.allowPlugins = allowPlugins
            }
        }

        func updateAllowPlugins(_ allow: Bool) {
            lock.withLock { self.allowPlugins = allow }
        }

        func snapshot() -> (pin: String, allowPlugins: Bool) {
            lock.withLock { (pin, allowPlugins) }
        }
    }

    func start(environment: AppEnvironment) {
        guard !isRunning else { return }
        self.environment = environment
        statusError = nil
        regeneratePIN()
        lanAddress = Self.resolveWiFiIPv4Address()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true

        do {
            let port = NWEndpoint.Port(rawValue: preferredPort)
            let created = try NWListener(using: params, on: port ?? .any)
            attachListener(created)
        } catch {
            do {
                let fallback = try NWListener(using: params, on: .any)
                attachListener(fallback)
            } catch {
                statusError = "无法启动局域网服务：\(error.localizedDescription)"
            }
        }
    }

    func stop() {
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

    private func attachListener(_ created: NWListener) {
        listener = created
        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .ready:
                    self.boundPort = created.port?.rawValue
                    self.lanAddress = Self.resolveWiFiIPv4Address()
                    self.isRunning = true
                    self.statusError = nil
                case .failed(let error):
                    self.statusError = "服务启动失败：\(error.localizedDescription)"
                    self.stop()
                case .cancelled:
                    self.isRunning = false
                    self.boundPort = nil
                default:
                    break
                }
            }
        }
        created.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.accept(connection)
            }
        }
        created.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        guard activeConnections.count < 4 else {
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 503, reason: "Service Unavailable", ok: false, message: "并发上传连接已满，请稍后重试")
            )
            return
        }

        if case .hostPort(let host, _) = connection.endpoint {
            let hostStr = "\(host)"
            if !WiFiTransferPolicy.isPrivateLANHost(hostStr) {
                connection.cancel()
                return
            }
        }

        let connId = ObjectIdentifier(connection)
        activeConnections[connId] = connection

        let timeoutTask = Task { [weak self, weak connection] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if let connection {
                    connection.cancel()
                    self?.activeConnections.removeValue(forKey: connId)
                }
            }
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                timeoutTask.cancel()
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connId)
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHeaders(on: connection, connId: connId, buffer: Data(), timeoutTask: timeoutTask)
    }

    // MARK: - HTTP Request Streaming

    private nonisolated func receiveHeaders(
        on connection: NWConnection,
        connId: ObjectIdentifier,
        buffer: Data,
        timeoutTask: Task<Void, Never>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                timeoutTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                timeoutTask.cancel()
                connection.cancel()
                return
            }
            var nextBuf = buffer
            if let data, !data.isEmpty {
                nextBuf.append(data)
            }
            if let head = WiFiHTTPRequestHead.parse(from: nextBuf) {
                let trailingBody = nextBuf.subdata(in: head.bodyOffset..<nextBuf.endIndex)
                self.routeRequest(head: head, initialBody: trailingBody, connection: connection, connId: connId, timeoutTask: timeoutTask)
                return
            }
            if nextBuf.count > WiFiTransferPolicy.maxHeaderBytes || isComplete {
                timeoutTask.cancel()
                self.sendAndClose(
                    connection,
                    data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "无效的 HTTP 请求头")
                )
                return
            }
            self.receiveHeaders(on: connection, connId: connId, buffer: nextBuf, timeoutTask: timeoutTask)
        }
    }

    private nonisolated func routeRequest(
        head: WiFiHTTPRequestHead,
        initialBody: Data,
        connection: NWConnection,
        connId: ObjectIdentifier,
        timeoutTask: Task<Void, Never>
    ) {
        let cfg = configBox.snapshot()

        if head.method == "GET" && (head.path == "/" || head.path == "/index.html") {
            timeoutTask.cancel()
            let html = WiFiHTTPResponseBuilder.uploadPageHTML(allowPluginScripts: cfg.allowPlugins)
            sendAndClose(connection, data: html)
            return
        }

        guard head.method == "POST" && head.path == "/upload" else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 404, reason: "Not Found", ok: false, message: "接口不存在")
            )
            return
        }

        guard let providedPin = head.transferPin,
              WiFiTransferPolicy.constantTimeEquals(providedPin, cfg.pin) else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 401, reason: "Unauthorized", ok: false, message: "PIN 码错误，请核对手机端 6 位 PIN 码")
            )
            return
        }

        guard let rawName = head.decodedFileName,
              let safeName = WiFiTransferPolicy.sanitizeFileName(rawName),
              let kind = WiFiTransferPolicy.classifyUpload(fileName: safeName, allowPluginScripts: cfg.allowPlugins) else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 415, reason: "Unsupported Media Type", ok: false, message: "不支持的文件类型（或未开启 .js 插件接收开关）")
            )
            return
        }

        guard let expectedLength = head.contentLength, expectedLength > 0 else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 411, reason: "Length Required", ok: false, message: "缺少有效的 Content-Length")
            )
            return
        }

        guard expectedLength <= kind.maxAllowedBytes else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 413, reason: "Payload Too Large", ok: false, message: "文件超过大小上限")
            )
            return
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifi-upload-\(UUID().uuidString)-\(safeName)")
        guard FileManager.default.createFile(atPath: tempURL.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: tempURL) else {
            timeoutTask.cancel()
            sendAndClose(
                connection,
                data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "无法创建临时存储文件")
            )
            return
        }

        let initialSlice = initialBody.count > Int(expectedLength)
            ? initialBody.prefix(Int(expectedLength))
            : initialBody
        if !initialSlice.isEmpty {
            do {
                try handle.write(contentsOf: initialSlice)
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                timeoutTask.cancel()
                sendAndClose(
                    connection,
                    data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "写入临时文件失败")
                )
                return
            }
        }

        let received = Int64(initialSlice.count)
        if received >= expectedLength {
            try? handle.close()
            finalizeUpload(tempURL: tempURL, safeName: safeName, kind: kind, connection: connection, timeoutTask: timeoutTask)
            return
        }

        streamBody(
            on: connection,
            handle: handle,
            tempURL: tempURL,
            safeName: safeName,
            kind: kind,
            received: received,
            expected: expectedLength,
            timeoutTask: timeoutTask
        )
    }

    private nonisolated func streamBody(
        on connection: NWConnection,
        handle: FileHandle,
        tempURL: URL,
        safeName: String,
        kind: WiFiUploadKind,
        received: Int64,
        expected: Int64,
        timeoutTask: Task<Void, Never>
    ) {
        let remaining = expected - received
        let chunkLimit = Int(min(Int64(64 * 1024), remaining))
        connection.receive(minimumIncompleteLength: 1, maximumLength: max(1, chunkLimit)) { [weak self] data, _, isComplete, error in
            guard let self else {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                timeoutTask.cancel()
                connection.cancel()
                return
            }
            if error != nil {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                timeoutTask.cancel()
                connection.cancel()
                return
            }
            var nextReceived = received
            if let data, !data.isEmpty {
                let toWrite = Int64(data.count) > remaining ? data.prefix(Int(remaining)) : data
                do {
                    try handle.write(contentsOf: toWrite)
                    nextReceived += Int64(toWrite.count)
                } catch {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: tempURL)
                    timeoutTask.cancel()
                    self.sendAndClose(
                        connection,
                        data: WiFiHTTPResponseBuilder.json(status: 500, reason: "Internal Server Error", ok: false, message: "磁盘写入失败")
                    )
                    return
                }
            }

            if nextReceived >= expected {
                try? handle.close()
                self.finalizeUpload(tempURL: tempURL, safeName: safeName, kind: kind, connection: connection, timeoutTask: timeoutTask)
            } else if isComplete {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                timeoutTask.cancel()
                self.sendAndClose(
                    connection,
                    data: WiFiHTTPResponseBuilder.json(status: 400, reason: "Bad Request", ok: false, message: "上传数据不完整")
                )
            } else {
                self.streamBody(
                    on: connection,
                    handle: handle,
                    tempURL: tempURL,
                    safeName: safeName,
                    kind: kind,
                    received: nextReceived,
                    expected: expected,
                    timeoutTask: timeoutTask
                )
            }
        }
    }

    private nonisolated func finalizeUpload(
        tempURL: URL,
        safeName: String,
        kind: WiFiUploadKind,
        connection: NWConnection,
        timeoutTask: Task<Void, Never>
    ) {
        Task { @MainActor [weak self] in
            timeoutTask.cancel()
            guard let self, let env = self.environment else {
                try? FileManager.default.removeItem(at: tempURL)
                connection.cancel()
                return
            }
            let result = await self.importUploadedFile(tempURL: tempURL, safeName: safeName, kind: kind, env: env)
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
            self.sendAndClose(connection, data: response)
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
            do {
                try FileManager.default.createDirectory(at: importsDir, withIntermediateDirectories: true)
                let uniqueName = "\(UUID().uuidString.prefix(8).lowercased())-\(safeName)"
                let destURL = importsDir.appendingPathComponent(uniqueName)
                try FileManager.default.moveItem(at: tempURL, to: destURL)
                let track = try await env.localLibraryManager.importFile(url: destURL)
                return (true, "已导入本地曲库：\(track.title)")
            } catch {
                return (false, "音频导入失败：\(LogRedactor.redact(error.localizedDescription))")
            }

        case .lyric:
            do {
                let stem = (safeName as NSString).deletingPathExtension
                let normalizedStem = TrackNormalization.normalizeTitle(stem)
                let candidateTracks = env.localLibraryManager.allTracks + env.libraryStore.favorites
                if let matched = candidateTracks.first(where: { track in
                    let normTitle = TrackNormalization.normalizeTitle(track.title)
                    return !normTitle.isEmpty && (normTitle == normalizedStem || normalizedStem.contains(normTitle))
                }) {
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

    private nonisolated func sendAndClose(_ connection: NWConnection, data: Data) {
        connection.send(content: data, completion: .contentProcessed { _ in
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
