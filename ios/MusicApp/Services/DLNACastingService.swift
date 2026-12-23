import Foundation
import Network
import Observation
import MusicCore

struct DLNADevice: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let locationURL: String
    let avTransportURL: String
    let renderingControlURL: String?
    let isManual: Bool
}

enum DLNAError: LocalizedError {
    case invalidAddress
    case noAVTransportService
    case soapFailed(Int)
    case localProxyUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "无效的设备地址或描述 XML 链接"
        case .noAVTransportService: return "该设备未暴露 UPnP AVTransport 投屏服务"
        case .soapFailed(let code): return "投屏指令执行失败（HTTP \(code)）"
        case .localProxyUnavailable: return "无法启动本机局域网音频转发服务"
        }
    }
}

/// Pure-Swift DLNA / UPnP MediaRenderer controller with SSDP discovery,
/// manual IP/XML fallback (for unsigned IPAs without multicast entitlement),
/// and a local HTTP proxy for local/header-authenticated tracks.
@Observable
@MainActor
final class DLNACastingService {
    private(set) var devices: [DLNADevice] = []
    private(set) var activeDevice: DLNADevice?
    private(set) var isScanning = false
    private(set) var statusMessage: String?
    private(set) var lastError: String?

    private let defaults: UserDefaults
    private let savedDevicesKey = "musicapp.dlna.savedDevices.v1"
    private let proxyServer = LocalDLNAHTTPProxy()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadSavedDevices()
    }

    func scanLAN() async {
        isScanning = true
        lastError = nil
        statusMessage = "正在通过 SSDP 扫描局域网 DLNA 播放设备…"
        defer { isScanning = false }

        let locations = await Task.detached(priority: .utility) {
            Self.sendSSDPSearch(timeoutSeconds: 2.2)
        }.value

        var discoveredCount = 0
        for loc in locations {
            if let device = try? await fetchDeviceDescription(from: loc, isManual: false) {
                upsertDevice(device)
                discoveredCount += 1
            }
        }
        if discoveredCount > 0 {
            statusMessage = "扫描完成，发现 \(discoveredCount) 台局域网投屏设备"
        } else {
            statusMessage = "未通过组播发现设备（自签 IPA 可能受系统组播权限限制），可直接输入设备 IP 或 XML 地址添加"
        }
    }

    func addManualDevice(input: String) async {
        lastError = nil
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = DLNAError.invalidAddress.localizedDescription
            return
        }
        isScanning = true
        statusMessage = "正在探测设备 \(trimmed)…"
        defer { isScanning = false }

        // 1. Direct XML URL
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            do {
                let device = try await fetchDeviceDescription(from: trimmed, isManual: true)
                upsertDevice(device)
                saveManualDevices()
                statusMessage = "已添加投屏设备「\(device.name)」"
                return
            } catch {
                // Fall through if user typed bare http://192.168.1.50 without XML path
            }
        }

        // 2. Host/IP common UPnP port + path probe
        let host = trimmed
            .replacingOccurrences(of: "http://", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "https://", with: "", options: .caseInsensitive)
            .split(separator: "/").first.map(String.init) ?? trimmed

        let candidates: [String]
        if host.contains(":") {
            candidates = [
                "http://\(host)/description.xml",
                "http://\(host)/rootDesc.xml",
                "http://\(host)/dmr/description.xml",
                "http://\(host)/xml/device_description.xml"
            ]
        } else {
            candidates = [
                "http://\(host):49152/description.xml",
                "http://\(host):49153/description.xml",
                "http://\(host):1400/xml/device_description.xml", // Sonos
                "http://\(host):9197/dmr",                         // Samsung / TV
                "http://\(host):8200/rootDesc.xml",
                "http://\(host):52235/dmr/description.xml"         // Mi/XiaoAi/Kodi
            ]
        }

        for candidate in candidates {
            if let device = try? await fetchDeviceDescription(from: candidate, isManual: true) {
                upsertDevice(device)
                saveManualDevices()
                statusMessage = "已识别并添加「\(device.name)」"
                return
            }
        }

        lastError = "未在 \(trimmed) 探测到 DLNA 描述 XML，请确认与手机同一局域网并核对完整 XML 地址"
    }

    func removeDevice(_ device: DLNADevice) {
        devices.removeAll { $0.id == device.id }
        if activeDevice?.id == device.id { activeDevice = nil }
        saveManualDevices()
    }

    func cast(source: ResolvedMediaSource, track: Track, to device: DLNADevice) async {
        lastError = nil
        statusMessage = "正在推送「\(track.title)」到 \(device.name)…"
        do {
            let castURL: String
            if source.isLocalFile || !source.headers.isEmpty {
                guard let proxied = try await proxyServer.startServing(source: source) else {
                    throw DLNAError.localProxyUnavailable
                }
                castURL = proxied.absoluteString
            } else {
                castURL = source.url.absoluteString
            }

            let didl = makeDIDLLite(title: track.title, artist: track.artist, streamURL: castURL)
            let setURIBody = """
            <u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <CurrentURI>\(xmlEscape(castURL))</CurrentURI>
              <CurrentURIMetaData>\(xmlEscape(didl))</CurrentURIMetaData>
            </u:SetAVTransportURI>
            """
            try await sendSOAP(
                to: device.avTransportURL,
                service: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "SetAVTransportURI",
                body: setURIBody
            )

            let playBody = """
            <u:Play xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
              <InstanceID>0</InstanceID>
              <Speed>1</Speed>
            </u:Play>
            """
            try await sendSOAP(
                to: device.avTransportURL,
                service: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "Play",
                body: playBody
            )
            activeDevice = device
            statusMessage = "正在「\(device.name)」播放「\(track.title)」"
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }
    }

    func sendTransportCommand(_ action: String) async {
        guard let device = activeDevice else { return }
        lastError = nil
        let extra = action == "Play" ? "<Speed>1</Speed>" : ""
        let body = """
        <u:\(action) xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">
          <InstanceID>0</InstanceID>
          \(extra)
        </u:\(action)>
        """
        do {
            try await sendSOAP(
                to: device.avTransportURL,
                service: "urn:schemas-upnp-org:service:AVTransport:1",
                action: action,
                body: body
            )
            if action == "Stop" {
                statusMessage = "已停止「\(device.name)」播放"
            } else if action == "Pause" {
                statusMessage = "已暂停「\(device.name)」"
            } else if action == "Play" {
                statusMessage = "已恢复「\(device.name)」播放"
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setRemoteVolume(_ percent: Int) async {
        guard let device = activeDevice, let controlURL = device.renderingControlURL else { return }
        let clamped = max(0, min(100, percent))
        let body = """
        <u:SetVolume xmlns:u="urn:schemas-upnp-org:service:RenderingControl:1">
          <InstanceID>0</InstanceID>
          <Channel>Master</Channel>
          <DesiredVolume>\(clamped)</DesiredVolume>
        </u:SetVolume>
        """
        try? await sendSOAP(
            to: controlURL,
            service: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "SetVolume",
            body: body
        )
    }

    // MARK: - SOAP & XML

    private func sendSOAP(to urlString: String, service: String, action: String, body: String) async throws {
        guard let url = URL(string: urlString) else { throw DLNAError.invalidAddress }
        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>\(body)</s:Body>
        </s:Envelope>
        """
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = envelope.data(using: .utf8)
        let (_, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DLNAError.soapFailed(http.statusCode)
        }
    }

    private func fetchDeviceDescription(from locationString: String, isManual: Bool) async throws -> DLNADevice {
        guard let url = URL(string: locationString) else { throw DLNAError.invalidAddress }
        var req = URLRequest(url: url, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DLNAError.invalidAddress
        }
        let parserDelegate = UPnPDeviceXMLDelegate()
        let xmlParser = XMLParser(data: data)
        xmlParser.delegate = parserDelegate
        xmlParser.parse()
        guard let avPath = parserDelegate.avTransportControlURL,
              let avURL = URL(string: avPath, relativeTo: url)?.absoluteURL else {
            throw DLNAError.noAVTransportService
        }
        let rcURL = parserDelegate.renderingControlURL.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL.absoluteString }
        let name = parserDelegate.friendlyName.isEmpty ? (url.host ?? "DLNA 设备") : parserDelegate.friendlyName
        return DLNADevice(
            id: locationString,
            name: name,
            locationURL: locationString,
            avTransportURL: avURL.absoluteString,
            renderingControlURL: rcURL,
            isManual: isManual
        )
    }

    private func upsertDevice(_ device: DLNADevice) {
        if let idx = devices.firstIndex(where: { $0.id == device.id || $0.avTransportURL == device.avTransportURL }) {
            devices[idx] = device
        } else {
            devices.append(device)
        }
    }

    private func loadSavedDevices() {
        guard let data = defaults.data(forKey: savedDevicesKey),
              let decoded = try? JSONDecoder().decode([DLNADevice].self, from: data) else {
            return
        }
        devices = decoded
    }

    private func saveManualDevices() {
        let toSave = devices.filter(\.isManual)
        if let data = try? JSONEncoder().encode(toSave) {
            defaults.set(data, forKey: savedDevicesKey)
        }
    }

    private func makeDIDLLite(title: String, artist: String, streamURL: String) -> String {
        """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
          <item id="0" parentID="-1" restricted="1">
            <dc:title>\(xmlEscape(title))</dc:title>
            <dc:creator>\(xmlEscape(artist))</dc:creator>
            <upnp:class>object.item.audioItem.musicTrack</upnp:class>
            <res protocolInfo="http-get:*:audio/mpeg:*">\(xmlEscape(streamURL))</res>
          </item>
        </DIDL-Lite>
        """
    }

    private func xmlEscape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Best-effort non-blocking SSDP M-SEARCH over BSD UDP socket.
    private nonisolated static func sendSSDPSearch(timeoutSeconds: Double) -> [String] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = CFSwapInt16HostToBig(1900)
        inet_pton(AF_INET, "239.255.255.250", &dest.sin_addr)

        let payload = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n"
        let bytes = Array(payload.utf8)
        let sent = bytes.withUnsafeBytes { rawBuf in
            withUnsafePointer(to: &dest) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, rawBuf.baseAddress, bytes.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return [] }

        var found = Set<String>()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var recvBuf = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            let n = recv(fd, &recvBuf, recvBuf.count, 0)
            if n <= 0 { continue }
            if let text = String(bytes: recvBuf[0..<n], encoding: .utf8) {
                for line in text.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("location:") {
                        let loc = line.dropFirst("location:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !loc.isEmpty { found.insert(loc) }
                    }
                }
            }
        }
        return Array(found)
    }
}

private final class UPnPDeviceXMLDelegate: NSObject, XMLParserDelegate {
    var friendlyName = ""
    var avTransportControlURL: String?
    var renderingControlURL: String?

    private var buffer = ""
    private var inService = false
    private var currentServiceType = ""
    private var currentControlURL = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        buffer = ""
        if name == "service" {
            inService = true
            currentServiceType = ""
            currentControlURL = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = elementName.lowercased()
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "friendlyname", friendlyName.isEmpty {
            friendlyName = text
        } else if inService {
            if name == "servicetype" {
                currentServiceType = text
            } else if name == "controlurl" {
                currentControlURL = text
            } else if name == "service" {
                if currentServiceType.localizedCaseInsensitiveContains("AVTransport"), !currentControlURL.isEmpty {
                    avTransportControlURL = currentControlURL
                } else if currentServiceType.localizedCaseInsensitiveContains("RenderingControl"), !currentControlURL.isEmpty {
                    renderingControlURL = currentControlURL
                }
                inService = false
            }
        }
        buffer = ""
    }
}

/// Minimal LAN HTTP server forwarding a single active track (local file or header-authenticated stream) to a DLNA renderer.
private final class LocalDLNAHTTPProxy: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.hjz101.music.dlna.proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var activeSource: ResolvedMediaSource?
    private var activePort: UInt16 = 0

    func startServing(source: ResolvedMediaSource) async throws -> URL? {
        guard let ip = Self.localWiFiIPv4() else { return nil }
        lock.withLock { activeSource = source }
        if listener == nil {
            let l = try NWListener(using: .tcp, on: .any)
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            final class OnceGate: @unchecked Sendable {
                private let lock = NSLock()
                private var fired = false
                func tryFire() -> Bool {
                    lock.withLock {
                        if fired { return false }
                        fired = true
                        return true
                    }
                }
            }
            let gate = OnceGate()
            let readyPort: UInt16 = try await withCheckedThrowingContinuation { cont in
                l.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard gate.tryFire() else { return }
                        cont.resume(returning: l.port?.rawValue ?? 0)
                    case .failed(let err):
                        guard gate.tryFire() else { return }
                        cont.resume(throwing: err)
                    default:
                        break
                    }
                }
                l.start(queue: queue)
            }
            lock.withLock {
                listener = l
                activePort = readyPort
            }
        }
        let port = lock.withLock { activePort }
        guard port > 0 else { return nil }
        let ext = source.url.pathExtension.isEmpty ? "mp3" : source.url.pathExtension
        return URL(string: "http://\(ip):\(port)/stream.\(ext)")
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, !data.isEmpty else {
                connection.cancel()
                return
            }
            let reqText = String(data: data, encoding: .utf8) ?? ""
            let isHead = reqText.hasPrefix("HEAD ")
            let source = self.lock.withLock { self.activeSource }
            guard let source else {
                connection.cancel()
                return
            }
            Task.detached {
                do {
                    let audioData: Data
                    if source.isLocalFile {
                        audioData = try Data(contentsOf: source.url)
                    } else {
                        var req = URLRequest(url: source.url)
                        for (k, v) in source.headers { req.setValue(v, forHTTPHeaderField: k) }
                        let (fetched, _) = try await URLSession.shared.data(for: req)
                        audioData = fetched
                    }
                    let mime = Self.mimeType(for: source.url.pathExtension)
                    let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(audioData.count)\r\nAccept-Ranges: none\r\nConnection: close\r\n\r\n"
                    var out = Data(header.utf8)
                    if !isHead { out.append(audioData) }
                    connection.send(content: out, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                } catch {
                    let errResp = Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    connection.send(content: errResp, completion: .contentProcessed { _ in
                        connection.cancel()
                    })
                }
            }
        }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "flac": return "audio/flac"
        case "m4a", "mp4": return "audio/mp4"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        default: return "audio/mpeg"
        }
    }

    private static func localWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            ptr = iface.ifa_next
            guard let address = iface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let interfaceName = iface.ifa_name else { continue }
            let name = String(cString: interfaceName)
            guard name == "en0" || name == "en1" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &hostname,
                              socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !ip.isEmpty && !ip.hasPrefix("127.") { return ip }
        }
        return nil
    }
}
