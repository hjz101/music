package com.hjz101.music.account

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.net.URLEncoder

data class PlatformLoginOption(
    val title: String,
    val url: String
)

/**
 * Authenticated official platform API service aligning with iOS `OfficialAccountService.swift`:
 * - Platform login URLs across wy / tx / kg / kw / mg / qs
 * - Session profile & avatar resolution
 * - User official playlists fetching
 * - Direct authenticated audio stream URL resolution (with VIP trial clip rejection)
 */
class OfficialAccountService(
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient(),
    private val vault: PlatformCookieVault = PlatformCookieVault.shared
) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    companion object {
        private const val MOBILE_UA =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

        fun loginOptions(platformCode: String): List<PlatformLoginOption> {
            return when (PlatformCode.normalize(platformCode)) {
                "wy" -> listOf(
                    PlatformLoginOption("网易云移动登录", "https://music.163.com/m/login"),
                    PlatformLoginOption("网易云网页版", "https://music.163.com/")
                )
                "tx" -> listOf(
                    PlatformLoginOption(
                        "QQ 授权登录",
                        "https://graph.qq.com/oauth2.0/authorize?response_type=code&client_id=100497308&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D1%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F&state=state&display=mobile"
                    ),
                    PlatformLoginOption(
                        "微信扫码登录",
                        "https://open.weixin.qq.com/connect/qrconnect?appid=wx48db31d50e334801&redirect_uri=https%3A%2F%2Fy.qq.com%2Fportal%2Fwx_redirect.html%3Flogin_type%3D2%26surl%3Dhttps%253A%252F%252Fy.qq.com%252F&response_type=code&scope=snsapi_login&state=STATE"
                    ),
                    PlatformLoginOption("QQ 音乐官网", "https://y.qq.com/")
                )
                "kg" -> listOf(PlatformLoginOption("酷狗音乐官网", "https://www.kugou.com/"))
                "kw" -> listOf(PlatformLoginOption("酷我音乐官网", "https://www.kuwo.cn/"))
                "mg" -> listOf(
                    PlatformLoginOption(
                        "咪咕通行证登录",
                        "https://passport.migu.cn/login?sourceid=220001&apptype=0&forceAuthn=false&isPassive=false&authType=MiguPassport&display=web&callbackURL=https%3A%2F%2Fmusic.migu.cn%2Fv3"
                    ),
                    PlatformLoginOption("咪咕音乐网页版", "https://music.migu.cn/v5/")
                )
                "qs" -> listOf(
                    PlatformLoginOption("汽水音乐官网", "https://www.qishui.com/"),
                    PlatformLoginOption("抖音网页版登录", "https://www.douyin.com/")
                )
                else -> emptyList()
            }
        }

        fun qqFallbackAvatarUrl(uin: String?): String? {
            val digits = uin?.filter { it.isDigit() }.orEmpty()
            return if (digits.length >= 5) "https://q1.qlogo.cn/g?b=qq&nk=$digits&s=140" else null
        }

        /**
         * Standard QQ Music `g_tk` DJB hash computed from `p_skey` / `skey` / `qqmusic_key`.
         */
        fun qqGtk(cookie: String): Int {
            val key = PlatformCookieVault.extractCookieValue("p_skey", cookie)
                ?: PlatformCookieVault.extractCookieValue("skey", cookie)
                ?: PlatformCookieVault.extractCookieValue("qqmusic_key", cookie)
                ?: ""
            var hash = 5381L
            for (ch in key) {
                hash = ((hash shl 5) + hash + ch.code.toLong()) and 0x7fffffffL
            }
            return (hash and 0x7fffffffL).toInt()
        }
    }

    // ==================== 1. Verify Session & Resolve Profile ====================

    suspend fun verifySession(platformCode: String, cookieHeader: String): PlatformAccountSession {
        val code = PlatformCode.normalize(platformCode) ?: platformCode.lowercase()
        val cleaned = cookieHeader.trim()
        return when (code) {
            "wy" -> fetchNeteaseProfile(cleaned) ?: PlatformAccountSession(
                platformCode = "wy",
                userId = PlatformCookieVault.extractCookieValue("uid", cleaned),
                nickname = "网易云音乐账号",
                vipType = 0,
                isVipHint = false
            )
            "tx" -> {
                val rawUin = PlatformCookieVault.extractCookieValue("uin", cleaned)
                    ?: PlatformCookieVault.extractCookieValue("p_uin", cleaned)
                    ?: PlatformCookieVault.extractCookieValue("wxuin", cleaned)
                val numericUin = rawUin?.filter { it.isDigit() }?.takeIf { it.isNotEmpty() }
                if (numericUin != null) {
                    fetchQQProfile(numericUin, cleaned)?.let { return it }
                }
                PlatformAccountSession(
                    platformCode = "tx",
                    userId = numericUin ?: rawUin,
                    nickname = numericUin?.let { "QQ音乐 ($it)" } ?: "QQ 音乐账号",
                    avatarUrl = qqFallbackAvatarUrl(numericUin),
                    vipType = 0,
                    isVipHint = false
                )
            }
            "kg" -> {
                val uid = PlatformCookieVault.extractCookieValue("KugooID", cleaned)
                    ?: PlatformCookieVault.extractCookieValue("userid", cleaned)
                PlatformAccountSession(
                    platformCode = "kg",
                    userId = uid,
                    nickname = uid?.let { "酷狗账号 ($it)" } ?: "酷狗音乐账号"
                )
            }
            "kw" -> {
                val uid = PlatformCookieVault.extractCookieValue("userid", cleaned)
                    ?: PlatformCookieVault.extractCookieValue("uid", cleaned)
                PlatformAccountSession(
                    platformCode = "kw",
                    userId = uid,
                    nickname = uid?.let { "酷我账号 ($it)" } ?: "酷我音乐账号"
                )
            }
            "mg" -> PlatformAccountSession(
                platformCode = "mg",
                userId = PlatformCookieVault.extractCookieValue("userId", cleaned),
                nickname = "咪咕音乐账号"
            )
            "qs" -> PlatformAccountSession(
                platformCode = "qs",
                userId = PlatformCookieVault.extractCookieValue("uid_tt", cleaned),
                nickname = "汽水音乐账号"
            )
            else -> PlatformAccountSession(platformCode = code, nickname = "平台账号")
        }
    }

    // ==================== 2. Fetch User Official Playlists ====================

    suspend fun fetchUserPlaylists(platformCode: String, session: PlatformAccountSession): List<RemotePlaylist> {
        val code = PlatformCode.normalize(platformCode) ?: return emptyList()
        val cookie = vault.cookieHeader(code)
            ?: throw IllegalStateException("未登录 $code 官方账号")
        return when (code) {
            "wy" -> fetchNeteaseUserPlaylists(session.userId, cookie)
            "tx" -> fetchQQUserPlaylists(session.userId, cookie)
            else -> emptyList()
        }
    }

    // ==================== 3. Resolve Official Direct Stream URL ====================

    suspend fun resolveOfficialMediaUrl(
        platformCode: String,
        track: Track,
        quality: AudioQuality
    ): ResolvedMediaSource? {
        val code = PlatformCode.normalize(platformCode) ?: return null
        if (code == "qs") {
            val rawUrl = extractRawPayloadString(track, "playUrl")
            if (!rawUrl.isNullOrBlank() && (rawUrl.startsWith("https://") || rawUrl.startsWith("http://"))) {
                return ResolvedMediaSource(
                    url = rawUrl,
                    quality = AudioQuality.Q128K,
                    resolverId = "official_account::qs"
                )
            }
        }
        val cookie = vault.cookieHeader(code) ?: return null
        return when (code) {
            "wy" -> resolveNeteaseOfficialUrl(track, quality, cookie)
            "tx" -> resolveQQOfficialUrl(track, quality, cookie)
            else -> null
        }
    }

    // ==================== NetEase Endpoints ====================

    private suspend fun fetchNeteaseProfile(cookie: String): PlatformAccountSession? {
        val obj = sendJsonOrNull(
            url = "https://music.163.com/api/nuser/account/get",
            method = "POST",
            referer = "https://music.163.com/",
            cookie = cookie
        ) ?: return null
        val profile = obj["profile"] as? JsonObject ?: return null
        val nickname = profile.str("nickname")?.takeIf { it.isNotBlank() } ?: return null
        val uid = profile.str("userId") ?: (obj["account"] as? JsonObject)?.str("id")
        val avatar = profile.str("avatarUrl")?.replace("http://", "https://")
        val vipType = profile.int("vipType") ?: 0
        return PlatformAccountSession(
            platformCode = "wy",
            userId = uid,
            nickname = nickname,
            avatarUrl = avatar,
            vipType = vipType,
            isVipHint = vipType > 0
        )
    }

    private suspend fun fetchNeteaseUserPlaylists(userId: String?, cookie: String): List<RemotePlaylist> {
        val resolvedUid = userId?.takeIf { it.isNotBlank() } ?: fetchNeteaseProfile(cookie)?.userId
        if (resolvedUid.isNullOrBlank()) return emptyList()
        val encodedUid = URLEncoder.encode(resolvedUid, "UTF-8")
        val obj = sendJsonOrNull(
            url = "https://music.163.com/api/user/playlist?uid=$encodedUid&limit=100&offset=0",
            method = "GET",
            referer = "https://music.163.com/",
            cookie = cookie
        ) ?: return emptyList()
        val arr = obj["playlist"] as? JsonArray ?: return emptyList()
        return arr.mapNotNull { elem ->
            val item = elem as? JsonObject ?: return@mapNotNull null
            val id = item.str("id") ?: return@mapNotNull null
            val title = item.str("name")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val cover = item.str("coverImgUrl")?.replace("http://", "https://")
            val creator = (item["creator"] as? JsonObject)?.str("nickname")
            val trackCount = item.int("trackCount")
            val playCount = item.long("playCount")
            RemotePlaylist(
                id = id,
                platformCode = "wy",
                title = title,
                creator = creator,
                artworkUrl = cover,
                playCount = playCount,
                trackCount = trackCount,
                description = trackCount?.let { "共 $it 首" }
            )
        }
    }

    private suspend fun resolveNeteaseOfficialUrl(
        track: Track,
        quality: AudioQuality,
        cookie: String
    ): ResolvedMediaSource? {
        val songId = resolveNumericId(track) ?: return null
        val level = when (quality) {
            AudioQuality.Q128K -> "standard"
            AudioQuality.Q320K -> "exhigh"
            AudioQuality.FLAC -> "lossless"
            AudioQuality.FLAC24 -> "hires"
        }
        val url = "https://interface3.music.163.com/api/song/enhance/player/url/v1?ids=%5B$songId%5D&level=$level&encodeType=flac"
        val obj = sendJsonOrNull(
            url = url,
            method = "GET",
            referer = "https://music.163.com/",
            cookie = "$cookie; os=pc; appver=3.0.18"
        ) ?: return null
        val first = (obj["data"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        // Reject 30s VIP preview clips so caller falls back to plugins
        val freeTrial = first["freeTrialInfo"]
        if (freeTrial != null && freeTrial !is JsonNull) return null
        val playUrl = first.str("url")?.takeIf { it.isNotBlank() }?.replace("http://", "https://")
            ?: return null
        if (!playUrl.startsWith("https://") && !playUrl.startsWith("http://")) return null
        val actualQuality = when (first.str("level")?.lowercase()) {
            "hires", "jymaster", "sky", "jyeffect" -> AudioQuality.FLAC24
            "lossless" -> AudioQuality.FLAC
            "exhigh" -> AudioQuality.Q320K
            else -> AudioQuality.Q128K
        }
        return ResolvedMediaSource(
            url = playUrl,
            headers = mapOf("Referer" to "https://music.163.com/"),
            quality = actualQuality,
            resolverId = "official_account::wy"
        )
    }

    suspend fun syncNeteaseLike(track: Track, like: Boolean): Boolean {
        if (PlatformCode.normalize(track.platformCode) != "wy") return false
        val cookie = vault.cookieHeader("wy") ?: return false
        val songId = resolveNumericId(track) ?: return false
        val obj = sendJsonOrNull(
            url = "https://music.163.com/api/radio/like?alg=itembased&trackId=$songId&like=$like&time=25",
            method = "POST",
            referer = "https://music.163.com/",
            cookie = cookie
        ) ?: return false
        return (obj.int("code") ?: 0) == 200
    }

    // ==================== QQ Music Endpoints ====================

    private suspend fun fetchQQProfile(uin: String, cookie: String): PlatformAccountSession? {
        val obj = sendJsonOrNull(
            url = "https://c.y.qq.com/rsc/fcgi-bin/fcg_get_profile_homepage.fcg?cid=205360838&ct=20&userid=$uin&reqfrom=1&format=json",
            method = "GET",
            referer = "https://y.qq.com/",
            cookie = cookie
        ) ?: return null
        val data = obj["data"] as? JsonObject ?: return null
        val creator = data["creator"] as? JsonObject ?: return null
        val nick = creator.str("nick")?.takeIf { it.isNotBlank() } ?: "QQ音乐 ($uin)"
        val avatar = creator.str("headpic")?.takeIf { it.isNotBlank() }?.replace("http://", "https://")
            ?: qqFallbackAvatarUrl(uin)
        val vipType = creator.int("ifpic") ?: 0
        return PlatformAccountSession(
            platformCode = "tx",
            userId = uin,
            nickname = nick,
            avatarUrl = avatar,
            vipType = vipType,
            isVipHint = vipType > 0
        )
    }

    private suspend fun fetchQQUserPlaylists(userId: String?, cookie: String): List<RemotePlaylist> {
        val uin = userId?.filter { it.isDigit() }?.takeIf { it.isNotEmpty() }
            ?: PlatformCookieVault.extractCookieValue("uin", cookie)?.filter { it.isDigit() }
            ?: PlatformCookieVault.extractCookieValue("p_uin", cookie)?.filter { it.isDigit() }
            ?: return emptyList()
        if (uin.isEmpty()) return emptyList()
        val gtk = qqGtk(cookie)
        val obj = sendJsonOrNull(
            url = "https://c.y.qq.com/rsc/fcgi-bin/fcg_user_created_diss?hostuin=$uin&sin=0&size=60&g_tk=$gtk&format=json&inCharset=utf8&outCharset=utf-8",
            method = "GET",
            referer = "https://y.qq.com/",
            cookie = cookie
        ) ?: return emptyList()
        val dissList = ((obj["data"] as? JsonObject)?.get("disslist") as? JsonArray) ?: return emptyList()
        return dissList.mapNotNull { elem ->
            val item = elem as? JsonObject ?: return@mapNotNull null
            val tid = item.str("tid")?.takeIf { it.isNotBlank() && it != "0" } ?: return@mapNotNull null
            val title = item.str("diss_name")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val cover = item.str("diss_cover")?.replace("http://", "https://")
            val count = item.int("song_cnt")
            RemotePlaylist(
                id = tid,
                platformCode = "tx",
                title = title,
                artworkUrl = cover,
                trackCount = count,
                description = count?.let { "共 $it 首" }
            )
        }
    }

    private suspend fun resolveQQOfficialUrl(
        track: Track,
        quality: AudioQuality,
        cookie: String
    ): ResolvedMediaSource? {
        val songmid = extractRawPayloadString(track, "songmid")
            ?: extractRawPayloadString(track, "mid")
            ?: track.id.trim()
        if (songmid.isBlank()) return null
        val uin = PlatformCookieVault.extractCookieValue("uin", cookie)?.filter { it.isDigit() }
            ?: PlatformCookieVault.extractCookieValue("p_uin", cookie)?.filter { it.isDigit() }
            ?: "0"
        val gtk = qqGtk(cookie)
        val (prefix, ext, resolvedQ) = when (quality) {
            AudioQuality.FLAC24, AudioQuality.FLAC -> Triple("F000", ".flac", AudioQuality.FLAC)
            AudioQuality.Q320K -> Triple("M800", ".mp3", AudioQuality.Q320K)
            AudioQuality.Q128K -> Triple("M500", ".mp3", AudioQuality.Q128K)
        }
        val filename = "$prefix$songmid$songmid$ext"
        val bodyJson = buildJsonObject {
            put("comm", buildJsonObject {
                put("uin", uin)
                put("format", "json")
                put("ct", 24)
                put("cv", 0)
            })
            put("req_0", buildJsonObject {
                put("module", "vkey.GetVkeyServer")
                put("method", "CgiGetVkey")
                put("param", buildJsonObject {
                    put("guid", "1429839143")
                    put("songmid", JsonArray(listOf(JsonPrimitive(songmid))))
                    put("filename", JsonArray(listOf(JsonPrimitive(filename))))
                    put("songtype", JsonArray(listOf(JsonPrimitive(0))))
                    put("uin", uin)
                    put("loginflag", 1)
                    put("platform", "20")
                })
            })
        }.toString()

        val resp = try {
            httpClient.send(
                BridgeHttpRequest(
                    url = "https://u.y.qq.com/cgi-bin/musicu.fcg?g_tk=$gtk",
                    method = "POST",
                    headers = mapOf(
                        "Referer" to "https://y.qq.com/",
                        "Origin" to "https://y.qq.com",
                        "Cookie" to cookie,
                        "Content-Type" to "application/json",
                        "User-Agent" to MOBILE_UA
                    ),
                    body = bodyJson
                )
            )
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return null
        }
        if (resp.statusCode !in 200..299) return null
        val root = runCatching { json.parseToJsonElement(resp.body).jsonObject }.getOrNull() ?: return null
        val data = ((root["req_0"] as? JsonObject)?.get("data") as? JsonObject) ?: return null
        val sip = (data["sip"] as? JsonArray)?.firstOrNull()?.let { (it as? JsonPrimitive)?.contentOrNull }
            ?.takeIf { it.startsWith("http") } ?: "https://ws.stream.qqmusic.qq.com/"
        val midInfo = (data["midurlinfo"] as? JsonArray)?.firstOrNull() as? JsonObject ?: return null
        val purl = midInfo.str("purl")?.takeIf { it.isNotBlank() } ?: return null
        val playUrl = (sip.trimEnd('/') + "/" + purl.trimStart('/')).replace("http://", "https://")
        return ResolvedMediaSource(
            url = playUrl,
            headers = mapOf("Referer" to "https://y.qq.com/"),
            quality = resolvedQ,
            resolverId = "official_account::tx"
        )
    }

    // ==================== JSON / HTTP Helpers ====================

    private suspend fun sendJsonOrNull(
        url: String,
        method: String,
        referer: String,
        cookie: String
    ): JsonObject? {
        return try {
            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = url,
                    method = method,
                    headers = mapOf(
                        "Referer" to referer,
                        "Cookie" to cookie,
                        "User-Agent" to MOBILE_UA
                    )
                )
            )
            if (resp.statusCode !in 200..299) return null
            json.parseToJsonElement(resp.body) as? JsonObject
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
    }

    private fun resolveNumericId(track: Track): String? {
        val fromPayload = extractRawPayloadString(track, "songId")
            ?: extractRawPayloadString(track, "id")
        val candidate = (fromPayload ?: track.id).trim()
        return candidate.takeIf { it.isNotEmpty() && it.all { ch -> ch.isDigit() } }
    }

    private fun extractRawPayloadString(track: Track, key: String): String? {
        val raw = track.rawPayloadJson ?: return null
        val obj = runCatching { json.parseToJsonElement(raw) as? JsonObject }.getOrNull() ?: return null
        return obj.str(key)
    }

    private fun JsonObject.str(key: String): String? =
        (this[key] as? JsonPrimitive)?.contentOrNull?.trim()

    private fun JsonObject.int(key: String): Int? =
        (this[key] as? JsonPrimitive)?.intOrNull

    private fun JsonObject.long(key: String): Long? =
        (this[key] as? JsonPrimitive)?.longOrNull
}
