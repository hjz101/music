import Foundation
import JavaScriptCore

public final class JSPluginContext: @unchecked Sendable {
    private let queue: DispatchQueue
    private let httpClient: any HTTPBridgeClient
    private let userVariablesProvider: @Sendable () -> [String: String]
    public let timeoutSeconds: TimeInterval

    private var vm: JSVirtualMachine!
    private var context: JSContext!

    private let stateLock = NSLock()
    private var logs: [PluginLogEntry] = []
    private let maxLogEntries = 200
    private var nextCallId: Int = 1
    private var pendingCalls: [Int: (Result<JSONValue, Error>) -> Void] = [:]
    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var timerWorkItems: [Int: DispatchWorkItem] = [:]
    private var onLxInited: (@Sendable (String) -> Void)?

    public init(
        label: String,
        httpClient: any HTTPBridgeClient,
        userVariablesProvider: @escaping @Sendable () -> [String: String] = { [:] },
        timeoutSeconds: TimeInterval = 15
    ) throws {
        self.queue = DispatchQueue(label: "com.hjz101.music.js.\(label)")
        self.httpClient = httpClient
        self.userVariablesProvider = userVariablesProvider
        self.timeoutSeconds = timeoutSeconds

        let coreShim = try Self.loadBundledShim(named: "core-shims")
        var initError: Error?
        queue.sync {
            let virtualMachine = JSVirtualMachine()!
            let ctx = JSContext(virtualMachine: virtualMachine)!
            self.vm = virtualMachine
            self.context = ctx
            ctx.exceptionHandler = { [weak self] _, exception in
                guard let self, let msg = exception?.toString() else { return }
                self.appendLog(level: "error", rawMessage: "[JSException] \(msg)")
            }
            self.installHostBridges(into: ctx)
            ctx.evaluateScript(coreShim, withSourceURL: URL(string: "music-shim:///core-shims.js"))
            if let ex = ctx.exception {
                initError = PluginError.invalidScript(ex.toString() ?? "core-shims failed")
                ctx.exception = nil
            }
        }
        if let initError {
            throw initError
        }
    }

    deinit {
        stateLock.lock()
        let tasks = activeTasks.values
        let timers = timerWorkItems.values
        activeTasks.removeAll()
        timerWorkItems.removeAll()
        stateLock.unlock()
        tasks.forEach { $0.cancel() }
        timers.forEach { $0.cancel() }
    }

    public func recentLogs() -> [PluginLogEntry] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return logs
    }

    func setLxInitedHandler(_ handler: @escaping @Sendable (String) -> Void) {
        stateLock.lock()
        onLxInited = handler
        stateLock.unlock()
    }

    func loadBootstrap(named name: String) throws {
        let code = try Self.loadBundledShim(named: name)
        try evaluateSync(code, sourceURL: "music-shim:///\(name).js")
    }

    @discardableResult
    func evaluateSync(_ script: String, sourceURL: String? = nil) throws -> JSValue? {
        var result: JSValue?
        var evalError: Error?
        queue.sync {
            context.exception = nil
            if let sourceURL, let url = URL(string: sourceURL) {
                result = context.evaluateScript(script, withSourceURL: url)
            } else {
                result = context.evaluateScript(script)
            }
            if let ex = context.exception {
                let message = LogRedactor.redact(ex.toString() ?? "Unknown JS error")
                evalError = PluginError.invalidScript(message)
                context.exception = nil
            }
        }
        if let evalError {
            throw evalError
        }
        return result
    }

    func callFunctionSync(_ name: String, arguments: [Any]) throws -> String {
        var output = ""
        var callError: Error?
        queue.sync {
            context.exception = nil
            guard let fn = context.objectForKeyedSubscript(name), !fn.isUndefined else {
                callError = PluginError.executionFailed("JS function not found: \(name)")
                return
            }
            let ret = fn.call(withArguments: arguments)
            if let ex = context.exception {
                callError = PluginError.invalidScript(LogRedactor.redact(ex.toString() ?? "JS error"))
                context.exception = nil
                return
            }
            output = ret?.toString() ?? ""
        }
        if let callError {
            throw callError
        }
        return output
    }

    func callAsyncFunction(_ name: String, argumentsPrefix: [String]) async throws -> JSONValue {
        let callId = allocateCallId()
        let timeoutNs = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000)

        return try await withThrowingTaskGroup(of: JSONValue.self) { group in
            group.addTask { [self] in
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, Error>) in
                        let resumeOnce = ResumeOnceBox(continuation: continuation)
                        self.registerPendingCall(id: callId) { result in
                            resumeOnce.resume(with: result)
                        }
                        self.queue.async {
                            self.context.exception = nil
                            guard let fn = self.context.objectForKeyedSubscript(name), !fn.isUndefined else {
                                self.completePendingCall(id: callId, result: .failure(PluginError.executionFailed("Missing JS entrypoint \(name)")))
                                return
                            }
                            var args: [Any] = [callId]
                            args.append(contentsOf: argumentsPrefix)
                            _ = fn.call(withArguments: args)
                            if let ex = self.context.exception {
                                let msg = LogRedactor.redact(ex.toString() ?? "JS exception")
                                self.context.exception = nil
                                self.completePendingCall(id: callId, result: .failure(PluginError.executionFailed(msg)))
                            }
                        }
                    }
                } onCancel: {
                    self.completePendingCall(id: callId, result: .failure(CancellationError()))
                }
            }

            group.addTask {
                try await Task.sleep(nanoseconds: timeoutNs)
                throw PluginError.timeout
            }

            do {
                guard let value = try await group.next() else {
                    throw PluginError.timeout
                }
                group.cancelAll()
                return value
            } catch {
                group.cancelAll()
                self.completePendingCall(id: callId, result: .failure(error))
                self.cancelActiveHttpTasks()
                throw error
            }
        }
    }

    // MARK: - Host Bridges

    private func installHostBridges(into ctx: JSContext) {
        let nativeLog: @convention(block) (String, String) -> Void = { [weak self] level, message in
            self?.appendLog(level: level, rawMessage: message)
        }
        ctx.setObject(nativeLog, forKeyedSubscript: "__nativeLog" as NSString)

        let nativeGetUserVars: @convention(block) () -> String = { [weak self] in
            guard let self else { return "{}" }
            let vars = self.userVariablesProvider()
            guard let data = try? JSONSerialization.data(withJSONObject: vars),
                  let str = String(data: data, encoding: .utf8) else {
                return "{}"
            }
            return str
        }
        ctx.setObject(nativeGetUserVars, forKeyedSubscript: "__nativeGetUserVariables" as NSString)

        let nativeCrypto: @convention(block) (String, String) -> String = { op, payload in
            NativeCryptoBridge.execute(op: op, payloadJSON: payload)
        }
        ctx.setObject(nativeCrypto, forKeyedSubscript: "__nativeCrypto" as NSString)

        let nativeSetTimeout: @convention(block) (Int, Double) -> Void = { [weak self] id, delayMs in
            guard let self else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.removeTimer(id: id)
                _ = self.context.objectForKeyedSubscript("__hostFireTimer")?.call(withArguments: [id])
            }
            self.storeTimer(id: id, workItem: work)
            self.queue.asyncAfter(deadline: .now() + max(0, delayMs) / 1000.0, execute: work)
        }
        ctx.setObject(nativeSetTimeout, forKeyedSubscript: "__nativeSetTimeout" as NSString)

        let nativeClearTimeout: @convention(block) (Int) -> Void = { [weak self] id in
            self?.cancelTimer(id: id)
        }
        ctx.setObject(nativeClearTimeout, forKeyedSubscript: "__nativeClearTimeout" as NSString)

        let nativeHttp: @convention(block) (String, Int) -> Void = { [weak self] requestJson, callbackId in
            self?.handleNativeHttp(requestJson: requestJson, callbackId: callbackId)
        }
        ctx.setObject(nativeHttp, forKeyedSubscript: "__nativeHttpRequest" as NSString)

        let resolveCall: @convention(block) (Int, String) -> Void = { [weak self] callId, payloadJson in
            self?.handleResolveCall(callId: callId, payloadJson: payloadJson)
        }
        ctx.setObject(resolveCall, forKeyedSubscript: "__hostResolveCall" as NSString)

        let lxInited: @convention(block) (String) -> Void = { [weak self] payloadJson in
            guard let self else { return }
            self.stateLock.lock()
            let handler = self.onLxInited
            self.stateLock.unlock()
            handler?(payloadJson)
        }
        ctx.setObject(lxInited, forKeyedSubscript: "__hostLxInited" as NSString)
    }

    private func handleNativeHttp(requestJson: String, callbackId: Int) {
        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.removeTask(id: callbackId) }

            let payload: [String: Any]
            do {
                guard let data = requestJson.data(using: .utf8),
                      let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let urlStr = dict["url"] as? String,
                      let url = URL(string: urlStr) else {
                    throw PluginError.invalidResponse("无效请求 URL")
                }

                let scheme = (url.scheme ?? "").lowercased()
                guard scheme == "http" || scheme == "https" else {
                    throw PluginError.disallowedURLScheme(scheme.isEmpty ? "<empty>" : scheme)
                }

                let method = (dict["method"] as? String ?? "GET").uppercased()
                var headers: [String: String] = [:]
                if let rawHeaders = dict["headers"] as? [String: Any] {
                    for (k, v) in rawHeaders {
                        if let s = v as? String {
                            headers[k] = s
                        } else if let n = v as? NSNumber {
                            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                                headers[k] = n.boolValue ? "true" : "false"
                            } else {
                                headers[k] = n.stringValue
                            }
                        } else if !(v is NSNull) {
                            headers[k] = String(describing: v)
                        }
                    }
                }
                let bodyStr = dict["body"] as? String
                let timeoutMs = dict["timeoutMs"] as? Double ?? (self.timeoutSeconds * 1000.0)
                let followMax = dict["followMax"] as? Int ?? 5

                let bridgeReq = HTTPBridgeRequest(
                    url: url,
                    method: method,
                    headers: headers,
                    body: bodyStr.map { Data($0.utf8) },
                    timeoutSeconds: min(self.timeoutSeconds, max(1, timeoutMs / 1000.0)),
                    followMax: followMax
                )

                let resp = try await self.httpClient.send(bridgeReq)
                payload = [
                    "ok": true,
                    "statusCode": resp.statusCode,
                    "headers": resp.headers,
                    "body": resp.body
                ]
            } catch let err as PluginError {
                let code: String
                if case .disallowedURLScheme = err {
                    code = "DISALLOWED_SCHEME"
                } else {
                    code = "PLUGIN_ERROR"
                }
                payload = [
                    "ok": false,
                    "error": LogRedactor.redact(err.localizedDescription),
                    "errorCode": code
                ]
            } catch {
                payload = [
                    "ok": false,
                    "error": LogRedactor.redact(error.localizedDescription),
                    "errorCode": "NETWORK_ERROR"
                ]
            }

            let respJson: String
            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let str = String(data: data, encoding: .utf8) {
                respJson = str
            } else {
                respJson = #"{"ok":false,"error":"Failed to serialize HTTP response"}"#
            }

            self.queue.async {
                _ = self.context.objectForKeyedSubscript("__hostResolveHttp")?.call(withArguments: [callbackId, respJson])
            }
        }
        storeTask(id: callbackId, task: task)
    }

    private func handleResolveCall(callId: Int, payloadJson: String) {
        guard let data = payloadJson.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            completePendingCall(id: callId, result: .failure(PluginError.invalidResponse("无法解析插件返回值")))
            return
        }
        let ok = dict["ok"] as? Bool ?? false
        if ok {
            let value = JSONValue(foundationObject: dict["value"])
            completePendingCall(id: callId, result: .success(value))
        } else {
            let code = dict["code"] as? String
            let message = LogRedactor.redact(dict["error"] as? String ?? "插件执行失败")
            if code == "UNSUPPORTED" {
                completePendingCall(id: callId, result: .failure(PluginError.unsupportedCapability))
            } else if message.contains("非法") || message.contains("DISALLOWED_SCHEME") {
                completePendingCall(id: callId, result: .failure(PluginError.disallowedURLScheme(message)))
            } else {
                completePendingCall(id: callId, result: .failure(PluginError.executionFailed(message)))
            }
        }
    }

    private func appendLog(level: String, rawMessage: String) {
        let redacted = LogRedactor.redact(rawMessage)
        stateLock.lock()
        logs.append(PluginLogEntry(level: level, message: redacted))
        if logs.count > maxLogEntries {
            logs.removeFirst(logs.count - maxLogEntries)
        }
        stateLock.unlock()
    }

    private func allocateCallId() -> Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        let id = nextCallId
        nextCallId += 1
        return id
    }

    private func registerPendingCall(id: Int, handler: @escaping (Result<JSONValue, Error>) -> Void) {
        stateLock.lock()
        pendingCalls[id] = handler
        stateLock.unlock()
    }

    private func completePendingCall(id: Int, result: Result<JSONValue, Error>) {
        stateLock.lock()
        let handler = pendingCalls.removeValue(forKey: id)
        stateLock.unlock()
        handler?(result)
    }

    private func storeTask(id: Int, task: Task<Void, Never>) {
        stateLock.lock()
        activeTasks[id] = task
        stateLock.unlock()
    }

    private func removeTask(id: Int) {
        stateLock.lock()
        activeTasks.removeValue(forKey: id)
        stateLock.unlock()
    }

    private func cancelActiveHttpTasks() {
        stateLock.lock()
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        stateLock.unlock()
        tasks.forEach { $0.cancel() }
    }

    private func storeTimer(id: Int, workItem: DispatchWorkItem) {
        stateLock.lock()
        timerWorkItems[id] = workItem
        stateLock.unlock()
    }

    private func removeTimer(id: Int) {
        stateLock.lock()
        timerWorkItems.removeValue(forKey: id)
        stateLock.unlock()
    }

    private func cancelTimer(id: Int) {
        stateLock.lock()
        let item = timerWorkItems.removeValue(forKey: id)
        stateLock.unlock()
        item?.cancel()
    }

    private static func loadBundledShim(named name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: "js", subdirectory: "JSShims") else {
            throw PluginError.invalidScript("Missing bundled JS shim: \(name).js")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

private final class ResumeOnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<JSONValue, Error>?

    init(continuation: CheckedContinuation<JSONValue, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<JSONValue, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}
