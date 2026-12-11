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
    private(set) var isIndexing: Bool = false

    private var scheduledTask: Task<Void, Never>?

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledDefaultsKey)
            if !isEnabled {
                scheduledTask?.cancel()
                scheduledTask = nil
                Task { await clearIndex() }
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
        favorites: [Track],
        localTracks: [Track],
        playlists: [UserPlaylistRecord]
    ) {
        scheduledTask?.cancel()
        guard isEnabled else { return }

        let playlistSnapshots = playlists.map {
            SpotlightPlaylistSnapshot(id: $0.playlistId, name: $0.name, tracks: $0.decodedTracks())
        }
        scheduledTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.performReindex(
                favorites: favorites,
                localTracks: localTracks,
                playlists: playlistSnapshots
            )
        }
    }

    func reindexNow(
        favorites: [Track],
        localTracks: [Track],
        playlists: [UserPlaylistRecord]
    ) async {
        scheduledTask?.cancel()
        scheduledTask = nil
        guard isEnabled else {
            await clearIndex()
            return
        }
        let playlistSnapshots = playlists.map {
            SpotlightPlaylistSnapshot(id: $0.playlistId, name: $0.name, tracks: $0.decodedTracks())
        }
        await performReindex(
            favorites: favorites,
            localTracks: localTracks,
            playlists: playlistSnapshots
        )
    }

    func clearIndex() async {
        guard CSSearchableIndex.isIndexingAvailable() else {
            lastIndexedCount = 0
            return
        }
        isIndexing = true
        defer { isIndexing = false }
        try? await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: SpotlightDomain.all)
        lastIndexedCount = 0
        lastIndexedAt = Date()
    }

    private func performReindex(
        favorites: [Track],
        localTracks: [Track],
        playlists: [SpotlightPlaylistSnapshot]
    ) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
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
            if !items.isEmpty {
                try await index.indexSearchableItems(items)
            }
            lastIndexedCount = items.count
            lastIndexedAt = Date()
        } catch {
            // CoreSpotlight failures are non-fatal; user can retry via "重建索引".
        }
    }
}
