import Foundation
import Observation
import SwiftData

@Observable
@MainActor
public final class LibraryStore {
    public private(set) var favorites: [Track] = []
    public private(set) var playlists: [UserPlaylistRecord] = []
    public private(set) var playHistory: [Track] = []

    private let modelContext: ModelContext
    private var favoriteKeys: Set<String> = []
    private let maxHistoryCount = 200

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
        reload()
    }

    private var hasPlayHistoryEntity: Bool {
        modelContext.container.schema.entities.contains { $0.name == "PlayHistoryRecord" }
    }

    public func reload() {
        let favDescriptor = FetchDescriptor<FavoriteTrackRecord>(
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        let favRecords = (try? modelContext.fetch(favDescriptor)) ?? []
        favorites = favRecords.compactMap { $0.decodedTrack() }
        favoriteKeys = Set(favRecords.map(\.trackKey))

        let playlistDescriptor = FetchDescriptor<UserPlaylistRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        playlists = (try? modelContext.fetch(playlistDescriptor)) ?? []

        if hasPlayHistoryEntity {
            let historyDescriptor = FetchDescriptor<PlayHistoryRecord>(
                sortBy: [SortDescriptor(\.playedAt, order: .reverse)]
            )
            let historyRecords = (try? modelContext.fetch(historyDescriptor)) ?? []
            playHistory = historyRecords.compactMap { $0.decodedTrack() }
        } else {
            playHistory = []
        }
    }

    public func isFavorite(_ track: Track) -> Bool {
        favoriteKeys.contains(Self.trackKey(track))
    }

    public func toggleFavorite(_ track: Track) {
        let key = Self.trackKey(track)
        let descriptor = FetchDescriptor<FavoriteTrackRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            modelContext.delete(existing)
        } else if let data = try? JSONEncoder().encode(track.sanitizedForPersistence()) {
            modelContext.insert(FavoriteTrackRecord(trackKey: key, trackJSON: data))
        }
        try? modelContext.save()
        reload()
    }

    @discardableResult
    public func createPlaylist(name: String) -> UserPlaylistRecord {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = UserPlaylistRecord(name: clean.isEmpty ? "新建歌单" : clean)
        modelContext.insert(record)
        try? modelContext.save()
        reload()
        return record
    }

    @discardableResult
    public func importPlaylist(name: String, tracks: [Track]) -> UserPlaylistRecord {
        var seen: Set<String> = []
        var unique: [Track] = []
        for track in tracks {
            let key = Self.trackKey(track)
            if seen.insert(key).inserted {
                unique.append(track.sanitizedForPersistence())
            }
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = (try? JSONEncoder().encode(unique)) ?? Data("[]".utf8)
        let record = UserPlaylistRecord(name: clean.isEmpty ? "导入歌单" : clean, tracksJSON: data)
        modelContext.insert(record)
        try? modelContext.save()
        reload()
        return record
    }

    public func renamePlaylist(id: String, to newName: String) {
        guard let record = findPlaylist(id: id) else { return }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        record.name = clean
        record.updatedAt = Date()
        try? modelContext.save()
        reload()
    }

    public func deletePlaylist(id: String) {
        guard let record = findPlaylist(id: id) else { return }
        modelContext.delete(record)
        try? modelContext.save()
        reload()
    }

    public func addTrack(_ track: Track, toPlaylist playlistId: String) {
        guard let record = findPlaylist(id: playlistId) else { return }
        var list = record.decodedTracks()
        if !list.contains(where: { Self.trackKey($0) == Self.trackKey(track) }) {
            list.append(track.sanitizedForPersistence())
            if let data = try? JSONEncoder().encode(list) {
                record.tracksJSON = data
                record.updatedAt = Date()
                try? modelContext.save()
                reload()
            }
        }
    }

    public func removeTrack(at index: Int, fromPlaylist playlistId: String) {
        guard let record = findPlaylist(id: playlistId) else { return }
        var list = record.decodedTracks()
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        if let data = try? JSONEncoder().encode(list) {
            record.tracksJSON = data
            record.updatedAt = Date()
            try? modelContext.save()
            reload()
        }
    }

    public func addTracks(_ tracks: [Track], toPlaylist playlistId: String) {
        guard !tracks.isEmpty, let record = findPlaylist(id: playlistId) else { return }
        var list = record.decodedTracks()
        var existing = Set(list.map(Self.trackKey))
        var mutated = false
        for track in tracks {
            let key = Self.trackKey(track)
            if existing.insert(key).inserted {
                list.append(track.sanitizedForPersistence())
                mutated = true
            }
        }
        if mutated, let data = try? JSONEncoder().encode(list) {
            record.tracksJSON = data
            record.updatedAt = Date()
            try? modelContext.save()
            reload()
        }
    }

    public func removeTracks(keys: Set<String>, fromPlaylist playlistId: String) {
        guard !keys.isEmpty, let record = findPlaylist(id: playlistId) else { return }
        var list = record.decodedTracks()
        let before = list.count
        list.removeAll { keys.contains(Self.trackKey($0)) }
        guard list.count != before, let data = try? JSONEncoder().encode(list) else { return }
        record.tracksJSON = data
        record.updatedAt = Date()
        try? modelContext.save()
        reload()
    }

    public func savePlaybackSnapshot(_ snapshot: PlaybackSnapshot) {
        let sanitizedSnapshot = PlaybackSnapshot(
            queue: snapshot.queue.map { $0.sanitizedForPersistence() },
            currentIndex: snapshot.currentIndex,
            playMode: snapshot.playMode,
            positionSeconds: snapshot.positionSeconds,
            preferredQuality: snapshot.preferredQuality
        )
        guard let data = try? JSONEncoder().encode(sanitizedSnapshot) else { return }
        let descriptor = FetchDescriptor<PlaybackStateRecord>(
            predicate: #Predicate { $0.key == "default" }
        )
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            existing.snapshotJSON = data
            existing.updatedAt = Date()
        } else {
            modelContext.insert(PlaybackStateRecord(key: "default", snapshotJSON: data))
        }
        try? modelContext.save()
    }

    public func loadPlaybackSnapshot() -> PlaybackSnapshot? {
        let descriptor = FetchDescriptor<PlaybackStateRecord>(
            predicate: #Predicate { $0.key == "default" }
        )
        guard let record = (try? modelContext.fetch(descriptor))?.first else { return nil }
        return try? JSONDecoder().decode(PlaybackSnapshot.self, from: record.snapshotJSON)
    }

    public func recordPlay(_ track: Track, at date: Date = Date()) {
        guard hasPlayHistoryEntity else { return }
        let key = Self.trackKey(track)
        let sanitized = track.sanitizedForPersistence()
        guard let data = try? JSONEncoder().encode(sanitized) else { return }

        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            existing.trackJSON = data
            existing.playedAt = date
            existing.playCount += 1
        } else {
            modelContext.insert(PlayHistoryRecord(trackKey: key, trackJSON: data, playedAt: date, playCount: 1))
        }

        let allDescriptor = FetchDescriptor<PlayHistoryRecord>(
            sortBy: [SortDescriptor(\.playedAt, order: .reverse)]
        )
        if let all = try? modelContext.fetch(allDescriptor), all.count > maxHistoryCount {
            for overflow in all.dropFirst(maxHistoryCount) {
                modelContext.delete(overflow)
            }
        }
        try? modelContext.save()
        reload()
    }

    public func removeFromPlayHistory(_ track: Track) {
        guard hasPlayHistoryEntity else { return }
        let key = Self.trackKey(track)
        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            modelContext.delete(existing)
            try? modelContext.save()
            reload()
        }
    }

    public func clearPlayHistory() {
        guard hasPlayHistoryEntity else { return }
        let descriptor = FetchDescriptor<PlayHistoryRecord>()
        if let all = try? modelContext.fetch(descriptor) {
            for item in all {
                modelContext.delete(item)
            }
            try? modelContext.save()
            reload()
        }
    }

    private func findPlaylist(id: String) -> UserPlaylistRecord? {
        let descriptor = FetchDescriptor<UserPlaylistRecord>(
            predicate: #Predicate { $0.playlistId == id }
        )
        return (try? modelContext.fetch(descriptor))?.first
    }

    private static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }
}
