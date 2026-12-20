import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers

public final class StreamCacheManager: @unchecked Sendable {
    public static let cacheScheme = "music-cache"

    private struct CacheEntry: Codable {
        let key: String
        let fileName: String
        let byteSize: Int64
        let contentType: String?
        let qualityRaw: String
        var lastAccessedAt: Date
    }

    public let directory: URL
    private let lock = NSLock()
    private var _maxBytes: Int64
    private var _activeKey: String?
    private var entries: [String: CacheEntry] = [:]

    public var activeKey: String? {
        get { lock.withLock { _activeKey } }
        set { lock.withLock { _activeKey = newValue } }
    }

    public var maxBytes: Int64 {
        get { lock.withLock { _maxBytes } }
        set { setMaxBytes(newValue, excludingKey: activeKey) }
    }

    public func setMaxBytes(_ bytes: Int64, excludingKey: String? = nil) {
        lock.withLock { _maxBytes = max(1, bytes) }
        evictIfNeeded(excludingKey: excludingKey)
    }

    public init(directory: URL, maxBytes: Int64 = 1_073_741_824) {
        self.directory = directory
        self._maxBytes = max(1, maxBytes)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadIndex()
    }

    public func cacheKey(for track: Track, quality: AudioQuality) -> String {
        let qualityTag: String
        switch track.sourceKind {
        case .webdav, .opensubsonic, .jellyfin, .plex, .podcast:
            qualityTag = "native"
        case .plugin, .local:
            qualityTag = quality.rawValue
        }
        let raw = "\(track.sourceId)::\(track.id)::\(qualityTag)"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func isCacheable(source: ResolvedMediaSource) -> Bool {
        guard !source.isLocalFile else { return false }
        let scheme = (source.url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return false }
        if URLSessionFileDownloadTransport.isHLSURL(source.url) {
            return false
        }
        return true
    }

    public func makeCachingURL(from originalURL: URL) -> URL? {
        guard var components = URLComponents(url: originalURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = Self.cacheScheme
        return components.url
    }

    public func completeCachedSource(for track: Track, quality: AudioQuality) -> ResolvedMediaSource? {
        // Check requested quality first, then any cached higher quality (avoids re-downloading over cellular),
        // then lower fallback qualities when original playback downgraded.
        let higherOrEqual = AudioQuality.allCases.filter { $0 >= quality }.sorted()
        let lowerFallback = quality.fallbackChain().filter { $0 < quality }
        let candidates = higherOrEqual + lowerFallback

        return lock.withLock {
            for candidateQuality in candidates {
                let key = cacheKey(for: track, quality: candidateQuality)
                guard var entry = entries[key] else { continue }
                let fileURL = directory.appendingPathComponent(entry.fileName)
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    entries.removeValue(forKey: key)
                    saveIndexLocked()
                    continue
                }
                entry.lastAccessedAt = Date()
                entries[key] = entry
                saveIndexLocked()
                return ResolvedMediaSource(
                    url: fileURL,
                    headers: [:],
                    quality: AudioQuality(rawValue: entry.qualityRaw) ?? candidateQuality,
                    contentLength: entry.byteSize,
                    isLocalFile: true,
                    resolverId: "cache"
                )
            }
            return nil
        }
    }

    public func storeComplete(
        data: Data,
        forKey key: String,
        fileExtension: String,
        contentType: String?,
        quality: AudioQuality,
        resolverId: String
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = fileExtension.isEmpty ? "mp3" : fileExtension.lowercased()
        let fileName = "\(key).\(ext)"
        let fileURL = directory.appendingPathComponent(fileName)
        let oldFileName: String? = lock.withLock { entries[key]?.fileName }
        try data.write(to: fileURL, options: [.atomic])
        if let oldFileName, oldFileName != fileName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(oldFileName))
        }

        lock.withLock {
            entries[key] = CacheEntry(
                key: key,
                fileName: fileName,
                byteSize: Int64(data.count),
                contentType: contentType,
                qualityRaw: quality.rawValue,
                lastAccessedAt: Date()
            )
            saveIndexLocked()
        }
        evictIfNeeded(excludingKey: key)
    }

    public func storeCompleteFile(
        from tempFileURL: URL,
        byteSize: Int64,
        forKey key: String,
        fileExtension: String,
        contentType: String?,
        quality: AudioQuality
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = fileExtension.isEmpty ? "mp3" : fileExtension.lowercased()
        let fileName = "\(key).\(ext)"
        let fileURL = directory.appendingPathComponent(fileName)
        let oldFileName: String? = lock.withLock { entries[key]?.fileName }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        try FileManager.default.moveItem(at: tempFileURL, to: fileURL)
        if let oldFileName, oldFileName != fileName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(oldFileName))
        }

        lock.withLock {
            entries[key] = CacheEntry(
                key: key,
                fileName: fileName,
                byteSize: byteSize,
                contentType: contentType,
                qualityRaw: quality.rawValue,
                lastAccessedAt: Date()
            )
            saveIndexLocked()
        }
        evictIfNeeded(excludingKey: key)
    }

    public func currentUsageBytes() -> Int64 {
        lock.withLock {
            entries.values.reduce(0) { $0 + $1.byteSize }
        }
    }

    public func evictIfNeeded(excludingKey: String? = nil) {
        lock.withLock {
            var total = entries.values.reduce(0) { $0 + $1.byteSize }
            guard total > _maxBytes else { return }

            var protectedKeys: Set<String> = []
            if let k = excludingKey { protectedKeys.insert(k) }
            if let a = _activeKey { protectedKeys.insert(a) }

            let sortedOldest = entries.values
                .filter { !protectedKeys.contains($0.key) }
                .sorted { $0.lastAccessedAt < $1.lastAccessedAt }

            for entry in sortedOldest {
                if total <= _maxBytes { break }
                let fileURL = directory.appendingPathComponent(entry.fileName)
                try? FileManager.default.removeItem(at: fileURL)
                entries.removeValue(forKey: entry.key)
                total -= entry.byteSize
            }
            saveIndexLocked()
        }
    }

    public func clearAll() throws {
        try lock.withLock {
            for entry in entries.values {
                let fileURL = directory.appendingPathComponent(entry.fileName)
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
            }
            entries.removeAll()
            saveIndexLocked()
        }
    }

    private var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else {
            return
        }
        lock.withLock {
            entries = decoded.filter { _, entry in
                FileManager.default.fileExists(atPath: directory.appendingPathComponent(entry.fileName).path)
            }
        }
    }

    private func saveIndexLocked() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }
}

public final class CachingResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private final class TaskContext {
        let loadingRequest: AVAssetResourceLoadingRequest
        let upstreamURL: URL
        let requestedOffset: Int64
        let requestedLength: Int
        let requestsAllToEnd: Bool

        var statusCode: Int = 200
        var contentType: String?
        var totalLength: Int64?
        var streamCursor: Int64 = 0
        var isFullFileResponse = false

        init(
            loadingRequest: AVAssetResourceLoadingRequest,
            upstreamURL: URL,
            requestedOffset: Int64,
            requestedLength: Int,
            requestsAllToEnd: Bool
        ) {
            self.loadingRequest = loadingRequest
            self.upstreamURL = upstreamURL
            self.requestedOffset = requestedOffset
            self.requestedLength = requestedLength
            self.requestsAllToEnd = requestsAllToEnd
        }
    }

    private let originalURL: URL
    private let headers: [String: String]
    private let cacheKey: String
    private let quality: AudioQuality
    private let resolverId: String
    private let cacheManager: StreamCacheManager

    private let lock = NSLock()
    private var taskContexts: [Int: TaskContext] = [:]
    private var tasksByRequestId: [ObjectIdentifier: URLSessionDataTask] = [:]

    // Disk-backed progressive cache state (zero giant RAM buffer)
    private var tempCacheFileURL: URL?
    private var tempCacheHandle: FileHandle?
    private var expectedTotalLength: Int64?
    private var detectedContentType: String?
    private var cacheBypassed = false
    private var receivedRanges: [Range<Int64>] = []
    private var didPersistCache = false

    private var activeSession: URLSession?
    private var isInvalidated = false

    private func acquireSessionLocked() -> URLSession? {
        guard !isInvalidated else { return nil }
        if let activeSession { return activeSession }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        let created = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        activeSession = created
        return created
    }

    public init(
        originalURL: URL,
        headers: [String: String],
        cacheKey: String,
        quality: AudioQuality,
        resolverId: String,
        cacheManager: StreamCacheManager
    ) {
        self.originalURL = originalURL
        self.headers = headers
        self.cacheKey = cacheKey
        self.quality = quality
        self.resolverId = resolverId
        self.cacheManager = cacheManager
        super.init()
    }

    /// Cancels all in-flight loading tasks, breaks the `URLSession(delegate: self)` retain cycle,
    /// and cleans up any unpersisted temporary cache file.
    public func invalidate() {
        let (tasks, contexts, existingSession, tempHandle, tempURL): (
            [URLSessionDataTask],
            [TaskContext],
            URLSession?,
            FileHandle?,
            URL?
        ) = lock.withLock {
            guard !isInvalidated else { return ([], [], nil, nil, nil) }
            isInvalidated = true
            let allTasks = Array(tasksByRequestId.values)
            let allContexts = Array(taskContexts.values)
            tasksByRequestId.removeAll()
            taskContexts.removeAll()
            let s = activeSession
            activeSession = nil
            let (handle, url) = detachTempCacheFileLocked()
            return (allTasks, allContexts, s, handle, url)
        }
        Self.closeAndRemoveTempFile(handle: tempHandle, url: tempURL)
        for task in tasks {
            task.cancel()
        }
        for ctx in contexts {
            if !ctx.loadingRequest.isFinished && !ctx.loadingRequest.isCancelled {
                ctx.loadingRequest.finishLoading(with: URLError(.cancelled))
            }
        }
        existingSession?.invalidateAndCancel()
    }

    deinit {
        activeSession?.invalidateAndCancel()
        let (handle, url) = detachTempCacheFileLocked()
        Self.closeAndRemoveTempFile(handle: handle, url: url)
    }

    // MARK: - Testable Helpers

    public static func resolveUpstreamURL(requestURL: URL?, fallbackOriginalURL: URL) -> URL {
        guard let requestURL,
              var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else {
            return fallbackOriginalURL
        }
        if components.scheme == StreamCacheManager.cacheScheme {
            components.scheme = fallbackOriginalURL.scheme ?? "https"
            return components.url ?? fallbackOriginalURL
        }
        return requestURL
    }

    public static func sliceBytesForDelivery(
        chunk: Data,
        streamOffsetBeforeChunk: Int64,
        requestedOffset: Int64,
        requestedLength: Int,
        requestsAllToEnd: Bool
    ) -> Data? {
        let chunkStart = streamOffsetBeforeChunk
        let chunkEnd = chunkStart + Int64(chunk.count)
        let reqStart = requestedOffset
        let reqEnd: Int64 = requestsAllToEnd ? Int64.max : (requestedOffset + Int64(max(0, requestedLength)))

        let overlapStart = max(chunkStart, reqStart)
        let overlapEnd = min(chunkEnd, reqEnd)
        guard overlapEnd > overlapStart else { return nil }

        let localStart = Int(overlapStart - chunkStart)
        let localEnd = Int(overlapEnd - chunkStart)
        return chunk.subdata(in: localStart..<localEnd)
    }

    // MARK: - AVAssetResourceLoaderDelegate

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        let upstreamURL = Self.resolveUpstreamURL(
            requestURL: loadingRequest.request.url,
            fallbackOriginalURL: originalURL
        )
        var req = URLRequest(url: upstreamURL)
        req.httpMethod = "GET"
        var hasUserAgent = false
        for (k, v) in headers {
            if k.caseInsensitiveCompare("User-Agent") == .orderedSame {
                hasUserAgent = true
            }
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !hasUserAgent {
            req.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
        }

        let requestedOffset = loadingRequest.dataRequest?.requestedOffset ?? 0
        let requestedLength = loadingRequest.dataRequest?.requestedLength ?? 0
        let requestsAll = loadingRequest.dataRequest?.requestsAllDataToEndOfResource ?? false

        if let dataRequest = loadingRequest.dataRequest {
            if requestsAll {
                req.setValue("bytes=\(dataRequest.requestedOffset)-", forHTTPHeaderField: "Range")
            } else if dataRequest.requestedLength > 0 {
                let end = dataRequest.requestedOffset + Int64(dataRequest.requestedLength) - 1
                req.setValue("bytes=\(dataRequest.requestedOffset)-\(end)", forHTTPHeaderField: "Range")
            }
        }

        let ctx = TaskContext(
            loadingRequest: loadingRequest,
            upstreamURL: upstreamURL,
            requestedOffset: requestedOffset,
            requestedLength: requestedLength,
            requestsAllToEnd: requestsAll
        )
        let reqId = ObjectIdentifier(loadingRequest)
        let task: URLSessionDataTask? = lock.withLock {
            guard let activeSession = acquireSessionLocked() else { return nil }
            let createdTask = activeSession.dataTask(with: req)
            taskContexts[createdTask.taskIdentifier] = ctx
            tasksByRequestId[reqId] = createdTask
            return createdTask
        }
        guard let task else {
            return false
        }
        task.resume()
        return true
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let reqId = ObjectIdentifier(loadingRequest)
        let task = lock.withLock { tasksByRequestId.removeValue(forKey: reqId) }
        if let task {
            lock.withLock { _ = taskContexts.removeValue(forKey: task.taskIdentifier) }
            task.cancel()
        }
    }

    // MARK: - URLSessionDataDelegate (Incremental Streaming)

    public func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let ctx = lock.withLock({ taskContexts[dataTask.taskIdentifier] }) else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            if !ctx.loadingRequest.isCancelled {
                ctx.loadingRequest.finishLoading(with: DownloadError.httpStatus(code))
            }
            completionHandler(.cancel)
            return
        }

        let effectiveURL = http.url ?? ctx.upstreamURL
        let rawContentType = http.value(forHTTPHeaderField: "Content-Type")
        if Self.isNonAudioErrorContentType(rawContentType) {
            if !ctx.loadingRequest.isCancelled {
                let err = NSError(
                    domain: "MusicCore.StreamCache",
                    code: -1016,
                    userInfo: [NSLocalizedDescriptionKey: "音源返回了非音频页面，请切换音质或音源"]
                )
                ctx.loadingRequest.finishLoading(with: err)
            }
            completionHandler(.cancel)
            return
        }

        ctx.statusCode = http.statusCode
        ctx.contentType = rawContentType
        ctx.totalLength = Self.parseTotalLength(from: http)
        ctx.isFullFileResponse = (http.statusCode == 200)
        ctx.streamCursor = http.statusCode == 206 ? Self.parseRangeStart(from: http) ?? ctx.requestedOffset : 0

        let isHLS = URLSessionFileDownloadTransport.isHLSContentType(ctx.contentType)
            || URLSessionFileDownloadTransport.isHLSURL(effectiveURL)

        if isHLS || ctx.totalLength == nil {
            bypassCache()
        }

        if let infoReq = ctx.loadingRequest.contentInformationRequest {
            let supportsRange = (http.statusCode == 206) || (http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes")
            infoReq.isByteRangeAccessSupported = supportsRange && (ctx.totalLength != nil)
            // Never set a truncated 2-byte contentLength when server omits Content-Length
            if let total = ctx.totalLength {
                infoReq.contentLength = total
            }
            let disposition = http.value(forHTTPHeaderField: "Content-Disposition")
            infoReq.contentType = Self.utiString(
                from: ctx.contentType,
                url: effectiveURL,
                contentDisposition: disposition,
                quality: quality
            )
        }

        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let ctx = lock.withLock({ taskContexts[dataTask.taskIdentifier] }) else { return }
        let chunkOffset = ctx.streamCursor

        if chunkOffset == 0, !data.isEmpty, Self.isLikelyNonAudioErrorPayload(data) {
            bypassCache()
            let removed = lock.withLock { () -> TaskContext? in
                let r = taskContexts.removeValue(forKey: dataTask.taskIdentifier)
                if let req = r?.loadingRequest {
                    tasksByRequestId.removeValue(forKey: ObjectIdentifier(req))
                }
                return r
            }
            if let removed, !removed.loadingRequest.isCancelled, !removed.loadingRequest.isFinished {
                let err = NSError(
                    domain: "MusicCore.StreamCache",
                    code: -1016,
                    userInfo: [NSLocalizedDescriptionKey: "音源返回了非音频错误页（HTML/JSON），请切换音质或音源"]
                )
                removed.loadingRequest.finishLoading(with: err)
            }
            dataTask.cancel()
            return
        }

        ctx.streamCursor += Int64(data.count)

        var shouldCompleteEarly = false
        if !ctx.loadingRequest.isCancelled {
            let needsSlice = ctx.isFullFileResponse && (ctx.requestedOffset > 0 || (!ctx.requestsAllToEnd && ctx.requestedLength > 0))
            if needsSlice {
                if let slice = Self.sliceBytesForDelivery(
                    chunk: data,
                    streamOffsetBeforeChunk: chunkOffset,
                    requestedOffset: ctx.requestedOffset,
                    requestedLength: ctx.requestedLength,
                    requestsAllToEnd: ctx.requestsAllToEnd
                ) {
                    ctx.loadingRequest.dataRequest?.respond(with: slice)
                }
                if !ctx.requestsAllToEnd && ctx.requestedLength > 0 {
                    let reqEnd = ctx.requestedOffset + Int64(ctx.requestedLength)
                    if ctx.streamCursor >= reqEnd {
                        shouldCompleteEarly = true
                    }
                }
            } else {
                ctx.loadingRequest.dataRequest?.respond(with: data)
            }
        }

        if ctx.upstreamURL == originalURL {
            writeChunkToDiskCache(
                data: data,
                offset: chunkOffset,
                totalLength: ctx.totalLength,
                contentType: ctx.contentType
            )
        }

        if shouldCompleteEarly {
            let removed = lock.withLock { () -> TaskContext? in
                let r = taskContexts.removeValue(forKey: dataTask.taskIdentifier)
                if let req = r?.loadingRequest {
                    tasksByRequestId.removeValue(forKey: ObjectIdentifier(req))
                }
                return r
            }
            if let removed, !removed.loadingRequest.isCancelled, !removed.loadingRequest.isFinished {
                removed.loadingRequest.finishLoading()
            }
            dataTask.cancel()
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let ctx = lock.withLock { () -> TaskContext? in
            let removed = taskContexts.removeValue(forKey: task.taskIdentifier)
            if let req = removed?.loadingRequest {
                tasksByRequestId.removeValue(forKey: ObjectIdentifier(req))
            }
            return removed
        }
        guard let ctx, !ctx.loadingRequest.isCancelled else { return }
        if let error {
            ctx.loadingRequest.finishLoading(with: error)
        } else {
            ctx.loadingRequest.finishLoading()
        }
    }

    // MARK: - Disk-Backed Progressive Cache

    private func detachTempCacheFileLocked() -> (FileHandle?, URL?) {
        let handle = tempCacheHandle
        let url = tempCacheFileURL
        tempCacheHandle = nil
        tempCacheFileURL = nil
        return (handle, url)
    }

    private static func closeAndRemoveTempFile(handle: FileHandle?, url: URL?) {
        try? handle?.close()
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func bypassCache() {
        let (handle, url) = lock.withLock { () -> (FileHandle?, URL?) in
            cacheBypassed = true
            return detachTempCacheFileLocked()
        }
        Self.closeAndRemoveTempFile(handle: handle, url: url)
    }

    private func cleanupTempCacheFile() {
        let (handle, url) = lock.withLock { detachTempCacheFileLocked() }
        Self.closeAndRemoveTempFile(handle: handle, url: url)
    }

    private func writeChunkToDiskCache(
        data: Data,
        offset: Int64,
        totalLength: Int64?,
        contentType: String?
    ) {
        let readyToPersist: (URL, Int64, String?)? = lock.withLock {
            guard !cacheBypassed, !didPersistCache else { return nil }
            if URLSessionFileDownloadTransport.isHLSContentType(contentType) {
                cacheBypassed = true
                return nil
            }
            guard let total = totalLength, total > 0, total <= cacheManager.maxBytes else {
                cacheBypassed = true
                return nil
            }
            guard offset >= 0, offset + Int64(data.count) <= total else { return nil }

            if expectedTotalLength == nil {
                expectedTotalLength = total
                detectedContentType = contentType
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sc-part-\(UUID().uuidString).tmp")
                FileManager.default.createFile(atPath: tmp.path, contents: nil)
                guard let handle = try? FileHandle(forWritingTo: tmp) else {
                    cacheBypassed = true
                    return nil
                }
                tempCacheFileURL = tmp
                tempCacheHandle = handle
            }

            guard expectedTotalLength == total, let handle = tempCacheHandle else { return nil }
            do {
                try handle.seek(toOffset: UInt64(offset))
                try handle.write(contentsOf: data)
            } catch {
                cacheBypassed = true
                return nil
            }

            receivedRanges.append(offset..<(offset + Int64(data.count)))
            receivedRanges = Self.mergeRanges(receivedRanges)

            if receivedRanges.count == 1,
               receivedRanges[0].lowerBound == 0,
               receivedRanges[0].upperBound == total,
               let tmp = tempCacheFileURL {
                try? handle.close()
                tempCacheHandle = nil
                tempCacheFileURL = nil
                didPersistCache = true
                return (tmp, total, detectedContentType)
            }
            return nil
        }

        if let (tmpURL, total, ctype) = readyToPersist {
            if let headHandle = try? FileHandle(forReadingFrom: tmpURL) {
                let head = (try? headHandle.read(upToCount: 512)) ?? Data()
                try? headHandle.close()
                if Self.isLikelyNonAudioErrorPayload(head) {
                    try? FileManager.default.removeItem(at: tmpURL)
                    return
                }
            }
            let ext = DownloadManager.inferExtension(url: originalURL, contentType: ctype, quality: quality)
            do {
                try cacheManager.storeCompleteFile(
                    from: tmpURL,
                    byteSize: total,
                    forKey: cacheKey,
                    fileExtension: ext,
                    contentType: ctype,
                    quality: quality
                )
            } catch {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }
    }

    private static func parseTotalLength(from response: HTTPURLResponse) -> Int64? {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let slash = contentRange.lastIndex(of: "/") {
            let totalStr = String(contentRange[contentRange.index(after: slash)...]).trimmingCharacters(in: .whitespaces)
            if totalStr != "*", let total = Int64(totalStr), total > 0 {
                return total
            }
        }
        if response.statusCode == 200,
           let lenStr = response.value(forHTTPHeaderField: "Content-Length"),
           let len = Int64(lenStr), len > 0 {
            return len
        }
        return nil
    }

    private static func parseRangeStart(from response: HTTPURLResponse) -> Int64? {
        guard let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
              let bytesRange = contentRange.range(of: "bytes "),
              let dash = contentRange.firstIndex(of: "-"),
              bytesRange.upperBound < dash else {
            return nil
        }
        return Int64(contentRange[bytesRange.upperBound..<dash].trimmingCharacters(in: .whitespaces))
    }

    public static func isNonAudioErrorContentType(_ mimeType: String?) -> Bool {
        guard let raw = mimeType?.split(separator: ";").first else { return false }
        let mime = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return mime == "text/html"
            || mime == "application/xhtml+xml"
            || mime == "application/json"
            || mime == "text/json"
            || mime == "text/plain"
            || mime == "application/xml"
            || mime == "text/xml"
    }

    /// Detects HTML/XML/JSON error pages disguised under `application/octet-stream` or missing Content-Type
    /// so they never poison the on-disk stream cache or stall AVPlayer.
    public static func isLikelyNonAudioErrorPayload(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        let slice = data.prefix(512)
        let bytes = Array(slice)

        // Known binary audio / container / HLS signatures are never error payloads.
        if bytes.count >= 4 {
            if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) // ID3
                || (bytes[0] == 0x66 && bytes[1] == 0x4C && bytes[2] == 0x61 && bytes[3] == 0x43) // fLaC
                || (bytes[0] == 0x4F && bytes[1] == 0x67 && bytes[2] == 0x67 && bytes[3] == 0x53) // OggS
                || (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46) // RIFF (WAV)
                || (bytes[0] == 0x46 && bytes[1] == 0x4F && bytes[2] == 0x52 && bytes[3] == 0x4D) // FORM (AIFF)
                || (bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3) // EBML (WebM/MKA)
            {
                return false
            }
        }
        if bytes.count >= 8,
           bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 { // ISO BMFF ftyp (M4A/MP4)
            return false
        }
        if bytes.count >= 2, bytes[0] == 0xFF, (bytes[1] & 0xE0) == 0xE0 { // MP3 / ADTS AAC frame sync
            return false
        }

        // Skip optional UTF-8 BOM and leading ASCII whitespace.
        var start = 0
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            start = 3
        }
        while start < bytes.count {
            let b = bytes[start]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                start += 1
            } else {
                break
            }
        }
        guard start < bytes.count else { return false }

        let trimmedData = Data(bytes[start...])
        guard let text = String(data: trimmedData, encoding: .utf8) else {
            return false
        }
        let lower = text.lowercased()
        if lower.hasPrefix("#extm3u") {
            return false
        }
        if lower.hasPrefix("<!doctype html")
            || lower.hasPrefix("<html")
            || lower.hasPrefix("<head")
            || lower.hasPrefix("<body")
            || lower.hasPrefix("<?xml")
            || lower.hasPrefix("<error")
            || lower.hasPrefix("<title")
            || lower.hasPrefix("<script")
            || lower.hasPrefix("<svg")
        {
            return true
        }
        if lower.hasPrefix("{") {
            if lower.contains("\"code\"")
                || lower.contains("\"error\"")
                || lower.contains("\"message\"")
                || lower.contains("\"msg\"")
                || lower.contains("\"status\"")
                || lower.contains("\"err\"")
            {
                return true
            }
        }
        return false
    }

    public static func utiString(
        from mimeType: String?,
        url: URL,
        contentDisposition: String? = nil,
        quality: AudioQuality? = nil
    ) -> String {
        if let rawMime = mimeType?.split(separator: ";").first {
            let mime = rawMime.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch mime {
            case "audio/flac", "audio/x-flac", "application/flac":
                return "org.xiph.flac"
            case "audio/mpeg", "audio/mp3", "audio/x-mpeg", "audio/mpeg3", "audio/x-mp3":
                return UTType.mp3.identifier
            case "audio/mp4", "audio/x-m4a", "audio/m4a":
                return UTType.mpeg4Audio.identifier
            case "audio/aac", "audio/aacp", "audio/x-aac":
                return "public.aac-audio"
            case "audio/wav", "audio/x-wav", "audio/wave":
                return UTType.wav.identifier
            case "audio/ogg", "application/ogg":
                return "org.xiph.ogg"
            case "", "application/octet-stream", "binary/octet-stream", "application/force-download", "application/download", "*/*":
                // Generic binary MIME must never be passed as "public.data" to AVFoundation
                // (causes AVFoundationErrorDomain -11800 "The operation could not be completed").
                break
            default:
                if let ut = UTType(mimeType: mime),
                   ut.conforms(to: .audio) || ut.conforms(to: .audiovisualContent) {
                    return ut.identifier
                }
            }
        }

        if let ext = inferredAudioExtension(url: url, contentDisposition: contentDisposition) {
            switch ext {
            case "flac": return "org.xiph.flac"
            case "mp3": return UTType.mp3.identifier
            case "m4a", "mp4": return UTType.mpeg4Audio.identifier
            case "aac": return "public.aac-audio"
            case "wav": return UTType.wav.identifier
            case "aif", "aiff": return UTType.aiff.identifier
            case "ogg": return "org.xiph.ogg"
            default:
                if let ut = UTType(filenameExtension: ext),
                   ut.conforms(to: .audio) || ut.conforms(to: .audiovisualContent) {
                    return ut.identifier
                }
            }
        }

        if let quality, quality == .flac || quality == .flac24bit {
            return "org.xiph.flac"
        }
        return UTType.mp3.identifier
    }

    private static func inferredAudioExtension(url: URL, contentDisposition: String?) -> String? {
        let known: Set<String> = ["flac", "mp3", "m4a", "mp4", "aac", "wav", "aif", "aiff", "ogg", "alac"]
        let pathExt = url.pathExtension.lowercased()
        if known.contains(pathExt) {
            return pathExt
        }
        if let disposition = contentDisposition {
            let lowered = disposition.lowercased()
            for ext in known where lowered.contains(".\(ext)") {
                return ext
            }
        }
        if let query = url.query?.lowercased() {
            for ext in known where query.contains(".\(ext)") || query.contains("=\(ext)") {
                return ext
            }
        }
        return nil
    }

    private static func mergeRanges(_ ranges: [Range<Int64>]) -> [Range<Int64>] {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int64>] = []
        for r in sorted {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }
        return merged
    }
}
