package com.hjz101.music

import com.hjz101.music.hardware.AmbientLayer
import com.hjz101.music.hardware.AmbientPcmSynthesizer
import com.hjz101.music.hardware.BeatHapticStyle
import com.hjz101.music.hardware.BeatHapticsConfig
import com.hjz101.music.hardware.BeatHapticsEngine
import com.hjz101.music.hardware.CustomPlayerGesturesStore
import com.hjz101.music.hardware.InspectingHttpBridgeClient
import com.hjz101.music.hardware.MusicAlarmAndSleepService
import com.hjz101.music.hardware.MusicAlarmConfig
import com.hjz101.music.hardware.NfcVinylKind
import com.hjz101.music.hardware.NfcVinylLinkCodec
import com.hjz101.music.hardware.PlayerGestureAction
import com.hjz101.music.hardware.PlayerGestureTrigger
import com.hjz101.music.hardware.PluginProtocolValidator
import com.hjz101.music.hardware.PluginStudioService
import com.hjz101.music.hardware.XinranUrlRoute
import com.hjz101.music.hardware.XinranUrlSchemeRouter
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.remote.NetworkProxyKind
import com.hjz101.music.remote.NetworkProxyRoutingStore
import com.hjz101.music.remote.NetworkRouteScope
import com.hjz101.music.remote.NetworkRoutingRule
import com.hjz101.music.remote.OpenListConfig
import com.hjz101.music.remote.OpenListConfigStore
import com.hjz101.music.remote.OpenListException
import com.hjz101.music.remote.OpenListProvider
import com.hjz101.music.remote.RemoteAudioCodec
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteMediaServerType
import com.hjz101.music.remote.RemoteOfflineSyncActionType
import com.hjz101.music.remote.RemoteOfflineSyncEvent
import com.hjz101.music.remote.RemoteOfflineSyncQueueStore
import com.hjz101.music.remote.RemoteSourceConfig
import com.hjz101.music.remote.RemoteSourceKind
import com.hjz101.music.remote.RemoteTranscodePolicy
import com.hjz101.music.remote.RemoteTranscodePolicyStore
import com.hjz101.music.remote.RemoteTranscodeUrlBuilder
import com.hjz101.music.remote.Smb2Crypto
import com.hjz101.music.remote.Smb2DirectoryEntry
import com.hjz101.music.remote.Smb2Endpoint
import com.hjz101.music.remote.Smb2Exception
import com.hjz101.music.remote.Smb2Header
import com.hjz101.music.remote.SmbLanClient
import com.hjz101.music.remote.SmbLocalStreamProxy
import com.hjz101.music.remote.SmbShareConfig
import com.hjz101.music.remote.SmbShareConfigStore
import com.hjz101.music.sync.BackupCryptoException
import com.hjz101.music.sync.BackupKdfMode
import com.hjz101.music.sync.CloudSyncConfig
import com.hjz101.music.sync.EncryptedBackupEngine
import com.hjz101.music.sync.HandoffCommand
import com.hjz101.music.sync.HandoffDeviceRole
import com.hjz101.music.sync.HandoffEnvelope
import com.hjz101.music.sync.IncrementalCloudSyncClient
import com.hjz101.music.sync.IncrementalCloudSyncStore
import com.hjz101.music.sync.IncrementalSyncException
import com.hjz101.music.sync.IncrementalSyncMerger
import com.hjz101.music.sync.IncrementalSyncSettingKey
import com.hjz101.music.sync.IncrementalSyncState
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import com.hjz101.music.sync.LivePlaybackHandoffState
import com.hjz101.music.sync.LwwFavoriteEntry
import com.hjz101.music.sync.LwwKeyValueEntry
import com.hjz101.music.sync.LwwPlaylistEntry
import com.hjz101.music.sync.SyncedPlaylistFolder
import com.hjz101.music.ui.library.PlaylistFolder
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.nio.file.Files

class SyncRemoteHardwareTest {

    private fun sampleTrack(id: String = "t-1", title: String = "晴天"): Track = Track(
        id = id,
        sourceId = "tx",
        platformCode = "tx",
        title = title,
        artist = "周杰伦",
        album = "叶惠美",
        durationSec = 269.0
    )

    private fun loadSharedShims(): ShimSources {
        val shimsDir = File("../../shared/js-shims").canonicalFile
        return ShimSources(
            coreShims = File(shimsDir, "core-shims.js").readText(Charsets.UTF_8),
            bootstrapMusicFree = File(shimsDir, "bootstrap-musicfree.js").readText(Charsets.UTF_8),
            bootstrapLx = File(shimsDir, "bootstrap-lx.js").readText(Charsets.UTF_8),
            bootstrapQt = File(shimsDir, "bootstrap-qt.js").readText(Charsets.UTF_8),
            bootstrapCr3 = File(shimsDir, "bootstrap-cr3.js").readText(Charsets.UTF_8)
        )
    }

    // ==================== 1. AES-256-GCM Encrypted Backup ====================

    @Test
    fun aesGcmRoundtripAndWrongPasswordRejection() {
        val payload = EncryptedBackupEngine.exportPayload(
            favorites = listOf(sampleTrack("fav-1", "夜曲")),
            playlists = listOf(UserPlaylist(id = "pl-1", name = "深夜循环", tracks = listOf(sampleTrack()))),
            settings = mapOf("theme" to "aurora"),
            lyricOffsets = mapOf("tx::t-1" to 0.35)
        )

        // PBKDF2WithHmacSHA256 (v2) roundtrip
        val encryptedV2 = EncryptedBackupEngine.exportEncrypted(
            payload = payload,
            password = "StrongPassword#2026",
            iterations = 2_000,
            kdfMode = BackupKdfMode.PBKDF2_HMAC_SHA256
        )
        assertTrue(EncryptedBackupEngine.isEncryptedBackup(encryptedV2))
        assertEquals(2.toByte(), encryptedV2[4])

        val decodedV2 = EncryptedBackupEngine.importBackup(encryptedV2, "StrongPassword#2026")
        assertEquals(1, decodedV2.favorites.size)
        assertEquals("夜曲", decodedV2.favorites[0].title)
        assertEquals("深夜循环", decodedV2.playlists[0].name)
        assertEquals("aurora", decodedV2.settings["theme"])
        assertEquals(0.35, decodedV2.lyricOffsets["tx::t-1"] ?: 0.0, 0.0001)

        // Wrong password must fail
        try {
            EncryptedBackupEngine.importBackup(encryptedV2, "WrongPassword")
            fail("Expected DecryptionFailed")
        } catch (_: BackupCryptoException.DecryptionFailed) {
            // expected
        }

        // Tampered header AAD must fail GCM verification
        val tampered = encryptedV2.copyOf()
        tampered[12] = (tampered[12].toInt() xor 0xFF).toByte()
        try {
            EncryptedBackupEngine.decryptBytes(tampered, "StrongPassword#2026")
            fail("Expected DecryptionFailed on tampered AAD")
        } catch (_: BackupCryptoException.DecryptionFailed) {
            // expected
        }

        // iOS v1 HKDF-SHA256 interop mode roundtrip
        val encryptedV1 = EncryptedBackupEngine.exportEncrypted(
            payload = payload,
            password = "IosInteropPass",
            iterations = 1_500,
            kdfMode = BackupKdfMode.IOS_COMPAT_V1
        )
        assertEquals(1.toByte(), encryptedV1[4])
        val decodedV1 = EncryptedBackupEngine.importBackup(encryptedV1, "IosInteropPass")
        assertEquals("夜曲", decodedV1.favorites[0].title)
    }

    // ==================== 2. CRDT LWW-Tombstone Merge Convergence ====================

    @Test
    fun crdtLwwTombstoneMergeConvergesCommutativelyAndIdempotently() {
        val trackA = sampleTrack("a", "稻香")
        val trackB = sampleTrack("b", "告白气球")

        val stateDeviceA = IncrementalSyncState(
            deviceId = "dev-A",
            deviceName = "Pixel",
            lastSyncedAt = "2026-06-01T10:00:00.000Z",
            livePlayback = LivePlaybackHandoffState(
                deviceId = "dev-A",
                deviceName = "Pixel",
                track = trackA,
                positionSeconds = 42.5,
                isPlaying = true,
                updatedAt = "2026-06-01T10:00:05.000Z"
            ),
            favorites = mapOf(
                trackA.stableKey to LwwFavoriteEntry(
                    trackKey = trackA.stableKey,
                    track = trackA,
                    isDeleted = false,
                    updatedAt = "2026-06-01T09:00:00.000Z",
                    updatedByDeviceId = "dev-A"
                ),
                trackB.stableKey to LwwFavoriteEntry(
                    trackKey = trackB.stableKey,
                    track = trackB,
                    isDeleted = false,
                    updatedAt = "2026-06-01T09:30:00.000Z",
                    updatedByDeviceId = "dev-A"
                )
            ),
            playlists = mapOf(
                "pl-1" to LwwPlaylistEntry("pl-1", "旧名", listOf(trackA), false, "2026-06-01T08:00:00.000Z", "dev-A")
            ),
            settings = mapOf(
                "customTheme.shareCode" to LwwKeyValueEntry("customTheme.shareCode", "XINRAN-THEME:AAA", false, "2026-06-01T10:00:00.000Z", "dev-A")
            )
        )

        val stateDeviceB = IncrementalSyncState(
            deviceId = "dev-B",
            deviceName = "iPhone",
            lastSyncedAt = "2026-06-01T10:05:00.000Z",
            livePlayback = LivePlaybackHandoffState(
                deviceId = "dev-B",
                deviceName = "iPhone",
                track = trackB,
                positionSeconds = 95.0,
                isPlaying = true,
                updatedAt = "2026-06-01T10:05:00.000Z"
            ),
            favorites = mapOf(
                // Newer tombstone deletes trackA
                trackA.stableKey to LwwFavoriteEntry(
                    trackKey = trackA.stableKey,
                    track = null,
                    isDeleted = true,
                    updatedAt = "2026-06-01T09:45:00.000Z",
                    updatedByDeviceId = "dev-B"
                ),
                // Older tombstone for trackB loses to dev-A's newer re-add
                trackB.stableKey to LwwFavoriteEntry(
                    trackKey = trackB.stableKey,
                    track = null,
                    isDeleted = true,
                    updatedAt = "2026-06-01T09:10:00.000Z",
                    updatedByDeviceId = "dev-B"
                )
            ),
            playlists = mapOf(
                "pl-1" to LwwPlaylistEntry("pl-1", "新歌单名", listOf(trackA, trackB), false, "2026-06-01T10:01:00.000Z", "dev-B")
            ),
            settings = mapOf(
                // Exact same timestamp -> tie-break by lexicographically higher deviceId ("dev-B" > "dev-A")
                "customTheme.shareCode" to LwwKeyValueEntry("customTheme.shareCode", "XINRAN-THEME:BBB", false, "2026-06-01T10:00:00.000Z", "dev-B")
            )
        )

        val ab = IncrementalSyncMerger.merge(stateDeviceA, stateDeviceB)
        val ba = IncrementalSyncMerger.merge(stateDeviceB, stateDeviceA)

        // Convergence: favorites, playlists, settings, and livePlayback converge identically regardless of merge order
        assertEquals(ab.merged.favorites, ba.merged.favorites)
        assertEquals(ab.merged.playlists, ba.merged.playlists)
        assertEquals(ab.merged.settings, ba.merged.settings)
        assertEquals(ab.merged.livePlayback, ba.merged.livePlayback)

        // Tombstone rules verified
        assertTrue(ab.merged.favorites[trackA.stableKey]!!.isDeleted)
        assertFalse(ab.merged.favorites[trackB.stableKey]!!.isDeleted)
        assertEquals("新歌单名", ab.merged.playlists["pl-1"]!!.name)
        assertEquals("XINRAN-THEME:BBB", ab.merged.settings["customTheme.shareCode"]!!.value)
        assertEquals("dev-B", ab.remotePlaybackAvailable?.deviceId)

        // Idempotency: merge(merged, merged) makes zero changes
        val idem = IncrementalSyncMerger.merge(ab.merged, ab.merged)
        assertFalse(idem.hasChanges)
        assertEquals(ab.merged.favorites, idem.merged.favorites)

        // E2EE payload codec roundtrip (compatible with Cloudflare Worker binary/JSON transport)
        val client = IncrementalCloudSyncClient(kdfIterations = 1_500)
        val (wire, ct) = client.encodePayload("""{"ok":true}""", passphrase = "sync-secret")
        assertEquals("application/octet-stream", ct)
        assertTrue(EncryptedBackupEngine.isEncryptedBackup(wire))
        val decoded = client.decodePayload(wire, "sync-secret") { it }
        assertEquals("""{"ok":true}""", decoded)
    }

    // ==================== 3. OpenList v3 & Remote Transcode URL Builder ====================

    @Test
    fun openListProviderAndTranscodeUrlBuilderWorkCorrectly(): Unit = runBlocking {
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return when {
                    request.url.endsWith("/api/public/settings") ->
                        BridgeHttpResponse(200, emptyMap(), """{"code":200,"data":{"site_title":"AList"}}""")
                    request.url.endsWith("/api/auth/login") ->
                        BridgeHttpResponse(200, emptyMap(), """{"code":200,"data":{"token":"jwt-token-123"}}""")
                    request.url.endsWith("/api/fs/list") ->
                        BridgeHttpResponse(
                            200,
                            emptyMap(),
                            """{"code":200,"data":{"total":2,"content":[{"name":"Albums","is_dir":true},{"name":"晴天.flac","is_dir":false,"size":32000000,"sign":"sig99"}]}}"""
                        )
                    request.url.endsWith("/api/fs/get") ->
                        BridgeHttpResponse(
                            200,
                            emptyMap(),
                            """{"code":200,"data":{"raw_url":"https://cdn.alist.test/qingtian.flac","size":32000000,"header":{"Referer":"https://alist.test"}}}"""
                        )
                    else -> BridgeHttpResponse(404, emptyMap(), "{}")
                }
            }
        }

        val provider = OpenListProvider(
            config = OpenListConfig(
                id = "ol-1",
                name = "我的网盘",
                baseUrl = "https://alist.example.com",
                username = "admin",
                password = "secret",
                basePath = "/Music"
            ),
            httpClient = mockHttp
        )
        provider.testConnection()
        val entries = provider.browse()
        assertEquals(2, entries.size)
        assertTrue(entries[0].isDirectory)
        assertEquals("Albums", entries[0].name)
        val track = entries[1].track!!
        assertEquals("晴天", track.title)
        val resolved = provider.resolveMedia(track, AudioQuality.FLAC)
        assertEquals("https://cdn.alist.test/qingtian.flac", resolved.url)
        assertEquals("https://alist.test", resolved.headers["Referer"])

        // Path traversal rejected
        try {
            provider.browse("/Music/../../etc/passwd")
            fail("Expected InvalidPath")
        } catch (_: OpenListException.InvalidPath) {
            // expected
        }

        // Subsonic / Jellyfin / Plex cellular transcode URL builders
        val policy = RemoteTranscodePolicy(enabled = true, cellularCodec = RemoteAudioCodec.OPUS, cellularBitrateKbps = 128)
        val cellularSetting = policy.effectiveSetting(isCellular = true)!!
        assertEquals(RemoteAudioCodec.OPUS, cellularSetting.codec)
        assertEquals(AudioQuality.Q128K, cellularSetting.mappedAudioQuality)

        val subsonicUrl = RemoteTranscodeUrlBuilder.buildSubsonicStreamUrl(
            baseUrl = "https://navidrome.example.com",
            authQueryParams = listOf("u" to "alice", "v" to "1.16.1"),
            songId = "song-42",
            codec = RemoteAudioCodec.OPUS,
            bitrateKbps = 128
        )
        assertTrue(subsonicUrl.contains("/rest/stream.view?"))
        assertTrue(subsonicUrl.contains("format=opus"))
        assertTrue(subsonicUrl.contains("maxBitRate=128"))

        val jellyfinUrl = RemoteTranscodeUrlBuilder.buildJellyfinUniversalUrl(
            baseUrl = "https://jf.example.com",
            itemId = "item9",
            userId = "u1",
            token = "tok1",
            deviceId = "android-1",
            codec = RemoteAudioCodec.AAC,
            bitrateKbps = 160
        )
        assertTrue(jellyfinUrl.contains("/Audio/item9/universal?"))
        assertTrue(jellyfinUrl.contains("audioCodec=aac"))
        assertTrue(jellyfinUrl.contains("maxStreamingBitrate=160000"))

        val plexUrl = RemoteTranscodeUrlBuilder.buildPlexTranscodeUrl(
            baseUrl = "https://plex.example.com",
            ratingKey = "777",
            partKey = "/library/parts/777/file.flac",
            token = "plexTok",
            clientIdentifier = "xinran-android",
            codec = RemoteAudioCodec.MP3,
            bitrateKbps = 192
        )
        assertTrue(plexUrl.contains("/music/:/transcode/universal/start.mp3?"))
        assertTrue(plexUrl.contains("musicBitrate=192"))
        assertTrue(plexUrl.contains("audioCodec=mp3"))

        // Offline sync queue coalescing + retry flush
        val tempDir = Files.createTempDirectory("xinran-sync-queue-test").toFile()
        val queue = RemoteOfflineSyncQueueStore(tempDir)
        queue.enqueue(RemoteOfflineSyncEvent(sourceId = "s1", serverType = RemoteMediaServerType.SUBSONIC, trackId = "t1", actionType = RemoteOfflineSyncActionType.FAVORITE))
        queue.enqueue(RemoteOfflineSyncEvent(sourceId = "s1", serverType = RemoteMediaServerType.SUBSONIC, trackId = "t1", actionType = RemoteOfflineSyncActionType.UNFAVORITE))
        assertEquals(1, queue.events.value.size)
        assertEquals(RemoteOfflineSyncActionType.UNFAVORITE, queue.events.value.first().actionType)

        var attempts = 0
        val firstFlush = queue.flush {
            attempts++
            error("network offline")
        }
        assertEquals(1, firstFlush.failed)
        assertEquals(1, queue.events.value.first().retryCount)

        val secondFlush = queue.flush { /* succeed */ }
        assertEquals(1, secondFlush.succeeded)
        assertEquals(0, queue.events.value.size)
        assertTrue(tempDir.deleteRecursively())
    }

    // ==================== 4. Proxy Routing & Mirror Domain Rewrite ====================

    @Test
    fun proxyRoutingMirrorRewriteAndRedactionWork() {
        val tempDir = Files.createTempDirectory("xinran-proxy-test").toFile()
        val store = NetworkProxyRoutingStore(tempDir)

        store.addRule(
            NetworkRoutingRule(
                name = "GitHub Mirror",
                scope = NetworkRouteScope.JS_PLUGINS,
                hostPattern = "raw.githubusercontent.com",
                proxyKind = NetworkProxyKind.MIRROR_DOMAIN,
                mirrorBaseUrl = "https://mirror.example.com/gh"
            )
        )
        store.addRule(
            NetworkRoutingRule(
                name = "NAS SOCKS5",
                scope = NetworkRouteScope.REMOTE_NAS,
                hostPattern = "*.local, 192.168.*",
                proxyKind = NetworkProxyKind.SOCKS5,
                proxyHost = "127.0.0.1",
                proxyPort = 1080,
                username = "alice",
                password = "top-secret-password"
            )
        )

        val ghDecision = store.resolve("https://raw.githubusercontent.com/user/repo/main/plugin.js?v=1")
        assertEquals(NetworkProxyKind.MIRROR_DOMAIN, ghDecision.proxyKind)
        assertEquals("https://mirror.example.com/gh/user/repo/main/plugin.js?v=1", ghDecision.effectiveUrl)

        val nasDecision = store.resolve("http://192.168.1.50:4533/rest/ping?token=abc123")
        assertEquals(NetworkProxyKind.SOCKS5, nasDecision.proxyKind)
        assertEquals("127.0.0.1", nasDecision.proxyHost)
        assertEquals(1080, nasDecision.proxyPort)
        val desc = nasDecision.redactedDescription()
        assertFalse(desc.contains("top-secret-password"))
        assertFalse(desc.contains("abc123"))
        assertTrue(desc.contains("<redacted>"))

        // Template mirror format
        val templateRewritten = NetworkProxyRoutingStore.rewriteMirrorUrl(
            "https://example.com/a/b.js",
            "https://proxy.example.com/fetch?url={url}"
        )
        assertNotNull(templateRewritten)
        assertTrue(templateRewritten!!.startsWith("https://proxy.example.com/fetch?url=https%3A%2F%2F"))

        // Embedded userinfo in mirror URL is rejected
        assertNull(NetworkProxyRoutingStore.rewriteMirrorUrl("https://a.com/x", "https://user:pass@evil.com"))
        tempDir.deleteRecursively()
    }

    // ==================== 5. SMB2 Crypto, Endpoint, Header & Range Proxy Helpers ====================

    @Test
    fun smb2EndpointCryptoHeaderAndRangeParserWork() {
        val ep = Smb2Endpoint.parse("smb://192.168.1.10:445/music/FLAC")
        assertEquals("192.168.1.10", ep.host)
        assertEquals(445, ep.port)
        assertEquals("music", ep.share)
        assertEquals("FLAC", ep.baseSubpath)
        assertEquals("\\\\192.168.1.10\\music", ep.treeConnectUnc)

        // RFC 1320 MD4("abc") == a448017aaf21d8525fc10ae87aa6729d
        val md4Hex = Smb2Crypto.md4("abc".toByteArray(Charsets.US_ASCII)).joinToString("") { "%02x".format(it) }
        assertEquals("a448017aaf21d8525fc10ae87aa6729d", md4Hex)

        // SMB2 header encode/decode roundtrip
        val hdr = Smb2Header(command = 0x0003, messageId = 7L, treeId = 99L, sessionId = 12345L)
        val decoded = Smb2Header.decode(hdr.encode())
        assertEquals(hdr.command, decoded.command)
        assertEquals(hdr.messageId, decoded.messageId)
        assertEquals(hdr.treeId, decoded.treeId)
        assertEquals(hdr.sessionId, decoded.sessionId)

        // SMB3 Transform header (0xFD 'S' 'M' 'B') raises EncryptionRequired
        try {
            Smb2Header.decode(byteArrayOf(0xFD.toByte(), 0x53, 0x4D, 0x42) + ByteArray(60))
            fail("Expected EncryptionRequired")
        } catch (_: Smb2Exception.EncryptionRequired) {
            // expected
        }

        // HTTP Range parser for local ExoPlayer proxy
        assertEquals(0L to 1023L, SmbLocalStreamProxy.parseByteRange("bytes=0-1023", 10_000L))
        assertEquals(500L to 9999L, SmbLocalStreamProxy.parseByteRange("bytes=500-", 10_000L))
        assertEquals(9500L to 9999L, SmbLocalStreamProxy.parseByteRange("bytes=-500", 10_000L))
    }

    // ==================== 6. URL Scheme Router & NFC Vinyl Codec ====================

    @Test
    fun urlSchemeRouterAndNfcVinylCodecWork() {
        val searchRoute = XinranUrlSchemeRouter.parse("xinran://search?q=%E6%99%B4%E5%A4%A9&platform=qq")
        assertEquals(XinranUrlRoute.Search("晴天", "tx"), searchRoute)

        val playRoute = XinranUrlSchemeRouter.parse("xinran://play?url=https%3A%2F%2Fcdn.example.com%2Fa.mp3&title=Song")
        assertEquals(XinranUrlRoute.PlayUrl("https://cdn.example.com/a.mp3", "Song", null), playRoute)

        // Reject unsafe javascript: / file: URLs
        assertNull(XinranUrlSchemeRouter.parse("xinran://play?url=javascript:alert(1)"))
        assertNull(XinranUrlSchemeRouter.parse("xinran://import-plugin?url=file:///etc/passwd"))

        // Theme & Playlist & Plugin routes
        val themeRoute = XinranUrlSchemeRouter.parse("xinran://theme?code=XINRAN-THEME:eyJhIjoxfQ==")
        assertEquals(XinranUrlRoute.ImportTheme("XINRAN-THEME:eyJhIjoxfQ=="), themeRoute)
        assertEquals(XinranUrlRoute.OpenPlaylist("pl-99"), XinranUrlSchemeRouter.parse("xinran://playlist?id=pl-99"))
        assertEquals(
            XinranUrlRoute.ImportPlugin("https://plugins.example.com/a.js"),
            XinranUrlSchemeRouter.parse("xinran://import-plugin?url=https%3A%2F%2Fplugins.example.com%2Fa.js")
        )

        // Handoff allows private LAN only
        assertEquals(
            XinranUrlRoute.Handoff("192.168.1.25", 8197, "4321"),
            XinranUrlSchemeRouter.parse("xinran://handoff?host=192.168.1.25&port=8197&pairCode=4321")
        )
        assertNull(XinranUrlSchemeRouter.parse("xinran://handoff?host=8.8.8.8&port=8197"))

        // NFC Vinyl URI roundtrip
        val nfcPayload = NfcVinylLinkCodec.payloadForTrack(sampleTrack("s-9", "青花瓷"))
        val encodedUri = NfcVinylLinkCodec.encodeUriString(nfcPayload)
        val decodedNfc = NfcVinylLinkCodec.decodeUriString(encodedUri)
        assertEquals(NfcVinylKind.TRACK, decodedNfc.kind)
        assertEquals("s-9", decodedNfc.id)
        assertEquals("青花瓷", decodedNfc.title)
        assertTrue(XinranUrlSchemeRouter.parse(encodedUri) is XinranUrlRoute.NfcVinyl)
    }

    // ==================== 7. LAN Device Handoff JSON Codec & Framing ====================

    @Test
    fun lanHandoffJsonCodecAndFramingAreWireCompatible() {
        val envelope = HandoffEnvelope(
            senderDeviceId = "android-42",
            senderName = "Pixel 9",
            senderRole = HandoffDeviceRole.ANDROID,
            pairCode = "7391",
            command = HandoffCommand.HandoffPlay(
                track = sampleTrack("h-1", "兰亭序"),
                positionSeconds = 123.5,
                autoplay = true
            )
        )
        assertTrue(envelope.verifyPairCode("7391"))
        assertFalse(envelope.verifyPairCode("0000"))

        val bytes = LanDeviceHandoffProtocol.encodeEnvelope(envelope)
        val jsonStr = bytes.toString(Charsets.UTF_8)
        assertTrue(jsonStr.contains("\"handoffPlay\""))
        assertTrue(jsonStr.contains("\"positionSeconds\":123.5"))

        val decoded = LanDeviceHandoffProtocol.decodeEnvelope(bytes)
        assertEquals("android-42", decoded.senderDeviceId)
        assertEquals("7391", decoded.pairCode)
        val cmd = decoded.command as HandoffCommand.HandoffPlay
        assertEquals("兰亭序", cmd.track.title)
        assertEquals(123.5, cmd.positionSeconds, 0.001)

        // 4-byte BE length-prefixed framing roundtrip
        val framed = LanDeviceHandoffProtocol.encodeLengthPrefixedFrame(bytes)
        val unframed = LanDeviceHandoffProtocol.decodeLengthPrefixedFrame(framed)
        assertNotNull(unframed)
        assertArrayEquals(bytes, unframed!!.first)
        assertEquals(framed.size, unframed.second)

        // Manual endpoint parser enforces private LAN
        assertEquals("192.168.0.15" to 8197, LanDeviceHandoffProtocol.parseManualEndpoint("192.168.0.15"))
        assertEquals("10.0.0.8" to 9000, LanDeviceHandoffProtocol.parseManualEndpoint("http://10.0.0.8:9000/"))
        assertNull(LanDeviceHandoffProtocol.parseManualEndpoint("example.com:8197"))

        // Host header extraction & DNS-rebinding check
        assertEquals("::1", LanDeviceHandoffProtocol.extractHostFromHeader("[::1]:8197"))
        assertTrue(LanDeviceHandoffProtocol.isPrivateLanHost(LanDeviceHandoffProtocol.extractHostFromHeader("[::1]:8197")))
        assertFalse(LanDeviceHandoffProtocol.isPrivateLanHost(LanDeviceHandoffProtocol.extractHostFromHeader("evil.example.com:8197")))
    }

    // ==================== 8. PluginStudio Validator, QuickJS Runner & Log Redaction ====================

    @Test
    fun pluginStudioValidatorQuickJsRunnerAndTraceRedactionWork(): Unit = runBlocking {
        // 1. Forbidden Node module fails validation
        val badReport = PluginProtocolValidator.validate(
            """const fs = require("fs"); module.exports = { platform: "Bad", search() {} };""",
            checkJsSyntaxWithQuickJs = true
        )
        assertFalse(badReport.isInstallable)
        assertTrue(badReport.diagnostics.any { it.code == "FORBIDDEN_NODE_MODULE" })

        // 2. Syntax error caught by QuickJS parser
        val syntaxReport = PluginProtocolValidator.validate(
            """module.exports = { platform: "Broken", async search(q) { return { ; }; }""",
            checkJsSyntaxWithQuickJs = true
        )
        assertFalse(syntaxReport.isInstallable)
        assertTrue(syntaxReport.diagnostics.any { it.code == "JS_SYNTAX_ERROR" })

        // 3. Valid MusicFree script executed through PluginStudioService with redacted HTTP traces
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return BridgeHttpResponse(
                    statusCode = 200,
                    headers = mapOf(
                        "Content-Type" to "application/json",
                        "Set-Cookie" to "session=secret-cookie-value"
                    ),
                    body = """{"items":[{"id":"mf-7","title":"七里香","artist":"周杰伦","duration":299}]}"""
                )
            }
        }
        val studio = PluginStudioService(shimsProvider = { loadSharedShims() }, baseHttpClient = mockHttp)
        val validScript = """
            const axios = require("axios");
            module.exports = {
              platform: "QQ音乐",
              version: "1.2.0",
              async search(query, page, type) {
                const res = await axios.get("https://api.example.com/search?q=" + encodeURIComponent(query) + "&token=SUPER_SECRET_TOKEN", {
                  headers: { Authorization: "Bearer MY_SECRET_JWT", "X-Custom": "ok" }
                });
                return { isEnd: true, data: res.data.items };
              },
              async getMediaSource(item, quality) {
                return { url: "https://cdn.example.com/" + item.id + ".flac?vkey=SECRET_VKEY" };
              }
            };
        """.trimIndent()

        val result = studio.runLoadAndTestStep(validScript, query = "七里香")
        assertTrue(result.success)
        assertEquals(1, result.sampleTracks.size)
        assertEquals("七里香", result.sampleTracks[0].title)
        assertNotNull(result.resolvedUrl)
        assertFalse(result.resolvedUrl!!.contains("SECRET_VKEY"))

        // Verify HTTP trace redaction scrubbed token, Authorization, and Set-Cookie
        assertEquals(1, result.traces.size)
        val trace = result.traces[0]
        assertFalse(trace.url.contains("SUPER_SECRET_TOKEN"))
        assertTrue(trace.url.contains("<redacted>"))
        assertEquals("<redacted>", trace.requestHeaders["Authorization"])
        assertEquals("<redacted>", trace.responseHeaders["Set-Cookie"])
        assertEquals("ok", trace.requestHeaders["X-Custom"])

        // Direct InspectingHttpBridgeClient header sanitizer check
        val sanitized = InspectingHttpBridgeClient.sanitizeHeaders(
            mapOf("x-api-key" to "abc", "Accept" to "application/json")
        )
        assertEquals("<redacted>", sanitized["x-api-key"])
        assertEquals("application/json", sanitized["Accept"])
    }

    // ==================== 9. Hardware Modules (Haptics, Ambient PCM, Alarm/Sleep, Gestures) ====================

    @Test
    fun hardwareModulesBehaveDeterministically() {
        // Beat haptics cooldown & amplitude
        val haptics = BeatHapticsEngine()
        haptics.updateConfig(BeatHapticsConfig(enabled = true, style = BeatHapticStyle.BASS_KICK, intensity = 0.8f, energyThreshold = 0.6f, minBeatIntervalMs = 250L))
        assertFalse(haptics.onAudioEnergySample(0.4f, nowMs = 1000L))
        assertTrue(haptics.onAudioEnergySample(0.8f, nowMs = 1000L))
        assertFalse(haptics.onAudioEnergySample(0.9f, nowMs = 1100L)) // cooldown active
        assertTrue(haptics.onAudioEnergySample(0.9f, nowMs = 1300L)) // cooldown elapsed

        // Ambient 5-layer PCM synth generates non-silent audio samples
        val synth = AmbientPcmSynthesizer()
        val pcm = synth.renderChunk(
            frameCount = 512,
            layerVolumes = mapOf(AmbientLayer.RAIN to 0.6f, AmbientLayer.VINYL_CRACKLE to 0.4f),
            masterVolume = 0.8f
        )
        assertEquals(512, pcm.size)
        assertTrue(pcm.any { it.toInt() != 0 })

        // Alarm fade-in curve + Sleep timer track countdown & shake-to-extend
        val tempDir = Files.createTempDirectory("xinran-hw-test").toFile()
        val alarmSleep = MusicAlarmAndSleepService(tempDir)
        val alarmCfg = MusicAlarmConfig(enabled = true, hour = 7, minute = 30, fadeInSeconds = 60, targetVolume = 0.8f)
        assertTrue(alarmCfg.fadeInVolumeAt(10.0) < alarmCfg.fadeInVolumeAt(50.0))
        assertEquals(0.8f, alarmCfg.fadeInVolumeAt(60.0), 0.001f)

        var expired = false
        alarmSleep.onSleepTimerExpired = { expired = true }
        alarmSleep.startTrackCountdown(2)
        assertFalse(alarmSleep.onTrackCompleted())
        assertEquals(1, alarmSleep.sleep.value.remainingTracks)
        assertTrue(alarmSleep.extendByShake())
        assertEquals(2, alarmSleep.sleep.value.remainingTracks)
        assertFalse(alarmSleep.onTrackCompleted())
        assertTrue(alarmSleep.onTrackCompleted())
        assertTrue(expired)

        // Custom gestures store persistence
        val gestures = CustomPlayerGesturesStore(tempDir)
        gestures.setAction(PlayerGestureTrigger.COVER_DOUBLE_TAP, PlayerGestureAction.NEXT_TRACK)
        val reloaded = CustomPlayerGesturesStore(tempDir)
        assertEquals(PlayerGestureAction.NEXT_TRACK, reloaded.config.value.actionFor(PlayerGestureTrigger.COVER_DOUBLE_TAP))
        tempDir.deleteRecursively()
    }

    // ==================== 10. Wave 4A Security, Wire Parity & Hardening Regressions ====================

    @Test
    fun e2eeRejectsPlaintextDowngradeAndWireFormatMatchesIosTrackAndFolder(): Unit = runBlocking {
        // 1. E2EE downgrade prevention: plaintext JSON MUST throw DecryptionFailed when passphrase is set
        val client = IncrementalCloudSyncClient(kdfIterations = 1_500)
        val plaintextBytes = """{"schemaVersion":1,"deviceId":"d","deviceName":"n"}""".toByteArray(Charsets.UTF_8)
        try {
            client.decodePayload(plaintextBytes, passphrase = "strong-e2ee-pass") { it }
            fail("Expected DecryptionFailed when E2EE passphrase is active on plaintext payload")
        } catch (_: IncrementalSyncException.DecryptionFailed) {
            // expected
        }

        // 2. CRDT Track wire format emits iOS keys (sourceKind, artworkURL, duration) and reads legacy Android keys
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
        val track = Track(
            id = "track-ios-1",
            sourceId = "plugin.tx",
            platformCode = "tx",
            title = "花海",
            artist = "周杰伦",
            album = "魔杰座",
            artworkUrl = "https://cdn.example.com/huahai.jpg",
            durationSec = 264.5,
            rawPayloadJson = """{"token":"should_never_leak"}"""
        )
        val state = IncrementalSyncState(
            deviceId = "android-1",
            deviceName = "Pixel",
            favorites = mapOf(
                track.stableKey to LwwFavoriteEntry(
                    trackKey = track.stableKey,
                    track = track,
                    isDeleted = false,
                    updatedAt = "2026-12-28T03:00:00Z",
                    updatedByDeviceId = "android-1"
                )
            )
        )
        val wireJson = json.encodeToString(state)
        assertTrue(wireJson.contains("\"sourceKind\":\"plugin\""))
        assertTrue(wireJson.contains("\"artworkURL\":\"https://cdn.example.com/huahai.jpg\""))
        assertTrue(wireJson.contains("\"duration\":264.5"))
        assertFalse(wireJson.contains("should_never_leak"))
        assertFalse(wireJson.contains("\"artworkUrl\""))
        assertFalse(wireJson.contains("\"durationSec\""))

        val roundtripped = json.decodeFromString<IncrementalSyncState>(wireJson)
        val rtTrack = roundtripped.favorites[track.stableKey]!!.track!!
        assertEquals("https://cdn.example.com/huahai.jpg", rtTrack.artworkUrl)
        assertEquals(264.5, rtTrack.durationSec ?: 0.0, 0.001)

        // Legacy Android JSON (artworkUrl + durationSec) must still decode cleanly
        val legacyTrackJson = """
            {
              "schemaVersion": 1,
              "lastSyncedAt": "2026-12-28T03:00:00Z",
              "deviceId": "old-android",
              "deviceName": "Old",
              "favorites": {
                "tx::legacy-1": {
                  "trackKey": "tx::legacy-1",
                  "track": {
                    "id": "legacy-1",
                    "sourceId": "tx",
                    "platformCode": "tx",
                    "title": "旧歌",
                    "artist": "歌手",
                    "artworkUrl": "https://cdn.example.com/old.jpg",
                    "durationSec": 198.0
                  },
                  "isDeleted": false,
                  "updatedAt": "2026-12-28T02:00:00Z"
                }
              }
            }
        """.trimIndent()
        val legacyDecoded = json.decodeFromString<IncrementalSyncState>(legacyTrackJson)
        val legacyTrack = legacyDecoded.favorites["tx::legacy-1"]!!.track!!
        assertEquals("https://cdn.example.com/old.jpg", legacyTrack.artworkUrl)
        assertEquals(198.0, legacyTrack.durationSec ?: 0.0, 0.001)

        // 3. PlaylistFolder wire format emits iOS keys (icon + whole-second ISO-8601 createdAt) and reads legacy createdAtMs
        val syncDir = Files.createTempDirectory("xinran-wire-folder").toFile()
        try {
            val store = IncrementalCloudSyncStore(syncDir)
            store.recordFolder(PlaylistFolder(id = "f-1", name = "开车", accentHex = "#737AF5", playlistIds = listOf("p-1"), createdAtMs = 1_798_429_512_987L))
            val folderJsonStr = store.state.value.settings[IncrementalSyncSettingKey.playlistFolder("f-1")]!!.value!!
            val folderObj = json.parseToJsonElement(folderJsonStr).jsonObject
            assertEquals("folder.fill", folderObj["icon"]!!.jsonPrimitive.content)
            assertEquals("2026-12-28T03:45:12Z", folderObj["createdAt"]!!.jsonPrimitive.content)
            assertFalse(folderObj.containsKey("createdAtMs"))

            val legacyFolder = json.decodeFromString<SyncedPlaylistFolder>("""{"id":"f-old","name":"旧夹","createdAtMs":1700000000000}""")
            assertEquals(1_700_000_000_000L, legacyFolder.toPlaylistFolder().createdAtMs)
        } finally {
            syncDir.deleteRecursively()
        }

        // 4. LAN Handoff Track uses iOS wire keys + whole-second ISO-8601 timestamp
        val handoff = HandoffEnvelope(
            senderDeviceId = "android-1",
            senderName = "Pixel",
            senderRole = HandoffDeviceRole.ANDROID,
            command = HandoffCommand.HandoffPlay(track = track, positionSeconds = 12.0, autoplay = true)
        )
        val handoffJson = LanDeviceHandoffProtocol.encodeEnvelope(handoff).toString(Charsets.UTF_8)
        assertTrue(handoffJson.contains("\"sourceKind\":\"plugin\""))
        assertTrue(handoffJson.contains("\"artworkURL\":\"https://cdn.example.com/huahai.jpg\""))
        assertTrue(handoffJson.contains("\"duration\":264.5"))
        assertFalse(handoff.timestamp.contains('.'))
        val decodedHandoff = LanDeviceHandoffProtocol.decodeEnvelope(handoffJson.toByteArray(Charsets.UTF_8))
        val decodedTrack = (decodedHandoff.command as HandoffCommand.HandoffPlay).track
        assertEquals("https://cdn.example.com/huahai.jpg", decodedTrack.artworkUrl)
        assertEquals(264.5, decodedTrack.durationSec ?: 0.0, 0.001)
    }

    @Test
    fun credentialVaultEncryptsSecretsAtRestAcrossAllStores(): Unit = runBlocking {
        val dir = Files.createTempDirectory("xinran-cred-vault").toFile()
        try {
            // CloudSyncConfig
            val syncStore = IncrementalCloudSyncStore(dir)
            syncStore.updateConfig(
                CloudSyncConfig(
                    serverBaseUrl = "https://sync.example.com",
                    bearerToken = "super-secret-bearer-token",
                    webDavPassword = "super-secret-dav-pass",
                    e2eeEnabled = true,
                    e2eePassphrase = "super-secret-e2ee-pass"
                )
            )
            val syncDisk = File(dir, "cloud_sync_config.json").readText()
            assertFalse(syncDisk.contains("super-secret-bearer-token"))
            assertFalse(syncDisk.contains("super-secret-dav-pass"))
            assertFalse(syncDisk.contains("super-secret-e2ee-pass"))
            val reloadedSync = IncrementalCloudSyncStore(dir)
            assertEquals("super-secret-bearer-token", reloadedSync.config.value.bearerToken)
            assertEquals("super-secret-dav-pass", reloadedSync.config.value.webDavPassword)
            assertEquals("super-secret-e2ee-pass", reloadedSync.config.value.e2eePassphrase)

            // RemoteLibraryManager
            val remoteMgr = RemoteLibraryManager(dir)
            remoteMgr.addSource(
                RemoteSourceConfig(
                    id = "r1",
                    name = "NAS",
                    kind = RemoteSourceKind.WEBDAV,
                    baseUrl = "https://nas.local/dav",
                    username = "admin",
                    password = "remote-dav-secret-999"
                )
            )
            assertFalse(File(dir, "remote_sources.json").readText().contains("remote-dav-secret-999"))
            assertEquals("remote-dav-secret-999", RemoteLibraryManager(dir).sources.value.first().password)

            // OpenListConfigStore
            val openListStore = OpenListConfigStore(dir)
            openListStore.upsert(
                OpenListConfig(id = "ol1", name = "AList", baseUrl = "https://alist.example.com", username = "u", password = "openlist-secret-888")
            )
            assertFalse(File(dir, "openlist_sources.json").readText().contains("openlist-secret-888"))
            assertEquals("openlist-secret-888", OpenListConfigStore(dir).configs.value.first().password)

            // NetworkProxyRoutingStore
            val proxyStore = NetworkProxyRoutingStore(dir)
            proxyStore.addRule(
                NetworkRoutingRule(
                    id = "pr1",
                    name = "Proxy",
                    proxyKind = NetworkProxyKind.HTTP,
                    proxyHost = "127.0.0.1",
                    proxyPort = 7890,
                    username = "u",
                    password = "proxy-secret-777"
                )
            )
            assertFalse(File(dir, "network_proxy_routing_rules.json").readText().contains("proxy-secret-777"))
            assertEquals("proxy-secret-777", NetworkProxyRoutingStore(dir).rules.value.first().password)

            // SmbShareConfigStore
            val smbStore = SmbShareConfigStore(dir)
            smbStore.upsert(
                SmbShareConfig(id = "smb1", name = "NAS SMB", smbUrl = "smb://192.168.1.10/music", username = "u", password = "smb-secret-666")
            )
            assertFalse(File(dir, "smb_shares.json").readText().contains("smb-secret-666"))
            assertEquals("smb-secret-666", SmbShareConfigStore(dir).shares.value.first().password)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun webDavPrefixCollisionRejectedAndTranscodeHelperBuildsSubsonicUrl(): Unit = runBlocking {
        val dir = Files.createTempDirectory("xinran-webdav-sec").toFile()
        try {
            val mgr = RemoteLibraryManager(dir)
            val dav = RemoteSourceConfig(
                id = "dav-sec",
                name = "Home NAS",
                kind = RemoteSourceKind.WEBDAV,
                baseUrl = "https://nas.local/dav",
                username = "alice",
                password = "secret"
            )
            val subsonic = RemoteSourceConfig(
                id = "sub-1",
                name = "Navidrome",
                kind = RemoteSourceKind.OPENSUBSONIC,
                baseUrl = "https://navi.example.com",
                username = "alice",
                password = "pw"
            )
            mgr.addSource(dav)
            mgr.addSource(subsonic)

            // Exact host + normalized port + path boundary allowed
            assertTrue(mgr.resolveRemoteHeaders("https://NAS.LOCAL:443/dav/albums/track.flac").containsKey("Authorization"))

            // Prefix collisions and dot-segment traversals MUST be rejected
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local.evil.com/dav/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local/dav2/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("http://nas.local/dav/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local:8443/dav/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local/dav/../secret/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local/dav/%2e%2e/secret/track.flac").isEmpty())
            assertTrue(mgr.resolveRemoteHeaders("https://nas.local/dav/%2e%2e%2fsecret/track.flac").isEmpty())

            // parseWebDavXml MUST reject cross-origin, prefix-colliding, and dot-segment traversal hrefs
            val xml = """
                <D:multistatus xmlns:D="DAV:">
                  <D:response><D:href>https://nas.local/dav/good.flac</D:href></D:response>
                  <D:response><D:href>https://nas.local.evil.com/dav/steal.flac</D:href></D:response>
                  <D:response><D:href>https://nas.local/dav2/sibling.flac</D:href></D:response>
                  <D:response><D:href>/dav/../secret/escape.flac</D:href></D:response>
                  <D:response><D:href>/dav/%2e%2e/secret/escape2.flac</D:href></D:response>
                </D:multistatus>
            """.trimIndent()
            val entries = RemoteLibraryManager.parseWebDavXml(xml, dav, "/dav", mgr.authHeadersFor(dav))
            assertEquals(1, entries.size)
            assertEquals("good.flac", entries[0].name)

            // Transcode helper wires RemoteTranscodePolicyStore
            val policyStore = RemoteTranscodePolicyStore(dir)
            policyStore.updatePolicy(
                RemoteTranscodePolicy(enabled = true, cellularCodec = RemoteAudioCodec.OPUS, cellularBitrateKbps = 128)
            )
            val transcoded = mgr.resolveTranscodedStreamUrl(
                streamUrl = "https://navi.example.com/rest/stream?u=alice&id=song-99",
                transcodePolicyStore = policyStore,
                isCellularOverride = true
            )
            assertTrue(transcoded.contains("format=opus"))
            assertTrue(transcoded.contains("maxBitRate=128"))
            assertTrue(transcoded.contains("id=song-99"))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun smbPathTraversalRejectedAndTrackIdIsTokenless(): Unit = runBlocking {
        // Traversal, dot segments, null byte, and escaping baseSubpath MUST throw InvalidPath
        val badPaths = listOf(
            "../secret.flac" to "",
            "FLAC/../../etc/passwd" to "FLAC",
            "FLAC/./song.flac" to "FLAC",
            "FLAC/song\u0000.flac" to "FLAC",
            "OtherDir/song.flac" to "FLAC"
        )
        for ((raw, base) in badPaths) {
            try {
                SmbLanClient.normalizeSmbRelativePath(raw, base)
                fail("Expected InvalidPath for raw=$raw base=$base")
            } catch (_: Smb2Exception.InvalidPath) {
                // expected
            }
        }
        assertEquals("FLAC\\Album\\song.flac", SmbLanClient.normalizeSmbRelativePath("FLAC/Album/song.flac", "FLAC"))

        // Track.id MUST be tokenless logical ID, and resolvePlaybackUrl mints tokenized loopback URL
        val proxy = SmbLocalStreamProxy()
        try {
            val cfg = SmbShareConfig(id = "share-1", name = "NAS", smbUrl = "smb://192.168.1.10/music", basePath = "/FLAC")
            val entry = Smb2DirectoryEntry(name = "晴天.flac", size = 1024L, fileAttributes = 0L)
            val track = proxy.makeTrack(cfg, "FLAC/晴天.flac", entry)
            assertNotNull(track)
            assertEquals("smb://share-1/FLAC/晴天.flac", track!!.id)
            assertFalse(track.id.contains("token="))

            val playbackUrl = proxy.resolvePlaybackUrl(track.id)
            assertNotNull(playbackUrl)
            assertTrue(playbackUrl!!.startsWith("http://127.0.0.1:"))
            assertTrue(playbackUrl.contains("token="))
            assertNull(proxy.resolvePlaybackUrl("smb://share-1/FLAC/../../etc/passwd"))
            assertNull(proxy.resolvePlaybackUrl("smb://share-1/Other/song.flac"))
        } finally {
            proxy.stop()
        }
    }

    @Test
    fun httpBridgeBlocksPrivateHostsAndPluginStudioPreventsWrapperEscape(): Unit = runBlocking {
        // 1. HttpBridgeClient blocks loopback/private/CGNAT/ULA/IPv4-mapped IPv6 hosts
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("localhost"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("127.0.0.1"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("192.168.1.5"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("100.64.0.1"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("0.0.0.0"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("fc00::1"))
        assertTrue(OkHttpBridgeClient.isBlockedPrivateHost("::ffff:127.0.0.1"))

        val bridge = OkHttpBridgeClient()
        try {
            bridge.send(BridgeHttpRequest(url = "http://127.0.0.1:8080/secret"))
            fail("Expected IOException blocking loopback host")
        } catch (_: java.io.IOException) {
            // expected
        }

        // 2. PluginProtocolValidator rejects wrapper-escape payload without executing infinite loop
        val escapePayload = """
            // @name EvilEscape
            // @version 1.0.0
            globalThis.MusicPlugin = { getMusicUrl() { return ""; } };
            }); while(true){} (function(){
        """.trimIndent()
        val report = PluginProtocolValidator.validate(escapePayload, checkJsSyntaxWithQuickJs = true)
        assertFalse(report.isInstallable)
        assertTrue(report.diagnostics.any { it.code == "JS_SYNTAX_ERROR" })
    }
}
