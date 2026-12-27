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
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.remote.NetworkProxyKind
import com.hjz101.music.remote.NetworkProxyRoutingStore
import com.hjz101.music.remote.NetworkRouteScope
import com.hjz101.music.remote.NetworkRoutingRule
import com.hjz101.music.remote.OpenListConfig
import com.hjz101.music.remote.OpenListException
import com.hjz101.music.remote.OpenListProvider
import com.hjz101.music.remote.RemoteAudioCodec
import com.hjz101.music.remote.RemoteMediaServerType
import com.hjz101.music.remote.RemoteOfflineSyncActionType
import com.hjz101.music.remote.RemoteOfflineSyncEvent
import com.hjz101.music.remote.RemoteOfflineSyncQueueStore
import com.hjz101.music.remote.RemoteTranscodePolicy
import com.hjz101.music.remote.RemoteTranscodeUrlBuilder
import com.hjz101.music.remote.Smb2Crypto
import com.hjz101.music.remote.Smb2Endpoint
import com.hjz101.music.remote.Smb2Exception
import com.hjz101.music.remote.Smb2Header
import com.hjz101.music.remote.SmbLocalStreamProxy
import com.hjz101.music.sync.BackupCryptoException
import com.hjz101.music.sync.BackupKdfMode
import com.hjz101.music.sync.EncryptedBackupEngine
import com.hjz101.music.sync.HandoffCommand
import com.hjz101.music.sync.HandoffDeviceRole
import com.hjz101.music.sync.HandoffEnvelope
import com.hjz101.music.sync.IncrementalCloudSyncClient
import com.hjz101.music.sync.IncrementalSyncMerger
import com.hjz101.music.sync.IncrementalSyncState
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import com.hjz101.music.sync.LivePlaybackHandoffState
import com.hjz101.music.sync.LwwFavoriteEntry
import com.hjz101.music.sync.LwwKeyValueEntry
import com.hjz101.music.sync.LwwPlaylistEntry
import kotlinx.coroutines.runBlocking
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
}
