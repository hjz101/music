package com.hjz101.music.remote

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.security.CredentialVault
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.util.UUID

@Serializable
data class OpenListConfig(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val baseUrl: String,
    val username: String = "",
    val password: String = "",
    val basePath: String = "/"
)

sealed class OpenListException(message: String) : Exception(message) {
    class InvalidUrl : OpenListException("OpenList / AList 服务器地址无效")
    class InvalidPath : OpenListException("OpenList / AList 目录路径无效或越界")
    class AuthFailed(detail: String) : OpenListException("OpenList / AList 登录认证失败：${LogRedactor.redact(detail)}")
    class HttpError(val statusCode: Int, detail: String) :
        OpenListException("OpenList / AList 请求失败（HTTP $statusCode）${if (detail.isBlank()) "" else "：${LogRedactor.redact(detail)}"}")
    class ApiError(val code: Int, detail: String) :
        OpenListException("OpenList / AList 接口错误（code $code）：${LogRedactor.redact(detail)}")
    class InvalidResponse : OpenListException("OpenList / AList 返回的数据格式无法解析")
    class MissingStreamUrl : OpenListException("未能获取该文件的直链播放地址")
}

data class OpenListEntry(
    val id: String,
    val name: String,
    val path: String,
    val isDirectory: Boolean,
    val sizeBytes: Long? = null,
    val thumbUrl: String? = null,
    val sign: String? = null,
    val track: Track? = null
)

data class OpenListSearchPage(
    val tracks: List<Track>,
    val isEnd: Boolean
)

/**
 * Native OpenList / AList v3 REST API cloud-drive provider
 * (wire-compatible with iOS `OpenListProvider.swift`:
 *  `/api/public/settings`, `/api/auth/login`, `/api/fs/list`, `/api/fs/get`, `/api/fs/search`).
 */
class OpenListProvider(
    val config: OpenListConfig,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient(allowPrivateHosts = true)
) {
    private val json = Json { ignoreUnknownKeys = true }
    private val tokenMutex = Mutex()
    private var cachedToken: String? = null

    val sourceId: String get() = config.id
    val displayName: String get() = config.name

    suspend fun testConnection() {
        val settingsUrl = buildApiUrl(config.baseUrl, "/api/public/settings")
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = settingsUrl,
                method = "GET",
                headers = mapOf("Accept" to "application/json"),
                timeoutMs = 15_000
            )
        )
        if (resp.statusCode !in 200..299) {
            throw OpenListException.HttpError(resp.statusCode, resp.body.take(160))
        }
        val obj = parseJsonObject(resp.body) ?: throw OpenListException.InvalidResponse()
        if ((obj["code"] as? JsonPrimitive)?.intOrNull != 200) {
            throw OpenListException.InvalidResponse()
        }

        val rootPath = effectiveBasePath()
        postAuthedJson(
            apiPath = "/api/fs/list",
            body = buildJsonObject {
                put("path", rootPath)
                put("password", "")
                put("page", 1)
                put("per_page", 1)
                put("refresh", false)
            }
        )
    }

    suspend fun browse(path: String? = null): List<OpenListEntry> {
        val targetPath = validatedTargetPath(path)
        val perPage = 100
        val maxPages = 10
        val directories = mutableListOf<OpenListEntry>()
        val tracks = mutableListOf<OpenListEntry>()

        var page = 1
        while (page <= maxPages) {
            val dataObj = postAuthedJson(
                apiPath = "/api/fs/list",
                body = buildJsonObject {
                    put("path", targetPath)
                    put("password", "")
                    put("page", page)
                    put("per_page", perPage)
                    put("refresh", false)
                }
            )
            val content = dataObj["content"] as? JsonArray ?: JsonArray(emptyList())
            val total = (dataObj["total"] as? JsonPrimitive)?.intOrNull ?: content.size

            for (element in content) {
                val entry = element as? JsonObject ?: continue
                val name = entry.str("name") ?: continue
                if (name.isEmpty()) continue
                val isDir = entry.bool("is_dir") ?: false
                val fullPath = joinPath(targetPath, name)
                val size = entry.long("size")
                val thumb = entry.str("thumb")?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
                val sign = entry.str("sign")

                if (isDir) {
                    directories.add(
                        OpenListEntry(
                            id = "${config.id}::$fullPath",
                            name = name,
                            path = fullPath,
                            isDirectory = true,
                            sizeBytes = size,
                            thumbUrl = thumb
                        )
                    )
                } else {
                    val track = makeTrack(entry, fullPath) ?: continue
                    tracks.add(
                        OpenListEntry(
                            id = "${config.id}::$fullPath",
                            name = name,
                            path = fullPath,
                            isDirectory = false,
                            sizeBytes = size,
                            thumbUrl = thumb,
                            sign = sign,
                            track = track
                        )
                    )
                }
            }

            if (content.isEmpty() || (page * perPage) >= total || content.size < perPage) {
                break
            }
            page += 1
        }

        directories.sortBy { it.name.lowercase() }
        tracks.sortBy { it.track?.title?.lowercase() ?: it.name.lowercase() }
        return directories + tracks
    }

    suspend fun search(query: String, page: Int = 1): OpenListSearchPage {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return OpenListSearchPage(emptyList(), isEnd = true)

        val basePath = effectiveBasePath()
        val effectivePage = page.coerceAtLeast(1)
        val perPage = 30

        return try {
            val dataObj = postAuthedJson(
                apiPath = "/api/fs/search",
                body = buildJsonObject {
                    put("parent", basePath)
                    put("keywords", trimmed)
                    put("scope", 4) // Audio files in OpenList / AList v3
                    put("page", effectivePage)
                    put("per_page", perPage)
                    put("password", "")
                }
            )
            val items = dataObj["content"] as? JsonArray ?: JsonArray(emptyList())
            val total = (dataObj["total"] as? JsonPrimitive)?.intOrNull ?: items.size
            val results = mutableListOf<Track>()
            for (el in items) {
                val obj = el as? JsonObject ?: continue
                if (obj.bool("is_dir") == true) continue
                val name = obj.str("name") ?: continue
                val parent = obj.str("parent") ?: basePath
                val fullPath = joinPath(parent, name)
                makeTrack(obj, fullPath)?.let { results.add(it) }
            }
            OpenListSearchPage(
                tracks = results,
                isEnd = (effectivePage * perPage) >= total || items.size < perPage
            )
        } catch (err: OpenListException) {
            val shouldFallback = err is OpenListException.ApiError ||
                (err is OpenListException.HttpError && (err.statusCode == 404 || err.statusCode == 500))
            if (!shouldFallback) throw err
            if (effectivePage != 1) return OpenListSearchPage(emptyList(), isEnd = true)
            val needle = trimmed.lowercase()
            val matched = browse(basePath).mapNotNull { it.track }.filter { track ->
                track.title.lowercase().contains(needle) ||
                    track.artist.lowercase().contains(needle) ||
                    track.id.lowercase().contains(needle)
            }
            OpenListSearchPage(tracks = matched, isEnd = true)
        }
    }

    suspend fun resolveMedia(track: Track, quality: AudioQuality = AudioQuality.FLAC): ResolvedMediaSource {
        val rawPayload = track.rawPayloadJson?.let { runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull() }
        val itemPath = rawPayload?.str("openlistPath") ?: track.id
        val validatedPath = validatedTargetPath(itemPath)

        val dataObj = postAuthedJson(
            apiPath = "/api/fs/get",
            body = buildJsonObject {
                put("path", validatedPath)
                put("password", "")
            }
        )

        val rawUrl = dataObj.str("raw_url")
        val sign = dataObj.str("sign") ?: rawPayload?.str("sign")
        val streamUrl = if (!rawUrl.isNullOrBlank() && isValidHttpUrl(rawUrl)) {
            rawUrl
        } else {
            buildDirectDownloadUrl(config.baseUrl, validatedPath, sign)
        }

        val headers = linkedMapOf<String, String>()
        val rawHeaders = (dataObj["header"] as? JsonObject) ?: (dataObj["headers"] as? JsonObject)
        if (rawHeaders != null) {
            for ((k, v) in rawHeaders) {
                when (v) {
                    is JsonPrimitive -> v.contentOrNull?.takeIf { it.isNotEmpty() }?.let { headers[k] = it }
                    is JsonArray -> (v.firstOrNull() as? JsonPrimitive)?.contentOrNull
                        ?.takeIf { it.isNotEmpty() }?.let { headers[k] = it }
                    else -> Unit
                }
            }
        }

        val ext = validatedPath.substringAfterLast('.', "").lowercase()
        val inferredQuality = if (ext in LOSSLESS_EXTENSIONS) AudioQuality.FLAC else AudioQuality.Q320K

        return ResolvedMediaSource(
            url = streamUrl,
            headers = headers,
            quality = if (quality == AudioQuality.Q128K) AudioQuality.Q128K else inferredQuality,
            resolverId = "openlist.${config.id}"
        )
    }

    // MARK: - Auth & HTTP

    private val hasCredentials: Boolean
        get() = config.username.trim().isNotEmpty() || config.password.isNotEmpty()

    private suspend fun ensureToken(forceRefresh: Boolean): String? {
        if (!hasCredentials) return null
        return tokenMutex.withLock {
            if (!forceRefresh && !cachedToken.isNullOrBlank()) {
                return@withLock cachedToken
            }
            val loginUrl = buildApiUrl(config.baseUrl, "/api/auth/login")
            val bodyJson = buildJsonObject {
                put("username", config.username.trim())
                put("password", config.password)
            }.toString()
            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = loginUrl,
                    method = "POST",
                    headers = mapOf(
                        "Content-Type" to "application/json",
                        "Accept" to "application/json"
                    ),
                    body = bodyJson,
                    timeoutMs = 15_000
                )
            )
            if (resp.statusCode !in 200..299) {
                throw OpenListException.AuthFailed("HTTP ${resp.statusCode}")
            }
            val root = parseJsonObject(resp.body) ?: throw OpenListException.InvalidResponse()
            val code = (root["code"] as? JsonPrimitive)?.intOrNull ?: 0
            val dataObj = root["data"] as? JsonObject
            val token = dataObj?.str("token")
            if (code != 200 || token.isNullOrBlank()) {
                val msg = root.str("message") ?: "未返回 JWT Token"
                throw OpenListException.AuthFailed(msg)
            }
            cachedToken = token
            token
        }
    }

    private suspend fun postAuthedJson(apiPath: String, body: JsonObject): JsonObject {
        val token = ensureToken(forceRefresh = false)
        return try {
            sendPostJson(apiPath, body, token)
        } catch (err: OpenListException) {
            val isUnauth = (err is OpenListException.HttpError && err.statusCode == 401) ||
                (err is OpenListException.ApiError && err.code == 401)
            if (!isUnauth) throw err
            if (!hasCredentials) throw OpenListException.AuthFailed("访问受限，请配置用户名与密码")
            tokenMutex.withLock { cachedToken = null }
            val refreshed = ensureToken(forceRefresh = true)
            sendPostJson(apiPath, body, refreshed)
        }
    }

    private suspend fun sendPostJson(apiPath: String, body: JsonObject, token: String?): JsonObject {
        val url = buildApiUrl(config.baseUrl, apiPath)
        val headers = linkedMapOf(
            "Content-Type" to "application/json",
            "Accept" to "application/json"
        )
        if (!token.isNullOrBlank()) {
            headers["Authorization"] = token
        }
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = url,
                method = "POST",
                headers = headers,
                body = body.toString(),
                timeoutMs = 20_000
            )
        )
        if (resp.statusCode == 401) {
            throw OpenListException.HttpError(401, "Unauthorized")
        }
        if (resp.statusCode !in 200..299) {
            throw OpenListException.HttpError(resp.statusCode, resp.body.take(160))
        }
        val root = parseJsonObject(resp.body) ?: throw OpenListException.InvalidResponse()
        val code = (root["code"] as? JsonPrimitive)?.intOrNull ?: 0
        if (code != 200) {
            throw OpenListException.ApiError(code, root.str("message") ?: "未知错误")
        }
        return root["data"] as? JsonObject ?: throw OpenListException.InvalidResponse()
    }

    private fun makeTrack(entry: JsonObject, fullPath: String): Track? {
        val name = entry.str("name")?.takeIf { it.isNotEmpty() } ?: return null
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext !in SUPPORTED_AUDIO_EXTENSIONS) return null

        val title = name.substringBeforeLast('.', name).ifBlank { name }
        val parentDir = fullPath.substringBeforeLast('/', "").substringAfterLast('/').ifBlank { config.name }
        val thumb = entry.str("thumb")?.takeIf { isValidHttpUrl(it) }
        val payload = buildJsonObject {
            put("openlistPath", fullPath)
            put("serverKind", "openlist")
            entry.long("size")?.let { put("contentLength", it) }
            entry.str("sign")?.takeIf { it.isNotEmpty() }?.let { put("sign", it) }
        }.toString()

        return Track(
            id = fullPath,
            sourceId = config.id,
            platformCode = "openlist",
            title = title,
            artist = parentDir,
            album = parentDir.takeUnless { it == config.name },
            artworkUrl = thumb,
            durationSec = null,
            rawPayloadJson = payload
        )
    }

    private fun effectiveBasePath(): String {
        val bp = config.basePath.trim().ifEmpty { "/" }
        if (!isSafePath(bp)) throw OpenListException.InvalidPath()
        return normalizePath(bp)
    }

    private fun validatedTargetPath(raw: String?): String {
        val base = effectiveBasePath()
        if (raw.isNullOrBlank()) return base
        if (!isSafePath(raw)) throw OpenListException.InvalidPath()
        val normalized = normalizePath(raw)
        if (base != "/" && normalized != base && !normalized.startsWith("$base/")) {
            throw OpenListException.InvalidPath()
        }
        return normalized
    }

    private fun parseJsonObject(raw: String): JsonObject? =
        runCatching { json.parseToJsonElement(raw).jsonObject }.getOrNull()

    private fun JsonObject.str(key: String): String? =
        (this[key] as? JsonPrimitive)?.contentOrNull

    private fun JsonObject.bool(key: String): Boolean? =
        (this[key] as? JsonPrimitive)?.booleanOrNull

    private fun JsonObject.long(key: String): Long? =
        (this[key] as? JsonPrimitive)?.longOrNull

    companion object {
        val SUPPORTED_AUDIO_EXTENSIONS = setOf(
            "mp3", "flac", "wav", "m4a", "m4b", "aac", "ogg", "opus", "ape", "alac", "aiff", "aif"
        )
        private val LOSSLESS_EXTENSIONS = setOf("flac", "alac", "wav", "aiff", "aif", "ape")

        fun isValidHttpUrl(raw: String): Boolean {
            val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return false
            val scheme = uri.scheme?.lowercase() ?: return false
            return (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
        }

        fun isSafePath(raw: String): Boolean {
            if (raw.contains('\u0000') || raw.contains('\\')) return false
            val segments = raw.split('/').filter { it.isNotEmpty() }
            return segments.none { it == "." || it == ".." }
        }

        fun normalizePath(raw: String): String {
            val segments = raw.trim().split('/').filter { it.isNotEmpty() }
            return if (segments.isEmpty()) "/" else "/" + segments.joinToString("/")
        }

        fun joinPath(parent: String, child: String): String {
            val p = normalizePath(parent).trimEnd('/')
            val c = child.trim().trimStart('/')
            return if (p.isEmpty()) "/$c" else "$p/$c"
        }

        fun buildApiUrl(baseUrl: String, apiPath: String): String {
            val cleaned = baseUrl.trim().trimEnd('/')
            if (!isValidHttpUrl(cleaned)) throw OpenListException.InvalidUrl()
            val normalizedPath = if (apiPath.startsWith("/")) apiPath else "/$apiPath"
            return cleaned + normalizedPath
        }

        fun buildDirectDownloadUrl(baseUrl: String, filePath: String, sign: String? = null): String {
            val cleaned = baseUrl.trim().trimEnd('/')
            if (!isValidHttpUrl(cleaned)) throw OpenListException.InvalidUrl()
            if (!isSafePath(filePath)) throw OpenListException.InvalidPath()
            val encodedSegments = normalizePath(filePath)
                .split('/')
                .filter { it.isNotEmpty() }
                .joinToString("/") { seg ->
                    URLEncoder.encode(seg, "UTF-8").replace("+", "%20")
                }
            val base = "$cleaned/d/$encodedSegments"
            return if (!sign.isNullOrBlank()) {
                "$base?sign=${URLEncoder.encode(sign, "UTF-8")}"
            } else {
                base
            }
        }
    }
}

/**
 * Persistent store for OpenList / AList v3 server configurations.
 */
class OpenListConfigStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val credentialVault = CredentialVault(storageDir)
    private val file = File(storageDir, "openlist_sources.json")
    private val _configs = MutableStateFlow<List<OpenListConfig>>(emptyList())
    val configs: StateFlow<List<OpenListConfig>> = _configs.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val rawList = json.decodeFromString<List<OpenListConfig>>(file.readText(Charsets.UTF_8))
                val needsMigration = rawList.any { it.password.isNotEmpty() && !credentialVault.isEncrypted(it.password) }
                val decrypted = rawList.map { cfg ->
                    cfg.copy(password = credentialVault.decryptSecret(cfg.password))
                }
                _configs.value = decrypted
                if (needsMigration) {
                    persist(decrypted)
                }
            }
        }
    }

    suspend fun upsert(config: OpenListConfig) = withContext(Dispatchers.IO) {
        val cleaned = config.copy(
            name = config.name.trim().ifBlank { "OpenList 网盘" },
            baseUrl = config.baseUrl.trim().trimEnd('/'),
            basePath = OpenListProvider.normalizePath(config.basePath.ifBlank { "/" })
        )
        val updated = _configs.value.filterNot { it.id == cleaned.id } + cleaned
        _configs.value = updated
        persist(updated)
    }

    suspend fun remove(id: String) = withContext(Dispatchers.IO) {
        val updated = _configs.value.filterNot { it.id == id }
        _configs.value = updated
        persist(updated)
    }

    private fun persist(list: List<OpenListConfig>) {
        val encrypted = list.map { cfg ->
            cfg.copy(password = credentialVault.encryptSecret(cfg.password))
        }
        CredentialVault.writeAtomicOwnerOnlyText(file, json.encodeToString(encrypted))
    }
}
