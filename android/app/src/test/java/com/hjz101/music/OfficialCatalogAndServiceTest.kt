package com.hjz101.music

import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.catalog.OfficialCatalogService
import com.hjz101.music.model.CatalogOrigin
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.Base64

class OfficialCatalogAndServiceTest {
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

    @Test
    fun parsesOfficialPortalSearchAndLyricsAcrossPlatforms() = runBlocking {
        val qqLrcB64 = Base64.getEncoder().encodeToString("[00:01.00]晴天".toByteArray(Charsets.UTF_8))
        val qqTransB64 = Base64.getEncoder().encodeToString("[00:01.00]Sunny Day".toByteArray(Charsets.UTF_8))
        val kgLrcB64 = Base64.getEncoder().encodeToString("[00:02.00]酷狗歌词".toByteArray(Charsets.UTF_8))

        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                val u = request.url
                val body = when {
                    u.contains("music.163.com/api/toplist") ->
                        """{"list":[{"id":19723756,"name":"飙升榜","updateFrequency":"每天更新","coverImgUrl":"http://p1.music.126.net/a.jpg"}]}"""
                    u.contains("music.163.com/api/v6/playlist/detail") ->
                        """{"playlist":{"tracks":[{"id":186016,"name":"晴天","ar":[{"name":"周杰伦"}],"al":{"name":"叶惠美","picUrl":"http://p1.music.126.net/b.jpg"},"dt":269000}]}}"""
                    u.contains("music.163.com/api/personalized/newsong") ->
                        """{"result":[{"picUrl":"http://p1.music.126.net/c.jpg","song":{"id":186017,"name":"七里香","artists":[{"name":"周杰伦"}],"duration":299000}}]}"""
                    u.contains("music.163.com/api/playlist/list") ->
                        """{"playlists":[{"id":999,"name":"华语精选","creator":{"nickname":"官方"},"coverImgUrl":"https://p1.music.126.net/d.jpg","playCount":12000,"trackCount":30}]}"""
                    u.contains("music.163.com/api/cloudsearch/pc") ->
                        """{"result":{"songs":[{"id":186016,"name":"晴天","ar":[{"name":"周杰伦"}],"al":{"name":"叶惠美"},"dt":269000}]}}"""
                    u.contains("music.163.com/api/song/lyric") ->
                        """{"lrc":{"lyric":"[00:05.00]故事的小黄花"},"tlyric":{"lyric":"[00:05.00]Little yellow flower"}}"""
                    u.contains("c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg") ->
                        """{"lyric":"$qqLrcB64","trans":"$qqTransB64"}"""
                    u.contains("krcs.kugou.com/search") ->
                        """{"candidates":[{"id":"kg1","accesskey":"acc1"}]}"""
                    u.contains("lyrics.kugou.com/download") ->
                        """{"content":"$kgLrcB64"}"""
                    u.contains("m.kuwo.cn/newh5/singles/songinfoandlrc") ->
                        """{"data":{"lrclist":[{"time":"3.5","lineLyric":"酷我歌词"}]}}"""
                    u.contains("music.migu.cn/v3/api/music/audioPlayer/getLyric") ->
                        """{"lyric":"[00:04.00]咪咕歌词"}"""
                    u.contains("aweme.snssdk.com/aweme/v1/chart/music/list") ->
                        """{"music_list":[{"music_info":{"id_str":"qs-1","title":"汽水热歌","author":"歌手A","duration":200}}]}"""
                    else -> "{}"
                }
                return BridgeHttpResponse(200, emptyMap(), body)
            }
        }

        val official = OfficialCatalogService(mockHttp)

        val wySnap = official.loadPortalSnapshot("wy")
        assertNotNull(wySnap)
        assertEquals(CatalogOrigin.OFFICIAL, wySnap?.origin)
        assertEquals(1, wySnap?.topLists?.size)
        assertEquals(1, wySnap?.featuredCharts?.size)
        assertEquals("晴天", wySnap?.featuredCharts?.first()?.allTracks?.first()?.title)
        assertEquals(1, wySnap?.recommendPlaylists?.size)

        val qsSnap = official.loadPortalSnapshot("qs")
        assertNotNull(qsSnap)
        assertEquals("汽水热歌", qsSnap?.freshTracks?.first()?.title)

        val wySearch = official.search("晴天", platformCode = "wy")
        assertEquals(1, wySearch.size)
        assertEquals("official::wy", wySearch.first().sourceId)

        val wyLrc = official.fetchLyrics(Track("186016", "official::wy", "wy", "晴天", "周杰伦"))
        assertEquals("故事的小黄花", wyLrc?.lines?.first()?.text)
        assertEquals("Little yellow flower", wyLrc?.lines?.first()?.translation)

        val txLrc = official.fetchLyrics(Track("mid1", "official::tx", "tx", "晴天", "周杰伦"))
        assertEquals("晴天", txLrc?.lines?.first()?.text)
        assertEquals("Sunny Day", txLrc?.lines?.first()?.translation)

        val kgLrc = official.fetchLyrics(Track("hash1", "official::kg", "kg", "测试", "歌手"))
        assertEquals("酷狗歌词", kgLrc?.lines?.first()?.text)

        val kwLrc = official.fetchLyrics(Track("MUSIC_123", "official::kw", "kw", "测试", "歌手"))
        assertEquals("酷我歌词", kwLrc?.lines?.first()?.text)

        val mgLrc = official.fetchLyrics(Track("cp1", "official::mg", "mg", "测试", "歌手"))
        assertEquals("咪咕歌词", mgLrc?.lines?.first()?.text)
    }

    @Test
    fun catalogServiceFallsBackToInstalledPluginWhenOfficialFails() = runBlocking {
        val failingHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return BridgeHttpResponse(503, emptyMap(), "service unavailable")
            }
        }
        val tmpDir = Files.createTempDirectory("xinran-catalog-test").toFile()
        try {
            val repo = PluginRepository(tmpDir, loadSharedShims(), failingHttp)
            val mfCode = """
                module.exports = {
                  platform: "QQ音乐",
                  version: "1.0.0",
                  async search(query) {
                    return { isEnd: true, data: [{ id: "fb-1", title: "兜底歌曲-" + query, artist: "插件歌手" }] };
                  },
                  async getLyric() {
                    return { lrc: "[00:01.00]插件兜底歌词" };
                  }
                };
            """.trimIndent()
            repo.importPlugin(mfCode)

            val service = CatalogService(repo, OfficialCatalogService(failingHttp))
            val snap = service.loadPortalSnapshot("tx", forceRefresh = true)
            assertEquals(CatalogOrigin.PLUGIN, snap.origin)
            assertTrue(snap.daily30Tracks.isNotEmpty())
            assertEquals("fb-1", snap.daily30Tracks.first().id)

            val search = service.searchAll("测试", platformCode = "tx")
            assertEquals(1, search.size)
            assertTrue(search.first().title.startsWith("兜底歌曲"))

            val lrc = service.fetchLyrics(search.first())
            assertEquals("插件兜底歌词", lrc?.lines?.first()?.text)
            repo.closeAll()
        } finally {
            tmpDir.deleteRecursively()
        }
    }
}
