import Foundation
import SwiftData
import Testing
@testable import MusicCore

private final class MapHTTPClient: HTTPBridgeClient, @unchecked Sendable {
    private let map: [String: String]
    init(_ map: [String: String]) { self.map = map }
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        let key = request.url.absoluteString
        guard let body = map[key] else {
            return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "not found")
        }
        return HTTPBridgeResponse(statusCode: 200, headers: [:], body: body)
    }
}

private func loadFixtureText(_ name: String, filePath: String = #filePath) throws -> String {
    let root = URL(fileURLWithPath: filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("shared/fixtures/\(name)"), encoding: .utf8)
}

@MainActor
private func makeInMemoryContainer() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    return try ModelContainer(
        for: InstalledPluginRecord.self,
        PluginSubscriptionRecord.self,
        FavoriteTrackRecord.self,
        PlayHistoryRecord.self,
        UserPlaylistRecord.self,
        PlaybackStateRecord.self,
        configurations: config
    )
}

@Suite("Storage & PluginManager")
struct StorageAndPluginManagerTests {
    @Test @MainActor func musicFreeAloneCanPlayAnOfficialSearchResult() async throws {
        let container = try makeInMemoryContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let client = MapHTTPClient([
            "https://u.y.qq.com/cgi-bin/musicu.fcg":
                #"{"req":{"data":{"body":{"song":{"list":[{"id":1001,"mid":"M1234","name":"Mock"}]}}}}}"#
        ])
        let manager = PluginManager(modelContext: container.mainContext, pluginsDirectory: dir,
                                    secretStore: InMemorySecretStore(), httpClient: client)
        let code = """
        module.exports = {
          platform: 'QQ音乐', version: '1.0.0', author: 'Test',
          async search() { return {isEnd: true, data: []}; },
          async getMediaSource(track, quality) {
            return {url: 'https://cdn.test/' + track.songmid + '-' + quality + '.mp3'};
          }
        };
        """
        let plugin = try await manager.importPlugin(code: code, sourceURL: nil)
        let provider = try #require(manager.officialFirstCatalogProviders().first)
        let results = try await provider.search(query: "Mock", page: 1, type: .music)
        let track = try #require(results.tracks.first)
        #expect(track.sourceId == "official::tx")
        #expect(manager.enabledMediaResolvers().isEmpty)
        let origin = try #require(manager.playbackProvider(forSourceId: track.sourceId))
        let media = try await PlaybackResolver().resolve(
            track: track, preferredQuality: .q320k, resolvers: manager.enabledMediaResolvers(), originProvider: origin
        )
        #expect(media.url.lastPathComponent == "M1234-standard.mp3")
        #expect(media.resolverId == plugin.pluginId)
        try await manager.setEnabled(false, forPluginId: plugin.pluginId)
        let disabled = try #require(manager.playbackProvider(forSourceId: track.sourceId))
        #expect(!disabled.capabilities.contains(.resolveMedia))
    }

    @Test @MainActor func disabledCR3ProvidersStayOutOfDiscoveryAndExternalPlayback() async throws {
        let container = try makeInMemoryContainer()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = PluginManager(modelContext: container.mainContext, pluginsDirectory: dir,
                                    secretStore: InMemorySecretStore(), httpClient: MapHTTPClient([:]))
        let code = """
        exports.manifest = { manifestVersion: 3, id: 'demo.toggles', name: 'Toggles', version: '1.0.0',
          contributes: { providers: [{id:'tx'}, {id:'qq'}, {id:'wy'}] } };
        exports.activate = function(ctx) {
          for (const id of ['tx', 'qq', 'wy']) {
            const tracks = { async resolve() { return {ok:true, url:'https://cdn.test/' + id + '.mp3'}; } };
            if (id !== 'wy') tracks.search = async function() { return {items:[]}; };
            ctx.providers.register(id, {tracks});
          }
        };
        """
        let record = try await manager.importPlugin(code: code, sourceURL: nil)
        let pluginId = record.pluginId
        let sourceId = "\(pluginId)::tx"
        let track = Track(id: "1", sourceId: "official::tx", sourceKind: .plugin, platformCode: .tx, title: "Song", artist: "")
        func resolve() async -> String? {
            let result = try? await PlaybackResolver().resolve(
                track: track, preferredQuality: .q320k, resolvers: manager.enabledMediaResolvers(),
                originProvider: manager.catalogProvider(forPluginId: track.sourceId)
            )
            return result?.url.lastPathComponent
        }
        #expect(await resolve() == "tx.mp3")
        let official = try #require(manager.playbackProvider(forSourceId: track.sourceId))
        #expect(!official.capabilities.contains(.resolveMedia)) // Already handled by the CR3 external resolver.
        manager.moveCR3SubProvider(pluginId: pluginId, fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(await resolve() == "qq.mp3")
        manager.setCR3SubProviderEnabled(pluginId: pluginId, providerId: "tx", isEnabled: false)
        #expect(manager.catalogProviders(forPlatform: .tx, preferredSourceId: sourceId).map(\.sourceId) == ["\(pluginId)::qq"])
        #expect(manager.catalogProvider(forPluginId: pluginId)?.sourceId == "\(pluginId)::qq")
        #expect(await resolve() == "qq.mp3")
        manager.setCR3SubProviderEnabled(pluginId: pluginId, providerId: "qq", isEnabled: false)
        #expect(manager.catalogProvider(forPluginId: pluginId) == nil)
        #expect(manager.catalogProvider(forPluginId: sourceId) == nil)
        #expect(manager.activePlatforms() == [.wy])
        #expect(await resolve() == nil)
        let saved = Track(id: "1", sourceId: sourceId, sourceKind: .plugin, platformCode: .tx, title: "Song", artist: "")
        let origin = try #require(manager.playbackProvider(forSourceId: sourceId))
        let media = try await origin.resolveMedia(track: saved, quality: .q320k)
        #expect(media.url.lastPathComponent == "tx.mp3")
        let resolver = try #require(manager.enabledMediaResolvers().first)
        await #expect(throws: PluginError.unsupportedCapability) {
            try await resolver.resolveURL(platform: .tx, track: track, quality: .q320k)
        }
        manager.setCR3SubProviderEnabled(pluginId: pluginId, providerId: "tx", isEnabled: true)
        #expect(await resolve() == "tx.mp3")
    }

    @Test @MainActor func importsMusicFreeLXAndQTPluginsAndRejectsBrokenOrCR3Atomically() async throws {
        let container = try makeInMemoryContainer()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secrets = InMemorySecretStore()
        let client = MapHTTPClient([:])
        let manager = PluginManager(
            modelContext: container.mainContext,
            pluginsDirectory: tempDir,
            secretStore: secrets,
            httpClient: client
        )

        let mfRec = try await manager.importPlugin(code: try loadFixtureText("mock-musicfree.js"), sourceURL: nil)
        let lxRec = try await manager.importPlugin(code: try loadFixtureText("mock-lx.js"), sourceURL: nil)
        let qtRec = try await manager.importPlugin(code: try loadFixtureText("mock-qt.js"), sourceURL: nil)

        #expect(mfRec.protocolKind == .musicFree)
        #expect(lxRec.protocolKind == .lxMusic)
        #expect(qtRec.protocolKind == .qtPlugin)
        #expect(manager.enabledCatalogProviders().count == 1)
        #expect(manager.enabledMediaResolvers().count == 2)

        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(filesBefore.count == 3)

        // Broken JS rejected atomically
        do {
            _ = try await manager.importPlugin(code: "module.exports = { invalid syntax (((", sourceURL: nil)
            Issue.record("Expected syntax error to throw")
        } catch {}

        // Incomplete CR3 stub (missing activate) rejected atomically
        let cr3Stub = try loadFixtureText("mock-cr3.js")
        do {
            _ = try await manager.importPlugin(code: cr3Stub, sourceURL: nil)
            Issue.record("Expected incomplete CR3 stub to throw")
        } catch let err as PluginError {
            // 缺少 activate 属于运行时执行校验失败（bootstrap-cr3.js 的 finish 回调），
            // 而非语法/格式无效，因此期望 executionFailed。
            if case .executionFailed = err {
                // expected
            } else {
                Issue.record("Unexpected PluginError for incomplete CR3 stub: \(err)")
            }
        }

        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        #expect(filesAfter.count == 3)
        #expect(manager.installedPlugins.count == 3)

        // Complete CR3 plugin imports and exposes catalog providers + resolver
        let validCR3 = """
        "use strict";
        exports.manifest = {
          manifestVersion: 3,
          id: "demo.cr3.plugin",
          name: "DemoCR3",
          version: "1.0.0",
          contributes: {
            providers: [
              { id: "tx", name: "QQ音乐" },
              { id: "wy", name: "网易云音乐" }
            ]
          }
        };
        exports.activate = function (ctx) {
          ctx.providers.register("tx", {
            tracks: {
              async search(req) {
                return { items: [{ ref: { pluginId: "demo.cr3.plugin", providerId: "tx", kind: "track", id: "tx_1" }, title: req.query, metadata: { artists: ["周杰伦"], durationMs: 240000 } }] };
              },
              async resolve(ref) {
                return { ok: true, url: "https://cdn.cr3.test/" + ref.id + ".flac" };
              }
            }
          });
          ctx.providers.register("wy", {
            tracks: {
              async search(req) {
                return { items: [] };
              }
            }
          });
        };
        """
        let cr3Rec = try await manager.importPlugin(code: validCR3, sourceURL: nil)
        #expect(cr3Rec.protocolKind == .cr3)
        #expect(cr3Rec.name == "DemoCR3")
        #expect(manager.enabledCatalogProviders().count == 3)
        #expect(manager.enabledMediaResolvers().count == 3)
        let txProvider = manager.catalogProvider(forPluginId: "\(cr3Rec.pluginId)::tx")
        #expect(txProvider != nil)
        let searchPage = try await txProvider!.search(query: "晴天", page: 1, type: .music)
        #expect(searchPage.tracks.count == 1)
        #expect(searchPage.tracks[0].title == "晴天")

        // Dedicated LX/QT resolvers take precedence before CR3 fallback resolvers
        let resolverIds = manager.enabledMediaResolvers().map(\.resolverId)
        #expect(resolverIds == [lxRec.pluginId, qtRec.pluginId, cr3Rec.pluginId])

        // Sub-provider ordering & toggle persistence
        let initialSubs = manager.cr3SubProviders(forPluginId: cr3Rec.pluginId)
        #expect(initialSubs.map(\.id) == ["tx", "wy"])
        manager.moveCR3SubProvider(pluginId: cr3Rec.pluginId, fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(manager.cr3SubProviders(forPluginId: cr3Rec.pluginId).map(\.id) == ["wy", "tx"])

        manager.setCR3SubProviderEnabled(pluginId: cr3Rec.pluginId, providerId: "wy", isEnabled: false)
        #expect(manager.enabledCatalogProviders().count == 2) // 1 MusicFree + 1 enabled CR3 (tx)
        // Direct lookup by sourceId still works for already-saved favorites/playlists
        #expect(manager.playbackProvider(forSourceId: "\(cr3Rec.pluginId)::wy") != nil)
    }

    @Test @MainActor func importsSubscriptionJSONBatch() async throws {
        let container = try makeInMemoryContainer()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mfCode = try loadFixtureText("mock-musicfree.js")
        let subJSON = #"{"plugins":[{"name":"QQ","url":"https://sub.test/mf.js","version":"1.0.0"}]}"#
        let client = MapHTTPClient([
            "https://sub.test/plugins.json": subJSON,
            "https://sub.test/mf.js": mfCode
        ])

        let manager = PluginManager(
            modelContext: container.mainContext,
            pluginsDirectory: tempDir,
            secretStore: InMemorySecretStore(),
            httpClient: client
        )

        let imported = try await manager.importFromURL(URL(string: "https://sub.test/plugins.json")!)
        #expect(imported.count == 1)
        #expect(imported[0].protocolKind == .musicFree)
        #expect(manager.enabledCatalogProviders().count == 1)
    }

    @Test @MainActor func storesUserVariablesInSecretStoreOnly() async throws {
        let container = try makeInMemoryContainer()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("plugins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secrets = InMemorySecretStore()
        let manager = PluginManager(
            modelContext: container.mainContext,
            pluginsDirectory: tempDir,
            secretStore: secrets,
            httpClient: MapHTTPClient([:])
        )
        let rec = try await manager.importPlugin(code: try loadFixtureText("mock-musicfree.js"), sourceURL: nil)
        try manager.setUserVariable(pluginId: rec.pluginId, key: "apiToken", value: "SUPER_SECRET_VALUE")

        let loaded = manager.userVariables(forPluginId: rec.pluginId)
        #expect(loaded["apiToken"] == "SUPER_SECRET_VALUE")
        #expect(try secrets.get(forKey: "plugin.\(rec.pluginId).apiToken") == "SUPER_SECRET_VALUE")
        #expect(!rec.userVariablesSpecJSON.contains("SUPER_SECRET_VALUE"))
    }

    @Test(arguments: [true, false])
    @MainActor func decodedTracksFollowPayloadChangesAndRollbackWithoutDirtyingRecords(inMemory: Bool) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = inMemory ? ModelConfiguration(isStoredInMemoryOnly: true)
                              : ModelConfiguration(url: dir.appendingPathComponent("rollback.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: UserPlaylistRecord.self, DownloadedTrackRecord.self,
                                           configurations: config)
        // Seed through a separate context so rollback exercises fetched records, not pending inserts.
        let seed = ModelContext(container)
        let a = Track(id: "1", sourceId: "test", sourceKind: .plugin, title: "A", artist: "Singer")
        let b = Track(id: "1", sourceId: "test", sourceKind: .plugin, title: "B", artist: "Singer")
        let encoder = JSONEncoder()
        let tracksData = try encoder.encode([a])
        let trackData = try encoder.encode(a)
        seed.insert(UserPlaylistRecord(name: "List", tracksJSON: tracksData))
        seed.insert(DownloadedTrackRecord(trackKey: "test::1", trackJSON: trackData,
                                          fileName: "1.mp3", quality: .q320k, byteSize: 1))
        try seed.save()
        let context = ModelContext(container)
        let playlist = try #require(context.fetch(FetchDescriptor<UserPlaylistRecord>()).first)
        let download = try #require(context.fetch(FetchDescriptor<DownloadedTrackRecord>()).first)
        for _ in 0..<2 {
            #expect(playlist.decodedTracks() == [a])
            #expect(download.decodedTrack() == a)
        }
        #expect(!context.hasChanges)
        playlist.tracksJSON = try encoder.encode([b])
        download.trackJSON = try encoder.encode(b)
        #expect(playlist.decodedTracks() == [b])
        #expect(download.decodedTrack() == b)
        playlist.tracksJSON = Data()
        download.trackJSON = Data()
        #expect(playlist.decodedTracks().isEmpty)
        #expect(download.decodedTrack() == nil)
        context.processPendingChanges()
        #expect(context.hasChanges)
        context.rollbackTrackChanges()
        #expect(!context.hasChanges)
        #expect(playlist.tracksJSON == tracksData)
        #expect(download.trackJSON == trackData)
        #expect(playlist.decodedTracks() == [a])
        #expect(download.decodedTrack() == a)
        #expect(!context.hasChanges)
        let reader = ModelContext(container)
        let savedPlaylist = try #require(reader.fetch(FetchDescriptor<UserPlaylistRecord>()).first)
        let savedDownload = try #require(reader.fetch(FetchDescriptor<DownloadedTrackRecord>()).first)
        #expect(savedPlaylist.tracksJSON == tracksData)
        #expect(savedDownload.trackJSON == trackData)
        #expect(savedPlaylist.decodedTracks() == [a])
        #expect(savedDownload.decodedTrack() == a)
        #expect(!reader.hasChanges)
    }

    @Test @MainActor func trackMigrationRollbackRestoresHistoryAndDiscardsPendingInsertsAndDeletes() throws {
        let container = try ModelContainer(for: PlayHistoryRecord.self, DailyListenRecord.self, FavoriteTrackRecord.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let seed = ModelContext(container)
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let bytes = Data("original".utf8)
        seed.insert(PlayHistoryRecord(trackKey: "a", trackJSON: bytes, playedAt: stamp, playCount: 2, totalListenSeconds: 12))
        seed.insert(DailyListenRecord(bucketKey: "day|a", dayStart: stamp, trackKey: "a", trackJSON: bytes,
                                      playCount: 2, listenSeconds: 12))
        seed.insert(FavoriteTrackRecord(trackKey: "a", trackJSON: bytes))
        try seed.save()
        let context = ModelContext(container)
        let history = try #require(context.fetch(FetchDescriptor<PlayHistoryRecord>()).first)
        let daily = try #require(context.fetch(FetchDescriptor<DailyListenRecord>()).first)
        let favorite = try #require(context.fetch(FetchDescriptor<FavoriteTrackRecord>()).first)
        history.playCount = 7
        history.playedAt = Date()
        history.totalListenSeconds = 98
        history.trackJSON = Data()
        daily.playCount = 7
        daily.listenSeconds = 98
        daily.trackJSON = Data()
        context.delete(favorite)
        context.insert(FavoriteTrackRecord(trackKey: "b", trackJSON: Data()))
        context.rollbackTrackChanges()
        #expect(!context.hasChanges)
        #expect(history.trackJSON == bytes)
        #expect(history.playedAt == stamp)
        #expect(history.playCount == 2)
        #expect(history.totalListenSeconds == 12)
        #expect(daily.trackJSON == bytes)
        #expect(daily.playCount == 2)
        #expect(daily.listenSeconds == 12)
        let reader = ModelContext(container)
        #expect(try reader.fetch(FetchDescriptor<FavoriteTrackRecord>()).map(\.trackKey) == ["a"])
        #expect(try reader.fetch(FetchDescriptor<PlayHistoryRecord>()).first?.trackJSON == bytes)
        #expect(try reader.fetch(FetchDescriptor<DailyListenRecord>()).first?.trackJSON == bytes)
    }

    @Test @MainActor func playbackCheckpointsSkipDuplicatesAndRefreshEditedQueues() throws {
        let container = try makeInMemoryContainer()
        let store = LibraryStore(modelContext: container.mainContext)
        let first = Track(id: "1", sourceId: "a", sourceKind: .plugin, title: "Old", artist: "A")
        let second = Track(id: "1", sourceId: "b", sourceKind: .plugin, title: "Other", artist: "B")
        let edited = Track(id: "1", sourceId: "a", sourceKind: .plugin, title: "New", artist: "A",
                           rawPayload: ["token": .string("discard"), "songmid": .string("keep")])
        func save(_ tracks: [Track], index: Int?, time: Double) {
            store.savePlaybackSnapshot(PlaybackSnapshot(queue: tracks, currentIndex: index, playMode: .loopAll,
                                                       positionSeconds: time, preferredQuality: .flac))
        }

        let queue = [first, second]
        save(queue, index: 0, time: 0)
        let record = try #require(container.mainContext.fetch(FetchDescriptor<PlaybackStateRecord>()).first)
        let firstWrite = record.updatedAt
        save(queue, index: 0, time: 0)
        #expect(record.updatedAt == firstWrite)
        save(queue, index: 1, time: 5.25)
        #expect(store.loadPlaybackSnapshot()?.currentIndex == 1)
        #expect(store.loadPlaybackSnapshot()?.positionSeconds == 5.25)
        save([edited, second], index: 1, time: 5.25)
        #expect(store.loadPlaybackSnapshot()?.queue == [edited.sanitizedForPersistence(), second])
        save([second, edited], index: 1, time: 10)
        let reopened = LibraryStore(modelContext: ModelContext(container))
        #expect(reopened.loadPlaybackSnapshot()?.queue == [second, edited.sanitizedForPersistence()])
        save([], index: nil, time: 0)
        #expect(store.loadPlaybackSnapshot()?.queue.isEmpty == true)
    }

    @Test @MainActor func invalidTracksNeverBecomeEmptyPlaylistsOrPartialFavorites() throws {
        let container = try makeInMemoryContainer()
        let store = LibraryStore(modelContext: container.mainContext)
        let good = Track(id: "1", sourceId: "local", sourceKind: .local, title: "One", artist: "Artist")
        let bad = Track(id: "2", sourceId: "local", sourceKind: .local, title: "Two", artist: "Artist", duration: .nan)
        #expect(store.importPlaylist(name: "Incomplete", tracks: [good, bad]) == nil)
        #expect(store.lastWriteError != nil)
        #expect(store.playlists.isEmpty)
        #expect(store.addFavoritesBatch([good, bad]) == 0)
        #expect(store.favorites.isEmpty)
        let row = UserPlaylistRecord(name: "Original", tracksJSON: Data("malformed".utf8))
        container.mainContext.insert(row)
        try container.mainContext.save()
        store.reload()
        #expect(!store.addTrack(good, toPlaylist: row.playlistId))
        #expect(store.lastWriteError != nil)
        #expect(row.tracksJSON == Data("malformed".utf8))
        #expect(!container.mainContext.hasChanges)
    }

    @Test @MainActor func favoritesAndPlaylistsCRUDAndPlaybackSnapshot() throws {
        let container = try makeInMemoryContainer()
        let store = LibraryStore(modelContext: container.mainContext)

        let track1 = Track(id: "t1", sourceId: "mf", sourceKind: .plugin, platformCode: .tx, title: "Song 1", artist: "A")
        let track2 = Track(id: "t2", sourceId: "mf", sourceKind: .plugin, platformCode: .wy, title: "Song 2", artist: "B")

        #expect(store.isFavorite(track1) == false)
        store.toggleFavorite(track1)
        #expect(store.isFavorite(track1) == true)
        #expect(store.favorites.count == 1)
        store.toggleFavorite(track1)
        #expect(store.isFavorite(track1) == false)

        let pl = try #require(store.createPlaylist(name: "通勤歌单"))
        store.addTrack(track1, toPlaylist: pl.playlistId)
        store.addTrack(track2, toPlaylist: pl.playlistId)
        #expect(store.playlists.first?.decodedTracks().map(\.id) == ["t1", "t2"])

        store.removeTrack(at: 0, fromPlaylist: pl.playlistId)
        #expect(store.playlists.first?.decodedTracks().map(\.id) == ["t2"])

        store.deletePlaylist(id: pl.playlistId)
        #expect(store.playlists.isEmpty)

        let snap = PlaybackSnapshot(
            queue: [track1, track2],
            currentIndex: 1,
            playMode: .loopAll,
            positionSeconds: 18.5,
            preferredQuality: .flac
        )
        store.savePlaybackSnapshot(snap)
        let loaded = store.loadPlaybackSnapshot()
        #expect(loaded == snap)
    }
}
