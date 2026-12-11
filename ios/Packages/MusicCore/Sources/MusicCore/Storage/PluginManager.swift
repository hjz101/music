import Foundation
import Observation
import SwiftData

@Observable
@MainActor
public final class PluginManager {
    public private(set) var installedPlugins: [InstalledPluginRecord] = []

    private let modelContext: ModelContext
    private let pluginsDirectory: URL
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let keyCache = PluginKeyCache()

    private var catalogAdapters: [String: MusicFreePluginAdapter] = [:]
    private var lxResolvers: [String: LXPluginResolver] = [:]
    private var qtResolvers: [String: QTPluginResolver] = [:]

    public init(
        modelContext: ModelContext,
        pluginsDirectory: URL,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.modelContext = modelContext
        self.pluginsDirectory = pluginsDirectory
        self.secretStore = secretStore
        self.httpClient = httpClient
        try? FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
        reloadRecords()
    }

    private enum LoadedRuntime {
        case musicFree(MusicFreePluginAdapter)
        case lx(LXPluginResolver)
        case qt(QTPluginResolver)

        var metadata: PluginMetadata {
            switch self {
            case .musicFree(let p): return p.metadata
            case .lx(let r): return r.metadata
            case .qt(let r): return r.metadata
            }
        }
    }

    public func loadAllEnabledPlugins() async {
        reloadRecords()
        let candidates: [(pluginId: String, kind: PluginProtocolKind, code: String)] = installedPlugins.compactMap { record in
            guard record.isEnabled else { return nil }
            let fileURL = scriptFileURL(for: record.pluginId)
            guard let code = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
            return (record.pluginId, record.protocolKind, code)
        }
        guard !candidates.isEmpty else { return }

        await withTaskGroup(of: (String, LoadedRuntime?).self) { group in
            for item in candidates {
                group.addTask {
                    let loaded = try? await self.buildRuntime(
                        pluginId: item.pluginId,
                        protocolKind: item.kind,
                        code: item.code
                    )
                    return (item.pluginId, loaded)
                }
            }
            for await (pluginId, loaded) in group {
                if let loaded {
                    registerRuntime(loaded, pluginId: pluginId)
                }
            }
        }
    }

    public func importPlugin(code: String, sourceURL: URL? = nil) async throws -> InstalledPluginRecord {
        let kind = try PluginFormatDetector.detect(code: code)
        let pluginId = UUID().uuidString

        // Atomic validation: instantiate & verify in memory BEFORE mutating state, disk, or SwiftData.
        let loaded = try await buildRuntime(pluginId: pluginId, protocolKind: kind, code: code)
        let metadata = loaded.metadata

        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
        let destURL = scriptFileURL(for: pluginId)
        try code.write(to: destURL, atomically: true, encoding: .utf8)

        let userVarsJSON = (try? String(data: JSONEncoder().encode(metadata.userVariables), encoding: .utf8)) ?? "[]"
        let platformMap = metadata.supportedQualitiesByPlatform.reduce(into: [String: [String]]()) { acc, pair in
            acc[pair.key.code] = pair.value.map(\.rawValue)
        }
        let platformsJSON = (try? String(data: JSONEncoder().encode(platformMap), encoding: .utf8)) ?? "{}"
        let nextPriority = (installedPlugins.map(\.resolverPriority).max() ?? -1) + 1

        let record = InstalledPluginRecord(
            pluginId: pluginId,
            name: metadata.name,
            version: metadata.version,
            author: metadata.author,
            pluginDescription: metadata.description,
            protocolKind: kind,
            platformName: metadata.platformName,
            sourceURLString: sourceURL?.absoluteString,
            isEnabled: true,
            resolverPriority: nextPriority,
            userVariablesSpecJSON: userVarsJSON,
            supportedPlatformsJSON: platformsJSON
        )

        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(record)
            try? FileManager.default.removeItem(at: destURL)
            throw error
        }

        registerRuntime(loaded, pluginId: pluginId)
        reloadRecords()
        return record
    }

    public func importFromURL(_ url: URL) async throws -> [InstalledPluginRecord] {
        let resp = try await httpClient.send(HTTPBridgeRequest(url: url, method: "GET", timeoutSeconds: 15))
        guard (200..<300).contains(resp.statusCode) else {
            throw PluginError.executionFailed("拉取插件失败：HTTP \(resp.statusCode)")
        }

        // Check if payload is a MusicFree subscription JSON `{ "plugins": [ { "url": "..." } ] }`
        let trimmed = resp.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let list = root["plugins"] as? [[String: Any]] {
            var imported: [InstalledPluginRecord] = []
            for entry in list {
                guard let urlStr = entry["url"] as? String, let pluginURL = URL(string: urlStr) else { continue }
                guard let scriptResp = try? await httpClient.send(HTTPBridgeRequest(url: pluginURL, method: "GET", timeoutSeconds: 15)),
                      (200..<300).contains(scriptResp.statusCode) else { continue }
                if let rec = try? await importPlugin(code: scriptResp.body, sourceURL: pluginURL) {
                    imported.append(rec)
                }
            }
            if imported.isEmpty {
                throw PluginError.invalidScript("订阅列表未包含任何可导入的有效插件")
            }
            return imported
        }

        let single = try await importPlugin(code: resp.body, sourceURL: url)
        return [single]
    }

    public func setEnabled(_ enabled: Bool, forPluginId pluginId: String) async throws {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else { return }
        if enabled {
            let code = try String(contentsOf: scriptFileURL(for: pluginId), encoding: .utf8)
            let loaded = try await buildRuntime(pluginId: pluginId, protocolKind: record.protocolKind, code: code)
            registerRuntime(loaded, pluginId: pluginId)
        } else {
            unloadRuntime(pluginId: pluginId)
        }
        record.isEnabled = enabled
        try modelContext.save()
        reloadRecords()
    }

    public func moveResolver(fromOffsets source: IndexSet, toOffset destination: Int) {
        var resolvers = installedPlugins.filter { $0.protocolKind != .musicFree }
        let moving = source.compactMap { resolvers.indices.contains($0) ? resolvers[$0] : nil }
        let adjustedDestination = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) where resolvers.indices.contains(index) {
            resolvers.remove(at: index)
        }
        let target = max(0, min(adjustedDestination, resolvers.count))
        resolvers.insert(contentsOf: moving, at: target)
        for (idx, record) in resolvers.enumerated() {
            record.resolverPriority = idx
        }
        try? modelContext.save()
        reloadRecords()
    }

    public func deletePlugin(id pluginId: String) throws {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else { return }
        unloadRuntime(pluginId: pluginId)
        for spec in record.decodedUserVariableSpecs() {
            try? secretStore.delete(forKey: secretKey(pluginId: pluginId, variableKey: spec.key))
        }
        try? FileManager.default.removeItem(at: scriptFileURL(for: pluginId))
        modelContext.delete(record)
        try modelContext.save()
        reloadRecords()
    }

    public func setUserVariable(pluginId: String, key: String, value: String) throws {
        let storageKey = secretKey(pluginId: pluginId, variableKey: key)
        if value.isEmpty {
            try secretStore.delete(forKey: storageKey)
        } else {
            try secretStore.set(value, forKey: storageKey)
        }
    }

    public func userVariables(forPluginId pluginId: String) -> [String: String] {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else { return [:] }
        var map: [String: String] = [:]
        for spec in record.decodedUserVariableSpecs() {
            if let val = try? secretStore.get(forKey: secretKey(pluginId: pluginId, variableKey: spec.key)) {
                map[spec.key] = val
            }
        }
        return map
    }

    public func enabledCatalogProviders() -> [any MusicSourceProvider] {
        installedPlugins
            .filter { $0.isEnabled && $0.protocolKind == .musicFree }
            .compactMap { catalogAdapters[$0.pluginId] }
    }

    public func catalogProvider(forPluginId id: String) -> (any MusicSourceProvider)? {
        catalogAdapters[id]
    }

    public func enabledMediaResolvers() -> [any MediaURLResolver] {
        installedPlugins
            .filter { $0.isEnabled && ($0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin) }
            .sorted { $0.resolverPriority < $1.resolverPriority }
            .compactMap { record -> (any MediaURLResolver)? in
                switch record.protocolKind {
                case .lxMusic: return lxResolvers[record.pluginId]
                case .qtPlugin: return qtResolvers[record.pluginId]
                case .musicFree: return nil
                }
            }
    }

    public func logs(forPluginId pluginId: String) -> [PluginLogEntry] {
        if let mf = catalogAdapters[pluginId] { return mf.recentLogs() }
        if let lx = lxResolvers[pluginId] { return lx.recentLogs() }
        if let qt = qtResolvers[pluginId] { return qt.recentLogs() }
        return []
    }

    // MARK: - Private

    private func reloadRecords() {
        let descriptor = FetchDescriptor<InstalledPluginRecord>(
            sortBy: [SortDescriptor(\.resolverPriority), SortDescriptor(\.installedAt)]
        )
        installedPlugins = (try? modelContext.fetch(descriptor)) ?? []
    }

    private func buildRuntime(
        pluginId: String,
        protocolKind: PluginProtocolKind,
        code: String
    ) async throws -> LoadedRuntime {
        switch protocolKind {
        case .musicFree:
            let store = secretStore
            let cache = keyCache
            let provider = try await MusicFreePluginAdapter(
                pluginId: pluginId,
                code: code,
                httpClient: httpClient,
                userVariablesProvider: {
                    Self.readAllSecrets(store: store, pluginId: pluginId, keys: cache.get(pluginId: pluginId))
                }
            )
            return .musicFree(provider)

        case .lxMusic:
            let resolver = try await LXPluginResolver(pluginId: pluginId, code: code, httpClient: httpClient)
            return .lx(resolver)

        case .qtPlugin:
            let resolver = try await QTPluginResolver(pluginId: pluginId, code: code, httpClient: httpClient)
            return .qt(resolver)
        }
    }

    private func registerRuntime(_ loaded: LoadedRuntime, pluginId: String) {
        switch loaded {
        case .musicFree(let provider):
            keyCache.set(pluginId: pluginId, keys: provider.metadata.userVariables.map(\.key))
            catalogAdapters[pluginId] = provider
        case .lx(let resolver):
            lxResolvers[pluginId] = resolver
        case .qt(let resolver):
            qtResolvers[pluginId] = resolver
        }
    }

    private func unloadRuntime(pluginId: String) {
        catalogAdapters.removeValue(forKey: pluginId)
        lxResolvers.removeValue(forKey: pluginId)
        qtResolvers.removeValue(forKey: pluginId)
    }

    private func scriptFileURL(for pluginId: String) -> URL {
        pluginsDirectory.appendingPathComponent("\(pluginId).js")
    }

    private func secretKey(pluginId: String, variableKey: String) -> String {
        "plugin.\(pluginId).\(variableKey)"
    }

    private nonisolated static func readAllSecrets(
        store: any SecretStore,
        pluginId: String,
        keys: [String]
    ) -> [String: String] {
        var result: [String: String] = [:]
        for key in keys {
            if let value = try? store.get(forKey: "plugin.\(pluginId).\(key)") {
                result[key] = value
            }
        }
        return result
    }
}

private final class PluginKeyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var keysByPlugin: [String: [String]] = [:]

    func set(pluginId: String, keys: [String]) {
        lock.withLock { keysByPlugin[pluginId] = keys }
    }

    func get(pluginId: String) -> [String] {
        lock.withLock { keysByPlugin[pluginId] ?? [] }
    }
}
