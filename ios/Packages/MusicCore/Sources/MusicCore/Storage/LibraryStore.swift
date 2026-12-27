import Foundation
import Observation
import SwiftData

public struct TopTrackStat: Identifiable, Equatable, Sendable {
    public let id: String
    public let track: Track
    public let playCount: Int
    public let listenSeconds: TimeInterval

    public init(id: String, track: Track, playCount: Int, listenSeconds: TimeInterval) {
        self.id = id
        self.track = track
        self.playCount = playCount
        self.listenSeconds = listenSeconds
    }
}

public struct TopArtistStat: Identifiable, Equatable, Sendable {
    public let id: String
    public let artist: String
    public let playCount: Int
    public let listenSeconds: TimeInterval

    public init(artist: String, playCount: Int, listenSeconds: TimeInterval) {
        self.id = artist
        self.artist = artist
        self.playCount = playCount
        self.listenSeconds = listenSeconds
    }
}

public enum ListeningStatsPeriod: String, CaseIterable, Identifiable, Sendable {
    case last7Days
    case last30Days
    case allTime

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .allTime: return "全部"
        }
    }

    public func cutoffDate(from now: Date = Date()) -> Date? {
        switch self {
        case .last7Days: return now.addingTimeInterval(-7 * 24 * 3600)
        case .last30Days: return now.addingTimeInterval(-30 * 24 * 3600)
        case .allTime: return nil
        }
    }
}

public struct ListeningStats: Equatable, Sendable {
    public let totalPlays: Int
    public let uniqueTrackCount: Int
    public let totalListenSeconds: TimeInterval
    public let topTracks: [TopTrackStat]
    public let topArtists: [TopArtistStat]
    public let sourceCounts: [SourceKind: Int]

    public init(
        totalPlays: Int,
        uniqueTrackCount: Int,
        totalListenSeconds: TimeInterval,
        topTracks: [TopTrackStat],
        topArtists: [TopArtistStat],
        sourceCounts: [SourceKind: Int]
    ) {
        self.totalPlays = totalPlays
        self.uniqueTrackCount = uniqueTrackCount
        self.totalListenSeconds = totalListenSeconds
        self.topTracks = topTracks
        self.topArtists = topArtists
        self.sourceCounts = sourceCounts
    }

    public var recapPersonaTag: String {
        guard totalPlays > 0 else { return "音乐旅人" }
        if let first = topTracks.first,
           totalPlays >= 5,
           Double(first.playCount) / Double(totalPlays) >= 0.35 {
            return "单曲循环派"
        }
        let activeSources = sourceCounts.values.filter { $0 > 0 }.count
        let localPlays = sourceCounts[.local] ?? 0
        let remotePlays = (sourceCounts[.webdav] ?? 0) + (sourceCounts[.opensubsonic] ?? 0)
        if Double(localPlays) / Double(totalPlays) >= 0.6 {
            return "无损本地收藏家"
        }
        if Double(remotePlays) / Double(totalPlays) >= 0.5 {
            return "私有云曲库玩家"
        }
        if activeSources >= 2 {
            return "跨源探索者"
        }
        return "专注聆听者"
    }
}

public enum SmartPlaylistKind: String, CaseIterable, Identifiable, Sendable {
    case frequentNotFavorited
    case recentSevenDays
    case recentThirtyDays
    case favoritedNeverPlayed
    case localLossless
    case longAudio
    case topPlayed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .frequentNotFavorited: return "常听未收藏"
        case .recentSevenDays: return "近 7 天新听"
        case .recentThirtyDays: return "近 30 天常听"
        case .favoritedNeverPlayed: return "收藏未听过"
        case .localLossless: return "本地无损"
        case .longAudio: return "长音频精选"
        case .topPlayed: return "最常循环"
        }
    }

    public var subtitle: String {
        switch self {
        case .frequentNotFavorited: return "播放 2 次以上但尚未红心"
        case .recentSevenDays: return "过去一周播放过的曲目"
        case .recentThirtyDays: return "近一月高频循环的歌曲"
        case .favoritedNeverPlayed: return "红心收藏但尚未播放的宝藏"
        case .localLossless: return "FLAC / ALAC / WAV / Hi-Res"
        case .longAudio: return "时长超过 10 分钟的组曲与播客"
        case .topPlayed: return "按历史播放次数排行"
        }
    }

    public var systemImage: String {
        switch self {
        case .frequentNotFavorited: return "sparkles"
        case .recentSevenDays: return "clock.badge.checkmark"
        case .recentThirtyDays: return "calendar.badge.clock"
        case .favoritedNeverPlayed: return "heart.text.square.fill"
        case .localLossless: return "hifispeaker.fill"
        case .longAudio: return "waveform.badge.magnifyingglass"
        case .topPlayed: return "flame.fill"
        }
    }
}

public struct SmartPlaylist: Identifiable, Equatable, Sendable {
    public let kind: SmartPlaylistKind
    public let tracks: [Track]

    public var id: SmartPlaylistKind { kind }

    public init(kind: SmartPlaylistKind, tracks: [Track]) {
        self.kind = kind
        self.tracks = tracks
    }
}

@Observable
@MainActor
public final class LibraryStore {
    public private(set) var favorites: [Track] = []
    public private(set) var playlists: [UserPlaylistRecord] = []
    public private(set) var playHistory: [Track] = []
    public private(set) var historyRevision: UInt64 = 0
    public var onFavoritesChanged: (@MainActor () -> Void)?
    public var onLibraryChanged: (@MainActor () -> Void)?

    private let modelContext: ModelContext
    private var favoriteKeys: Set<String> = []
    private var lastIndexedContentSignature: String?
    @ObservationIgnored private var lastCheckpoint: (snapshot: PlaybackSnapshot, safeQueue: [Track], data: Data)?
    private let maxHistoryCount = 200

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
        reload()
    }

    private var hasPlayHistoryEntity: Bool {
        modelContext.container.schema.entities.contains { $0.name == "PlayHistoryRecord" }
    }

    private var hasDailyListenEntity: Bool {
        modelContext.container.schema.entities.contains { $0.name == "DailyListenRecord" }
    }

    public func reload() {
        let favDescriptor = FetchDescriptor<FavoriteTrackRecord>(
            sortBy: [SortDescriptor(\.addedAt, order: .reverse)]
        )
        let favRecords = (try? modelContext.fetch(favDescriptor)) ?? []
        favorites = favRecords.compactMap { $0.decodedTrack() }
        favoriteKeys = Set(favRecords.map(\.trackKey))
        onFavoritesChanged?()

        let playlistDescriptor = FetchDescriptor<UserPlaylistRecord>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        playlists = (try? modelContext.fetch(playlistDescriptor)) ?? []

        reloadPlayHistory()

        let contentSignature = favRecords.map(\.trackKey).joined(separator: "|")
            + "##"
            + playlists.map { "\($0.playlistId):\($0.name):\($0.updatedAt.timeIntervalSinceReferenceDate):\($0.tracksJSON.count)" }.joined(separator: "|")
        if contentSignature != lastIndexedContentSignature {
            lastIndexedContentSignature = contentSignature
            onLibraryChanged?()
        }
    }

    public func isFavorite(_ track: Track) -> Bool {
        favoriteKeys.contains(Self.trackKey(track))
    }

    /// Updates persisted favorites, playlists, and play history entries matching `(sourceId, id)` with fresh metadata.
    public func updateTrackMetadata(_ updated: Track) {
        let key = Self.trackKey(updated)
        let sanitized = updated.sanitizedForPersistence()
        guard let encodedSingle = try? JSONEncoder().encode(sanitized) else { return }
        var changed = false

        let favDesc = FetchDescriptor<FavoriteTrackRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        if let favRecords = try? modelContext.fetch(favDesc), !favRecords.isEmpty {
            for rec in favRecords {
                rec.trackJSON = encodedSingle
            }
            changed = true
        }

        var historyUpdated = false
        if hasPlayHistoryEntity {
            let histDesc = FetchDescriptor<PlayHistoryRecord>(
                predicate: #Predicate { $0.trackKey == key }
            )
            if let histRecords = try? modelContext.fetch(histDesc), !histRecords.isEmpty {
                for rec in histRecords {
                    rec.trackJSON = encodedSingle
                }
                changed = true
                historyUpdated = true
            }
        }

        if hasDailyListenEntity {
            let dailyDesc = FetchDescriptor<DailyListenRecord>(
                predicate: #Predicate { $0.trackKey == key }
            )
            if let dailyRecords = try? modelContext.fetch(dailyDesc), !dailyRecords.isEmpty {
                for rec in dailyRecords {
                    rec.trackJSON = encodedSingle
                }
                changed = true
                historyUpdated = true
            }
        }

        let plDesc = FetchDescriptor<UserPlaylistRecord>()
        if let plRecords = try? modelContext.fetch(plDesc) {
            for pl in plRecords {
                var tracks = pl.decodedTracks()
                var plChanged = false
                for idx in tracks.indices where Self.trackKey(tracks[idx]) == key {
                    tracks[idx] = sanitized
                    plChanged = true
                }
                if plChanged, let encodedList = try? JSONEncoder().encode(tracks) {
                    pl.tracksJSON = encodedList
                    pl.updatedAt = Date()
                    changed = true
                }
            }
        }

        if changed {
            try? modelContext.save()
            if historyUpdated {
                historyRevision &+= 1
            }
            reload()
        }
    }

    /// Replaces `oldTrack` with `newTrack` across favorites and all playlists, preserving order and preventing duplicates.
    /// Returns the number of changed favorites, playlists and play history collections.
    @discardableResult
    public func replaceTrack(_ oldTrack: Track, with newTrack: Track) -> Int {
        let oldKey = Self.trackKey(oldTrack)
        let newKey = Self.trackKey(newTrack)
        if oldKey == newKey {
            updateTrackMetadata(newTrack)
            return 1
        }
        let sanitizedNew = newTrack.sanitizedForPersistence()
        guard let encodedNew = try? JSONEncoder().encode(sanitizedNew) else { return 0 }

        var collectionsUpdated = 0

        let oldFavDesc = FetchDescriptor<FavoriteTrackRecord>(
            predicate: #Predicate { $0.trackKey == oldKey }
        )
        let newFavDesc = FetchDescriptor<FavoriteTrackRecord>(
            predicate: #Predicate { $0.trackKey == newKey }
        )
        if let oldFavs = try? modelContext.fetch(oldFavDesc), !oldFavs.isEmpty {
            let earliestAddedAt = oldFavs.map(\.addedAt).min() ?? Date()
            for rec in oldFavs {
                modelContext.delete(rec)
            }
            let existingNewFav = (try? modelContext.fetch(newFavDesc)) ?? []
            if existingNewFav.isEmpty {
                modelContext.insert(
                    FavoriteTrackRecord(trackKey: newKey, trackJSON: encodedNew, addedAt: earliestAddedAt)
                )
            }
            collectionsUpdated += 1
        }

        let plDesc = FetchDescriptor<UserPlaylistRecord>()
        if let plRecords = try? modelContext.fetch(plDesc) {
            for pl in plRecords {
                let original = pl.decodedTracks()
                guard original.contains(where: { Self.trackKey($0) == oldKey }) else { continue }
                var seen = Set<String>()
                var rebuilt: [Track] = []
                for item in original {
                    let candidate = Self.trackKey(item) == oldKey ? sanitizedNew : item
                    let k = Self.trackKey(candidate)
                    if seen.insert(k).inserted {
                        rebuilt.append(candidate)
                    }
                }
                if let encodedList = try? JSONEncoder().encode(rebuilt) {
                    pl.tracksJSON = encodedList
                    pl.updatedAt = Date()
                    collectionsUpdated += 1
                }
            }
        }

        var historyUpdated = false
        if hasPlayHistoryEntity {
            let oldHistDesc = FetchDescriptor<PlayHistoryRecord>(
                predicate: #Predicate { $0.trackKey == oldKey }
            )
            let newHistDesc = FetchDescriptor<PlayHistoryRecord>(
                predicate: #Predicate { $0.trackKey == newKey }
            )
            if let oldHists = try? modelContext.fetch(oldHistDesc), !oldHists.isEmpty {
                let mergedPlays = oldHists.reduce(0) { $0 + $1.playCount }
                let mergedSeconds = oldHists.reduce(0.0) { $0 + $1.totalListenSeconds }
                let latestPlayedAt = oldHists.map(\.playedAt).max() ?? Date()
                for rec in oldHists {
                    modelContext.delete(rec)
                }
                if let existingNew = (try? modelContext.fetch(newHistDesc))?.first {
                    existingNew.playCount += mergedPlays
                    existingNew.totalListenSeconds += mergedSeconds
                    existingNew.playedAt = max(existingNew.playedAt, latestPlayedAt)
                    existingNew.trackJSON = encodedNew
                } else {
                    modelContext.insert(
                        PlayHistoryRecord(
                            trackKey: newKey,
                            trackJSON: encodedNew,
                            playedAt: latestPlayedAt,
                            playCount: max(1, mergedPlays),
                            totalListenSeconds: mergedSeconds
                        )
                    )
                }
                historyUpdated = true
                collectionsUpdated += 1
            }
        }

        if hasDailyListenEntity {
            let oldDailyDesc = FetchDescriptor<DailyListenRecord>(
                predicate: #Predicate { $0.trackKey == oldKey }
            )
            if let oldDaily = try? modelContext.fetch(oldDailyDesc), !oldDaily.isEmpty {
                for row in oldDaily {
                    let dayInfo = Self.utcDayBucket(for: row.dayStart)
                    let targetBucketKey = "\(dayInfo.dayKey)|\(newKey)"
                    let existingDesc = FetchDescriptor<DailyListenRecord>(
                        predicate: #Predicate { $0.bucketKey == targetBucketKey }
                    )
                    if let target = (try? modelContext.fetch(existingDesc))?.first {
                        target.playCount += row.playCount
                        target.listenSeconds += row.listenSeconds
                        target.trackJSON = encodedNew
                    } else {
                        modelContext.insert(
                            DailyListenRecord(
                                bucketKey: targetBucketKey,
                                dayStart: dayInfo.dayStart,
                                trackKey: newKey,
                                trackJSON: encodedNew,
                                playCount: row.playCount,
                                listenSeconds: row.listenSeconds
                            )
                        )
                    }
                    modelContext.delete(row)
                }
                historyUpdated = true
            }
        }

        if collectionsUpdated > 0 || historyUpdated {
            do {
                try modelContext.save()
            } catch {
                modelContext.rollbackTrackChanges()
                reload()
                return 0
            }
            if historyUpdated {
                historyRevision &+= 1
            }
            reload()
        }
        return collectionsUpdated
    }

    /// A failed read must never turn an entire collection into deletion markers.
    func validateSyncSnapshot() throws {
        let savedFavorites = try modelContext.fetch(FetchDescriptor<FavoriteTrackRecord>())
        let savedPlaylists = try modelContext.fetch(FetchDescriptor<UserPlaylistRecord>())
        guard Set(savedFavorites.map(\.trackKey)) == Set(favorites.map(Self.trackKey)),
              Set(savedPlaylists.map(\.playlistId)) == Set(playlists.map(\.playlistId)) else {
            throw IncrementalSyncError.invalidLocalState
        }
        for playlist in savedPlaylists { _ = try playlist.checkedTracks() }
    }

    /// Apply complete LWW records in one save, including order and metadata.
    func applySyncedCollections(_ state: IncrementalSyncState, playlistIDs: [String: String]) throws {
        let encoder = JSONEncoder()
        let existing = try modelContext.fetch(FetchDescriptor<FavoriteTrackRecord>())
        let favoritesByKey = Dictionary(existing.map { ($0.trackKey, $0) }, uniquingKeysWith: { a, _ in a })
        let playlistsByID = Dictionary(playlists.map { ($0.playlistId, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        do {
            for (key, entry) in state.favorites {
                guard entry.trackKey == key else { throw IncrementalSyncError.invalidPayload }
                if entry.isDeleted {
                    guard let record = favoritesByKey[key] else { continue }
                    modelContext.delete(record)
                } else {
                    guard let track = entry.track?.sanitizedForPersistence(), Self.trackKey(track) == key else {
                        throw IncrementalSyncError.invalidPayload
                    }
                    if let record = favoritesByKey[key] {
                        guard record.decodedTrack() != track else { continue }
                        record.trackJSON = try encoder.encode(track)
                    } else {
                        modelContext.insert(FavoriteTrackRecord(trackKey: key, trackJSON: try encoder.encode(track)))
                    }
                }
                changed = true
            }
            for (key, entry) in state.playlists {
                guard !key.isEmpty, entry.playlistId == key else { throw IncrementalSyncError.invalidPayload }
                let id = playlistIDs[key] ?? key
                let existing = playlistsByID[id]
                if entry.isDeleted {
                    guard let existing else { continue }
                    modelContext.delete(existing)
                } else {
                    let tracks = entry.tracks.map { $0.sanitizedForPersistence() }
                    if let existing, existing.name == entry.name, try existing.checkedTracks() == tracks { continue }
                    let data = try encoder.encode(tracks)
                    let record = existing ?? UserPlaylistRecord(playlistId: id, name: entry.name)
                    record.name = entry.name
                    record.tracksJSON = data
                    record.updatedAt = entry.updatedAt
                    if existing == nil { modelContext.insert(record) }
                }
                changed = true
            }
            if changed { try modelContext.save() }
        } catch {
            if changed {
                modelContext.rollbackTrackChanges()
                reload()
            }
            throw error
        }
        if changed { reload() }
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

    /// Inserts multiple missing favorites in a single SwiftData transaction (avoids N saves/reloads during sync).
    @discardableResult
    public func addFavoritesBatch(_ tracks: [Track]) -> Int {
        guard !tracks.isEmpty else { return 0 }
        let existingKeys = Set(favorites.map(Self.trackKey))
        var insertedKeys = existingKeys
        var added = 0
        for track in tracks {
            let key = Self.trackKey(track)
            guard insertedKeys.insert(key).inserted,
                  let data = try? JSONEncoder().encode(track.sanitizedForPersistence()) else {
                continue
            }
            modelContext.insert(FavoriteTrackRecord(trackKey: key, trackJSON: data))
            added += 1
        }
        if added > 0 {
            try? modelContext.save()
            reload()
        }
        return added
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

    private struct TrackTitleArtistKey: Hashable {
        let title: String
        let artist: String
    }

    public func moveTracks(fromOffsets source: IndexSet, toOffset destination: Int, inPlaylist playlistId: String) {
        guard !source.isEmpty, let record = findPlaylist(id: playlistId) else { return }
        var list = record.decodedTracks()
        guard list.count > 1 else { return }

        let moving = source.sorted().compactMap { list.indices.contains($0) ? list[$0] : nil }
        guard !moving.isEmpty else { return }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        for idx in source.sorted(by: >) where list.indices.contains(idx) {
            list.remove(at: idx)
        }
        let target = max(0, min(adjustedDest, list.count))
        list.insert(contentsOf: moving, at: target)

        guard let data = try? JSONEncoder().encode(list) else { return }
        let prevData = record.tracksJSON
        let prevUpdated = record.updatedAt
        record.tracksJSON = data
        record.updatedAt = Date()
        do {
            try modelContext.save()
        } catch {
            record.tracksJSON = prevData
            record.updatedAt = prevUpdated
            return
        }
        reload()
    }

    @discardableResult
    public func deduplicatePlaylist(id playlistId: String) -> Int {
        guard let record = findPlaylist(id: playlistId) else { return 0 }
        let list = record.decodedTracks()
        guard list.count > 1 else { return 0 }
        var seenKeys: Set<String> = []
        var seenSignatures: Set<TrackTitleArtistKey> = []
        var unique: [Track] = []
        unique.reserveCapacity(list.count)

        for track in list {
            let key = Self.trackKey(track)
            let normTitle = track.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let sig = normTitle.isEmpty ? nil : TrackTitleArtistKey(title: normTitle, artist: normArtist)

            if !seenKeys.insert(key).inserted {
                continue
            }
            if let sig, !seenSignatures.insert(sig).inserted {
                continue
            }
            unique.append(track)
        }

        let removed = list.count - unique.count
        guard removed > 0, let data = try? JSONEncoder().encode(unique) else { return 0 }
        let prevData = record.tracksJSON
        let prevUpdated = record.updatedAt
        record.tracksJSON = data
        record.updatedAt = Date()
        do {
            try modelContext.save()
        } catch {
            record.tracksJSON = prevData
            record.updatedAt = prevUpdated
            return 0
        }
        reload()
        return removed
    }

    public func savePlaybackSnapshot(_ snapshot: PlaybackSnapshot) {
        let descriptor = FetchDescriptor<PlaybackStateRecord>(
            predicate: #Predicate { $0.key == "default" }
        )
        let existing = (try? modelContext.fetch(descriptor))?.first
        if let lastCheckpoint, lastCheckpoint.snapshot == snapshot, existing?.snapshotJSON == lastCheckpoint.data {
            return
        }

        // Progress ticks share the queue's array storage. Compare full values so edits with the same IDs still invalidate it.
        let safeQueue: [Track]
        if let lastCheckpoint, lastCheckpoint.snapshot.queue == snapshot.queue {
            safeQueue = lastCheckpoint.safeQueue
        } else {
            safeQueue = snapshot.queue.map { $0.sanitizedForPersistence() }
        }
        let sanitizedSnapshot = PlaybackSnapshot(
            queue: safeQueue,
            currentIndex: snapshot.currentIndex,
            playMode: snapshot.playMode,
            positionSeconds: snapshot.positionSeconds,
            preferredQuality: snapshot.preferredQuality
        )
        guard let data = try? JSONEncoder().encode(sanitizedSnapshot) else { return }
        if let existing {
            existing.snapshotJSON = data
            existing.updatedAt = Date()
        } else {
            modelContext.insert(PlaybackStateRecord(key: "default", snapshotJSON: data))
        }
        do {
            try modelContext.save()
            lastCheckpoint = (snapshot, safeQueue, data)
        } catch {
            lastCheckpoint = nil
        }
    }

    public func loadPlaybackSnapshot() -> PlaybackSnapshot? {
        let descriptor = FetchDescriptor<PlaybackStateRecord>(
            predicate: #Predicate { $0.key == "default" }
        )
        guard let record = (try? modelContext.fetch(descriptor))?.first else { return nil }
        return try? JSONDecoder().decode(PlaybackSnapshot.self, from: record.snapshotJSON)
    }

    private func reloadPlayHistory() {
        guard hasPlayHistoryEntity else { return }
        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            sortBy: [SortDescriptor(\.playedAt, order: .reverse)]
        )
        let records = (try? modelContext.fetch(descriptor)) ?? []
        playHistory = records.compactMap { $0.decodedTrack() }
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
        let all = try? modelContext.fetch(allDescriptor)
        if let all, all.count > maxHistoryCount {
            for overflow in all.dropFirst(maxHistoryCount) {
                modelContext.delete(overflow)
            }
        }

        if hasDailyListenEntity {
            let (dayStart, dayKey) = Self.utcDayBucket(for: date)
            let bKey = "\(dayKey)|\(key)"
            let dailyDesc = FetchDescriptor<DailyListenRecord>(
                predicate: #Predicate { $0.bucketKey == bKey }
            )
            if let existing = (try? modelContext.fetch(dailyDesc))?.first {
                existing.trackJSON = data
                existing.playCount += 1
            } else {
                modelContext.insert(
                    DailyListenRecord(
                        bucketKey: bKey,
                        dayStart: dayStart,
                        trackKey: key,
                        trackJSON: data,
                        playCount: 1,
                        listenSeconds: 0
                    )
                )
            }
            pruneOldDailyListenRecords(relativeTo: date)
        }

        try? modelContext.save()
        historyRevision &+= 1
        if let all {
            playHistory = all.prefix(maxHistoryCount).compactMap { $0.decodedTrack() }
        } else {
            reloadPlayHistory()
        }
    }

    public func removeFromPlayHistory(_ track: Track) {
        guard hasPlayHistoryEntity else { return }
        let key = Self.trackKey(track)
        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        var didDelete = false
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            modelContext.delete(existing)
            didDelete = true
        }
        if hasDailyListenEntity {
            let dailyDesc = FetchDescriptor<DailyListenRecord>(
                predicate: #Predicate { $0.trackKey == key }
            )
            if let dailyRows = try? modelContext.fetch(dailyDesc), !dailyRows.isEmpty {
                for row in dailyRows {
                    modelContext.delete(row)
                }
                didDelete = true
            }
        }
        if didDelete {
            try? modelContext.save()
            historyRevision &+= 1
            reloadPlayHistory()
        }
    }

    public func clearPlayHistory() {
        guard hasPlayHistoryEntity else { return }
        let descriptor = FetchDescriptor<PlayHistoryRecord>()
        if let all = try? modelContext.fetch(descriptor) {
            for item in all {
                modelContext.delete(item)
            }
        }
        if hasDailyListenEntity {
            let dailyDesc = FetchDescriptor<DailyListenRecord>()
            if let dailyAll = try? modelContext.fetch(dailyDesc) {
                for row in dailyAll {
                    modelContext.delete(row)
                }
            }
        }
        try? modelContext.save()
        historyRevision &+= 1
        reloadPlayHistory()
    }

    public func recordListenDuration(_ seconds: TimeInterval, for track: Track, at date: Date = Date()) {
        guard hasPlayHistoryEntity, seconds.isFinite, seconds > 0 else { return }
        let key = Self.trackKey(track)
        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            predicate: #Predicate { $0.trackKey == key }
        )
        var didSave = false
        if let existing = (try? modelContext.fetch(descriptor))?.first {
            existing.totalListenSeconds += seconds
            didSave = true
        }
        if hasDailyListenEntity {
            let (dayStart, dayKey) = Self.utcDayBucket(for: date)
            let bKey = "\(dayKey)|\(key)"
            let dailyDesc = FetchDescriptor<DailyListenRecord>(
                predicate: #Predicate { $0.bucketKey == bKey }
            )
            if let existing = (try? modelContext.fetch(dailyDesc))?.first {
                existing.listenSeconds += seconds
                didSave = true
            } else if let data = try? JSONEncoder().encode(track.sanitizedForPersistence()) {
                modelContext.insert(
                    DailyListenRecord(
                        bucketKey: bKey,
                        dayStart: dayStart,
                        trackKey: key,
                        trackJSON: data,
                        playCount: 0,
                        listenSeconds: seconds
                    )
                )
                didSave = true
            }
        }
        if didSave {
            try? modelContext.save()
            historyRevision &+= 1
        }
    }

    public func computeListeningStats(
        period: ListeningStatsPeriod = .allTime,
        now: Date = Date()
    ) -> ListeningStats {
        guard hasPlayHistoryEntity else {
            return ListeningStats(
                totalPlays: 0,
                uniqueTrackCount: 0,
                totalListenSeconds: 0,
                topTracks: [],
                topArtists: [],
                sourceCounts: [:]
            )
        }

        // For rolling 7d / 30d windows, aggregate strictly from dated DailyListenRecord buckets
        // so historical plays prior to the window never inflate period totals or rankings.
        if period != .allTime, hasDailyListenEntity, let cutoff = period.cutoffDate(from: now) {
            let cutoffDayStart = Self.utcDayBucket(for: cutoff).dayStart
            let endDayStart = Self.utcDayBucket(for: now).dayStart
            let dailyDesc = FetchDescriptor<DailyListenRecord>()
            let dailyRows = ((try? modelContext.fetch(dailyDesc)) ?? []).filter {
                $0.dayStart >= cutoffDayStart && $0.dayStart <= endDayStart
            }
            return Self.aggregateDailyListenRecords(dailyRows)
        }

        let descriptor = FetchDescriptor<PlayHistoryRecord>(
            sortBy: [SortDescriptor(\.playCount, order: .reverse), SortDescriptor(\.playedAt, order: .reverse)]
        )
        let allRecords = (try? modelContext.fetch(descriptor)) ?? []
        let cutoff = period.cutoffDate(from: now)
        let records = cutoff.map { date in allRecords.filter { $0.playedAt >= date } } ?? allRecords

        var totalPlays = 0
        var totalSeconds: TimeInterval = 0
        var topTracks: [TopTrackStat] = []
        var artistBuckets: [String: (plays: Int, seconds: TimeInterval)] = [:]
        var sourceCounts: [SourceKind: Int] = [:]

        for rec in records {
            guard let track = rec.decodedTrack() else { continue }
            totalPlays += rec.playCount
            let estSeconds = rec.totalListenSeconds > 0
                ? rec.totalListenSeconds
                : TimeInterval(rec.playCount) * (track.duration ?? 0)
            totalSeconds += estSeconds
            sourceCounts[track.sourceKind, default: 0] += rec.playCount

            let artistName = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let artistKey = artistName.isEmpty ? "未知歌手" : artistName
            let prev = artistBuckets[artistKey] ?? (0, 0)
            artistBuckets[artistKey] = (prev.plays + rec.playCount, prev.seconds + estSeconds)

            if topTracks.count < 10 {
                topTracks.append(
                    TopTrackStat(
                        id: rec.trackKey,
                        track: track,
                        playCount: rec.playCount,
                        listenSeconds: estSeconds
                    )
                )
            }
        }

        let topArtists = artistBuckets
            .map { TopArtistStat(artist: $0.key, playCount: $0.value.plays, listenSeconds: $0.value.seconds) }
            .sorted { lhs, rhs in
                if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                return lhs.listenSeconds > rhs.listenSeconds
            }
            .prefix(6)

        return ListeningStats(
            totalPlays: totalPlays,
            uniqueTrackCount: records.count,
            totalListenSeconds: totalSeconds,
            topTracks: topTracks,
            topArtists: Array(topArtists),
            sourceCounts: sourceCounts
        )
    }

    public func compute365DayHeatmap(relativeTo now: Date = Date()) -> ListeningHeatmapSummary {
        if hasDailyListenEntity {
            let desc = FetchDescriptor<DailyListenRecord>()
            let rows = (try? modelContext.fetch(desc)) ?? []
            let entries = rows.map { ($0.dayStart, $0.playCount, $0.listenSeconds) }
            return ListeningHeatmapBuilder.build365DayHeatmap(dailyEntries: entries, relativeTo: now)
        }
        return ListeningHeatmapBuilder.build365DayHeatmap(dailyEntries: [], relativeTo: now)
    }

    public func fetchPlayHistoryMetadata() -> (lastPlayedByKey: [String: Date], playCountByKey: [String: Int]) {
        guard hasPlayHistoryEntity else { return ([:], [:]) }
        let desc = FetchDescriptor<PlayHistoryRecord>()
        let records = (try? modelContext.fetch(desc)) ?? []
        var lastPlayed: [String: Date] = [:]
        var counts: [String: Int] = [:]
        for rec in records {
            lastPlayed[rec.trackKey] = rec.playedAt
            counts[rec.trackKey] = rec.playCount
        }
        return (lastPlayed, counts)
    }

    private func pruneOldDailyListenRecords(relativeTo now: Date) {
        let retentionCutoff = Self.utcDayBucket(for: now.addingTimeInterval(-365 * 24 * 3600)).dayStart
        let desc = FetchDescriptor<DailyListenRecord>()
        guard let all = try? modelContext.fetch(desc) else { return }
        for row in all where row.dayStart < retentionCutoff {
            modelContext.delete(row)
        }
    }

    private static func utcDayBucket(for date: Date) -> (dayStart: Date, dayKey: String) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let start = cal.date(from: comps) ?? date
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return (start, String(format: "%04d-%02d-%02d", y, m, d))
    }

    private static func aggregateDailyListenRecords(_ rows: [DailyListenRecord]) -> ListeningStats {
        struct TrackAgg {
            var track: Track
            var plays: Int
            var seconds: TimeInterval
            var latestDay: Date
        }
        var byTrack: [String: TrackAgg] = [:]
        for row in rows {
            guard let track = row.decodedTrack() else { continue }
            let rowSeconds = row.listenSeconds > 0
                ? row.listenSeconds
                : TimeInterval(row.playCount) * (track.duration ?? 0)
            if var existing = byTrack[row.trackKey] {
                if row.dayStart >= existing.latestDay {
                    existing.track = track
                    existing.latestDay = row.dayStart
                }
                existing.plays += row.playCount
                existing.seconds += rowSeconds
                byTrack[row.trackKey] = existing
            } else {
                byTrack[row.trackKey] = TrackAgg(
                    track: track,
                    plays: row.playCount,
                    seconds: rowSeconds,
                    latestDay: row.dayStart
                )
            }
        }

        let sortedTracks = byTrack
            .filter { $0.value.plays > 0 || $0.value.seconds > 0 }
            .sorted { lhs, rhs in
                if lhs.value.plays != rhs.value.plays { return lhs.value.plays > rhs.value.plays }
                if lhs.value.seconds != rhs.value.seconds { return lhs.value.seconds > rhs.value.seconds }
                return lhs.value.latestDay > rhs.value.latestDay
            }

        var totalPlays = 0
        var totalSeconds: TimeInterval = 0
        var artistBuckets: [String: (plays: Int, seconds: TimeInterval)] = [:]
        var sourceCounts: [SourceKind: Int] = [:]
        var topTracks: [TopTrackStat] = []

        for (key, agg) in sortedTracks {
            totalPlays += agg.plays
            totalSeconds += agg.seconds
            sourceCounts[agg.track.sourceKind, default: 0] += agg.plays

            let artistName = agg.track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let artistKey = artistName.isEmpty ? "未知歌手" : artistName
            let prev = artistBuckets[artistKey] ?? (0, 0)
            artistBuckets[artistKey] = (prev.plays + agg.plays, prev.seconds + agg.seconds)

            if topTracks.count < 10 {
                topTracks.append(
                    TopTrackStat(
                        id: key,
                        track: agg.track,
                        playCount: agg.plays,
                        listenSeconds: agg.seconds
                    )
                )
            }
        }

        let topArtists = artistBuckets
            .map { TopArtistStat(artist: $0.key, playCount: $0.value.plays, listenSeconds: $0.value.seconds) }
            .sorted { lhs, rhs in
                if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                return lhs.listenSeconds > rhs.listenSeconds
            }
            .prefix(6)

        return ListeningStats(
            totalPlays: totalPlays,
            uniqueTrackCount: sortedTracks.count,
            totalListenSeconds: totalSeconds,
            topTracks: topTracks,
            topArtists: Array(topArtists),
            sourceCounts: sourceCounts
        )
    }

    public func computeSmartPlaylists(
        localTracks: [Track],
        downloadedRecords: [DownloadedTrackRecord],
        now: Date = Date()
    ) -> [SmartPlaylist] {
        let historyRecords: [PlayHistoryRecord] = {
            guard hasPlayHistoryEntity else { return [] }
            let descriptor = FetchDescriptor<PlayHistoryRecord>(
                sortBy: [SortDescriptor(\.playCount, order: .reverse), SortDescriptor(\.playedAt, order: .reverse)]
            )
            return (try? modelContext.fetch(descriptor)) ?? []
        }()

        let frequentNotFav: [Track] = historyRecords
            .filter { $0.playCount >= 2 && !favoriteKeys.contains($0.trackKey) }
            .prefix(30)
            .compactMap { $0.decodedTrack() }

        let sevenDaysAgo = now.addingTimeInterval(-7 * 86_400)
        let recentSevenDays: [Track] = historyRecords
            .filter { $0.playedAt >= sevenDaysAgo }
            .sorted { $0.playedAt > $1.playedAt }
            .prefix(50)
            .compactMap { $0.decodedTrack() }

        let thirtyDaysAgo = now.addingTimeInterval(-30 * 86_400)
        let recentThirtyDays: [Track] = historyRecords
            .filter { $0.playedAt >= thirtyDaysAgo }
            .sorted { lhs, rhs in
                if lhs.playCount != rhs.playCount { return lhs.playCount > rhs.playCount }
                return lhs.playedAt > rhs.playedAt
            }
            .prefix(40)
            .compactMap { $0.decodedTrack() }

        let playedKeys = Set(historyRecords.map(\.trackKey))
        let favoritedNeverPlayed: [Track] = favorites
            .filter { !playedKeys.contains(Self.trackKey($0)) }
            .prefix(50)
            .map { $0 }

        let topPlayed: [Track] = historyRecords
            .prefix(30)
            .compactMap { $0.decodedTrack() }

        let losslessExts: Set<String> = ["flac", "alac", "wav", "aiff", "aif", "ape", "dsf", "dff"]
        var seenLossless: Set<String> = []
        var losslessTracks: [Track] = []
        for rec in downloadedRecords where rec.quality >= .flac {
            if let track = rec.decodedTrack(), seenLossless.insert(Self.trackKey(track)).inserted {
                losslessTracks.append(track)
            }
        }
        for track in localTracks {
            let ext: String
            if let rawExt = track.rawPayload?["fileExtension"]?.stringValue, !rawExt.isEmpty {
                ext = rawExt.lowercased()
            } else {
                let pathCandidate = track.rawPayload?["relativePath"]?.stringValue
                    ?? track.rawPayload?["fileName"]?.stringValue
                    ?? track.title
                ext = URL(fileURLWithPath: pathCandidate).pathExtension.lowercased()
            }
            let isLosslessFile = losslessExts.contains(ext)
            if isLosslessFile && seenLossless.insert(Self.trackKey(track)).inserted {
                losslessTracks.append(track)
            }
        }

        var seenLongAudio: Set<String> = []
        var longAudioTracks: [Track] = []
        let longAudioPool = localTracks + favorites + downloadedRecords.compactMap { $0.decodedTrack() } + playHistory
        for track in longAudioPool {
            guard let dur = track.duration, dur >= 600 else { continue }
            if seenLongAudio.insert(Self.trackKey(track)).inserted {
                longAudioTracks.append(track)
            }
        }
        longAudioTracks.sort { ($0.duration ?? 0) > ($1.duration ?? 0) }

        return [
            SmartPlaylist(kind: .frequentNotFavorited, tracks: frequentNotFav),
            SmartPlaylist(kind: .recentSevenDays, tracks: recentSevenDays),
            SmartPlaylist(kind: .recentThirtyDays, tracks: recentThirtyDays),
            SmartPlaylist(kind: .favoritedNeverPlayed, tracks: favoritedNeverPlayed),
            SmartPlaylist(kind: .localLossless, tracks: losslessTracks),
            SmartPlaylist(kind: .longAudio, tracks: Array(longAudioTracks.prefix(50))),
            SmartPlaylist(kind: .topPlayed, tracks: topPlayed)
        ]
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
