import CoreSpotlight
import Foundation
import MusicCore
import Observation
import UniformTypeIdentifiers

@Observable
@MainActor
final class SpotlightIndexer {
    static let enabledDefaultsKey = "com.hjz101.music.spotlightEnabled"

    private(set) var lastIndexedCount: Int = 0
    private(set) var lastIndexedAt: Date?
    private(set) var lastErrorMessage: String?
    private(set) var isIndexing: Bool = false

    private var debounceTask: Task<Void, Never>?
    private var serializedQueueTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    var isIndexingAvailable: Bool {
        CSSearchableIndex.isIndexingAvailable()
    }

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            if !isEnabled {
                debounceTask?.cancel()
                debounceTask = nil
                generation &+= 1
                let expectedGen = generation
                enqueueSerialized { [weak self] in
                    await self?.performClear(expectedGeneration: expectedGen)
                }
            }
        }
    }

    init() {
        if UserDefaults.standard.object(forKey: Self.enabledDefaultsKey) != nil {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
        } else {
            self.isEnabled = true
        }
    }

    func scheduleReindex(
        snapshotProvider: @escaping @MainActor () -> (favorites: [Track], localTracks: [Track], playlists: [UserPlaylistRecord])
    ) {
        debounceTask?.cancel()
        guard isEnabled else { return }

        generation &+= 1
        let expectedGen = generation
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self, self.isEnabled, self.generation == expectedGen else { return }
            let snap = snapshotProvider()
            let playlistSnapshots = snap.playlists.map {
                SpotlightPlaylistSnapshot(id: $0.playlistId, name: $0.name, tracks: $0.decodedTracks())
            }
            self.enqueueSerialized { [weak self] in
                await self?.performReindex(
                    favorites: snap.favorites,
                    localTracks: snap.localTracks,
                    playlists: playlistSnapshots,
                    expectedGeneration: expectedGen
                )
            }
        }
    }

    @discardableResult
    func reindexNow(
        favorites: [Track],
        localTracks: [Track],
        playlists: [UserPlaylistRecord]
    ) async -> Bool {
        debounceTask?.cancel()
        debounceTask = nil
        generation &+= 1
        let expectedGen = generation

        guard isEnabled else {
            await enqueueAndAwait { [weak self] in
                await self?.performClear(expectedGeneration: expectedGen)
            }
            return lastErrorMessage == nil
        }

        let playlistSnapshots = playlists.map {
            SpotlightPlaylistSnapshot(id: $0.playlistId, name: $0.name, tracks: $0.decodedTracks())
        }
        await enqueueAndAwait { [weak self] in
            await self?.performReindex(
                favorites: favorites,
                localTracks: localTracks,
                playlists: playlistSnapshots,
                expectedGeneration: expectedGen
            )
        }
        return lastErrorMessage == nil && isIndexingAvailable
    }

    func clearIndex() async {
        debounceTask?.cancel()
        debounceTask = nil
        generation &+= 1
        let expectedGen = generation
        await enqueueAndAwait { [weak self] in
            await self?.performClear(expectedGeneration: expectedGen)
        }
    }

    // MARK: - Serialized CoreSpotlight Operations

    private func enqueueSerialized(_ work: @escaping @MainActor () async -> Void) {
        let previous = serializedQueueTask
        serializedQueueTask = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    private func enqueueAndAwait(_ work: @escaping @MainActor () async -> Void) async {
        let previous = serializedQueueTask
        let next = Task { @MainActor in
            await previous?.value
            await work()
        }
        serializedQueueTask = next
        await next.value
    }

    private func performClear(expectedGeneration: UInt64) async {
        guard CSSearchableIndex.isIndexingAvailable() else {
            lastIndexedCount = 0
            lastErrorMessage = nil
            return
        }
        isIndexing = true
        defer { isIndexing = false }
        do {
            try await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: SpotlightDomain.all)
            if generation == expectedGeneration {
                lastIndexedCount = 0
                lastIndexedAt = Date()
                lastErrorMessage = nil
            }
        } catch {
            if generation == expectedGeneration {
                lastErrorMessage = LogRedactor.redact(error.localizedDescription)
            }
        }
    }

    private func performReindex(
        favorites: [Track],
        localTracks: [Track],
        playlists: [SpotlightPlaylistSnapshot],
        expectedGeneration: UInt64
    ) async {
        guard isEnabled, generation == expectedGeneration else { return }
        guard CSSearchableIndex.isIndexingAvailable() else {
            lastErrorMessage = "当前设备不支持 Spotlight 索引"
            return
        }
        isIndexing = true
        defer { isIndexing = false }

        let descriptors = SpotlightIndexBuilder.buildDescriptors(
            favorites: favorites,
            localTracks: localTracks,
            playlists: playlists
        )

        let items: [CSSearchableItem] = descriptors.map { descriptor in
            let contentType: UTType = descriptor.isPlaylist ? .playlist : .audio
            let attrs = CSSearchableItemAttributeSet(contentType: contentType)
            attrs.title = descriptor.title
            attrs.contentDescription = descriptor.subtitle
            attrs.keywords = descriptor.keywords
            return CSSearchableItem(
                uniqueIdentifier: descriptor.uniqueIdentifier,
                domainIdentifier: descriptor.domainIdentifier,
                attributeSet: attrs
            )
        }

        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: SpotlightDomain.all)
            // Re-verify toggle & generation after async delete so a concurrent disable never leaves stale items.
            guard isEnabled, generation == expectedGeneration else {
                lastIndexedCount = 0
                return
            }
            if !items.isEmpty {
                try await index.indexSearchableItems(items)
            }
            guard isEnabled, generation == expectedGeneration else {
                try? await index.deleteSearchableItems(withDomainIdentifiers: SpotlightDomain.all)
                lastIndexedCount = 0
                return
            }
            lastIndexedCount = items.count
            lastIndexedAt = Date()
            lastErrorMessage = nil
        } catch {
            if generation == expectedGeneration {
                lastErrorMessage = LogRedactor.redact(error.localizedDescription)
            }
        }
    }
}
