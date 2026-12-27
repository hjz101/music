import Foundation
import SwiftData
import Testing
@testable import MusicCore

private struct StubMetadataReader: AudioMetadataReader {
    let artworkData: Data?
    func readMetadata(from url: URL) async -> LocalAudioMetadata {
        LocalAudioMetadata(
            title: url.deletingPathExtension().lastPathComponent,
            artist: "Local Artist",
            album: "Local Album",
            duration: 180,
            artworkData: artworkData
        )
    }
}

private struct StubUbiquitousChecker: UbiquitousFileChecker {
    let evictedFilenames: Set<String>
    func ensureLocalOrTriggerDownload(url: URL) throws -> Bool {
        !evictedFilenames.contains(url.lastPathComponent)
    }
}

@MainActor
private func makeLocalContainer() throws -> ModelContainer {
    try ModelContainer(
        for: LocalTrackRecord.self, LocalFolderRecord.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
}

@Suite("LocalLibraryManager")
struct LocalLibraryTests {
    @Test @MainActor func importsSingleAudioFileExtractsMetadataAndRejectsNonAudio() async throws {
        let container = try makeLocalContainer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loc-single-\(UUID().uuidString)")
        let artDir = root.appendingPathComponent("art")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let flacURL = root.appendingPathComponent("晴天.flac")
        let txtURL = root.appendingPathComponent("notes.txt")
        try Data("FAKE_FLAC".utf8).write(to: flacURL)
        try Data("hello".utf8).write(to: txtURL)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: artDir,
            metadataReader: StubMetadataReader(artworkData: Data("JPEGDATA".utf8)),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: [])
        )

        let track = try await manager.importFile(url: flacURL)
        #expect(track.sourceKind == .local)
        #expect(track.title == "晴天")
        #expect(track.artist == "Local Artist")
        #expect(track.artworkURL != nil)
        #expect(FileManager.default.fileExists(atPath: track.artworkURL!.path))

        let resolved = try await manager.resolveLocalMediaSource(for: track)
        #expect(resolved.isLocalFile == true)
        #expect(resolved.url.lastPathComponent == "晴天.flac")

        await #expect(throws: LocalLibraryError.unsupportedAudioFormat) {
            _ = try await manager.importFile(url: txtURL)
        }
    }

    @Test @MainActor func liveFolderReflectsAddedAndDeletedFilesAndBrowsesSubdirectories() async throws {
        let container = try makeLocalContainer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loc-folder-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("MyMusic")
        let sub = folder.appendingPathComponent("Albums")
        let artDir = root.appendingPathComponent("art")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let aFlac = folder.appendingPathComponent("a.flac")
        let bMp3 = sub.appendingPathComponent("b.mp3")
        let ignored = folder.appendingPathComponent("readme.md")
        try Data("A".utf8).write(to: aFlac)
        try Data("B".utf8).write(to: bMp3)
        try Data("MD".utf8).write(to: ignored)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: artDir,
            metadataReader: StubMetadataReader(artworkData: nil),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: [])
        )

        let folderRec = try await manager.importFolder(url: folder)
        #expect(folderRec.name == "MyMusic")

        let rootItems = try await manager.browseFolder(folderId: folderRec.folderId, subpath: nil)
        let dirNames = rootItems.compactMap { item -> String? in
            if case .directory(_, let name, _) = item { return name }
            return nil
        }
        let trackTitles = rootItems.compactMap { item -> String? in
            if case .track(let t) = item { return t.title }
            return nil
        }
        #expect(dirNames == ["Albums"])
        #expect(trackTitles == ["a"])

        let subItems = try await manager.browseFolder(folderId: folderRec.folderId, subpath: "Albums")
        #expect(subItems.count == 1)

        // Live mutation on disk: delete a.flac, add c.m4a
        try FileManager.default.removeItem(at: aFlac)
        try Data("C".utf8).write(to: folder.appendingPathComponent("c.m4a"))
        await manager.refreshFolders()

        let refreshedTitles = (manager.folderTracksById[folderRec.folderId] ?? []).map(\.title).sorted()
        #expect(refreshedTitles == ["b", "c"])
    }

    @Test @MainActor func evictedICloudFileTriggersDownloadAndThrowsDownloadingStatus() async throws {
        let container = try makeLocalContainer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loc-icloud-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let cloudFile = root.appendingPathComponent("evicted.flac")
        try Data("".utf8).write(to: cloudFile)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: root.appendingPathComponent("art"),
            metadataReader: StubMetadataReader(artworkData: nil),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: ["evicted.flac"])
        )
        let track = try await manager.importFile(url: cloudFile)

        await #expect(throws: LocalLibraryError.downloadingFromICloud) {
            _ = try await manager.resolveLocalMediaSource(for: track)
        }
        await #expect(throws: LocalLibraryError.downloadingFromICloud) {
            _ = try await manager.withTransientLocalURL(for: track, downloadIfNeeded: true) { $0 }
        }
        let passiveURL = try await manager.withTransientLocalURL(for: track) { $0 }
        #expect(passiveURL.lastPathComponent == cloudFile.lastPathComponent)
    }

    @Test @MainActor func transientFolderAccessWaitsForCloudFilesAndCanReadLocalAudio() async throws {
        let container = try makeLocalContainer()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["local.flac", "cloud.flac"] {
            try Data(name.utf8).write(to: folder.appendingPathComponent(name))
        }
        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: folder.appendingPathComponent("art"),
            metadataReader: StubMetadataReader(artworkData: nil),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: ["cloud.flac"])
        )
        _ = try await manager.importFolder(url: folder)
        let local = try #require(manager.allTracks.first { $0.title == "local" })
        let cloud = try #require(manager.allTracks.first { $0.title == "cloud" })
        let bytes = try await manager.withTransientLocalURL(for: local, downloadIfNeeded: true) { url in
            await Task.yield()
            return try Data(contentsOf: url)
        }
        #expect(bytes == Data("local.flac".utf8))
        await #expect(throws: LocalLibraryError.downloadingFromICloud) {
            _ = try await manager.withTransientLocalURL(for: cloud, downloadIfNeeded: true) { $0 }
        }
    }

    @Test @MainActor func removeTrackAndFolderDeletesRecordsAndCleansArtwork() async throws {
        let container = try makeLocalContainer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loc-rm-\(UUID().uuidString)")
        let artDir = root.appendingPathComponent("art")
        let folder = root.appendingPathComponent("Dir")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("song.mp3")
        try Data("MP3".utf8).write(to: f1)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: artDir,
            metadataReader: StubMetadataReader(artworkData: Data("IMG".utf8)),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: [])
        )
        let track = try await manager.importFile(url: f1)
        let folderRec = try await manager.importFolder(url: folder)
        let artPath = try #require(track.artworkURL?.path)

        try manager.removeTrack(id: track.id)
        #expect(manager.singleTracks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: artPath))

        try manager.removeFolder(id: folderRec.folderId)
        #expect(manager.folders.isEmpty)
        #expect(manager.allTracks.isEmpty)
    }

    @Test @MainActor func cachedAllTracksStaysSynchronizedAcrossSingleAndFolderMutations() async throws {
        let container = try makeLocalContainer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loc-all-\(UUID().uuidString)")
        let artDir = root.appendingPathComponent("art")
        let folder = root.appendingPathComponent("Album")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let singleFile = root.appendingPathComponent("single.mp3")
        let folderFile = folder.appendingPathComponent("folder-song.flac")
        try Data("MP3".utf8).write(to: singleFile)
        try Data("FLAC".utf8).write(to: folderFile)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: artDir,
            metadataReader: StubMetadataReader(artworkData: nil),
            ubiquitousChecker: StubUbiquitousChecker(evictedFilenames: [])
        )
        #expect(manager.allTracks.isEmpty)

        let importedSingle = try await manager.importFile(url: singleFile)
        #expect(manager.allTracks.map(\.id) == [importedSingle.id])

        let importedFolder = try await manager.importFolder(url: folder)
        #expect(manager.allTracks.count == 2)
        #expect(manager.allTracks.contains(where: { $0.id == importedSingle.id }))
        #expect(manager.allTracks.contains(where: { $0.sourceId == "local.folder.\(importedFolder.folderId)" }))

        try manager.removeTrack(id: importedSingle.id)
        #expect(manager.allTracks.count == 1)
        #expect(manager.allTracks.first?.sourceId == "local.folder.\(importedFolder.folderId)")

        try manager.removeFolder(id: importedFolder.folderId)
        #expect(manager.allTracks.isEmpty)
    }
}
