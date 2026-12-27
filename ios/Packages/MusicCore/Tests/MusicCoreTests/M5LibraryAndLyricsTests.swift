import CoreAudio
import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("M5 Custom Lyrics, Audio Info & Playlist Dedup Tests")
struct M5LibraryAndLyricsTests {
    @Test("LyricOverrideStore saves, loads, and removes custom .lrc lyrics")
    func lyricOverrideStoreCRUD() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("m5-lrc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LyricOverrideStore(directory: dir)
        let track = Track(id: "42", sourceId: "mf", sourceKind: .plugin, title: "Demo", artist: "Singer")

        #expect(store.hasCustomLyric(for: track) == false)
        #expect(store.loadLyric(for: track) == nil)

        let doc = try store.saveLyric("[00:12.00]Custom Line One\n[00:24.00]Custom Line Two", for: track)
        #expect(doc.isSynced == true)
        #expect(doc.lines.count == 2)
        #expect(store.hasCustomLyric(for: track) == true)
        #expect(store.loadLyric(for: track)?.lines.first?.text == "Custom Line One")

        try store.removeLyric(for: track)
        #expect(store.hasCustomLyric(for: track) == false)
        #expect(store.loadLyric(for: track) == nil)
    }

    @Test("AudioFileInfoReader maps standard CoreAudio codec identifiers")
    func codecNameMapping() {
        #expect(AudioFileInfoReader.codecName(for: kAudioFormatFLAC) == "FLAC")
        #expect(AudioFileInfoReader.codecName(for: kAudioFormatAppleLossless) == "ALAC")
        #expect(AudioFileInfoReader.codecName(for: kAudioFormatMPEG4AAC) == "AAC")
        #expect(AudioFileInfoReader.codecName(for: kAudioFormatMPEGLayer3) == "MP3")
        #expect(AudioFileInfoReader.codecName(for: kAudioFormatLinearPCM) == "PCM")
    }

    @Test("LibraryStore.deduplicatePlaylist removes cross-source title+artist duplicates")
    @MainActor
    func deduplicatePlaylistRemovesDuplicates() throws {
        let schema = Schema([
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self
        ])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let store = LibraryStore(modelContext: container.mainContext)

        let t1 = Track(id: "a1", sourceId: "src1", sourceKind: .plugin, title: "晴天", artist: "周杰伦")
        let t2 = Track(id: "b2", sourceId: "src2", sourceKind: .local, title: " 晴天 ", artist: "周杰伦")
        let t3 = Track(id: "c3", sourceId: "src1", sourceKind: .plugin, title: "七里香", artist: "周杰伦")

        let pl = try #require(store.importPlaylist(name: "Jay", tracks: [t1, t2, t3]))
        #expect(pl.decodedTracks().count == 3)

        let removed = store.deduplicatePlaylist(id: pl.playlistId)
        #expect(removed == 1)
        let remaining = store.playlists.first(where: { $0.playlistId == pl.playlistId })?.decodedTracks() ?? []
        #expect(remaining.map(\.id) == ["a1", "c3"])
    }
}
