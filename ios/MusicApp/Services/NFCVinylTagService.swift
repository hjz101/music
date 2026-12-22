import Foundation
import MusicCore
import Observation

#if canImport(CoreNFC)
import CoreNFC
#endif

/// CoreNFC NDEF reader & writer for physical vinyl tags (`xinran://nfc?...`),
/// with graceful runtime fallback on Simulator or personal-team builds lacking NFC entitlement.
@Observable
@MainActor
final class NFCVinylTagService {
    static let shared = NFCVinylTagService()

    enum SessionState: Equatable {
        case idle
        case reading
        case writing
        case succeeded(String)
        case failed(String)
    }

    private(set) var state: SessionState = .idle
    private(set) var lastScannedPayload: NFCVinylPayload?
    private(set) var entitlementUnavailable: Bool = false

    /// Called when an NFC vinyl tag is scanned and decoded into a valid `NFCVinylPayload`.
    var onPayloadScanned: ((NFCVinylPayload) -> Void)?

    var isHardwareNFCAvailable: Bool {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        return NFCNDEFReaderSession.readingAvailable && !entitlementUnavailable
        #else
        return false
        #endif
    }

    var availabilityNote: String {
        #if targetEnvironment(simulator)
        return "当前为 iOS 模拟器，不支持物理 NFC 射频；可使用下方「黑胶二维码卡」生成并扫描。"
        #else
        if entitlementUnavailable {
            return "当前应用签名未启用 NFC 标签读写权限（个人免费签名不支持 CoreNFC Entitlement），可使用下方「黑胶二维码卡」替代。"
        }
        #if canImport(CoreNFC)
        if !NFCNDEFReaderSession.readingAvailable {
            return "当前设备不支持 NFC 标签读写，可使用下方「黑胶二维码卡」替代。"
        }
        return "将空白或可重写 NTAG213/215 贴纸轻触手机顶部即可写入或一碰播放。"
        #else
        return "当前平台未包含 CoreNFC 框架，可使用下方「黑胶二维码卡」替代。"
        #endif
        #endif
    }

    #if canImport(CoreNFC) && !targetEnvironment(simulator)
    private var sessionID = UUID()
    private var activeSession: NFCNDEFReaderSession?
    private var sessionDelegate: NFCVinylSessionDelegateBridge?
    #endif

    private init() {}

    func beginReadSession() {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        guard NFCNDEFReaderSession.readingAvailable else {
            state = .failed("当前设备不支持 NFC 感应，请改用黑胶二维码卡。")
            return
        }
        if entitlementUnavailable {
            state = .failed("当前签名证书未包含 NFC 权限，请使用下方黑胶二维码卡。")
            return
        }

        invalidateActiveSession()
        let requestID = sessionID
        let bridge = NFCVinylSessionDelegateBridge(
            mode: .read,
            onReadResult: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard self?.sessionID == requestID else { return }
                    self?.handleReadResult(result)
                }
            },
            onWriteResult: { _ in },
            onInvalidateError: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard self?.sessionID == requestID else { return }
                    self?.handleSessionError(error)
                }
            }
        )
        let session = NFCNDEFReaderSession(delegate: bridge, queue: nil, invalidateAfterFirstRead: false)
        session.alertMessage = "请将实体黑胶 NFC 标签轻触手机顶部。"
        self.sessionDelegate = bridge
        self.activeSession = session
        self.state = .reading
        session.begin()
        #else
        state = .failed("当前环境不支持 CoreNFC 感应，请使用下方「黑胶二维码卡」。")
        #endif
    }

    func beginWriteSession(payload: NFCVinylPayload) {
        let encodedURL: URL
        do {
            encodedURL = try NFCVinylLinkCodec.encode(payload)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }

        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        guard NFCNDEFReaderSession.readingAvailable else {
            state = .failed("当前设备不支持 NFC 标签写入，请使用下方黑胶二维码卡。")
            return
        }
        if entitlementUnavailable {
            state = .failed("当前签名证书未包含 NFC 权限，请使用下方黑胶二维码卡。")
            return
        }

        invalidateActiveSession()
        let requestID = sessionID
        let bridge = NFCVinylSessionDelegateBridge(
            mode: .write(encodedURL),
            onReadResult: { _ in },
            onWriteResult: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard self?.sessionID == requestID else { return }
                    self?.handleWriteResult(result, title: payload.title ?? payload.id)
                }
            },
            onInvalidateError: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard self?.sessionID == requestID else { return }
                    self?.handleSessionError(error)
                }
            }
        )
        let session = NFCNDEFReaderSession(delegate: bridge, queue: nil, invalidateAfterFirstRead: false)
        session.alertMessage = "将可写入的 NFC 标签贴近手机顶部以刻录「\(payload.title ?? payload.id)」。"
        self.sessionDelegate = bridge
        self.activeSession = session
        self.state = .writing
        session.begin()
        #else
        _ = encodedURL
        state = .failed("当前环境不支持 CoreNFC 写入，请使用下方「黑胶二维码卡」。")
        #endif
    }

    func resetState() {
        state = .idle
    }

    func invalidateActiveSession() {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        sessionID = UUID()
        if state == .reading || state == .writing { state = .idle }
        activeSession?.invalidate()
        activeSession = nil
        sessionDelegate = nil
        #endif
    }

    private func handleReadResult(_ result: Result<NFCVinylPayload, Error>) {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        activeSession = nil
        sessionDelegate = nil
        #endif
        switch result {
        case .success(let payload):
            lastScannedPayload = payload
            let label = payload.title ?? payload.id
            state = .succeeded("已识别\(payload.kind.displayName)标签：「\(label)」")
            onPayloadScanned?(payload)
        case .failure(let error):
            state = .failed(error.localizedDescription)
        }
    }

    private func handleWriteResult(_ result: Result<Void, Error>, title: String) {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        activeSession = nil
        sessionDelegate = nil
        #endif
        switch result {
        case .success:
            state = .succeeded("已成功写入黑胶标签：「\(title)」")
        case .failure(let error):
            state = .failed(error.localizedDescription)
        }
    }

    private func handleSessionError(_ error: NSError) {
        #if canImport(CoreNFC) && !targetEnvironment(simulator)
        activeSession = nil
        sessionDelegate = nil
        // Ignore user-cancelled or normal single-read completion invalidations.
        if error.domain == NFCErrorDomain {
            let code = NFCReaderError.Code(rawValue: error.code)
            if code == .readerSessionInvalidationErrorUserCanceled
                || code == .readerSessionInvalidationErrorFirstNDEFTagRead {
                if case .reading = state { state = .idle }
                if case .writing = state { state = .idle }
                return
            }
            if code == .readerErrorUnsupportedFeature || code == .readerErrorSecurityViolation {
                entitlementUnavailable = true
                state = .failed("当前签名未包含 NFC 权限（个人免费签名受限），请使用下方「黑胶二维码卡」。")
                return
            }
        }
        #endif
        let desc = error.localizedDescription.lowercased()
        if desc.contains("entitlement") || desc.contains("missing required") || desc.contains("not supported") {
            entitlementUnavailable = true
            state = .failed("当前签名未包含 NFC 权限（个人免费签名受限），请使用下方「黑胶二维码卡」。")
        } else {
            state = .failed("NFC 会话结束：\(error.localizedDescription)")
        }
    }
}

#if canImport(CoreNFC) && !targetEnvironment(simulator)
private final class NFCVinylSessionDelegateBridge: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    enum Mode: Sendable {
        case read
        case write(URL)
    }

    private let mode: Mode
    private let onReadResult: @Sendable (Result<NFCVinylPayload, Error>) -> Void
    private let onWriteResult: @Sendable (Result<Void, Error>) -> Void
    private let onInvalidateError: @Sendable (NSError) -> Void

    init(
        mode: Mode,
        onReadResult: @escaping @Sendable (Result<NFCVinylPayload, Error>) -> Void,
        onWriteResult: @escaping @Sendable (Result<Void, Error>) -> Void,
        onInvalidateError: @escaping @Sendable (NSError) -> Void
    ) {
        self.mode = mode
        self.onReadResult = onReadResult
        self.onWriteResult = onWriteResult
        self.onInvalidateError = onInvalidateError
    }

    func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {}

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        onInvalidateError(error as NSError)
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        guard case .read = mode else { return }
        for message in messages {
            for record in message.records {
                if let url = record.wellKnownTypeURIPayload(),
                   let payload = try? NFCVinylLinkCodec.decode(url) {
                    session.alertMessage = "已识别：\(payload.title ?? payload.id)"
                    onReadResult(.success(payload))
                    return
                }
                if record.typeNameFormat == .absoluteURI,
                   let raw = String(data: record.payload, encoding: .utf8),
                   let payload = try? NFCVinylLinkCodec.decode(raw) {
                    session.alertMessage = "已识别：\(payload.title ?? payload.id)"
                    onReadResult(.success(payload))
                    return
                }
                let textInfo = record.wellKnownTypeTextPayload()
                if let text = textInfo.0,
                   let payload = try? NFCVinylLinkCodec.decode(text) {
                    session.alertMessage = "已识别：\(payload.title ?? payload.id)"
                    onReadResult(.success(payload))
                    return
                }
            }
        }
        onReadResult(.failure(NFCVinylCodecError.invalidURL))
    }

    // CoreNFC invokes the delegate and these completion handlers on the same serial session
    // queue. Keep the Objective-C handles there and send only the decoded results to the UI.
    private struct TagConnection: @unchecked Sendable {
        let session: NFCNDEFReaderSession
        let tag: NFCNDEFTag
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [NFCNDEFTag]) {
        guard let tag = tags.first else { return }
        if tags.count > 1 {
            session.alertMessage = "检测到多张标签，请仅贴近一张标签后重试。"
            session.restartPolling()
            return
        }

        let connection = TagConnection(session: session, tag: tag)
        switch mode {
        case .read:
            connection.session.connect(to: connection.tag) { error in
                if let error {
                    connection.session.invalidate(errorMessage: "连接标签失败：\(error.localizedDescription)")
                    return
                }
                connection.tag.readNDEF { message, readError in
                    if let readError {
                        connection.session.invalidate(errorMessage: "读取标签失败：\(readError.localizedDescription)")
                        return
                    }
                    guard let message else {
                        connection.session.invalidate(errorMessage: "标签内未包含有效黑胶数据。")
                        return
                    }
                    self.readerSession(connection.session, didDetectNDEFs: [message])
                    connection.session.invalidate()
                }
            }

        case .write(let targetURL):
            connection.session.connect(to: connection.tag) { error in
                if let error {
                    connection.session.invalidate(errorMessage: "连接标签失败：\(error.localizedDescription)")
                    self.onWriteResult(.failure(error))
                    return
                }
                connection.tag.queryNDEFStatus { status, capacity, statusError in
                    if let statusError {
                        connection.session.invalidate(errorMessage: "查询标签状态失败：\(statusError.localizedDescription)")
                        self.onWriteResult(.failure(statusError))
                        return
                    }
                    guard status == .readWrite else {
                        let err = NSError(
                            domain: "NFCVinylTagService",
                            code: -2,
                            userInfo: [NSLocalizedDescriptionKey: status == .readOnly ? "该标签已被锁定为只读，无法覆盖写入。" : "该标签不支持 NDEF 格式。"]
                        )
                        connection.session.invalidate(errorMessage: err.localizedDescription)
                        self.onWriteResult(.failure(err))
                        return
                    }
                    guard let uriRecord = NFCNDEFPayload.wellKnownTypeURIPayload(url: targetURL) else {
                        connection.session.invalidate(errorMessage: "无法构建 NDEF URI 载荷。")
                        self.onWriteResult(.failure(NFCVinylCodecError.invalidURL))
                        return
                    }
                    var message = NFCNDEFMessage(records: [uriRecord])
                    // On a small tag omit only the display metadata, never part of the track identity.
                    if message.length > capacity,
                       let payload = try? NFCVinylLinkCodec.decode(targetURL),
                       let compact = try? NFCVinylLinkCodec.encode(payload.identityOnly),
                       let record = NFCNDEFPayload.wellKnownTypeURIPayload(url: compact) {
                        message = NFCNDEFMessage(records: [record])
                    }
                    guard message.length <= capacity else {
                        let err = NFCVinylCodecError.payloadTooLarge(message.length)
                        connection.session.invalidate(errorMessage: "标签容量不足（需要 \(message.length) 字节，标签仅支持 \(capacity) 字节）。")
                        self.onWriteResult(.failure(err))
                        return
                    }
                    connection.tag.writeNDEF(message) { writeError in
                        if let writeError {
                            connection.session.invalidate(errorMessage: "写入失败：\(writeError.localizedDescription)")
                            self.onWriteResult(.failure(writeError))
                        } else {
                            connection.session.alertMessage = "黑胶 NFC 标签写入成功！"
                            connection.session.invalidate()
                            self.onWriteResult(.success(()))
                        }
                    }
                }
            }
        }
    }
}
#endif
