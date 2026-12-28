import Darwin
import Foundation
import Security

/// Device role advertised on the local Wi-Fi handoff mesh.
public enum HandoffDeviceRole: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case ios
    case macOS
    case iPadOS
    case android

    public var displayName: String {
        switch self {
        case .ios: return "iPhone"
        case .macOS: return "Mac"
        case .iPadOS: return "iPad"
        case .android: return "Android"
        }
    }

    public var systemImage: String {
        switch self {
        case .ios: return "iphone"
        case .macOS: return "laptopcomputer"
        case .iPadOS: return "ipad"
        case .android: return "smartphone"
        }
    }
}

/// Identity and live playback summary of a discovered LAN handoff peer.
public struct HandoffDeviceInfo: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let deviceId: String
    public let name: String
    public let role: HandoffDeviceRole
    public let host: String
    public let port: UInt16
    public let nowPlayingTitle: String?
    public let nowPlayingArtist: String?
    public let isPlaying: Bool

    public var id: String { deviceId }

    public init(
        deviceId: String,
        name: String,
        role: HandoffDeviceRole,
        host: String,
        port: UInt16,
        nowPlayingTitle: String? = nil,
        nowPlayingArtist: String? = nil,
        isPlaying: Bool = false
    ) {
        self.deviceId = deviceId
        self.name = name
        self.role = role
        self.host = host
        self.port = port
        self.nowPlayingTitle = nowPlayingTitle
        self.nowPlayingArtist = nowPlayingArtist
        self.isPlaying = isPlaying
    }
}

/// Command sent between iPhone, iPad, and macOS Menu Bar companions over LAN.
public enum HandoffCommand: Codable, Equatable, Sendable {
    case ping
    case handoffPlay(track: Track, positionSeconds: Double, autoplay: Bool)
    case togglePlayPause
    case nextTrack
    case previousTrack
    case seek(seconds: Double)
    case setVolume(Float)
    case requestStatus

    public var shortDescription: String {
        switch self {
        case .ping: return "心跳探测"
        case .handoffPlay(let track, _, _): return "接力播放「\(track.title)」"
        case .togglePlayPause: return "切换播放/暂停"
        case .nextTrack: return "下一首"
        case .previousTrack: return "上一首"
        case .seek(let seconds):
            let s = max(0, Int(seconds.isFinite ? seconds : 0))
            return String(format: "跳转至 %d:%02d", s / 60, s % 60)
        case .setVolume(let vol):
            let pct = Int((max(0, min(1, vol.isFinite ? vol : 1)) * 100).rounded())
            return "音量 \(pct)%"
        case .requestStatus: return "查询播放状态"
        }
    }
}

/// Authenticated JSON envelope carrying a `HandoffCommand` and optional pairing code.
public struct HandoffEnvelope: Codable, Equatable, Sendable {
    public let version: Int
    public let senderDeviceId: String
    public let senderName: String
    public let senderRole: HandoffDeviceRole
    public let pairCode: String?
    public let timestamp: Date
    public let command: HandoffCommand

    public init(
        version: Int = LANDeviceHandoffProtocol.protocolVersion,
        senderDeviceId: String,
        senderName: String,
        senderRole: HandoffDeviceRole,
        pairCode: String? = nil,
        timestamp: Date = Date(),
        command: HandoffCommand
    ) {
        self.version = version
        self.senderDeviceId = senderDeviceId
        self.senderName = senderName
        self.senderRole = senderRole
        self.pairCode = pairCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timestamp = timestamp
        self.command = command
    }

    /// Constant-time pairing code verification. When `expected` is `nil` or empty, verification passes.
    public func verifyPairCode(expected: String?) -> Bool {
        guard let rawExpected = expected?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawExpected.isEmpty else {
            return true
        }
        guard let candidate = pairCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !candidate.isEmpty else {
            return false
        }
        return WiFiTransferPolicy.constantTimeEquals(candidate, rawExpected)
    }
}

/// Response returned by `/api/handoff` after processing a `HandoffEnvelope`.
public struct HandoffStatusResponse: Codable, Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let device: HandoffDeviceInfo?
    public let positionSeconds: Double?
    public let durationSeconds: Double?

    public init(
        ok: Bool,
        message: String,
        device: HandoffDeviceInfo? = nil,
        positionSeconds: Double? = nil,
        durationSeconds: Double? = nil
    ) {
        self.ok = ok
        self.message = message
        self.device = device
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
    }
}

/// Parsed HTTP/1.1 request frame containing validated headers and full body bytes.
public struct HandoffHTTPFrame: Equatable, Sendable {
    public let head: WiFiHTTPRequestHead
    public let body: Data

    public init(head: WiFiHTTPRequestHead, body: Data) {
        self.head = head
        self.body = body
    }
}

/// Shared Bonjour constants, JSON codecs, and HTTP/length-delimited framing helpers for iOS ↔ macOS LAN Handoff.
public enum LANDeviceHandoffProtocol: Sendable {
    public static let bonjourServiceType = "_xinran-handoff._tcp"
    public static let defaultPort: UInt16 = 8197
    public static let apiPath = "/api/handoff"
    public static let protocolVersion = 1
    public static let maxPayloadBytes = 256 * 1024

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(str) {
                    return date
                }
                if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(str) {
                    return date
                }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
            }
            if let ts = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: ts)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date value")
        }
        return decoder
    }

    public static func encodeEnvelope(_ envelope: HandoffEnvelope) throws -> Data {
        try makeEncoder().encode(envelope)
    }

    public static func decodeEnvelope(from data: Data) throws -> HandoffEnvelope {
        guard data.count <= maxPayloadBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        return try makeDecoder().decode(HandoffEnvelope.self, from: data)
    }

    public static func encodeResponse(_ response: HandoffStatusResponse) throws -> Data {
        try makeEncoder().encode(response)
    }

    public static func decodeResponse(from data: Data) throws -> HandoffStatusResponse {
        guard data.count <= maxPayloadBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        return try makeDecoder().decode(HandoffStatusResponse.self, from: data)
    }

    // MARK: - HTTP/1.1 Framing

    public static func formattedHostHeader(host: String, port: UInt16) -> String {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.contains(":") && !clean.hasPrefix("[") {
            return "[\(clean)]:\(port)"
        }
        return "\(clean):\(port)"
    }

    public static func buildHTTPPostRequest(
        envelope: HandoffEnvelope,
        host: String,
        port: UInt16
    ) throws -> Data {
        let body = try encodeEnvelope(envelope)
        var header = "POST \(apiPath) HTTP/1.1\r\n"
        header += "Host: \(formattedHostHeader(host: host, port: port))\r\n"
        header += "Content-Type: application/json; charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(body)
        return out
    }

    public static func buildHTTPResponse(
        status: Int = 200,
        reason: String = "OK",
        response: HandoffStatusResponse
    ) throws -> Data {
        let body = try encodeResponse(response)
        return WiFiHTTPResponseBuilder.make(
            status: status,
            reason: reason,
            contentType: "application/json; charset=utf-8",
            body: body
        )
    }

    /// Parses a complete HTTP/1.1 request frame (headers + `Content-Length` body) from `buffer`.
    /// Returns `nil` when more bytes are needed or if the request violates framing limits.
    public static func parseHTTPRequestFrame(from buffer: Data) -> HandoffHTTPFrame? {
        guard let head = WiFiHTTPRequestHead.parse(from: buffer) else {
            return nil
        }
        guard !head.hasTransferEncoding, !head.hasDuplicateContentLength else {
            return nil
        }
        let expectedLength: Int
        if let declared = head.contentLength {
            guard declared >= 0, declared <= Int64(maxPayloadBytes) else {
                return nil
            }
            expectedLength = Int(declared)
        } else {
            expectedLength = 0
        }
        let requiredEnd = head.bodyOffset + expectedLength
        guard buffer.count >= requiredEnd else {
            return nil
        }
        let bodyStart = buffer.index(buffer.startIndex, offsetBy: head.bodyOffset)
        let bodyEnd = buffer.index(bodyStart, offsetBy: expectedLength)
        let body = Data(buffer[bodyStart..<bodyEnd])
        return HandoffHTTPFrame(head: head, body: body)
    }

    /// Extracts the HTTP response body and status code from a raw HTTP/1.1 response buffer.
    public static func parseHTTPResponseBody(from buffer: Data) -> (status: Int, body: Data)? {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = buffer.range(of: separator) else { return nil }
        let headData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        guard let headStr = String(data: headData, encoding: .utf8) else { return nil }
        let lines = headStr.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { return nil }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, let statusCode = Int(parts[1]) else { return nil }

        var contentLength: Int?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if key == "content-length" {
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                contentLength = Int(val)
                break
            }
        }
        let trailing = Data(buffer[range.upperBound..<buffer.endIndex])
        if let expected = contentLength {
            guard expected >= 0, expected <= maxPayloadBytes, trailing.count >= expected else {
                return nil
            }
            return (statusCode, Data(trailing.prefix(expected)))
        }
        return (statusCode, trailing)
    }

    // MARK: - Length-Delimited JSON Framing (4-byte Big-Endian Length Prefix)

    public static func encodeLengthPrefixedFrame(_ payload: Data) throws -> Data {
        guard payload.count <= maxPayloadBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        var length = UInt32(payload.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(payload)
        return framed
    }

    public static func decodeLengthPrefixedFrame(from buffer: Data) -> (payload: Data, consumedBytes: Int)? {
        guard buffer.count >= 4 else { return nil }
        let header = buffer.prefix(4)
        let length = header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard Int(length) <= maxPayloadBytes else { return nil }
        let total = 4 + Int(length)
        guard buffer.count >= total else { return nil }
        let start = buffer.index(buffer.startIndex, offsetBy: 4)
        let end = buffer.index(start, offsetBy: Int(length))
        return (Data(buffer[start..<end]), total)
    }

    // MARK: - Manual LAN Endpoint Parsing & Helpers

    /// Parses a manually entered `IP:Port` (or `IP`) string and strictly restricts it to private LAN / loopback hosts.
    public static func parseManualEndpoint(
        _ raw: String,
        defaultPort: UInt16 = defaultPort
    ) -> (host: String, port: UInt16)? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") {
            trimmed = String(trimmed.dropFirst("http://".count))
        } else if trimmed.lowercased().hasPrefix("https://") {
            return nil
        }
        if let slash = trimmed.firstIndex(of: "/") {
            trimmed = String(trimmed[..<slash])
        }
        guard !trimmed.isEmpty, !trimmed.contains("@") else { return nil }

        let host: String
        let port: UInt16
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let rest = trimmed[trimmed.index(after: closeIdx)...]
            if rest.isEmpty {
                port = defaultPort
            } else if rest.hasPrefix(":"), let parsedPort = UInt16(rest.dropFirst()), parsedPort > 0 {
                port = parsedPort
            } else {
                return nil
            }
        } else if let colon = trimmed.lastIndex(of: ":"), trimmed.firstIndex(of: ":") == colon {
            host = String(trimmed[..<colon])
            guard let parsedPort = UInt16(trimmed[trimmed.index(after: colon)...]), parsedPort > 0 else {
                return nil
            }
            port = parsedPort
        } else {
            host = trimmed
            port = defaultPort
        }

        guard WiFiTransferPolicy.isPrivateLANHost(host) else {
            return nil
        }
        return (host, port)
    }

    public static func generatePairCode() -> String {
        var bytes = [UInt8](repeating: 0, count: 4)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let rawValue: UInt32
        if status == errSecSuccess {
            rawValue = bytes.withUnsafeBytes { $0.load(as: UInt32.self) }
        } else {
            rawValue = UInt32.random(in: 0...UInt32.max)
        }
        return String(format: "%04d", Int(rawValue % 10_000))
    }

    /// Resolves the device's primary local Wi-Fi/Ethernet IPv4 address (`en0` preferred).
    public static func resolveLocalWiFiIPv4Address() -> String? {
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
