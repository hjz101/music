package com.hjz101.music.account

import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.InetAddress
import java.net.URLEncoder
import java.net.UnknownHostException
import java.util.UUID
import java.util.concurrent.TimeUnit

data class ParsedPlaylistLink(
    val platformCode: String,
    val playlistId: String,
    val resolvedUrl: String? = null
)

data class ImportedPlaylistResult(
    val title: String,
    val platformCode: String,
    val playlistId: String,
    val tracks: List<Track>,
    val creator: String? = null,
    val artworkUrl: String? = null
)

/**
 * Multi-platform playlist share-link parser and importer covering all 6 platforms
 * (`wy`, `tx`, `kg`, `kw`, `mg`, `qs`), generic `Artist - Title` text lists,
 * safe short-link redirect resolution, and direct import from logged-in platform accounts.
 */
class PlatformPlaylistImporter(
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient(),
    private val catalogService: CatalogService? = null,
    private val accountService: OfficialAccountService = OfficialAccountService(httpClient),
    private val vault: PlatformCookieVault = PlatformCookieVault.shared,
    private val redirectResolver: (suspend (String) -> String?)? = null
) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    companion object {
        private val builtInPlatforms = setOf("wy", "tx", "kg", "kw", "mg", "qs")
        private val urlExtractRegex = Regex("""https?://[^\s\u4e00-\u9fff"'<>《》【】（）()]+""", RegexOption.IGNORE_CASE)
        private val genericIdRegex = Regex("""(?:id|disstid|specialid|pid|playlist_id)\s*[:=]\s*(\d{4,})""", RegexOption.IGNORE_CASE)
        private val validPlaylistIdRegex = Regex("""^[0-9_]{1,64}$""")
        private val trailingPunctuation = setOf('.', ',', ';', '!', '?', '。', '，', '；')

        private const val MOBILE_UA =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

        fun isValidPlaylistId(id: String): Boolean = validPlaylistIdRegex.matches(id.trim())

        fun matchesDomainSuffix(host: String, domain: String): Boolean {
            val cleanHost = host.trim().lowercase().trimEnd('.')
            val cleanDomain = domain.trim().lowercase().trimEnd('.')
            return cleanHost == cleanDomain || cleanHost.endsWith(".$cleanDomain")
        }

        private fun matchesAnyDomain(host: String, domains: List<String>): Boolean =
            domains.any { matchesDomainSuffix(host, it) }

        fun extractFirstUrl(text: String): String? {
            val match = urlExtractRegex.find(text) ?: return null
            var raw = match.value
            while (raw.isNotEmpty() && raw.last() in trailingPunctuation) {
                raw = raw.dropLast(1)
            }
            return raw.takeIf { it.toHttpUrlOrNull() != null }
        }

        fun parseDirectLink(input: String, hintPlatform: String? = null): ParsedPlaylistLink? {
            val trimmed = input.trim()
            if (trimmed.isEmpty()) return null
            val normalizedHint = PlatformCode.normalize(hintPlatform)?.takeIf { it in builtInPlatforms }

            // Raw numeric playlist ID with platform hint
            if (trimmed.length >= 4 && trimmed.all { it.isDigit() } && normalizedHint != null) {
                return ParsedPlaylistLink(platformCode = normalizedHint, playlistId = trimmed, resolvedUrl = null)
            }

            val urlStr = extractFirstUrl(trimmed) ?: trimmed.takeIf { it.toHttpUrlOrNull() != null }
            if (urlStr != null) {
                parseUrl(urlStr, normalizedHint)?.let { return it }
            }

            // Fallback: Kugou / QQ share text carrying `id=123456`
            if (normalizedHint != null) {
                val id = genericIdRegex.find(trimmed)?.groupValues?.getOrNull(1)
                if (!id.isNullOrBlank()) {
                    return ParsedPlaylistLink(platformCode = normalizedHint, playlistId = id, resolvedUrl = null)
                }
            }
            return null
        }

        fun parseUrl(urlStr: String, hintPlatform: String? = null): ParsedPlaylistLink? {
            val httpUrl = urlStr.toHttpUrlOrNull() ?: return null
            val scheme = httpUrl.scheme.lowercase()
            if (scheme != "http" && scheme != "https") return null
            val host = httpUrl.host.lowercase()
            val abs = httpUrl.toString()

            fun queryParam(names: List<String>): String? {
                for (name in names) {
                    val found = httpUrl.queryParameterNames
                        .firstOrNull { it.equals(name, ignoreCase = true) }
                        ?.let { httpUrl.queryParameter(it)?.trim() }
                    if (!found.isNullOrEmpty()) return found
                }
                return null
            }

            fun validatedId(candidate: String?): String? =
                candidate?.trim()?.takeIf { isValidPlaylistId(it) }

            // 1. NetEase Cloud Music
            if (matchesAnyDomain(host, listOf("163.com", "163cn.tv"))) {
                val id = validatedId(
                    queryParam(listOf("id"))
                        ?: firstGroup(abs, """/playlist/(?:detail/)?(\d+)""")
                        ?: firstGroup(abs, """playlist\?[^#]*id=(\d+)""")
                )
                if (id != null) return ParsedPlaylistLink("wy", id, abs)
            }

            // 2. QQ Music
            if (matchesAnyDomain(host, listOf("qq.com"))) {
                val id = validatedId(
                    queryParam(listOf("id", "disstid", "tid"))
                        ?: firstGroup(abs, """/playlist/(\d+)""")
                        ?: firstGroup(abs, """/details/(\d+)""")
                )
                if (id != null) return ParsedPlaylistLink("tx", id, abs)
            }

            // 3. Kugou Music
            if (matchesAnyDomain(host, listOf("kugou.com"))) {
                val id = validatedId(
                    queryParam(listOf("specialid", "global_collection_id", "gcid", "id"))
                        ?: firstGroup(abs, """/special/single/(\d+)""")
                        ?: firstGroup(abs, """collection_([0-9_]+)""")
                )
                if (id != null) return ParsedPlaylistLink("kg", id, abs)
            }

            // 4. Kuwo Music
            if (matchesAnyDomain(host, listOf("kuwo.cn"))) {
                val id = validatedId(
                    queryParam(listOf("pid", "id"))
                        ?: firstGroup(abs, """/playlist_detail/(\d+)""")
                        ?: firstGroup(abs, """/playlist/(\d+)""")
                )
                if (id != null) return ParsedPlaylistLink("kw", id, abs)
            }

            // 5. Migu Music
            if (matchesAnyDomain(host, listOf("migu.cn"))) {
                val id = validatedId(
                    queryParam(listOf("id", "playlistId"))
                        ?: firstGroup(abs, """/playlist/(\d+)""")
                )
                if (id != null) return ParsedPlaylistLink("mg", id, abs)
            }

            // 6. Qishui / Douyin Music
            if (matchesAnyDomain(host, listOf("douyin.com", "qishui.com"))) {
                val id = validatedId(
                    queryParam(listOf("playlist_id", "id"))
                        ?: firstGroup(abs, """/playlist/(\d+)""")
                )
                if (id != null) return ParsedPlaylistLink("qs", id, abs)
            }

            val normalizedHint = PlatformCode.normalize(hintPlatform)?.takeIf { it in builtInPlatforms }
            if (normalizedHint != null) {
                val id = validatedId(
                    queryParam(listOf("id", "disstid", "pid", "specialid", "playlist_id"))
                        ?: firstGroup(abs, """/(\d{5,})(?:[/?#.]|$)""")
                )
                if (id != null) return ParsedPlaylistLink(normalizedHint, id, abs)
            }
            return null
        }

        /**
         * Parses plain text track lists (`Artist - Title` or `1. Title - Artist` per line)
         * when the input is not a recognized platform URL.
         */
        fun parseGenericTextTrackList(text: String, playlistName: String = "文本导入歌单"): ImportedPlaylistResult? {
            val lines = text.replace("\r\n", "\n").split('\n')
                .map { it.trim() }
                .filter { it.isNotEmpty() && !it.startsWith("#") && !it.startsWith("http://") && !it.startsWith("https://") }
            if (lines.isEmpty()) return null

            val numberingRegex = Regex("""^\d+\s*[.、)\-]\s*""")
            val tracks = lines.mapNotNull { raw ->
                val cleaned = numberingRegex.replaceFirst(raw, "").trim()
                if (cleaned.isEmpty()) return@mapNotNull null
                val sepIdx = cleaned.indexOf(" - ").takeIf { it > 0 }
                    ?: cleaned.indexOf("—").takeIf { it > 0 }
                val (artist, title) = if (sepIdx != null) {
                    val left = cleaned.substring(0, sepIdx).trim()
                    val right = cleaned.substring(sepIdx + if (cleaned[sepIdx] == '—') 1 else 3).trim()
                    if (left.isNotEmpty() && right.isNotEmpty()) left to right else "未知歌手" to cleaned
                } else {
                    "未知歌手" to cleaned
                }
                Track(
                    id = "text_${UUID.randomUUID().toString().take(8)}",
                    sourceId = "text_import",
                    platformCode = "local",
                    title = title,
                    artist = artist
                )
            }
            if (tracks.isEmpty()) return null
            return ImportedPlaylistResult(
                title = playlistName,
                platformCode = "local",
                playlistId = "text_${System.currentTimeMillis()}",
                tracks = tracks
            )
        }

        /**
         * Validates that a redirect/target host resolves strictly to public internet addresses
         * (blocking loopback, private RFC1918, link-local, 0.0.0.0/8, CGNAT 100.64.0.0/10,
         * IPv6 ULA fc00::/7, IPv4-mapped IPv6 ::ffff:0:0/96, and multicast).
         */
        fun isSafePublicUrl(url: HttpUrl): Boolean = resolveValidatedPublicAddresses(url) != null

        fun isSafePublicAddress(addr: InetAddress): Boolean = !OkHttpBridgeClient.isBlockedPrivateAddress(addr)

        fun resolveValidatedPublicAddresses(url: HttpUrl): List<InetAddress>? {
            if (url.scheme != "http" && url.scheme != "https") return null
            val host = url.host.lowercase().removePrefix("[").removeSuffix("]").trimEnd('.')
            if (host.isEmpty() ||
                host == "localhost" ||
                host.endsWith(".localhost") ||
                host.endsWith(".local") ||
                host.endsWith(".internal")
            ) {
                return null
            }
            return runCatching {
                val addrs = InetAddress.getAllByName(host).toList()
                if (addrs.isNotEmpty() && addrs.all { isSafePublicAddress(it) }) addrs else null
            }.getOrNull()
        }

        private fun firstGroup(text: String, pattern: String): String? =
            Regex(pattern, RegexOption.IGNORE_CASE).find(text)?.groupValues?.getOrNull(1)
    }

    suspend fun resolveAndParse(input: String, hintPlatform: String? = null): ParsedPlaylistLink? {
        parseDirectLink(input, hintPlatform)?.let { return it }
        val extracted = extractFirstUrl(input) ?: return null
        val redirected = if (redirectResolver != null) {
            redirectResolver.invoke(extracted)
        } else {
            defaultResolveRedirect(extracted)
        }
        return redirected?.let { parseUrl(it, hintPlatform) }
    }

    suspend fun importPlaylist(
        urlOrText: String,
        hintPlatform: String? = null
    ): ImportedPlaylistResult {
        val trimmed = urlOrText.trim()
        require(trimmed.isNotEmpty()) { "请输入歌单分享链接或曲目文本" }

        val parsed = resolveAndParse(trimmed, hintPlatform)
        if (parsed != null) {
            return importParsedPlaylist(parsed)
        }

        parseGenericTextTrackList(trimmed)?.let { return it }
        throw IllegalArgumentException("无法识别该歌单链接，支持网易云/QQ/酷狗/酷我/咪咕/汽水分享链接或“歌手 - 歌名”文本")
    }

    suspend fun importFromAccountPlaylist(
        platformCode: String,
        playlist: RemotePlaylist
    ): ImportedPlaylistResult {
        val code = PlatformCode.normalize(platformCode) ?: playlist.platformCode
        val parsed = ParsedPlaylistLink(platformCode = code, playlistId = playlist.id)
        val result = importParsedPlaylist(parsed)
        return result.copy(
            title = playlist.title.ifBlank { result.title },
            creator = playlist.creator ?: result.creator,
            artworkUrl = playlist.artworkUrl ?: result.artworkUrl
        )
    }

    suspend fun fetchAccountPlaylists(
        platformCode: String,
        session: PlatformAccountSession
    ): List<RemotePlaylist> = accountService.fetchUserPlaylists(platformCode, session)

    private suspend fun importParsedPlaylist(parsed: ParsedPlaylistLink): ImportedPlaylistResult {
        // 1. Try direct official playlist API for wy / tx
        val officialResult = when (parsed.platformCode) {
            "wy" -> fetchNeteasePlaylistDetail(parsed.playlistId)
            "tx" -> fetchQQPlaylistDetail(parsed.playlistId)
            else -> null
        }
        if (officialResult != null && officialResult.tracks.isNotEmpty()) {
            return officialResult
        }

        // 2. Fall back to CatalogService / installed plugins
        val catalog = catalogService
        if (catalog != null) {
            val placeholder = RemotePlaylist(
                id = parsed.playlistId,
                platformCode = parsed.platformCode,
                title = "${OfficialPlatform.fromCode(parsed.platformCode)?.displayName ?: parsed.platformCode}导入歌单"
            )
            val pluginTracks = runCatching { catalog.loadPlaylistTracks(placeholder) }.getOrDefault(emptyList())
            if (pluginTracks.isNotEmpty()) {
                return ImportedPlaylistResult(
                    title = placeholder.title,
                    platformCode = parsed.platformCode,
                    playlistId = parsed.playlistId,
                    tracks = pluginTracks
                )
            }
        }

        throw IllegalStateException("未能拉取歌单曲目，请检查歌单是否公开或先登录对应平台账号")
    }

    private suspend fun fetchNeteasePlaylistDetail(playlistId: String): ImportedPlaylistResult? {
        if (!isValidPlaylistId(playlistId)) return null
        val encodedId = URLEncoder.encode(playlistId.trim(), "UTF-8")
        val cookie = vault.cookieHeader("wy").orEmpty()
        val headers = buildMap {
            put("Referer", "https://music.163.com/")
            put("User-Agent", MOBILE_UA)
            if (cookie.isNotEmpty()) put("Cookie", cookie)
        }
        val resp = try {
            httpClient.send(
                BridgeHttpRequest(
                    url = "https://music.163.com/api/v6/playlist/detail?id=$encodedId&n=200",
                    method = "GET",
                    headers = headers
                )
            )
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return null
        }
        if (resp.statusCode !in 200..299) return null
        val root = runCatching { json.parseToJsonElement(resp.body) as? JsonObject }.getOrNull() ?: return null
        val pl = root["playlist"] as? JsonObject ?: return null
        val title = (pl["name"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: "网易云歌单 $playlistId"
        val cover = (pl["coverImgUrl"] as? JsonPrimitive)?.contentOrNull?.replace("http://", "https://")
        val creator = ((pl["creator"] as? JsonObject)?.get("nickname") as? JsonPrimitive)?.contentOrNull
        val tracksArr = pl["tracks"] as? JsonArray ?: return null
        val tracks = tracksArr.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val id = (obj["id"] as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
            val name = (obj["name"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val artists = ((obj["ar"] as? JsonArray) ?: (obj["artists"] as? JsonArray))
                ?.mapNotNull { ((it as? JsonObject)?.get("name") as? JsonPrimitive)?.contentOrNull }
                ?.joinToString(" / ")
                ?.ifBlank { "未知歌手" } ?: "未知歌手"
            val al = (obj["al"] as? JsonObject) ?: (obj["album"] as? JsonObject)
            val albumName = (al?.get("name") as? JsonPrimitive)?.contentOrNull
            val artwork = (al?.get("picUrl") as? JsonPrimitive)?.contentOrNull?.replace("http://", "https://")
            val dtMs = (obj["dt"] as? JsonPrimitive)?.intOrNull ?: (obj["duration"] as? JsonPrimitive)?.intOrNull
            Track(
                id = id,
                sourceId = "official::wy",
                platformCode = "wy",
                title = name,
                artist = artists,
                album = albumName,
                artworkUrl = artwork,
                durationSec = dtMs?.let { it / 1000.0 }
            )
        }
        return ImportedPlaylistResult(
            title = title,
            platformCode = "wy",
            playlistId = playlistId,
            tracks = tracks,
            creator = creator,
            artworkUrl = cover
        )
    }

    private suspend fun fetchQQPlaylistDetail(disstid: String): ImportedPlaylistResult? {
        if (!isValidPlaylistId(disstid)) return null
        val encodedId = URLEncoder.encode(disstid.trim(), "UTF-8")
        val cookie = vault.cookieHeader("tx").orEmpty()
        val headers = buildMap {
            put("Referer", "https://y.qq.com/")
            put("User-Agent", MOBILE_UA)
            if (cookie.isNotEmpty()) put("Cookie", cookie)
        }
        val resp = try {
            httpClient.send(
                BridgeHttpRequest(
                    url = "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=$encodedId&format=json&inCharset=utf8&outCharset=utf-8",
                    method = "GET",
                    headers = headers
                )
            )
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return null
        }
        if (resp.statusCode !in 200..299) return null
        val root = runCatching { json.parseToJsonElement(resp.body) as? JsonObject }.getOrNull() ?: return null
        val cd = (root["cdlist"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        val title = (cd["dissname"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: "QQ音乐歌单 $disstid"
        val cover = (cd["logo"] as? JsonPrimitive)?.contentOrNull?.replace("http://", "https://")
        val creator = (cd["nickname"] as? JsonPrimitive)?.contentOrNull
        val songs = cd["songlist"] as? JsonArray ?: return null
        val tracks = songs.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val mid = (obj["songmid"] as? JsonPrimitive)?.contentOrNull
                ?: (obj["songid"] as? JsonPrimitive)?.contentOrNull
                ?: return@mapNotNull null
            val name = (obj["songname"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val singers = (obj["singer"] as? JsonArray)
                ?.mapNotNull { ((it as? JsonObject)?.get("name") as? JsonPrimitive)?.contentOrNull }
                ?.joinToString(" / ")
                ?.ifBlank { "未知歌手" } ?: "未知歌手"
            val albumName = (obj["albumname"] as? JsonPrimitive)?.contentOrNull
            val albumMid = (obj["albummid"] as? JsonPrimitive)?.contentOrNull
            val artwork = albumMid?.takeIf { it.isNotBlank() }
                ?.let { "https://y.gtimg.cn/music/photo_new/T002R300x300M000$it.jpg" }
            val interval = (obj["interval"] as? JsonPrimitive)?.intOrNull
            Track(
                id = mid,
                sourceId = "official::tx",
                platformCode = "tx",
                title = name,
                artist = singers,
                album = albumName,
                artworkUrl = artwork,
                durationSec = interval?.toDouble()
            )
        }
        return ImportedPlaylistResult(
            title = title,
            platformCode = "tx",
            playlistId = disstid,
            tracks = tracks,
            creator = creator,
            artworkUrl = cover
        )
    }

    private suspend fun defaultResolveRedirect(rawUrl: String): String? = withContext(Dispatchers.IO) {
        var current = rawUrl.toHttpUrlOrNull() ?: return@withContext null
        var pinnedAddrs = resolveValidatedPublicAddresses(current) ?: return@withContext null

        val baseClient = OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(8, TimeUnit.SECONDS)
            .readTimeout(8, TimeUnit.SECONDS)
            .build()

        repeat(5) {
            val expectedHost = current.host
            val expectedAddrs = pinnedAddrs
            val hopClient = baseClient.newBuilder()
                .dns(object : Dns {
                    override fun lookup(hostname: String): List<InetAddress> {
                        if (hostname.equals(expectedHost, ignoreCase = true)) {
                            return expectedAddrs
                        }
                        throw UnknownHostException("Unexpected DNS lookup during pinned redirect: $hostname")
                    }
                })
                .build()

            val req = Request.Builder()
                .url(current)
                .header("User-Agent", MOBILE_UA)
                .get()
                .build()
            val nextUrl = try {
                hopClient.newCall(req).execute().use { resp ->
                    if (resp.code in setOf(301, 302, 303, 307, 308)) {
                        val loc = resp.header("Location") ?: return@use null
                        current.resolve(loc)
                    } else {
                        null
                    }
                }
            } catch (_: Throwable) {
                return@withContext current.toString()
            } ?: return@withContext current.toString()

            // Block HTTPS -> HTTP downgrade and private/loopback SSRF redirects
            if (current.scheme == "https" && nextUrl.scheme == "http") return@withContext null
            val nextAddrs = resolveValidatedPublicAddresses(nextUrl) ?: return@withContext null
            current = nextUrl
            pinnedAddrs = nextAddrs
        }
        current.toString()
    }
}
