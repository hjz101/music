import Foundation
import SwiftData
import Testing
@testable import MusicCore

@Suite("Batch AA: CRDT Incremental Cloud Sync Engine")
struct BatchAA_IncrementalSyncTests {
    // MARK: - Mock HTTP Transport

    private final class MockSyncHTTPClient: HTTPBridgeClient, @unchecked Sendable {
        struct RecordedRequest: Sendable {
            let method: String
            let url: URL
            let headers: [String: String]
            let body: Data?
        }

        private let lock = NSLock()
        private var _requests: [RecordedRequest] = []
        private var storage: [String: (data: Data, contentType: String)] = [:]
        var mkcolStatusCode: Int = 201
        var requiredBearerToken: String?
        var onGet: (@Sendable (URL) async -> Void)?

        var requests: [RecordedRequest] {
            lock.withLock { _requests }
        }

        func storedData(forPath path: String) -> Data? {
            lock.withLock { storage[path]?.data }
        }

        func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
            if request.method == "GET", let hook = lock.withLock({ onGet }) {
                await hook(request.url)
            }
            return lock.withLock {
                _requests.append(RecordedRequest(
                    method: request.method,
                    url: request.url,
                    headers: request.headers,
                    body: request.body
                ))

                if let requiredBearerToken {
                    let expected = "Bearer \(requiredBearerToken)"
                    if request.headers["Authorization"] != expected {
                        return HTTPBridgeResponse(statusCode: 401, headers: [:], body: "{\"error\":\"unauthorized\"}")
                    }
                }

                let path = request.url.path
                switch request.method {
                case "MKCOL":
                    return HTTPBridgeResponse(statusCode: mkcolStatusCode, headers: [:], body: "")
                case "PUT":
                    let ct = request.headers["Content-Type"] ?? "application/json; charset=utf-8"
                    storage[path] = (request.body ?? Data(), ct)
                    return HTTPBridgeResponse(statusCode: 201, headers: [:], body: "{\"ok\":true}")
                case "GET":
                    guard let existing = storage[path] else {
                        return HTTPBridgeResponse(statusCode: 404, headers: [:], body: "{\"error\":\"not_found\"}")
                    }
                    return HTTPBridgeResponse(
                        statusCode: 200,
                        headers: ["Content-Type": existing.contentType],
                        bodyData: existing.data
                    )
                default:
                    return HTTPBridgeResponse(statusCode: 405, headers: [:], body: "")
                }
            }
        }
    }

    private func makeTrack(_ id: String, title: String, artist: String = "周杰伦") -> Track {
        Track(
            id: id,
            sourceId: "mf-qq",
            sourceKind: .plugin,
            platformCode: .tx,
            title: title,
            artist: artist
        )
    }

    @MainActor
    private func makeIsolatedStore(
        httpClient: MockSyncHTTPClient,
        kdfIterations: UInt32 = 1_000
    ) throws -> (ModelContainer, LibraryStore, CustomThemeStore, PlaylistFolderStore, InMemorySecretStore, IncrementalCloudSyncStore, UserDefaults) {
        let schema = Schema([
            InstalledPluginRecord.self,
            PluginSubscriptionRecord.self,
            FavoriteTrackRecord.self,
            PlayHistoryRecord.self,
            UserPlaylistRecord.self,
            PlaybackStateRecord.self,
            DownloadedTrackRecord.self,
            LocalTrackRecord.self,
            LocalFolderRecord.self,
            RemoteSourceRecord.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(container)
        let libraryStore = LibraryStore(modelContext: context)

        let suiteName = "com.hjz101.music.tests.batchAA.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("batchAA-\(UUID().uuidString)", isDirectory: true)
        let themeStore = CustomThemeStore(defaults: defaults, directory: tempDir)
        let folderStore = PlaylistFolderStore(storageURL: tempDir.appendingPathComponent("folders.json"))
        let secretStore = InMemorySecretStore()
        let syncClient = IncrementalCloudSyncClient(httpClient: httpClient, kdfIterations: kdfIterations)
        let syncStore = IncrementalCloudSyncStore(
            defaults: defaults,
            storageURL: tempDir.appendingPathComponent("crdt_state.json"),
            secretStore: secretStore,
            client: syncClient
        )
        return (container, libraryStore, themeStore, folderStore, secretStore, syncStore, defaults)
    }

    @Test @MainActor func clampedSyncIntervalPersistsAcrossRelaunch() throws {
        let (_, _, _, _, _, store, defaults) = try makeIsolatedStore(httpClient: MockSyncHTTPClient())
        let key = "com.hjz101.music.incrementalSync.syncIntervalMinutes"
        store.syncIntervalMinutes = 0
        #expect(store.syncIntervalMinutes == 1)
        #expect(defaults.integer(forKey: key) == 1)
        store.syncIntervalMinutes = 121
        #expect(store.syncIntervalMinutes == 120)
        #expect(defaults.integer(forKey: key) == 120)
    }

    @Test @MainActor func automaticSyncAwaitsIntervalAndStopsOnConfigurationChange() async throws {
        let client = MockSyncHTTPClient()
        let (_, _, _, _, _, store, defaults) = try makeIsolatedStore(httpClient: client)
        store.autoSyncEnabled = true
        #expect(!store.canSyncAutomatically(remoteLibraryManager: nil))
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: true) { Issue.record("No source selected") }
        try connect(store)
        store.encryptionEnabled = true
        #expect(!store.canSyncAutomatically(remoteLibraryManager: nil))
        try store.saveEncryptionPassphrase("fixture")
        #expect(store.canSyncAutomatically(remoteLibraryManager: nil))
        store.syncIntervalMinutes = 1
        var current = Date(timeIntervalSince1970: 1_800_000_000)
        var dates = [Date]()
        var delays = [Double]()
        var notifications = 0
        store.onAutomaticSyncSettingsChanged = { notifications += 1 }
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: true, now: { current }, wait: { delay in
            delays.append(delay)
            current.addTimeInterval(delay)
            if delays.count == 2 { store.syncIntervalMinutes = 15 }
        }) {
            dates.append(current)
            _ = try await store.syncNow(lyricOffsetsDefaults: defaults, now: current)
        }
        #expect(delays == [60, 60])
        #expect(dates.count == 2)
        #expect(notifications == 1)
        #expect(client.requests.filter { $0.method == "PUT" && $0.url.path == "/v1/sync/state" }.count == 2)
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false, now: { current }) {
            Issue.record("Foreground and system refresh must not double-submit")
        }
        current.addTimeInterval(840)
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false, now: { current }) {
            dates.append(current)
        }
        #expect(dates.count == 3)
        store.autoSyncEnabled = false
        #expect(notifications == 2)
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false) { Issue.record("Disabled") }
    }

    @Test @MainActor func automaticSyncCancellationAndFailureDoNotLoopOrOverlap() async throws {
        let (_, _, _, _, _, store, _) = try makeIsolatedStore(httpClient: MockSyncHTTPClient())
        try connect(store)
        store.autoSyncEnabled = true
        var runs = 0
        var waited = 0.0
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: true, wait: { delay in
            waited = delay
            throw CancellationError()
        }) {
            runs += 1
            await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false) { Issue.record("Overlap") }
            throw URLError(.timedOut)
        }
        #expect(runs == 1)
        #expect(waited > 295 && waited <= 300)
        #expect(store.lastError != nil)
        let expired = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false,
                                         now: { Date().addingTimeInterval(9999) }) { Issue.record("Expired") }
        }
        await expired.value
    }

    @Test @MainActor func missingSelectedWebDAVDoesNotSwitchToUnrelatedSource() async throws {
        let client = MockSyncHTTPClient()
        let (container, _, _, _, secrets, store, _) = try makeIsolatedStore(httpClient: client)
        let manager = RemoteLibraryManager(modelContext: container.mainContext, secretStore: secrets, httpClient: client)
        let record = try manager.addSource(name: "B", kind: .webdav, baseURL: URL(string: "https://mock.invalid")!)
        store.webdavSourceId = "removed-A"
        store.autoSyncEnabled = true
        #expect(!store.canSyncAutomatically(remoteLibraryManager: manager))
        await #expect(throws: IncrementalSyncError.webDAVSourceNotConfigured) {
            _ = try await store.syncNow(remoteLibraryManager: manager)
        }
        #expect(client.requests.isEmpty)
        store.webdavSourceId = record.sourceId
        #expect(store.canSyncAutomatically(remoteLibraryManager: manager))
    }

    // MARK: - CRDT Algebraic Laws

    @Test("CRDT merge is commutative, associative, and idempotent including equal-timestamp tie-breaking")
    func crdtAlgebraicLaws() {
        let t1 = makeTrack("1", title: "晴天")
        let t2 = makeTrack("2", title: "七里香")
        let t3 = makeTrack("3", title: "稻香")
        let sameTime = Date(timeIntervalSince1970: 1_700_000_000)

        let stateA = IncrementalSyncState(
            schemaVersion: 1,
            lastSyncedAt: sameTime,
            deviceId: "device-A",
            deviceName: "iPhone",
            livePlayback: LivePlaybackHandoffState(
                deviceId: "device-A",
                deviceName: "iPhone",
                track: t1,
                positionSeconds: 42,
                isPlaying: true,
                updatedAt: sameTime
            ),
            favorites: [
                "mf-qq::1": LWWFavoriteEntry(trackKey: "mf-qq::1", track: t1, isDeleted: false, updatedAt: sameTime, updatedByDeviceId: "device-A"),
                "mf-qq::2": LWWFavoriteEntry(trackKey: "mf-qq::2", track: t2, isDeleted: false, updatedAt: sameTime.addingTimeInterval(-10), updatedByDeviceId: "device-A")
            ],
            playlists: [
                "pl-1": LWWPlaylistEntry(playlistId: "pl-1", name: "A 歌单", tracks: [t1], isDeleted: false, updatedAt: sameTime, updatedByDeviceId: "device-A")
            ],
            settings: [
                IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"): LWWKeyValueEntry(
                    key: IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"),
                    value: "0.500",
                    isDeleted: false,
                    updatedAt: sameTime,
                    updatedByDeviceId: "device-A"
                )
            ]
        )

        let stateB = IncrementalSyncState(
            schemaVersion: 1,
            lastSyncedAt: sameTime.addingTimeInterval(5),
            deviceId: "device-B",
            deviceName: "Mac",
            livePlayback: LivePlaybackHandoffState(
                deviceId: "device-B",
                deviceName: "Mac",
                track: t2,
                positionSeconds: 88,
                isPlaying: true,
                updatedAt: sameTime
            ),
            favorites: [
                "mf-qq::1": LWWFavoriteEntry(trackKey: "mf-qq::1", track: nil, isDeleted: true, updatedAt: sameTime, updatedByDeviceId: "device-B"),
                "mf-qq::3": LWWFavoriteEntry(trackKey: "mf-qq::3", track: t3, isDeleted: false, updatedAt: sameTime.addingTimeInterval(5), updatedByDeviceId: "device-B")
            ],
            playlists: [
                "pl-1": LWWPlaylistEntry(playlistId: "pl-1", name: "B 歌单", tracks: [t1, t2], isDeleted: false, updatedAt: sameTime, updatedByDeviceId: "device-B")
            ],
            settings: [
                IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"): LWWKeyValueEntry(
                    key: IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"),
                    value: "-0.750",
                    isDeleted: false,
                    updatedAt: sameTime,
                    updatedByDeviceId: "device-B"
                )
            ]
        )

        let stateC = IncrementalSyncState(
            schemaVersion: 1,
            lastSyncedAt: sameTime.addingTimeInterval(10),
            deviceId: "device-C",
            deviceName: "iPad",
            livePlayback: nil,
            favorites: [
                "mf-qq::2": LWWFavoriteEntry(trackKey: "mf-qq::2", track: nil, isDeleted: true, updatedAt: sameTime.addingTimeInterval(2), updatedByDeviceId: "device-C")
            ],
            playlists: [:],
            settings: [
                IncrementalSyncSettingKey.customThemeShareCode: LWWKeyValueEntry(
                    key: IncrementalSyncSettingKey.customThemeShareCode,
                    value: "XINRAN-THEME:abc",
                    isDeleted: false,
                    updatedAt: sameTime.addingTimeInterval(3),
                    updatedByDeviceId: "device-C"
                )
            ]
        )

        // Commutativity: merge(A, B) vs merge(B, A)
        let ab = IncrementalSyncMerger.merge(local: stateA, remote: stateB).merged
        let ba = IncrementalSyncMerger.merge(local: stateB, remote: stateA).merged
        #expect(ab.favorites == ba.favorites)
        #expect(ab.playlists == ba.playlists)
        #expect(ab.settings == ba.settings)
        #expect(ab.livePlayback == ba.livePlayback)
        #expect(ab.lastSyncedAt == ba.lastSyncedAt)
        // device-B > device-A breaks equal-timestamp ties deterministically
        #expect(ab.favorites["mf-qq::1"]?.isDeleted == true)
        #expect(ab.playlists["pl-1"]?.name == "B 歌单")
        #expect(ab.livePlayback?.deviceId == "device-B")

        // Associativity: merge(merge(A, B), C) vs merge(A, merge(B, C))
        let abThenC = IncrementalSyncMerger.merge(local: ab, remote: stateC).merged
        let bc = IncrementalSyncMerger.merge(local: stateB, remote: stateC).merged
        let aThenBC = IncrementalSyncMerger.merge(local: stateA, remote: bc).merged
        #expect(abThenC.favorites == aThenBC.favorites)
        #expect(abThenC.playlists == aThenBC.playlists)
        #expect(abThenC.settings == aThenBC.settings)
        #expect(abThenC.livePlayback == aThenBC.livePlayback)

        // Idempotency: merge(A, A) == A with zero diffs
        let selfMerge = IncrementalSyncMerger.merge(local: stateA, remote: stateA)
        #expect(selfMerge.merged == stateA)
        #expect(selfMerge.addedFavorites == 0)
        #expect(selfMerge.removedFavorites == 0)
        #expect(selfMerge.updatedPlaylists == 0)
        #expect(selfMerge.updatedSettings == 0)
        #expect(selfMerge.remotePlaybackAvailable == nil)
    }

    @Test("Concurrent favorite add on iPhone + separate favorite delete on Mac never clobber each other")
    func concurrentFavoriteAddAndSeparateDeletePreserveBoth() {
        let song1 = makeTrack("1", title: "夜曲")
        let song2 = makeTrack("2", title: "发如雪")
        let t0 = Date(timeIntervalSince1970: 1_700_001_000)

        let iphoneState = IncrementalSyncState(
            lastSyncedAt: t0,
            deviceId: "iphone",
            deviceName: "iPhone",
            favorites: [
                "mf-qq::1": LWWFavoriteEntry(trackKey: "mf-qq::1", track: song1, isDeleted: false, updatedAt: t0, updatedByDeviceId: "iphone"),
                "mf-qq::2": LWWFavoriteEntry(trackKey: "mf-qq::2", track: song2, isDeleted: false, updatedAt: t0.addingTimeInterval(30), updatedByDeviceId: "iphone")
            ]
        )

        let macState = IncrementalSyncState(
            lastSyncedAt: t0,
            deviceId: "mac",
            deviceName: "Mac",
            favorites: [
                "mf-qq::1": LWWFavoriteEntry(trackKey: "mf-qq::1", track: nil, isDeleted: true, updatedAt: t0.addingTimeInterval(20), updatedByDeviceId: "mac")
            ]
        )

        let mergedOnIPhone = IncrementalSyncMerger.merge(local: iphoneState, remote: macState)
        #expect(mergedOnIPhone.merged.favorites["mf-qq::1"]?.isDeleted == true)
        #expect(mergedOnIPhone.merged.favorites["mf-qq::2"]?.isDeleted == false)
        #expect(mergedOnIPhone.merged.favorites["mf-qq::2"]?.track?.title == "发如雪")
        #expect(mergedOnIPhone.removedFavorites == 1)
        #expect(mergedOnIPhone.addedFavorites == 0)

        let mergedOnMac = IncrementalSyncMerger.merge(local: macState, remote: iphoneState)
        #expect(mergedOnMac.merged.favorites["mf-qq::1"]?.isDeleted == true)
        #expect(mergedOnMac.merged.favorites["mf-qq::2"]?.isDeleted == false)
        #expect(mergedOnMac.addedFavorites == 1)
        #expect(mergedOnMac.removedFavorites == 0)
    }

    @Test("Newer playlist and lyric offset win, and newer other-device playback triggers handoff")
    func newerPlaylistLyricOffsetAndLiveHandoffDetection() {
        let s1 = makeTrack("1", title: "青花瓷")
        let s2 = makeTrack("2", title: "兰亭序")
        let t0 = Date(timeIntervalSince1970: 1_700_002_000)

        let local = IncrementalSyncState(
            lastSyncedAt: t0,
            deviceId: "iphone",
            deviceName: "iPhone",
            livePlayback: LivePlaybackHandoffState(
                deviceId: "iphone",
                deviceName: "iPhone",
                track: s1,
                positionSeconds: 35,
                isPlaying: false,
                updatedAt: t0
            ),
            playlists: [
                "pl-drive": LWWPlaylistEntry(playlistId: "pl-drive", name: "旧歌单名", tracks: [s1], isDeleted: false, updatedAt: t0, updatedByDeviceId: "iphone")
            ],
            settings: [
                IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"): LWWKeyValueEntry(
                    key: IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"),
                    value: "0.200",
                    isDeleted: false,
                    updatedAt: t0,
                    updatedByDeviceId: "iphone"
                )
            ]
        )

        let remoteNewer = IncrementalSyncState(
            lastSyncedAt: t0.addingTimeInterval(60),
            deviceId: "mac-studio",
            deviceName: "Mac Studio",
            livePlayback: LivePlaybackHandoffState(
                deviceId: "mac-studio",
                deviceName: "Mac Studio",
                track: s2,
                positionSeconds: 127.4,
                isPlaying: true,
                updatedAt: t0.addingTimeInterval(60)
            ),
            playlists: [
                "pl-drive": LWWPlaylistEntry(playlistId: "pl-drive", name: "夜间兜风", tracks: [s1, s2], isDeleted: false, updatedAt: t0.addingTimeInterval(40), updatedByDeviceId: "mac-studio")
            ],
            settings: [
                IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"): LWWKeyValueEntry(
                    key: IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1"),
                    value: "-1.250",
                    isDeleted: false,
                    updatedAt: t0.addingTimeInterval(50),
                    updatedByDeviceId: "mac-studio"
                )
            ]
        )

        let result = IncrementalSyncMerger.merge(local: local, remote: remoteNewer)
        #expect(result.updatedPlaylists == 1)
        #expect(result.merged.playlists["pl-drive"]?.name == "夜间兜风")
        #expect(result.merged.playlists["pl-drive"]?.tracks.count == 2)
        #expect(result.updatedSettings == 1)
        #expect(result.merged.settings[IncrementalSyncSettingKey.lyricOffset(trackKey: "mf-qq::1")]?.value == "-1.250")
        #expect(result.remotePlaybackAvailable?.deviceId == "mac-studio")
        #expect(result.remotePlaybackAvailable?.formattedPosition == "02:07")

        // Same-device playback echoed back from cloud must NOT trigger "other device" handoff
        var selfEcho = remoteNewer
        selfEcho.livePlayback?.deviceId = "iphone"
        let selfEchoResult = IncrementalSyncMerger.merge(local: local, remote: selfEcho)
        #expect(selfEchoResult.remotePlaybackAvailable == nil)
    }

    // MARK: - Transport A: WebDAV Zero-Server Mode

    @Test("WebDAV transport creates /XinranSync via MKCOL, syncs bidirectionally, and supports optional AES-GCM encryption")
    @MainActor
    func webDAVTransportBidirectionalAndEncryptedSync() async throws {
        let httpClient = MockSyncHTTPClient()
        httpClient.mkcolStatusCode = 405 // Already exists tolerance

        let davSecrets = InMemorySecretStore()
        try davSecrets.set("nas-pass", forKey: "remote.dav-sync.password")
        let provider = WebDAVProvider(
            config: RemoteSourceConfig(
                id: "dav-sync",
                name: "HomeNAS",
                kind: .webdav,
                baseURL: URL(string: "https://nas.example.com")!,
                basePath: "/music",
                username: "alice"
            ),
            secretStore: davSecrets,
            httpClient: httpClient
        )

        let (_, libA, themeA, foldersA, _, storeA, defaultsA) = try makeIsolatedStore(httpClient: httpClient)
        let (_, libB, themeB, foldersB, _, storeB, defaultsB) = try makeIsolatedStore(httpClient: httpClient)

        storeA.transportMode = .webdav
        storeA.encryptionEnabled = true
        try storeA.saveEncryptionPassphrase("top-secret-sync-pass")

        storeB.transportMode = .webdav
        storeB.encryptionEnabled = true
        try storeB.saveEncryptionPassphrase("top-secret-sync-pass")

        let track1 = makeTrack("101", title: "以父之名")
        let track2 = makeTrack("102", title: "东风破")
        let t0 = Date(timeIntervalSince1970: 1_700_010_000)

        libA.toggleFavorite(track1)
        let plA = try #require(libA.importPlaylist(name: "深夜循环", tracks: [track1]))
        foldersA.createFolder(name: "华语精选", icon: "sparkles", accentHex: "#737AF5", playlistIds: [plA.playlistId])
        themeA.update(CustomThemeConfig(isEnabled: true, name: "极光青", primaryHex: "#22D3EE", secondaryHex: "#818CF8"))
        defaultsA.set(["mf-qq::101": -0.45], forKey: LibraryBackupService.lyricOffsetsStorageKey)
        storeA.recordLivePlayback(track: track1, positionSeconds: 95, isPlaying: true, at: t0)

        _ = try await storeA.syncNow(
            libraryStore: libA,
            customThemeStore: themeA,
            playlistFolderStore: foldersA,
            webDAVProviderOverride: provider,
            lyricOffsetsDefaults: defaultsA,
            now: t0
        )

        // Verify MKCOL + PUT to /music/XinranSync/xinran-crdt-sync-v1.json and xinran-live-playback.json
        let mkcolPaths = httpClient.requests.filter { $0.method == "MKCOL" }.map(\.url.path)
        #expect(mkcolPaths.contains("/music/XinranSync"))
        let putPaths = httpClient.requests.filter { $0.method == "PUT" }.map(\.url.path)
        #expect(putPaths.contains("/music/XinranSync/xinran-crdt-sync-v1.json"))
        #expect(putPaths.contains("/music/XinranSync/xinran-live-playback.json"))

        // Wire payload must be encrypted (XRNB magic, no plaintext song title exposed)
        let wireState = try #require(httpClient.storedData(forPath: "/music/XinranSync/xinran-crdt-sync-v1.json"))
        #expect(LibraryBackupService.isEncryptedBackup(wireState))
        #expect(!(String(data: wireState, encoding: .utf8)?.contains("以父之名") ?? false))

        // Device B syncs from same encrypted WebDAV server and receives everything + handoff card
        let resB = try await storeB.syncNow(
            libraryStore: libB,
            customThemeStore: themeB,
            playlistFolderStore: foldersB,
            webDAVProviderOverride: provider,
            lyricOffsetsDefaults: defaultsB,
            now: t0.addingTimeInterval(10)
        )
        #expect(resB.addedFavorites == 1)
        #expect(libB.isFavorite(track1))
        #expect(libB.playlists.first?.name == "深夜循环")
        #expect(foldersB.folders.first?.name == "华语精选")
        #expect(themeB.config.name == "极光青")
        #expect(LibraryBackupService.readLyricOffsets(defaults: defaultsB)["mf-qq::101"] == -0.45)
        #expect(storeB.latestOtherDevicePlayback?.track.title == "以父之名")
        #expect(storeB.latestOtherDevicePlayback?.formattedPosition == "01:35")

        // Wrong passphrase fails cleanly with decryptionFailed
        try storeB.saveEncryptionPassphrase("wrong-passphrase")
        await #expect(throws: IncrementalSyncError.decryptionFailed) {
            _ = try await storeB.syncNow(
                libraryStore: libB,
                webDAVProviderOverride: provider,
                now: t0.addingTimeInterval(20)
            )
        }

        // Concurrent mutation: B adds track2 while A removes track1 -> both preserved!
        try storeB.saveEncryptionPassphrase("top-secret-sync-pass")
        libB.toggleFavorite(track2)
        _ = try await storeB.syncNow(
            libraryStore: libB,
            webDAVProviderOverride: provider,
            now: t0.addingTimeInterval(30)
        )
        libA.toggleFavorite(track1) // removes track1
        _ = try await storeA.syncNow(
            libraryStore: libA,
            webDAVProviderOverride: provider,
            now: t0.addingTimeInterval(40)
        )
        _ = try await storeB.syncNow(
            libraryStore: libB,
            webDAVProviderOverride: provider,
            now: t0.addingTimeInterval(50)
        )

        #expect(!libA.isFavorite(track1))
        #expect(libA.isFavorite(track2))
        #expect(!libB.isFavorite(track1))
        #expect(libB.isFavorite(track2))
    }

    // MARK: - Transport B: Custom Self-Hosted Sync Server / Cloudflare Worker

    @Test("Custom Sync Server transport sends Bearer auth to /v1/sync/state and /v1/sync/playback and handles 401")
    @MainActor
    func customSyncServerBearerAuthAndLiveHandoff() async throws {
        let httpClient = MockSyncHTTPClient()
        httpClient.requiredBearerToken = "cf-worker-secret-token-42"

        let (_, libA, _, _, _, storeA, defaultsA) = try makeIsolatedStore(httpClient: httpClient)
        let (_, libB, _, _, _, storeB, defaultsB) = try makeIsolatedStore(httpClient: httpClient)

        storeA.transportMode = .customServer
        storeA.customServerURL = "https://xinran-sync.example.workers.dev/"
        try storeA.saveCustomServerToken("wrong-token")

        // 401 rejection on invalid Bearer token
        await #expect(throws: IncrementalSyncError.unauthorized) {
            _ = try await storeA.syncNow(libraryStore: libA, lyricOffsetsDefaults: defaultsA)
        }

        // Valid Bearer token succeeds
        try storeA.saveCustomServerToken("cf-worker-secret-token-42")
        let song = makeTrack("202", title: "枫")
        let t0 = Date(timeIntervalSince1970: 1_700_020_000)
        libA.toggleFavorite(song)
        storeA.recordLivePlayback(track: song, positionSeconds: 145, isPlaying: true, at: t0)

        _ = try await storeA.syncNow(
            libraryStore: libA,
            lyricOffsetsDefaults: defaultsA,
            now: t0
        )

        let statePut = httpClient.requests.last(where: { $0.method == "PUT" && $0.url.path == "/v1/sync/state" })
        let playbackPut = httpClient.requests.last(where: { $0.method == "PUT" && $0.url.path == "/v1/sync/playback" })
        #expect(statePut?.headers["Authorization"] == "Bearer cf-worker-secret-token-42")
        #expect(playbackPut?.headers["Authorization"] == "Bearer cf-worker-secret-token-42")

        // Device B pulls live playback independently via fast handoff endpoint
        storeB.transportMode = .customServer
        storeB.customServerURL = "https://xinran-sync.example.workers.dev"
        try storeB.saveCustomServerToken("cf-worker-secret-token-42")

        let pulledHandoff = try await storeB.pullLivePlaybackNow()
        #expect(pulledHandoff?.track.title == "枫")
        #expect(pulledHandoff?.formattedPosition == "02:25")
        #expect(storeB.latestOtherDevicePlayback?.track.id == "202")

        // Full sync brings favorites over to Device B
        let mergeB = try await storeB.syncNow(
            libraryStore: libB,
            lyricOffsetsDefaults: defaultsB,
            now: t0.addingTimeInterval(5)
        )
        #expect(mergeB.addedFavorites == 1)
        #expect(libB.isFavorite(song))
    }
    @MainActor
    private func connect(_ stores: IncrementalCloudSyncStore...) throws {
        for store in stores {
            store.transportMode = .customServer
            store.customServerURL = "https://mock.invalid/"
            try store.saveCustomServerToken("fixture")
        }
    }

    @Test("Same names and old tombstones never merge or delete distinct playlist IDs")
    @MainActor func independentPlaylistIDs() async throws {
        let client = MockSyncHTTPClient()
        let (_, left, _, _, _, a, da) = try makeIsolatedStore(httpClient: client)
        let (_, right, _, _, _, b, db) = try makeIsolatedStore(httpClient: client)
        try connect(a, b)
        let one = makeTrack("a", title: "One"), two = makeTrack("b", title: "Two")
        let first = try #require(left.importPlaylist(name: "List", tracks: [one])).playlistId
        let second = try #require(right.importPlaylist(name: "List", tracks: [two])).playlistId
        try await a.syncNow(libraryStore: left, lyricOffsetsDefaults: da)
        try await b.syncNow(libraryStore: right, lyricOffsetsDefaults: db)
        try await a.syncNow(libraryStore: left, lyricOffsetsDefaults: da)
        for library in [left, right] {
            #expect(library.playlists.count == 2)
            #expect(library.playlists.first { $0.playlistId == first }?.decodedTracks() == [one])
            #expect(library.playlists.first { $0.playlistId == second }?.decodedTracks() == [two])
        }
        left.deletePlaylist(id: first)
        try await a.syncNow(libraryStore: left, lyricOffsetsDefaults: da)
        try await b.syncNow(libraryStore: right, lyricOffsetsDefaults: db)
        let replacement = try #require(right.importPlaylist(name: "List", tracks: [one, two])).playlistId
        for _ in 0..<3 {
            try await b.syncNow(libraryStore: right, lyricOffsetsDefaults: db)
            try await a.syncNow(libraryStore: left, lyricOffsetsDefaults: da)
            for library in [left, right] {
                #expect(Set(library.playlists.map(\.playlistId)) == [second, replacement])
                #expect(library.playlists.first { $0.playlistId == replacement }?.decodedTracks() == [one, two])
            }
        }
    }

    @Test("Full track order, metadata and folder membership survive repeated sync")
    @MainActor func orderedPlaylistAndFolderRoundTrip() async throws {
        let client = MockSyncHTTPClient()
        let (_, left, _, fa, _, a, da) = try makeIsolatedStore(httpClient: client)
        let (_, right, _, fb, _, b, db) = try makeIsolatedStore(httpClient: client)
        try connect(a, b)
        let one = makeTrack("a", title: "One"), two = makeTrack("b", title: "Two")
        let first = try #require(left.importPlaylist(name: "List", tracks: [one, two])).playlistId
        let second = try #require(left.createPlaylist(name: "Other")).playlistId
        let folder = fa.createFolder(name: "Folder", playlistIds: [first, second])
        let start = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded() + 30)
        @MainActor func sync(_ offset: Double) async throws {
            try await a.syncNow(libraryStore: left, playlistFolderStore: fa, lyricOffsetsDefaults: da, now: start.addingTimeInterval(offset))
            try await b.syncNow(libraryStore: right, playlistFolderStore: fb, lyricOffsetsDefaults: db, now: start.addingTimeInterval(offset + 1))
        }
        try await sync(0)
        left.moveTracks(fromOffsets: [1], toOffset: 0, inPlaylist: first)
        let edited = makeTrack("a", title: "Updated")
        left.updateTrackMetadata(edited)
        fa.removePlaylist(first, fromFolder: folder.id)
        fa.addPlaylist(first, toFolder: folder.id)
        try await sync(2)
        let key = IncrementalSyncSettingKey.playlistFolder(folderId: folder.id)
        let stamp = a.localState.settings[key]?.updatedAt
        try await b.syncNow(libraryStore: right, playlistFolderStore: fb, lyricOffsetsDefaults: db, now: start.addingTimeInterval(4))
        try await sync(5)
        #expect(b.localState.settings[key]?.updatedAt == stamp)
        #expect(fb.folders.first?.id == folder.id)
        #expect(fb.folders.first?.playlistIds == [second, first])
        for library in [left, right] {
            #expect(library.playlists.first { $0.name == "List" }?.decodedTracks() == [two, edited])
        }
        #expect(a.localState.playlists[first]?.tracks == [two, edited])
    }

    @Test("Failed local state write blocks upload and can be retried after storage recovers")
    @MainActor func failedSyncSave() async throws {
        let client = MockSyncHTTPClient()
        let (_, library, _, _, secrets, _, defaults) = try makeIsolatedStore(httpClient: client)
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: blocked) }
        try Data([1]).write(to: blocked)
        let store = IncrementalCloudSyncStore(defaults: defaults, storageURL: blocked.appendingPathComponent("state.json"),
            secretStore: secrets, client: .init(httpClient: client))
        try connect(store)
        library.createPlaylist(name: "A")
        await #expect(throws: (any Error).self) { try await store.syncNow(libraryStore: library, lyricOffsetsDefaults: defaults) }
        #expect(store.lastError != nil)
        #expect(store.lastSyncDate == nil)
        #expect(!client.requests.contains { $0.method == "PUT" })
        try FileManager.default.removeItem(at: blocked)
        try await store.syncNow(libraryStore: library, lyricOffsetsDefaults: defaults)
        #expect(store.lastError == nil)
        #expect(store.lastSyncDate != nil)
        #expect(store.localState.playlists.count == 1)
    }

    @Test("A legacy alias targets only its original row, even after a same-name replacement")
    @MainActor func legacyMappingAndFolderOrder() async throws {
        let client = MockSyncHTTPClient()
        let (_, library, _, folders, secrets, seed, defaults) = try makeIsolatedStore(httpClient: client)
        let track = makeTrack("1", title: "Leaf")
        let id = try #require(library.importPlaylist(name: "A", tracks: [track])).playlistId
        let another = try #require(library.createPlaylist(name: "A")).playlistId
        seed.recordPlaylistChange(playlistId: "cloud", name: "A", tracks: [track])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let state = try JSONSerialization.jsonObject(with: IncrementalCloudSyncClient.makeEncoder().encode(seed.localState))
        try JSONSerialization.data(withJSONObject: ["state": state, "playlistIdMap": ["cloud": id], "folderIdMap": [:]]).write(to: url)
        let store = IncrementalCloudSyncStore(defaults: defaults, storageURL: url, secretStore: secrets,
                                               client: .init(httpClient: client))
        try connect(store)
        let first = folders.createFolder(name: "One", playlistIds: [id])
        let second = folders.createFolder(name: "Two", playlistIds: [another])
        folders.moveFolder(id: second.id, toIndex: 0)
        try await store.syncNow(libraryStore: library, playlistFolderStore: folders, lyricOffsetsDefaults: defaults)
        #expect(store.localState.playlists[id] == nil)
        #expect(library.playlists.contains { $0.playlistId == id })
        let (_, other, _, target, _, remote, db) = try makeIsolatedStore(httpClient: client)
        try connect(remote)
        try await remote.syncNow(libraryStore: other, playlistFolderStore: target, lyricOffsetsDefaults: db)
        #expect(target.folders.map(\.id) == [second.id, first.id])
        #expect(target.folders.last?.playlistIds == ["cloud"])
        other.deletePlaylist(id: "cloud")
        try await remote.syncNow(libraryStore: other, playlistFolderStore: target, lyricOffsetsDefaults: db)
        try await store.syncNow(libraryStore: library, playlistFolderStore: folders, lyricOffsetsDefaults: defaults)
        #expect(library.playlists.map(\.playlistId) == [another])
    }

    @Test("Unreadable state and missing encryption credentials prevent any upload")
    @MainActor func failClosedOnReadError() async throws {
        let client = MockSyncHTTPClient()
        let (_, library, _, _, secrets, seed, defaults) = try makeIsolatedStore(httpClient: client)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("broken".utf8)
        try bytes.write(to: url)
        let store = IncrementalCloudSyncStore(defaults: defaults, storageURL: url, secretStore: secrets,
                                               client: .init(httpClient: client))
        try connect(store, seed)
        store.recordPlaylistChange(playlistId: "A", name: "List", tracks: [])
        await #expect(throws: IncrementalSyncError.invalidLocalState) {
            try await store.syncNow(libraryStore: library, lyricOffsetsDefaults: defaults)
        }
        #expect(try Data(contentsOf: url) == bytes)
        seed.encryptionEnabled = true
        await #expect(throws: IncrementalSyncError.passphraseRequired) {
            try await seed.syncNow(libraryStore: library, lyricOffsetsDefaults: defaults)
        }
        #expect(client.requests.isEmpty)
    }

    @Test("Cancelled automatic sync preserves retry eligibility, mid-GET destination change blocks PUT, and RemoteLibraryManager notifies source changes")
    @MainActor func cancelledSyncRetryDestinationChangeAndSourceNotifications() async throws {
        let client = MockSyncHTTPClient()
        let (container, library, _, _, secrets, store, defaults) = try makeIsolatedStore(httpClient: client)
        try connect(store)
        store.autoSyncEnabled = true
        store.syncIntervalMinutes = 60

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var attempts = 0
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false, now: { t0 }) {
            attempts += 1
            throw CancellationError()
        }
        #expect(attempts == 1)

        // Immediately after a cancellation (1s later, well inside 60m interval), retry must run without waiting.
        await store.runAutomaticSync(remoteLibraryManager: nil, repeating: false, now: { t0.addingTimeInterval(1) }) {
            attempts += 1
        }
        #expect(attempts == 2)

        // Changing destination during a suspended GET must abort syncNow before writing/uploading any PUT.
        client.onGet = { _ in
            await MainActor.run {
                store.customServerURL = "https://other.invalid/"
            }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await store.syncNow(libraryStore: library, lyricOffsetsDefaults: defaults, now: t0)
        }
        #expect(client.requests.filter { $0.method == "PUT" }.isEmpty)

        // RemoteLibraryManager must notify observers when sources are added or deleted.
        let manager = RemoteLibraryManager(modelContext: container.mainContext, secretStore: secrets, httpClient: client)
        var changeEvents = 0
        manager.onSourcesChanged = { changeEvents += 1 }
        let added = try manager.addSource(name: "NAS", kind: .webdav, baseURL: URL(string: "https://nas.invalid")!)
        #expect(changeEvents == 1)
        try manager.deleteSource(id: added.sourceId)
        #expect(changeEvents == 2)
    }
}
