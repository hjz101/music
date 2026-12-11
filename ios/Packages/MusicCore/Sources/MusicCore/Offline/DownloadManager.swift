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
    public init() {}

    public func download(
        url: URL,
        headers: [String: String],
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileDownloadResult {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else {
            throw DownloadError.disallowedURLScheme(scheme.isEmpty ? "<empty>" : scheme)
        }
        if Self.isHLSURL(url) {
            throw DownloadError.hlsNotSupported
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 60
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw DownloadError.ioFailed("非 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw DownloadError.httpStatus(http.statusCode)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased()
        if Self.isHLSContentType(contentType) {
            throw DownloadError.hlsNotSupported
        }

        let expected = http.expectedContentLength > 0 ? http.expectedContentLength : nil
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("music-dl-\(UUID().uuidString).part")
        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tempURL)

        do {
            var written: Int64 = 0
            var buffer = Data()
            buffer.reserveCapacity(65_536)

            for try await byte in asyncBytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 32_768 {
                    try handle.write(contentsOf: buffer)
                    written += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if let expected, expected > 0 {
                        onProgress(min(1.0, Double(written) / Double(expected)))
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                written += Int64(buffer.count)
            }
            try handle.close()
            onProgress(1.0)
            return FileDownloadResult(tempFileURL: tempURL, contentType: contentType, expectedLength: expected ?? written)
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: tempURL)
            throw error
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

    public var isBlockedByNetworkPolicy: Bool {
        !(canDownloadNow?() ?? true)
    }

    private var runningSwiftTasks: [String: Task<Void, Never>] = [:]
    private var runningTaskTokens: [String: UUID] = [:]
    private var userPausedKeys: Set<String> = []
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
        canDownloadNow: (@MainActor () -> Bool)? = nil
    ) {
        self.modelContext = modelContext
        self.downloadsDirectory = downloadsDirectory
        self.maxConcurrentDownloads = max(1, maxConcurrentDownloads)
        self.transport = transport
        self.playbackResolver = playbackResolver
        self.originProviderLookup = originProviderLookup
        self.resolversProvider = resolversProvider
        self.canDownloadNow = canDownloadNow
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

    public func enqueue(track: Track, preferredQuality: AudioQuality) {
        let key = Self.trackKey(track)
        if isDownloaded(track) { return }
        if let idx = activeTasks.firstIndex(where: { $0.id == key }) {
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
        if let canDownloadNow, !canDownloadNow() {
            for idx in activeTasks.indices where activeTasks[idx].status == .queued {
                activeTasks[idx].status = .paused
            }
            return
        }
        while runningSwiftTasks.count < maxConcurrentDownloads,
              let nextIdx = activeTasks.firstIndex(where: { $0.status == .queued }) {
            let item = activeTasks[nextIdx]
            activeTasks[nextIdx].status = .downloading(0)
            startDownload(item: item)
        }
    }

    private func startDownload(item: DownloadTaskItem) {
        let key = item.id
        let attemptToken = UUID()
        runningTaskTokens[key] = attemptToken

        let resolvers = resolversProvider()
        let origin = originProviderLookup(item.track.sourceId)
        let resolverEngine = playbackResolver
        let transportRef = transport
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
                let resolved = try await resolverEngine.resolve(
                    track: item.track,
                    preferredQuality: item.preferredQuality,
                    resolvers: resolvers,
                    originProvider: origin
                )
                try Task.checkCancellation()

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
