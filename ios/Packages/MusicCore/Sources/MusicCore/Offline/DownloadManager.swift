import CryptoKit
import Foundation
import Observation
import SwiftData

public enum DownloadError: Error, LocalizedError, Equatable, Sendable {
    case hlsNotSupported
    case disallowedURLScheme(String)
    case httpStatus(Int)
    case invalidAudioContent(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .hlsNotSupported:
            return "当前流为 HLS (.m3u8) 格式，暂不支持单文件离线下载"
        case .disallowedURLScheme(let scheme):
            return "不支持的下载协议：\(scheme)"
        case .httpStatus(let code):
            return "下载失败（HTTP \(code)）"
        case .invalidAudioContent(let detail):
            return "下载内容不是有效音频（\(detail)）"
        case .ioFailed(let detail):
            return "离线文件保存失败：\(detail)"
        }
    }
}

public enum DownloadTaskStatus: Equatable, Sendable {
    case queued
    case downloading(Double)
    case paused
    case completed
    case failed(String)
}

public struct DownloadTaskItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let track: Track
    public let preferredQuality: AudioQuality
    public var status: DownloadTaskStatus
    fileprivate var automaticWiFiOnly = false

    public init(id: String, track: Track, preferredQuality: AudioQuality, status: DownloadTaskStatus) {
        self.id = id
        self.track = track
        self.preferredQuality = preferredQuality
        self.status = status
    }
}

public struct FileDownloadResult: Sendable {
    public let tempFileURL: URL
    public let contentType: String?
    public let expectedLength: Int64?

    public init(tempFileURL: URL, contentType: String? = nil, expectedLength: Int64? = nil) {
        self.tempFileURL = tempFileURL
        self.contentType = contentType
        self.expectedLength = expectedLength
    }
}

public protocol FileDownloadTransport: Sendable {
    func download(
        url: URL,
        headers: [String: String],
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileDownloadResult
}

public final class URLSessionFileDownloadTransport: FileDownloadTransport, @unchecked Sendable {
    private static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private let wifiOnly: Bool

    public init(wifiOnly: Bool = false) { self.wifiOnly = wifiOnly }

    public func download(
        url: URL,
        headers: [String: String],
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileDownloadResult {
        guard !AppExperienceModesStore.isOffline else { throw URLError(.notConnectedToInternet) }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            throw DownloadError.disallowedURLScheme(scheme.isEmpty ? "<empty>" : scheme)
        }
        if Self.isHLSURL(url) {
            throw DownloadError.hlsNotSupported
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 90
        var hasUserAgent = false
        for (k, v) in headers {
            if k.caseInsensitiveCompare("User-Agent") == .orderedSame {
                hasUserAgent = true
            }
            req.setValue(v, forHTTPHeaderField: k)
        }
        if !hasUserAgent {
            req.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        }

        let delegate = SingleFileDownloadDelegate(onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        if wifiOnly {
            config.allowsCellularAccess = false
            config.allowsExpensiveNetworkAccess = false
        }
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let downloadTask = session.downloadTask(with: req)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(continuation: continuation, session: session, task: downloadTask)
            }
        } onCancel: {
            downloadTask.cancel()
        }
    }

    static func isHLSURL(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "m3u8" || url.absoluteString.lowercased().contains(".m3u8")
    }

    static func isHLSContentType(_ contentType: String?) -> Bool {
        guard let ct = contentType?.lowercased() else { return false }
        return ct.contains("mpegurl") || ct.contains("x-mpegurl")
    }
}

private final class SingleFileDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<FileDownloadResult, any Error>?
    private var session: URLSession?
    private var lastReportedProgress: Double = -1

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func start(
        continuation: CheckedContinuation<FileDownloadResult, any Error>,
        session: URLSession,
        task: URLSessionDownloadTask
    ) {
        lock.withLock {
            self.continuation = continuation
            self.session = session
        }
        task.resume()
    }

    private func finish(_ result: Result<FileDownloadResult, any Error>) {
        let (cont, sess): (CheckedContinuation<FileDownloadResult, any Error>?, URLSession?) = lock.withLock {
            let c = continuation
            let s = session
            continuation = nil
            session = nil
            return (c, s)
        }
        sess?.finishTasksAndInvalidate()
        guard let cont else { return }
        switch result {
        case .success(let value):
            cont.resume(returning: value)
        case .failure(let error):
            cont.resume(throwing: error)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(0.99, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        let shouldReport: Bool = lock.withLock {
            guard ratio - lastReportedProgress >= 0.02 || lastReportedProgress < 0 else { return false }
            lastReportedProgress = ratio
            return true
        }
        if shouldReport {
            onProgress(ratio)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            finish(.failure(DownloadError.ioFailed("非 HTTP 响应")))
            return
        }
        guard (200..<300).contains(http.statusCode) else {
            finish(.failure(DownloadError.httpStatus(http.statusCode)))
            return
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased()
        if URLSessionFileDownloadTransport.isHLSContentType(contentType) {
            finish(.failure(DownloadError.hlsNotSupported))
            return
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("music-dl-\(UUID().uuidString).part")
        do {
            try FileManager.default.moveItem(at: location, to: tempURL)
            let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let expected = http.expectedContentLength > 0 ? http.expectedContentLength : fileSize
            onProgress(1.0)
            finish(.success(FileDownloadResult(
                tempFileURL: tempURL,
                contentType: contentType,
                expectedLength: expected
            )))
        } catch {
            finish(.failure(DownloadError.ioFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            finish(.failure(error))
        }
    }
}

@Observable
@MainActor
public final class DownloadManager {
    public let downloadsDirectory: URL
    public let maxConcurrentDownloads: Int
    public private(set) var activeTasks: [DownloadTaskItem] = []
    public private(set) var downloadedRecords: [DownloadedTrackRecord] = []

    private let modelContext: ModelContext
    private let transport: any FileDownloadTransport
    private var playbackResolver: PlaybackResolver
    private let originProviderLookup: @MainActor (String) -> (any MusicSourceProvider)?
    private let resolversProvider: @MainActor () -> [any MediaURLResolver]
    private let canDownloadNow: (@MainActor () -> Bool)?
    private let cachedMediaLookup: (@MainActor (Track, AudioQuality) -> ResolvedMediaSource?)?
    public var crossSourceTrackLookup: (@Sendable (Track) async -> Track?)?

    public var isBlockedByNetworkPolicy: Bool {
        !(canDownloadNow?() ?? true)
    }

    private var runningSwiftTasks: [String: Task<Void, Never>] = [:]
    private var runningTaskTokens: [String: UUID] = [:]
    private var userPausedKeys: Set<String> = []
    private var automaticWiFiAvailable = false
    private var downloadedByKey: [String: DownloadedTrackRecord] = [:]

    public var preferExternalResolvers: Bool {
        get { playbackResolver.preferExternalResolvers }
        set { playbackResolver.preferExternalResolvers = newValue }
    }

    public init(
        modelContext: ModelContext,
        downloadsDirectory: URL,
        maxConcurrentDownloads: Int = 2,
        transport: any FileDownloadTransport = URLSessionFileDownloadTransport(),
        playbackResolver: PlaybackResolver = PlaybackResolver(),
        originProviderLookup: @escaping @MainActor (String) -> (any MusicSourceProvider)?,
        resolversProvider: @escaping @MainActor () -> [any MediaURLResolver],
        canDownloadNow: (@MainActor () -> Bool)? = nil,
        cachedMediaLookup: (@MainActor (Track, AudioQuality) -> ResolvedMediaSource?)? = nil
    ) {
        self.modelContext = modelContext
        self.downloadsDirectory = downloadsDirectory
        self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
        self.transport = transport
        self.playbackResolver = playbackResolver
        self.originProviderLookup = originProviderLookup
        self.resolversProvider = resolversProvider
        self.canDownloadNow = canDownloadNow
        self.cachedMediaLookup = cachedMediaLookup
        try? FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        reloadRecords()
    }

    public static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    public func isDownloaded(_ track: Track) -> Bool {
        localMediaSource(for: track) != nil
    }

    public func localMediaSource(for track: Track) -> ResolvedMediaSource? {
        let key = Self.trackKey(track)
        guard let record = downloadedByKey[key] else { return nil }
        let fileURL = downloadsDirectory.appendingPathComponent(record.fileName)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return ResolvedMediaSource(
            url: fileURL,
            headers: [:],
            quality: record.quality,
            contentLength: record.byteSize,
            isLocalFile: true,
            resolverId: "offline"
        )
    }

    public func taskStatus(for track: Track) -> DownloadTaskStatus? {
        let key = Self.trackKey(track)
        if let active = activeTasks.first(where: { $0.id == key }) {
            return active.status
        }
        if isDownloaded(track) {
            return .completed
        }
        return nil
    }

    /// Reconcile only automatic requests. User-initiated downloads retain their own network policy.
    @discardableResult
    public func synchronizeAutoOffline(
        playlists: [UserPlaylistRecord], enabledIDs: Set<String>, wiFiAvailable: Bool, preferredQuality: AudioQuality
    ) -> Int {
        let reconnected = wiFiAvailable && !automaticWiFiAvailable
        automaticWiFiAvailable = wiFiAvailable
        let tracks = playlists.filter { enabledIDs.contains($0.playlistId) }
            .flatMap { $0.decodedTracks() }.filter { $0.sourceKind != .local }
        let wanted = Set(tracks.map(Self.trackKey))
        for index in activeTasks.indices where activeTasks[index].automaticWiFiOnly {
            let key = activeTasks[index].id
            if !wiFiAvailable || !wanted.contains(key) {
                runningSwiftTasks.removeValue(forKey: key)?.cancel()
                runningTaskTokens.removeValue(forKey: key)
                activeTasks[index].status = .paused
                if !wanted.contains(key) { userPausedKeys.remove(key) }
            } else if !userPausedKeys.contains(key) {
                switch activeTasks[index].status {
                case .paused: activeTasks[index].status = .queued
                case .failed where reconnected: activeTasks[index].status = .queued
                default: break
                }
            }
        }
        activeTasks.removeAll { $0.automaticWiFiOnly && !wanted.contains($0.id) }
        guard wiFiAvailable else { return 0 }
        var queued = Set(activeTasks.map(\.id))
        var count = 0
        for track in tracks {
            let key = Self.trackKey(track)
            guard queued.insert(key).inserted, !isDownloaded(track) else { continue }
            var item = DownloadTaskItem(id: key, track: track, preferredQuality: preferredQuality, status: .queued)
            item.automaticWiFiOnly = true
            activeTasks.append(item)
            count += 1
        }
        pumpQueue()
        return count
    }

    public func enqueue(track: Track, preferredQuality: AudioQuality) {
        let key = Self.trackKey(track)
        if isDownloaded(track) { return }
        userPausedKeys.remove(key)
        if let idx = activeTasks.firstIndex(where: { $0.id == key }) {
            activeTasks[idx].automaticWiFiOnly = false
            switch activeTasks[idx].status {
            case .queued, .downloading:
                return
            case .paused, .failed, .completed:
                activeTasks[idx].status = .queued
            }
        } else {
            activeTasks.append(
                DownloadTaskItem(id: key, track: track, preferredQuality: preferredQuality, status: .queued)
            )
        }
        pumpQueue()
    }

    public func pause(trackKey key: String) {
        userPausedKeys.insert(key)
        runningSwiftTasks[key]?.cancel()
        runningSwiftTasks.removeValue(forKey: key)
        runningTaskTokens.removeValue(forKey: key)
        if let idx = activeTasks.firstIndex(where: { $0.id == key }) {
            activeTasks[idx].status = .paused
        }
        pumpQueue()
    }

    public func resume(trackKey key: String) {
        userPausedKeys.remove(key)
        if let idx = activeTasks.firstIndex(where: { $0.id == key }) {
            activeTasks[idx].status = .queued
        }
        pumpQueue()
    }

    public func cancel(trackKey key: String) {
        userPausedKeys.remove(key)
        runningSwiftTasks[key]?.cancel()
        runningSwiftTasks.removeValue(forKey: key)
        runningTaskTokens.removeValue(forKey: key)
        activeTasks.removeAll { $0.id == key }
        pumpQueue()
    }

    public func pauseAll() {
        for (key, task) in runningSwiftTasks {
            task.cancel()
            if let idx = activeTasks.firstIndex(where: { $0.id == key }) {
                activeTasks[idx].status = .paused
            }
        }
        runningSwiftTasks.removeAll()
        runningTaskTokens.removeAll()
        for idx in activeTasks.indices where activeTasks[idx].status == .queued {
            activeTasks[idx].status = .paused
        }
    }

    public func resumeAll() {
        for idx in activeTasks.indices where activeTasks[idx].status == .paused && !userPausedKeys.contains(activeTasks[idx].id) {
            activeTasks[idx].status = .queued
        }
        pumpQueue()
    }

    public func deleteDownload(trackKey key: String) throws {
        cancel(trackKey: key)
        if let record = downloadedByKey[key] {
            let fileURL = downloadsDirectory.appendingPathComponent(record.fileName)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            modelContext.delete(record)
            try modelContext.save()
            reloadRecords()
        }
    }

    public func totalDownloadedBytes() -> Int64 {
        var total: Int64 = 0
        for record in downloadedRecords {
            let url = downloadsDirectory.appendingPathComponent(record.fileName)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            total += max(0, size)
        }
        return total
    }

    /// Evicts oldest completed downloads (excluding protected track keys) until total size <= `maxBytes`.
    @discardableResult
    public func pruneOldestDownloads(
        toMaxBytes maxBytes: Int64,
        protectedTrackKeys: Set<String> = []
    ) -> (removedCount: Int, freedBytes: Int64) {
        guard maxBytes > 0 else { return (0, 0) }
        var currentTotal = totalDownloadedBytes()
        guard currentTotal > maxBytes else { return (0, 0) }

        let candidates = downloadedRecords
            .filter { !protectedTrackKeys.contains($0.trackKey) }
            .sorted { $0.downloadedAt < $1.downloadedAt }

        var removed = 0
        var freed: Int64 = 0
        for record in candidates {
            guard currentTotal > maxBytes else { break }
            let url = downloadsDirectory.appendingPathComponent(record.fileName)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            try? FileManager.default.removeItem(at: url)
            modelContext.delete(record)
            currentTotal -= max(0, size)
            freed += max(0, size)
            removed += 1
        }
        if removed > 0 {
            try? modelContext.save()
            reloadRecords()
        }
        return (removed, freed)
    }

    // MARK: - Private

    private func reloadRecords() {
        let descriptor = FetchDescriptor<DownloadedTrackRecord>(
            sortBy: [SortDescriptor(\.downloadedAt, order: .reverse)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        downloadedRecords = records
        downloadedByKey = Dictionary(uniqueKeysWithValues: records.map { ($0.trackKey, $0) })
    }

    private func pumpQueue() {
        if !automaticWiFiAvailable {
            for index in activeTasks.indices where activeTasks[index].automaticWiFiOnly && activeTasks[index].status == .queued {
                activeTasks[index].status = .paused
            }
        }
        let networkAllowed = canDownloadNow?() ?? true
        if !networkAllowed {
            // Still promote already-cached local files immediately (uses zero network data).
            while runningSwiftTasks.count < maxConcurrentDownloads,
                  let cachedIdx = activeTasks.firstIndex(where: { item in
                      guard item.status == .queued,
                            let cached = cachedMediaLookup?(item.track, item.preferredQuality),
                            cached.isLocalFile,
                            FileManager.default.fileExists(atPath: cached.url.path) else { return false }
                      return true
                  }) {
                let item = activeTasks[cachedIdx]
                activeTasks[cachedIdx].status = .downloading(0.5)
                startDownload(item: item, preferCachedOfflineOnly: true)
            }
            for idx in activeTasks.indices where activeTasks[idx].status == .queued {
                activeTasks[idx].status = .paused
            }
            return
        }
        while runningSwiftTasks.count < maxConcurrentDownloads,
              let nextIdx = activeTasks.firstIndex(where: { $0.status == .queued }) {
            let item = activeTasks[nextIdx]
            activeTasks[nextIdx].status = .downloading(0)
            startDownload(item: item, preferCachedOfflineOnly: false)
        }
    }

    private func startDownload(item: DownloadTaskItem, preferCachedOfflineOnly: Bool) {
        let key = item.id
        let attemptToken = UUID()
        runningTaskTokens[key] = attemptToken

        let resolvers = resolversProvider()
        let origin = originProviderLookup(item.track.sourceId)
        let providerLookup = originProviderLookup
        let failoverLookup = crossSourceTrackLookup
        let cachedCandidate = cachedMediaLookup?(item.track, item.preferredQuality)
        let resolverEngine = playbackResolver
        let transportRef: any FileDownloadTransport = item.automaticWiFiOnly && transport is URLSessionFileDownloadTransport
            ? URLSessionFileDownloadTransport(wifiOnly: true) : transport
        let destDir = downloadsDirectory

        let progressCallback: @Sendable (Double) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self,
                      self.runningTaskTokens[key] == attemptToken,
                      let idx = self.activeTasks.firstIndex(where: { $0.id == key }),
                      case .downloading = self.activeTasks[idx].status else { return }
                self.activeTasks[idx].status = .downloading(progress)
            }
        }

        let task = Task { [weak self] in
            var tempURLToCleanup: URL?
            defer {
                if let tmp = tempURLToCleanup {
                    try? FileManager.default.removeItem(at: tmp)
                }
            }
            do {
                // Fast path: promote an already-complete StreamCache file when it satisfies requested quality
                // (or when offline/cellular policy blocks network fetches).
                if let cached = cachedCandidate,
                   cached.isLocalFile,
                   FileManager.default.fileExists(atPath: cached.url.path),
                   (preferCachedOfflineOnly || cached.quality >= item.preferredQuality) {
                    try await self?.persistLocalAudioCopy(
                        sourceURL: cached.url,
                        quality: cached.quality,
                        item: item,
                        key: key,
                        attemptToken: attemptToken,
                        destDir: destDir,
                        onProgress: progressCallback
                    )
                    return
                }

                let resolved: ResolvedMediaSource
                do {
                    resolved = try await resolverEngine.resolve(
                        track: item.track,
                        preferredQuality: item.preferredQuality,
                        resolvers: resolvers,
                        originProvider: origin
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch let primaryError {
                    if item.track.sourceKind != .local,
                       let failoverLookup,
                       let alternate = await failoverLookup(item.track),
                       !Task.isCancelled {
                        let altOrigin = await MainActor.run { providerLookup(alternate.sourceId) }
                        resolved = try await resolverEngine.resolve(
                            track: alternate,
                            preferredQuality: item.preferredQuality,
                            resolvers: resolvers,
                            originProvider: altOrigin
                        )
                    } else if let cached = cachedCandidate,
                              cached.isLocalFile,
                              FileManager.default.fileExists(atPath: cached.url.path) {
                        // Network resolution failed, but we have a complete lower-quality cached copy on disk.
                        try await self?.persistLocalAudioCopy(
                            sourceURL: cached.url,
                            quality: cached.quality,
                            item: item,
                            key: key,
                            attemptToken: attemptToken,
                            destDir: destDir,
                            onProgress: progressCallback
                        )
                        return
                    } else {
                        throw primaryError
                    }
                }
                try Task.checkCancellation()

                if resolved.isLocalFile, FileManager.default.fileExists(atPath: resolved.url.path) {
                    try await self?.persistLocalAudioCopy(
                        sourceURL: resolved.url,
                        quality: resolved.quality,
                        item: item,
                        key: key,
                        attemptToken: attemptToken,
                        destDir: destDir,
                        onProgress: progressCallback
                    )
                    return
                }

                if URLSessionFileDownloadTransport.isHLSURL(resolved.url) {
                    throw DownloadError.hlsNotSupported
                }
                let scheme = (resolved.url.scheme ?? "").lowercased()
                guard scheme == "http" || scheme == "https" else {
                    throw DownloadError.disallowedURLScheme(scheme.isEmpty ? "<empty>" : scheme)
                }

                let downloadResult = try await transportRef.download(
                    url: resolved.url,
                    headers: resolved.headers,
                    onProgress: progressCallback
                )
                tempURLToCleanup = downloadResult.tempFileURL
                try Task.checkCancellation()

                if URLSessionFileDownloadTransport.isHLSContentType(downloadResult.contentType) {
                    throw DownloadError.hlsNotSupported
                }
                if Self.isNonAudioErrorContentType(downloadResult.contentType) {
                    throw DownloadError.invalidAudioContent(downloadResult.contentType ?? "非音频响应")
                }
                let tempAttrs = try? FileManager.default.attributesOfItem(atPath: downloadResult.tempFileURL.path)
                let tempSize = (tempAttrs?[.size] as? NSNumber)?.int64Value ?? 0
                guard tempSize > 0 else {
                    throw DownloadError.invalidAudioContent("空文件")
                }
                if Self.isLikelyNonAudioFile(at: downloadResult.tempFileURL) {
                    throw DownloadError.invalidAudioContent("返回了错误页面或文本")
                }

                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                let ext = Self.inferExtension(url: resolved.url, contentType: downloadResult.contentType, quality: resolved.quality)
                let hashName = Self.sha256Hex(key) + ".\(ext)"
                let finalURL = destDir.appendingPathComponent(hashName)

                if FileManager.default.fileExists(atPath: finalURL.path) {
                    try FileManager.default.removeItem(at: finalURL)
                }
                try FileManager.default.moveItem(at: downloadResult.tempFileURL, to: finalURL)
                tempURLToCleanup = nil

                let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? downloadResult.expectedLength ?? 0
                let trackJSON = try JSONEncoder().encode(item.track.sanitizedForPersistence())

                await MainActor.run { [weak self] in
                    guard let self, self.runningTaskTokens[key] == attemptToken else {
                        try? FileManager.default.removeItem(at: finalURL)
                        return
                    }
                    self.runningSwiftTasks.removeValue(forKey: key)
                    self.runningTaskTokens.removeValue(forKey: key)
                    if let existing = self.downloadedByKey[key] {
                        self.modelContext.delete(existing)
                    }
                    let record = DownloadedTrackRecord(
                        trackKey: key,
                        trackJSON: trackJSON,
                        fileName: hashName,
                        quality: resolved.quality,
                        byteSize: size
                    )
                    self.modelContext.insert(record)
                    do {
                        try self.modelContext.save()
                        self.activeTasks.removeAll { $0.id == key }
                        self.reloadRecords()
                    } catch {
                        self.modelContext.delete(record)
                        try? FileManager.default.removeItem(at: finalURL)
                        if let idx = self.activeTasks.firstIndex(where: { $0.id == key }) {
                            self.activeTasks[idx].status = .failed(LogRedactor.redact(error.localizedDescription))
                        }
                    }
                    self.pumpQueue()
                }
            } catch {
                let isCancelled = Task.isCancelled
                    || error is CancellationError
                    || (error as? URLError)?.code == .cancelled
                await MainActor.run { [weak self] in
                    guard let self, self.runningTaskTokens[key] == attemptToken else { return }
                    self.runningSwiftTasks.removeValue(forKey: key)
                    self.runningTaskTokens.removeValue(forKey: key)
                    if !isCancelled, let idx = self.activeTasks.firstIndex(where: { $0.id == key }) {
                        self.activeTasks[idx].status = .failed(LogRedactor.redact(error.localizedDescription))
                    }
                    self.pumpQueue()
                }
            }
        }
        runningSwiftTasks[key] = task
    }

    private nonisolated func persistLocalAudioCopy(
        sourceURL: URL,
        quality: AudioQuality,
        item: DownloadTaskItem,
        key: String,
        attemptToken: UUID,
        destDir: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            throw DownloadError.invalidAudioContent("空缓存文件")
        }
        if Self.isLikelyNonAudioFile(at: sourceURL) {
            throw DownloadError.invalidAudioContent("缓存内容无效")
        }
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        let ext = Self.inferExtension(url: sourceURL, contentType: nil, quality: quality)
        let hashName = Self.sha256Hex(key) + ".\(ext)"
        let finalURL = destDir.appendingPathComponent(hashName)
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try FileManager.default.removeItem(at: finalURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: finalURL)
        let trackJSON = try JSONEncoder().encode(item.track.sanitizedForPersistence())
        onProgress(1.0)

        await MainActor.run { [weak self] in
            guard let self, self.runningTaskTokens[key] == attemptToken else {
                try? FileManager.default.removeItem(at: finalURL)
                return
            }
            self.runningSwiftTasks.removeValue(forKey: key)
            self.runningTaskTokens.removeValue(forKey: key)
            if let existing = self.downloadedByKey[key] {
                self.modelContext.delete(existing)
            }
            let record = DownloadedTrackRecord(
                trackKey: key,
                trackJSON: trackJSON,
                fileName: hashName,
                quality: quality,
                byteSize: fileSize
            )
            self.modelContext.insert(record)
            do {
                try self.modelContext.save()
                self.activeTasks.removeAll { $0.id == key }
                self.reloadRecords()
            } catch {
                self.modelContext.delete(record)
                try? FileManager.default.removeItem(at: finalURL)
                if let idx = self.activeTasks.firstIndex(where: { $0.id == key }) {
                    self.activeTasks[idx].status = .failed(LogRedactor.redact(error.localizedDescription))
                }
            }
            self.pumpQueue()
        }
    }

    internal nonisolated static func isLikelyNonAudioFile(at fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256), !head.isEmpty else { return false }
        guard let text = String(data: head, encoding: .utf8) else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("<!doctype html")
            || trimmed.hasPrefix("<html")
            || trimmed.hasPrefix("<?xml")
            || trimmed.hasPrefix("#extm3u")
            || (trimmed.hasPrefix("{") && (trimmed.contains("\"code\"") || trimmed.contains("\"error\"") || trimmed.contains("\"msg\"")))
    }

    internal nonisolated static func isNonAudioErrorContentType(_ contentType: String?) -> Bool {
        guard let raw = contentType?.lowercased() else { return false }
        let mime = raw.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? raw
        return mime == "text/html"
            || mime == "application/json"
            || mime == "text/plain"
            || mime == "application/xml"
            || mime == "text/xml"
    }

    internal nonisolated static func inferExtension(url: URL, contentType: String?, quality: AudioQuality) -> String {
        let allowed: Set<String> = ["mp3", "flac", "m4a", "aac", "wav", "aiff", "aif", "mp4"]
        let pathExt = url.pathExtension.lowercased()
        if allowed.contains(pathExt) {
            return pathExt
        }
        if let ct = contentType?.lowercased() {
            if ct.contains("flac") { return "flac" }
            if ct.contains("mp4") || ct.contains("m4a") || ct.contains("aac") { return "m4a" }
            if ct.contains("wav") { return "wav" }
            if ct.contains("aiff") { return "aiff" }
            if ct.contains("mpeg") || ct.contains("mp3") { return "mp3" }
        }
        return quality >= .flac ? "flac" : "mp3"
    }

    private nonisolated static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
