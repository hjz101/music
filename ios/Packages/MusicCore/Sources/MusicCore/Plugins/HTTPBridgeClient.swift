import Foundation

public struct HTTPBridgeRequest: Sendable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public let timeoutSeconds: TimeInterval
    public let followMax: Int

    public init(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeoutSeconds: TimeInterval = 15,
        followMax: Int = 5
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutSeconds = timeoutSeconds
        self.followMax = followMax
    }
}

public struct HTTPBridgeResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: String

    public init(statusCode: Int, headers: [String: String] = [:], body: String) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public protocol HTTPBridgeClient: Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse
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

        let delegate = RedirectLimitingDelegate(maxRedirects: max(0, request.followMax))
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = urlRequest.timeoutInterval
        config.timeoutIntervalForResource = urlRequest.timeoutInterval
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else {
            throw PluginError.invalidResponse("非 HTTP 响应")
        }

        var responseHeaders: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            responseHeaders[String(describing: k)] = String(describing: v)
        }

        let bodyText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        return HTTPBridgeResponse(
            statusCode: http.statusCode,
            headers: responseHeaders,
            body: bodyText
        )
    }
}

private final class RedirectLimitingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let maxRedirects: Int
    private let lock = NSLock()
    private var redirectCount = 0

    init(maxRedirects: Int) {
        self.maxRedirects = maxRedirects
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let scheme = (request.url?.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            completionHandler(nil)
            return
        }
        lock.lock()
        let allowed = redirectCount < maxRedirects
        if allowed { redirectCount += 1 }
        lock.unlock()
        completionHandler(allowed ? request : nil)
    }
}
