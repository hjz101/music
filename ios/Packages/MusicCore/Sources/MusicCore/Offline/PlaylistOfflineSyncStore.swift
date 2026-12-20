import Foundation
import Observation

@Observable
@MainActor
public final class PlaylistOfflineSyncStore {
    public private(set) var autoOfflinePlaylistIds: Set<String>
    public var maxDownloadStorageMB: Int {
        didSet {
            defaults.set(maxDownloadStorageMB, forKey: maxMBKey)
        }
    }

    private let defaults: UserDefaults
    private let idsKey: String
    private let maxMBKey: String

    public init(
        defaults: UserDefaults = .standard,
        idsKey: String = "com.hjz101.music.autoOfflinePlaylistIds.v1",
        maxMBKey: String = "com.hjz101.music.maxDownloadStorageMB.v1"
    ) {
        self.defaults = defaults
        self.idsKey = idsKey
        self.maxMBKey = maxMBKey
        let saved = defaults.stringArray(forKey: idsKey) ?? []
        self.autoOfflinePlaylistIds = Set(saved)
        self.maxDownloadStorageMB = defaults.integer(forKey: maxMBKey)
    }

    public func isAutoOfflineEnabled(for playlistId: String) -> Bool {
        autoOfflinePlaylistIds.contains(playlistId)
    }

    public func setAutoOffline(_ enabled: Bool, for playlistId: String) {
        if enabled {
            autoOfflinePlaylistIds.insert(playlistId)
        } else {
            autoOfflinePlaylistIds.remove(playlistId)
        }
        defaults.set(Array(autoOfflinePlaylistIds).sorted(), forKey: idsKey)
    }

    public var maxDownloadBytes: Int64? {
        maxDownloadStorageMB > 0 ? Int64(maxDownloadStorageMB) * 1024 * 1024 : nil
    }
}
