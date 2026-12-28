package com.hjz101.music.remote

import com.hjz101.music.model.Track
import com.hjz101.music.security.CredentialVault
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit

@Serializable
enum class RemoteSourceKind {
    WEBDAV,
    OPENSUBSONIC
}

@Serializable
data class RemoteSourceConfig(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val kind: RemoteSourceKind,
    val baseUrl: String,
    val username: String = "",
    val password: String = "",
    val rootPath: String = "/"
)

data class RemoteEntry(
    val name: String,
    val path: String,
    val isDirectory: Boolean,
    val streamUrl: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val track: Track? = null
)

class RemoteLibraryManager(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val credentialVault = CredentialVault(storageDir)
    private val file = File(storageDir, "remote_sources.json")
    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .build()

    private val _sources = MutableStateFlow<List<RemoteSourceConfig>>(emptyList())
    val sources: StateFlow<List<RemoteSourceConfig>> = _sources.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val rawList = json.decodeFromString<List<RemoteSourceConfig>>(file.readText(Charsets.UTF_8))
                val needsMigration = rawList.any { it.password.isNotEmpty() && !credentialVault.isEncrypted(it.password) }
                val decrypted = rawList.map { cfg ->
                    cfg.copy(password = credentialVault.decryptSecret(cfg.password))
                }
                _sources.value = decrypted
                if (needsMigration) {
                    persist(decrypted)
                }
            }
        }
    }

    suspend fun addSource(config: RemoteSourceConfig) = withContext(Dispatchers.IO) {
        val cleaned = config.copy(
            baseUrl = config.baseUrl.trim().trimEnd('/'),
            rootPath = config.rootPath.trim().ifBlank { "/" }
        )
        val updated = _sources.value.filterNot { it.id == cleaned.id } + cleaned
        _sources.value = updated
        persist(updated)
    }

    suspend fun removeSource(id: String) = withContext(Dispatchers.IO) {
        val updated = _sources.value.filterNot { it.id == id }
        _sources.value = updated
        persist(updated)
    }

    suspend fun replaceAll(configs: List<RemoteSourceConfig>) = withContext(Dispatchers.IO) {
        _sources.value = configs
        persist(configs)
    }

    fun authHeadersFor(source: RemoteSourceConfig): Map<String, String> {
        if (source.kind != RemoteSourceKind.WEBDAV || source.username.isBlank()) return emptyMap()
        val raw = "${source.username}:${source.password}".toByteArray(Charsets.UTF_8)
        val encoded = Base64.getEncoder().encodeToString(raw)
        return mapOf("Authorization" to "Basic $encoded")
    }

    fun resolveRemoteHeaders(url: String): Map<String, String> {
        val match = _sources.value.firstOrNull { src ->
            src.kind == RemoteSourceKind.WEBDAV && matchesBaseUrl(url, src.baseUrl)
        } ?: return emptyMap()
        return authHeadersFor(match)
    }

    /**
     * Builds an OpenSubsonic stream URL honoring the active [RemoteTranscodePolicyStore] setting.
     */
    fun buildTranscodedSubsonicStreamUrl(
        source: RemoteSourceConfig,
        songId: String,
        transcodePolicyStore: RemoteTranscodePolicyStore,
        isCellularOverride: Boolean? = null
    ): String {
        require(source.kind == RemoteSourceKind.OPENSUBSONIC) { "仅 OpenSubsonic 源支持服务端转码流地址" }
        val salt = UUID.randomUUID().toString().take(8)
        val token = md5Hex(source.password + salt)
        val authParams = listOf(
            "u" to source.username,
            "t" to token,
            "s" to salt,
            "v" to "1.16.1",
            "c" to "XinranAndroid",
            "f" to "json"
        )
        val active = transcodePolicyStore.activeTranscodeSetting(isCellularOverride)
        val codec = active?.codec ?: RemoteAudioCodec.ORIGINAL
        val bitrate = active?.clampedBitrateKbps ?: 320
        return RemoteTranscodeUrlBuilder.buildSubsonicStreamUrl(
            baseUrl = source.baseUrl,
            authQueryParams = authParams,
            songId = songId,
            codec = codec,
            bitrateKbps = bitrate
        )
    }

    /**
     * Applies [RemoteTranscodePolicyStore] parameters to an existing OpenSubsonic stream URL when applicable.
     * Returns the original [streamUrl] unchanged for non-Subsonic sources or when transcoding is inactive.
     */
    fun resolveTranscodedStreamUrl(
        streamUrl: String,
        transcodePolicyStore: RemoteTranscodePolicyStore,
        isCellularOverride: Boolean? = null
    ): String {
        val active = transcodePolicyStore.activeTranscodeSetting(isCellularOverride) ?: return streamUrl
        val matched = _sources.value.firstOrNull { src ->
            src.kind == RemoteSourceKind.OPENSUBSONIC && matchesBaseUrl(streamUrl, src.baseUrl)
        } ?: return streamUrl
        val httpUrl = streamUrl.toHttpUrlOrNull() ?: return streamUrl
        val path = httpUrl.encodedPath
        if (!path.endsWith("/rest/stream") && !path.endsWith("/rest/stream.view")) return streamUrl
        val songId = httpUrl.queryParameter("id")?.takeIf { it.isNotBlank() } ?: return streamUrl
        return buildTranscodedSubsonicStreamUrl(matched, songId, transcodePolicyStore, isCellularOverride)
    }

    /**
     * Dispatches a queued offline sync event to a configured OpenSubsonic remote source when available.
     * Returns `true` if sent to a remote server, or `false` if no matching remote server is configured.
     */
    suspend fun dispatchOfflineSyncEvent(event: RemoteOfflineSyncEvent): Boolean = withContext(Dispatchers.IO) {
        val source = _sources.value.firstOrNull { it.id == event.sourceId }
            ?: return@withContext false
        if (source.kind != RemoteSourceKind.OPENSUBSONIC) return@withContext false
        val songId = event.trackId.toHttpUrlOrNull()?.queryParameter("id")
            ?: event.trackId.substringAfterLast('/').takeIf { it.isNotBlank() }
            ?: return@withContext false
        val salt = UUID.randomUUID().toString().take(8)
        val token = md5Hex(source.password + salt)
        val authQuery = "u=${enc(source.username)}&t=$token&s=$salt&v=1.16.1&c=XinranAndroid&f=json"
        val endpoint = when (event.actionType) {
            RemoteOfflineSyncActionType.SCROBBLE_PLAY -> "${source.baseUrl}/rest/scrobble?$authQuery&id=${enc(songId)}&submission=true"
            RemoteOfflineSyncActionType.FAVORITE -> "${source.baseUrl}/rest/star?$authQuery&id=${enc(songId)}"
            RemoteOfflineSyncActionType.UNFAVORITE -> "${source.baseUrl}/rest/unstar?$authQuery&id=${enc(songId)}"
            RemoteOfflineSyncActionType.PROGRESS -> "${source.baseUrl}/rest/scrobble?$authQuery&id=${enc(songId)}&submission=false"
        }
        http.newCall(Request.Builder().url(endpoint).get().build()).execute().use { resp ->
            if (!resp.isSuccessful) error("远端同步失败（HTTP ${resp.code}）")
        }
        true
    }

    suspend fun browse(source: RemoteSourceConfig, relativePath: String = source.rootPath): List<RemoteEntry> =
        withContext(Dispatchers.IO) {
            when (source.kind) {
                RemoteSourceKind.WEBDAV -> browseWebDav(source, relativePath)
                RemoteSourceKind.OPENSUBSONIC -> browseOpenSubsonic(source, relativePath)
            }
        }

    suspend fun uploadBackupToWebDav(source: RemoteSourceConfig, backupJson: String, fileName: String = "xinran-backup.json") =
        withContext(Dispatchers.IO) {
            require(source.kind == RemoteSourceKind.WEBDAV) { "仅 WebDAV 源支持云端备份上传" }
            val pathPrefix = source.rootPath.trimEnd('/')
            val targetUrl = "${source.baseUrl}$pathPrefix/$fileName"
            val reqBuilder = Request.Builder()
                .url(targetUrl)
                .put(backupJson.toRequestBody("application/json; charset=utf-8".toMediaType()))
            authHeadersFor(source).forEach { (k, v) -> reqBuilder.header(k, v) }
            http.newCall(reqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) error("WebDAV 上传失败：HTTP ${resp.code}")
            }
        }

    suspend fun downloadBackupFromWebDav(source: RemoteSourceConfig, fileName: String = "xinran-backup.json"): String =
        withContext(Dispatchers.IO) {
            require(source.kind == RemoteSourceKind.WEBDAV) { "仅 WebDAV 源支持云端备份恢复" }
            val pathPrefix = source.rootPath.trimEnd('/')
            val targetUrl = "${source.baseUrl}$pathPrefix/$fileName"
            val reqBuilder = Request.Builder().url(targetUrl).get()
            authHeadersFor(source).forEach { (k, v) -> reqBuilder.header(k, v) }
            http.newCall(reqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) error("WebDAV 下载备份失败：HTTP ${resp.code}")
                resp.body?.string() ?: error("备份文件为空")
            }
        }

    private fun browseWebDav(source: RemoteSourceConfig, path: String): List<RemoteEntry> {
        val cleanPath = if (path.startsWith("/")) path else "/$path"
        val targetUrl = source.baseUrl + cleanPath
        val propfindBody = """<?xml version="1.0" encoding="utf-8" ?>
            <D:propfind xmlns:D="DAV:"><D:prop><D:displayname/><D:resourcetype/></D:prop></D:propfind>"""
            .toRequestBody("application/xml; charset=utf-8".toMediaType())

        val reqBuilder = Request.Builder()
            .url(targetUrl)
            .method("PROPFIND", propfindBody)
            .header("Depth", "1")
        val headers = authHeadersFor(source)
        headers.forEach { (k, v) -> reqBuilder.header(k, v) }

        val xml = http.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful && resp.code != 207) {
                error("WebDAV 连接失败：HTTP ${resp.code}")
            }
            resp.body?.string().orEmpty()
        }
        return parseWebDavXml(xml, source, cleanPath, headers)
    }

    private fun browseOpenSubsonic(source: RemoteSourceConfig, albumId: String): List<RemoteEntry> {
        val salt = UUID.randomUUID().toString().take(8)
        val token = md5Hex(source.password + salt)
        val authQuery = "u=${enc(source.username)}&t=$token&s=$salt&v=1.16.1&c=XinranAndroid&f=json"
        return if (albumId.isBlank() || albumId == "/") {
            val url = "${source.baseUrl}/rest/getAlbumList2?$authQuery&type=newest&size=40"
            val body = http.newCall(Request.Builder().url(url).get().build()).execute().use { resp ->
                if (!resp.isSuccessful) error("OpenSubsonic 请求失败：HTTP ${resp.code}")
                resp.body?.string().orEmpty()
            }
            val root = json.parseToJsonElement(body).jsonObject["subsonic-response"]?.jsonObject
            val albums = root?.get("albumList2")?.jsonObject?.get("album") as? JsonArray ?: return emptyList()
            albums.mapNotNull { el ->
                val obj = el as? JsonObject ?: return@mapNotNull null
                val id = obj["id"]?.jsonPrimitive?.content ?: return@mapNotNull null
                val name = obj["name"]?.jsonPrimitive?.content ?: obj["title"]?.jsonPrimitive?.content ?: "未命名专辑"
                RemoteEntry(name = name, path = id, isDirectory = true)
            }
        } else {
            val url = "${source.baseUrl}/rest/getAlbum?$authQuery&id=${enc(albumId)}"
            val body = http.newCall(Request.Builder().url(url).get().build()).execute().use { resp ->
                if (!resp.isSuccessful) error("OpenSubsonic 专辑读取失败：HTTP ${resp.code}")
                resp.body?.string().orEmpty()
            }
            val root = json.parseToJsonElement(body).jsonObject["subsonic-response"]?.jsonObject
            val songs = root?.get("album")?.jsonObject?.get("song") as? JsonArray ?: return emptyList()
            songs.mapNotNull { el ->
                val obj = el as? JsonObject ?: return@mapNotNull null
                val id = obj["id"]?.jsonPrimitive?.content ?: return@mapNotNull null
                val title = obj["title"]?.jsonPrimitive?.content ?: "未知曲目"
                val artist = obj["artist"]?.jsonPrimitive?.content ?: "未知歌手"
                val album = obj["album"]?.jsonPrimitive?.content
                val dur = obj["duration"]?.jsonPrimitive?.content?.toDoubleOrNull()
                val streamUrl = "${source.baseUrl}/rest/stream?$authQuery&id=${enc(id)}"
                val coverId = obj["coverArt"]?.jsonPrimitive?.content
                val coverUrl = coverId?.let { "${source.baseUrl}/rest/getCoverArt?$authQuery&id=${enc(it)}&size=400" }
                val track = Track(
                    id = streamUrl,
                    sourceId = "remote",
                    platformCode = "subsonic",
                    title = title,
                    artist = artist,
                    album = album,
                    artworkUrl = coverUrl,
                    durationSec = dur
                )
                RemoteEntry(
                    name = "$title - $artist",
                    path = id,
                    isDirectory = false,
                    streamUrl = streamUrl,
                    track = track
                )
            }
        }
    }

    private fun persist(configs: List<RemoteSourceConfig>) {
        val encrypted = configs.map { cfg ->
            cfg.copy(password = credentialVault.encryptSecret(cfg.password))
        }
        CredentialVault.writeAtomicOwnerOnlyText(file, json.encodeToString(encrypted))
    }

    companion object {
        private val AUDIO_EXTS = setOf("mp3", "flac", "wav", "m4a", "aac", "ogg", "opus", "ape", "alac")
        private val responseRegex = Regex("<(?:[a-zA-Z0-9_-]+:)?response\\b[^>]*>(.*?)</(?:[a-zA-Z0-9_-]+:)?response>", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        private val hrefRegex = Regex("<(?:[a-zA-Z0-9_-]+:)?href\\b[^>]*>(.*?)</(?:[a-zA-Z0-9_-]+:)?href>", setOf(RegexOption.DOT_MATCHES_ALL, RegexOption.IGNORE_CASE))
        private val collectionRegex = Regex("<(?:[a-zA-Z0-9_-]+:)?collection\\b[^>]*/?>", RegexOption.IGNORE_CASE)

        /**
         * Strict URI origin + path-boundary matching to prevent prefix collisions
         * (e.g., `https://nas.local.evil.com/dav` or `https://nas.local/dav2`) from matching `https://nas.local/dav`.
         */
        fun matchesBaseUrl(candidateUrl: String, baseUrl: String): Boolean {
            val candidate = runCatching { URI(candidateUrl.trim()) }.getOrNull() ?: return false
            val base = runCatching { URI(baseUrl.trim()) }.getOrNull() ?: return false
            val cScheme = candidate.scheme?.lowercase() ?: return false
            val bScheme = base.scheme?.lowercase() ?: return false
            if (cScheme != bScheme || (cScheme != "http" && cScheme != "https")) return false
            val cHost = candidate.host?.lowercase()?.takeIf { it.isNotBlank() } ?: return false
            val bHost = base.host?.lowercase()?.takeIf { it.isNotBlank() } ?: return false
            if (cHost != bHost) return false
            val cPort = if (candidate.port > 0) candidate.port else if (cScheme == "https") 443 else 80
            val bPort = if (base.port > 0) base.port else if (bScheme == "https") 443 else 80
            if (cPort != bPort) return false

            val cPath = normalizePathForBoundary(candidate.rawPath) ?: return false
            val bPath = normalizePathForBoundary(base.rawPath) ?: return false
            if (bPath == "/") return true
            return cPath == bPath || cPath.startsWith("$bPath/")
        }

        private fun normalizePathForBoundary(rawPath: String?): String? {
            val raw = rawPath.orEmpty()
            if (raw.contains('\u0000') || raw.contains('\\')) return null
            val rawSegments = raw.split('/').filter { it.isNotEmpty() }
            val normalized = mutableListOf<String>()
            for (seg in rawSegments) {
                if (seg == "." || seg == "..") return null
                val decoded = runCatching {
                    URLDecoder.decode(seg.replace("+", "%2B"), "UTF-8")
                }.getOrNull() ?: return null
                if (decoded == "." || decoded == ".." ||
                    decoded.contains('/') || decoded.contains('\\') || decoded.contains('\u0000')
                ) {
                    return null
                }
                normalized.add(decoded)
            }
            return if (normalized.isEmpty()) "/" else "/" + normalized.joinToString("/")
        }

        fun parseWebDavXml(
            xml: String,
            source: RemoteSourceConfig,
            currentPath: String,
            headers: Map<String, String> = emptyMap()
        ): List<RemoteEntry> {
            val baseOrigin = runCatching {
                val u = URI(source.baseUrl)
                val portPart = if (u.port > 0) ":${u.port}" else ""
                "${u.scheme}://${u.host}$portPart"
            }.getOrDefault(source.baseUrl)

            val normalizedCurrent = currentPath.trimEnd('/')
            val out = mutableListOf<RemoteEntry>()

            for (match in responseRegex.findAll(xml)) {
                val block = match.groupValues[1]
                val rawHref = hrefRegex.find(block)?.groupValues?.get(1)?.trim() ?: continue
                val isAbsoluteHref = rawHref.startsWith("http://", ignoreCase = true) ||
                    rawHref.startsWith("https://", ignoreCase = true)
                if (isAbsoluteHref && !matchesBaseUrl(rawHref, source.baseUrl)) {
                    // Reject cross-origin or prefix-colliding hrefs to prevent credential leakage / SSRF
                    continue
                }
                val hrefPath = runCatching { URI(rawHref).rawPath ?: rawHref }.getOrDefault(rawHref)
                val resolvedUrl = if (isAbsoluteHref) rawHref else baseOrigin + hrefPath
                if (!matchesBaseUrl(resolvedUrl, source.baseUrl)) {
                    continue
                }
                val decodedPath = runCatching { URLDecoder.decode(hrefPath, "UTF-8") }.getOrDefault(hrefPath)
                if (decodedPath.trimEnd('/') == normalizedCurrent) continue

                val isDir = collectionRegex.containsMatchIn(block) || rawHref.endsWith("/")
                val name = decodedPath.trimEnd('/').substringAfterLast('/').ifBlank { decodedPath }
                if (isDir) {
                    out.add(RemoteEntry(name = name, path = decodedPath, isDirectory = true))
                } else {
                    val ext = name.substringAfterLast('.', "").lowercase()
                    if (ext in AUDIO_EXTS) {
                        val streamUrl = resolvedUrl
                        val cleanTitle = name.substringBeforeLast('.')
                        val track = Track(
                            id = streamUrl,
                            sourceId = "remote",
                            platformCode = "webdav",
                            title = cleanTitle,
                            artist = source.name,
                            album = decodedPath.substringBeforeLast('/').substringAfterLast('/').ifBlank { "WebDAV" }
                        )
                        out.add(
                            RemoteEntry(
                                name = name,
                                path = decodedPath,
                                isDirectory = false,
                                streamUrl = streamUrl,
                                headers = headers,
                                track = track
                            )
                        )
                    }
                }
            }
            return out.sortedWith(compareByDescending<RemoteEntry> { it.isDirectory }.thenBy { it.name.lowercase() })
        }

        private fun md5Hex(input: String): String {
            val digest = MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8))
            return digest.joinToString("") { "%02x".format(it) }
        }

        private fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")
    }
}
