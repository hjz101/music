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
    public init() {}

    public func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        let scheme = (request.url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            throw PluginError.disallowedURLScheme(scheme.isEmpty ? "<empty>" : scheme)
        }

        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = max(1, min(request.timeoutSeconds, 60))
        urlRequest.httpBody = request.body
        for (k, v) in request.headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        let maxBytes = request.maxResponseBytes.map { max(1, $0) }
        let delegate = BoundedBridgeSessionDelegate(
            maxRedirects: max(0, request.followMax),
            maxResponseBytes: maxBytes
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = urlRequest.timeoutInterval
        config.timeoutIntervalForResource = urlRequest.timeoutInterval
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

        let (data, http): (Data, HTTPURLResponse) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(continuation: continuation)
                let task = session.dataTask(with: urlRequest)
                delegate.attach(task: task)
                task.resume()
            }
        } onCancel: {
            delegate.cancel()
        }
        session.finishTasksAndInvalidate()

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
