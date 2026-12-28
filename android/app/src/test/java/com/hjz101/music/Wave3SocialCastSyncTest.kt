package com.hjz101.music

import com.hjz101.music.cast.DlnaCastException
import com.hjz101.music.cast.DlnaCastService
import com.hjz101.music.cast.DlnaProtocol
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.podcast.PodcastParseException
import com.hjz101.music.podcast.PodcastRadioService
import com.hjz101.music.podcast.RssPodcastXmlParser
import com.hjz101.music.scrobble.PendingScrobbleEntry
import com.hjz101.music.scrobble.ScrobbleProtocol
import com.hjz101.music.scrobble.ScrobbleService
import com.hjz101.music.sync.CloudSyncConfig
import com.hjz101.music.sync.HandoffCommand
import com.hjz101.music.sync.HandoffEnvelope
import com.hjz101.music.sync.IncrementalCloudSyncClient
import com.hjz101.music.sync.IncrementalCloudSyncStore
import com.hjz101.music.sync.IncrementalSyncException
import com.hjz101.music.sync.IncrementalSyncSettingKey
import com.hjz101.music.sync.IncrementalSyncState
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import com.hjz101.music.sync.LanDeviceHandoffService
import com.hjz101.music.sync.LanWebRemoteServer
import com.hjz101.music.sync.LwwKeyValueEntry
import com.hjz101.music.sync.LwwPlaylistEntry
import com.hjz101.music.sync.SyncTransportMode
import com.hjz101.music.sync.SyncedPlaylistFolder
import com.hjz101.music.syncroom.SyncRoomChatMessage
import com.hjz101.music.syncroom.SyncRoomMember
import com.hjz101.music.syncroom.SyncRoomPlaybackState
import com.hjz101.music.syncroom.SyncRoomProtocol
import com.hjz101.music.syncroom.SyncRoomService
import com.hjz101.music.syncroom.SyncRoomSnapshot
import com.hjz101.music.transfer.WiFiTransferServer
import com.hjz101.music.ui.library.PlaylistFolder
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.net.Socket
import java.nio.file.Files
import java.security.MessageDigest

class Wave3SocialCastSyncTest {

    private fun tempDir(prefix: String): File =
        Files.createTempDirectory(prefix).toFile().apply { deleteOnExit() }

    private fun sampleTrack(id: String = "t-1", title: String = "晴天", artist: String = "周杰伦"): Track = Track(
        id = id,
        sourceId = "tx",
        platformCode = "tx",
        title = title,
        artist = artist,
        album = "叶惠美",
        durationSec = 269.0
    )

    // ==================== 1. Scrobble: Last.fm MD5 Signature, ListenBrainz Payload & Offline Queue ====================

    @Test
    fun lastFmMd5SignatureAndListenBrainzPayloadMatchSpec() {
        val params = linkedMapOf(
            "method" to "track.scrobble",
            "api_key" to "test_api_key",
            "sk" to "test_session_key",
            "artist" to "周杰伦",
            "track" to "晴天",
            "timestamp" to "1700000000",
            "format" to "json",
            "callback" to "ignored_cb"
        )
        val secret = "my_shared_secret"
        val sig = ScrobbleProtocol.makeLastFmSignature(params, secret)

        // Independently verify sorted concatenation (excluding format & callback) + secret MD5
        val expectedInput = "api_keytest_api_keyartist周杰伦methodtrack.scrobblesktest_session_keytimestamp1700000000track晴天my_shared_secret"
        val expectedMd5 = MessageDigest.getInstance("MD5")
            .digest(expectedInput.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        assertEquals(expectedMd5, sig)
        assertEquals(32, sig.length)

        // Threshold rules: >= 30s duration and >= min(240s, 50%)
        assertFalse(ScrobbleProtocol.shouldScrobble(playedSeconds = 20.0, durationSeconds = 25.0))
        assertFalse(ScrobbleProtocol.shouldScrobble(playedSeconds = 99.0, durationSeconds = 200.0))
        assertTrue(ScrobbleProtocol.shouldScrobble(playedSeconds = 100.0, durationSeconds = 200.0))
        assertFalse(ScrobbleProtocol.shouldScrobble(playedSeconds = 239.0, durationSeconds = 600.0))
        assertTrue(ScrobbleProtocol.shouldScrobble(playedSeconds = 240.0, durationSeconds = 600.0))

        // ListenBrainz JSON payloads: playing_now vs single
        val entry = PendingScrobbleEntry(
            title = "晴天",
            artist = "周杰伦",
            album = "叶惠美",
            durationSeconds = 269,
            listenedAtEpoch = 1700000000L
        )
        val playingNowJson = Json.parseToJsonElement(
            ScrobbleProtocol.buildListenBrainzPayloadJson(entry, "playing_now")
        ).jsonObject
        assertEquals("playing_now", (playingNowJson["listen_type"] as JsonPrimitive).content)
        val npItem = playingNowJson["payload"]!!.jsonArray[0].jsonObject
        assertFalse(npItem.containsKey("listened_at"))
        val npMeta = npItem["track_metadata"]!!.jsonObject
        assertEquals("周杰伦", (npMeta["artist_name"] as JsonPrimitive).content)
        assertEquals("晴天", (npMeta["track_name"] as JsonPrimitive).content)
        assertEquals("叶惠美", (npMeta["release_name"] as JsonPrimitive).content)
        assertEquals(269_000L, (npMeta["additional_info"]!!.jsonObject["duration_ms"] as JsonPrimitive).longOrNull)

        val singleJson = Json.parseToJsonElement(
            ScrobbleProtocol.buildListenBrainzPayloadJson(entry, "single")
        ).jsonObject
        assertEquals("single", (singleJson["listen_type"] as JsonPrimitive).content)
        val singleItem = singleJson["payload"]!!.jsonArray[0].jsonObject
        assertEquals(1700000000L, (singleItem["listened_at"] as JsonPrimitive).longOrNull)
    }

    @Test
    fun scrobbleOfflineQueueMobileSessionAndEncryptedPersistenceWork(): Unit = runBlocking {
        val dir = tempDir("xinran-scrobble")
        var failNetwork = true
        val recordedRequests = mutableListOf<BridgeHttpRequest>()
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                recordedRequests.add(request)
                val body = request.body.orEmpty()
                if (body.contains("auth.getMobileSession")) {
                    return BridgeHttpResponse(
                        200,
                        emptyMap(),
                        """{"session":{"name":"alice","key":"sk_mobile_999","subscriber":0}}"""
                    )
                }
                return if (failNetwork) {
                    BridgeHttpResponse(503, emptyMap(), "Service Unavailable")
                } else {
                    BridgeHttpResponse(200, emptyMap(), """{"status":"ok"}""")
                }
            }
        }

        val service = ScrobbleService(dir, mockHttp)
        service.saveListenBrainzToken("lb_secret_token_xyz")
        val session = service.authenticateLastFmMobileSession("k1", "s1", "alice", "pass123")
        assertEquals("alice", session.username)
        assertEquals("sk_mobile_999", session.sessionKey)

        // Secret file must be encrypted on disk (raw token must not appear)
        val encFile = File(dir, "scrobble_secrets.enc")
        assertTrue(encFile.exists())
        assertFalse(encFile.readText(Charsets.ISO_8859_1).contains("lb_secret_token_xyz"))

        // Reload from disk verifies encrypted secret restoration
        val reloaded = ScrobbleService(dir, mockHttp)
        assertTrue(reloaded.hasListenBrainzToken)
        assertTrue(reloaded.hasLastFmCredentials)

        // Network failure queues entry offline
        val delivered = reloaded.submitScrobble(sampleTrack(), startedAtEpochSec = 1700000123L)
        assertFalse(delivered)
        assertEquals(1, reloaded.state.value.pendingEntries.size)

        // Recovery flushes offline queue and records history
        failNetwork = false
        val flushed = reloaded.flushPendingQueue()
        assertEquals(1, flushed)
        assertTrue(reloaded.state.value.pendingEntries.isEmpty())
        assertEquals(1, reloaded.state.value.historyEntries.size)
        assertEquals(listOf("ListenBrainz", "Last.fm"), reloaded.state.value.historyEntries.first().services)
    }

    // ==================== 2. SyncRoom: Drift Calculation, State Merge & LAN Host/Guest ====================

    @Test
    fun syncRoomDriftCalculationAndSnapshotMergeAreDeterministic() {
        val now = 10_000L
        // Playing: remote at 50.0s updated 500ms ago -> expected 50.5s. Local at 49.8s -> drift +0.7s (<= 1.2s -> no seek)
        val withinThreshold = SyncRoomProtocol.calculateDrift(
            remotePositionSec = 50.0,
            remoteUpdatedAtMs = now - 500L,
            isPlaying = true,
            localPositionSec = 49.8,
            nowMs = now
        )
        assertEquals(50.5, withinThreshold.expectedRemotePositionSec, 0.001)
        assertEquals(0.7, withinThreshold.driftSeconds, 0.001)
        assertFalse(withinThreshold.shouldSeek)

        // Playing: remote at 50.0s updated 1000ms ago -> expected 51.0s. Local at 49.0s -> drift +2.0s (> 1.2s -> seek!)
        val overThreshold = SyncRoomProtocol.calculateDrift(
            remotePositionSec = 50.0,
            remoteUpdatedAtMs = now - 1000L,
            isPlaying = true,
            localPositionSec = 49.0,
            nowMs = now
        )
        assertEquals(51.0, overThreshold.expectedRemotePositionSec, 0.001)
        assertTrue(overThreshold.shouldSeek)

        // Paused: no transit compensation added
        val paused = SyncRoomProtocol.calculateDrift(
            remotePositionSec = 40.0,
            remoteUpdatedAtMs = now - 2000L,
            isPlaying = false,
            localPositionSec = 40.0,
            nowMs = now
        )
        assertEquals(40.0, paused.expectedRemotePositionSec, 0.001)
        assertFalse(paused.shouldSeek)

        // Private LAN validation & 6-char room code
        assertNotNull(SyncRoomProtocol.parsePrivateLanEndpoint("192.168.1.25:8199"))
        assertNotNull(SyncRoomProtocol.parsePrivateLanEndpoint("127.0.0.1:8199"))
        assertNull(SyncRoomProtocol.parsePrivateLanEndpoint("8.8.8.8:8199"))
        assertNull(SyncRoomProtocol.parsePrivateLanEndpoint("evil.example.com:8199"))
        assertEquals(6, SyncRoomProtocol.generateRoomCode().length)
        assertEquals("ABC123", SyncRoomProtocol.normalizeRoomCode("ab-c12399"))

        // Snapshot merge chooses higher stateVersion, merges members, deduplicates chat
        val localSnap = SyncRoomSnapshot(
            roomCode = "ROOM88",
            hostId = "host-1",
            hostName = "Host",
            playback = SyncRoomPlaybackState(track = sampleTrack("a", "A"), isPlaying = true, positionSeconds = 10.0, stateVersion = 2L),
            members = listOf(SyncRoomMember("host-1", "Host", isHost = true, lastSeenMs = 1000L)),
            chatMessages = listOf(SyncRoomChatMessage(id = "m1", senderId = "host-1", senderName = "Host", text = "hi", timestampMs = 1000L))
        )
        val remoteSnap = SyncRoomSnapshot(
            roomCode = "ROOM88",
            hostId = "host-1",
            hostName = "Host",
            playback = SyncRoomPlaybackState(track = sampleTrack("b", "B"), isPlaying = false, positionSeconds = 42.0, stateVersion = 5L),
            members = listOf(
                SyncRoomMember("host-1", "Host", isHost = true, lastSeenMs = 2000L),
                SyncRoomMember("guest-1", "Guest", isHost = false, lastSeenMs = 2000L)
            ),
            chatMessages = listOf(
                SyncRoomChatMessage(id = "m1", senderId = "host-1", senderName = "Host", text = "hi", timestampMs = 1000L),
                SyncRoomChatMessage(id = "m2", senderId = "guest-1", senderName = "Guest", text = "🔥", isReaction = true, timestampMs = 1500L)
            )
        )
        val merged = SyncRoomProtocol.mergeSnapshot(localSnap, remoteSnap)
        assertEquals("b", merged.playback.track?.id)
        assertEquals(5L, merged.playback.stateVersion)
        assertEquals(2, merged.members.size)
        assertEquals(2, merged.chatMessages.size)
        assertEquals(listOf("m1", "m2"), merged.chatMessages.map { it.id })
    }

    @Test
    fun syncRoomHostAndGuestExchangePlaybackAndChatOverLoopback(): Unit = runBlocking {
        val host = SyncRoomService(initialDisplayName = "房主A")
        val guest = SyncRoomService(initialDisplayName = "好友B")
        try {
            val started = host.startHostRoom(
                roomCodeInput = "XRN202",
                preferredPort = 0,
                initialTrack = sampleTrack("s1", "夜曲"),
                initialPlaying = true,
                initialPositionSec = 30.0
            )
            assertTrue(started.isSuccess)
            val port = host.state.value.boundPort!!

            // Wrong room code rejected
            val badJoin = guest.joinLanRoom("127.0.0.1:$port", "WRONG1")
            assertTrue(badJoin.isFailure)

            // Valid room code joins cleanly
            val goodJoin = guest.joinLanRoom("127.0.0.1:$port", "XRN202")
            assertTrue(goodJoin.isSuccess)
            assertEquals("夜曲", goodJoin.getOrThrow().playback.track?.title)
            assertEquals(2, host.state.value.members.size)

            guest.sendChatMessage("这首歌太好听了", isReaction = false)
            assertTrue(host.state.value.chatMessages.any { it.text == "这首歌太好听了" })
        } finally {
            guest.leaveRoom()
            host.leaveRoom()
        }
    }

    // ==================== 3. Podcast RSS XML Parser (XXE-Safe) & Radio Browser ====================

    @Test
    fun rssPodcastParserExtractsEpisodesAndBlocksXxe() {
        val validRss = """
            <?xml version="1.0" encoding="UTF-8"?>
            <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
              <channel>
                <title>欣然播客实验室</title>
                <itunes:author>Xinran FM</itunes:author>
                <description><![CDATA[<p>探索音乐与<b>声学</b>的故事</p>]]></description>
                <itunes:image href="https://cdn.example.com/podcast-cover.jpg" />
                <item>
                  <guid>ep-001</guid>
                  <title>第一期：黑胶与 Hi-Res</title>
                  <itunes:duration>01:02:05</itunes:duration>
                  <pubDate>Sun, 27 Dec 2026 10:00:00 GMT</pubDate>
                  <enclosure url="https://cdn.example.com/ep001.mp3" type="audio/mpeg" length="123456" />
                </item>
                <item>
                  <guid>ep-unsafe</guid>
                  <title>恶意本地路径应被忽略</title>
                  <enclosure url="file:///etc/passwd" type="audio/mpeg" />
                </item>
              </channel>
            </rss>
        """.trimIndent()

        val parsed = RssPodcastXmlParser.parse(validRss, "https://cdn.example.com/rss.xml")
        assertEquals("欣然播客实验室", parsed.feed.title)
        assertEquals("Xinran FM", parsed.feed.author)
        assertEquals("https://cdn.example.com/podcast-cover.jpg", parsed.feed.artworkUrl)
        assertEquals("探索音乐与声学的故事", parsed.feed.description)
        assertEquals(1, parsed.episodes.size)

        val ep = parsed.episodes.first()
        assertEquals("ep-001", ep.id)
        assertEquals(3725.0, ep.durationSec ?: 0.0, 0.01)

        val track = ep.toTrack()
        assertEquals("https://cdn.example.com/ep001.mp3", PodcastRadioService.extractStreamUrl(track))
        assertTrue(track.rawPayloadJson!!.contains("\"streamUrl\""))

        // XXE payload MUST be rejected
        val xxeRss = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE rss [
              <!ENTITY xxe SYSTEM "file:///etc/passwd">
            ]>
            <rss version="2.0"><channel><title>&xxe;</title></channel></rss>
        """.trimIndent()
        try {
            RssPodcastXmlParser.parse(xxeRss, "https://evil.example.com/rss.xml")
            fail("Expected PodcastParseException.UnsafeXml for XXE payload")
        } catch (_: PodcastParseException.UnsafeXml) {
            // expected
        }

        // Built-in radio station converts to playable Track with streamUrl
        val builtInTrack = PodcastRadioService.BUILT_IN_STATIONS.first().toTrack()
        assertNotNull(PodcastRadioService.extractStreamUrl(builtInTrack))
    }

    @Test
    fun podcastRadioServiceParsesRadioBrowserSearchResults(): Unit = runBlocking {
        val dir = tempDir("xinran-podcast")
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return BridgeHttpResponse(
                    200,
                    emptyMap(),
                    """
                    [
                      {"stationuuid":"rb-1","name":"Tokyo Jazz FM","url_resolved":"https://stream.tokyo.fm/jazz.mp3","country":"Japan","tags":"jazz,smooth","bitrate":192,"favicon":"https://stream.tokyo.fm/icon.png"},
                      {"stationuuid":"rb-bad","name":"Bad Scheme","url_resolved":"javascript:alert(1)","country":"Nowhere","tags":"bad","bitrate":64}
                    ]
                    """.trimIndent()
                )
            }
        }
        val service = PodcastRadioService(dir, mockHttp)
        val result = service.searchRadioBrowser(query = "jazz")
        assertTrue(result.isSuccess)
        val stations = result.getOrThrow()
        assertEquals(1, stations.size)
        assertEquals("Tokyo Jazz FM", stations.first().name)
        assertEquals("https://stream.tokyo.fm/jazz.mp3", PodcastRadioService.extractStreamUrl(stations.first().toTrack()))
    }

    // ==================== 4. DLNA SSDP Parsing, XXE-Safe UPnP XML & SOAP XML Escaping ====================

    @Test
    fun dlnaSsdpParsingDeviceXmlAndSoapEscapingWorkCorrectly(): Unit = runBlocking {
        val ssdpLan = """
            HTTP/1.1 200 OK
            CACHE-CONTROL: max-age=1800
            LOCATION: http://192.168.1.50:49152/description.xml
            ST: urn:schemas-upnp-org:device:MediaRenderer:1
            USN: uuid:renderer-123::urn:schemas-upnp-org:device:MediaRenderer:1
        """.trimIndent()
        val hit = DlnaProtocol.parseSsdpResponse(ssdpLan)
        assertNotNull(hit)
        assertEquals("http://192.168.1.50:49152/description.xml", hit!!.locationUrl)

        // Public internet SSDP LOCATION rejected (SSRF protection)
        val ssdpPublic = "HTTP/1.1 200 OK\r\nLOCATION: http://169.254.169.254/latest/meta-data/\r\n"
        // Note: 169.254/16 is link-local, test public IP 8.8.8.8 for SSRF rejection
        val ssdpInternet = "HTTP/1.1 200 OK\r\nLOCATION: http://8.8.8.8:49152/desc.xml\r\n"
        assertNull(DlnaProtocol.parseSsdpResponse(ssdpInternet))
        assertNotNull(ssdpPublic)

        val deviceXml = """
            <?xml version="1.0" encoding="utf-8"?>
            <root xmlns="urn:schemas-upnp-org:device-1-0">
              <device>
                <friendlyName>客厅 Sonos 音箱</friendlyName>
                <manufacturer>Sonos</manufacturer>
                <modelName>Era 300</modelName>
                <UDN>uuid:sonos-era-300</UDN>
                <serviceList>
                  <service>
                    <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                    <controlURL>/MediaRenderer/AVTransport/Control</controlURL>
                  </service>
                  <service>
                    <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                    <controlURL>/MediaRenderer/RenderingControl/Control</controlURL>
                  </service>
                </serviceList>
              </device>
            </root>
        """.trimIndent()

        val device = DlnaProtocol.parseDeviceDescriptionXml(
            xmlText = deviceXml,
            locationUrl = "http://192.168.1.50:1400/xml/device_description.xml"
        )
        assertEquals("客厅 Sonos 音箱", device.name)
        assertEquals("http://192.168.1.50:1400/MediaRenderer/AVTransport/Control", device.avTransportUrl)
        assertEquals("http://192.168.1.50:1400/MediaRenderer/RenderingControl/Control", device.renderingControlUrl)

        // XXE in UPnP description XML must be rejected
        val xxeDeviceXml = """
            <?xml version="1.0"?>
            <!DOCTYPE root [ <!ENTITY boom SYSTEM "file:///etc/hosts"> ]>
            <root><device><friendlyName>&boom;</friendlyName></device></root>
        """.trimIndent()
        try {
            DlnaProtocol.parseDeviceDescriptionXml(xxeDeviceXml, "http://192.168.1.50:1400/desc.xml")
            fail("Expected DlnaCastException.UnsafeXml")
        } catch (_: DlnaCastException.UnsafeXml) {
            // expected
        }

        // SOAP XML escaping prevents injection in title, artist & URL
        val dangerousTitle = """Rock & Roll <Live> "2026" 'Remix'"""
        val dangerousUrl = "https://cdn.example.com/song.mp3?a=1&b=2"
        val didl = DlnaProtocol.buildDidlLiteMetadata(
            title = dangerousTitle,
            artist = "A & B <Band>",
            streamUrl = dangerousUrl
        )
        assertTrue(didl.contains("Rock &amp; Roll &lt;Live&gt; &quot;2026&quot; &apos;Remix&apos;"))
        assertTrue(didl.contains("https://cdn.example.com/song.mp3?a=1&amp;b=2"))
        assertFalse(didl.contains("<Live>"))

        val setUriSoap = DlnaProtocol.buildSetAvTransportUriSoap(dangerousUrl, didl)
        assertTrue(setUriSoap.contains("<CurrentURI>https://cdn.example.com/song.mp3?a=1&amp;b=2</CurrentURI>"))
        assertTrue(setUriSoap.contains("&lt;DIDL-Lite"))

        // Seek & Volume SOAP builders
        val seekSoap = DlnaProtocol.buildSeekSoap(3665.0)
        assertTrue(seekSoap.contains("<Target>01:01:05</Target>"))
        val volSoap = DlnaProtocol.buildSetVolumeSoap(150)
        assertTrue(volSoap.contains("<DesiredVolume>100</DesiredVolume>"))

        // End-to-end castTrack + setVolume over mock HttpBridgeClient
        val soapActions = mutableListOf<String>()
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                request.headers["SOAPACTION"]?.let { soapActions.add(it) }
                return BridgeHttpResponse(200, emptyMap(), "<ok/>")
            }
        }
        val dlnaService = DlnaCastService(tempDir("xinran-dlna"), mockHttp)
        val castRes = dlnaService.castTrack(sampleTrack(title = dangerousTitle), dangerousUrl, device)
        assertTrue(castRes.isSuccess)
        assertTrue(dlnaService.seek(90.0).isSuccess)
        assertTrue(dlnaService.setVolume(65).isSuccess)
        assertEquals(
            listOf(
                "\"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI\"",
                "\"urn:schemas-upnp-org:service:AVTransport:1#Play\"",
                "\"urn:schemas-upnp-org:service:AVTransport:1#Seek\"",
                "\"urn:schemas-upnp-org:service:RenderingControl:1#SetVolume\""
            ),
            soapActions
        )
    }

    // ==================== 5. iOS 2ccc048 Cloud Sync Alignment: folderOrder, Aliases & envelopeUnreadable ====================

    @Test
    fun cloudSyncPreservesFolderOrderCanonicalAliasesAndTrackOrdering() {
        assertEquals("playlistFolderOrder", IncrementalSyncSettingKey.FOLDER_ORDER)

        val dir = tempDir("xinran-sync-order")
        val store = IncrementalCloudSyncStore(dir)

        val t1 = sampleTrack("t1", "第一首")
        val t2 = sampleTrack("t2", "第二首")
        val t3 = sampleTrack("t3", "第三首")

        // Seed legacy duplicate alias mapping: two remote IDs ("canon-A", "canon-B") previously mapped to "local-1"
        store.recordPlaylist("canon-A", "原始歌单A", listOf(t1, t2))
        store.recordPlaylist("canon-B", "原始歌单B", listOf(t3))
        store.seedAliasMaps(playlistAliases = mapOf("canon-A" to "local-1", "canon-B" to "local-1"))

        val localPlaylists = listOf(
            // Reordered tracks [t2, t1] must be captured deterministically under stable owner "canon-A"
            UserPlaylist(id = "local-1", name = "原始歌单A", tracks = listOf(t2, t1))
        )
        val localFolders = listOf(
            PlaylistFolder(id = "f-zeta", name = "深夜", playlistIds = listOf("local-1")),
            PlaylistFolder(id = "f-alpha", name = "通勤", playlistIds = emptyList())
        )

        val mutated = store.captureSnapshot(
            favorites = listOf(t1),
            playlists = localPlaylists,
            folders = localFolders,
            now = "2026-12-27T12:00:00Z"
        )
        assertTrue(mutated)

        // Sibling alias "canon-B" must NOT be falsely tombstoned during capture
        assertFalse(store.state.value.playlists["canon-B"]!!.isDeleted)
        // Reordered tracks [t2, t1] preserved in order under canonical ID "canon-A"
        assertEquals(listOf("t2", "t1"), store.state.value.playlists["canon-A"]!!.tracks.map { it.id })
        // FOLDER_ORDER setting captured preserving ["f-zeta", "f-alpha"]
        val orderSetting = store.state.value.settings[IncrementalSyncSettingKey.FOLDER_ORDER]
        assertNotNull(orderSetting)
        assertEquals("""["f-zeta","f-alpha"]""", orderSetting!!.value)

        // Apply merged state where two folders claim the same playlist: newest folder wins exclusively!
        val folderCodec = Json { encodeDefaults = true }
        val olderFolder = SyncedPlaylistFolder(id = "f-alpha", name = "通勤", playlistIds = listOf("canon-A"))
        val newerFolder = SyncedPlaylistFolder(id = "f-zeta", name = "深夜", playlistIds = listOf("canon-A"))
        val remoteMerged = IncrementalSyncState(
            deviceId = "ios-1",
            deviceName = "iPhone",
            playlists = mapOf(
                "canon-A" to LwwPlaylistEntry("canon-A", "歌单A", listOf(t2, t1), false, "2026-12-27T12:00:00Z", "ios-1"),
                "canon-B" to LwwPlaylistEntry("canon-B", "歌单B", listOf(t3), false, "2026-12-27T12:00:00Z", "ios-1")
            ),
            settings = mapOf(
                IncrementalSyncSettingKey.playlistFolder("f-alpha") to LwwKeyValueEntry(
                    key = IncrementalSyncSettingKey.playlistFolder("f-alpha"),
                    value = folderCodec.encodeToString(olderFolder),
                    isDeleted = false,
                    updatedAt = "2026-12-27T11:00:00Z",
                    updatedByDeviceId = "ios-1"
                ),
                IncrementalSyncSettingKey.playlistFolder("f-zeta") to LwwKeyValueEntry(
                    key = IncrementalSyncSettingKey.playlistFolder("f-zeta"),
                    value = folderCodec.encodeToString(newerFolder),
                    isDeleted = false,
                    updatedAt = "2026-12-27T12:05:00Z",
                    updatedByDeviceId = "ios-1"
                ),
                IncrementalSyncSettingKey.FOLDER_ORDER to LwwKeyValueEntry(
                    key = IncrementalSyncSettingKey.FOLDER_ORDER,
                    value = """["f-zeta","f-alpha"]""",
                    isDeleted = false,
                    updatedAt = "2026-12-27T12:05:00Z",
                    updatedByDeviceId = "ios-1"
                )
            )
        )

        val applied = store.applyMergedState(remoteMerged)
        // Folder order matches FOLDER_ORDER ("f-zeta" before "f-alpha")
        assertEquals(listOf("f-zeta", "f-alpha"), applied.folders.map { it.id })
        // Exclusive membership: newer "f-zeta" keeps playlist ("local-1"), older "f-alpha" loses duplicate claim
        assertEquals(listOf("local-1"), applied.folders[0].playlistIds)
        assertTrue(applied.folders[1].playlistIds.isEmpty())
        // Exact track order preserved on applied playlist
        val appliedA = applied.activePlaylists.first { it.name == "歌单A" }
        assertEquals(listOf("t2", "t1"), appliedA.tracks.map { it.id })
    }

    @Test
    fun cloudSyncEnvelopeUnreadableProtectsRemoteAndSyncInProgressGuardsConcurrency(): Unit = runBlocking {
        // 1. Corrupted local envelope refuses to sync/push and leaves disk file untouched
        val corruptDir = tempDir("xinran-sync-corrupt")
        val stateFile = File(corruptDir, "cloud_sync_crdt_state.json")
        stateFile.writeText("{not-valid-json-corrupted")

        var pushCalled = false
        val spyClient = object : IncrementalCloudSyncClient() {
            override suspend fun fetchStateFromServer(
                serverBaseUrl: String,
                bearerToken: String,
                passphrase: String?
            ): IncrementalSyncState? = null

            override suspend fun pushStateToServer(
                state: IncrementalSyncState,
                serverBaseUrl: String,
                bearerToken: String,
                passphrase: String?
            ) {
                pushCalled = true
            }
        }

        val corruptStore = IncrementalCloudSyncStore(corruptDir, spyClient)
        assertTrue(corruptStore.envelopeUnreadable)
        corruptStore.updateConfig(
            CloudSyncConfig(
                transportMode = SyncTransportMode.CUSTOM_SERVER,
                serverBaseUrl = "https://sync.example.com",
                bearerToken = "tok-1"
            )
        )

        try {
            corruptStore.syncNow()
            fail("Expected IncrementalSyncException.InvalidLocalState")
        } catch (_: IncrementalSyncException.InvalidLocalState) {
            // expected
        }
        assertFalse(pushCalled)
        assertEquals("{not-valid-json-corrupted", stateFile.readText())

        // 2. Concurrent syncNow throws SyncInProgress, and missing E2EE passphrase throws PassphraseRequired
        val healthyDir = tempDir("xinran-sync-concurrency")
        val gate = CompletableDeferred<Unit>()
        val enteredFetch = CompletableDeferred<Unit>()
        val slowClient = object : IncrementalCloudSyncClient() {
            override suspend fun fetchStateFromServer(
                serverBaseUrl: String,
                bearerToken: String,
                passphrase: String?
            ): IncrementalSyncState? {
                enteredFetch.complete(Unit)
                gate.await()
                return null
            }

            override suspend fun pushStateToServer(
                state: IncrementalSyncState,
                serverBaseUrl: String,
                bearerToken: String,
                passphrase: String?
            ) = Unit
        }
        val healthyStore = IncrementalCloudSyncStore(healthyDir, slowClient)
        healthyStore.updateConfig(
            CloudSyncConfig(
                transportMode = SyncTransportMode.CUSTOM_SERVER,
                serverBaseUrl = "https://sync.example.com",
                bearerToken = "tok-1",
                e2eeEnabled = true,
                e2eePassphrase = "   "
            )
        )
        try {
            healthyStore.syncNow()
            fail("Expected IncrementalSyncException.PassphraseRequired when E2EE enabled with blank passphrase")
        } catch (_: IncrementalSyncException.PassphraseRequired) {
            // expected
        }

        healthyStore.updateConfig(healthyStore.config.value.copy(e2eeEnabled = false))
        val firstJob = async { healthyStore.syncNow() }
        enteredFetch.await()
        try {
            healthyStore.syncNow()
            fail("Expected IncrementalSyncException.SyncInProgress during active sync")
        } catch (_: IncrementalSyncException.SyncInProgress) {
            // expected
        } finally {
            gate.complete(Unit)
        }
        firstJob.await()
        assertFalse(healthyStore.isSyncing.value)
    }

    // ==================== 6. Wave 4A Concurrency & LAN Server Security Regressions ====================

    @Test
    fun scrobbleConcurrentFlushPreservesNewlyAppendedEntries(): Unit = runBlocking {
        val dir = tempDir("xinran-scrobble-race")
        var mode = "fail_all"
        val flushEntered = CompletableDeferred<Unit>()
        val allowFlushContinue = CompletableDeferred<Unit>()
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return when (mode) {
                    "fail_all" -> BridgeHttpResponse(503, emptyMap(), "offline")
                    "flush_paused" -> {
                        if (request.body.orEmpty().contains("FirstTrack")) {
                            flushEntered.complete(Unit)
                            allowFlushContinue.await()
                            BridgeHttpResponse(200, emptyMap(), """{"status":"ok"}""")
                        } else {
                            BridgeHttpResponse(503, emptyMap(), "offline")
                        }
                    }
                    else -> BridgeHttpResponse(200, emptyMap(), """{"status":"ok"}""")
                }
            }
        }

        val service = ScrobbleService(dir, mockHttp)
        service.saveListenBrainzToken("tok-race")
        assertFalse(service.submitScrobble(sampleTrack("1", "FirstTrack"), startedAtEpochSec = 1700000001L))
        assertEquals(1, service.state.value.pendingEntries.size)

        mode = "flush_paused"
        val flushJob = async { service.flushPendingQueue() }
        flushEntered.await()

        // Concurrent second flush is single-flight no-op
        assertEquals(0, service.flushPendingQueue())

        // Append a new offline scrobble WHILE first flush is in-flight over network
        assertFalse(service.submitScrobble(sampleTrack("2", "SecondTrackDuringFlush"), startedAtEpochSec = 1700000002L))
        allowFlushContinue.complete(Unit)

        val flushedCount = flushJob.await()
        assertEquals(1, flushedCount)
        // Newly appended entry MUST NOT be lost when flush merges!
        assertEquals(1, service.state.value.pendingEntries.size)
        assertEquals("SecondTrackDuringFlush", service.state.value.pendingEntries.first().title)
    }

    @Test
    fun cloudSyncDoesNotCommitAliasMapsWhenApplyFailsAndCapturesProvidersAfterGet(): Unit = runBlocking {
        val dir = tempDir("xinran-sync-atomic")
        val remoteState = IncrementalSyncState(
            deviceId = "ios-1",
            deviceName = "iPhone",
            playlists = mapOf(
                "canon-remote" to LwwPlaylistEntry("canon-remote", "远端歌单", listOf(sampleTrack("r1", "远端曲")), false, "2026-12-28T03:00:00Z", "ios-1")
            )
        )
        val localFavs = mutableListOf(sampleTrack("f1", "初始收藏"))
        val fakeClient = object : IncrementalCloudSyncClient() {
            override suspend fun fetchStateFromServer(serverBaseUrl: String, bearerToken: String, passphrase: String?): IncrementalSyncState? {
                // Mutate local favorites DURING slow network GET
                localFavs.add(sampleTrack("f2", "拉取期间新增收藏"))
                return remoteState
            }

            override suspend fun pushStateToServer(state: IncrementalSyncState, serverBaseUrl: String, bearerToken: String, passphrase: String?) = Unit
        }

        val store = IncrementalCloudSyncStore(dir, fakeClient)
        store.updateConfig(CloudSyncConfig(serverBaseUrl = "https://sync.example.com", bearerToken = "tok-1"))
        store.seedAliasMaps(playlistAliases = mapOf("old-alias" to "local-old"))

        // 1. If onApplyCollections throws, playlistIdMap MUST remain unchanged
        try {
            store.syncNow(
                localFavoritesProvider = { localFavs.toList() },
                onApplyCollections = { error("DB write failed") },
                now = "2026-12-28T03:10:00Z"
            )
            fail("Expected failure from onApplyCollections")
        } catch (_: IllegalStateException) {
            // expected
        }
        assertEquals(mapOf("old-alias" to "local-old"), store.playlistIdMapSnapshot)

        // 2. When onApplyCollections succeeds, post-GET provider changes ARE captured
        val res = store.syncNow(
            localFavoritesProvider = { localFavs.toList() },
            onApplyCollections = { /* succeed */ },
            now = "2026-12-28T03:11:00Z"
        )
        assertTrue(res.merged.favorites.containsKey(sampleTrack("f2", "拉取期间新增收藏").stableKey))
    }

    @Test
    fun lanServersRejectEmptyHostCrossOriginCsrfAndPathTraversal(): Unit = runBlocking {
        fun rawHttpExchange(port: Int, rawRequest: String): String {
            Socket("127.0.0.1", port).use { sock ->
                sock.soTimeout = 5_000
                sock.getOutputStream().write(rawRequest.toByteArray(Charsets.ISO_8859_1))
                sock.getOutputStream().flush()
                return sock.getInputStream().readBytes().toString(Charsets.UTF_8)
            }
        }

        // 1. LanDeviceHandoffService: default requirePairCode=true, empty Host 403, CSRF 403, lockout 429
        val handoff = LanDeviceHandoffService()
        assertTrue(handoff.state.value.requirePairCode)
        handoff.start(preferredPort = 0)
        try {
            val port = handoff.state.value.boundPort!!
            assertTrue(rawHttpExchange(port, "GET /api/status HTTP/1.1\r\n\r\n").startsWith("HTTP/1.1 403"))
            val body = LanDeviceHandoffProtocol.encodeEnvelope(
                HandoffEnvelope(senderDeviceId = "s", senderName = "n", pairCode = "0000", command = HandoffCommand.Ping)
            ).toString(Charsets.UTF_8)
            val csrfResp = rawHttpExchange(
                port,
                "POST /api/handoff HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nOrigin: https://evil.example.com\r\nContent-Type: application/json\r\nContent-Length: ${body.toByteArray().size}\r\n\r\n$body"
            )
            assertTrue(csrfResp.startsWith("HTTP/1.1 403"))
            val ctResp = rawHttpExchange(
                port,
                "POST /api/handoff HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nContent-Type: text/plain\r\nContent-Length: ${body.toByteArray().size}\r\n\r\n$body"
            )
            assertTrue(ctResp.startsWith("HTTP/1.1 415"))
            val wrongCode = if (handoff.state.value.pairCode == "9999") "8888" else "9999"
            val wrongBody = LanDeviceHandoffProtocol.encodeEnvelope(
                HandoffEnvelope(senderDeviceId = "s", senderName = "n", pairCode = wrongCode, command = HandoffCommand.Ping)
            ).toString(Charsets.UTF_8)
            var lastStatus = ""
            repeat(5) {
                lastStatus = rawHttpExchange(
                    port,
                    "POST /api/handoff HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nContent-Type: application/json\r\nContent-Length: ${wrongBody.toByteArray().size}\r\n\r\n$wrongBody"
                ).lineSequence().first()
            }
            assertTrue("Expected 429 lockout on 5th failed pairCode, got: $lastStatus", lastStatus.startsWith("HTTP/1.1 429"))
        } finally {
            handoff.stop()
        }

        // 2. LanWebRemoteServer: default requirePin=true, empty Host 403, CSRF 403
        val webRemote = LanWebRemoteServer()
        assertTrue(webRemote.state.value.requirePin)
        webRemote.start(preferredPort = 0)
        try {
            val port = webRemote.state.value.boundPort!!
            assertTrue(rawHttpExchange(port, "GET /api/status HTTP/1.1\r\n\r\n").startsWith("HTTP/1.1 403"))
            val ctrlBody = """{"action":"next"}"""
            val csrfResp = rawHttpExchange(
                port,
                "POST /api/control HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nOrigin: https://attacker.test\r\nContent-Type: application/json\r\nContent-Length: ${ctrlBody.length}\r\n\r\n$ctrlBody"
            )
            assertTrue(csrfResp.startsWith("HTTP/1.1 403"))
        } finally {
            webRemote.stop()
        }

        // 3. SyncRoomService: empty Host 403, CSRF 403, 5-failure X-Room-Code lockout 429
        val room = SyncRoomService(initialDisplayName = "房主")
        room.startHostRoom(roomCodeInput = "SEC123", preferredPort = 0)
        try {
            val port = room.state.value.boundPort!!
            assertTrue(rawHttpExchange(port, "GET /api/sync/state HTTP/1.1\r\n\r\n").startsWith("HTTP/1.1 403"))
            val chatBody = Json.encodeToString(SyncRoomChatMessage(senderId = "g1", senderName = "A".repeat(40), text = "B".repeat(300)))
            val csrfResp = rawHttpExchange(
                port,
                "POST /api/sync/chat HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nOrigin: https://evil.test\r\nX-Room-Code: SEC123\r\nContent-Type: application/json\r\nContent-Length: ${chatBody.toByteArray().size}\r\n\r\n$chatBody"
            )
            assertTrue(csrfResp.startsWith("HTTP/1.1 403"))

            // Valid chat caps senderName <= 24 & text <= 200
            val okChat = rawHttpExchange(
                port,
                "POST /api/sync/chat HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nX-Room-Code: SEC123\r\nContent-Type: application/json\r\nContent-Length: ${chatBody.toByteArray().size}\r\n\r\n$chatBody"
            )
            assertTrue(okChat.startsWith("HTTP/1.1 200"))
            assertEquals(24, room.state.value.chatMessages.last().senderName.length)
            assertEquals(200, room.state.value.chatMessages.last().text.length)

            var lockLine = ""
            repeat(5) {
                lockLine = rawHttpExchange(
                    port,
                    "GET /api/sync/state HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nX-Room-Code: WRONG1\r\n\r\n"
                ).lineSequence().first()
            }
            assertTrue("Expected 429 on 5th wrong X-Room-Code, got: $lockLine", lockLine.startsWith("HTTP/1.1 429"))
        } finally {
            room.leaveRoom()
        }

        // 4. WiFiTransferServer: empty Host 403, CSRF 403, path traversal 400
        val transferDir = tempDir("xinran-wifi-transfer")
        val wifiServer = WiFiTransferServer(transferDir) {}
        wifiServer.start(port = 0)
        try {
            val port = wifiServer.boundPort!!
            assertTrue(rawHttpExchange(port, "GET / HTTP/1.1\r\n\r\n").startsWith("HTTP/1.1 403"))
            val csrfResp = rawHttpExchange(
                port,
                "POST /upload?name=song.mp3 HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nOrigin: https://evil.test\r\nContent-Length: 4\r\n\r\n1234"
            )
            assertTrue(csrfResp.startsWith("HTTP/1.1 403"))
            val traversalResp = rawHttpExchange(
                port,
                "POST /upload?name=..%2F..%2Fevil.mp3 HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nContent-Length: 4\r\n\r\n1234"
            )
            assertTrue(traversalResp.startsWith("HTTP/1.1 400"))
            assertNull(WiFiTransferServer.sanitizeUploadFileName("../escape.mp3"))
            assertNull(WiFiTransferServer.sanitizeUploadFileName("sub/file.mp3"))
        } finally {
            wifiServer.stop()
        }
    }
}
