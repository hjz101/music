package com.hjz101.music.sync

import com.hjz101.music.model.Track
import com.hjz101.music.plugin.LogRedactor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.net.URI
import java.time.Instant
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit

// MARK: - CRDT Models (100% wire-compatible with docs/sync-server/cloudflare-worker.js & iOS IncrementalCloudSyncEngine.swift)

@Serializable
data class LivePlaybackHandoffState(
    val deviceId: String,
    val deviceName: String,
    val track: Track,
    val positionSeconds: Double,
    val isPlaying: Boolean,
    val updatedAt: String = Instant.now().toString()
) {
    val formattedPosition: String
        get() {
            val total = positionSeconds.takeIf { it.isFinite() }?.toInt()?.coerceAtLeast(0) ?: 0
            val h = total / 3600
            val m = (total % 3600) / 60
            val s = total % 60
            return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
        }

    fun sanitized(): LivePlaybackHandoffState = copy(
        track = track.copy(rawPayloadJson = null),
        positionSeconds = if (positionSeconds.isFinite()) positionSeconds.coerceAtLeast(0.0) else 0.0
    )
}

@Serializable
data class LwwFavoriteEntry(
    val trackKey: String,
    val track: Track? = null,
    val isDeleted: Boolean = false,
    val updatedAt: String = Instant.now().toString(),
    val updatedByDeviceId: String? = null
) {
    fun sanitized(): LwwFavoriteEntry = copy(
        track = if (isDeleted) null else track?.copy(rawPayloadJson = null)
    )
}

@Serializable
data class LwwPlaylistEntry(
    val playlistId: String,
    val name: String,
    val tracks: List<Track> = emptyList(),
    val isDeleted: Boolean = false,
    val updatedAt: String = Instant.now().toString(),
    val updatedByDeviceId: String? = null
) {
    fun sanitized(): LwwPlaylistEntry = copy(
        tracks = if (isDeleted) emptyList() else tracks.map { it.copy(rawPayloadJson = null) }
    )
}

@Serializable
data class LwwKeyValueEntry(
    val key: String,
    val value: String? = null,
    val isDeleted: Boolean = false,
    val updatedAt: String = Instant.now().toString(),
    val updatedByDeviceId: String? = null
)

@Serializable
data class IncrementalSyncState(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    val lastSyncedAt: String = Instant.now().toString(),
    val deviceId: String,
    val deviceName: String,
    val livePlayback: LivePlaybackHandoffState? = null,
    val favorites: Map<String, LwwFavoriteEntry> = emptyMap(),
    val playlists: Map<String, LwwPlaylistEntry> = emptyMap(),
    val settings: Map<String, LwwKeyValueEntry> = emptyMap()
) {
    val activeFavoritesCount: Int get() = favorites.values.count { !it.isDeleted }
    val deletedFavoritesCount: Int get() = favorites.values.count { it.isDeleted }
    val activePlaylistsCount: Int get() = playlists.values.count { !it.isDeleted }
    val activeSettingsCount: Int get() = settings.values.count { !it.isDeleted }

    fun sanitizedForUpload(): IncrementalSyncState = copy(
        livePlayback = livePlayback?.sanitized(),
        favorites = favorites.mapValues { (_, v) -> v.sanitized() },
        playlists = playlists.mapValues { (_, v) -> v.sanitized() }
    )

    companion object {
        const val CURRENT_SCHEMA_VERSION = 1
    }
}

data class IncrementalSyncMergeResult(
    val merged: IncrementalSyncState,
    val addedFavorites: Int,
    val removedFavorites: Int,
    val updatedPlaylists: Int,
    val updatedSettings: Int,
    val remotePlaybackAvailable: LivePlaybackHandoffState?
) {
    val hasChanges: Boolean
        get() = addedFavorites > 0 || removedFavorites > 0 || updatedPlaylists > 0 || updatedSettings > 0
}

object IncrementalSyncSettingKey {
    const val LYRIC_OFFSET_PREFIX = "lyricOffset::"
    const val CUSTOM_THEME_SHARE_CODE = "customTheme.shareCode"
    const val PLUGIN_SUBSCRIPTION_PREFIX = "pluginSubscription::"
    const val PLAYLIST_FOLDER_PREFIX = "playlistFolder::"

    fun lyricOffset(trackKey: String): String = LYRIC_OFFSET_PREFIX + trackKey
    fun pluginSubscription(url: String): String = PLUGIN_SUBSCRIPTION_PREFIX + url
    fun playlistFolder(folderId: String): String = PLAYLIST_FOLDER_PREFIX + folderId
}

// MARK: - Pure CRDT Merger (Commutative, Associative, Idempotent)

object IncrementalSyncMerger {
    fun merge(local: IncrementalSyncState, remote: IncrementalSyncState): IncrementalSyncMergeResult {
        val mergedFavorites = linkedMapOf<String, LwwFavoriteEntry>()
        var addedFavorites = 0
        var removedFavorites = 0
        for (key in (local.favorites.keys + remote.favorites.keys).sorted()) {
            val l = local.favorites[key]
            val r = remote.favorites[key]
            val winner = when {
                l != null && r != null -> pickFavorite(l, local.deviceId, r, remote.deviceId)
                l != null -> l
                r != null -> r
                else -> continue
            }
            mergedFavorites[key] = winner
            val wasActive = l != null && !l.isDeleted
            val isActive = !winner.isDeleted
            if (!wasActive && isActive) addedFavorites++
            else if (wasActive && !isActive) removedFavorites++
        }

        val mergedPlaylists = linkedMapOf<String, LwwPlaylistEntry>()
        var updatedPlaylists = 0
        for (key in (local.playlists.keys + remote.playlists.keys).sorted()) {
            val l = local.playlists[key]
            val r = remote.playlists[key]
            val winner = when {
                l != null && r != null -> pickPlaylist(l, local.deviceId, r, remote.deviceId)
                l != null -> l
                r != null -> r
                else -> continue
            }
            mergedPlaylists[key] = winner
            if (winner != l) updatedPlaylists++
        }

        val mergedSettings = linkedMapOf<String, LwwKeyValueEntry>()
        var updatedSettings = 0
        for (key in (local.settings.keys + remote.settings.keys).sorted()) {
            val l = local.settings[key]
            val r = remote.settings[key]
            val winner = when {
                l != null && r != null -> pickSetting(l, local.deviceId, r, remote.deviceId)
                l != null -> l
                r != null -> r
                else -> continue
            }
            mergedSettings[key] = winner
            if (winner != l) updatedSettings++
        }

        val localPb = local.livePlayback
        val remotePb = remote.livePlayback
        val (mergedPlayback, remotePlaybackAvailable) = when {
            localPb != null && remotePb != null -> when {
                localPb == remotePb -> localPb to null
                isPlaybackNewer(remotePb, localPb) ->
                    remotePb to (if (remotePb.deviceId != local.deviceId) remotePb else null)
                else -> localPb to null
            }
            localPb != null -> localPb to null
            remotePb != null -> remotePb to (if (remotePb.deviceId != local.deviceId) remotePb else null)
            else -> null to null
        }

        val newestSyncedAt = if (parseInstant(remote.lastSyncedAt) > parseInstant(local.lastSyncedAt)) {
            remote.lastSyncedAt
        } else {
            local.lastSyncedAt
        }

        val merged = IncrementalSyncState(
            schemaVersion = maxOf(local.schemaVersion, remote.schemaVersion),
            lastSyncedAt = newestSyncedAt,
            deviceId = local.deviceId,
            deviceName = local.deviceName,
            livePlayback = mergedPlayback,
            favorites = mergedFavorites,
            playlists = mergedPlaylists,
            settings = mergedSettings
        )
        return IncrementalSyncMergeResult(
            merged = merged,
            addedFavorites = addedFavorites,
            removedFavorites = removedFavorites,
            updatedPlaylists = updatedPlaylists,
            updatedSettings = updatedSettings,
            remotePlaybackAvailable = remotePlaybackAvailable
        )
    }

    fun isPlaybackNewer(candidate: LivePlaybackHandoffState, baseline: LivePlaybackHandoffState): Boolean {
        val cTime = parseInstant(candidate.updatedAt)
        val bTime = parseInstant(baseline.updatedAt)
        if (cTime != bTime) return cTime > bTime
        if (candidate.deviceId != baseline.deviceId) return candidate.deviceId > baseline.deviceId
        if (candidate.positionSeconds != baseline.positionSeconds) return candidate.positionSeconds > baseline.positionSeconds
        if (candidate.isPlaying != baseline.isPlaying) return candidate.isPlaying
        return candidate.track.id > baseline.track.id
    }

    private fun compareTimestampAndDevice(
        lhsDate: String,
        lhsDevice: String,
        rhsDate: String,
        rhsDevice: String
    ): Int {
        val lInstant = parseInstant(lhsDate)
        val rInstant = parseInstant(rhsDate)
        if (lInstant != rInstant) return lInstant.compareTo(rInstant)
        return lhsDevice.compareTo(rhsDevice)
    }

    private fun pickFavorite(
        lhs: LwwFavoriteEntry,
        lhsFallbackDevice: String,
        rhs: LwwFavoriteEntry,
        rhsFallbackDevice: String
    ): LwwFavoriteEntry {
        if (lhs == rhs) return lhs
        val cmp = compareTimestampAndDevice(
            lhs.updatedAt, lhs.updatedByDeviceId ?: lhsFallbackDevice,
            rhs.updatedAt, rhs.updatedByDeviceId ?: rhsFallbackDevice
        )
        return when {
            cmp > 0 -> lhs
            cmp < 0 -> rhs
            lhs.isDeleted != rhs.isDeleted -> if (lhs.isDeleted) rhs else lhs
            else -> if ((lhs.track?.title ?: "") >= (rhs.track?.title ?: "")) lhs else rhs
        }
    }

    private fun pickPlaylist(
        lhs: LwwPlaylistEntry,
        lhsFallbackDevice: String,
        rhs: LwwPlaylistEntry,
        rhsFallbackDevice: String
    ): LwwPlaylistEntry {
        if (lhs == rhs) return lhs
        val cmp = compareTimestampAndDevice(
            lhs.updatedAt, lhs.updatedByDeviceId ?: lhsFallbackDevice,
            rhs.updatedAt, rhs.updatedByDeviceId ?: rhsFallbackDevice
        )
        return when {
            cmp > 0 -> lhs
            cmp < 0 -> rhs
            lhs.isDeleted != rhs.isDeleted -> if (lhs.isDeleted) rhs else lhs
            lhs.name != rhs.name -> if (lhs.name > rhs.name) lhs else rhs
            else -> if (lhs.tracks.size >= rhs.tracks.size) lhs else rhs
        }
    }

    private fun pickSetting(
        lhs: LwwKeyValueEntry,
        lhsFallbackDevice: String,
        rhs: LwwKeyValueEntry,
        rhsFallbackDevice: String
    ): LwwKeyValueEntry {
        if (lhs == rhs) return lhs
        val cmp = compareTimestampAndDevice(
            lhs.updatedAt, lhs.updatedByDeviceId ?: lhsFallbackDevice,
            rhs.updatedAt, rhs.updatedByDeviceId ?: rhsFallbackDevice
        )
        return when {
            cmp > 0 -> lhs
            cmp < 0 -> rhs
            lhs.isDeleted != rhs.isDeleted -> if (lhs.isDeleted) rhs else lhs
            else -> if ((lhs.value ?: "") >= (rhs.value ?: "")) lhs else rhs
        }
    }

    fun parseInstant(raw: String): Instant =
        runCatching { Instant.parse(raw.trim()) }.getOrElse { Instant.EPOCH }
}

// MARK: - Dual-Transport Sync Client (Cloudflare Worker / Self-Hosted + WebDAV)

sealed class IncrementalSyncException(message: String) : Exception(message) {
    class InvalidServerUrl : IncrementalSyncException("自建同步服务器地址无效，请输入合法的 http:// 或 https:// 域名。")
    class MissingBearerToken : IncrementalSyncException("请先配置自建同步服务器的访问令牌（Bearer Token）。")
    class Unauthorized : IncrementalSyncException("同步鉴权失败（401/403），请检查 Bearer Token 或 WebDAV 账号密码。")
    class PayloadTooLarge(maxBytes: Int) : IncrementalSyncException("同步数据超过体积上限（最大 ${(maxBytes / (1024 * 1024)).coerceAtLeast(1)} MB）。")
    class HttpError(val code: Int, detail: String) :
        IncrementalSyncException("同步请求失败（HTTP $code）${if (detail.isBlank()) "" else "：${LogRedactor.redact(detail)}"}")
    class PassphraseRequired : IncrementalSyncException("云端同步文件已加密，请先启用端到端加密并输入同步口令。")
    class DecryptionFailed : IncrementalSyncException("云端同步文件解密失败，请检查端到端同步口令是否正确。")
    class InvalidPayload : IncrementalSyncException("无法解析云端同步数据格式。")
}

@Serializable
enum class SyncTransportMode(val displayName: String) {
    CUSTOM_SERVER("自建 Sync Server / Cloudflare Worker"),
    WEBDAV("WebDAV 零服务器")
}

@Serializable
data class CloudSyncConfig(
    val transportMode: SyncTransportMode = SyncTransportMode.CUSTOM_SERVER,
    val serverBaseUrl: String = "",
    val bearerToken: String = "",
    val webDavBaseUrl: String = "",
    val webDavUsername: String = "",
    val webDavPassword: String = "",
    val e2eeEnabled: Boolean = false,
    val e2eePassphrase: String = "",
    val deviceId: String = UUID.randomUUID().toString(),
    val deviceName: String = "Android 设备"
)

class IncrementalCloudSyncClient(
    private val okHttp: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .writeTimeout(20, TimeUnit.SECONDS)
        .build(),
    private val maxPayloadBytes: Int = DEFAULT_MAX_PAYLOAD_BYTES,
    private val kdfIterations: Int = EncryptedBackupEngine.DEFAULT_KDF_ITERATIONS
) {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    // ---- Cloudflare Worker / Self-Hosted Server Transport ----

    suspend fun probeHealth(serverBaseUrl: String): Boolean = withContext(Dispatchers.IO) {
        val url = buildEndpointUrl(serverBaseUrl, "v1/health")
        val req = Request.Builder().url(url).get().build()
        okHttp.newCall(req).execute().use { it.isSuccessful }
    }

    suspend fun fetchStateFromServer(
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ): IncrementalSyncState? = withContext(Dispatchers.IO) {
        val raw = getFromServer(serverBaseUrl, "v1/sync/state", bearerToken) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    suspend fun pushStateToServer(
        state: IncrementalSyncState,
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(state.sanitizedForUpload()), passphrase)
        putToServer(serverBaseUrl, "v1/sync/state", bearerToken, wire, ct)
    }

    suspend fun fetchLivePlaybackFromServer(
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ): LivePlaybackHandoffState? = withContext(Dispatchers.IO) {
        val raw = getFromServer(serverBaseUrl, "v1/sync/playback", bearerToken) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    suspend fun pushLivePlaybackToServer(
        playback: LivePlaybackHandoffState,
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(playback.sanitized()), passphrase)
        putToServer(serverBaseUrl, "v1/sync/playback", bearerToken, wire, ct)
    }

    // ---- WebDAV Zero-Server Transport ----

    suspend fun fetchStateFromWebDav(
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ): IncrementalSyncState? = withContext(Dispatchers.IO) {
        val raw = getFromWebDav(baseUrl, WEBDAV_STATE_RELATIVE_PATH, username, password) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    suspend fun pushStateToWebDav(
        state: IncrementalSyncState,
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(state.sanitizedForUpload()), passphrase)
        putToWebDav(baseUrl, WEBDAV_STATE_RELATIVE_PATH, username, password, wire, ct)
    }

    suspend fun fetchLivePlaybackFromWebDav(
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ): LivePlaybackHandoffState? = withContext(Dispatchers.IO) {
        val raw = getFromWebDav(baseUrl, WEBDAV_PLAYBACK_RELATIVE_PATH, username, password) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    suspend fun pushLivePlaybackToWebDav(
        playback: LivePlaybackHandoffState,
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(playback.sanitized()), passphrase)
        putToWebDav(baseUrl, WEBDAV_PLAYBACK_RELATIVE_PATH, username, password, wire, ct)
    }

    // ---- Wire Encoding / Encryption (iOS v1 compatible for cross-device E2EE) ----

    fun encodePayload(
        jsonString: String,
        passphrase: String?,
        kdfMode: BackupKdfMode = BackupKdfMode.IOS_COMPAT_V1
    ): Pair<ByteArray, String> {
        val rawJson = jsonString.toByteArray(Charsets.UTF_8)
        val trimmed = passphrase?.trim().orEmpty()
        if (trimmed.isEmpty()) {
            return rawJson to "application/json; charset=utf-8"
        }
        val encrypted = EncryptedBackupEngine.encryptBytes(
            plaintext = rawJson,
            password = trimmed,
            iterations = kdfIterations,
            kdfMode = kdfMode
        )
        return encrypted to "application/octet-stream"
    }

    fun <T> decodePayload(
        rawBytes: ByteArray,
        passphrase: String?,
        decoder: (String) -> T
    ): T {
        val jsonBytes = if (EncryptedBackupEngine.isEncryptedBackup(rawBytes)) {
            val trimmed = passphrase?.trim().orEmpty()
            if (trimmed.isEmpty()) throw IncrementalSyncException.PassphraseRequired()
            try {
                EncryptedBackupEngine.decryptBytes(rawBytes, trimmed)
            } catch (_: BackupCryptoException.DecryptionFailed) {
                throw IncrementalSyncException.DecryptionFailed()
            } catch (_: Exception) {
                throw IncrementalSyncException.InvalidPayload()
            }
        } else {
            rawBytes
        }
        return runCatching { decoder(jsonBytes.toString(Charsets.UTF_8)) }
            .getOrElse { throw IncrementalSyncException.InvalidPayload() }
    }

    private fun getFromServer(baseUrl: String, endpointPath: String, bearerToken: String): ByteArray? {
        val token = bearerToken.trim()
        if (token.isEmpty()) throw IncrementalSyncException.MissingBearerToken()
        val url = buildEndpointUrl(baseUrl, endpointPath)
        val req = Request.Builder()
            .url(url)
            .get()
            .header("Authorization", "Bearer $token")
            .header("Accept", "application/json, application/octet-stream")
            .build()
        okHttp.newCall(req).execute().use { resp ->
            if (resp.code == 404 || resp.code == 204) return null
            if (resp.code == 401 || resp.code == 403) throw IncrementalSyncException.Unauthorized()
            if (resp.code == 413) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
            if (!resp.isSuccessful) {
                throw IncrementalSyncException.HttpError(resp.code, resp.body?.string()?.take(200).orEmpty())
            }
            val bytes = resp.body?.bytes() ?: return null
            if (bytes.size > maxPayloadBytes) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
            return bytes.takeIf { it.isNotEmpty() }
        }
    }

    private fun putToServer(
        baseUrl: String,
        endpointPath: String,
        bearerToken: String,
        wireData: ByteArray,
        contentType: String
    ) {
        val token = bearerToken.trim()
        if (token.isEmpty()) throw IncrementalSyncException.MissingBearerToken()
        if (wireData.size > maxPayloadBytes) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
        val url = buildEndpointUrl(baseUrl, endpointPath)
        val req = Request.Builder()
            .url(url)
            .put(wireData.toRequestBody(contentType.toMediaType()))
            .header("Authorization", "Bearer $token")
            .build()
        okHttp.newCall(req).execute().use { resp ->
            if (resp.code == 401 || resp.code == 403) throw IncrementalSyncException.Unauthorized()
            if (resp.code == 413) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
            if (!resp.isSuccessful) {
                throw IncrementalSyncException.HttpError(resp.code, resp.body?.string()?.take(200).orEmpty())
            }
        }
    }

    private fun getFromWebDav(baseUrl: String, relPath: String, username: String, password: String): ByteArray? {
        val url = buildEndpointUrl(baseUrl, relPath)
        val reqBuilder = Request.Builder().url(url).get()
        basicAuthHeader(username, password)?.let { reqBuilder.header("Authorization", it) }
        okHttp.newCall(reqBuilder.build()).execute().use { resp ->
            if (resp.code == 404 || resp.code == 204) return null
            if (resp.code == 401 || resp.code == 403) throw IncrementalSyncException.Unauthorized()
            if (!resp.isSuccessful) throw IncrementalSyncException.HttpError(resp.code, resp.body?.string()?.take(160).orEmpty())
            val bytes = resp.body?.bytes() ?: return null
            if (bytes.size > maxPayloadBytes) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
            return bytes.takeIf { it.isNotEmpty() }
        }
    }

    private fun putToWebDav(
        baseUrl: String,
        relPath: String,
        username: String,
        password: String,
        wireData: ByteArray,
        contentType: String
    ) {
        if (wireData.size > maxPayloadBytes) throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
        val auth = basicAuthHeader(username, password)
        // Best-effort MKCOL for XinranSync directory
        val dirUrl = buildEndpointUrl(baseUrl, WEBDAV_SYNC_DIR)
        runCatching {
            val mkcol = Request.Builder().url(dirUrl).method("MKCOL", ByteArray(0).toRequestBody(null))
            auth?.let { mkcol.header("Authorization", it) }
            okHttp.newCall(mkcol.build()).execute().close()
        }
        val url = buildEndpointUrl(baseUrl, relPath)
        val put = Request.Builder().url(url).put(wireData.toRequestBody(contentType.toMediaType()))
        auth?.let { put.header("Authorization", it) }
        okHttp.newCall(put.build()).execute().use { resp ->
            if (resp.code == 401 || resp.code == 403) throw IncrementalSyncException.Unauthorized()
            if (!resp.isSuccessful) throw IncrementalSyncException.HttpError(resp.code, resp.body?.string()?.take(160).orEmpty())
        }
    }

    private fun basicAuthHeader(username: String, password: String): String? {
        if (username.isBlank() && password.isBlank()) return null
        val encoded = Base64.getEncoder().encodeToString("$username:$password".toByteArray(Charsets.UTF_8))
        return "Basic $encoded"
    }

    companion object {
        const val WEBDAV_SYNC_DIR = "XinranSync"
        const val WEBDAV_STATE_RELATIVE_PATH = "XinranSync/xinran-crdt-sync-v1.json"
        const val WEBDAV_PLAYBACK_RELATIVE_PATH = "XinranSync/xinran-live-playback.json"
        const val DEFAULT_MAX_PAYLOAD_BYTES = 4 * 1024 * 1024 // Matches Cloudflare Worker 4 MB limit

        fun buildEndpointUrl(baseUrl: String, endpointPath: String): String {
            val trimmed = baseUrl.trim().trimEnd('/')
            val uri = runCatching { URI(trimmed) }.getOrNull()
                ?: throw IncrementalSyncException.InvalidServerUrl()
            val scheme = uri.scheme?.lowercase()
            if ((scheme != "http" && scheme != "https") || uri.host.isNullOrBlank()) {
                throw IncrementalSyncException.InvalidServerUrl()
            }
            val cleanEndpoint = endpointPath.trimStart('/')
            return "$trimmed/$cleanEndpoint"
        }
    }
}

// MARK: - Persistent Local CRDT Store

class IncrementalCloudSyncStore(
    storageDir: File,
    private val client: IncrementalCloudSyncClient = IncrementalCloudSyncClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val configFile = File(storageDir, "cloud_sync_config.json")
    private val stateFile = File(storageDir, "cloud_sync_crdt_state.json")

    private val _config = MutableStateFlow(CloudSyncConfig())
    val config: StateFlow<CloudSyncConfig> = _config.asStateFlow()

    private val _state = MutableStateFlow(
        IncrementalSyncState(deviceId = _config.value.deviceId, deviceName = _config.value.deviceName)
    )
    val state: StateFlow<IncrementalSyncState> = _state.asStateFlow()

    private val _lastRemotePlayback = MutableStateFlow<LivePlaybackHandoffState?>(null)
    val lastRemotePlayback: StateFlow<LivePlaybackHandoffState?> = _lastRemotePlayback.asStateFlow()

    init {
        storageDir.mkdirs()
        if (configFile.exists()) {
            runCatching { _config.value = json.decodeFromString(configFile.readText()) }
        }
        if (stateFile.exists()) {
            runCatching { _state.value = json.decodeFromString(stateFile.readText()) }
        } else {
            _state.value = IncrementalSyncState(
                deviceId = _config.value.deviceId,
                deviceName = _config.value.deviceName
            )
        }
    }

    fun updateConfig(updated: CloudSyncConfig) {
        _config.value = updated
        persistFile(configFile, json.encodeToString(updated))
    }

    fun recordFavorite(track: Track, isFavorite: Boolean) {
        val now = Instant.now().toString()
        val cfg = _config.value
        val entry = LwwFavoriteEntry(
            trackKey = track.stableKey,
            track = if (isFavorite) track.copy(rawPayloadJson = null) else null,
            isDeleted = !isFavorite,
            updatedAt = now,
            updatedByDeviceId = cfg.deviceId
        )
        val next = _state.value.copy(
            favorites = _state.value.favorites + (track.stableKey to entry),
            lastSyncedAt = now
        )
        _state.value = next
        persistFile(stateFile, json.encodeToString(next))
    }

    fun recordPlaylist(playlistId: String, name: String, tracks: List<Track>, isDeleted: Boolean = false) {
        val now = Instant.now().toString()
        val cfg = _config.value
        val entry = LwwPlaylistEntry(
            playlistId = playlistId,
            name = name,
            tracks = if (isDeleted) emptyList() else tracks.map { it.copy(rawPayloadJson = null) },
            isDeleted = isDeleted,
            updatedAt = now,
            updatedByDeviceId = cfg.deviceId
        )
        val next = _state.value.copy(
            playlists = _state.value.playlists + (playlistId to entry),
            lastSyncedAt = now
        )
        _state.value = next
        persistFile(stateFile, json.encodeToString(next))
    }

    fun recordSetting(key: String, value: String?, isDeleted: Boolean = false) {
        val now = Instant.now().toString()
        val cfg = _config.value
        val entry = LwwKeyValueEntry(
            key = key,
            value = if (isDeleted) null else value,
            isDeleted = isDeleted,
            updatedAt = now,
            updatedByDeviceId = cfg.deviceId
        )
        val next = _state.value.copy(
            settings = _state.value.settings + (key to entry),
            lastSyncedAt = now
        )
        _state.value = next
        persistFile(stateFile, json.encodeToString(next))
    }

    suspend fun syncNow(): IncrementalSyncMergeResult {
        val cfg = _config.value
        val pass = cfg.e2eePassphrase.takeIf { cfg.e2eeEnabled && it.isNotBlank() }
        val remote = when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.fetchStateFromServer(cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.fetchStateFromWebDav(cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }

        val result = if (remote != null) {
            IncrementalSyncMerger.merge(_state.value, remote)
        } else {
            IncrementalSyncMergeResult(_state.value, 0, 0, 0, 0, null)
        }

        val updatedState = result.merged.copy(lastSyncedAt = Instant.now().toString())
        when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.pushStateToServer(updatedState, cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.pushStateToWebDav(updatedState, cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }
        _state.value = updatedState
        result.remotePlaybackAvailable?.let { _lastRemotePlayback.value = it }
        persistFile(stateFile, json.encodeToString(updatedState))
        return result.copy(merged = updatedState)
    }

    suspend fun pushLivePlayback(track: Track, positionSeconds: Double, isPlaying: Boolean) {
        val cfg = _config.value
        val pass = cfg.e2eePassphrase.takeIf { cfg.e2eeEnabled && it.isNotBlank() }
        val pb = LivePlaybackHandoffState(
            deviceId = cfg.deviceId,
            deviceName = cfg.deviceName,
            track = track,
            positionSeconds = positionSeconds,
            isPlaying = isPlaying,
            updatedAt = Instant.now().toString()
        )
        when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.pushLivePlaybackToServer(pb, cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.pushLivePlaybackToWebDav(pb, cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }
        val next = _state.value.copy(livePlayback = pb)
        _state.value = next
        persistFile(stateFile, json.encodeToString(next))
    }

    suspend fun pullLivePlayback(): LivePlaybackHandoffState? {
        val cfg = _config.value
        val pass = cfg.e2eePassphrase.takeIf { cfg.e2eeEnabled && it.isNotBlank() }
        val remote = when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.fetchLivePlaybackFromServer(cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.fetchLivePlaybackFromWebDav(cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }
        if (remote != null) _lastRemotePlayback.value = remote
        return remote
    }

    private fun persistFile(file: File, content: String) {
        runCatching {
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(content)
            if (!tmp.renameTo(file)) {
                file.writeText(content)
                tmp.delete()
            }
        }
    }
}
