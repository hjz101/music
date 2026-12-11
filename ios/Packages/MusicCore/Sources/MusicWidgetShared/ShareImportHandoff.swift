import Foundation

public enum ShareImportKind: String, Codable, Equatable, Sendable {
    case url
    case pluginScript
    case audioFile
    case lyricFile
}

public struct SharedImportItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: ShareImportKind
    public let urlString: String?
    public let relativeFilePath: String?
    public let originalFileName: String?
    public let sharedText: String?
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        kind: ShareImportKind,
        urlString: String? = nil,
        relativeFilePath: String? = nil,
        originalFileName: String? = nil,
        sharedText: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.urlString = urlString
        self.relativeFilePath = relativeFilePath
        self.originalFileName = originalFileName
        self.sharedText = sharedText
        self.createdAt = createdAt
    }
}

public enum SharedImportInbox {
    public static let maxQueueItems = 24
    public static let maxScriptBytes: Int64 = 5 * 1024 * 1024
    public static let maxLyricBytes: Int64 = 2 * 1024 * 1024
    public static let maxAudioBytes: Int64 = 512 * 1024 * 1024

    public static let supportedAudioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "alac"
    ]

    public static func inboxDirectory(baseDirectory: URL? = nil, suiteName: String? = nil) -> URL? {
        if let baseDirectory {
            return baseDirectory
        }
        let resolvedSuite = suiteName ?? SharedWidgetStore.appGroupIdentifier
        guard !resolvedSuite.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: resolvedSuite) else {
            return nil
        }
        return container.appendingPathComponent("Library/Application Support/ShareInbox", isDirectory: true)
    }

    public static func classifyFileExtension(_ ext: String) -> ShareImportKind? {
        let lower = ext.lowercased()
        if lower == "js" { return .pluginScript }
        if lower == "lrc" || lower == "txt" { return .lyricFile }
        if supportedAudioExtensions.contains(lower) { return .audioFile }
        return nil
    }

    public static func sanitizeFileName(_ raw: String, fallbackExt: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "shared.\(fallbackExt)"
        }
        guard cleaned.count > 120 else { return cleaned }
        let url = URL(fileURLWithPath: cleaned)
        let ext = url.pathExtension.isEmpty ? fallbackExt : url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        let maxStemLen = max(1, 120 - ext.count - 1)
        let truncatedStem = String(stem.prefix(maxStemLen))
        return ext.isEmpty ? truncatedStem : "\(truncatedStem).\(ext)"
    }

    /// Extracts the first safe http/https URL from arbitrary shared text (e.g., QQ Music / NetEase share copy).
    public static func extractFirstHTTPURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = URL(string: trimmed), isSafeHTTPURL(direct) {
            return direct
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for match in detector.matches(in: trimmed, options: [], range: range) {
            if let url = match.url, isSafeHTTPURL(url) {
                return url
            }
        }
        return nil
    }

    public static func isSafeHTTPURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    @discardableResult
    public static func enqueueSharedURL(
        _ url: URL,
        sharedText: String? = nil,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> SharedImportItem? {
        guard isSafeHTTPURL(url),
              let dir = inboxDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return nil
        }
        let item = SharedImportItem(
            kind: .url,
            urlString: url.absoluteString,
            sharedText: sharedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return append(item, in: dir) ? item : nil
    }

    @discardableResult
    public static func enqueueSharedFile(
        from sourceURL: URL,
        suggestedFileName: String? = nil,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> SharedImportItem? {
        guard sourceURL.isFileURL,
              let dir = inboxDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return nil
        }
        let rawName = suggestedFileName ?? sourceURL.lastPathComponent
        let ext = URL(fileURLWithPath: rawName).pathExtension.lowercased()
        guard let kind = classifyFileExtension(ext) else { return nil }

        let sizeLimit: Int64
        switch kind {
        case .pluginScript: sizeLimit = maxScriptBytes
        case .lyricFile: sizeLimit = maxLyricBytes
        case .audioFile: sizeLimit = maxAudioBytes
        case .url: return nil
        }

        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        guard let values = try? sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              Int64(fileSize) <= sizeLimit else {
            return nil
        }

        let token = String(UUID().uuidString.prefix(8)).lowercased()
        let safeName = sanitizeFileName(rawName, fallbackExt: ext)
        let relPath = "files/\(token)/\(safeName)"
        let targetURL = dir.appendingPathComponent(relPath)

        do {
            try FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: targetURL)
        } catch {
            return nil
        }

        let item = SharedImportItem(
            kind: kind,
            relativeFilePath: relPath,
            originalFileName: safeName
        )
        guard append(item, in: dir) else {
            try? FileManager.default.removeItem(at: targetURL.deletingLastPathComponent())
            return nil
        }
        return item
    }

    public static func resolveFileURL(
        for item: SharedImportItem,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> URL? {
        guard let rel = item.relativeFilePath,
              !rel.isEmpty,
              !rel.contains(".."),
              !rel.hasPrefix("/"),
              let dir = inboxDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return nil
        }
        let canonicalRoot = dir.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = canonicalRoot.appendingPathComponent(rel).standardizedFileURL.resolvingSymlinksInPath()
        let prefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard candidate.path.hasPrefix(prefix),
              FileManager.default.fileExists(atPath: candidate.path) else {
            return nil
        }
        return candidate
    }

    /// Reads and atomically clears the queued manifest items using NSFileCoordinator for cross-process safety.
    public static func drainPendingItems(
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) -> [SharedImportItem] {
        guard let dir = inboxDirectory(baseDirectory: baseDirectory, suiteName: suiteName) else {
            return []
        }
        let manifestURL = dir.appendingPathComponent("pending-share-imports.json")
        return coordinateWrite(at: manifestURL) { coordURL in
            guard let data = try? Data(contentsOf: coordURL),
                  let items = try? JSONDecoder().decode([SharedImportItem].self, from: data) else {
                return []
            }
            try? FileManager.default.removeItem(at: coordURL)
            return items
        } ?? []
    }

    public static func cleanupStagedFile(
        for item: SharedImportItem,
        baseDirectory: URL? = nil,
        suiteName: String? = nil
    ) {
        guard let fileURL = resolveFileURL(for: item, baseDirectory: baseDirectory, suiteName: suiteName) else {
            return
        }
        try? FileManager.default.removeItem(at: fileURL)
        let parent = fileURL.deletingLastPathComponent()
        if parent.lastPathComponent != "files" && parent.lastPathComponent != "ShareInbox",
           let contents = try? FileManager.default.contentsOfDirectory(atPath: parent.path),
           contents.isEmpty {
            try? FileManager.default.removeItem(at: parent)
        }
    }

    private static func append(_ item: SharedImportItem, in dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let manifestURL = dir.appendingPathComponent("pending-share-imports.json")
            return coordinateWrite(at: manifestURL) { coordURL in
                var existing: [SharedImportItem] = []
                if let data = try? Data(contentsOf: coordURL),
                   let decoded = try? JSONDecoder().decode([SharedImportItem].self, from: data) {
                    existing = decoded
                }
                existing.append(item)
                if existing.count > maxQueueItems {
                    let overflow = existing.prefix(existing.count - maxQueueItems)
                    for dropped in overflow {
                        cleanupStagedFile(for: dropped, baseDirectory: dir)
                    }
                    existing = Array(existing.suffix(maxQueueItems))
                }
                guard let encoded = try? JSONEncoder().encode(existing) else { return false }
                do {
                    try encoded.write(to: coordURL, options: .atomic)
                    return true
                } catch {
                    return false
                }
            } ?? false
        } catch {
            return false
        }
    }

    private static func coordinateWrite<T>(at url: URL, _ body: (URL) -> T) -> T? {
        var coordError: NSError?
        var result: T?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { coordURL in
            result = body(coordURL)
        }
        if result != nil { return result }
        return body(url)
    }
}
