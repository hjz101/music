import Foundation
import Observation

public struct PlaylistFolder: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var icon: String
    public var accentHex: String
    public var playlistIds: [String]
    public let createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        icon: String = "folder.fill",
        accentHex: String = "#737AF5",
        playlistIds: [String] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.accentHex = accentHex
        self.playlistIds = playlistIds
        self.createdAt = createdAt
    }
}

@Observable
@MainActor
public final class PlaylistFolderStore {
    public static let shared = PlaylistFolderStore()

    public static let suggestedIcons: [String] = [
        "folder.fill",
        "music.note.list",
        "sparkles",
        "heart.fill",
        "moon.stars.fill",
        "sun.max.fill",
        "car.fill",
        "headphones",
        "figure.run",
        "flame.fill",
        "leaf.fill",
        "guitars.fill"
    ]

    public static let suggestedAccentHexes: [String] = [
        "#737AF5",
        "#40A0FA",
        "#FA5E80",
        "#2EC4C2",
        "#9E78FA",
        "#F59E0B",
        "#10B981",
        "#EC4899"
    ]

    public private(set) var folders: [PlaylistFolder] = []

    private let storageURL: URL

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL ?? Self.defaultStorageURL()
        load()
    }

    // MARK: - Folder CRUD

    @discardableResult
    public func createFolder(
        name: String,
        icon: String = "folder.fill",
        accentHex: String = "#737AF5",
        playlistIds: [String] = []
    ) -> PlaylistFolder {
        let cleanName = sanitizedName(name)
        let cleanIcon = icon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "folder.fill" : icon
        let cleanHex = sanitizedHex(accentHex)
        let uniqueIds = deduplicated(playlistIds)

        if !uniqueIds.isEmpty {
            let assignedSet = Set(uniqueIds)
            for idx in folders.indices {
                folders[idx].playlistIds.removeAll { assignedSet.contains($0) }
            }
        }

        let folder = PlaylistFolder(
            name: cleanName,
            icon: cleanIcon,
            accentHex: cleanHex,
            playlistIds: uniqueIds
        )
        folders.append(folder)
        save()
        return folder
    }

    public func renameFolder(id: String, newName: String) {
        updateFolder(id: id, name: newName)
    }

    public func updateFolder(
        id: String,
        name: String? = nil,
        icon: String? = nil,
        accentHex: String? = nil
    ) {
        guard let idx = folders.firstIndex(where: { $0.id == id }) else { return }
        if let name {
            folders[idx].name = sanitizedName(name)
        }
        if let icon {
            let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                folders[idx].icon = trimmed
            }
        }
        if let accentHex {
            folders[idx].accentHex = sanitizedHex(accentHex)
        }
        save()
    }

    public func deleteFolder(id: String) {
        let before = folders.count
        folders.removeAll { $0.id == id }
        if folders.count != before {
            save()
        }
    }

    public func reorderFolders(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty else { return }
        var updated = folders
        let moving = source.compactMap { updated.indices.contains($0) ? updated[$0] : nil }
        let adjusted = destination - source.filter { $0 < destination }.count
        for idx in source.sorted(by: >) where updated.indices.contains(idx) {
            updated.remove(at: idx)
        }
        let target = max(0, min(adjusted, updated.count))
        updated.insert(contentsOf: moving, at: target)
        folders = updated
        save()
    }

    public func moveFolder(id: String, toIndex destination: Int) {
        guard let currentIndex = folders.firstIndex(where: { $0.id == id }) else { return }
        let bounded = max(0, min(destination, max(0, folders.count - 1)))
        guard currentIndex != bounded else { return }
        let folder = folders.remove(at: currentIndex)
        folders.insert(folder, at: bounded)
        save()
    }

    // MARK: - Playlist Membership

    public func addPlaylist(_ playlistId: String, toFolder folderId: String) {
        guard !playlistId.isEmpty,
              folders.contains(where: { $0.id == folderId }) else { return }
        movePlaylist(playlistId, toFolder: folderId)
    }

    public func removePlaylist(_ playlistId: String, fromFolder folderId: String) {
        guard let idx = folders.firstIndex(where: { $0.id == folderId }) else { return }
        let before = folders[idx].playlistIds.count
        folders[idx].playlistIds.removeAll { $0 == playlistId }
        if folders[idx].playlistIds.count != before {
            save()
        }
    }

    public func movePlaylist(_ playlistId: String, toFolder targetFolderId: String?) {
        guard !playlistId.isEmpty else { return }
        if let targetFolderId, !folders.contains(where: { $0.id == targetFolderId }) {
            return
        }

        var changed = false
        for idx in folders.indices {
            if folders[idx].id == targetFolderId {
                if !folders[idx].playlistIds.contains(playlistId) {
                    folders[idx].playlistIds.append(playlistId)
                    changed = true
                }
            } else {
                let before = folders[idx].playlistIds.count
                folders[idx].playlistIds.removeAll { $0 == playlistId }
                if folders[idx].playlistIds.count != before {
                    changed = true
                }
            }
        }

        if changed {
            save()
        }
    }

    public func folder(containingPlaylistId playlistId: String) -> PlaylistFolder? {
        folders.first { $0.playlistIds.contains(playlistId) }
    }

    public func pruneMissingPlaylists(validPlaylistIds: Set<String>) {
        var changed = false
        for idx in folders.indices {
            let before = folders[idx].playlistIds.count
            folders[idx].playlistIds.removeAll { !validPlaylistIds.contains($0) }
            if folders[idx].playlistIds.count != before {
                changed = true
            }
        }
        if changed {
            save()
        }
    }

    // MARK: - Track Aggregation

    public func aggregatedTracks(
        forFolderId folderId: String,
        playlists: [UserPlaylistRecord]
    ) -> [Track] {
        var byId: [String: [Track]] = [:]
        byId.reserveCapacity(playlists.count)
        for playlist in playlists {
            byId[playlist.playlistId] = playlist.decodedTracks()
        }
        return aggregatedTracks(forFolderId: folderId, tracksByPlaylistId: byId)
    }

    public func aggregatedTracks(
        forFolderId folderId: String,
        tracksByPlaylistId: [String: [Track]]
    ) -> [Track] {
        guard let folder = folders.first(where: { $0.id == folderId }) else { return [] }
        var seen = Set<String>()
        var result: [Track] = []

        for playlistId in folder.playlistIds {
            guard let tracks = tracksByPlaylistId[playlistId] else { continue }
            for track in tracks {
                let key = "\(track.sourceId)::\(track.id)"
                if seen.insert(key).inserted {
                    result.append(track)
                }
            }
        }
        return result
    }

    // MARK: - Persistence

    public private(set) var lastError: String?
    private(set) var loadFailed = false
    private var savedFolders: [PlaylistFolder] = []

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = IncrementalCloudSyncClient.makeDecoder()
            if let decoded = try? decoder.decode([PlaylistFolder].self, from: data) {
                folders = decoded
            } else {
                folders = try JSONDecoder().decode([PlaylistFolder].self, from: data)
            }
            savedFolders = folders
        } catch {
            loadFailed = true
            lastError = error.localizedDescription
        }
    }

    func replaceFolders(_ next: [PlaylistFolder]) throws {
        guard !loadFailed else { throw IncrementalSyncError.invalidLocalState }
        guard next != savedFolders else { return }
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try IncrementalCloudSyncClient.makeEncoder().encode(next).write(to: storageURL, options: .atomic)
        savedFolders = next
        folders = next
        lastError = nil
    }

    private func save() {
        do { try replaceFolders(folders) }
        catch {
            folders = savedFolders
            lastError = error.localizedDescription
        }
    }

    private static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("XinranMusic", isDirectory: true)
            .appendingPathComponent("playlist_folders.json")
    }

    private func sanitizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新建文件夹" : String(trimmed.prefix(40))
    }

    private func sanitizedHex(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard stripped.count == 6,
              stripped.allSatisfy({ $0.isHexDigit }) else {
            return "#737AF5"
        }
        return "#\(stripped.uppercased())"
    }

    private func deduplicated(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
