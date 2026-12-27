import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("Batch M: Library Management & Cross-Device Backup")
struct BatchM_LibraryDataTests {

    // MARK: - Helpers

    private final class BinaryMockWebDAVClient: HTTPBridgeClient, @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: Data] = [:]

        func storedData(forPath path: String) -> Data? {
            lock.withLock { storage[path] }
        }

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            lock.withLock {
                let path = request.url.path
                switch request.method {
                case "MKCOL":
                    return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "")
                case "PUT":
                    storage[path] = request.body ?? Data()
                    return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "")
                case "GET":
                    guard let existing = storage[path] else {
                        return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "Not Found")
                    }
                    return HTTPBridgeResponse(
                        statusCode: 200,
                        headers: ["Content-Type": "application/octet-stream"],
                        bodyData: existing
                    )
                default:
                    return HTTPBridgeResponse(statusCode: 405, headers: [:], body: "")
                }
            }
        }
    }

    @MainActor
    private func makeBackupStack(
        httpClient: any HTTPBridgeClient = BinaryMockWebDAVClient()
    ) throws -> (
        dir: URL,
        container: ModelContainer,
        library: LibraryStore,
        plugins: PluginManager,
        remotes: RemoteLibraryManager,
        curation: TrackCurationStore,
        theme: CustomThemeStore,
        smartRules: SmartRulePlaylistStore,
        defaults: UserDefaults
    ) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            DailyListenRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self,
            RemoteSourceRecord.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = ModelContext(container)
        let secrets = InMemorySecretStore()
        let suiteName = "batchm.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let library = LibraryStore(modelContext: ctx)
        let plugins = PluginManager(
            modelContext: ctx,
            pluginsDirectory: dir.appendingPathComponent("plugins", isDirectory: true),
            secretStore: secrets,
            httpClient: httpClient
        )
        let remotes = RemoteLibraryManager(modelContext: ctx, secretStore: secrets, httpClient: httpClient)
        let curation = TrackCurationStore(directory: dir.appendingPathComponent("curation", isDirectory: true))
        let theme = CustomThemeStore(defaults: defaults, directory: dir.appendingPathComponent("theme", isDirectory: true))
        let smartRules = SmartRulePlaylistStore(directory: dir.appendingPathComponent("rules", isDirectory: true))

        return (dir, container, library, plugins, remotes, curation, theme, smartRules, defaults)
    }

    // MARK: - Feature #6: Encrypted Backup & WebDAV/iCloud Sync

    @Test("Feature #6: AES-GCM .xinranbackup round-trip preserves full state and rejects wrong password/tampering")
    @MainActor
    func encryptedBackupRoundTripAndWrongPasswordRejection() async throws {
        let httpClient = BinaryMockWebDAVClient()
        let stackA = try makeBackupStack(httpClient: httpClient)
        let stackB = try makeBackupStack(httpClient: httpClient)
        defer {
            try? FileManager.default.removeItem(at: stackA.dir)
            try? FileManager.default.removeItem(at: stackB.dir)
        }

        let track1 = Track(id: "t1", sourceId: "official::tx", sourceKind: .plugin, platformCode: .tx, title: "七里香", artist: "周杰伦", album: "七里香", duration: 299)
        let track2 = Track(id: "t2", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "富士山下", artist: "陈奕迅", album: "What's Going On...?", duration: 259)

        stackA.library.toggleFavorite(track1)
        stackA.library.importPlaylist(name: "夜听歌单", tracks: [track1, track2])
        stackA.library.recordPlay(track1, at: Date(timeIntervalSince1970: 1_760_000_000))
        stackA.library.recordPlay(track1, at: Date(timeIntervalSince1970: 1_760_001_000))
        stackA.plugins.saveSubscriptionURL(URL(string: "https://plugins.example.com/feed.json")!)
        stackA.curation.addTag("收藏级", to: track1)
        stackA.theme.update(CustomThemeConfig(isEnabled: true, name: "夜樱极光", primaryHex: "#FF5588", secondaryHex: "#33CCFF"))
        stackA.smartRules.addTag("#深夜", to: track1)
        let customRule = SmartRulePlaylist(
            id: "rule.custom.night",
            name: "周杰伦深夜精选",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .artist, op: .contains, value: "周杰伦"),
                SmartPlaylistCondition(field: .tag, op: .contains, value: "#深夜")
            ]
        )
        stackA.smartRules.addRule(customRule)
        stackA.defaults.set(["official::tx::t1": -0.6], forKey: LibraryBackupService.lyricOffsetsStorageKey)

        // Export encrypted .xinranbackup (using 2_000 KDF rounds for fast deterministic unit testing)
        let encrypted = try LibraryBackupService.exportEncryptedBackup(
            password: "MyStrongPassword!2026",
            libraryStore: stackA.library,
            pluginManager: stackA.plugins,
            remoteLibraryManager: stackA.remotes,
            curationStore: stackA.curation,
            customThemeStore: stackA.theme,
            smartRuleStore: stackA.smartRules,
            lyricOffsetsDefaults: stackA.defaults,
            iterations: 2_000
        )

        #expect(LibraryBackupService.isEncryptedBackup(encrypted))
        let rawText = String(decoding: encrypted, as: UTF8.self)
        #expect(!rawText.contains("七里香"))
        #expect(!rawText.contains("夜樱极光"))

        // Wrong password must throw decryptionFailed
        #expect(throws: BackupError.decryptionFailed) {
            _ = try LibraryBackupService.inspectEncryptedBackup(encrypted, password: "WrongPassword")
        }

        // Empty password must throw emptyPassword
        #expect(throws: BackupError.emptyPassword) {
            _ = try LibraryBackupService.inspectEncryptedBackup(encrypted, password: "   ")
        }

        // Tampered ciphertext byte must fail AES-GCM authentication
        var tampered = encrypted
        tampered[tampered.count - 1] ^= 0xFF
        #expect(throws: BackupError.decryptionFailed) {
            _ = try LibraryBackupService.decryptBackupData(tampered, password: "MyStrongPassword!2026")
        }

        // Valid import restores all sections
        let summary = try LibraryBackupService.importEncryptedBackup(
            encrypted,
            password: "MyStrongPassword!2026",
            libraryStore: stackB.library,
            pluginManager: stackB.plugins,
            remoteLibraryManager: stackB.remotes,
            curationStore: stackB.curation,
            customThemeStore: stackB.theme,
            smartRuleStore: stackB.smartRules,
            lyricOffsetsDefaults: stackB.defaults
        )

        #expect(summary.favoritesAdded == 1)
        #expect(summary.playlistsAdded == 1)
        #expect(summary.subscriptionsAdded == 1)
        #expect(summary.playHistoryAdded == 1)
        #expect(summary.customThemeRestored == true)
        #expect(summary.lyricOffsetsRestored == 1)
        #expect(summary.smartRulesMerge?.taggedTracksAdded == 1)
        #expect(summary.smartRulesMerge?.rulesAdded == 1)
        #expect(stackB.theme.config.name == "夜樱极光")
        #expect(stackB.theme.config.primaryHex == "#FF5588")
        #expect(LibraryBackupService.readLyricOffsets(defaults: stackB.defaults)["official::tx::t1"] == -0.6)
        #expect(stackB.smartRules.tags(for: track1) == ["#深夜"])
        #expect(stackB.smartRules.rules.contains(where: { $0.id == "rule.custom.night" }))

        // WebDAV encrypted upload -> fetch preview -> restore round-trip
        let davSource = try stackA.remotes.addSource(
            name: "Encrypted NAS",
            kind: .webdav,
            baseURL: URL(string: "https://nas.example.com")!,
            basePath: "/sync",
            username: "user",
            password: "dav-password"
        )
        let provider = try #require(stackA.remotes.webDAVProvider(forSourceId: davSource.sourceId))
        let uploadRes = try await WebDAVBackupSyncService.uploadEncryptedBackup(
            to: provider,
            password: "CloudPass#88",
            libraryStore: stackA.library,
            pluginManager: stackA.plugins,
            remoteLibraryManager: stackA.remotes,
            curationStore: stackA.curation,
            customThemeStore: stackA.theme,
            smartRuleStore: stackA.smartRules,
            lyricOffsetsDefaults: stackA.defaults,
            iterations: 2_000
        )
        #expect(uploadRes.isEncrypted)
        #expect(uploadRes.remotePath.hasSuffix(".xinranbackup"))

        let (_, preview) = try await WebDAVBackupSyncService.fetchEncryptedRemoteBackup(
            from: provider,
            password: "CloudPass#88"
        )
        #expect(preview.isEncrypted)
        #expect(preview.favoritesCount == 1)
        #expect(preview.playlistsCount == 1)
        #expect(preview.playHistoryCount == 1)
        #expect(preview.hasCustomTheme)
        #expect(preview.lyricOffsetsCount == 1)

        // CloudDriveBackupHelper local file save & list verification
        let exportDir = stackA.dir.appendingPathComponent("cloud-sim", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let savedFile = exportDir.appendingPathComponent(CloudDriveBackupHelper.suggestedFileName(encrypted: true))
        try encrypted.write(to: savedFile, options: .atomic)
        let listed = CloudDriveBackupHelper.listBackupFiles(in: exportDir)
        #expect(listed.count == 1)
        #expect(listed[0].isEncrypted == true)
        let readBack = try CloudDriveBackupHelper.readBackupFile(at: listed[0].url)
        #expect(readBack == encrypted)
    }

    // MARK: - Feature #7: Smart Duplicate Track Cleanup

    @Test("Feature #7: Duplicate detection groups normalized/fuzzy matches, enforces duration tolerance, and keeps highest quality (Hi-Res > FLAC > 320k > 128k)")
    @MainActor
    func duplicateDetectionAndQualitySelection() {
        let track128 = Track(
            id: "id-128",
            sourceId: "plugin.kw",
            sourceKind: .plugin,
            platformCode: .kw,
            title: "晴天 (128k)",
            artist: "周杰伦",
            duration: 269,
            rawPayload: ["quality": .string("128k")]
        )
        let track320 = Track(
            id: "id-320",
            sourceId: "plugin.wy",
            sourceKind: .plugin,
            platformCode: .wy,
            title: "晴天 (Remastered)",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 271,
            rawPayload: ["quality": .string("320k")]
        )
        let trackFLAC = Track(
            id: "id-flac",
            sourceId: "local.single",
            sourceKind: .local,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 269.5,
            rawPayload: ["fileExtension": .string("flac")]
        )
        let trackHiRes = Track(
            id: "id-hires",
            sourceId: "local.folder",
            sourceKind: .local,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 270,
            rawPayload: ["fileExtension": .string("flac"), "sampleRate": .number(96_000), "bitDepth": .number(24)]
        )
        // Different duration (45s snippet) must NOT cluster with full 270s song
        let trackIntro = Track(
            id: "id-intro",
            sourceId: "plugin.tx",
            sourceKind: .plugin,
            title: "晴天",
            artist: "周杰伦",
            duration: 45
        )
        // Fuzzy match with slight spelling difference on a longer English title
        let fuzzyA = Track(
            id: "fa",
            sourceId: "plugin.tx",
            sourceKind: .plugin,
            title: "Bohemian Rhapsody",
            artist: "Queen",
            duration: 354,
            rawPayload: ["quality": .string("320k")]
        )
        let fuzzyB = Track(
            id: "fb",
            sourceId: "local.single",
            sourceKind: .local,
            title: "Bohemian Rhapsodys",
            artist: "Queen",
            duration: 355,
            rawPayload: ["fileExtension": .string("flac")]
        )

        let clusters = LibraryDeduplicator.findDuplicateClusters(
            tracks: [track128, track320, trackFLAC, trackHiRes, trackIntro, fuzzyA, fuzzyB],
            durationTolerance: 8.0
        )

        #expect(clusters.count == 2)

        let qingtianCluster = clusters.first { $0.canonicalTitle.contains("晴天") }
        #expect(qingtianCluster != nil)
        #expect(qingtianCluster?.candidates.count == 4)
        #expect(qingtianCluster?.recommendedKeepId == "local.folder::id-hires")
        #expect(qingtianCluster?.candidates.map(\.qualityTier) == [.hiRes, .losslessFLAC, .lossy320k, .lossy128k])

        let queenCluster = clusters.first { $0.canonicalArtist == "Queen" }
        #expect(queenCluster != nil)
        #expect(queenCluster?.recommendedKeepId == "local.single::fb")

        let actions = LibraryDeduplicator.planKeepHighestQualityCleanup(clusters: clusters)
        #expect(actions.count == 2)

        var migratedPairs: [(String, String)] = []
        let summary = LibraryDeduplicator.applyCleanup(actions: actions) { old, new in
            migratedPairs.append((old.id, new.id))
            return 1
        }
        #expect(summary.clustersProcessed == 2)
        #expect(summary.tracksMergedOrRemoved == 4) // 3 from 晴天 + 1 from Queen
        #expect(migratedPairs.contains { $0.0 == "id-128" && $0.1 == "id-hires" })
        #expect(migratedPairs.contains { $0.0 == "fa" && $0.1 == "fb" })
    }

    @Test("Reference cleanup counts only persisted migrations and leaves local-only copies visible")
    @MainActor
    func duplicateCleanupCountsRealMigrations() throws {
        let stack = try makeBackupStack()
        defer { try? FileManager.default.removeItem(at: stack.dir) }
        let tracks = ["a", "b", "c"].map { Track(id: $0, sourceId: "local", sourceKind: .local, title: "回声", artist: "云桥") }
        let clusters = LibraryDeduplicator.scanLibrary(favorites: [], playlists: [], localTracks: tracks)
        let actions = LibraryDeduplicator.planKeepHighestQualityCleanup(clusters: clusters)
        let action = try #require(actions.first)
        let old = try #require(action.removeTracks.first)
        let empty = LibraryDeduplicator.applyCleanup(actions: actions) { stack.library.replaceTrack($0, with: $1) }
        #expect(empty.clustersProcessed == 0)
        #expect(empty.tracksMergedOrRemoved == 0)
        #expect(empty.referencesMigrated == 0)
        stack.library.toggleFavorite(old)
        _ = stack.library.importPlaylist(name: "列表", tracks: [old, action.keepTrack])
        let actual = LibraryDeduplicator.applyCleanup(actions: actions) { stack.library.replaceTrack($0, with: $1) }
        #expect(actual.clustersProcessed == 1)
        #expect(actual.tracksMergedOrRemoved == 1)
        #expect(actual.referencesMigrated == 2)
        let reloaded = LibraryStore(modelContext: ModelContext(stack.container))
        #expect(reloaded.favorites.map(\.id) == [action.keepTrack.id])
        #expect(reloaded.playlists.first?.decodedTracks().map(\.id) == [action.keepTrack.id])
        let again = LibraryDeduplicator.applyCleanup(actions: actions) { reloaded.replaceTrack($0, with: $1) }
        #expect(again.tracksMergedOrRemoved == 0)
    }

    // MARK: - Feature #8: Custom Tags & Rule-Based Smart Playlists

    @Test("Feature #8: Custom tags persist and composable AND/OR smart rules evaluate all fields accurately")
    @MainActor
    func customTagsAndSmartRuleEvaluation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchm-rules-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SmartRulePlaylistStore(directory: dir)
        #expect(!store.rules.isEmpty) // Built-in presets loaded

        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let t1 = Track(id: "1", sourceId: "local.single", sourceKind: .local, title: "夜曲", artist: "周杰伦", duration: 226, rawPayload: ["fileExtension": .string("flac")])
        let t2 = Track(id: "2", sourceId: "official::wy", sourceKind: .plugin, platformCode: .wy, title: "平凡之路", artist: "朴树", duration: 302, rawPayload: ["quality": .string("320k")])
        let t3 = Track(id: "3", sourceId: "official::tx", sourceKind: .plugin, platformCode: .tx, title: "稻香", artist: "周杰伦", duration: 223, rawPayload: ["quality": .string("128k")])

        #expect(store.addTag("深夜", to: t1))
        #expect(store.addTag("#通勤", to: t2))
        #expect(store.addTag("#深夜", to: t3))
        #expect(store.tags(for: t1) == ["#深夜"])

        // Reload from disk and verify persistence
        let reloaded = SmartRulePlaylistStore(directory: dir)
        #expect(reloaded.tags(for: t1) == ["#深夜"])
        #expect(reloaded.tracks(withTag: "深夜", in: [t1, t2, t3]).count == 2)

        let context = SmartRuleEvaluationContext(
            playCountByTrackKey: [
                "local.single::1": 12,
                "official::wy::2": 4,
                "official::tx::3": 1
            ],
            lastPlayedByTrackKey: [
                "local.single::1": now.addingTimeInterval(-2 * 86_400),
                "official::wy::2": now.addingTimeInterval(-40 * 86_400)
            ],
            favoriteTrackKeys: ["local.single::1", "official::wy::2"],
            tagsByTrackKey: reloaded.tagsByTrackKey,
            downloadedQualities: ["official::wy::2": .flac],
            now: now
        )

        // AND rule: format == lossless AND tag contains #深夜 AND playCount >= 5 -> only t1
        let andRule = SmartRulePlaylist(
            name: "深夜无损高频",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .format, op: .equals, value: "lossless"),
                SmartPlaylistCondition(field: .tag, op: .contains, value: "#深夜"),
                SmartPlaylistCondition(field: .playCount, op: .greaterThanOrEqual, value: "5"),
                SmartPlaylistCondition(field: .lastPlayedDaysAgo, op: .lessThanOrEqual, value: "7")
            ]
        )
        let andResult = SmartRuleEvaluator.evaluate(rule: andRule, tracks: [t1, t2, t3], context: context)
        #expect(andResult.map(\.id) == ["1"])

        // OR rule: platform == wy OR (artist contains 周杰伦) -> all 3, sorted by durationDesc -> t2 (302), t1 (226), t3 (223)
        let orRule = SmartRulePlaylist(
            name: "网易云或周杰伦",
            matchMode: .any,
            conditions: [
                SmartPlaylistCondition(field: .platform, op: .equals, value: "wy"),
                SmartPlaylistCondition(field: .artist, op: .contains, value: "周杰伦")
            ],
            sortOrder: .durationDesc
        )
        let orResult = SmartRuleEvaluator.evaluate(rule: orRule, tracks: [t1, t2, t3], context: context)
        #expect(orResult.map(\.id) == ["2", "1", "3"])

        // Duration + never/stale played check: lastPlayedDaysAgo >= 30 -> t2 (40 days ago) and t3 (never played)
        let staleRule = SmartRulePlaylist(
            name: "久未重温",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .lastPlayedDaysAgo, op: .greaterThanOrEqual, value: "30"),
                SmartPlaylistCondition(field: .duration, op: .lessThanOrEqual, value: "310")
            ],
            sortOrder: .titleAsc
        )
        let staleResult = SmartRuleEvaluator.evaluate(rule: staleRule, tracks: [t1, t2, t3], context: context)
        #expect(Set(staleResult.map(\.id)) == Set(["2", "3"]))
    }

    // MARK: - Feature #9: Offline Car/DAP Bundle Exporter (ZIP + M3U8 + LRC)

    @Test("ZIP refuses oversize classic fields rather than wrapping entry names")
    func offlineBundleRejectsOversizeName() {
        let excessive = ZIPArchiveEntry(path: String(repeating: "x", count: 65536), data: Data([1]))
        #expect(throws: ZIPArchiveError.self) { try PureSwiftZIPWriter.buildArchive(entries: [excessive]) }
    }

    @Test("Cancelled, empty and oversized exports leave no partial archives")
    func offlineBundleCleansUpFailures() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let track = Track(id: "t", sourceId: "local", sourceKind: .local, title: "Track", artist: "XR")
        let options = OfflineBundleOptions(bundleName: "Test")
        let session = try OfflineBundleExporter.Session(count: 2, options: options, outputDirectory: dir)
        try await session.append(.init(track: track, audioData: Data([1])))
        await session.cancel()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)

        let missing = dir.appendingPathComponent("missing.mp3")
        #expect(throws: OfflineBundleExportError.noExportableAudioFiles) {
            try OfflineBundleExporter.exportBundle(items: [.init(track: track, audioFileURL: missing)],
                                                  options: options, outputDirectory: dir)
        }
        let huge = dir.appendingPathComponent("oversize.wav")
        try Data().write(to: huge)
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(UInt32.max) + 1)
        try handle.close()
        #expect(throws: ZIPArchiveError.sizeLimit) {
            try OfflineBundleExporter.exportBundle(items: [.init(track: track, audioFileURL: huge)],
                                                  options: options, outputDirectory: dir)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["oversize.wav"])
    }

    @Test("Repeated file-backed exports keep earlier archives and exact file bytes")
    func offlineBundleFromDiskDoesNotOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("original.wav")
        var audio = Data(repeating: 48, count: 1_048_577)
        audio.append(contentsOf: [0, 1, 3, 255])
        try audio.write(to: source)
        let track = Track(id: "one", sourceId: "local", sourceKind: .local, title: "Test", artist: "XR")
        let instant = Date()
        func export() throws -> OfflineBundleExportResult {
            try OfflineBundleExporter.exportBundle(items: [.init(track: track, audioFileURL: source)],
                                                  options: .init(bundleName: "音乐"), outputDirectory: dir, now: instant)
        }
        let first = try export()
        try Data([42]).write(to: source)
        let second = try export()
        #expect(first.zipURL != second.zipURL)
        let files = try PureSwiftZIPWriter.inspectArchive(Data(contentsOf: first.zipURL))
        let encoded = try #require(files.first { $0.path.hasSuffix(".wav") })
        #expect(encoded.data.count == audio.count)
        #expect(encoded.data == audio)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 3)
    }

    @Test("Unnumbered long titles keep distinct audio, sidecars and playlist paths after truncation")
    func offlineBundleSharedLongPrefix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let prefix = String(repeating: "回声", count: 41)
        let items = (1...12).map { i in
            let track = Track(id: "\(i)", sourceId: "local", sourceKind: .local, title: prefix + "\(i)", artist: "测试")
            return OfflineBundleTrackInput(track: track, audioData: Data([UInt8(i)]), audioFileExtension: "wav", lrcText: "[00:01]第\(i)首")
        }
        let result = try OfflineBundleExporter.exportBundle(items: items, options: .init(bundleName: "车载", zeroPadTrackNumbers: false), outputDirectory: dir)
        let files = try PureSwiftZIPWriter.inspectArchive(Data(contentsOf: result.zipURL))
        let list = try #require(files.first { $0.path.hasSuffix(".m3u8") })
        let paths = String(decoding: list.data, as: UTF8.self).split(separator: "\n").filter { !$0.hasPrefix("#") }
        #expect(Set(paths).count == 12)
        for (index, path) in paths.enumerated() {
            let base = String(path.dropFirst("Tracks/".count).dropLast(4))
            #expect(base.count <= 72)
            #expect(files.first { $0.path == "车载/\(path)" }?.data == Data([UInt8(index + 1)]))
            #expect(files.first { $0.path == "车载/Tracks/\(base).lrc" }?.data == Data("[00:01]第\(index + 1)首".utf8))
        }
    }

    @Test("Feature #9: PureSwiftZIPWriter computes IEEE CRC32 and OfflineBundleExporter creates valid ZIP with M3U8, LRC, audio, and cover")
    func offlineBundleExportStructure() throws {
        // Verify standard IEEE 802.3 CRC32 test vector: crc32("123456789") == 0xCBF43926
        #expect(PureSwiftZIPWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)

        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchm-zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: outDir) }

        let track1 = Track(id: "s1", sourceId: "local", sourceKind: .local, title: "晴天:Live/2026", artist: "周杰伦", album: "叶惠美", duration: 269)
        let track2 = Track(id: "s2", sourceId: "local", sourceKind: .local, title: "稻香", artist: "周杰伦", album: "魔杰座", duration: 223)
        let trackMissing = Track(id: "s3", sourceId: "plugin.tx", sourceKind: .plugin, title: "未下载曲目", artist: "未知", duration: 200)

        let fakeFlacBytes = Data("fLaC\u{00}\u{00}\u{00}\u{22}FAKE_LOSSLESS_AUDIO".utf8)
        let fakeMP3Bytes = Data("ID3\u{03}\u{00}FAKE_MP3_AUDIO".utf8)
        let fakeCoverBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46])
        let lrc1 = "[00:00.00]作词：周杰伦\n[00:28.50]故事的小黄花\n"

        let result = try OfflineBundleExporter.exportBundle(
            items: [
                OfflineBundleTrackInput(
                    track: track1,
                    audioData: fakeFlacBytes,
                    audioFileExtension: "flac",
                    lrcText: lrc1,
                    coverData: fakeCoverBytes,
                    coverFileExtension: "jpg"
                ),
                OfflineBundleTrackInput(
                    track: track2,
                    audioData: fakeMP3Bytes,
                    audioFileExtension: "mp3",
                    lrcText: nil,
                    coverData: nil
                ),
                OfflineBundleTrackInput(track: trackMissing, audioData: nil)
            ],
            options: OfflineBundleOptions(
                bundleName: "车载/精选:U盘",
                includeLyrics: true,
                includeCoverArt: true,
                includeM3U8: true,
                zeroPadTrackNumbers: true
            ),
            outputDirectory: outDir
        )

        #expect(result.exportedAudioCount == 2)
        #expect(result.exportedLyricCount == 1)
        #expect(result.exportedCoverCount == 1)
        #expect(result.skippedTracks.count == 1)
        #expect(FileManager.default.fileExists(atPath: result.zipURL.path))

        let zipData = try Data(contentsOf: result.zipURL)
        // ZIP must start with Local File Header magic PK\x03\x04
        #expect(zipData.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))

        // Inspect archive and verify CRC32 + entry contents
        let entries = try PureSwiftZIPWriter.inspectArchive(zipData)
        let paths = entries.map(\.path)

        let m3uEntry = try #require(entries.first { $0.path.hasSuffix(".m3u8") })
        let m3uString = String(decoding: m3uEntry.data, as: UTF8.self)
        #expect(m3uString.hasPrefix("#EXTM3U\n"))
        #expect(m3uString.contains("#PLAYLIST:车载/精选:U盘"))
        #expect(m3uString.contains("#EXTINF:269,周杰伦 - 晴天:Live/2026"))
        #expect(m3uString.contains("Tracks/01 - 周杰伦 - 晴天 Live 2026.flac"))
        #expect(m3uString.contains("Tracks/02 - 周杰伦 - 稻香.mp3"))

        // Matching LRC right beside audio file
        let lrcEntry = try #require(entries.first { $0.path.hasSuffix("Tracks/01 - 周杰伦 - 晴天 Live 2026.lrc") })
        #expect(String(decoding: lrcEntry.data, as: UTF8.self).contains("故事的小黄花"))

        // Audio data byte-for-byte intact
        let flacEntry = try #require(entries.first { $0.path.hasSuffix(".flac") })
        #expect(flacEntry.data == fakeFlacBytes)

        // Root cover.jpg present
        #expect(paths.contains { $0.hasSuffix("/cover.jpg") })
    }

    // MARK: - Feature #10: Song Credits & Artist Discography Timeline

    @Test("Feature #10: Credit parser extracts 作词/作曲/编曲/制作人/混音 and timeline groups artist discography chronologically")
    func trackCreditsAndDiscographyTimeline() {
        let rawLRC = """
        [ti:晴天]
        [ar:周杰伦]
        [00:00.00]作词：方文山 / 作曲：周杰伦
        [00:01.00]编曲：钟兴民
        [00:02.00]制作人：杨峻荣、周杰伦
        [00:03.00]混音师：林哲民
        [00:04.00]Mastering: Tom Coyne
        [00:28.50]故事的小黄花 从出生那年就飘着
        """

        let track = Track(
            id: "jay-1",
            sourceId: "official::tx",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 269,
            rawPayload: [
                "releaseDate": .string("2003-07-31")
            ]
        )

        let credits = TrackCreditsAndTimelineService.parseCredits(fromRawLyric: rawLRC, track: track)
        #expect(credits.releaseYear == 2003)
        #expect(credits.releaseDateText == "2003-07-31")

        let byRole = Dictionary(uniqueKeysWithValues: credits.entries.map { ($0.role, $0.names) })
        #expect(byRole[.lyricist] == ["方文山"])
        #expect(byRole[.composer] == ["周杰伦"])
        #expect(byRole[.arranger] == ["钟兴民"])
        #expect(byRole[.producer] == ["杨峻荣", "周杰伦"])
        #expect(byRole[.mixing] == ["林哲民"])
        #expect(byRole[.mastering] == ["Tom Coyne"])

        // Compound 词曲 test
        let compound = TrackCreditsAndTimelineService.parseCredits(fromRawLyric: "[00:00.00]词曲：李荣浩\n")
        let compoundMap = Dictionary(uniqueKeysWithValues: compound.entries.map { ($0.role, $0.names) })
        #expect(compoundMap[.lyricist] == ["李荣浩"])
        #expect(compoundMap[.composer] == ["李荣浩"])

        // Artist discography timeline grouping & chronological order (newest first, unknown last)
        let pool: [Track] = [
            track,
            Track(id: "jay-2", sourceId: "official::tx", sourceKind: .plugin, title: "以父之名", artist: "周杰伦", album: "叶惠美", rawPayload: ["year": .number(2003)]),
            Track(id: "jay-3", sourceId: "official::wy", sourceKind: .plugin, title: "最伟大的作品", artist: "周杰伦", album: "最伟大的作品", rawPayload: ["publishTime": .number(1_657_843_200_000)]), // 2022-07-15 UTC
            Track(id: "jay-4", sourceId: "local", sourceKind: .local, title: "星晴", artist: "周杰伦", album: "Jay (2000)"),
            Track(id: "jay-5", sourceId: "local", sourceKind: .local, title: "未标年份Demo", artist: "周杰伦 / 费玉清", album: nil),
            Track(id: "other-1", sourceId: "official::wy", sourceKind: .plugin, title: "十年", artist: "陈奕迅", album: "黑白灰", rawPayload: ["year": .number(2003)])
        ]

        let timeline = TrackCreditsAndTimelineService.buildDiscographyTimeline(artistName: "周杰伦", tracks: pool)
        #expect(timeline.artistName == "周杰伦")
        #expect(timeline.totalTracks == 5)
        #expect(timeline.totalAlbums == 4)
        #expect(timeline.yearRangeText == "2000 — 2022")
        #expect(timeline.sections.map(\.year) == [2022, 2003, 2000, nil])

        let section2003 = timeline.sections.first { $0.year == 2003 }
        #expect(section2003?.albums.count == 1)
        #expect(section2003?.albums.first?.albumTitle == "叶惠美")
        #expect(section2003?.albums.first?.tracks.count == 2)
    }

    @Test("Blocked storage rolls back tag, curation and rule edits without publishing a revision")
    @MainActor func blockedTagStorage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1]).write(to: root)
        let track = Track(id: "1", sourceId: "local", sourceKind: .local, title: "Track", artist: "Artist")
        let store = SmartRulePlaylistStore(directory: root)
        let curation = TrackCurationStore(directory: root)
        let rules = store.rules
        #expect(!store.addTag("A", to: track))
        #expect(!curation.addTag("B", to: track))
        store.deleteRule(id: try #require(rules.first).id)
        #expect(store.rules == rules)
        #expect(store.revision == 0)
        #expect(curation.revision == 0)
        #expect(store.tags(for: track).isEmpty)
        #expect(curation.tags(for: track).isEmpty)
        try FileManager.default.removeItem(at: root)
        #expect(store.addTag("A", to: track))
        #expect(curation.addTag("B", to: track))
        #expect(SmartRulePlaylistStore(directory: root).tags(for: track) == ["#A"])
        #expect(TrackCurationStore(directory: root).tags(for: track) == ["B"])
    }

    @Test("An empty rule list survives restart, and unreadable JSON is preserved")
    @MainActor func protectRuleFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SmartRulePlaylistStore(directory: root)
        for rule in store.rules { store.deleteRule(id: rule.id) }
        #expect(SmartRulePlaylistStore(directory: root).rules.isEmpty)
        let data = Data("truncated".utf8)
        let path = root.appendingPathComponent("SmartRulePlaylists/smart_rules_v1.json")
        let curation = root.appendingPathComponent("curation.json")
        try data.write(to: path)
        try data.write(to: curation)
        let track = Track(id: "1", sourceId: "local", sourceKind: .local, title: "Track", artist: "Artist")
        #expect(!SmartRulePlaylistStore(directory: root).addTag("tag", to: track))
        #expect(!TrackCurationStore(directory: root).addTag("tag", to: track))
        #expect(try Data(contentsOf: path) == data)
        #expect(try Data(contentsOf: curation) == data)
    }
}
