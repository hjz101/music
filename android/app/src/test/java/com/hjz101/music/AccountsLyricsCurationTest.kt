package com.hjz101.music

import com.hjz101.music.account.OfficialAccountService
import com.hjz101.music.account.OfficialPlatform
import com.hjz101.music.account.PlatformAccountSession
import com.hjz101.music.account.PlatformAccountStore
import com.hjz101.music.account.PlatformCookieVault
import com.hjz101.music.account.PlatformPlaylistImporter
import com.hjz101.music.account.isAllowedPlatformLoginUrl
import com.hjz101.music.curation.BundleTrackItem
import com.hjz101.music.curation.CreditRole
import com.hjz101.music.curation.LibraryDeduplicator
import com.hjz101.music.curation.LocalLibraryAutoPipeline
import com.hjz101.music.curation.OfflineBundleExporter
import com.hjz101.music.curation.SmartPlaylistCondition
import com.hjz101.music.curation.SmartPlaylistSortOrder
import com.hjz101.music.curation.SmartRuleField
import com.hjz101.music.curation.SmartRuleMatchMode
import com.hjz101.music.curation.SmartRuleOperator
import com.hjz101.music.curation.SmartRulePlaylist
import com.hjz101.music.curation.SmartRulePlaylistEngine
import com.hjz101.music.curation.SmartRuleTrackContext
import com.hjz101.music.curation.StorageBucketKind
import com.hjz101.music.curation.StorageHealthConfig
import com.hjz101.music.curation.StorageHealthScanner
import com.hjz101.music.curation.TrackMetadataAndSocialService
import com.hjz101.music.curation.TrackQualityTier
import com.hjz101.music.curation.TrackTagStore
import com.hjz101.music.lyrics.AmllLyricProvider
import com.hjz101.music.lyrics.LyricPhoneticAnnotator
import com.hjz101.music.lyrics.LyricPhoneticMode
import com.hjz101.music.lyrics.LyricScriptKind
import com.hjz101.music.lyrics.LyricSyncOffsetStore
import com.hjz101.music.lyrics.LyricTimelineEditorCodec
import com.hjz101.music.lyrics.SpeechToLyricsFormatter
import com.hjz101.music.lyrics.TimedSpeechWord
import com.hjz101.music.lyrics.TtmlLyricParser
import com.hjz101.music.lyrics.YrcAndKrcParser
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.ZipFile

class AccountsLyricsCurationTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    // ==================== 1. Encrypted Platform Account Store & Service ====================

    @Test
    fun platformAccountStore_encryptsCookiesAndRedactsStatus() = runTest {
        val dir = tempFolder.newFolder("accounts_store")
        val vault = PlatformCookieVault()
        val store = PlatformAccountStore(dir, vault)

        val secretCookie = "MUSIC_U=super_secret_token_987654321; __csrf=abc12345"
        store.saveAccount(
            session = PlatformAccountSession(
                platformCode = "wy",
                userId = "42001",
                nickname = "欣然乐迷",
                avatarUrl = "https://example.com/avatar.jpg",
                vipType = 11
            ),
            cookieHeader = secretCookie
        )

        // Verify disk files do NOT contain plaintext cookie secret
        val encFile = File(dir, "platform_cookies.enc")
        val metaFile = File(dir, "platform_accounts_meta.json")
        assertTrue(encFile.exists())
        assertTrue(metaFile.exists())
        assertFalse(encFile.readBytes().toString(Charsets.ISO_8859_1).contains("super_secret_token_987654321"))
        assertFalse(metaFile.readText().contains("super_secret_token_987654321"))

        // Verify redacted status never exposes raw secret value
        val summary = store.redactedStatusSummary()
        assertTrue(summary.contains("欣然乐迷"))
        assertTrue(summary.contains("MUSIC_U=<redacted>"))
        assertFalse(summary.contains("super_secret_token_987654321"))

        // Re-hydrate into a fresh store & vault instance from encrypted disk storage
        val vault2 = PlatformCookieVault()
        val store2 = PlatformAccountStore(dir, vault2)
        assertEquals(secretCookie, store2.cookieHeader("wy"))
        assertEquals("欣然乐迷", store2.session("wy")?.nickname)
        assertEquals(11, store2.session("wy")?.vipType)
        assertTrue(store2.session("wy")?.isVipHint == true)

        // Logout & clear
        store2.logout("wy")
        assertNull(store2.session("wy"))
        assertNull(store2.cookieHeader("wy"))
        assertEquals(0, store2.loggedInPlatforms().size)
    }

    @Test
    fun cookieVault_detectsAuthenticatedSessionsAcrossSixPlatforms() {
        assertEquals(6, OfficialPlatform.allSupported.size)
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("MUSIC_U=abc123; __csrf=xyz", "wy"))
        assertFalse(PlatformCookieVault.hasAuthenticatedCookie("NMTID=visitor_only", "wy"))
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("uin=o123456; qqmusic_key=Q_H_L_xyz", "tx"))
        assertFalse(PlatformCookieVault.hasAuthenticatedCookie("uin=o123456", "tx"))
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("KugooID=998877", "kg"))
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("userid=554433", "kw"))
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("migumusic_token=tok123", "mg"))
        assertTrue(PlatformCookieVault.hasAuthenticatedCookie("sessionid=qs_sess_1", "qs"))
        assertTrue(OfficialAccountService.qqGtk("p_skey=test_key_123") > 0)
        assertTrue(OfficialAccountService.loginOptions("wy").isNotEmpty())
        assertTrue(OfficialAccountService.loginOptions("tx").size >= 2)
    }

    // ==================== 2. Playlist Link Parsing & Import ====================

    @Test
    fun playlistImporter_parsesAllSixPlatformUrlsAndGenericText() = runTest {
        // NetEase share copy with Chinese surrounding text
        val wy = PlatformPlaylistImporter.parseDirectLink("分享歌单：https://music.163.com/#/playlist?id=2829883282 (@网易云音乐)")
        assertEquals("wy", wy?.platformCode)
        assertEquals("2829883282", wy?.playlistId)

        // QQ Music
        val tx = PlatformPlaylistImporter.parseDirectLink("https://y.qq.com/n/ryqq/playlist/7890123456")
        assertEquals("tx", tx?.platformCode)
        assertEquals("7890123456", tx?.playlistId)

        // Kugou
        val kg = PlatformPlaylistImporter.parseDirectLink("https://www.kugou.com/yy/special/single/654321.html")
        assertEquals("kg", kg?.platformCode)
        assertEquals("654321", kg?.playlistId)

        // Kuwo
        val kw = PlatformPlaylistImporter.parseDirectLink("https://www.kuwo.cn/playlist_detail/3123456789")
        assertEquals("kw", kw?.platformCode)
        assertEquals("3123456789", kw?.playlistId)

        // Migu
        val mg = PlatformPlaylistImporter.parseDirectLink("https://music.migu.cn/v3/music/playlist/192837465")
        assertEquals("mg", mg?.platformCode)
        assertEquals("192837465", mg?.playlistId)

        // Qishui
        val qs = PlatformPlaylistImporter.parseDirectLink("https://www.qishui.com/playlist/7788990011")
        assertEquals("qs", qs?.platformCode)
        assertEquals("7788990011", qs?.playlistId)

        // Raw numeric ID with hint
        val rawHint = PlatformPlaylistImporter.parseDirectLink("99887766", hintPlatform = "wy")
        assertEquals("wy", rawHint?.platformCode)
        assertEquals("99887766", rawHint?.playlistId)

        // Generic text list import
        val importer = PlatformPlaylistImporter()
        val textImported = importer.importPlaylist("1. 周杰伦 - 晴天\n2. 林俊杰 - 江南")
        assertEquals(2, textImported.tracks.size)
        assertEquals("周杰伦", textImported.tracks[0].artist)
        assertEquals("晴天", textImported.tracks[0].title)
        assertEquals("林俊杰", textImported.tracks[1].artist)
        assertEquals("江南", textImported.tracks[1].title)

        // SSRF check blocks private / loopback hosts
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://127.0.0.1/playlist?id=1".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://localhost:8080/test".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://192.168.1.10/test".toHttpUrl()))
    }

    // ==================== 3. TTML, YRC, KRC & AMLL Parsing ====================

    @Test
    fun ttmlParser_parsesWordTimingDuetAlignmentTranslationAndBackground() {
        val ttml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
              <head>
                <metadata>
                  <ttm:agent type="person" xml:id="v1"/>
                  <ttm:agent type="person" xml:id="v2"/>
                  <ttm:agent type="group" xml:id="v1000"/>
                </metadata>
              </head>
              <body>
                <div>
                  <p begin="00:01.000" end="00:04.000" ttm:agent="v1">
                    <span begin="00:01.000" end="00:02.000">Hello </span>
                    <span begin="00:02.000" end="00:03.500">World</span>
                    <span ttm:role="x-translation" xml:lang="zh-Hans">你好世界</span>
                    <span ttm:role="x-bg" begin="00:03.600" end="00:04.000">
                      <span begin="00:03.600" end="00:04.000">echo</span>
                    </span>
                  </p>
                  <p begin="00:05.000" end="00:08.000" ttm:agent="v2">
                    <span begin="00:05.000" end="00:08.000">Answer line</span>
                  </p>
                  <p begin="00:09.000" end="00:11.000" ttm:agent="v1000">Chorus together</p>
                </div>
              </body>
            </tt>
        """.trimIndent()

        assertTrue(TtmlLyricParser.looksLikeTtml(ttml))
        assertEquals(61.25, TtmlLyricParser.parseTimestamp("01:01.250")!!, 0.001)
        assertEquals(1.5, TtmlLyricParser.parseTimestamp("1500ms")!!, 0.001)

        val doc = TtmlLyricParser.parse(ttml)
        assertTrue(doc.isSynced)
        assertTrue(doc.hasWordTiming)
        assertEquals(4, doc.lines.size)

        assertEquals("Hello World", doc.lines[0].text)
        assertEquals("你好世界", doc.lines[0].translation)
        assertEquals(LyricAlignment.START, doc.lines[0].alignment)
        assertEquals(2, doc.lines[0].words.size)

        assertEquals("(echo)", doc.lines[1].text)
        assertEquals(3.6, doc.lines[1].timeSec, 0.01)

        assertEquals("Answer line", doc.lines[2].text)
        assertEquals(LyricAlignment.END, doc.lines[2].alignment)

        assertEquals("Chorus together", doc.lines[3].text)
        assertEquals(LyricAlignment.CENTER, doc.lines[3].alignment)
    }

    @Test
    fun yrcAndKrcParser_decodesWordByWordLyricsAndAmllFallback() = runTest {
        val yrc = """
            {"t":0,"c":[{"tx":"作词: 测试"}]}
            [12000,3000](12000,1000,0)晴(13000,2000,0)天
            [16000,2500](16000,1200,0)故(17200,1300,0)事
        """.trimIndent()
        assertTrue(YrcAndKrcParser.looksLikeYrc(yrc))
        val yrcDoc = YrcAndKrcParser.parseYrc(yrc)
        assertEquals(2, yrcDoc.lines.size)
        assertEquals("晴天", yrcDoc.lines[0].text)
        assertEquals(2, yrcDoc.lines[0].words.size)
        assertEquals(12.0, yrcDoc.lines[0].words[0].startSec, 0.01)
        assertEquals(13.0, yrcDoc.lines[0].words[1].startSec, 0.01)

        // Build real Base64-encoded Kugou KRC (krc1 + XOR + zlib)
        val langJson = """{"content":[{"type":1,"lyricContent":[["阳光灿烂"]]}]}"""
        val langB64 = Base64.getEncoder().encodeToString(langJson.toByteArray(Charsets.UTF_8))
        val krcPlain = "[language:$langB64]\n[5000,2000]<0,800,0>Sun<800,1200,0>shine\n"
        val krcB64 = encodeTestKrc(krcPlain)
        val krcDoc = YrcAndKrcParser.decodeKrcBase64(krcB64)
        assertNotNull(krcDoc)
        assertEquals(1, krcDoc!!.lines.size)
        assertEquals("Sunshine", krcDoc.lines[0].text)
        assertEquals("阳光灿烂", krcDoc.lines[0].translation)
        assertEquals(2, krcDoc.lines[0].words.size)
        assertEquals(5.8, krcDoc.lines[0].words[1].startSec, 0.01)

        // Decompression-bomb guard: >4 MiB inflated KRC must be safely rejected as null
        val oversizedPlain = "A".repeat(4 * 1024 * 1024 + 4096)
        assertNull(YrcAndKrcParser.decodeKrcBase64(encodeTestKrc(oversizedPlain)))

        // AMLL provider mirror fallback: first mirror 404, second mirror returns TTML
        val sampleTtml = """<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="00:01.000" end="00:03.000"><span begin="00:01.000" end="00:03.000">AMLL</span></p></div></body></tt>"""
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return if (request.url.contains("mirror1")) {
                    BridgeHttpResponse(404, emptyMap(), "not found")
                } else {
                    BridgeHttpResponse(200, emptyMap(), sampleTtml)
                }
            }
        }
        val amll = AmllLyricProvider(
            httpClient = mockHttp,
            mirrorBaseUrls = listOf("https://mirror1.example.com", "https://mirror2.example.com")
        )
        val amllDoc = amll.fetchLyricDocument(Track(id = "12345", sourceId = "official::wy", platformCode = "wy", title = "T", artist = "A"))
        assertNotNull(amllDoc)
        assertEquals("AMLL", amllDoc!!.lines[0].text)
    }

    // ==================== 4. Japanese, Korean & Cantonese Phonetics ====================

    @Test
    fun phoneticAnnotator_handlesJapaneseKoreanCantoneseAndAutoDetection() {
        // Japanese Kana & Romaji
        assertEquals(LyricScriptKind.JAPANESE, LyricPhoneticAnnotator.detectScript("東京のさくらが咲く"))
        val jpKana = LyricPhoneticAnnotator.annotate("東京のカタカナ", LyricPhoneticMode.JAPANESE_KANA)
        assertEquals("とうきょうのかたかな", jpKana)
        val jpRomaji = LyricPhoneticAnnotator.annotate("さくらきっと", LyricPhoneticMode.JAPANESE_ROMAJI)
        assertEquals("sakurakitto", jpRomaji)

        // Korean Revised Romanization (with Hangul decomposition & liaison)
        assertEquals(LyricScriptKind.KOREAN, LyricPhoneticAnnotator.detectScript("사랑해요"))
        val ko = LyricPhoneticAnnotator.annotate("사랑해요", LyricPhoneticMode.KOREAN_ROMAJI)
        assertEquals("saranghaeyo", ko)
        val koLiaison = LyricPhoneticAnnotator.koreanRevisedRomanization("음악")
        assertEquals("eumak", koLiaison)

        // Cantonese Jyutping
        assertEquals(LyricScriptKind.CANTONESE, LyricPhoneticAnnotator.detectScript("唔係我嘅錯"))
        val canto = LyricPhoneticAnnotator.annotate("唔係我嘅錯", LyricPhoneticMode.CANTONESE_JYUTPING)
        assertEquals("m4 hai6 ngo5 ge3 co3", canto)

        // Auto mode & skipping credit/instrumental lines
        assertEquals("saranghaeyo", LyricPhoneticAnnotator.annotate("사랑해요", LyricPhoneticMode.AUTO))
        assertNull(LyricPhoneticAnnotator.annotate("作词：林夕", LyricPhoneticMode.AUTO))
        assertNull(LyricPhoneticAnnotator.annotate("纯音乐，请欣赏", LyricPhoneticMode.CANTONESE_JYUTPING))
    }

    // ==================== 5. LRC & SRT Timeline Codec + Speech Formatter ====================

    @Test
    fun timelineCodec_parsesShiftsAndExportsLrcAndSrtWithCarry() = runTest {
        // Carry boundary tests
        assertEquals("[01:00.00]", LyricTimelineEditorCodec.formatLrcTimestamp(59.999))
        assertEquals("00:01:00,000", LyricTimelineEditorCodec.formatSrtTimestamp(59.9996))

        val rawLrc = "[00:10.00]First line\n[00:15.50]Second line"
        val parsed = LyricTimelineEditorCodec.parseLrc(rawLrc)
        assertEquals(2, parsed.size)

        val shifted = LyricTimelineEditorCodec.shiftAll(parsed, 1.25)
        assertEquals(11.25, shifted[0].timeSec, 0.001)
        assertEquals(16.75, shifted[1].timeSec, 0.001)

        val exportedLrc = LyricTimelineEditorCodec.serializeLrc(shifted, title = "Song", artist = "Singer")
        assertTrue(exportedLrc.contains("[ti:Song]"))
        assertTrue(exportedLrc.contains("[00:11.25]First line"))
        assertTrue(exportedLrc.contains("[00:16.75]Second line"))

        val exportedSrt = LyricTimelineEditorCodec.serializeSrt(shifted, trackDurationSec = 25.0)
        assertTrue(exportedSrt.contains("00:00:11,250 --> 00:00:16,750"))
        assertTrue(exportedSrt.contains("00:00:16,750 --> 00:00:20,750"))

        val reParsedSrt = LyricTimelineEditorCodec.parseSrt(exportedSrt)
        assertEquals(2, reParsedSrt.size)
        assertEquals("First line", reParsedSrt[0].text)
        assertEquals(11.25, reParsedSrt[0].timeSec, 0.001)

        // Sync offset persistence
        val offsetStore = LyricSyncOffsetStore(tempFolder.newFolder("lyric_offsets"))
        offsetStore.setOffset("wy::100", 1.5)
        val doc = LyricTimelineEditorCodec.toLyricDocument(parsed)
        val adjustedDoc = offsetStore.applyOffset(doc, "wy::100")
        assertEquals(11.5, adjustedDoc.lines[0].timeSec, 0.001)

        // Speech-to-Lyrics formatter splits on pause & punctuation
        val speechWords = listOf(
            TimedSpeechWord("Hello", 1.0, 0.4),
            TimedSpeechWord("world.", 1.5, 0.4),
            TimedSpeechWord("你好", 4.0, 0.4),
            TimedSpeechWord("世界", 4.4, 0.4)
        )
        val speechLrc = SpeechToLyricsFormatter.formatLrc(speechWords, title = "Voice")
        assertTrue(speechLrc.contains("[00:01.00]Hello world."))
        assertTrue(speechLrc.contains("[00:04.00]你好世界"))
    }

    // ==================== 6. Library Deduplication ====================

    @Test
    fun deduplicator_groupsNormalizedDuplicatesAndKeepsHighestQualityOrLocal() {
        val tLow = Track(id = "1", sourceId = "wy", platformCode = "wy", title = "晴天 (128k)", artist = "周杰伦", durationSec = 269.0)
        val tFlac = Track(id = "song.flac", sourceId = "local", platformCode = "local", title = "晴天", artist = "周杰伦", durationSec = 270.0)
        val tDiffDur = Track(id = "3", sourceId = "tx", platformCode = "tx", title = "晴天 (Live)", artist = "周杰伦", durationSec = 410.0)
        val tOther = Track(id = "4", sourceId = "wy", platformCode = "wy", title = "七里香", artist = "周杰伦", durationSec = 299.0)

        val result = LibraryDeduplicator.deduplicate(listOf(tLow, tFlac, tDiffDur, tOther))
        assertEquals(1, result.clusters.size)
        assertEquals(tFlac.stableKey, result.clusters[0].recommendedKeepKey)
        assertTrue(tLow.stableKey in result.removedTrackKeys)
        assertFalse(tDiffDur.stableKey in result.removedTrackKeys)
        assertEquals(3, result.keptTracks.size)
    }

    // ==================== 7. Smart Rule Playlists & Tags ====================

    @Test
    fun smartRuleEngine_evaluatesArtistTagPlatformPlaysAddedDays() = runTest {
        val dir = tempFolder.newFolder("smart_rules")
        val tagStore = TrackTagStore(dir)
        val engine = SmartRulePlaylistEngine(dir)

        val now = 1_700_000_000_000L
        val t1 = Track(id = "1", sourceId = "wy", platformCode = "wy", title = "夜曲", artist = "周杰伦", durationSec = 226.0)
        val t2 = Track(id = "2", sourceId = "tx", platformCode = "tx", title = "江南", artist = "林俊杰", durationSec = 265.0)
        tagStore.addTag(t1.stableKey, "深夜")
        tagStore.addTag(t2.stableKey, "通勤")

        val contexts = listOf(
            SmartRuleTrackContext(
                track = t1,
                tags = tagStore.tagsFor(t1.stableKey),
                playCount = 12,
                addedAtMs = now - 3L * 24 * 3600_000L,
                qualityTier = TrackQualityTier.LOSSLESS_FLAC
            ),
            SmartRuleTrackContext(
                track = t2,
                tags = tagStore.tagsFor(t2.stableKey),
                playCount = 2,
                addedAtMs = now - 45L * 24 * 3600_000L,
                qualityTier = TrackQualityTier.LOSSY_320K
            )
        )

        val rule = SmartRulePlaylist(
            name = "深夜周杰伦精选",
            matchMode = SmartRuleMatchMode.ALL,
            conditions = listOf(
                SmartPlaylistCondition(field = SmartRuleField.ARTIST, op = SmartRuleOperator.CONTAINS, value = "周杰伦"),
                SmartPlaylistCondition(field = SmartRuleField.TAG, op = SmartRuleOperator.CONTAINS, value = "#深夜"),
                SmartPlaylistCondition(field = SmartRuleField.PLATFORM, op = SmartRuleOperator.EQUALS, value = "wy"),
                SmartPlaylistCondition(field = SmartRuleField.MIN_PLAYS, op = SmartRuleOperator.GREATER_THAN_OR_EQUAL, value = "5"),
                SmartPlaylistCondition(field = SmartRuleField.ADDED_DAYS, op = SmartRuleOperator.LESS_THAN_OR_EQUAL, value = "10")
            ),
            sortOrder = SmartPlaylistSortOrder.PLAY_COUNT_DESC
        )
        engine.saveRule(rule)
        val matched = SmartRulePlaylistEngine.evaluate(rule, contexts, nowMs = now)
        assertEquals(1, matched.size)
        assertEquals(t1.stableKey, matched[0].stableKey)

        // Verify persistence
        val reloaded = SmartRulePlaylistEngine(dir)
        assertTrue(reloaded.playlists.value.any { it.name == "深夜周杰伦精选" })
    }

    // ==================== 8. Storage Health Scanner & Safe Cleanup ====================

    @Test
    fun storageHealthScanner_scansOrphansAndSafelyCleansWithoutTouchingDownloads() = runTest {
        val root = tempFolder.newFolder("storage_health")
        val streamDir = File(root, "stream_cache").apply { mkdirs() }
        val downloadsDir = File(root, "offline_downloads").apply { mkdirs() }
        val wifiDir = File(root, "wifi_imports").apply { mkdirs() }
        val exportDir = File(root, "exports").apply { mkdirs() }

        val cachedSong = File(streamDir, "a1.mp3").apply { writeBytes(ByteArray(2048) { 1 }) }
        File(streamDir, "stream_cache_index.json").writeText("""[{"fileName":"a1.mp3"}]""")
        val orphanStream = File(streamDir, "untracked_orphan.mp3").apply { writeBytes(ByteArray(1024) { 2 }) }
        val partialTmp = File(downloadsDir, "broken.part").apply { writeBytes(ByteArray(512) { 3 }) }
        val protectedDownload = File(downloadsDir, "kept.flac").apply { writeBytes(ByteArray(4096) { 4 }) }
        File(downloadsDir, "offline_downloads.json").writeText("""[{"localPath":"${protectedDownload.absolutePath.replace("\\", "\\\\")}"}]""")
        val protectedWifi = File(wifiDir, "imported.mp3").apply { writeBytes(ByteArray(3072) { 5 }) }
        val tempZip = File(exportDir, "old.zip").apply { writeBytes(ByteArray(1536) { 6 }) }

        val scanner = StorageHealthScanner(
            StorageHealthConfig(streamDir, downloadsDir, wifiDir, exportDir)
        )
        val report = scanner.scan()
        assertEquals(1024L + 512L, report.stat(StorageBucketKind.ORPHAN_FILES)?.bytes)
        assertEquals(3072L, report.stat(StorageBucketKind.WIFI_IMPORTS)?.bytes)
        assertTrue(report.reclaimableBytes >= 2048L + 1024L + 512L + 1536L)

        val cleaned = scanner.cleanAllReclaimable()
        assertTrue(cleaned.freedBytes >= 2048L + 1024L + 512L + 1536L)
        // Reclaimable files removed
        assertFalse(orphanStream.exists())
        assertFalse(partialTmp.exists())
        assertFalse(cachedSong.exists())
        assertFalse(tempZip.exists())
        // Protected user downloads and Wi-Fi imports MUST remain intact
        assertTrue(protectedDownload.exists())
        assertTrue(protectedWifi.exists())
    }

    // ==================== 9. Car / DAP ZIP + M3U8 + LRC Bundle Export ====================

    @Test
    fun offlineBundleExporter_createsValidZipWithAudioM3u8AndLrc() = runTest {
        val workDir = tempFolder.newFolder("bundle_export")
        val audio1 = File(workDir, "src1.flac").apply { writeBytes("FAKE_FLAC_PAYLOAD_12345".toByteArray()) }
        val t1 = Track(id = "1", sourceId = "local", platformCode = "local", title = "青花瓷", artist = "周杰伦", durationSec = 239.0)
        val tMissing = Track(id = "2", sourceId = "wy", platformCode = "wy", title = "未下载曲目", artist = "测试")

        val result = OfflineBundleExporter.exportBundle(
            playlistName = "车载无损",
            items = listOf(
                BundleTrackItem(t1, audio1, "[00:01.00]素胚勾勒出青花"),
                BundleTrackItem(tMissing, null, null)
            ),
            outputDir = workDir,
            includeLyrics = true
        )

        assertTrue(result.zipFile.exists())
        assertEquals(1, result.exportedAudioCount)
        assertEquals(1, result.exportedLyricCount)
        assertEquals(listOf(tMissing.stableKey), result.skippedTrackKeys)
        assertTrue(result.m3u8Content.contains("#EXTM3U"))
        assertTrue(result.m3u8Content.contains("audio/01 - 周杰伦 - 青花瓷.flac"))

        ZipFile(result.zipFile).use { zip ->
            val names = zip.entries().asSequence().map { it.name }.toSet()
            assertTrue("车载无损.m3u8" in names)
            assertTrue("audio/01 - 周杰伦 - 青花瓷.flac" in names)
            assertTrue("audio/01 - 周杰伦 - 青花瓷.lrc" in names)
        }

        // Zip-slip guard rejects traversal paths
        val rejected = runCatching { OfflineBundleExporter.validateZipEntryPath("../evil.txt") }.isFailure
        assertTrue(rejected)
    }

    // ==================== 10. Credits, Discography & 6-Stage Auto Pipeline ====================

    @Test
    fun metadataSocialAndAutoPipeline_extractsCreditsBuildsDiscographyAndRuns6Stages() = runTest {
        val t1 = Track(
            id = "a.flac",
            sourceId = "local",
            platformCode = "local",
            title = "01 - 周杰伦 - 晴天 [FLAC].flac",
            artist = "未知歌手",
            album = "叶惠美 (2003)",
            durationSec = 269.0
        )
        val t2 = Track(
            id = "b.mp3",
            sourceId = "wy",
            platformCode = "wy",
            title = "晴天 (128k)",
            artist = "周杰伦",
            album = "叶惠美 (2003)",
            durationSec = 269.0
        )
        val t3 = Track(
            id = "c.flac",
            sourceId = "local",
            platformCode = "local",
            title = "さくら夜",
            artist = "周杰伦",
            album = "七里香 (2004)",
            durationSec = 390.0
        )

        val credits = TrackMetadataAndSocialService.extractCreditsFromLyrics(
            t2,
            "[00:00.00]作词：方文山\n[00:01.00]作曲：周杰伦\n[00:02.00]编曲：钟兴民\n[00:10.00]故事的小黄花"
        )
        assertEquals(3, credits.entries.size)
        assertEquals(CreditRole.LYRICIST, credits.entries[0].role)
        assertEquals(listOf("方文山"), credits.entries[0].names)

        val discography = TrackMetadataAndSocialService.buildArtistDiscography("周杰伦", listOf(t2, t3))
        assertEquals(2, discography.totalTrackCount)
        assertEquals(2, discography.totalAlbumCount)
        assertEquals(2004, discography.yearSections[0].year)
        assertEquals(2003, discography.yearSections[1].year)

        val stagesSeen = mutableListOf<Int>()
        val report = LocalLibraryAutoPipeline.run(
            tracks = listOf(t1, t2, t3),
            onProgress = { stagesSeen.add(it.stage.stepNumber) }
        )
        assertEquals(listOf(1, 2, 3, 4, 5, 6), stagesSeen)
        assertEquals(3, report.totalScanned)
        assertTrue(report.changedMetadataCount >= 2)
        assertEquals(1, report.duplicateClusters.size)
        assertTrue(report.autoTagsByTrackKey[t3.stableKey]?.contains("#日语") == true)
        assertTrue(report.autoTagsByTrackKey[t3.stableKey]?.contains("#长曲") == true)
        assertTrue(report.smartGroups.isNotEmpty())
    }

    private fun encodeTestKrc(plainText: String): String {
        val raw = plainText.toByteArray(Charsets.UTF_8)
        val deflater = Deflater()
        deflater.setInput(raw)
        deflater.finish()
        val deflated = ByteArrayOutputStream()
        val buf = ByteArray(1024)
        while (!deflater.finished()) {
            val n = deflater.deflate(buf)
            if (n > 0) deflated.write(buf, 0, n)
        }
        deflater.end()
        val compressed = deflated.toByteArray()
        val xorKey = intArrayOf(
            0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
            0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69
        )
        val out = ByteArray(4 + compressed.size)
        out[0] = 0x6b; out[1] = 0x72; out[2] = 0x63; out[3] = 0x31
        for (i in compressed.indices) {
            out[4 + i] = ((compressed[i].toInt() and 0xFF) xor xorKey[i % xorKey.size]).toByte()
        }
        return Base64.getEncoder().encodeToString(out)
    }

    @Test
    fun playlistImporter_blocksDomainSpoofingIdInjectionAndSpecialIps() {
        // Domain suffix collision MUST NOT match official platforms
        assertNull(PlatformPlaylistImporter.parseUrl("https://evil163.com/playlist?id=123456"))
        assertNull(PlatformPlaylistImporter.parseUrl("https://163.com.attacker.com/playlist?id=123456"))
        assertNull(PlatformPlaylistImporter.parseUrl("https://notqq.com/playlist?id=123456"))
        assertNull(PlatformPlaylistImporter.parseUrl("https://myqishui.evil.org/playlist?id=123456"))

        // Playlist ID injection MUST be rejected
        assertNull(PlatformPlaylistImporter.parseUrl("https://music.163.com/playlist?id=12345%26admin%3D1"))
        assertNull(PlatformPlaylistImporter.parseUrl("https://y.qq.com/playlist?disstid=12345/../../etc"))
        assertFalse(PlatformPlaylistImporter.isValidPlaylistId("123&extra=1"))
        assertTrue(PlatformPlaylistImporter.isValidPlaylistId("2829883282"))
        assertTrue(PlatformPlaylistImporter.isValidPlaylistId("12345_67890"))

        // Special IPv4/IPv6 ranges blocked: IPv6 ULA, CGNAT, 0.0.0.0/8, IPv4-mapped IPv6
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://[fc00::1]/playlist".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://[fd12:3456::1]/playlist".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://100.64.0.1/playlist".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://0.0.0.0/playlist".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://[::ffff:127.0.0.1]/playlist".toHttpUrl()))
        assertFalse(PlatformPlaylistImporter.isSafePublicUrl("http://[::ffff:192.168.1.1]/playlist".toHttpUrl()))
    }

    @Test
    fun accountStore_surfacesKeystoreFailureAndWebLoginRestrictsDomains() = runTest {
        val dir = tempFolder.newFolder("accounts_corrupt")
        val vault = PlatformCookieVault()
        val store = PlatformAccountStore(dir, vault)
        store.saveAccount(
            session = PlatformAccountSession(platformCode = "wy", userId = "1", nickname = "Alice"),
            cookieHeader = "MUSIC_U=secret_val"
        )

        // Corrupt encrypted cookies file to simulate keystore invalidation / decryption failure
        File(dir, "platform_cookies.enc").writeBytes(byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30))

        val vault2 = PlatformCookieVault()
        val reloaded = PlatformAccountStore(dir, vault2)
        assertNotNull(reloaded.keystoreLoadError.value)
        assertTrue(reloaded.sessions.value.isEmpty())
        assertTrue(reloaded.loggedInPlatforms().isEmpty())
        assertTrue(reloaded.redactedStatusSummary().contains("解密失败"))

        // WebView login domain & HTTPS restriction
        assertTrue(isAllowedPlatformLoginUrl("https://music.163.com/m/login", OfficialPlatform.WY))
        assertTrue(isAllowedPlatformLoginUrl("https://graph.qq.com/oauth2.0/authorize", OfficialPlatform.TX))
        assertTrue(isAllowedPlatformLoginUrl("https://open.weixin.qq.com/connect/qrconnect", OfficialPlatform.TX))
        assertFalse(isAllowedPlatformLoginUrl("http://music.163.com/m/login", OfficialPlatform.WY))
        assertFalse(isAllowedPlatformLoginUrl("javascript:alert(1)", OfficialPlatform.WY))
        assertFalse(isAllowedPlatformLoginUrl("https://evil.example.com/phish", OfficialPlatform.WY))
        assertFalse(isAllowedPlatformLoginUrl("https://evil163.com/login", OfficialPlatform.WY))
    }
}
