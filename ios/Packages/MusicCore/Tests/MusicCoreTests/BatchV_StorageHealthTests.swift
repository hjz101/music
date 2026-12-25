import Foundation
import MusicCore
import Testing

@Suite("Batch V — Storage Health Scanner & Orphan Cache Cleaner")
struct BatchV_StorageHealthTests {

    private func makeFixtureRoot() throws -> (
        root: URL,
        config: StorageHealthScanner.Configuration,
        supportDir: URL,
        cachesDir: URL
    ) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("BatchVStorageHealth-\(UUID().uuidString)", isDirectory: true)
        let supportDir = root.appendingPathComponent("Support", isDirectory: true)
        let cachesDir = root.appendingPathComponent("Caches", isDirectory: true)
        let tempDir = root.appendingPathComponent("Tmp", isDirectory: true)

        let streamCacheDir = cachesDir.appendingPathComponent("StreamCache", isDirectory: true)
        let downloadsDir = supportDir.appendingPathComponent("Downloads", isDirectory: true)
        let cafDir = cachesDir.appendingPathComponent("OggOpusDecodedCAF", isDirectory: true)
        let localArtworkDir = supportDir.appendingPathComponent("LocalArtwork", isDirectory: true)
        let urlArtworkCacheDir = cachesDir.appendingPathComponent("ArtworkURLCache", isDirectory: true)

        for dir in [streamCacheDir, downloadsDir, cafDir, localArtworkDir, urlArtworkCacheDir, tempDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let config = StorageHealthScanner.Configuration(
            streamCacheDirectory: streamCacheDir,
            downloadsDirectory: downloadsDir,
            transcodedCAFDirectory: cafDir,
            cachesRootDirectory: cachesDir,
            artworkCacheDirectories: [localArtworkDir, urlArtworkCacheDir],
            temporaryDirectory: tempDir
        )
        return (root, config, supportDir, cachesDir)
    }

    private func writeBytes(_ count: Int, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data(repeating: 0x5A, count: count)
        try data.write(to: url, options: .atomic)
    }

    @Test("Scans all 5 storage buckets accurately and separates total vs reclaimable bytes")
    func scansAllBucketsAccurately() async throws {
        let fixture = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        // 1. Stream cache: 1000 + 500 = 1500 bytes
        try writeBytes(1_000, to: fixture.config.streamCacheDirectory.appendingPathComponent("track1.mp3"))
        try writeBytes(500, to: fixture.config.streamCacheDirectory.appendingPathComponent("index.json"))

        // 2. Downloads (protected, non-reclaimable): 4000 bytes
        try writeBytes(4_000, to: fixture.config.downloadsDirectory.appendingPathComponent("offline-song.flac"))

        // 3. Transcoded CAF: 2000 in OggOpusDecodedCAF + 300 orphan .caf in Caches root = 2300 bytes
        try writeBytes(2_000, to: fixture.config.transcodedCAFDirectory.appendingPathComponent("abc.caf"))
        try writeBytes(300, to: fixture.cachesDir.appendingPathComponent("orphan-decode.tmp.caf"))

        // 4. Artwork thumbnails across 2 directories: 600 + 700 = 1300 bytes
        try writeBytes(600, to: fixture.config.artworkCacheDirectories[0].appendingPathComponent("cover1.jpg"))
        try writeBytes(700, to: fixture.config.artworkCacheDirectories[1].appendingPathComponent("fsCachedData/img2.png"))

        // 5. Temporary exports: 800 (.zip) + 400 (.m4a) + 250 (music-backup-.json) = 1450 bytes
        // Plus an unrelated non-export file in tmp that must NOT be counted or deleted!
        try writeBytes(800, to: fixture.config.temporaryDirectory.appendingPathComponent("car-usb.zip"))
        try writeBytes(400, to: fixture.config.temporaryDirectory.appendingPathComponent("export-preview.m4a"))
        try writeBytes(250, to: fixture.config.temporaryDirectory.appendingPathComponent("music-backup-20261225.json"))
        try writeBytes(999, to: fixture.config.temporaryDirectory.appendingPathComponent("system-unrelated.txt"))

        let scanner = StorageHealthScanner(configuration: fixture.config)
        let report = await scanner.scan()

        #expect(report.buckets.count == 5)
        #expect(report.stat(for: .streamCache)?.bytes == 1_500)
        #expect(report.stat(for: .streamCache)?.fileCount == 2)
        #expect(report.stat(for: .streamCache)?.isReclaimable == true)

        #expect(report.stat(for: .downloads)?.bytes == 4_000)
        #expect(report.stat(for: .downloads)?.fileCount == 1)
        #expect(report.stat(for: .downloads)?.isReclaimable == false)

        #expect(report.stat(for: .transcodedCAF)?.bytes == 2_300)
        #expect(report.stat(for: .transcodedCAF)?.fileCount == 2)

        #expect(report.stat(for: .artworkThumbnails)?.bytes == 1_300)
        #expect(report.stat(for: .artworkThumbnails)?.fileCount == 2)

        #expect(report.stat(for: .temporaryExports)?.bytes == 1_450)
        #expect(report.stat(for: .temporaryExports)?.fileCount == 3)

        let expectedReclaimable: Int64 = 1_500 + 2_300 + 1_300 + 1_450
        #expect(report.reclaimableBytes == expectedReclaimable)
        #expect(report.totalBytes == expectedReclaimable + 4_000)
    }

    @Test("Cleans individual reclaimable buckets while strictly preserving downloads, databases, and user files")
    func cleansReclaimableBucketsAndPreservesUserFiles() async throws {
        let fixture = try makeFixtureRoot()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let fm = FileManager.default

        // User protected files that MUST survive every clean operation:
        let downloadFile = fixture.config.downloadsDirectory.appendingPathComponent("favorite-lossless.flac")
        let userDB = fixture.supportDir.appendingPathComponent("default.store")
        let strayDBInCache = fixture.config.streamCacheDirectory.appendingPathComponent("never-delete.sqlite")
        let unrelatedTmp = fixture.config.temporaryDirectory.appendingPathComponent("keep-me.dat")
        try writeBytes(5_000, to: downloadFile)
        try writeBytes(2_048, to: userDB)
        try writeBytes(1_024, to: strayDBInCache)
        try writeBytes(512, to: unrelatedTmp)

        // Reclaimable files:
        let cachedAudio = fixture.config.streamCacheDirectory.appendingPathComponent("stream-a.m4a")
        let orphanCAF = fixture.config.transcodedCAFDirectory.appendingPathComponent("decoded-a.caf")
        let artworkThumb = fixture.config.artworkCacheDirectories[0].appendingPathComponent("thumb.jpg")
        let tempZip = fixture.config.temporaryDirectory.appendingPathComponent("playlist-bundle.zip")
        try writeBytes(1_200, to: cachedAudio)
        try writeBytes(2_400, to: orphanCAF)
        try writeBytes(900, to: artworkThumb)
        try writeBytes(1_600, to: tempZip)

        let scanner = StorageHealthScanner(configuration: fixture.config)

        // Attempting to clean `.downloads` must be a safe no-op!
        let downloadClean = await scanner.cleanBucket(.downloads)
        #expect(downloadClean.freedBytes == 0)
        #expect(downloadClean.removedFileCount == 0)
        #expect(fm.fileExists(atPath: downloadFile.path))

        // Clean single bucket `.transcodedCAF`
        let cafClean = await scanner.cleanBucket(.transcodedCAF)
        #expect(cafClean.freedBytes == 2_400)
        #expect(cafClean.removedFileCount == 1)
        #expect(!fm.fileExists(atPath: orphanCAF.path))
        #expect(fm.fileExists(atPath: cachedAudio.path)) // Other buckets untouched

        // One-tap clean all remaining reclaimable buckets
        let bulk = await scanner.cleanAllReclaimable()
        #expect(bulk.freedBytes == 1_200 + 900 + 1_600)
        #expect(bulk.removedFileCount == 3)
        #expect(bulk.report.reclaimableBytes == 0)
        #expect(bulk.report.totalBytes == 5_000)

        // Verify ALL protected user assets remain intact
        #expect(fm.fileExists(atPath: downloadFile.path))
        #expect(fm.fileExists(atPath: userDB.path))
        #expect(fm.fileExists(atPath: strayDBInCache.path))
        #expect(fm.fileExists(atPath: unrelatedTmp.path))
        #expect(!fm.fileExists(atPath: cachedAudio.path))
        #expect(!fm.fileExists(atPath: artworkThumb.path))
        #expect(!fm.fileExists(atPath: tempZip.path))
    }

    @Test("Handles missing directories gracefully with zero counts and bytes")
    func handlesMissingDirectoriesGracefully() async {
        let missingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("NonExistent-\(UUID().uuidString)", isDirectory: true)
        let config = StorageHealthScanner.Configuration(
            streamCacheDirectory: missingRoot.appendingPathComponent("StreamCache"),
            downloadsDirectory: missingRoot.appendingPathComponent("Downloads"),
            transcodedCAFDirectory: missingRoot.appendingPathComponent("CAF"),
            cachesRootDirectory: missingRoot.appendingPathComponent("Caches"),
            artworkCacheDirectories: [missingRoot.appendingPathComponent("Art")],
            temporaryDirectory: missingRoot.appendingPathComponent("Tmp")
        )
        let scanner = StorageHealthScanner(configuration: config)
        let report = await scanner.scan()

        #expect(report.totalBytes == 0)
        #expect(report.reclaimableBytes == 0)
        #expect(report.buckets.allSatisfy { $0.bytes == 0 && $0.fileCount == 0 })

        let bulk = await scanner.cleanAllReclaimable()
        #expect(bulk.freedBytes == 0)
        #expect(bulk.removedFileCount == 0)
    }
}
