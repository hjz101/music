import Foundation

public enum HTTPBridgeError: Error, LocalizedError, Equatable, Sendable {
    case responseTooLarge(maxBytes: Int)

    public var errorDescription: String? {
        switch self {
        case .responseTooLarge(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "HTTP 响应体积超过上限（最大 \(mb) MB）"
        }
    }
}

public struct HTTPBridgeRequest: Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let timeoutSeconds: TimeInterval
    public let followMax: Int
    public let maxResponseBytes: Int?

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeoutSeconds: TimeInterval = 15,
        followMax: Int = 5,
        maxResponseBytes: Int? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutSeconds = timeoutSeconds
        self.followMax = followMax
        self.maxResponseBytes = maxResponseBytes
    }
}

public struct HTTPBridgeResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: String
    public let bodyData: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: String) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.bodyData = Data(body.utf8)
    }

    public init(statusCode: Int, headers: [String: String] = [:], bodyData: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.bodyData = bodyData
        self.body = String(data: bodyData, encoding: .utf8)
            ?? String(data: bodyData, encoding: .isoLatin1)
            ?? ""
    }
}

public protocol HTTPBridgeClient: Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse
}

public enum HTTPBridgeRedirectPolicy {
    private static let sensitiveHeaderNames: Set<String> = [
        "authorization",
        "cookie",
        "proxy-authorization",
        "x-api-key"
    ]

    /// Evaluates an HTTP redirect: blocks non-HTTP(S) schemes, blocks HTTPS->HTTP downgrades,
    /// enforces `maxRedirects`, and strips credential headers whenever origin changes.
    public static func evaluate(
        originalURL: URL?,
        newRequest: URLRequest,
        redirectCount: Int,
        maxRedirects: Int
    ) -> URLRequest? {
        guard redirectCount < max(0, maxRedirects),
              let targetURL = newRequest.url,
              let targetScheme = targetURL.scheme?.lowercased(),
              targetScheme == "http" || targetScheme == "https" else {
            return nil
        }

        if let originalURL,
           let originalScheme = originalURL.scheme?.lowercased() {
            // Never downgrade HTTPS to plaintext HTTP on redirect.
            if originalScheme == "https", targetScheme == "http" {
                return nil
            }
            if !isSameOrigin(originalURL, targetURL) {
                var sanitized = newRequest
                if let existingHeaders = sanitized.allHTTPHeaderFields {
                    for key in existingHeaders.keys where sensitiveHeaderNames.contains(key.lowercased()) {
                        sanitized.setValue(nil, forHTTPHeaderField: key)
                    }
                }
                return sanitized
            }
        }
        return newRequest
    }

    public static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        let lhsScheme = (lhs.scheme ?? "").lowercased()
        let rhsScheme = (rhs.scheme ?? "").lowercased()
        guard lhsScheme == rhsScheme else { return false }
        let lhsHost = (lhs.host ?? "").lowercased()
        let rhsHost = (rhs.host ?? "").lowercased()
        guard !lhsHost.isEmpty, lhsHost == rhsHost else { return false }
        let lhsPort = lhs.port ?? defaultPort(for: lhsScheme)
        let rhsPort = rhs.port ?? defaultPort(for: rhsScheme)
        return lhsPort == rhsPort
    }

    private static func defaultPort(for scheme: String) -> Int {
        scheme == "https" ? 443 : 80
    }
}

public final class URLSessionHTTPBridgeClient: HTTPBridgeClient, @unchecked Sendable {
    private let routingStore: NetworkProxyRoutingStore?
    private let proxyCacheLock = NSLock()
    private var cachedProxySessions: [String: (session: URLSession, delegate: MultiplexedBridgeSessionDelegate)] = [:]

    public init(routingStore: NetworkProxyRoutingStore? = nil) {
        self.routingStore = routingStore
    }

    deinit {
        let sessions = proxyCacheLock.withLock { () -> [URLSession] in
            let all = cachedProxySessions.values.map(\.session)
            cachedProxySessions.removeAll()
            return all
        }
        for session in sessions {
            session.invalidateAndCancel()
        }
    }

    public func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        try Task.checkCancellation()
        let work = Task { try await perform(request) }
        let observer = NotificationCenter.default.addObserver(forName: AppExperienceModesStore.wentOffline,
                                                               object: nil, queue: nil) { _ in work.cancel() }
        defer { NotificationCenter.default.removeObserver(observer) }
        if AppExperienceModesStore.isOffline { work.cancel() }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func perform(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        try Task.checkCancellation()
        let originalScheme = (request.url.scheme ?? "").lowercased()
        guard originalScheme == "http" || originalScheme == "https" else {
            throw PluginError.disallowedURLScheme(originalScheme.isEmpty ? "<empty>" : originalScheme)
        }

        let decision = routingStore?.resolve(for: request.url)
            ?? NetworkProxyRoutingStore.resolveShared(for: request.url)
        let effectiveScheme = (decision.effectiveURL.scheme ?? "").lowercased()
        guard effectiveScheme == "http" || effectiveScheme == "https" else {
            throw PluginError.disallowedURLScheme(effectiveScheme.isEmpty ? "<empty>" : effectiveScheme)
        }

        var urlRequest = URLRequest(url: decision.effectiveURL)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = max(1, min(request.timeoutSeconds, 60))
        urlRequest.httpBody = request.body
        for (k, v) in request.headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }
        if let proxyAuth = decision.proxyAuthorizationHeaderValue(),
           urlRequest.value(forHTTPHeaderField: "Proxy-Authorization") == nil {
            urlRequest.setValue(proxyAuth, forHTTPHeaderField: "Proxy-Authorization")
        }

        let maxBytes = request.maxResponseBytes.map { max(1, $0) }
        let maxRedirects = max(0, request.followMax)

        let (data, http): (Data, HTTPURLResponse)
        if let cacheKey = decision.sessionCacheKey,
           let proxyDict = decision.makeConnectionProxyDictionary() {
            let entry = cachedProxySession(for: cacheKey, proxyDictionary: proxyDict)
            (data, http) = try await entry.delegate.execute(
                request: urlRequest,
                on: entry.session,
                maxRedirects: maxRedirects,
                maxResponseBytes: maxBytes
            )
        } else {
            let delegate = BoundedBridgeSessionDelegate(
                maxRedirects: maxRedirects,
                maxResponseBytes: maxBytes
            )
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = urlRequest.timeoutInterval
            config.timeoutIntervalForResource = urlRequest.timeoutInterval
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

            defer { session.finishTasksAndInvalidate() }
            (data, http) = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    delegate.start(continuation: continuation)
                    let task = session.dataTask(with: urlRequest)
                    delegate.attach(task: task)
                    task.resume()
                }
            } onCancel: {
                delegate.cancel()
            }
        }

        var responseHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            responseHeaders[String(describing: k)] = String(describing: v)
        }

        return HTTPBridgeResponse(
            statusCode: http.statusCode,
            headers: responseHeaders,
            bodyData: data
        )
    }

    private func cachedProxySession(
        for key: String,
        proxyDictionary: [AnyHashable: Any]
    ) -> (session: URLSession, delegate: MultiplexedBridgeSessionDelegate) {
        proxyCacheLock.withLock {
            if let existing = cachedProxySessions[key] {
                return existing
            }
            // Keep cache bounded to prevent unbounded session growth when users experiment with proxies.
            if cachedProxySessions.count >= 8, let oldestKey = cachedProxySessions.keys.first {
                let evicted = cachedProxySessions.removeValue(forKey: oldestKey)
                evicted?.session.finishTasksAndInvalidate()
            }
            let delegate = MultiplexedBridgeSessionDelegate()
            let config = URLSessionConfiguration.ephemeral
            config.connectionProxyDictionary = proxyDictionary
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 60
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            let entry = (session: session, delegate: delegate)
            cachedProxySessions[key] = entry
            return entry
        }
    }
}

private final class MultiplexedBridgeSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class TaskState {
        let maxRedirects: Int
        let maxResponseBytes: Int?
        var redirectCount = 0
        var httpResponse: HTTPURLResponse?
        var buffer = Data()
        var overflowedLimit: Int?
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        weak var task: URLSessionDataTask?
        var isFinished = false

        init(maxRedirects: Int, maxResponseBytes: Int?) {
            self.maxRedirects = maxRedirects
            self.maxResponseBytes = maxResponseBytes
        }
    }

    private let lock = NSLock()
    private var statesByTaskId: [Int: TaskState] = [:]

    func execute(
        request: URLRequest,
        on session: URLSession,
        maxRedirects: Int,
        maxResponseBytes: Int?
    ) async throws -> (Data, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        let taskId = task.taskIdentifier
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let state = TaskState(maxRedirects: maxRedirects, maxResponseBytes: maxResponseBytes)
                state.continuation = continuation
                state.task = task
                lock.withLock {
                    statesByTaskId[taskId] = state
                }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            let activeTask = lock.withLock { statesByTaskId[taskId]?.task }
            activeTask?.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let nextRequest: URLRequest? = lock.withLock {
            guard let state = statesByTaskId[task.taskIdentifier] else { return nil }
            guard let evaluated = HTTPBridgeRedirectPolicy.evaluate(
                originalURL: task.originalRequest?.url,
                newRequest: request,
                redirectCount: state.redirectCount,
                maxRedirects: state.maxRedirects
            ) else {
                return nil
            }
            state.redirectCount += 1
            return evaluated
        }
        completionHandler(nextRequest)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(taskId: dataTask.taskIdentifier, with: .failure(PluginError.invalidResponse("非 HTTP 响应")))
            completionHandler(.cancel)
            return
        }
        let overflowLimit: Int? = lock.withLock {
            guard let state = statesByTaskId[dataTask.taskIdentifier] else { return nil }
            if let maxBytes = state.maxResponseBytes,
               http.expectedContentLength > 0,
               http.expectedContentLength > Int64(maxBytes) {
                state.overflowedLimit = maxBytes
                return maxBytes
            }
            state.httpResponse = http
            return nil
        }
        if let overflowLimit {
            finish(taskId: dataTask.taskIdentifier, with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: overflowLimit)))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let exceeded: Int? = lock.withLock {
            guard let state = statesByTaskId[dataTask.taskIdentifier], !state.isFinished else { return nil }
            if let maxBytes = state.maxResponseBytes, state.buffer.count + data.count > maxBytes {
                state.overflowedLimit = maxBytes
                return maxBytes
            }
            state.buffer.append(data)
            return nil
        }
        if let exceeded {
            finish(taskId: dataTask.taskIdentifier, with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: exceeded)))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let snapshot: (Data, HTTPURLResponse?, Int?)? = lock.withLock {
            guard let state = statesByTaskId[task.taskIdentifier] else { return nil }
            return (state.buffer, state.httpResponse, state.overflowedLimit)
        }
        guard let snapshot else { return }
        if let limit = snapshot.2 {
            finish(taskId: task.taskIdentifier, with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: limit)))
            return
        }
        if let error {
            finish(taskId: task.taskIdentifier, with: .failure(error))
            return
        }
        guard let http = snapshot.1 else {
            finish(taskId: task.taskIdentifier, with: .failure(PluginError.invalidResponse("非 HTTP 响应")))
            return
        }
        finish(taskId: task.taskIdentifier, with: .success((snapshot.0, http)))
    }

    private func finish(taskId: Int, with result: Result<(Data, HTTPURLResponse), Error>) {
        let cont: CheckedContinuation<(Data, HTTPURLResponse), Error>? = lock.withLock {
            guard let state = statesByTaskId.removeValue(forKey: taskId), !state.isFinished else { return nil }
            state.isFinished = true
            let c = state.continuation
            state.continuation = nil
            return c
        }
        cont?.resume(with: result)
    }
}

private final class BoundedBridgeSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxRedirects: Int
    private let maxResponseBytes: Int?
    private let lock = NSLock()
    private var redirectCount = 0
    private var httpResponse: HTTPURLResponse?
    private var buffer = Data()
    private var overflowedLimit: Int?
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private weak var activeTask: URLSessionDataTask?
    private var isFinished = false

    init(maxRedirects: Int, maxResponseBytes: Int?) {
        self.maxRedirects = maxRedirects
        self.maxResponseBytes = maxResponseBytes
    }

    func start(continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) {
        lock.withLock {
            self.continuation = continuation
        }
    }

    func attach(task: URLSessionDataTask) {
        lock.withLock {
            self.activeTask = task
        }
    }

    func cancel() {
        let task = lock.withLock { activeTask }
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let nextRequest: URLRequest? = lock.withLock {
            guard let evaluated = HTTPBridgeRedirectPolicy.evaluate(
                originalURL: task.originalRequest?.url,
                newRequest: request,
                redirectCount: redirectCount,
                maxRedirects: maxRedirects
            ) else {
                return nil
            }
            redirectCount += 1
            return evaluated
        }
        completionHandler(nextRequest)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(with: .failure(PluginError.invalidResponse("非 HTTP 响应")))
            completionHandler(.cancel)
            return
        }
        if let maxBytes = maxResponseBytes,
           http.expectedContentLength > 0,
           http.expectedContentLength > Int64(maxBytes) {
            lock.withLock { overflowedLimit = maxBytes }
            finish(with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: maxBytes)))
            completionHandler(.cancel)
            return
        }
        lock.withLock {
            httpResponse = http
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let exceeded: Int? = lock.withLock {
            guard !isFinished else { return nil }
            if let maxBytes = maxResponseBytes, buffer.count + data.count > maxBytes {
                overflowedLimit = maxBytes
                return maxBytes
            }
            buffer.append(data)
            return nil
        }
        if let exceeded {
            finish(with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: exceeded)))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let state: (Data, HTTPURLResponse?, Int?) = lock.withLock {
            (buffer, httpResponse, overflowedLimit)
        }
        if let limit = state.2 {
            finish(with: .failure(HTTPBridgeError.responseTooLarge(maxBytes: limit)))
            return
        }
        if let error {
            finish(with: .failure(error))
            return
        }
        guard let http = state.1 else {
            finish(with: .failure(PluginError.invalidResponse("非 HTTP 响应")))
            return
        }
        finish(with: .success((state.0, http)))
    }

    private func finish(with result: Result<(Data, HTTPURLResponse), Error>) {
        let cont: CheckedContinuation<(Data, HTTPURLResponse), Error>? = lock.withLock {
            guard !isFinished else { return nil }
            isFinished = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(with: result)
    }
}
