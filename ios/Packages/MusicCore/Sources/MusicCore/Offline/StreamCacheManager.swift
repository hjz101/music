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
        set {
            setMaxBytes(newValue, excludingKey: activeKey)
        }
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
        let raw = "\(track.sourceId)::\(track.id)::\(quality.rawValue)"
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
        let key = cacheKey(for: track, quality: quality)
        return lock.withLock {
            guard var entry = entries[key] else { return nil }
            let fileURL = directory.appendingPathComponent(entry.fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                entries.removeValue(forKey: key)
                saveIndexLocked()
                return nil
            }
            entry.lastAccessedAt = Date()
            entries[key] = entry
            saveIndexLocked()
            return ResolvedMediaSource(
                url: fileURL,
                headers: [:],
                quality: AudioQuality(rawValue: entry.qualityRaw) ?? quality,
                contentLength: entry.byteSize,
                isLocalFile: true,
                resolverId: "cache"
            )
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
        try data.write(to: fileURL, options: [.atomic])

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

    public func currentUsageBytes() -> Int64 {
        lock.withLock {
            entries.values.reduce(0) { $0 + $1.byteSize }
        }
    }

    public func evictIfNeeded(excludingKey: String? = nil) {
        lock.withLock {
            var total = entries.values.reduce(0) { $0 + $1.byteSize }
            guard total > _maxBytes else { return }

            let protected = excludingKey ?? _activeKey
            let sortedOldest = entries.values
                .filter { $0.key != protected }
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

public final class CachingResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let originalURL: URL
    private let headers: [String: String]
    private let cacheKey: String
    private let quality: AudioQuality
    private let resolverId: String
    private let cacheManager: StreamCacheManager

    private let lock = NSLock()
    private var activeTasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private var fullBuffer: Data?
    private var expectedTotalLength: Int64?
    private var detectedContentType: String?
    private var cacheBypassed = false
    private var receivedRanges: [Range<Int64>] = []
    private var didPersistCache = false

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        return URLSession(configuration: cfg)
    }()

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

    deinit {
        session.invalidateAndCancel()
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        var req = URLRequest(url: originalURL)
        req.httpMethod = "GET"
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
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

        let reqId = ObjectIdentifier(loadingRequest)
        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            self.lock.withLock { _ = self.activeTasks.removeValue(forKey: reqId) }

            if let error {
                if !loadingRequest.isCancelled {
                    loadingRequest.finishLoading(with: error)
                }
                return
            }

            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data else {
                if !loadingRequest.isCancelled {
                    loadingRequest.finishLoading(with: DownloadError.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1))
                }
                return
            }

            let contentType = http.value(forHTTPHeaderField: "Content-Type")
            let totalLength = Self.parseTotalLength(from: http)

            if let infoReq = loadingRequest.contentInformationRequest {
                infoReq.isByteRangeAccessSupported = (http.statusCode == 206) || (http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes")
                if let totalLength {
                    infoReq.contentLength = totalLength
                } else {
                    infoReq.contentLength = Int64(data.count)
                }
                infoReq.contentType = Self.utiString(from: contentType, url: self.originalURL)
            }

            if !loadingRequest.isCancelled {
                loadingRequest.dataRequest?.respond(with: data)
                loadingRequest.finishLoading()
            }

            self.recordChunk(
                data: data,
                offset: requestedOffset,
                requestedLength: requestedLength,
                totalLength: totalLength,
                contentType: contentType
            )
        }

        lock.withLock { activeTasks[reqId] = task }
        task.resume()
        return true
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        didCancel loadingRequest: AVAssetResourceLoadingRequest
    ) {
        let reqId = ObjectIdentifier(loadingRequest)
        let task = lock.withLock { activeTasks.removeValue(forKey: reqId) }
        task?.cancel()
    }

    private func recordChunk(
        data: Data,
        offset: Int64,
        requestedLength: Int,
        totalLength: Int64?,
        contentType: String?
    ) {
        let readyToPersist: (Data, String?)? = lock.withLock {
            guard !cacheBypassed, !didPersistCache else { return nil }
            if URLSessionFileDownloadTransport.isHLSContentType(contentType) {
                cacheBypassed = true
                fullBuffer = nil
                return nil
            }
            guard let total = totalLength, total > 0, total <= cacheManager.maxBytes else {
                // Chunked stream without Content-Length or larger than cache cap -> bypass caching
                cacheBypassed = true
                fullBuffer = nil
                return nil
            }

            if expectedTotalLength == nil {
                expectedTotalLength = total
                detectedContentType = contentType
                fullBuffer = Data(count: Int(total))
            }

            guard expectedTotalLength == total,
                  offset >= 0,
                  offset + Int64(data.count) <= total,
                  var buf = fullBuffer else {
                return nil
            }

            let startIdx = Int(offset)
            buf.replaceSubrange(startIdx..<(startIdx + data.count), with: data)
            fullBuffer = buf

            receivedRanges.append(offset..<(offset + Int64(data.count)))
            receivedRanges = Self.mergeRanges(receivedRanges)

            if receivedRanges.count == 1,
               receivedRanges[0].lowerBound == 0,
               receivedRanges[0].upperBound == total {
                didPersistCache = true
                let finalData = buf
                fullBuffer = nil
                return (finalData, detectedContentType)
            }
            return nil
        }

        if let (finalData, ctype) = readyToPersist {
            let ext = originalURL.pathExtension.isEmpty ? (quality >= .flac ? "flac" : "mp3") : originalURL.pathExtension
            try? cacheManager.storeComplete(
                data: finalData,
                forKey: cacheKey,
                fileExtension: ext,
                contentType: ctype,
                quality: quality,
                resolverId: resolverId
            )
        }
    }

    private static func parseTotalLength(from response: HTTPURLResponse) -> Int64? {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let slash = contentRange.lastIndex(of: "/") {
            let totalStr = String(contentRange[contentRange.index(after: slash)...]).trimmingCharacters(in: .whitespaces)
            if let total = Int64(totalStr), total > 0 {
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

    private static func utiString(from mimeType: String?, url: URL) -> String {
        if let mime = mimeType?.split(separator: ";").first.map(String.init),
           let ut = UTType(mimeType: mime) {
            return ut.identifier
        }
        if !url.pathExtension.isEmpty,
           let ut = UTType(filenameExtension: url.pathExtension) {
            return ut.identifier
        }
        return UTType.mp3.identifier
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
