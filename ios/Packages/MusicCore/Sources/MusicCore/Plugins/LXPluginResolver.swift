import Foundation

public final class LXPluginResolver: MediaURLResolver, @unchecked Sendable {
    public let resolverId: String
    public let metadata: PluginMetadata
    private let runtime: JSPluginContext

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

        let initBox = LXInitBox()
        ctx.setLxInitedHandler { payload in
            initBox.fulfill(payload)
        }

        try ctx.evaluateSync(code, sourceURL: "music-plugin:///\(pluginId).js")

        // Check if script already called send(inited) synchronously, otherwise wait briefly for async init (e.g. checkUpdate then send(inited))
        var initedJson = try ctx.callFunctionSync("__lxGetInited", arguments: [])
        if initedJson.isEmpty {
            initedJson = await initBox.wait(timeoutSeconds: min(timeoutSeconds, 5.0)) ?? ""
        }

        var supported: [PlatformCode: [AudioQuality]] = [:]
        if let data = initedJson.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let sources = dict["sources"] as? [String: Any] {
            for (platformKey, value) in sources {
                guard let info = value as? [String: Any] else { continue }
                let actions = info["actions"] as? [String] ?? ["musicUrl"]
                guard actions.contains("musicUrl") else { continue }
                let rawQualities = info["qualitys"] as? [String] ?? ["128k", "320k"]
                let mapped = rawQualities.compactMap { AudioQuality(rawValue: $0.lowercased()) }
                let uniqueSorted = Array(Set(mapped)).sorted()
                if !uniqueSorted.isEmpty {
                    supported[PlatformCode.normalize(platformKey)] = uniqueSorted
                }
            }
        }

        guard !supported.isEmpty else {
            throw PluginError.invalidScript("LX 音源未声明任何支持 musicUrl 的平台")
        }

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
        var musicInfo: [String: Any] = [
            "id": track.id,
            "songmid": track.resolverSongId,
            "name": track.title,
            "singer": track.artist
        ]
        if let album = track.album { musicInfo["albumName"] = album }
        if let raw = track.rawPayload {
            for (k, v) in raw {
                musicInfo[k] = v.toFoundationObject()
            }
        }

        let infoData = try JSONSerialization.data(withJSONObject: musicInfo)
        let infoJson = String(data: infoData, encoding: .utf8) ?? "{}"

        let result = try await runtime.callAsyncFunction(
            "__lxResolve",
            argumentsPrefix: [platform.code, quality.rawValue, infoJson]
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
    private var continuation: CheckedContinuation<String?, Never>?

    func fulfill(_ value: String) {
        let cont: CheckedContinuation<String?, Never>? = lock.withLock {
            payload = value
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
                    let existing: String? = self.lock.withLock {
                        if let p = self.payload {
                            return p
                        }
                        self.continuation = cont
                        return nil
                    }
                    if let existing {
                        cont.resume(returning: existing)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeoutSeconds) * 1_000_000_000))
                let cont: CheckedContinuation<String?, Never>? = self.lock.withLock {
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
