package com.hjz101.music.catalog

import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.CatalogOrigin
import com.hjz101.music.model.FeaturedChartPreview
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PlatformPortalSnapshot
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.TopListSummary
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.net.URLEncoder
import java.util.Base64

/**
 * Official public catalog and lyrics service covering all 6 platforms
 * (kg, tx, wy, kw, mg, qs), ported from iOS MusicCore OfficialCatalogProvider.
 * Audio stream URL resolution remains strictly delegated to user-installed plugins.
 */
class OfficialCatalogService(
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    companion object {
        val ALL_PLATFORMS = listOf("tx", "wy", "kg", "kw", "mg", "qs")
        private const val DEFAULT_UA =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    }

    suspend fun loadPortalSnapshot(platformCode: String): PlatformPortalSnapshot? {
        val code = PlatformCode.normalize(platformCode) ?: return null
        return when (code) {
            "wy" -> loadNeteasePortal()
            "tx" -> loadQQPortal()
            "kg" -> loadKugouPortal()
            "kw" -> loadKuwoPortal()
            "mg" -> loadMiguPortal()
            "qs" -> loadQishuiPortal()
            else -> null
        }
    }

    suspend fun search(query: String, platformCode: String? = null, limit: Int = 20): List<Track> {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return emptyList()
        val normalized = platformCode?.let { PlatformCode.normalize(it) }
        val targets = if (normalized != null) listOf(normalized) else listOf("tx", "wy", "kg", "kw", "mg")

        return coroutineScope {
            targets.map { code ->
                async {
                    try {
                        when (code) {
                            "wy" -> searchNetease(trimmed, limit)
                            "tx" -> searchQQ(trimmed, limit)
                            "kg" -> searchKugou(trimmed, limit)
                            "kw" -> searchKuwo(trimmed, limit)
                            "mg" -> searchMigu(trimmed, limit)
                            "qs" -> searchQishui(trimmed, limit)
                            else -> emptyList()
                        }
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        emptyList()
                    }
                }
            }.awaitAll().flatten()
        }
    }

    suspend fun fetchLyrics(track: Track): LyricDocument? {
        val code = PlatformCode.normalize(track.platformCode) ?: return null
        return try {
            when (code) {
                "wy" -> fetchNeteaseLyric(track)
                "tx" -> fetchQQLyric(track)
                "kg" -> fetchKugouLyric(track)
                "kw" -> fetchKuwoLyric(track)
                "mg" -> fetchMiguLyric(track)
                else -> null
            }
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
    }

    // =========================================================================
    // 1. NetEase Cloud Music (wy)
    // =========================================================================

    private suspend fun loadNeteasePortal(): PlatformPortalSnapshot? = coroutineScope {
        val topListsDeferred = async {
            runCatchingNonCancel {
                val root = getJson("https://music.163.com/api/toplist", referer = "https://music.163.com/")
                val arr = root["list"] as? JsonArray ?: return@runCatchingNonCancel emptyList()
                arr.take(12).mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val id = o.str("id") ?: return@mapNotNull null
                    val title = o.str("name") ?: return@mapNotNull null
                    TopListSummary(
                        id = id,
                        platformCode = "wy",
                        title = title,
                        description = o.str("updateFrequency") ?: "每天更新",
                        artworkUrl = cleanUrl(o.str("coverImgUrl"))
                    )
                }
            } ?: emptyList()
        }
        val newSongsDeferred = async {
            runCatchingNonCancel {
                val root = getJson(
                    "https://music.163.com/api/personalized/newsong?limit=20",
                    referer = "https://music.163.com/"
                )
                val arr = root["result"] as? JsonArray ?: return@runCatchingNonCancel emptyList()
                arr.mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val song = o["song"] as? JsonObject ?: o
                    parseNeteaseTrack(song, fallbackPic = o.str("picUrl"))
                }
            } ?: emptyList()
        }
        val playlistsDeferred = async {
            runCatchingNonCancel {
                val root = getJson(
                    "https://music.163.com/api/playlist/list?order=hot&limit=12&offset=0",
                    referer = "https://music.163.com/"
                )
                val arr = root["playlists"] as? JsonArray ?: return@runCatchingNonCancel emptyList()
                arr.mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val id = o.str("id") ?: return@mapNotNull null
                    val title = o.str("name") ?: return@mapNotNull null
                    RemotePlaylist(
                        id = id,
                        platformCode = "wy",
                        title = title,
                        creator = (o["creator"] as? JsonObject)?.str("nickname"),
                        artworkUrl = cleanUrl(o.str("coverImgUrl")),
                        playCount = o.longVal("playCount"),
                        trackCount = o.intVal("trackCount")
                    )
                }
            } ?: emptyList()
        }

        val topLists = topListsDeferred.await()
        val freshTracks = newSongsDeferred.await()
        val playlists = playlistsDeferred.await()

        val featured = topLists.take(2).map { summary ->
            async {
                val tracks = runCatchingNonCancel { fetchNeteasePlaylistTracks(summary.id) } ?: emptyList()
                FeaturedChartPreview(
                    summary = summary,
                    previewTracks = tracks.take(3),
                    allTracks = tracks,
                    origin = CatalogOrigin.OFFICIAL
                )
            }
        }.awaitAll().filter { it.allTracks.isNotEmpty() }

        buildOfficialSnapshot("wy", topLists, featured, freshTracks, playlists)
    }

    private suspend fun fetchNeteasePlaylistTracks(id: String): List<Track> {
        val root = getJson(
            "https://music.163.com/api/v6/playlist/detail?id=${enc(id)}&n=30",
            referer = "https://music.163.com/"
        )
        val pl = root["playlist"] as? JsonObject ?: return emptyList()
        val tracksArr = pl["tracks"] as? JsonArray ?: return emptyList()
        return tracksArr.take(30).mapNotNull { el -> parseNeteaseTrack(el as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun searchNetease(query: String, limit: Int): List<Track> {
        val root = getJson(
            "https://music.163.com/api/cloudsearch/pc?s=${enc(query)}&type=1&limit=$limit&offset=0",
            referer = "https://music.163.com/"
        )
        val result = root["result"] as? JsonObject ?: return emptyList()
        val songs = result["songs"] as? JsonArray ?: return emptyList()
        return songs.mapNotNull { el -> parseNeteaseTrack(el as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun fetchNeteaseLyric(track: Track): LyricDocument? {
        val root = getJson(
            "https://music.163.com/api/song/lyric?id=${enc(track.id)}&lv=1&tv=1",
            referer = "https://music.163.com/"
        )
        val lrc = (root["lrc"] as? JsonObject)?.str("lyric") ?: return null
        val tlyric = (root["tlyric"] as? JsonObject)?.str("lyric")
        return LrcParser.parse(lrc, tlyric).takeIf { it.lines.isNotEmpty() }
    }

    private fun parseNeteaseTrack(o: JsonObject, fallbackPic: String? = null): Track? {
        val id = o.str("id") ?: return null
        val title = o.str("name") ?: return null
        val artistsArr = (o["ar"] as? JsonArray) ?: (o["artists"] as? JsonArray)
        val artist = artistsArr
            ?.mapNotNull { (it as? JsonObject)?.str("name") }
            ?.filter { it.isNotBlank() }
            ?.joinToString(" / ")
            ?.takeIf { it.isNotBlank() }
            ?: "未知歌手"
        val albumObj = (o["al"] as? JsonObject) ?: (o["album"] as? JsonObject)
        val album = albumObj?.str("name")
        val artwork = cleanUrl(albumObj?.str("picUrl") ?: fallbackPic)
        val durationMs = o.doubleVal("dt") ?: o.doubleVal("duration")
        return Track(
            id = id,
            sourceId = "official::wy",
            platformCode = "wy",
            title = title,
            artist = artist,
            album = album,
            artworkUrl = artwork,
            durationSec = durationMs?.div(1000.0),
            rawPayloadJson = o.toString()
        )
    }

    // =========================================================================
    // 2. QQ Music (tx)
    // =========================================================================

    private suspend fun loadQQPortal(): PlatformPortalSnapshot? = coroutineScope {
        val chartsDeferred = async {
            runCatchingNonCancel {
                val payload = """{"toplist":{"module":"musicToplist.ToplistInfoServer","method":"GetAll","param":{}}}"""
                val root = postJson("https://u.y.qq.com/cgi-bin/musicu.fcg", payload, referer = "https://y.qq.com/")
                val groups = ((root["toplist"] as? JsonObject)?.get("data") as? JsonObject)?.get("group") as? JsonArray
                    ?: return@runCatchingNonCancel emptyList()
                val out = mutableListOf<TopListSummary>()
                for (g in groups) {
                    val toplistArr = (g as? JsonObject)?.get("toplist") as? JsonArray ?: continue
                    for (item in toplistArr) {
                        val o = item as? JsonObject ?: continue
                        val id = o.str("topId") ?: continue
                        val title = o.str("title") ?: continue
                        out.add(
                            TopListSummary(
                                id = id,
                                platformCode = "tx",
                                title = title,
                                description = o.str("updateKey") ?: "每天更新",
                                artworkUrl = cleanUrl(o.str("frontPicUrl") ?: o.str("headPicUrl"))
                            )
                        )
                    }
                }
                out.take(12)
            } ?: emptyList()
        }

        val playlistsDeferred = async {
            runCatchingNonCancel {
                val root = getJson(
                    "https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg?picmid=1&rnd=0.5&g_tk=5381&loginUin=0&hostUin=0&format=json&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq.json&needNewCode=0&categoryId=10000000&sortId=5&sin=0&ein=11",
                    referer = "https://y.qq.com/"
                )
                val list = (root["data"] as? JsonObject)?.get("list") as? JsonArray ?: return@runCatchingNonCancel emptyList()
                list.mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val id = o.str("dissid") ?: return@mapNotNull null
                    val title = o.str("dissname") ?: return@mapNotNull null
                    RemotePlaylist(
                        id = id,
                        platformCode = "tx",
                        title = title,
                        creator = (o["creator"] as? JsonObject)?.str("name"),
                        artworkUrl = cleanUrl(o.str("imgurl")),
                        playCount = o.longVal("listennum")
                    )
                }
            } ?: emptyList()
        }

        val topLists = chartsDeferred.await().ifEmpty {
            listOf(
                TopListSummary("26", "tx", "热歌榜", "每天更新"),
                TopListSummary("27", "tx", "新歌榜", "每天更新")
            )
        }
        val featured = topLists.take(2).map { summary ->
            async {
                val tracks = runCatchingNonCancel { fetchQQChartTracks(summary.id) } ?: emptyList()
                FeaturedChartPreview(
                    summary = summary,
                    previewTracks = tracks.take(3),
                    allTracks = tracks,
                    origin = CatalogOrigin.OFFICIAL
                )
            }
        }.awaitAll().filter { it.allTracks.isNotEmpty() }

        val freshTracks = featured.getOrNull(1)?.allTracks ?: featured.firstOrNull()?.allTracks ?: emptyList()
        val playlists = playlistsDeferred.await()

        buildOfficialSnapshot("tx", topLists, featured, freshTracks, playlists)
    }

    private suspend fun fetchQQChartTracks(topId: String): List<Track> {
        val topIdInt = topId.toIntOrNull() ?: 26
        val payload =
            """{"detail":{"module":"musicToplist.ToplistInfoServer","method":"GetDetail","param":{"topId":$topIdInt,"offset":0,"num":30}}}"""
        val root = postJson("https://u.y.qq.com/cgi-bin/musicu.fcg", payload, referer = "https://y.qq.com/")
        val data = (root["detail"] as? JsonObject)?.get("data") as? JsonObject ?: return emptyList()
        val songs = (data["songInfoList"] as? JsonArray) ?: return emptyList()
        return songs.mapNotNull { parseQQTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun searchQQ(query: String, limit: Int): List<Track> {
        val payload = buildJsonObject {
            put("req", buildJsonObject {
                put("module", "music.search.SearchCgiService")
                put("method", "DoSearchForQQMusicDesktop")
                put("param", buildJsonObject {
                    put("query", query)
                    put("page_num", 1)
                    put("num_per_page", limit)
                    put("search_type", 0)
                })
            })
        }.toString()
        val root = postJson("https://u.y.qq.com/cgi-bin/musicu.fcg", payload, referer = "https://y.qq.com/")
        val body = ((root["req"] as? JsonObject)?.get("data") as? JsonObject)?.get("body") as? JsonObject
        val list = (body?.get("song") as? JsonObject)?.get("list") as? JsonArray ?: return emptyList()
        return list.mapNotNull { parseQQTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun fetchQQLyric(track: Track): LyricDocument? {
        val root = getJson(
            "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=${enc(track.id)}&format=json&nobase64=0",
            referer = "https://y.qq.com/"
        )
        val rawB64 = root.str("lyric") ?: return null
        val lrc = decodeBase64Utf8(rawB64) ?: return null
        val trans = root.str("trans")?.let { decodeBase64Utf8(it) }
        return LrcParser.parse(lrc, trans).takeIf { it.lines.isNotEmpty() }
    }

    private fun parseQQTrack(o: JsonObject): Track? {
        val mid = o.str("mid") ?: o.str("songmid") ?: o.str("id") ?: return null
        val title = o.str("title") ?: o.str("name") ?: o.str("songname") ?: return null
        val singers = (o["singer"] as? JsonArray)
            ?.mapNotNull { (it as? JsonObject)?.str("name") }
            ?.filter { it.isNotBlank() }
            ?.joinToString(" / ")
            ?.takeIf { it.isNotBlank() }
            ?: "未知歌手"
        val albumObj = o["album"] as? JsonObject
        val albumName = albumObj?.str("name") ?: o.str("albumname")
        val albumMid = albumObj?.str("mid") ?: o.str("albummid")
        val artwork = albumMid?.takeIf { it.isNotBlank() }
            ?.let { "https://y.gtimg.cn/music/photo_new/T002R300x300M000$it.jpg" }
        val duration = o.doubleVal("interval")
        return Track(
            id = mid,
            sourceId = "official::tx",
            platformCode = "tx",
            title = title,
            artist = singers,
            album = albumName,
            artworkUrl = artwork,
            durationSec = duration,
            rawPayloadJson = o.toString()
        )
    }

    // =========================================================================
    // 3. Kugou Music (kg)
    // =========================================================================

    private suspend fun getKugouMobileJson(pathAndQuery: String): JsonObject {
        val hosts = listOf(
            "http://mobilecdn.kugou.com",
            "http://mobilecdnbj.kugou.com",
            "https://mobilecdn.kugou.com",
            "https://mobilecdnbj.kugou.com"
        )
        var lastError: Throwable? = null
        for (base in hosts) {
            try {
                val root = getJson("$base$pathAndQuery", referer = "https://m.kugou.com/")
                val errCode = root.intVal("errcode")
                if (errCode != null && errCode != 0 && root["data"] == null) continue
                return root
            } catch (c: CancellationException) {
                throw c
            } catch (err: Throwable) {
                lastError = err
            }
        }
        throw lastError ?: IllegalStateException("Kugou mobile endpoints unavailable")
    }

    private suspend fun loadKugouPortal(): PlatformPortalSnapshot? = coroutineScope {
        val topListsDeferred = async {
            runCatchingNonCancel {
                val root = getKugouMobileJson(
                    "/api/v3/rank/list?version=9108&plat=0&showtype=2&parentid=0&apiver=6&area_code=1&withsong=1"
                )
                val info = (root["data"] as? JsonObject)?.get("info") as? JsonArray ?: return@runCatchingNonCancel emptyList()
                val preferredOrder = listOf("8888", "6666", "31308", "31310", "23784", "33160")
                info.mapNotNull { el ->
                    val o = el as? JsonObject ?: return@mapNotNull null
                    val id = o.str("rankid") ?: return@mapNotNull null
                    val title = o.str("rankname") ?: return@mapNotNull null
                    TopListSummary(
                        id = id,
                        platformCode = "kg",
                        title = title,
                        description = o.str("update_frequency") ?: "每天更新",
                        artworkUrl = cleanUrl((o.str("imgurl") ?: o.str("banner7url"))?.replace("{size}", "400"))
                    )
                }.sortedBy { s ->
                    val idx = preferredOrder.indexOf(s.id)
                    if (idx >= 0) idx else Int.MAX_VALUE
                }.take(12)
            } ?: emptyList()
        }

        val topLists = topListsDeferred.await().ifEmpty {
            listOf(
                TopListSummary("8888", "kg", "酷狗TOP500", "每天更新"),
                TopListSummary("6666", "kg", "酷狗飙升榜", "每天更新")
            )
        }
        val featured = topLists.take(2).map { summary ->
            async {
                val tracks = runCatchingNonCancel { fetchKugouChartTracks(summary.id) } ?: emptyList()
                FeaturedChartPreview(
                    summary = summary,
                    previewTracks = tracks.take(3),
                    allTracks = tracks,
                    origin = CatalogOrigin.OFFICIAL
                )
            }
        }.awaitAll().filter { it.allTracks.isNotEmpty() }

        val freshTracks = featured.getOrNull(1)?.allTracks ?: featured.firstOrNull()?.allTracks ?: emptyList()
        buildOfficialSnapshot("kg", topLists, featured, freshTracks, emptyList())
    }

    private suspend fun fetchKugouChartTracks(rankId: String): List<Track> {
        val root = getKugouMobileJson(
            "/api/v3/rank/song?version=9108&ranktype=1&plat=0&pagesize=30&area_code=1&page=1&rankid=${enc(rankId)}&with_res_tag=0"
        )
        val info = (root["data"] as? JsonObject)?.get("info") as? JsonArray ?: return emptyList()
        return info.mapNotNull { parseKugouTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun searchKugou(query: String, limit: Int): List<Track> {
        val root = getJson(
            "https://songsearch.kugou.com/song_search_v2?keyword=${enc(query)}&page=1&pagesize=$limit&platform=WebFilter",
            referer = "https://www.kugou.com/"
        )
        val lists = (root["data"] as? JsonObject)?.get("lists") as? JsonArray ?: return emptyList()
        return lists.mapNotNull { parseKugouTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun fetchKugouLyric(track: Track): LyricDocument? {
        val searchRoot = getJson(
            "https://krcs.kugou.com/search?ver=1&man=yes&client=mobi&hash=${enc(track.id)}&keyword=${enc("${track.artist}-${track.title}")}",
            referer = "https://m.kugou.com/"
        )
        val candidates = searchRoot["candidates"] as? JsonArray ?: return null
        val first = candidates.firstOrNull() as? JsonObject ?: return null
        val id = first.str("id") ?: return null
        val accesskey = first.str("accesskey") ?: return null
        val dlRoot = getJson(
            "https://lyrics.kugou.com/download?ver=1&client=pc&id=${enc(id)}&accesskey=${enc(accesskey)}&fmt=lrc&charset=utf8",
            referer = "https://m.kugou.com/"
        )
        val contentB64 = dlRoot.str("content") ?: return null
        val lrc = decodeBase64Utf8(contentB64) ?: return null
        return LrcParser.parse(lrc).takeIf { it.lines.isNotEmpty() }
    }

    private fun parseKugouTrack(o: JsonObject): Track? {
        val hash = o.str("hash") ?: o.str("FileHash") ?: o.str("SQFileHash") ?: return null
        val rawFilename = o.str("filename") ?: o.str("FileName")
        val title = o.str("songname") ?: o.str("SongName")
            ?: rawFilename?.substringAfter(" - ", rawFilename) ?: return null
        val artist = o.str("singername") ?: o.str("SingerName")
            ?: rawFilename?.substringBefore(" - ", "未知歌手") ?: "未知歌手"
        val album = o.str("album_name") ?: o.str("AlbumName")
        val duration = o.doubleVal("duration") ?: o.doubleVal("Duration")
        val artwork = cleanUrl(o.str("album_sizable_cover")?.replace("{size}", "400"))
        return Track(
            id = hash,
            sourceId = "official::kg",
            platformCode = "kg",
            title = title,
            artist = artist,
            album = album,
            artworkUrl = artwork,
            durationSec = duration,
            rawPayloadJson = o.toString()
        )
    }

    // =========================================================================
    // 4. Kuwo Music (kw)
    // =========================================================================

    private suspend fun loadKuwoPortal(): PlatformPortalSnapshot? = coroutineScope {
        val topLists = listOf(
            TopListSummary("93", "kw", "酷我飙升榜", "每天更新"),
            TopListSummary("17", "kw", "酷我新歌榜", "每天更新"),
            TopListSummary("16", "kw", "酷我热歌榜", "每天更新")
        )
        val featured = topLists.take(2).map { summary ->
            async {
                val tracks = runCatchingNonCancel { fetchKuwoChartTracks(summary.id) } ?: emptyList()
                FeaturedChartPreview(
                    summary = summary,
                    previewTracks = tracks.take(3),
                    allTracks = tracks,
                    origin = CatalogOrigin.OFFICIAL
                )
            }
        }.awaitAll().filter { it.allTracks.isNotEmpty() }

        val freshTracks = featured.getOrNull(1)?.allTracks ?: featured.firstOrNull()?.allTracks ?: emptyList()
        buildOfficialSnapshot("kw", topLists, featured, freshTracks, emptyList())
    }

    private suspend fun fetchKuwoChartTracks(bangId: String): List<Track> {
        val root = getJson(
            "https://kbangserver.kuwo.cn/ksong.s?from=pc&fmt=json&pn=0&rn=30&type=bang&data=content&id=${enc(bangId)}&show_copyright_off=0&pcmp4=1&isbang=1",
            referer = "https://www.kuwo.cn/"
        )
        val arr = root["musiclist"] as? JsonArray ?: return emptyList()
        return arr.mapNotNull { parseKuwoTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun searchKuwo(query: String, limit: Int): List<Track> {
        val root = getJson(
            "https://search.kuwo.cn/r.s?all=${enc(query)}&ft=music&rformat=json&encoding=utf8&pn=0&rn=$limit&vipver=MUSIC_8.0.3.1",
            referer = "https://www.kuwo.cn/"
        )
        val arr = root["abslist"] as? JsonArray ?: return emptyList()
        return arr.mapNotNull { parseKuwoTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun fetchKuwoLyric(track: Track): LyricDocument? {
        val rid = track.id.removePrefix("MUSIC_")
        val root = getJson(
            "https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=${enc(rid)}",
            referer = "https://m.kuwo.cn/"
        )
        val lrclist = (root["data"] as? JsonObject)?.get("lrclist") as? JsonArray ?: return null
        val lrcText = buildString {
            for (el in lrclist) {
                val o = el as? JsonObject ?: continue
                val sec = o.doubleVal("time") ?: continue
                val line = o.str("lineLyric") ?: continue
                val mins = (sec / 60).toInt()
                val rem = sec - mins * 60
                append(String.format("[%02d:%05.2f]%s\n", mins, rem, line))
            }
        }
        return LrcParser.parse(lrcText).takeIf { it.lines.isNotEmpty() }
    }

    private fun parseKuwoTrack(o: JsonObject): Track? {
        val rawId = o.str("id") ?: o.str("MUSICRID") ?: o.str("rid") ?: return null
        val id = rawId.removePrefix("MUSIC_")
        val title = o.str("name") ?: o.str("SONGNAME") ?: return null
        val artist = o.str("artist") ?: o.str("ARTIST") ?: "未知歌手"
        val album = o.str("album") ?: o.str("ALBUM")
        val rawPic = o.str("pic") ?: o.str("hts_MVPIC") ?: o.str("web_albumpic_short")
        val artwork = when {
            rawPic.isNullOrBlank() -> null
            rawPic.startsWith("http") -> cleanUrl(rawPic)
            else -> "https://img4.kuwo.cn/star/albumcover/$rawPic"
        }
        val duration = o.doubleVal("duration") ?: o.doubleVal("DURATION")
        return Track(
            id = id,
            sourceId = "official::kw",
            platformCode = "kw",
            title = title,
            artist = artist,
            album = album,
            artworkUrl = artwork,
            durationSec = duration,
            rawPayloadJson = o.toString()
        )
    }

    // =========================================================================
    // 5. Migu Music (mg)
    // =========================================================================

    private suspend fun loadMiguPortal(): PlatformPortalSnapshot? = coroutineScope {
        val topLists = listOf(
            TopListSummary("27553319", "mg", "咪咕尖叫新歌榜", "每天更新"),
            TopListSummary("27186466", "mg", "咪咕尖叫热歌榜", "每天更新")
        )
        val featured = topLists.map { summary ->
            async {
                val tracks = runCatchingNonCancel { fetchMiguChartTracks(summary.id) } ?: emptyList()
                FeaturedChartPreview(
                    summary = summary,
                    previewTracks = tracks.take(3),
                    allTracks = tracks,
                    origin = CatalogOrigin.OFFICIAL
                )
            }
        }.awaitAll().filter { it.allTracks.isNotEmpty() }

        val freshTracks = featured.firstOrNull()?.allTracks ?: emptyList()
        buildOfficialSnapshot("mg", topLists, featured, freshTracks, emptyList())
    }

    private suspend fun fetchMiguChartTracks(columnId: String): List<Track> {
        val root = getJson(
            "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/content/querycontentbyId.do?columnId=${enc(columnId)}&needAll=0",
            referer = "https://music.migu.cn/"
        )
        val columnInfo = root["columnInfo"] as? JsonObject ?: return emptyList()
        val contents = columnInfo["contents"] as? JsonArray ?: return emptyList()
        return contents.take(30).mapNotNull { el ->
            val obj = (el as? JsonObject)?.get("objectInfo") as? JsonObject ?: return@mapNotNull null
            parseMiguTrack(obj)
        }
    }

    private suspend fun searchMigu(query: String, limit: Int): List<Track> {
        val root = getJson(
            "https://pd.musicapp.migu.cn/MIGUM3.0/v1.0/content/search_all.do?text=${enc(query)}&pageNo=1&pageSize=$limit&searchSwitch=%7B%22song%22:1%7D",
            referer = "https://music.migu.cn/"
        )
        val result = (root["songResultData"] as? JsonObject)?.get("result") as? JsonArray ?: return emptyList()
        return result.mapNotNull { parseMiguTrack(it as? JsonObject ?: return@mapNotNull null) }
    }

    private suspend fun fetchMiguLyric(track: Track): LyricDocument? {
        val root = getJson(
            "https://music.migu.cn/v3/api/music/audioPlayer/getLyric?copyrightId=${enc(track.id)}",
            referer = "https://music.migu.cn/"
        )
        val lrc = root.str("lyric") ?: return null
        return LrcParser.parse(lrc).takeIf { it.lines.isNotEmpty() }
    }

    private fun parseMiguTrack(o: JsonObject): Track? {
        val copyrightId = o.str("copyrightId")
        val contentId = o.str("contentId")
        val songId = o.str("songId") ?: o.str("id")
        val id = copyrightId ?: contentId ?: songId ?: return null
        val title = o.str("songName") ?: o.str("name") ?: return null
        val singers = o.str("singer") ?: o.str("singerName") ?: (o["singers"] as? JsonArray)
            ?.mapNotNull { (it as? JsonObject)?.str("name") }
            ?.filter { it.isNotBlank() }
            ?.joinToString(" / ")
            ?.takeIf { it.isNotBlank() }
            ?: "未知歌手"
        val album = o.str("album") ?: o.str("albumName") ?: (o["albums"] as? JsonArray)
            ?.firstOrNull()?.let { (it as? JsonObject)?.str("name") }
        val img = (o["albumImgs"] as? JsonArray)?.firstOrNull()?.let { (it as? JsonObject)?.str("img") }
            ?: (o["imgItems"] as? JsonArray)?.firstOrNull()?.let { (it as? JsonObject)?.str("img") }
            ?: o.str("cover")
            ?: o.str("picM")
            ?: o.str("albumImgs")
        val payload = buildJsonObject {
            put("id", id)
            put("songmid", id)
            put("platform", "mg")
            copyrightId?.let { put("copyrightId", it) }
            contentId?.let { put("contentId", it) }
            songId?.let { put("songId", it) }
            o.str("lyricUrl")?.let { put("lyricUrl", it) }
        }.toString()
        return Track(
            id = id,
            sourceId = "official::mg",
            platformCode = "mg",
            title = title,
            artist = singers,
            album = album,
            artworkUrl = cleanUrl(img),
            durationSec = o.doubleVal("length"),
            rawPayloadJson = payload
        )
    }

    // =========================================================================
    // 6. Qishui / Douyin Music (qs)
    // =========================================================================

    private suspend fun loadQishuiPortal(): PlatformPortalSnapshot? {
        val hotTracks = runCatchingNonCancel { fetchQishuiHotTracks() } ?: emptyList()
        if (hotTracks.isEmpty()) return null
        val topList = TopListSummary(
            id = "qs-hot",
            platformCode = "qs",
            title = "汽水热歌榜",
            description = "每天更新",
            artworkUrl = hotTracks.firstOrNull()?.artworkUrl
        )
        val featured = listOf(
            FeaturedChartPreview(
                summary = topList,
                previewTracks = hotTracks.take(3),
                allTracks = hotTracks,
                origin = CatalogOrigin.OFFICIAL
            )
        )
        return buildOfficialSnapshot("qs", listOf(topList), featured, hotTracks, emptyList())
    }

    private suspend fun searchQishui(query: String, limit: Int): List<Track> {
        val hot = fetchQishuiHotTracks()
        val q = query.lowercase()
        return hot.filter {
            it.title.lowercase().contains(q) || it.artist.lowercase().contains(q)
        }.take(limit)
    }

    private suspend fun fetchQishuiHotTracks(): List<Track> {
        val root = getJson(
            "https://aweme.snssdk.com/aweme/v1/chart/music/list/?chart_id=6853972723954146568&count=30&cursor=0",
            referer = "https://music.douyin.com/"
        )
        val list = root["music_list"] as? JsonArray ?: return emptyList()
        return list.mapNotNull { el ->
            val wrapper = el as? JsonObject ?: return@mapNotNull null
            val info = (wrapper["music_info"] as? JsonObject) ?: wrapper
            val id = info.str("id_str") ?: info.str("id") ?: return@mapNotNull null
            val title = info.str("title") ?: return@mapNotNull null
            val artist = info.str("author") ?: "未知歌手"
            val coverUrl = ((info["cover_large"] as? JsonObject)?.get("url_list") as? JsonArray)
                ?.firstOrNull()?.let { (it as? JsonPrimitive)?.contentOrNull }
            Track(
                id = id,
                sourceId = "official::qs",
                platformCode = "qs",
                title = title,
                artist = artist,
                album = info.str("album"),
                artworkUrl = cleanUrl(coverUrl),
                durationSec = info.doubleVal("duration")
            )
        }
    }

    // =========================================================================
    // Shared HTTP & JSON Helpers
    // =========================================================================

    private fun buildOfficialSnapshot(
        platformCode: String,
        topLists: List<TopListSummary>,
        featured: List<FeaturedChartPreview>,
        freshTracks: List<Track>,
        playlists: List<RemotePlaylist>
    ): PlatformPortalSnapshot? {
        val pool = LinkedHashMap<String, Track>()
        featured.forEach { f -> f.allTracks.forEach { pool.putIfAbsent(it.stableKey, it) } }
        freshTracks.forEach { pool.putIfAbsent(it.stableKey, it) }
        val daily30 = CatalogService.buildDaily30(pool.values.toList(), platformCode)
        val snap = PlatformPortalSnapshot(
            platformCode = platformCode,
            daily30Tracks = daily30,
            featuredCharts = featured,
            topLists = topLists,
            freshTracks = freshTracks,
            recommendPlaylists = playlists,
            origin = CatalogOrigin.OFFICIAL
        )
        return if (daily30.isEmpty() && featured.isEmpty() && freshTracks.isEmpty() && playlists.isEmpty()) null else snap
    }

    private suspend fun getJson(url: String, referer: String): JsonObject {
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = url,
                method = "GET",
                headers = mapOf(
                    "User-Agent" to DEFAULT_UA,
                    "Referer" to referer,
                    "Accept" to "application/json, text/plain, */*"
                ),
                timeoutMs = 10_000L
            )
        )
        if (resp.statusCode !in 200..299) {
            throw IllegalStateException("HTTP ${resp.statusCode}")
        }
        return parseJsonObjectRelaxed(resp.body)
    }

    private suspend fun postJson(url: String, body: String, referer: String): JsonObject {
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = url,
                method = "POST",
                headers = mapOf(
                    "User-Agent" to DEFAULT_UA,
                    "Referer" to referer,
                    "Content-Type" to "application/json",
                    "Accept" to "application/json, text/plain, */*"
                ),
                body = body,
                timeoutMs = 10_000L
            )
        )
        if (resp.statusCode !in 200..299) {
            throw IllegalStateException("HTTP ${resp.statusCode}")
        }
        return parseJsonObjectRelaxed(resp.body)
    }

    private fun parseJsonObjectRelaxed(raw: String): JsonObject {
        val trimmed = raw.trim()
        // Strip JSONP wrapper if present (e.g. callback({...}))
        val jsonBody = if (!trimmed.startsWith("{") && trimmed.contains("{") && trimmed.endsWith(")")) {
            val start = trimmed.indexOf('{')
            val end = trimmed.lastIndexOf('}')
            if (start in 0 until end) trimmed.substring(start, end + 1) else trimmed
        } else {
            trimmed
        }
        val normalized = jsonBody.replace("'", "\"")
        val el: JsonElement = runCatching { json.parseToJsonElement(jsonBody) }
            .getOrElse { json.parseToJsonElement(normalized) }
        return el as? JsonObject ?: throw IllegalStateException("Expected JSON object")
    }

    private inline fun <T> runCatchingNonCancel(block: () -> T): T? {
        return try {
            block()
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
    }

    private fun decodeBase64Utf8(b64: String): String? {
        val cleaned = b64.trim()
        if (cleaned.isEmpty()) return null
        return runCatching {
            String(Base64.getMimeDecoder().decode(cleaned), Charsets.UTF_8)
        }.getOrNull()
    }

    private fun cleanUrl(raw: String?): String? {
        val s = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        return when {
            s.startsWith("//") -> "https:$s"
            s.startsWith("http://") -> "https://${s.removePrefix("http://")}"
            s.startsWith("https://") -> s
            else -> null
        }
    }

    private fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")

    private fun JsonObject.str(key: String): String? =
        (this[key] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() && it != "null" }

    private fun JsonObject.intVal(key: String): Int? =
        (this[key] as? JsonPrimitive)?.intOrNull

    private fun JsonObject.longVal(key: String): Long? =
        (this[key] as? JsonPrimitive)?.longOrNull

    private fun JsonObject.doubleVal(key: String): Double? =
        (this[key] as? JsonPrimitive)?.doubleOrNull
}
