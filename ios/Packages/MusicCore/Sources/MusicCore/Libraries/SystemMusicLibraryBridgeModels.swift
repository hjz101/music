import Foundation

/// Pure-Swift domain bridge for DRM-free local songs read from iOS `MPMediaLibrary`.
/// Keeps filtering, track conversion, and asset URL extraction testable inside `MusicCore`.
public enum SystemMusicLibraryBridge {
    public static let sourceId = "builtin.system_mpmedia"
    public static let assetURLPayloadKey = "mpMediaAssetURL"
    public static let formatLabelPayloadKey = "formatLabel"
    public static let persistentIDPayloadKey = "persistentID"

    /// Value-type snapshot of an `MPMediaItem` safe to pass across actor boundaries.
    public struct MediaItemDescriptor: Sendable, Equatable {
        public let persistentID: UInt64
        public let title: String
        public let artist: String
        public let album: String?
        public let duration: TimeInterval
        public let assetURLString: String?
        public let isCloudItem: Bool
        public let hasProtectedAsset: Bool
        public let artworkPath: String?

        public init(
            persistentID: UInt64,
            title: String,
            artist: String,
            album: String? = nil,
            duration: TimeInterval = 0,
            assetURLString: String? = nil,
            isCloudItem: Bool = false,
            hasProtectedAsset: Bool = false,
            artworkPath: String? = nil
        ) {
            self.persistentID = persistentID
            self.title = title
            self.artist = artist
            self.album = album
            self.duration = duration
            self.assetURLString = assetURLString
            self.isCloudItem = isCloudItem
            self.hasProtectedAsset = hasProtectedAsset
            self.artworkPath = artworkPath
        }
    }

    /// Strictly retains only DRM-free, locally available items with a valid non-empty asset URL.
    public static func filterPlayableItems(_ items: [MediaItemDescriptor]) -> [MediaItemDescriptor] {
        items.filter { item in
            guard !item.isCloudItem, !item.hasProtectedAsset else {
                return false
            }
            guard let rawURL = item.assetURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawURL.isEmpty,
                  let parsed = URL(string: rawURL),
                  let scheme = parsed.scheme,
                  !scheme.isEmpty else {
                return false
            }
            return true
        }
    }

    /// Converts a `MediaItemDescriptor` into a playable local `Track`.
    public static func toTrack(_ item: MediaItemDescriptor) -> Track {
        let trimmedTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = item.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = item.album?.trimmingCharacters(in: .whitespacesAndNewlines)

        let artworkURL: URL? = {
            guard let path = item.artworkPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !path.isEmpty else {
                return nil
            }
            if path.hasPrefix("file://"), let url = URL(string: path) {
                return url
            }
            return URL(fileURLWithPath: path)
        }()

        var payload: [String: JSONValue] = [
            formatLabelPayloadKey: .string("系统音乐"),
            persistentIDPayloadKey: .string(String(item.persistentID))
        ]
        if let rawURL = item.assetURLString?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty {
            payload[assetURLPayloadKey] = .string(rawURL)
        }

        return Track(
            id: "mpmedia-\(item.persistentID)",
            sourceId: Self.sourceId,
            sourceKind: .local,
            platformCode: nil,
            title: trimmedTitle.isEmpty ? "未知曲目" : trimmedTitle,
            artist: trimmedArtist.isEmpty ? "未知歌手" : trimmedArtist,
            album: (trimmedAlbum?.isEmpty == false) ? trimmedAlbum : nil,
            artworkURL: artworkURL,
            duration: item.duration > 0 ? item.duration : nil,
            rawPayload: payload
        )
    }

    /// Extracts the `ipod-library://` (or local file) asset URL stored on a bridged `Track`.
    public static func extractAssetURL(from track: Track) -> URL? {
        guard let raw = track.rawPayload?[assetURLPayloadKey]?.stringValue?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              let scheme = url.scheme,
              !scheme.isEmpty else {
            return nil
        }
        return url
    }

    /// Convenience resolver for `AppEnvironment`'s `localMediaLookup` closure.
    public static func resolveMediaSource(for track: Track) -> ResolvedMediaSource? {
        guard track.sourceId == Self.sourceId,
              let assetURL = extractAssetURL(from: track) else {
            return nil
        }
        return ResolvedMediaSource(
            url: assetURL,
            quality: .q320k,
            isLocalFile: true,
            resolverId: Self.sourceId
        )
    }
}
