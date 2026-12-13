import Foundation

public final class LXPluginResolver: MediaURLResolver, @unchecked Sendable {
    public let resolverId: String
    public let metadata: PluginMetadata
    private let runtime: JSPluginContext
    private let declaredPlatformKeys: [PlatformCode: String]

    public var displayName: String { metadata.name }
    public var supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]] {
        metadata.supportedQualitiesByPlatform
    }

    public init(
        pluginId: String,
        code: String,
        httpClient: any HTTPBridgeClient,
        timeoutSeconds: TimeInterval = 15
    ) async throws {
        self.resolverId = pluginId
        let header = PluginFormatDetector.parseJSDocHeader(code: code)
        let ctx = try JSPluginContext(
            label: "lx.\(pluginId)",
            httpClient: httpClient,
            timeoutSeconds: timeoutSeconds
        )
        try ctx.loadBootstrap(named: "bootstrap-lx")

        let scriptInfoObj: [String: Any] = [
            "name": header["name"] ?? pluginId,
            "description": header["description"] ?? "",
            "version": header["version"] ?? "1.0.0",
            "author": header["author"] ?? "",
            "homepage": header["homepage"] ?? "",
            "rawScript": code
        ]
        if let infoData = try? JSONSerialization.data(withJSONObject: scriptInfoObj),
           let infoJson = String(data: infoData, encoding: .utf8) {
            _ = try? ctx.callFunctionSync("__lxSetScriptInfo", arguments: [infoJson])
        }

        let initBox = LXInitBox()
        ctx.setLxInitedHandler { payload in
            initBox.fulfill(payload)
        }

        try ctx.evaluateSync(code, sourceURL: "music-plugin:///\(pluginId).js")

        // Check if script already called send(inited) synchronously, otherwise wait for async init (e.g. checkUpdate then send(inited))
        var initedJson = try ctx.callFunctionSync("__lxGetInited", arguments: [])
        if initedJson.isEmpty {
            initedJson = await initBox.wait(timeoutSeconds: timeoutSeconds + 2.0) ?? ""
            if initedJson.isEmpty {
                initedJson = (try? ctx.callFunctionSync("__lxGetInited", arguments: [])) ?? ""
            }
        }

        var supported: [PlatformCode: [AudioQuality]] = [:]
        var declaredKeys: [PlatformCode: String] = [:]
        let ignoredPseudoKeys: Set<String> = ["git", "local", "temp", "default", "all"]
        if let data = initedJson.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let sources = dict["sources"] as? [String: Any] {
            for (platformKey, value) in sources {
                let trimmedKey = platformKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ignoredPseudoKeys.contains(trimmedKey) { continue }
                guard let info = value as? [String: Any] else { continue }
                let actions = info["actions"] as? [String] ?? ["musicUrl"]
                guard actions.contains("musicUrl") else { continue }
                let rawQualities = (info["qualitys"] as? [String])
                    ?? (info["qualities"] as? [String])
                    ?? ["128k", "320k"]
                let mapped = rawQualities.compactMap { raw -> AudioQuality? in
                    let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if let exact = AudioQuality(rawValue: lowered) { return exact }
                    switch lowered {
                    case "128", "standard": return .q128k
                    case "320", "high", "exhigh": return .q320k
                    case "sq", "lossless": return .flac
                    case "hr", "hi-res", "flac24", "lossless+": return .flac24bit
                    default: return nil
                    }
                }
                let uniqueSorted = Array(Set(mapped)).sorted()
                if !uniqueSorted.isEmpty {
                    let normalized = PlatformCode.normalize(platformKey)
                    supported[normalized] = uniqueSorted
                    declaredKeys[normalized] = platformKey
                }
            }
        }

        guard !supported.isEmpty else {
            let lastLog = ctx.recentLogs().last(where: { $0.level == "error" })?.message
            if let lastLog, !lastLog.isEmpty {
                throw PluginError.invalidScript("LX 音源初始化失败（\(lastLog)）")
            }
            throw PluginError.invalidScript("LX 音源未声明任何支持 musicUrl 的平台")
        }

        self.declaredPlatformKeys = declaredKeys
        self.metadata = PluginMetadata(
            id: pluginId,
            name: header["name"] ?? pluginId,
            version: header["version"] ?? "1.0.0",
            author: header["author"],
            description: header["description"],
            protocolKind: .lxMusic,
            supportedQualitiesByPlatform: supported
        )
        self.runtime = ctx
    }

    public func recentLogs() -> [PluginLogEntry] {
        runtime.recentLogs()
    }

    public func resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        var musicInfo: [String: Any] = [:]
        if let raw = track.rawPayload {
            for (k, v) in raw {
                musicInfo[k] = v.toFoundationObject()
            }
        }
        // Apply canonical non-empty fields AFTER rawPayload so empty/null payload values never erase IDs
        musicInfo["id"] = track.id
        musicInfo["songmid"] = track.resolverSongId
        musicInfo["name"] = track.title
        musicInfo["singer"] = track.artist
        if let album = track.album { musicInfo["albumName"] = album }

        let infoData = try JSONSerialization.data(withJSONObject: musicInfo)
        let infoJson = String(data: infoData, encoding: .utf8) ?? "{}"
        let sourceKey = declaredPlatformKeys[platform] ?? platform.code

        let result = try await runtime.callAsyncFunction(
            "__lxResolve",
            argumentsPrefix: [sourceKey, quality.rawValue, infoJson]
        )

        guard let urlStr = result.stringValue,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw PluginError.invalidResponse("LX 音源未返回有效 HTTP(S) 音频链接")
        }

        return ResolvedMediaSource(
            url: url,
            headers: [:],
            quality: quality,
            contentLength: nil,
            isLocalFile: false,
            resolverId: resolverId
        )
    }
}

private final class LXInitBox: @unchecked Sendable {
    private let lock = NSLock()
    private var payload: String?
    private var isClosed = false
    private var continuation: CheckedContinuation<String?, Never>?

    func fulfill(_ value: String) {
        let cont: CheckedContinuation<String?, Never>? = lock.withLock {
            payload = value
            isClosed = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(returning: value)
    }

    func wait(timeoutSeconds: TimeInterval) async -> String? {
        if let existing = lock.withLock({ payload }) {
            return existing
        }

        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                await withCheckedContinuation { cont in
                    let immediate: (shouldResume: Bool, value: String?) = self.lock.withLock {
                        if let p = self.payload {
                            return (true, p)
                        }
                        if self.isClosed {
                            return (true, nil)
                        }
                        self.continuation = cont
                        return (false, nil)
                    }
                    if immediate.shouldResume {
                        cont.resume(returning: immediate.value)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeoutSeconds) * 1_000_000_000))
                let cont: CheckedContinuation<String?, Never>? = self.lock.withLock {
                    self.isClosed = true
                    let c = self.continuation
                    self.continuation = nil
                    return c
                }
                cont?.resume(returning: nil)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
