import Foundation

public struct TrackGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let artworkURL: URL?
    public let tracks: [Track]

    public init(id: String, title: String, subtitle: String, artworkURL: URL?, tracks: [Track]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.tracks = tracks
    }
}

public enum LibraryGrouping {
    public static func byAlbum(_ tracks: [Track]) -> [TrackGroup] {
        var buckets: [String: [Track]] = [:]
        for track in tracks {
            let clean = track.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let albumName = clean.isEmpty ? "未知专辑" : clean
            buckets[albumName, default: []].append(track)
        }
        return buckets.map { name, items in
            let artists = Array(Set(items.map(\.artist).filter { !$0.isEmpty })).sorted()
            let subtitle = artists.isEmpty ? "\(items.count) 首" : "\(artists.prefix(2).joined(separator: "、")) · \(items.count) 首"
            return TrackGroup(
                id: "album::\(name)",
                title: name,
                subtitle: subtitle,
                artworkURL: items.first(where: { $0.artworkURL != nil })?.artworkURL,
                tracks: items
            )
        }.sorted { lhs, rhs in
            if lhs.title == "未知专辑" { return false }
            if rhs.title == "未知专辑" { return true }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    public static func byArtist(_ tracks: [Track]) -> [TrackGroup] {
        var buckets: [String: [Track]] = [:]
        for track in tracks {
            let clean = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let artistName = clean.isEmpty ? "未知歌手" : clean
            buckets[artistName, default: []].append(track)
        }
        return buckets.map { name, items in
            let albumCount = Set(items.compactMap { $0.album?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).count
            let subtitle = albumCount > 0 ? "\(albumCount) 张专辑 · \(items.count) 首" : "\(items.count) 首歌曲"
            return TrackGroup(
                id: "artist::\(name)",
                title: name,
                subtitle: subtitle,
                artworkURL: items.first(where: { $0.artworkURL != nil })?.artworkURL,
                tracks: items
            )
        }.sorted { lhs, rhs in
            if lhs.title == "未知歌手" { return false }
            if rhs.title == "未知歌手" { return true }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
