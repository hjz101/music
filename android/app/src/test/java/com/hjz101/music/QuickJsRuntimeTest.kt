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
            bootstrapQt = File(shimsDir, "bootstrap-qt.js").readText(Charsets.UTF_8),
            bootstrapCr3 = File(shimsDir, "bootstrap-cr3.js").readText(Charsets.UTF_8)
        )
    }

    @Test
    fun executesMusicFreeLxQtAndCr3UsingSharedJsShims() = runBlocking {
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
                    request.url.contains("cr3-api.example") -> BridgeHttpResponse(
                        statusCode = 200,
                        headers = mapOf("content-type" to "application/json"),
                        body = """{"stream":"https://cr3-cdn.example/wy-42.flac"}"""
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

        // 4. CR3 plugin using shared/js-shims/bootstrap-cr3.js (search + resolve + lyrics)
        val cr3Code = """
            exports.manifest = {
              manifestVersion: 3,
              id: "demo.cr3",
              name: "DemoCR3",
              version: "3.0.1",
              engines: { hostApi: "^3.0.0", logicRuntime: "ceru-js@1" },
              contributes: {
                providers: [{ id: "wy", name: "网易云音乐", qualities: ["128k", "320k", "flac"] }]
              }
            };
            exports.activate = function (ctx) {
              ctx.providers.register("wy", {
                tracks: {
                  async search(req) {
                    return {
                      items: [{
                        ref: { pluginId: "demo.cr3", providerId: "wy", kind: "track", id: "wy-42" },
                        title: "夜曲",
                        artists: [{ name: "周杰伦" }],
                        album: { title: "十一月的萧邦" },
                        durationMs: 226000
                      }]
                    };
                  },
                  async resolve(ref, quality) {
                    const data = await ctx.http.get("https://cr3-api.example/resolve?id=" + ref.id);
                    return ctx.playback.success({
                      url: data.stream,
                      quality: quality,
                      requestHeaders: { Referer: "https://music.163.com/" }
                    });
                  },
                  async lyrics(ref) {
                    return { lrc: "[00:02.00]为你弹奏肖邦的夜曲", tlyric: "[00:02.00]Nocturne" };
                  }
                }
              });
            };
        """.trimIndent()

        val cr3Runtime = QuickJsPluginRuntime("cr3-demo", PluginProtocolKind.CR3, shims, mockHttp)
        try {
            val meta = cr3Runtime.loadPlugin(cr3Code)
            assertEquals("DemoCR3", meta.name)
            assertEquals("3.0.1", meta.version)
            assertEquals(listOf("wy"), meta.supportedPlatforms)

            val tracks = cr3Runtime.searchCr3("夜曲", platformCode = "wy")
            assertEquals(1, tracks.size)
            assertEquals("wy-42", tracks[0].id)
            assertEquals("wy", tracks[0].platformCode)
            assertEquals("周杰伦", tracks[0].artist)
            assertEquals("十一月的萧邦", tracks[0].album)

            val resolved = cr3Runtime.resolveCr3Media(tracks[0], "wy", AudioQuality.FLAC)
            assertNotNull(resolved)
            assertEquals("https://cr3-cdn.example/wy-42.flac", resolved?.url)
            assertEquals("https://music.163.com/", resolved?.headers?.get("Referer"))

            val lyric = cr3Runtime.fetchCr3Lyric(tracks[0])
            assertNotNull(lyric)
            assertEquals("为你弹奏肖邦的夜曲", lyric?.lines?.first()?.text)
            assertEquals("Nocturne", lyric?.lines?.first()?.translation)
        } finally {
            cr3Runtime.close()
        }
    }
}
