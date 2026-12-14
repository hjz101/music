package com.hjz101.music

import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricPronunciationEngine
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteSourceConfig
import com.hjz101.music.remote.RemoteSourceKind
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.storage.M3UPlaylistCodec
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class CoreModulesUnitTest {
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
    fun lyricOverrideStorePersistsOffsetAndCustomLrc() = runBlocking {
        val dir = Files.createTempDirectory("xinran-lrc-test").toFile()
        try {
            val store = LyricOverrideStore(dir)
            val baseDoc = LrcParser.parse("[00:10.00]Original Line")

            store.setOffset("k1", 2.5)
            val shifted = store.resolveDocument("k1", baseDoc)
            assertNotNull(shifted)
            assertEquals(12.5, shifted!!.lines.first().timeSec, 0.01)

            store.setCustomLrc("k1", "[00:05.00]Custom Override")
            val overridden = store.resolveDocument("k1", baseDoc)
            assertEquals("Custom Override", overridden?.lines?.first()?.text)
            assertEquals(7.5, overridden!!.lines.first().timeSec, 0.01)

            // Reload from disk
            val reloaded = LyricOverrideStore(dir)
            assertEquals(2.5, reloaded.get("k1")?.offsetSec ?: 0.0, 0.001)
            assertEquals("Custom Override", reloaded.resolveDocument("k1", baseDoc)?.lines?.first()?.text)

            // Offset clamps within [-15, 15]
            store.setOffset("k2", 99.0)
            assertEquals(15.0, store.get("k2")?.offsetSec ?: 0.0, 0.001)

            // Japanese kana romanization works
            val romaji = LyricPronunciationEngine.romanize("さくら")
            assertNotNull(romaji)
            assertTrue(romaji!!.contains("sa") && romaji.contains("ku") && romaji.contains("ra"))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun metadataOverrideStoreAndM3uCodecRoundTrip() = runBlocking {
        val dir = Files.createTempDirectory("xinran-meta-test").toFile()
        try {
            val store = LocalMetadataOverrideStore(dir)
            val raw = Track("t1", "local", null, "RawTitle", "RawArtist", "RawAlbum", durationSec = 210.0)
            store.saveOverride(raw.stableKey, "晴天", "周杰伦", "叶惠美")

            val applied = store.applyOverride(raw)
            assertEquals("晴天", applied.title)
            assertEquals("周杰伦", applied.artist)
            assertEquals("叶惠美", applied.album)

            val reloaded = LocalMetadataOverrideStore(dir)
            assertEquals("晴天", reloaded.applyOverride(raw).title)

            val exported = M3UPlaylistCodec.export("精选歌单", listOf(applied))
            assertTrue(exported.startsWith("#EXTM3U"))
            val (parsedName, parsedTracks) = M3UPlaylistCodec.parse(exported, fallbackName = "Fallback")
            assertEquals("精选歌单", parsedName)
            assertEquals(1, parsedTracks.size)
            assertEquals("晴天", parsedTracks.first().title)
            assertEquals("周杰伦", parsedTracks.first().artist)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun remoteLibraryManagerPersistsSourcesAndScopesAuthHeaders() = runBlocking {
        val dir = Files.createTempDirectory("xinran-remote-test").toFile()
        try {
            val mgr = RemoteLibraryManager(dir)
            val dav = RemoteSourceConfig(
                id = "dav-1",
                name = "Home NAS",
                kind = RemoteSourceKind.WEBDAV,
                baseUrl = "https://nas.local:8443/dav",
                username = "alice",
                password = "secret"
            )
            mgr.addSource(dav)

            val headers = mgr.resolveRemoteHeaders("https://nas.local:8443/dav/music/song.flac")
            assertTrue(headers["Authorization"]?.startsWith("Basic ") == true)

            // Must NOT leak Basic auth headers to unrelated hosts
            val unrelated = mgr.resolveRemoteHeaders("https://evil.example/song.flac")
            assertTrue(unrelated.isEmpty())

            val reloaded = RemoteLibraryManager(dir)
            assertEquals(1, reloaded.sources.value.size)
            assertEquals("Home NAS", reloaded.sources.value.first().name)

            reloaded.removeSource("dav-1")
            assertTrue(reloaded.sources.value.isEmpty())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun pluginRepositoryPrioritizesLxOverCr3AndPersistsFavorites() = runBlocking {
        val dir = Files.createTempDirectory("xinran-repo-test").toFile()
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse =
                BridgeHttpResponse(200, emptyMap(), "{}")
        }
        try {
            val repo = PluginRepository(dir, loadSharedShims(), mockHttp)
            val cr3Code = """
                exports.manifest = { manifestVersion: 3, id: "p.cr3", name: "CR3Resolver", version: "1.0.0", engines: { logicRuntime: "ceru-js@1" } };
                exports.activate = function (ctx) {
                  ctx.providers.register("tx", {
                    tracks: {
                      async resolve(ref, q) { return ctx.playback.success({ url: "https://cr3.test/song.flac", quality: q }); }
                    }
                  });
                };
            """.trimIndent()
            val lxCode = """
                // @name LXResolver
                // @version 1.0.0
                lx.on(lx.EVENT_NAMES.request, () => Promise.resolve("https://lx.test/song.flac"));
                lx.send(lx.EVENT_NAMES.inited, { sources: { tx: { type: "music", actions: ["musicUrl"], qualitys: ["flac"] } } });
            """.trimIndent()

            val cr3Plugin = repo.importPlugin(cr3Code)
            val track = Track("s1", "official::tx", "tx", "晴天", "周杰伦")

            // With only CR3 installed, CR3 resolves the URL
            val fromCr3 = repo.resolveMedia(track, AudioQuality.FLAC)
            assertEquals("https://cr3.test/song.flac", fromCr3?.url)

            // Once LX is installed, LX takes precedence over CR3
            val lxPlugin = repo.importPlugin(lxCode)
            val fromLx = repo.resolveMedia(track, AudioQuality.FLAC)
            assertEquals("https://lx.test/song.flac", fromLx?.url)

            // Favorites toggle & persistence
            repo.toggleFavorite(track)
            assertEquals(1, repo.favorites.value.size)
            repo.toggleFavorite(track)
            assertTrue(repo.favorites.value.isEmpty())

            // Delete plugins cleanly
            repo.deletePlugin(lxPlugin.id)
            repo.deletePlugin(cr3Plugin.id)
            assertTrue(repo.plugins.value.isEmpty())
            repo.closeAll()
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun daily30IsDeterministicPerPlatformAndCappedAt30() {
        val pool = (1..50).map { i -> Track("id-$i", "official::tx", "tx", "Song $i", "Artist $i") }
        val tx1 = CatalogService.buildDaily30(pool, "tx")
        val tx2 = CatalogService.buildDaily30(pool, "tx")
        val wy1 = CatalogService.buildDaily30(pool, "wy")

        assertEquals(30, tx1.size)
        assertEquals(tx1.map { it.id }, tx2.map { it.id })
        assertNotEquals(tx1.map { it.id }, wy1.map { it.id })

        assertEquals("tx", PlatformCode.normalize("QQ音乐"))
        assertEquals("wy", PlatformCode.normalize("网易云"))
        assertEquals("kg", PlatformCode.normalize("酷狗"))
        assertEquals("kw", PlatformCode.normalize("酷我"))
        assertEquals("mg", PlatformCode.normalize("咪咕"))
        assertEquals("qs", PlatformCode.normalize("汽水音乐"))
    }
}
