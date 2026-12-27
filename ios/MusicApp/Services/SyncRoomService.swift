import Foundation
import MultipeerConnectivity
import Observation
import UIKit
import MusicCore

struct SyncRoomChatItem: Identifiable, Equatable, Sendable {
    let id = UUID()
    let sender: String
    let text: String
    let timestamp: Date
}

struct SyncRoomPayload: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case syncState
        case chat
        case reaction
    }
    let kind: Kind
    let senderName: String
    let track: Track?
    let isPlaying: Bool?
    let position: Double?
    let sentAt: Date
    let text: String?
}

/// Zero-backend peer-to-peer "Listen Together" Sync Room using Apple MultipeerConnectivity
/// (same Wi-Fi or P2P Bluetooth/Wi-Fi Direct), plus optional custom WebSocket relay for remote friends.
@Observable
@MainActor
final class SyncRoomService: NSObject {
    enum Mode: String {
        case idle
        case hostingNearby
        case joinedNearby
        case webSocketRelay
    }

    private(set) var mode: Mode = .idle
    private(set) var roomCode: String = ""
    private(set) var connectedPeerNames: [String] = []
    private(set) var statusMessage: String?
    private(set) var lastError: String?
    private(set) var chatLog: [SyncRoomChatItem] = []

    var isActive: Bool { mode != .idle }

    /// Callback invoked on MainActor when a remote peer sends a track/play/seek update.
    var onReceiveSyncState: (@MainActor (Track?, Bool?, Double?) -> Void)?

    private var isApplyingRemoteEvent = false
    private let serviceType = "xinran-sync"
    private let delegateLock = NSLock()
    // Only accessed under delegateLock, including callbacks outside the main actor.
    @ObservationIgnored private nonisolated(unsafe) var delegateRoomCode: String = ""
    @ObservationIgnored private nonisolated(unsafe) var delegateSession: MCSession?
    private var peerID: MCPeerID
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?

    private var wsTask: URLSessionWebSocketTask?
    private var wsListenTask: Task<Void, Never>?

    override init() {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.peerID = MCPeerID(displayName: name.isEmpty ? "欣然用户" : String(name.prefix(24)))
        super.init()
    }

    func hostNearbyRoom(code: String) {
        leaveRoom()
        let clean = Self.normalizeCode(code)
        roomCode = clean
        mode = .hostingNearby
        lastError = nil

        let sess = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        sess.delegate = self
        self.session = sess
        delegateLock.withLock {
            delegateRoomCode = clean
            delegateSession = sess
        }

        let adv = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["code": clean],
            serviceType: serviceType
        )
        adv.delegate = self
        adv.startAdvertisingPeer()
        self.advertiser = adv

        statusMessage = "已创建近场「一起听」房间 #\(clean)，等待同 Wi-Fi 或附近好友加入…"
    }

    func joinNearbyRoom(code: String) {
        leaveRoom()
        let clean = Self.normalizeCode(code)
        roomCode = clean
        mode = .joinedNearby
        lastError = nil

        let sess = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        sess.delegate = self
        self.session = sess
        delegateLock.withLock {
            delegateRoomCode = clean
            delegateSession = sess
        }

        let br = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
        br.delegate = self
        br.startBrowsingForPeers()
        self.browser = br

        statusMessage = "正在搜索附近房间 #\(clean)…"
    }

    func connectWebSocketRelay(urlString: String, code: String) {
        leaveRoom()
        guard !AppExperienceModesStore.isOffline else { lastError = "纯离线模式下无法连接中继"; return }
        let cleanCode = Self.normalizeCode(code)
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss" else {
            lastError = "中继地址必须以 ws:// 或 wss:// 开头"
            return
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "room", value: cleanCode))
        comps.queryItems = items
        guard let url = comps.url else {
            lastError = "中继 URL 格式无效"
            return
        }

        roomCode = cleanCode
        mode = .webSocketRelay
        lastError = nil
        statusMessage = "已连接异地中继房间 #\(cleanCode)"

        let task = URLSession.shared.webSocketTask(with: url)
        self.wsTask = task
        task.resume()
        connectedPeerNames = ["异地中继服务器"]

        wsListenTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let activeTask = self.wsTask else { break }
                do {
                    let message = try await activeTask.receive()
                    switch message {
                    case .data(let data):
                        self.handleIncomingPayloadData(data)
                    case .string(let text):
                        if let data = text.data(using: .utf8) {
                            self.handleIncomingPayloadData(data)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    if !Task.isCancelled {
                        self.lastError = "中继连接已断开：\(error.localizedDescription)"
                    }
                    break
                }
            }
        }
    }

    func leaveRoom() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        session?.disconnect()
        session = nil
        delegateLock.withLock {
            delegateRoomCode = ""
            delegateSession = nil
        }
        wsListenTask?.cancel()
        wsListenTask = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        mode = .idle
        roomCode = ""
        connectedPeerNames = []
        statusMessage = nil
        lastError = nil
    }

    func broadcastPlaybackState(track: Track?, isPlaying: Bool, position: Double) {
        guard isActive, !isApplyingRemoteEvent else { return }
        let payload = SyncRoomPayload(
            kind: .syncState,
            senderName: peerID.displayName,
            track: track,
            isPlaying: isPlaying,
            position: position,
            sentAt: Date(),
            text: nil
        )
        sendPayload(payload)
    }

    func sendChatOrReaction(_ text: String, isReaction: Bool = false) {
        guard isActive else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let payload = SyncRoomPayload(
            kind: isReaction ? .reaction : .chat,
            senderName: peerID.displayName,
            track: nil,
            isPlaying: nil,
            position: nil,
            sentAt: Date(),
            text: clean
        )
        appendChat(sender: "我", text: clean)
        sendPayload(payload)
    }

    private func sendPayload(_ payload: SyncRoomPayload) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        if let session, !session.connectedPeers.isEmpty {
            try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
        }
        if let wsTask, let text = String(data: data, encoding: .utf8) {
            wsTask.send(.string(text)) { _ in }
        }
    }

    private func handleIncomingPayloadData(_ data: Data) {
        guard let payload = try? JSONDecoder().decode(SyncRoomPayload.self, from: data) else { return }
        switch payload.kind {
        case .syncState:
            isApplyingRemoteEvent = true
            let transitDelay = max(0, min(3.0, Date().timeIntervalSince(payload.sentAt)))
            let adjustedPos = payload.position.map { pos in
                (payload.isPlaying == true) ? (pos + transitDelay) : pos
            }
            onReceiveSyncState?(payload.track, payload.isPlaying, adjustedPos)
            if let t = payload.track {
                statusMessage = "已同步 \(payload.senderName) 的播放：\(t.title)"
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                self.isApplyingRemoteEvent = false
            }
        case .chat, .reaction:
            if let text = payload.text {
                appendChat(sender: payload.senderName, text: text)
            }
        }
    }

    private func appendChat(sender: String, text: String) {
        chatLog.append(SyncRoomChatItem(sender: sender, text: text, timestamp: Date()))
        if chatLog.count > 60 {
            chatLog.removeFirst(chatLog.count - 60)
        }
    }

    private static func normalizeCode(_ raw: String) -> String {
        let digits = raw.filter { $0.isLetter || $0.isNumber }.uppercased()
        return digits.isEmpty ? String(Int.random(in: 1000...9999)) : String(digits.prefix(8))
    }
}

extension SyncRoomService: MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let names = session.connectedPeers.map(\.displayName)
        let peerName = peerID.displayName
        Task { @MainActor in
            self.connectedPeerNames = names
            switch state {
            case .connected:
                self.statusMessage = "\(peerName) 已加入一起听（当前 \(names.count + 1) 人）"
            case .notConnected:
                self.statusMessage = "\(peerName) 已离开房间"
            case .connecting:
                self.statusMessage = "正在与 \(peerName) 建立加密连接…"
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.handleIncomingPayloadData(data)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let receivedCode = context.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let (expectedCode, activeSess) = delegateLock.withLock { (delegateRoomCode, delegateSession) }
        let matches = !expectedCode.isEmpty && (receivedCode.isEmpty || receivedCode == expectedCode)
        invitationHandler(matches, matches ? activeSess : nil)
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        let msg = error.localizedDescription
        Task { @MainActor in
            self.lastError = "近场广播启动失败：\(msg)"
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let advertisedCode = info?["code"] ?? ""
        let (expectedCode, activeSess) = delegateLock.withLock { (delegateRoomCode, delegateSession) }
        guard !expectedCode.isEmpty, advertisedCode == expectedCode, let activeSess else { return }
        browser.invitePeer(peerID, to: activeSess, withContext: Data(expectedCode.utf8), timeout: 15)
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        let msg = error.localizedDescription
        Task { @MainActor in
            self.lastError = "近场搜索启动失败：\(msg)"
        }
    }
}
