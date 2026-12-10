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

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = RemoteSourceRecord(
            name: trimmedName.isEmpty ? (baseURL.host ?? kind.displayName) : trimmedName,
            kind: kind,
            baseURLString: baseURL.absoluteString,
            basePath: basePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : basePath,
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
            basePath: basePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "/" : basePath,
            username: username
        )
        switch kind {
        case .webdav:
            let provider = WebDAVProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
            try await provider.testConnection()
        case .opensubsonic:
            let provider = OpenSubsonicProvider(config: config, secretStore: tempSecrets, httpClient: httpClient)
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

    public func provider(forSourceId sourceId: String) -> (any MusicSourceProvider)? {
        providersById[sourceId]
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
              url.user == nil, url.password == nil else {
            throw WebDAVError.invalidURL
        }
    }
}
