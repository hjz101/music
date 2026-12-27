import Foundation
import Observation
import SwiftData

public struct SourceHealthResult: Equatable, Sendable {
    public let isHealthy: Bool
    public let latencyMs: Int
    public let message: String

    public init(isHealthy: Bool, latencyMs: Int, message: String) {
        self.isHealthy = isHealthy
        self.latencyMs = latencyMs
        self.message = message
    }
}

public struct CR3SubProviderPreferences: Codable, Equatable, Sendable {
    public var disabledProviderIds: Set<String>
    public var orderedProviderIds: [String]

    public init(disabledProviderIds: Set<String> = [], orderedProviderIds: [String] = []) {
        self.disabledProviderIds = disabledProviderIds
        self.orderedProviderIds = orderedProviderIds
    }
}

public struct CR3SubProviderItem: Equatable, Identifiable, Sendable {
    public var id: String { descriptor.id }
    public let descriptor: CR3ProviderDescriptor
    public let isEnabled: Bool

    public init(descriptor: CR3ProviderDescriptor, isEnabled: Bool) {
        self.descriptor = descriptor
        self.isEnabled = isEnabled
    }
}

@Observable
@MainActor
public final class PluginManager {
    public private(set) var installedPlugins: [InstalledPluginRecord] = []
    public private(set) var subscriptions: [PluginSubscriptionRecord] = []
    public private(set) var cr3PreferencesRevision: UInt64 = 0

    private let modelContext: ModelContext
    private let pluginsDirectory: URL
    private let cr3PreferencesFileURL: URL
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let keyCache = PluginKeyCache()

    private var catalogAdapters: [String: MusicFreePluginAdapter] = [:]
    private var cr3Adapters: [String: CR3PluginAdapter] = [:]
    private var cr3PreferencesByPluginId: [String: CR3SubProviderPreferences] = [:]
    private var lxResolvers: [String: LXPluginResolver] = [:]
    private var qtResolvers: [String: QTPluginResolver] = [:]
    private var toggleGenerationByPluginId: [String: UInt64] = [:]

    public init(
        modelContext: ModelContext,
        pluginsDirectory: URL,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.modelContext = modelContext
        self.pluginsDirectory = pluginsDirectory
        self.cr3PreferencesFileURL = pluginsDirectory.appendingPathComponent("cr3-provider-preferences.json")
        self.secretStore = secretStore
        self.httpClient = httpClient
        try? FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
        loadCR3PreferencesFromDisk()
        reloadRecords()
    }

    private enum LoadedRuntime {
        case musicFree(MusicFreePluginAdapter)
        case cr3(CR3PluginAdapter)
        case lx(LXPluginResolver)
        case qt(QTPluginResolver)

        var metadata: PluginMetadata {
            switch self {
            case .musicFree(let p): return p.metadata
            case .cr3(let a): return a.metadata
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
        if let sourceURL {
            try Self.validatePluginURL(sourceURL)
        }
        let kind = try PluginFormatDetector.detect(code: code)
        let preExisting = sourceURL.flatMap { url in
            installedPlugins.first(where: { $0.sourceURLString == url.absoluteString })
        }
        let provisionalId = preExisting?.pluginId ?? UUID().uuidString

        // Atomic validation: instantiate & verify in memory BEFORE mutating state, disk, or SwiftData.
        var loaded = try await buildRuntime(pluginId: provisionalId, protocolKind: kind, code: code)
        var metadata = loaded.metadata

        // Re-check after await in case a concurrent import inserted the same sourceURL.
        let existingRecord = sourceURL.flatMap { url in
            installedPlugins.first(where: { $0.sourceURLString == url.absoluteString })
        }
        let pluginId = existingRecord?.pluginId ?? provisionalId
        if pluginId != provisionalId {
            loaded = try await buildRuntime(pluginId: pluginId, protocolKind: kind, code: code)
            metadata = loaded.metadata
        }

        try FileManager.default.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
        let destURL = scriptFileURL(for: pluginId)

        let userVarsJSON = (try? String(data: JSONEncoder().encode(metadata.userVariables), encoding: .utf8)) ?? "[]"
        let platformMap = metadata.supportedQualitiesByPlatform.reduce(into: [String: [String]]()) { acc, pair in
            acc[pair.key.code] = pair.value.map(\.rawValue)
        }
        let platformsJSON = (try? String(data: JSONEncoder().encode(platformMap), encoding: .utf8)) ?? "{}"

        if let record = existingRecord {
            let previousDiskCode = try? String(contentsOf: destURL, encoding: .utf8)
            try code.write(to: destURL, atomically: true, encoding: .utf8)
            let oldName = record.name
            let oldVersion = record.version
            let oldAuthor = record.author
            let oldDesc = record.pluginDescription
            let oldProto = record.protocolKindRaw
            let oldPlatform = record.platformName
            let oldVars = record.userVariablesSpecJSON
            let oldPlatforms = record.supportedPlatformsJSON

            record.name = metadata.name
            record.version = metadata.version
            record.author = metadata.author
            record.pluginDescription = metadata.description
            record.protocolKindRaw = kind.rawValue
            record.platformName = metadata.platformName
            record.userVariablesSpecJSON = userVarsJSON
            record.supportedPlatformsJSON = platformsJSON
            do {
                try modelContext.save()
            } catch {
                record.name = oldName
                record.version = oldVersion
                record.author = oldAuthor
                record.pluginDescription = oldDesc
                record.protocolKindRaw = oldProto
                record.platformName = oldPlatform
                record.userVariablesSpecJSON = oldVars
                record.supportedPlatformsJSON = oldPlatforms
                if let previousDiskCode {
                    try? previousDiskCode.write(to: destURL, atomically: true, encoding: .utf8)
                }
                throw error
            }

            unloadRuntime(pluginId: pluginId)
            if record.isEnabled {
                registerRuntime(loaded, pluginId: pluginId)
            }
            reloadRecords()
            return record
        }

        try code.write(to: destURL, atomically: true, encoding: .utf8)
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
        try Self.validatePluginURL(url)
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
            var seenURLs: Set<String> = []
            for entry in list {
                guard let urlStr = entry["url"] as? String,
                      let pluginURL = URL(string: urlStr),
                      (try? Self.validatePluginURL(pluginURL)) != nil,
                      seenURLs.insert(pluginURL.absoluteString).inserted else { continue }
                guard let scriptResp = try? await httpClient.send(HTTPBridgeRequest(url: pluginURL, method: "GET", timeoutSeconds: 15)),
                      (200..<300).contains(scriptResp.statusCode) else { continue }
                if let rec = try? await importPlugin(code: scriptResp.body, sourceURL: pluginURL) {
                    imported.append(rec)
                }
            }
            if imported.isEmpty {
                throw PluginError.invalidScript("订阅列表未包含任何可导入的有效插件")
            }
            let subName = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            try upsertSubscription(
                urlString: url.absoluteString,
                name: (subName?.isEmpty == false ? subName! : (url.host ?? "插件订阅")),
                pluginCount: imported.count
            )
            return imported
        }

        let single = try await importPlugin(code: resp.body, sourceURL: url)
        return [single]
    }

    public func saveSubscriptionURL(_ url: URL, name: String? = nil) {
        try? persistSubscriptionURL(url, name: name)
    }

    func persistSubscriptionURL(_ url: URL, name: String?) throws {
        try Self.validatePluginURL(url)
        let display = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        try upsertSubscription(
            urlString: url.absoluteString,
            name: (display?.isEmpty == false ? display! : (url.host ?? "插件订阅")),
            pluginCount: 0,
            preserveExistingCount: true
        )
    }

    public func refreshSubscription(urlString: String) async throws -> Int {
        guard let url = URL(string: urlString) else {
            throw PluginError.executionFailed("订阅 URL 无效")
        }
        try Self.validatePluginURL(url)
        let updated = try await importFromURL(url)
        return updated.count
    }

    public func refreshAllSubscriptions() async -> (updatedPlugins: Int, failedCount: Int) {
        var updatedPlugins = 0
        var failedCount = 0
        for sub in subscriptions {
            do {
                updatedPlugins += try await refreshSubscription(urlString: sub.urlString)
            } catch {
                failedCount += 1
            }
        }
        return (updatedPlugins, failedCount)
    }

    public func deleteSubscription(urlString: String) throws {
        guard hasSubscriptionEntity else { return }
        let descriptor = FetchDescriptor<PluginSubscriptionRecord>(
            predicate: #Predicate { $0.urlString == urlString }
        )
        if let record = try modelContext.fetch(descriptor).first {
            modelContext.delete(record)
            do { try modelContext.save() }
            catch {
                modelContext.rollback()
                reloadRecords()
                throw error
            }
            reloadRecords()
        }
    }

    public func updatePluginFromSource(pluginId: String) async throws -> InstalledPluginRecord {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }),
              let urlStr = record.sourceURLString,
              let url = URL(string: urlStr) else {
            throw PluginError.executionFailed("该插件无远端来源 URL，无法自动更新")
        }
        try Self.validatePluginURL(url)
        let imported = try await importFromURL(url)
        return imported.first ?? record
    }

    public func checkHealth(pluginId: String) async -> SourceHealthResult {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else {
            return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "插件不存在")
        }
        guard record.isEnabled else {
            return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "未启用")
        }
        let start = Date()
        switch record.protocolKind {
        case .musicFree:
            guard let adapter = catalogAdapters[pluginId] else {
                return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "运行态未加载")
            }
            do {
                let page = try await adapter.search(query: "music", page: 1, type: .music)
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                return SourceHealthResult(
                    isHealthy: true,
                    latencyMs: ms,
                    message: "正常（返回 \(page.tracks.count) 首）"
                )
            } catch {
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                return SourceHealthResult(
                    isHealthy: false,
                    latencyMs: ms,
                    message: LogRedactor.redact(error.localizedDescription)
                )
            }
        case .cr3:
            guard let adapter = cr3Adapters[pluginId] else {
                return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "CR3 运行态未加载")
            }
            let activeHandles = activeCR3CatalogHandles(for: adapter, pluginId: pluginId)
            if let firstProvider = activeHandles.first {
                do {
                    let page = try await firstProvider.search(query: "music", page: 1, type: .music)
                    let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return SourceHealthResult(
                        isHealthy: true,
                        latencyMs: ms,
                        message: "正常（启用 \(activeHandles.count)/\(adapter.catalogProviders.count) 个平台，返回 \(page.tracks.count) 首）"
                    )
                } catch {
                    let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                    return SourceHealthResult(
                        isHealthy: false,
                        latencyMs: ms,
                        message: LogRedactor.redact(error.localizedDescription)
                    )
                }
            }
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SourceHealthResult(isHealthy: true, latencyMs: ms, message: "CR3 运行态就绪")
        case .lxMusic:
            guard lxResolvers[pluginId] != nil else {
                return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "初始化未完成")
            }
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SourceHealthResult(isHealthy: true, latencyMs: ms, message: "LX 运行态就绪")
        case .qtPlugin:
            guard qtResolvers[pluginId] != nil else {
                return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "初始化未完成")
            }
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SourceHealthResult(isHealthy: true, latencyMs: ms, message: "QT 运行态就绪")
        }
    }

    public func setEnabled(_ enabled: Bool, forPluginId pluginId: String) async throws {
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else { return }
        let nextGen = (toggleGenerationByPluginId[pluginId] ?? 0) &+ 1
        toggleGenerationByPluginId[pluginId] = nextGen

        if enabled {
            let code = try String(contentsOf: scriptFileURL(for: pluginId), encoding: .utf8)
            let loaded = try await buildRuntime(pluginId: pluginId, protocolKind: record.protocolKind, code: code)
            guard toggleGenerationByPluginId[pluginId] == nextGen,
                  let currentRecord = installedPlugins.first(where: { $0.pluginId == pluginId }) else {
                return
            }
            registerRuntime(loaded, pluginId: pluginId)
            currentRecord.isEnabled = true
            try modelContext.save()
            reloadRecords()
        } else {
            unloadRuntime(pluginId: pluginId)
            record.isEnabled = false
            try modelContext.save()
            reloadRecords()
        }
    }

    public func moveResolver(fromOffsets source: IndexSet, toOffset destination: Int) {
        var resolvers = installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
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

    public struct ResolverBenchmarkItem: Identifiable, Sendable {
        public let pluginId: String
        public let name: String
        public let result: SourceHealthResult
        public var id: String { pluginId }
    }

    /// Benchmarks all enabled media resolver plugins (LX / QT) and reorders resolverPriority
    /// so healthy lowest-latency resolvers execute first.
    public func benchmarkAndSortResolvers() async -> [ResolverBenchmarkItem] {
        let targets = installedPlugins.filter {
            ($0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin) && $0.isEnabled
        }
        guard !targets.isEmpty else { return [] }

        var results: [ResolverBenchmarkItem] = []
        for record in targets {
            let health = await checkHealth(pluginId: record.pluginId)
            results.append(ResolverBenchmarkItem(pluginId: record.pluginId, name: record.name, result: health))
        }

        results.sort { lhs, rhs in
            if lhs.result.isHealthy != rhs.result.isHealthy {
                return lhs.result.isHealthy && !rhs.result.isHealthy
            }
            return lhs.result.latencyMs < rhs.result.latencyMs
        }

        let rankById = Dictionary(uniqueKeysWithValues: results.enumerated().map { ($0.element.pluginId, $0.offset) })
        let allResolvers = installedPlugins.filter { $0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin }
        var nextDisabledRank = results.count
        for record in allResolvers.sorted(by: { $0.resolverPriority < $1.resolverPriority }) {
            if let rank = rankById[record.pluginId] {
                record.resolverPriority = rank
            } else {
                record.resolverPriority = nextDisabledRank
                nextDisabledRank += 1
            }
        }
        try? modelContext.save()
        reloadRecords()
        return results
    }

    public func deletePlugin(id pluginId: String) throws {
        toggleGenerationByPluginId[pluginId] = (toggleGenerationByPluginId[pluginId] ?? 0) &+ 1
        guard let record = installedPlugins.first(where: { $0.pluginId == pluginId }) else { return }
        unloadRuntime(pluginId: pluginId)
        if cr3PreferencesByPluginId.removeValue(forKey: pluginId) != nil {
            saveCR3PreferencesToDisk()
            cr3PreferencesRevision &+= 1
        }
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
        _ = cr3PreferencesRevision
        var providers: [any MusicSourceProvider] = []
        for record in installedPlugins where record.isEnabled {
            switch record.protocolKind {
            case .musicFree:
                if let mf = catalogAdapters[record.pluginId] {
                    providers.append(mf)
                }
            case .cr3:
                if let cr3 = cr3Adapters[record.pluginId] {
                    providers.append(contentsOf: activeCR3CatalogHandles(for: cr3, pluginId: record.pluginId))
                }
            case .lxMusic, .qtPlugin:
                break
            }
        }
        return providers
    }

    public func catalogProvider(forPluginId id: String) -> (any MusicSourceProvider)? {
        if let officialPlatform = OfficialCatalogProvider.platform(forOfficialSourceId: id) {
            return OfficialFirstPlatformProvider(
                platform: officialPlatform,
                httpClient: httpClient,
                pluginFallbacks: catalogProviders(forPlatform: officialPlatform)
            )
        }
        if let mf = catalogAdapters[id] { return mf }
        if let adapter = cr3Adapters[id] {
            return activeCR3CatalogHandles(for: adapter, pluginId: id).first
        }
        return enabledCatalogProviders().first { $0.sourceId == id }
    }

    /// A saved track can still use its exact original CR3 source for playback and lyrics.
    public func playbackProvider(forSourceId id: String) -> (any MusicSourceProvider)? {
        for adapter in cr3Adapters.values where id.hasPrefix("\(adapter.pluginId)::") {
            if let origin = adapter.catalogProvider(forSourceId: id) { return origin }
        }
        return catalogProvider(forPluginId: id)
    }

    public func catalogProviders(
        forPlatform platform: PlatformCode,
        preferredSourceId: String? = nil
    ) -> [any MusicSourceProvider] {
        let all = enabledCatalogProviders()
        let filtered = all.filter { provider in
            if let cr3 = provider as? CR3ProviderHandle {
                return cr3.descriptorInfo.platformCode == platform
            }
            if let mf = provider as? MusicFreePluginAdapter {
                let normalized = PlatformCode.normalize(mf.metadata.platformName ?? mf.displayName)
                return normalized == platform
            }
            return false
        }
        if let preferred = preferredSourceId,
           let exact = filtered.first(where: { $0.sourceId == preferred }) {
            var ordered: [any MusicSourceProvider] = [exact]
            for item in filtered where item.sourceId != exact.sourceId {
                ordered.append(item)
            }
            return ordered
        }
        return filtered
    }

    /// Standard platforms backed by at least one enabled catalog plugin or audio resolver (LX / QT / CR3 / MusicFree).
    public func activePlatforms() -> [PlatformCode] {
        var present = Set<PlatformCode>()
        for resolver in enabledMediaResolvers() {
            for plat in resolver.supportedQualitiesByPlatform.keys {
                if case .custom = plat { continue }
                present.insert(plat)
            }
        }
        for provider in enabledCatalogProviders() {
            if let cr3 = provider as? CR3ProviderHandle {
                let plat = cr3.descriptorInfo.platformCode
                if case .custom = plat { continue }
                present.insert(plat)
            } else if let mf = provider as? MusicFreePluginAdapter {
                let plat = PlatformCode.normalize(mf.metadata.platformName ?? mf.displayName)
                if case .custom = plat { continue }
                present.insert(plat)
            }
        }
        for record in installedPlugins where record.isEnabled && record.protocolKind != .cr3 {
            for plat in record.decodedSupportedQualitiesByPlatform().keys {
                if case .custom = plat { continue }
                present.insert(plat)
            }
        }
        return OfficialCatalogProvider.supportedPlatforms.filter { present.contains($0) }
    }

    /// Returns one `OfficialFirstPlatformProvider` per active standard platform (KG, KW, MG, QS, TX, WY),
    /// followed by any non-standard custom catalog plugins (e.g. custom MusicFree scripts).
    public func officialFirstCatalogProviders() -> [any MusicSourceProvider] {
        var result: [any MusicSourceProvider] = activePlatforms().map { plat in
            OfficialFirstPlatformProvider(
                platform: plat,
                httpClient: httpClient,
                pluginFallbacks: catalogProviders(forPlatform: plat)
            )
        }
        for provider in enabledCatalogProviders() {
            if provider is CR3ProviderHandle {
                if let cr3 = provider as? CR3ProviderHandle, case .custom = cr3.descriptorInfo.platformCode {
                    result.append(provider)
                }
            } else if let mf = provider as? MusicFreePluginAdapter {
                let plat = PlatformCode.normalize(mf.metadata.platformName ?? mf.displayName)
                if case .custom = plat {
                    result.append(provider)
                }
            } else {
                result.append(provider)
            }
        }
        return result
    }

    public func enabledMediaResolvers() -> [any MediaURLResolver] {
        let sorted = installedPlugins
            .filter { $0.isEnabled && ($0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin || $0.protocolKind == .cr3) }
            .sorted {
                let leftIsDedicated = ($0.protocolKind == .lxMusic || $0.protocolKind == .qtPlugin)
                let rightIsDedicated = ($1.protocolKind == .lxMusic || $1.protocolKind == .qtPlugin)
                if leftIsDedicated != rightIsDedicated {
                    return leftIsDedicated
                }
                return $0.resolverPriority < $1.resolverPriority
            }
        return sorted.compactMap { record -> (any MediaURLResolver)? in
            switch record.protocolKind {
            case .lxMusic: return lxResolvers[record.pluginId]
            case .qtPlugin: return qtResolvers[record.pluginId]
            case .cr3:
                guard let adapter = cr3Adapters[record.pluginId] else { return nil }
                let prefs = cr3PreferencesByPluginId[record.pluginId] ?? CR3SubProviderPreferences()
                let enabled = adapter.providerDescriptors.filter {
                    $0.capabilities.contains(.resolveMedia) && !prefs.disabledProviderIds.contains($0.id)
                }.sorted {
                    (prefs.orderedProviderIds.firstIndex(of: $0.id) ?? Int.max)
                        < (prefs.orderedProviderIds.firstIndex(of: $1.id) ?? Int.max)
                }
                return enabled.isEmpty ? nil : adapter.resolver(for: enabled)
            case .musicFree: return nil
            }
        }
    }

    public func cr3SubProviders(forPluginId pluginId: String) -> [CR3SubProviderItem] {
        _ = cr3PreferencesRevision
        guard let adapter = cr3Adapters[pluginId] else { return [] }
        let prefs = cr3PreferencesByPluginId[pluginId] ?? CR3SubProviderPreferences()
        let orderIndex = Dictionary(uniqueKeysWithValues: prefs.orderedProviderIds.enumerated().map { ($1, $0) })
        let catalogHandles = adapter.catalogProviders.enumerated().sorted { lhs, rhs in
            let lRank = orderIndex[lhs.element.providerId] ?? (10_000 + lhs.offset)
            let rRank = orderIndex[rhs.element.providerId] ?? (10_000 + rhs.offset)
            return lRank < rRank
        }
        return catalogHandles.map { _, handle in
            CR3SubProviderItem(
                descriptor: handle.descriptorInfo,
                isEnabled: !prefs.disabledProviderIds.contains(handle.providerId)
            )
        }
    }

    public func setCR3SubProviderEnabled(pluginId: String, providerId: String, isEnabled: Bool) {
        var prefs = cr3PreferencesByPluginId[pluginId] ?? CR3SubProviderPreferences()
        if isEnabled {
            prefs.disabledProviderIds.remove(providerId)
        } else {
            prefs.disabledProviderIds.insert(providerId)
        }
        cr3PreferencesByPluginId[pluginId] = prefs
        saveCR3PreferencesToDisk()
        cr3PreferencesRevision &+= 1
    }

    public func moveCR3SubProvider(pluginId: String, fromOffsets source: IndexSet, toOffset destination: Int) {
        var items = cr3SubProviders(forPluginId: pluginId).map(\.id)
        guard items.count > 1 else { return }
        let moving = source.compactMap { items.indices.contains($0) ? items[$0] : nil }
        let adjustedDestination = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) where items.indices.contains(index) {
            items.remove(at: index)
        }
        let target = max(0, min(adjustedDestination, items.count))
        items.insert(contentsOf: moving, at: target)

        var prefs = cr3PreferencesByPluginId[pluginId] ?? CR3SubProviderPreferences()
        prefs.orderedProviderIds = items
        cr3PreferencesByPluginId[pluginId] = prefs
        saveCR3PreferencesToDisk()
        cr3PreferencesRevision &+= 1
    }

    public func logs(forPluginId pluginId: String) -> [PluginLogEntry] {
        if let mf = catalogAdapters[pluginId] { return mf.recentLogs() }
        if let cr3 = cr3Adapters[pluginId] { return cr3.recentLogs() }
        if let lx = lxResolvers[pluginId] { return lx.recentLogs() }
        if let qt = qtResolvers[pluginId] { return qt.recentLogs() }
        return []
    }

    // MARK: - Private

    private var hasSubscriptionEntity: Bool {
        modelContext.container.schema.entities.contains { $0.name == "PluginSubscriptionRecord" }
    }

    private func reloadRecords() {
        let descriptor = FetchDescriptor<InstalledPluginRecord>(
            sortBy: [SortDescriptor(\.resolverPriority), SortDescriptor(\.installedAt)]
        )
        installedPlugins = (try? modelContext.fetch(descriptor)) ?? []

        if hasSubscriptionEntity {
            let subDescriptor = FetchDescriptor<PluginSubscriptionRecord>(
                sortBy: [SortDescriptor(\.lastUpdatedAt, order: .reverse)]
            )
            subscriptions = (try? modelContext.fetch(subDescriptor)) ?? []
        } else {
            subscriptions = []
        }
    }

    private func upsertSubscription(
        urlString: String,
        name: String,
        pluginCount: Int,
        preserveExistingCount: Bool = false
    ) throws {
        guard hasSubscriptionEntity else { return }
        let descriptor = FetchDescriptor<PluginSubscriptionRecord>(
            predicate: #Predicate { $0.urlString == urlString }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.name = name
            if !preserveExistingCount {
                existing.pluginCount = pluginCount
                existing.lastUpdatedAt = Date()
            }
        } else {
            modelContext.insert(
                PluginSubscriptionRecord(
                    urlString: urlString,
                    name: name,
                    pluginCount: pluginCount,
                    lastUpdatedAt: Date()
                )
            )
        }
        do { try modelContext.save() }
        catch {
            modelContext.rollback()
            reloadRecords()
            throw error
        }
        reloadRecords()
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

        case .cr3:
            let store = secretStore
            let cache = keyCache
            let adapter = try await CR3PluginAdapter(
                pluginId: pluginId,
                code: code,
                httpClient: httpClient,
                userVariablesProvider: {
                    Self.readAllSecrets(store: store, pluginId: pluginId, keys: cache.get(pluginId: pluginId))
                }
            )
            return .cr3(adapter)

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
        case .cr3(let adapter):
            keyCache.set(pluginId: pluginId, keys: adapter.metadata.userVariables.map(\.key))
            cr3Adapters[pluginId] = adapter
        case .lx(let resolver):
            lxResolvers[pluginId] = resolver
        case .qt(let resolver):
            qtResolvers[pluginId] = resolver
        }
    }

    private func unloadRuntime(pluginId: String) {
        catalogAdapters.removeValue(forKey: pluginId)
        cr3Adapters.removeValue(forKey: pluginId)
        lxResolvers.removeValue(forKey: pluginId)
        qtResolvers.removeValue(forKey: pluginId)
    }

    private static func validatePluginURL(_ url: URL) throws {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            throw PluginError.executionFailed("插件 URL 必须为不含账密的 http/https 地址")
        }
    }

    private func activeCR3CatalogHandles(for adapter: CR3PluginAdapter, pluginId: String) -> [CR3ProviderHandle] {
        let prefs = cr3PreferencesByPluginId[pluginId] ?? CR3SubProviderPreferences()
        let orderIndex = Dictionary(uniqueKeysWithValues: prefs.orderedProviderIds.enumerated().map { ($1, $0) })
        return adapter.catalogProviders
            .enumerated()
            .filter { !prefs.disabledProviderIds.contains($0.element.providerId) }
            .sorted { lhs, rhs in
                let lRank = orderIndex[lhs.element.providerId] ?? (10_000 + lhs.offset)
                let rRank = orderIndex[rhs.element.providerId] ?? (10_000 + rhs.offset)
                return lRank < rRank
            }
            .map(\.element)
    }

    private func loadCR3PreferencesFromDisk() {
        guard let data = try? Data(contentsOf: cr3PreferencesFileURL),
              let decoded = try? JSONDecoder().decode([String: CR3SubProviderPreferences].self, from: data) else {
            cr3PreferencesByPluginId = [:]
            return
        }
        cr3PreferencesByPluginId = decoded
    }

    private func saveCR3PreferencesToDisk() {
        guard let data = try? JSONEncoder().encode(cr3PreferencesByPluginId) else { return }
        try? data.write(to: cr3PreferencesFileURL, options: .atomic)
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
