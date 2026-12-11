import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M6 Library Grouping, M3U8 & Local Audit Tests")
struct M6LibraryGroupingAndM3UTests {
    @Test("M3U8 export, parse, and track resolution round-trip cleanly")
    func m3u8RoundTripAndMatching() {
        let t1 = Track(id: "s1", sourceId: "mf", sourceKind: .plugin, title: "晴天", artist: "周杰伦", duration: 269)
        let t2 = Track(
            id: "loc1",
            sourceId: "local",
            sourceKind: .local,
            title: "River Flows",
            artist: "Yiruma",
            duration: 195,
            rawPayload: ["relativePath": .string("Piano/RiverFlows.flac")]
        )

        let m3u = M3UPlaylistCodec.export(name: "My Mix", tracks: [t1, t2])
        #expect(m3u.hasPrefix("#EXTM3U"))
        #expect(m3u.contains("#PLAYLIST:My Mix"))
        #expect(m3u.contains("music://track/mf/s1"))
        #expect(m3u.contains("Piano/RiverFlows.flac"))

        let parsed = M3UPlaylistCodec.parse(m3u)
        #expect(parsed.name == "My Mix")
        #expect(parsed.entries.count == 2)
        #expect(parsed.entries[0].artist == "周杰伦")
        #expect(parsed.entries[0].title == "晴天")

        let resolved = M3UPlaylistCodec.resolveEntries(parsed.entries, matching: [t1, t2])
        #expect(resolved.map(\.id) == ["s1", "loc1"])
    }

    @Test("LibraryGrouping groups by album and artist with fallback buckets sorted last")
    func groupingByAlbumAndArtist() {
        let tracks = [
            Track(id: "1", sourceId: "local", sourceKind: .local, title: "A", artist: "Jay", album: "Fantasy"),
            Track(id: "2", sourceId: "local", sourceKind: .local, title: "B", artist: "Jay", album: "Fantasy"),
            Track(id: "3", sourceId: "local", sourceKind: .local, title: "C", artist: "Adele", album: nil),
            Track(id: "4", sourceId: "local", sourceKind: .local, title: "D", artist: "", album: "21")
        ]

        let albums = LibraryGrouping.byAlbum(tracks)
        #expect(albums.map(\.title) == ["21", "Fantasy", "未知专辑"])
        #expect(albums[1].tracks.count == 2)

        let artists = LibraryGrouping.byArtist(tracks)
        #expect(artists.map(\.title) == ["Adele", "Jay", "未知歌手"])
        #expect(artists[1].tracks.count == 2)
    }

    @Test("LocalLibraryManager.auditAndCleanSingleTracks removes missing files and duplicate imports")
    @MainActor
    func localAuditCleansMissingAndDuplicates() async throws {
        let schema = Schema([LocalTrackRecord.self, LocalFolderRecord.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("m6-audit-\(UUID().uuidString)", isDirectory: true)
        let artDir = tmpDir.appendingPathComponent("art", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let f1 = tmpDir.appendingPathComponent("song1.mp3")
        let f2 = tmpDir.appendingPathComponent("song2.mp3")
        try Data("ID3".utf8).write(to: f1)
        try Data("ID3".utf8).write(to: f2)

        let manager = LocalLibraryManager(modelContext: container.mainContext, artworkDirectory: artDir)
        _ = try await manager.importFile(url: f1)
        _ = try await manager.importFile(url: f1) // Duplicate import of f1
        _ = try await manager.importFile(url: f2)
        #expect(manager.singleTracks.count == 3)

        // Delete f2 from disk
        try FileManager.default.removeItem(at: f2)

        let audit = manager.auditAndCleanSingleTracks()
        #expect(audit.removedMissing == 1)
        #expect(audit.removedDuplicates == 1)
        #expect(manager.singleTracks.count == 1)
    }
}
