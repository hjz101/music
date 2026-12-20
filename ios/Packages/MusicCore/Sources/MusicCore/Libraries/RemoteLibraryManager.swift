import Foundation
import Observation
import SwiftData

@Observable
@MainActor
public final class RemoteLibraryManager {
    public private(set) var sources: [RemoteSourceRecord] = []

    private let modelContext: ModelContext
    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private var providersById: [String: any MusicSourceProvider] = [:]

    public init(
        modelContext: ModelContext,
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient()
    ) {
        self.modelContext = modelContext
        self.secretStore = secretStore
        self.httpClient = httpClient
        reloadSources()
    }

    @discardableResult
    public func addSource(
        name: String,
        kind: RemoteSourceKind,
        baseURL: URL,
        basePath: String = "/",
        username: String = "",
        password: String = ""
    ) throws -> RemoteSourceRecord {
        try Self.validateBaseURL(baseURL)
        let cleanedPath = basePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePath = cleanedPath.isEmpty ? "/" : cleanedPath
        guard WebDAVProvider.isSafePathString(effectivePath) else {
            throw WebDAVError.invalidPath
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = RemoteSourceRecord(
            name: trimmedName.isEmpty ? (baseURL.host ?? kind.displayName) : trimmedName,
            kind: kind,
            baseURLString: baseURL.absoluteString,
            basePath: effectivePath,
            username: username
        )

        let secretKey = Self.secretKey(for: record.sourceId)
        if !password.isEmpty {
            try secretStore.set(password, forKey: secretKey)
        }

        modelContext.insert(record)
        do {
            try modelContext.save()
        } catch {
            if !password.isEmpty {
                try? secretStore.delete(forKey: secretKey)
            }
            throw error
        }

        reloadSources()
        return record
    }

    public func testConnection(
        kind: RemoteSourceKind,
        baseURL: URL,
        basePath: String = "/",
        username: String = "",
        password: String = ""
    ) async throws {
        try Self.validateBaseURL(baseURL)
        let cleanedPath = basePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePath = cleanedPath.isEmpty ? "/" : cleanedPath
        guard WebDAVProvider.isSafePathString(effectivePath) else {
            throw WebDAVError.invalidPath
        }
        let tempId = "temp-test-\(UUID().uuidString)"
        let tempSecrets = InMemorySecretStore()
        if !password.isEmpty {
            try tempSecrets.set(password, forKey: Self.secretKey(for: tempId))
        }
        let config = RemoteSourceConfig(
            id: tempId,
            name: baseURL.host ?? kind.displayName,
            kind: kind,
            baseURL: baseURL,
            basePath: effectivePath,
            username: username
        )
        switch kind {
        case .webdav:
            let provider = WebDAVProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
            try await provider.testConnection()
        case .opensubsonic:
            let provider = OpenSubsonicProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
            try await provider.testConnection()
        case .jellyfin, .emby:
            let provider = JellyfinEmbyProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
            try await provider.testConnection()
        case .plex:
            let provider = PlexProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
            try await provider.testConnection()
        }
    }

    public func deleteSource(id: String) throws {
        guard let record = sources.first(where: { $0.sourceId == id }) else { return }
        modelContext.delete(record)
        try modelContext.save()
        try? secretStore.delete(forKey: Self.secretKey(for: id))
        reloadSources()
    }

    public func updatePassword(_ password: String, forSourceId sourceId: String) throws {
        guard sources.contains(where: { $0.sourceId == sourceId }) else { return }
        let key = Self.secretKey(for: sourceId)
        if password.isEmpty {
            try secretStore.delete(forKey: key)
        } else {
            try secretStore.set(password, forKey: key)
        }
        reloadSources()
    }

    public func checkHealth(sourceId: String) async -> SourceHealthResult {
        guard let provider = providersById[sourceId] else {
            return SourceHealthResult(isHealthy: false, latencyMs: 0, message: "远端源不存在")
        }
        let start = Date()
        do {
            if let webdav = provider as? WebDAVProvider {
                try await webdav.testConnection()
            } else if let subsonic = provider as? OpenSubsonicProvider {
                try await subsonic.testConnection()
            } else if let jf = provider as? JellyfinEmbyProvider {
                try await jf.testConnection()
            } else if let plex = provider as? PlexProvider {
                try await plex.testConnection()
            }
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SourceHealthResult(isHealthy: true, latencyMs: ms, message: "连接正常")
        } catch {
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return SourceHealthResult(
                isHealthy: false,
                latencyMs: ms,
                message: LogRedactor.redact(error.localizedDescription)
            )
        }
    }

    public func provider(forSourceId sourceId: String) -> (any MusicSourceProvider)? {
        providersById[sourceId]
    }

    public func webDAVProvider(forSourceId sourceId: String) -> WebDAVProvider? {
        providersById[sourceId] as? WebDAVProvider
    }

    public func openSubsonicProvider(forSourceId sourceId: String) -> OpenSubsonicProvider? {
        providersById[sourceId] as? OpenSubsonicProvider
    }

    public var webDAVSources: [RemoteSourceRecord] {
        sources.filter { $0.kind == .webdav }
    }

    public var openSubsonicSources: [RemoteSourceRecord] {
        sources.filter { $0.kind == .opensubsonic }
    }

    public func enabledSearchProviders() -> [any MusicSourceProvider] {
        sources.compactMap { record in
            guard let provider = providersById[record.sourceId],
                  provider.capabilities.contains(.search) else {
                return nil
            }
            return provider
        }
    }

    // MARK: - Private

    private func reloadSources() {
        let desc = FetchDescriptor<RemoteSourceRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        sources = (try? modelContext.fetch(desc)) ?? []
        var rebuilt: [String: any MusicSourceProvider] = [:]
        for record in sources {
            guard let config = record.toConfig() else { continue }
            switch record.kind {
            case .webdav:
                rebuilt[record.sourceId] = WebDAVProvider(
                    config: config,
                    secretStore: secretStore,
                    httpClient: httpClient
                )
            case .opensubsonic:
                rebuilt[record.sourceId] = OpenSubsonicProvider(
                    config: config,
                    secretStore: secretStore,
                    httpClient: httpClient
                )
            case .jellyfin, .emby:
                rebuilt[record.sourceId] = JellyfinEmbyProvider(
                    config: config,
                    secretStore: secretStore,
                    httpClient: httpClient
                )
            case .plex:
                rebuilt[record.sourceId] = PlexProvider(
                    config: config,
                    secretStore: secretStore,
                    httpClient: httpClient
                )
            }
        }
        providersById = rebuilt
    }

    private static func secretKey(for sourceId: String) -> String {
        "remote.\(sourceId).password"
    }

    private static func validateBaseURL(_ url: URL) throws {
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              WebDAVProvider.isSafePathString(url.path),
              LogRedactor.redact(url.absoluteString) == url.absoluteString else {
            throw WebDAVError.invalidURL
        }
    }
}
