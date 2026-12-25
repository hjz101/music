import Foundation
import MusicCore
import Network
import Observation
import UIKit

enum LANHandoffClientError: LocalizedError, Sendable {
    case invalidEndpoint
    case nonPrivateHost
    case invalidResponse
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "无效的设备地址，请输入局域网 IP:端口（如 192.168.1.20:8197）。"
        case .nonPrivateHost:
            return "仅允许连接同一私有局域网内的设备地址。"
        case .invalidResponse:
            return "对端设备返回了无法识别的响应。"
        case .rejected(let message):
            return message
        }
    }
}

/// Cross-device LAN Handoff service advertising this iPhone/iPad over Bonjour (`_xinran-handoff._tcp`),
/// discovering nearby Macs/iPads, and exchanging authenticated playback handoff & transport commands.
@Observable
@MainActor
final class LANHandoffService {
    static let shared = LANHandoffService()

    private(set) var isListening = false
    private(set) var isBrowsing = false
    private(set) var boundPort: UInt16?
    private(set) var localAddress: String?
    private(set) var discoveredDevices: [HandoffDeviceInfo] = []
    private(set) var statusError: String?
    private(set) var lastEventDescription: String?
    private(set) var isSendingCommand = false

    let deviceId: String

    var requirePairCode: Bool {
        didSet {
            UserDefaults.standard.set(requirePairCode, forKey: Self.requirePairCodeKey)
            configBox.update(pairCode: pairCode, requirePairCode: requirePairCode)
        }
    }

    var pairCode: String {
        didSet {
            let trimmed = pairCode.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != pairCode {
                pairCode = trimmed
                return
            }
            UserDefaults.standard.set(trimmed, forKey: Self.pairCodeKey)
            configBox.update(pairCode: trimmed, requirePairCode: requirePairCode)
        }
    }

    var onReceiveHandoffPlay: (@MainActor (Track, Double, Bool) -> Void)?
    var onReceiveTransportCommand: (@MainActor (HandoffCommand) -> Void)?

    var localEndpointString: String? {
        guard isListening, let host = localAddress, let port = boundPort else { return nil }
        return "\(host):\(port)"
    }

    var localDeviceName: String {
        UIDevice.current.name
    }

    var localDeviceRole: HandoffDeviceRole {
        UIDevice.current.userInterfaceIdiom == .pad ? .iPadOS : .ios
    }

    private static let deviceIdKey = "com.hjz101.music.lanHandoff.deviceId"
    private static let pairCodeKey = "com.hjz101.music.lanHandoff.pairCode"
    private static let requirePairCodeKey = "com.hjz101.music.lanHandoff.requirePairCode"

    private let queue = DispatchQueue(label: "com.hjz101.music.lan-handoff", qos: .userInitiated)
    private let configBox = ConfigBox()
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var discoveredEndpointsByDeviceId: [String: NWEndpoint] = [:]
    private var serviceGeneration: UInt64 = 0
    private var didFallbackToEphemeralPort = false
    private weak var environment: AppEnvironment?

    private final class ConfigBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pairCode: String = ""
        private var requirePairCode: Bool = false

        func update(pairCode: String, requirePairCode: Bool) {
            lock.withLock {
                self.pairCode = pairCode
                self.requirePairCode = requirePairCode
            }
        }

        func expectedPairCode() -> String? {
            lock.withLock {
                requirePairCode ? pairCode : nil
            }
        }
    }

    private final class ConnectionBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var completed = false

        func append(_ chunk: Data) -> Data {
            lock.withLock {
                data.append(chunk)
                return data
            }
        }

        func currentData() -> Data {
            lock.withLock { data }
        }

        func markCompleted() -> Bool {
            lock.withLock {
                if completed { return false }
                completed = true
                return true
            }
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: Self.deviceIdKey), !existing.isEmpty {
            self.deviceId = existing
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: Self.deviceIdKey)
            self.deviceId = generated
        }
        let storedCode = defaults.string(forKey: Self.pairCodeKey) ?? LANDeviceHandoffProtocol.generatePairCode()
        defaults.set(storedCode, forKey: Self.pairCodeKey)
        self.pairCode = storedCode
        self.requirePairCode = defaults.bool(forKey: Self.requirePairCodeKey)
        self.configBox.update(pairCode: storedCode, requirePairCode: self.requirePairCode)
        self.localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
    }

    // MARK: - Lifecycle

    func start(environment: AppEnvironment? = nil) {
        if let environment {
            self.environment = environment
        }
        if isListening && isBrowsing {
            refreshDiscovery()
            return
        }
        stop()
        didFallbackToEphemeralPort = false
        statusError = nil
        localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
        startListener(port: NWEndpoint.Port(rawValue: LANDeviceHandoffProtocol.defaultPort))
        startBrowser()
    }

    func stop() {
        serviceGeneration &+= 1
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
        browser = nil

        for conn in activeConnections.values {
            conn.cancel()
        }
        activeConnections.removeAll()
        discoveredEndpointsByDeviceId.removeAll()
        isListening = false
        isBrowsing = false
        boundPort = nil
    }

    func regeneratePairCode() {
        pairCode = LANDeviceHandoffProtocol.generatePairCode()
    }

    func refreshDiscovery() {
        localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
        let snapshot = discoveredDevices
        Task { @MainActor [weak self] in
            guard let self else { return }
            for device in snapshot {
                _ = await self.sendCommand(.requestStatus, to: device)
            }
        }
    }

    // MARK: - Outbound Handoff & Remote Controls

    func handoffCurrentTrack(
        to device: HandoffDeviceInfo,
        from player: AudioPlayerService,
        autoplay: Bool = true,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        guard let track = player.currentTrack else {
            return .failure(LANHandoffClientError.rejected("当前没有正在播放的曲目"))
        }
        let safeTrack = track.sanitizedForPersistence()
        let position = max(0, player.currentTime)
        let result = await sendCommand(
            .handoffPlay(track: safeTrack, positionSeconds: position, autoplay: autoplay),
            to: device,
            pairCodeOverride: pairCodeOverride
        )
        if case .success = result {
            player.pause()
            lastEventDescription = "已将「\(track.title)」接力至 \(device.name)"
        }
        return result
    }

    func handoffPlay(
        track: Track,
        positionSeconds: Double,
        autoplay: Bool = true,
        to device: HandoffDeviceInfo,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        await sendCommand(
            .handoffPlay(track: track.sanitizedForPersistence(), positionSeconds: max(0, positionSeconds), autoplay: autoplay),
            to: device,
            pairCodeOverride: pairCodeOverride
        )
    }

    func sendCommand(
        _ command: HandoffCommand,
        to device: HandoffDeviceInfo,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        await sendCommand(
            command,
            toHost: device.host,
            port: device.port,
            pairCodeOverride: pairCodeOverride
        )
    }

    func sendCommand(
        _ command: HandoffCommand,
        toManualEndpoint rawEndpoint: String,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        guard let parsed = LANDeviceHandoffProtocol.parseManualEndpoint(rawEndpoint) else {
            return .failure(LANHandoffClientError.invalidEndpoint)
        }
        return await sendCommand(
            command,
            toHost: parsed.host,
            port: parsed.port,
            pairCodeOverride: pairCodeOverride
        )
    }

    func sendCommand(
        _ command: HandoffCommand,
        toHost host: String,
        port: UInt16,
        pairCodeOverride: String? = nil
    ) async -> Result<HandoffStatusResponse, Error> {
        guard WiFiTransferPolicy.isPrivateLANHost(host) else {
            return .failure(LANHandoffClientError.nonPrivateHost)
        }

        let effectivePairCode: String? = {
            if let override = pairCodeOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
                return override
            }
            return requirePairCode ? pairCode : nil
        }()

        let envelope = HandoffEnvelope(
            senderDeviceId: deviceId,
            senderName: localDeviceName,
            senderRole: localDeviceRole,
            pairCode: effectivePairCode,
            command: command
        )

        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(hostPart):\(port)\(LANDeviceHandoffProtocol.apiPath)") else {
            return .failure(LANHandoffClientError.invalidEndpoint)
        }

        isSendingCommand = true
        defer { isSendingCommand = false }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 5.0
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try LANDeviceHandoffProtocol.encodeEnvelope(envelope)

            let (data, _) = try await URLSession.shared.data(for: request)
            let decoded = try LANDeviceHandoffProtocol.decodeResponse(from: data)
            if let remoteDevice = decoded.device, remoteDevice.deviceId != deviceId {
                upsertDiscoveredDevice(remoteDevice)
            }
            if decoded.ok {
                statusError = nil
                if command != .ping && command != .requestStatus {
                    lastEventDescription = "\(command.shortDescription) · 成功"
                }
                return .success(decoded)
            } else {
                statusError = decoded.message
                return .failure(LANHandoffClientError.rejected(decoded.message))
            }
        } catch {
            statusError = error.localizedDescription
            return .failure(error)
        }
    }

    // MARK: - Inbound Listener

    private func startListener(port: NWEndpoint.Port?) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.acceptLocalOnly = true

        do {
            let created = try NWListener(using: params, on: port ?? .any)
            created.service = NWListener.Service(
                name: localDeviceName,
                type: LANDeviceHandoffProtocol.bonjourServiceType
            )
            attachListener(created)
        } catch {
            if !didFallbackToEphemeralPort && port != nil {
                didFallbackToEphemeralPort = true
                startListener(port: nil)
            } else {
                statusError = "无法启动局域网接力服务：\(error.localizedDescription)"
            }
        }
    }

    private func attachListener(_ created: NWListener) {
        let generation = serviceGeneration
        listener = created

        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.serviceGeneration == generation else { return }
                switch state {
                case .ready:
                    self.boundPort = created.port?.rawValue
                    self.localAddress = LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address()
                    self.isListening = true
                    self.statusError = nil
                case .waiting(let error):
                    self.statusError = "等待本地网络权限或 Wi-Fi 就绪：\(error.localizedDescription)"
                case .failed(let error):
                    if !self.isListening && !self.didFallbackToEphemeralPort {
                        self.didFallbackToEphemeralPort = true
                        created.stateUpdateHandler = nil
                        created.newConnectionHandler = nil
                        created.cancel()
                        self.listener = nil
                        self.startListener(port: nil)
                    } else {
                        self.statusError = "局域网接力监听失败：\(error.localizedDescription)"
                        self.isListening = false
                    }
                case .cancelled:
                    self.isListening = false
                    self.boundPort = nil
                default:
                    break
                }
            }
        }

        created.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                guard let self, self.listener === created, self.serviceGeneration == generation else {
                    connection.cancel()
                    return
                }
                self.acceptConnection(connection, generation: generation)
            }
        }

        created.start(queue: queue)
    }

    private func acceptConnection(_ connection: NWConnection, generation: UInt64) {
        if case .hostPort(let host, _) = connection.endpoint,
           !WiFiTransferPolicy.isPrivateLANHost("\(host)") {
            connection.cancel()
            return
        }
        guard activeConnections.count < 12 else {
            connection.cancel()
            return
        }

        let connId = ObjectIdentifier(connection)
        let buffer = ConnectionBuffer()
        activeConnections[connId] = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                _ = buffer.markCompleted()
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: connId)
                }
            default:
                break
            }
        }

        connection.start(queue: queue)
        receiveHTTPRequest(on: connection, buffer: buffer, generation: generation)
    }

    private nonisolated func receiveHTTPRequest(
        on connection: NWConnection,
        buffer: ConnectionBuffer,
        generation: UInt64
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            let combined: Data
            if let data, !data.isEmpty {
                combined = buffer.append(data)
            } else {
                combined = buffer.currentData()
            }

            if let frame = LANDeviceHandoffProtocol.parseHTTPRequestFrame(from: combined) {
                self.handleHTTPFrame(frame, on: connection, buffer: buffer, generation: generation)
                return
            }

            if combined.count > LANDeviceHandoffProtocol.maxPayloadBytes + WiFiTransferPolicy.maxHeaderBytes || isComplete {
                self.sendErrorAndClose(
                    connection,
                    buffer: buffer,
                    status: 400,
                    reason: "Bad Request",
                    message: "无效的接力请求帧"
                )
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: buffer, generation: generation)
        }
    }

    private nonisolated func handleHTTPFrame(
        _ frame: HandoffHTTPFrame,
        on connection: NWConnection,
        buffer: ConnectionBuffer,
        generation: UInt64
    ) {
        guard WiFiTransferPolicy.isAllowedHostHeader(frame.head.headers["host"], expectedPort: nil),
              WiFiTransferPolicy.isAllowedOriginAndFetchSite(
                  origin: frame.head.headers["origin"],
                  secFetchSite: frame.head.headers["sec-fetch-site"]
              ) else {
            sendErrorAndClose(connection, buffer: buffer, status: 403, reason: "Forbidden", message: "已拒绝非局域网请求")
            return
        }

        guard frame.head.method == "POST", frame.head.path == LANDeviceHandoffProtocol.apiPath else {
            sendErrorAndClose(connection, buffer: buffer, status: 404, reason: "Not Found", message: "接力接口不存在")
            return
        }

        guard let envelope = try? LANDeviceHandoffProtocol.decodeEnvelope(from: frame.body) else {
            sendErrorAndClose(connection, buffer: buffer, status: 400, reason: "Bad Request", message: "接力 JSON 格式无效")
            return
        }

        let expectedCode = configBox.expectedPairCode()
        guard envelope.verifyPairCode(expected: expectedCode) else {
            sendErrorAndClose(connection, buffer: buffer, status: 401, reason: "Unauthorized", message: "配对码错误，请核对设备端 4 位配对码")
            return
        }

        Task { @MainActor [weak self] in
            guard let self, self.serviceGeneration == generation else {
                connection.cancel()
                return
            }
            let response = self.dispatchIncomingEnvelope(envelope)
            let rawBytes = (try? LANDeviceHandoffProtocol.buildHTTPResponse(response: response))
                ?? WiFiHTTPResponseBuilder.json(status: 200, reason: "OK", ok: response.ok, message: response.message)
            self.queue.async {
                self.sendAndClose(connection, buffer: buffer, data: rawBytes)
            }
        }
    }

    @discardableResult
    func dispatchIncomingEnvelope(_ envelope: HandoffEnvelope) -> HandoffStatusResponse {
        let player = environment?.playerService

        switch envelope.command {
        case .ping, .requestStatus:
            return buildLocalStatusResponse(ok: true, message: "就绪")

        case .handoffPlay(let track, let positionSeconds, let autoplay):
            if let handler = onReceiveHandoffPlay {
                handler(track, positionSeconds, autoplay)
            } else if let player {
                let snapshot = PlaybackSnapshot(
                    queue: [track],
                    currentIndex: 0,
                    playMode: player.playMode,
                    positionSeconds: max(0, positionSeconds),
                    preferredQuality: player.preferredQuality
                )
                player.restore(snapshot: snapshot)
                if autoplay {
                    player.togglePlayPause()
                }
            }
            lastEventDescription = "收到来自 \(envelope.senderName) 的接力：「\(track.title)」"
            return buildLocalStatusResponse(ok: true, message: "已接力播放「\(track.title)」")

        case .togglePlayPause:
            if let handler = onReceiveTransportCommand {
                handler(envelope.command)
            } else {
                player?.togglePlayPause()
            }
            lastEventDescription = "\(envelope.senderName) 遥控：切换播放/暂停"
            return buildLocalStatusResponse(ok: true, message: "已切换播放状态")

        case .nextTrack:
            if let handler = onReceiveTransportCommand {
                handler(envelope.command)
            } else {
                player?.next()
            }
            lastEventDescription = "\(envelope.senderName) 遥控：下一首"
            return buildLocalStatusResponse(ok: true, message: "已切换下一首")

        case .previousTrack:
            if let handler = onReceiveTransportCommand {
                handler(envelope.command)
            } else {
                player?.previous()
            }
            lastEventDescription = "\(envelope.senderName) 遥控：上一首"
            return buildLocalStatusResponse(ok: true, message: "已切换上一首")

        case .seek(let seconds):
            if let handler = onReceiveTransportCommand {
                handler(envelope.command)
            } else {
                player?.seek(to: max(0, seconds))
            }
            lastEventDescription = "\(envelope.senderName) 遥控：\(envelope.command.shortDescription)"
            return buildLocalStatusResponse(ok: true, message: "已调整进度")

        case .setVolume(let volume):
            if let handler = onReceiveTransportCommand {
                handler(envelope.command)
            } else {
                player?.setAlarmVolumeFactor(max(0, min(1, volume)))
            }
            lastEventDescription = "\(envelope.senderName) 遥控：\(envelope.command.shortDescription)"
            return buildLocalStatusResponse(ok: true, message: "已调整音量")
        }
    }

    private func buildLocalStatusResponse(ok: Bool, message: String) -> HandoffStatusResponse {
        let player = environment?.playerService
        let current = player?.currentTrack
        let info = HandoffDeviceInfo(
            deviceId: deviceId,
            name: localDeviceName,
            role: localDeviceRole,
            host: localAddress ?? LANDeviceHandoffProtocol.resolveLocalWiFiIPv4Address() ?? "127.0.0.1",
            port: boundPort ?? LANDeviceHandoffProtocol.defaultPort,
            nowPlayingTitle: current?.title,
            nowPlayingArtist: current?.artist,
            isPlaying: player?.status == .playing
        )
        return HandoffStatusResponse(
            ok: ok,
            message: message,
            device: info,
            positionSeconds: player?.currentTime,
            durationSeconds: player?.duration
        )
    }

    // MARK: - Bonjour Peer Discovery

    private func startBrowser() {
        let generation = serviceGeneration
        let descriptor = NWBrowser.Descriptor.bonjour(
            type: LANDeviceHandoffProtocol.bonjourServiceType,
            domain: nil
        )
        let params = NWParameters()
        params.includePeerToPeer = true
        let created = NWBrowser(for: descriptor, using: params)
        browser = created

        created.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, self.browser === created, self.serviceGeneration == generation else { return }
                switch state {
                case .ready:
                    self.isBrowsing = true
                case .failed(let error):
                    self.isBrowsing = false
                    self.statusError = "局域网设备发现失败：\(error.localizedDescription)"
                case .cancelled:
                    self.isBrowsing = false
                default:
                    break
                }
            }
        }

        created.browseResultsChangedHandler = { [weak self] results, _ in
            let endpoints = results.map(\.endpoint)
            Task { @MainActor [weak self] in
                guard let self, self.browser === created, self.serviceGeneration == generation else { return }
                self.probeDiscoveredEndpoints(endpoints, generation: generation)
            }
        }

        created.start(queue: queue)
    }

    private func probeDiscoveredEndpoints(_ endpoints: [NWEndpoint], generation: UInt64) {
        let envelope = HandoffEnvelope(
            senderDeviceId: deviceId,
            senderName: localDeviceName,
            senderRole: localDeviceRole,
            pairCode: requirePairCode ? pairCode : nil,
            command: .requestStatus
        )
        guard let requestData = try? LANDeviceHandoffProtocol.buildHTTPPostRequest(
            envelope: envelope,
            host: "localhost",
            port: LANDeviceHandoffProtocol.defaultPort
        ) else {
            return
        }

        for endpoint in endpoints {
            let conn = NWConnection(to: endpoint, using: .tcp)
            let probeBuffer = ConnectionBuffer()
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    conn.send(content: requestData, completion: .contentProcessed { [weak self] _ in
                        self?.receiveProbeResponse(
                            on: conn,
                            endpoint: endpoint,
                            buffer: probeBuffer,
                            generation: generation
                        )
                    })
                case .failed, .cancelled:
                    _ = probeBuffer.markCompleted()
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 4.0) {
                if probeBuffer.markCompleted() {
                    conn.cancel()
                }
            }
        }
    }

    private nonisolated func receiveProbeResponse(
        on connection: NWConnection,
        endpoint: NWEndpoint,
        buffer: ConnectionBuffer,
        generation: UInt64
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            let combined: Data
            if let data, !data.isEmpty {
                combined = buffer.append(data)
            } else {
                combined = buffer.currentData()
            }

            if let parsed = LANDeviceHandoffProtocol.parseHTTPResponseBody(from: combined),
               let status = try? LANDeviceHandoffProtocol.decodeResponse(from: parsed.body),
               let remote = status.device {
                let resolvedHost: String? = {
                    if case .hostPort(let h, _) = connection.currentPath?.remoteEndpoint {
                        let raw = "\(h)".components(separatedBy: "%").first ?? "\(h)"
                        return WiFiTransferPolicy.isPrivateLANHost(raw) ? raw : nil
                    }
                    return nil
                }()
                let finalHost = WiFiTransferPolicy.isPrivateLANHost(remote.host) && remote.host != "127.0.0.1"
                    ? remote.host
                    : (resolvedHost ?? remote.host)
                let normalized = HandoffDeviceInfo(
                    deviceId: remote.deviceId,
                    name: remote.name,
                    role: remote.role,
                    host: finalHost,
                    port: remote.port,
                    nowPlayingTitle: remote.nowPlayingTitle,
                    nowPlayingArtist: remote.nowPlayingArtist,
                    isPlaying: remote.isPlaying
                )
                _ = buffer.markCompleted()
                connection.cancel()
                Task { @MainActor [weak self] in
                    guard let self, self.serviceGeneration == generation, normalized.deviceId != self.deviceId else {
                        return
                    }
                    self.discoveredEndpointsByDeviceId[normalized.deviceId] = endpoint
                    self.upsertDiscoveredDevice(normalized)
                }
                return
            }

            if isComplete || combined.count > LANDeviceHandoffProtocol.maxPayloadBytes {
                _ = buffer.markCompleted()
                connection.cancel()
                return
            }
            self.receiveProbeResponse(on: connection, endpoint: endpoint, buffer: buffer, generation: generation)
        }
    }

    private func upsertDiscoveredDevice(_ device: HandoffDeviceInfo) {
        if let idx = discoveredDevices.firstIndex(where: { $0.deviceId == device.deviceId }) {
            discoveredDevices[idx] = device
        } else {
            discoveredDevices.append(device)
            discoveredDevices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private nonisolated func sendErrorAndClose(
        _ connection: NWConnection,
        buffer: ConnectionBuffer,
        status: Int,
        reason: String,
        message: String
    ) {
        let response = HandoffStatusResponse(ok: false, message: message)
        let data = (try? LANDeviceHandoffProtocol.buildHTTPResponse(status: status, reason: reason, response: response))
            ?? WiFiHTTPResponseBuilder.json(status: status, reason: reason, ok: false, message: message)
        sendAndClose(connection, buffer: buffer, data: data)
    }

    private nonisolated func sendAndClose(
        _ connection: NWConnection,
        buffer: ConnectionBuffer,
        data: Data
    ) {
        _ = buffer.markCompleted()
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
