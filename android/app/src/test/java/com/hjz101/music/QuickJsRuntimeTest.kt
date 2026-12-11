package com.hjz101.music

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.QuickJsPluginRuntime
import com.hjz101.music.plugin.ShimSources
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import java.io.File

class QuickJsRuntimeTest {
    private fun loadSharedShims(): ShimSources {
        val shimsDir = File("../../shared/js-shims").canonicalFile
        return ShimSources(
            coreShims = File(shimsDir, "core-shims.js").readText(Charsets.UTF_8),
            bootstrapMusicFree = File(shimsDir, "bootstrap-musicfree.js").readText(Charsets.UTF_8),
            bootstrapLx = File(shimsDir, "bootstrap-lx.js").readText(Charsets.UTF_8),
            bootstrapQt = File(shimsDir, "bootstrap-qt.js").readText(Charsets.UTF_8)
        )
    }

    @Test
    fun executesMusicFreeSearchAndLxResolveUsingSharedJsShims() = runBlocking {
        val shims = loadSharedShims()
        val mockHttp = object : HttpBridgeClient {
            override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
                return when {
                    request.url.contains("search.example") -> BridgeHttpResponse(
                        statusCode = 200,
                        headers = mapOf("content-type" to "application/json"),
                        body = """{"items":[{"id":"song-7","title":"晴天","artist":"周杰伦","duration":269}]}"""
                    )
                    request.url.contains("lx-api.example") -> BridgeHttpResponse(
                        statusCode = 200,
                        headers = mapOf("content-type" to "application/json"),
                        body = """{"url":"https://cdn.example/song-7-flac.flac"}"""
                    )
                    else -> BridgeHttpResponse(404, emptyMap(), "{}")
                }
            }
        }

        // 1. MusicFree catalog plugin using axios + crypto-js + standard songmid/lyric/tlyric keys
        val mfCode = """
            const axios = require("axios");
            const CryptoJS = require("crypto-js");
            module.exports = {
              platform: "QQ音乐",
              version: "1.0.0",
              async search(query, page, type) {
                const sig = CryptoJS.MD5(query).toString();
                const res = await axios.get("https://search.example/api?q=" + encodeURIComponent(query) + "&sig=" + sig);
                return { isEnd: true, data: res.data.items };
              },
              async getLyric(item) {
                return { lyric: "[00:01.00]Hello", tlyric: "[00:01.00]你好" };
              }
            };
        """.trimIndent()

        val mfRuntime = QuickJsPluginRuntime("mf-demo", PluginProtocolKind.MUSICFREE, shims, mockHttp)
        try {
            val meta = mfRuntime.loadPlugin(mfCode)
            assertEquals("QQ音乐", meta.name)
            assertEquals(listOf("tx"), meta.supportedPlatforms)
            val tracks = mfRuntime.searchMusicFree("晴天", page = 1)
            assertEquals(1, tracks.size)
            assertEquals("song-7", tracks[0].id)
            assertEquals("tx", tracks[0].platformCode)
            assertEquals("周杰伦", tracks[0].artist)

            val doc = mfRuntime.fetchMusicFreeLyric(tracks[0])
            assertNotNull(doc)
            assertEquals("Hello", doc?.lines?.first()?.text)
            assertEquals("你好", doc?.lines?.first()?.translation)
        } finally {
            mfRuntime.close()
        }

        // 2. LX Music direct resolver plugin using lx.request from shared/js-shims/bootstrap-lx.js
        val lxCode = """
            // @name DemoLX
            // @version 2.0.0
            lx.on(lx.EVENT_NAMES.request, ({ source, action, info }) => {
              return new Promise((resolve, reject) => {
                lx.request("https://lx-api.example/url/" + info.musicInfo.id, { method: "GET" }, (err, resp) => {
                  if (err) reject(err);
                  else resolve(resp.body.url);
                });
              });
            });
            lx.send(lx.EVENT_NAMES.inited, { sources: { tx: { type: "music", actions: ["musicUrl"], qualitys: ["flac", "320k"] } } });
        """.trimIndent()

        val lxRuntime = QuickJsPluginRuntime("lx-demo", PluginProtocolKind.LX, shims, mockHttp)
        try {
            val meta = lxRuntime.loadPlugin(lxCode)
            assertEquals("DemoLX", meta.name)
            assertEquals(listOf("tx"), meta.supportedPlatforms)
            val resolved = lxRuntime.resolveLxMedia(
                track = Track(id = "song-7", sourceId = "mf-demo", title = "晴天", artist = "周杰伦"),
                sourcePlatform = "QQ音乐",
                quality = AudioQuality.FLAC
            )
            assertNotNull(resolved)
            assertEquals("https://cdn.example/song-7-flac.flac", resolved?.url)
            assertEquals(AudioQuality.FLAC, resolved?.quality)
        } finally {
            lxRuntime.close()
        }

        // 3. QT direct resolver plugin using globalThis.MusicPlugin + shared/js-shims/bootstrap-qt.js
        val qtCode = """
            globalThis.MusicPlugin = {
              info: { name: "DemoQT", version: "1.1.0", sources: { tx: ["flac", "320k"] } },
              async getMusicUrl(source, songId, quality) {
                return "https://qt-cdn.example/" + source + "/" + songId + "." + quality;
              }
            };
        """.trimIndent()

        val qtRuntime = QuickJsPluginRuntime("qt-demo", PluginProtocolKind.QT, shims, mockHttp)
        try {
            val meta = qtRuntime.loadPlugin(qtCode)
            assertEquals("DemoQT", meta.name)
            assertEquals(listOf("tx"), meta.supportedPlatforms)
            val resolved = qtRuntime.resolveQtMedia(
                track = Track(id = "mid-99", sourceId = "mf-demo", title = "七里香", artist = "周杰伦"),
                sourcePlatform = "tx",
                quality = AudioQuality.FLAC
            )
            assertNotNull(resolved)
            assertEquals("https://qt-cdn.example/tx/mid-99.flac", resolved?.url)
        } finally {
            qtRuntime.close()
        }
    }
}
