package com.hjz101.music.sync

import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.security.CredentialVault
import com.hjz101.music.ui.library.PlaylistFolder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encodeToString
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.File
import java.net.URI
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal fun isoNowSeconds(): String = Instant.now().truncatedTo(ChronoUnit.SECONDS).toString()

/**
 * Cross-platform iOS <-> Android JSON serializer for [Track] in CRDT sync and LAN handoff payloads.
 * - Emits iOS `Track.swift` wire keys (`sourceKind`, `artworkURL`, `duration`) without `rawPayloadJson`.
 * - Reads both iOS keys (`artworkURL`, `duration`) and legacy Android keys (`artworkUrl`, `durationSec`).
 */
object WireTrackSerializer : KSerializer<Track> {
    override val descriptor: SerialDescriptor = JsonObject.serializer().descriptor

    fun inferSourceKind(track: Track): String {
        val src = track.sourceId.trim().lowercase()
        val platform = track.platformCode?.trim()?.lowercase().orEmpty()
        return when {
            src == "local" || platform == "local" -> "local"
            platform == "webdav" -> "webdav"
            platform == "subsonic" || platform == "opensubsonic" -> "opensubsonic"
            platform == "jellyfin" -> "jellyfin"
            platform == "plex" -> "plex"
            platform == "podcast" -> "podcast"
            else -> "plugin"
        }
    }

    fun toJsonObject(track: Track): JsonObject = buildJsonObject {
        put("id", track.id)
        put("sourceId", track.sourceId)
        put("sourceKind", inferSourceKind(track))
        track.platformCode?.takeIf { it.isNotBlank() }?.let { put("platformCode", it) }
        put("title", track.title)
        put("artist", track.artist)
        track.album?.let { put("album", it) }
        track.artworkUrl?.takeIf { it.isNotBlank() }?.let { put("artworkURL", it) }
        track.durationSec?.takeIf { it.isFinite() }?.let { put("duration", it) }
    }

    fun fromJsonObject(obj: JsonObject): Track {
        val id = (obj["id"] as? JsonPrimitive)?.contentOrNull ?: ""
        val sourceId = (obj["sourceId"] as? JsonPrimitive)?.contentOrNull ?: ""
        val platformCode = (obj["platformCode"] as? JsonPrimitive)?.contentOrNull
        val title = (obj["title"] as? JsonPrimitive)?.contentOrNull ?: ""
        val artist = (obj["artist"] as? JsonPrimitive)?.contentOrNull ?: ""
        val album = (obj["album"] as? JsonPrimitive)?.contentOrNull
        val artworkUrl = (obj["artworkURL"] as? JsonPrimitive)?.contentOrNull
            ?: (obj["artworkUrl"] as? JsonPrimitive)?.contentOrNull
        val durationSec = (obj["duration"] as? JsonPrimitive)?.doubleOrNull
            ?: (obj["durationSec"] as? JsonPrimitive)?.doubleOrNull
        return Track(
            id = id,
            sourceId = sourceId,
            platformCode = platformCode,
            title = title,
            artist = artist,
            album = album,
            artworkUrl = artworkUrl,
            durationSec = durationSec,
            rawPayloadJson = null
        )
    }

    override fun serialize(encoder: Encoder, value: Track) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: error("WireTrackSerializer supports JSON encoding only")
        jsonEncoder.encodeJsonElement(toJsonObject(value))
    }

    override fun deserialize(decoder: Decoder): Track {
        val jsonDecoder = decoder as? JsonDecoder
            ?: error("WireTrackSerializer supports JSON decoding only")
        return fromJsonObject(jsonDecoder.decodeJsonElement().jsonObject)
    }
}

// MARK: - CRDT Models (100% wire-compatible with docs/sync-server/cloudflare-worker.js & iOS IncrementalCloudSyncEngine.swift)

@Serializable
data class LivePlaybackHandoffState(
    val deviceId: String,
    val deviceName: String,
    @Serializable(with = WireTrackSerializer::class)
    val track: Track,
    val positionSeconds: Double,
    val isPlaying: Boolean,
    val updatedAt: String = isoNowSeconds()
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
    @Serializable(with = WireTrackSerializer::class)
    val track: Track? = null,
    val isDeleted: Boolean = false,
    val updatedAt: String = isoNowSeconds(),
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
    val tracks: List<@Serializable(with = WireTrackSerializer::class) Track> = emptyList(),
    val isDeleted: Boolean = false,
    val updatedAt: String = isoNowSeconds(),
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
    val updatedAt: String = isoNowSeconds(),
    val updatedByDeviceId: String? = null
)

@Serializable
data class IncrementalSyncState(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    val lastSyncedAt: String = isoNowSeconds(),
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
    const val FOLDER_ORDER = "playlistFolderOrder"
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
    class PassphraseRequired : IncrementalSyncException("请先启用端到端加密并输入同步口令。")
    class DecryptionFailed : IncrementalSyncException("云端同步文件解密失败，请检查端到端同步口令是否正确。")
    class InvalidLocalState : IncrementalSyncException("本地同步记录或资料库读取失败，已停止同步以保护现有数据。")
    class SyncInProgress : IncrementalSyncException("正在同步，请稍后重试。")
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

open class IncrementalCloudSyncClient(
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

    open suspend fun probeHealth(serverBaseUrl: String): Boolean = withContext(Dispatchers.IO) {
        val url = buildEndpointUrl(serverBaseUrl, "v1/health")
        val req = Request.Builder().url(url).get().build()
        okHttp.newCall(req).execute().use { it.isSuccessful }
    }

    open suspend fun fetchStateFromServer(
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ): IncrementalSyncState? = withContext(Dispatchers.IO) {
        val raw = getFromServer(serverBaseUrl, "v1/sync/state", bearerToken) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    open suspend fun pushStateToServer(
        state: IncrementalSyncState,
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(state.sanitizedForUpload()), passphrase)
        putToServer(serverBaseUrl, "v1/sync/state", bearerToken, wire, ct)
    }

    open suspend fun fetchLivePlaybackFromServer(
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ): LivePlaybackHandoffState? = withContext(Dispatchers.IO) {
        val raw = getFromServer(serverBaseUrl, "v1/sync/playback", bearerToken) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    open suspend fun pushLivePlaybackToServer(
        playback: LivePlaybackHandoffState,
        serverBaseUrl: String,
        bearerToken: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(playback.sanitized()), passphrase)
        putToServer(serverBaseUrl, "v1/sync/playback", bearerToken, wire, ct)
    }

    // ---- WebDAV Zero-Server Transport ----

    open suspend fun fetchStateFromWebDav(
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ): IncrementalSyncState? = withContext(Dispatchers.IO) {
        val raw = getFromWebDav(baseUrl, WEBDAV_STATE_RELATIVE_PATH, username, password) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    open suspend fun pushStateToWebDav(
        state: IncrementalSyncState,
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ) = withContext(Dispatchers.IO) {
        val (wire, ct) = encodePayload(json.encodeToString(state.sanitizedForUpload()), passphrase)
        putToWebDav(baseUrl, WEBDAV_STATE_RELATIVE_PATH, username, password, wire, ct)
    }

    open suspend fun fetchLivePlaybackFromWebDav(
        baseUrl: String,
        username: String,
        password: String,
        passphrase: String? = null
    ): LivePlaybackHandoffState? = withContext(Dispatchers.IO) {
        val raw = getFromWebDav(baseUrl, WEBDAV_PLAYBACK_RELATIVE_PATH, username, password) ?: return@withContext null
        decodePayload(raw, passphrase) { json.decodeFromString(it) }
    }

    open suspend fun pushLivePlaybackToWebDav(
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
        val trimmed = passphrase?.trim().orEmpty()
        val jsonBytes = if (EncryptedBackupEngine.isEncryptedBackup(rawBytes)) {
            if (trimmed.isEmpty()) throw IncrementalSyncException.PassphraseRequired()
            try {
                EncryptedBackupEngine.decryptBytes(rawBytes, trimmed)
            } catch (_: BackupCryptoException.DecryptionFailed) {
                throw IncrementalSyncException.DecryptionFailed()
            } catch (_: Exception) {
                throw IncrementalSyncException.InvalidPayload()
            }
        } else {
            // Prevent silent E2EE downgrade attacks: reject plaintext payloads whenever a passphrase is active.
            if (trimmed.isNotEmpty()) {
                throw IncrementalSyncException.DecryptionFailed()
            }
            rawBytes
        }
        return runCatching { decoder(jsonBytes.toString(Charsets.UTF_8)) }
            .getOrElse { throw IncrementalSyncException.InvalidPayload() }
    }

    private fun readBoundedResponseBytes(resp: Response): ByteArray? {
        val body = resp.body ?: return null
        val declared = body.contentLength()
        if (declared > maxPayloadBytes.toLong()) {
            throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
        }
        val source = body.source()
        source.request(maxPayloadBytes.toLong() + 1L)
        if (source.buffer.size > maxPayloadBytes.toLong()) {
            throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
        }
        val bytes = source.readByteArray()
        if (bytes.size > maxPayloadBytes) {
            throw IncrementalSyncException.PayloadTooLarge(maxPayloadBytes)
        }
        return bytes.takeIf { it.isNotEmpty() }
    }

    private fun readBoundedErrorSnippet(resp: Response, maxChars: Int): String =
        runCatching { resp.peekBody(maxChars.toLong() * 4L).string().take(maxChars) }.getOrDefault("")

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
                throw IncrementalSyncException.HttpError(resp.code, readBoundedErrorSnippet(resp, 200))
            }
            return readBoundedResponseBytes(resp)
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
                throw IncrementalSyncException.HttpError(resp.code, readBoundedErrorSnippet(resp, 200))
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
            if (!resp.isSuccessful) throw IncrementalSyncException.HttpError(resp.code, readBoundedErrorSnippet(resp, 160))
            return readBoundedResponseBytes(resp)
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
            if (!resp.isSuccessful) throw IncrementalSyncException.HttpError(resp.code, readBoundedErrorSnippet(resp, 160))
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

// MARK: - Portable Folder & Persisted Envelope (aligned with iOS 2ccc048)

@Serializable
data class SyncedPlaylistFolder(
    val id: String,
    val name: String,
    val icon: String = "folder.fill",
    val accentHex: String = "#6366F1",
    val playlistIds: List<String> = emptyList(),
    val createdAt: String? = isoNowSeconds(),
    val createdAtMs: Long? = null
) {
    fun toPlaylistFolder(resolvedId: String = id, resolvedPlaylistIds: List<String> = playlistIds): PlaylistFolder =
        PlaylistFolder(
            id = resolvedId,
            name = name,
            accentHex = accentHex,
            playlistIds = resolvedPlaylistIds,
            createdAtMs = createdAtMs
                ?: createdAt?.let { runCatching { Instant.parse(it).toEpochMilli() }.getOrNull() }
                ?: System.currentTimeMillis()
        )
}

@Serializable
data class PersistedSyncEnvelope(
    val state: IncrementalSyncState,
    val playlistIdMap: Map<String, String> = emptyMap(),
    val folderIdMap: Map<String, String> = emptyMap()
)

data class AppliedSyncCollections(
    val activeFavorites: List<Track>,
    val deletedFavoriteKeys: Set<String>,
    val activePlaylists: List<UserPlaylist>,
    val deletedPlaylistIds: Set<String>,
    val folders: List<PlaylistFolder>,
    val lyricOffsets: Map<String, Double>,
    val customThemeShareCode: String?
)

// MARK: - Persistent Local CRDT Store

class IncrementalCloudSyncStore(
    storageDir: File,
    private val client: IncrementalCloudSyncClient = IncrementalCloudSyncClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val compactJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val credentialVault = CredentialVault(storageDir)
    private val configFile = File(storageDir, "cloud_sync_config.json")
    private val stateFile = File(storageDir, "cloud_sync_crdt_state.json")

    private val syncInProgressFlag = AtomicBoolean(false)
    private val stateMutex = Mutex()
    private val stateLock = Any()
    private var _envelopeUnreadable: Boolean = false
    val envelopeUnreadable: Boolean get() = _envelopeUnreadable

    private val playlistIdMap = linkedMapOf<String, String>() // crdtPlaylistId -> localPlaylistId
    private val folderIdMap = linkedMapOf<String, String>()   // crdtFolderId -> localFolderId

    private val _config = MutableStateFlow(CloudSyncConfig())
    val config: StateFlow<CloudSyncConfig> = _config.asStateFlow()

    private val _state = MutableStateFlow(
        IncrementalSyncState(deviceId = _config.value.deviceId, deviceName = _config.value.deviceName)
    )
    val state: StateFlow<IncrementalSyncState> = _state.asStateFlow()

    private val _lastRemotePlayback = MutableStateFlow<LivePlaybackHandoffState?>(null)
    val lastRemotePlayback: StateFlow<LivePlaybackHandoffState?> = _lastRemotePlayback.asStateFlow()

    private val _isSyncing = MutableStateFlow(false)
    val isSyncing: StateFlow<Boolean> = _isSyncing.asStateFlow()

    private val _lastError = MutableStateFlow<String?>(null)
    val lastError: StateFlow<String?> = _lastError.asStateFlow()

    val playlistIdMapSnapshot: Map<String, String> get() = synchronized(stateLock) { playlistIdMap.toMap() }
    val folderIdMapSnapshot: Map<String, String> get() = synchronized(stateLock) { folderIdMap.toMap() }

    init {
        storageDir.mkdirs()
        if (configFile.exists()) {
            runCatching {
                val rawCfg = json.decodeFromString<CloudSyncConfig>(configFile.readText(Charsets.UTF_8))
                val needsMigration = listOf(rawCfg.bearerToken, rawCfg.webDavPassword, rawCfg.e2eePassphrase)
                    .any { it.isNotEmpty() && !credentialVault.isEncrypted(it) }
                val decrypted = rawCfg.copy(
                    bearerToken = credentialVault.decryptSecret(rawCfg.bearerToken),
                    webDavPassword = credentialVault.decryptSecret(rawCfg.webDavPassword),
                    e2eePassphrase = credentialVault.decryptSecret(rawCfg.e2eePassphrase)
                )
                _config.value = decrypted
                if (needsMigration) {
                    persistConfigEncrypted(decrypted)
                }
            }
        }
        loadEnvelope()
    }

    fun updateConfig(updated: CloudSyncConfig) {
        _config.value = updated
        runCatching { persistConfigEncrypted(updated) }
            .onFailure { _lastError.value = it.message }
    }

    private fun persistConfigEncrypted(plain: CloudSyncConfig) {
        val encrypted = plain.copy(
            bearerToken = credentialVault.encryptSecret(plain.bearerToken),
            webDavPassword = credentialVault.encryptSecret(plain.webDavPassword),
            e2eePassphrase = credentialVault.encryptSecret(plain.e2eePassphrase)
        )
        CredentialVault.writeAtomicOwnerOnlyText(configFile, json.encodeToString(encrypted))
    }

    /**
     * Seeds legacy canonical->local ID mappings (e.g. from older releases or migration tests).
     */
    fun seedAliasMaps(
        playlistAliases: Map<String, String> = emptyMap(),
        folderAliases: Map<String, String> = emptyMap()
    ) = synchronized(stateLock) {
        playlistIdMap.clear()
        playlistIdMap.putAll(playlistAliases)
        folderIdMap.clear()
        folderIdMap.putAll(folderAliases)
        persistEnvelopeSafe()
    }

    fun canonicalPlaylistId(localId: String): String = synchronized(stateLock) {
        canonicalPlaylistIdLocked(localId)
    }

    private fun canonicalPlaylistIdLocked(localId: String): String {
        if (_state.value.playlists.containsKey(localId)) return localId
        return playlistIdMap.entries
            .filter { it.value == localId }
            .minOfOrNull { it.key }
            ?: localId
    }

    fun canonicalFolderId(localId: String): String = synchronized(stateLock) {
        canonicalFolderIdLocked(localId)
    }

    private fun canonicalFolderIdLocked(localId: String): String {
        val directKey = IncrementalSyncSettingKey.playlistFolder(localId)
        if (_state.value.settings.containsKey(directKey)) return localId
        return folderIdMap.entries
            .filter { it.value == localId }
            .minOfOrNull { it.key }
            ?: localId
    }

    private fun portableFolderLocked(folder: PlaylistFolder, canonicalId: String): SyncedPlaylistFolder =
        SyncedPlaylistFolder(
            id = canonicalId,
            name = folder.name,
            icon = "folder.fill",
            accentHex = folder.accentHex,
            playlistIds = folder.playlistIds.map { canonicalPlaylistIdLocked(it) },
            createdAt = Instant.ofEpochMilli(folder.createdAtMs).truncatedTo(ChronoUnit.SECONDS).toString(),
            createdAtMs = null
        )

    private fun encodePortableFolder(folder: SyncedPlaylistFolder): String {
        // Emit iOS-compatible PlaylistFolder JSON (omitting null createdAtMs)
        val obj = buildJsonObject {
            put("id", folder.id)
            put("name", folder.name)
            put("icon", folder.icon)
            put("accentHex", folder.accentHex)
            put("playlistIds", compactJson.parseToJsonElement(compactJson.encodeToString(folder.playlistIds)))
            put("createdAt", folder.createdAt ?: isoNowSeconds())
        }
        return obj.toString()
    }

    fun recordFavorite(track: Track, isFavorite: Boolean) {
        synchronized(stateLock) {
            if (_envelopeUnreadable) {
                _lastError.value = IncrementalSyncException.InvalidLocalState().message
                return
            }
            val now = isoNowSeconds()
            val cfg = _config.value
            val entry = LwwFavoriteEntry(
                trackKey = track.stableKey,
                track = if (isFavorite) track.copy(rawPayloadJson = null) else null,
                isDeleted = !isFavorite,
                updatedAt = now,
                updatedByDeviceId = cfg.deviceId
            )
            _state.value = _state.value.copy(
                favorites = _state.value.favorites + (track.stableKey to entry),
                lastSyncedAt = now
            )
            persistEnvelopeSafe()
        }
    }

    fun recordPlaylist(playlistId: String, name: String, tracks: List<Track>, isDeleted: Boolean = false) {
        synchronized(stateLock) {
            if (_envelopeUnreadable) {
                _lastError.value = IncrementalSyncException.InvalidLocalState().message
                return
            }
            val now = isoNowSeconds()
            val cfg = _config.value
            val canonicalId = canonicalPlaylistIdLocked(playlistId)
            val entry = LwwPlaylistEntry(
                playlistId = canonicalId,
                name = name,
                tracks = if (isDeleted) emptyList() else tracks.map { it.copy(rawPayloadJson = null) },
                isDeleted = isDeleted,
                updatedAt = now,
                updatedByDeviceId = cfg.deviceId
            )
            _state.value = _state.value.copy(
                playlists = _state.value.playlists + (canonicalId to entry),
                lastSyncedAt = now
            )
            persistEnvelopeSafe()
        }
    }

    fun recordFolder(folder: PlaylistFolder, isDeleted: Boolean = false) {
        synchronized(stateLock) {
            if (_envelopeUnreadable) {
                _lastError.value = IncrementalSyncException.InvalidLocalState().message
                return
            }
            val now = isoNowSeconds()
            val cfg = _config.value
            val canonicalId = canonicalFolderIdLocked(folder.id)
            val key = IncrementalSyncSettingKey.playlistFolder(canonicalId)
            val entry = if (isDeleted) {
                LwwKeyValueEntry(
                    key = key,
                    value = null,
                    isDeleted = true,
                    updatedAt = now,
                    updatedByDeviceId = cfg.deviceId
                )
            } else {
                val portable = portableFolderLocked(folder, canonicalId)
                LwwKeyValueEntry(
                    key = key,
                    value = encodePortableFolder(portable),
                    isDeleted = false,
                    updatedAt = now,
                    updatedByDeviceId = cfg.deviceId
                )
            }
            _state.value = _state.value.copy(
                settings = _state.value.settings + (key to entry),
                lastSyncedAt = now
            )
            persistEnvelopeSafe()
        }
    }

    fun recordFolderOrder(orderedLocalFolderIds: List<String>, now: String = isoNowSeconds()) {
        synchronized(stateLock) {
            if (_envelopeUnreadable) {
                _lastError.value = IncrementalSyncException.InvalidLocalState().message
                return
            }
            val canonicalOrder = orderedLocalFolderIds.map { canonicalFolderIdLocked(it) }
            val encoded = compactJson.encodeToString(canonicalOrder)
            val key = IncrementalSyncSettingKey.FOLDER_ORDER
            val existing = _state.value.settings[key]
            if (canonicalOrder.isEmpty() && existing == null) return
            if (existing != null && !existing.isDeleted && existing.value == encoded) return
            val cfg = _config.value
            val entry = LwwKeyValueEntry(
                key = key,
                value = encoded,
                isDeleted = false,
                updatedAt = now,
                updatedByDeviceId = cfg.deviceId
            )
            _state.value = _state.value.copy(
                settings = _state.value.settings + (key to entry),
                lastSyncedAt = now
            )
            persistEnvelopeSafe()
        }
    }

    fun recordSetting(key: String, value: String?, isDeleted: Boolean = false) {
        synchronized(stateLock) {
            if (_envelopeUnreadable) {
                _lastError.value = IncrementalSyncException.InvalidLocalState().message
                return
            }
            val now = isoNowSeconds()
            val cfg = _config.value
            val entry = LwwKeyValueEntry(
                key = key,
                value = if (isDeleted) null else value,
                isDeleted = isDeleted,
                updatedAt = now,
                updatedByDeviceId = cfg.deviceId
            )
            _state.value = _state.value.copy(
                settings = _state.value.settings + (key to entry),
                lastSyncedAt = now
            )
            persistEnvelopeSafe()
        }
    }

    /**
     * Captures local favorites, playlists (preserving canonical IDs, alias deduplication, and
     * deterministic track order), and playlist folders + `FOLDER_ORDER` into the CRDT log.
     */
    fun captureSnapshot(
        favorites: List<Track>? = null,
        playlists: List<UserPlaylist>? = null,
        folders: List<PlaylistFolder>? = null,
        now: String = isoNowSeconds()
    ): Boolean = synchronized(stateLock) {
        captureSnapshotLocked(favorites, playlists, folders, now)
    }

    private fun captureSnapshotLocked(
        favorites: List<Track>? = null,
        playlists: List<UserPlaylist>? = null,
        folders: List<PlaylistFolder>? = null,
        now: String = isoNowSeconds()
    ): Boolean {
        if (_envelopeUnreadable) throw IncrementalSyncException.InvalidLocalState()
        val cfg = _config.value
        val current = _state.value
        val nextFavorites = current.favorites.toMutableMap()
        val nextPlaylists = current.playlists.toMutableMap()
        val nextSettings = current.settings.toMutableMap()
        var mutated = false

        if (favorites != null) {
            val seenFavKeys = linkedSetOf<String>()
            for (track in favorites) {
                val key = track.stableKey
                seenFavKeys.add(key)
                val existing = nextFavorites[key]
                val sanitized = track.copy(rawPayloadJson = null)
                if (existing == null || existing.isDeleted || existing.track != sanitized) {
                    nextFavorites[key] = LwwFavoriteEntry(
                        trackKey = key,
                        track = sanitized,
                        isDeleted = false,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }
            for ((key, existing) in nextFavorites.toMap()) {
                if (!existing.isDeleted && key !in seenFavKeys) {
                    nextFavorites[key] = LwwFavoriteEntry(
                        trackKey = key,
                        track = null,
                        isDeleted = true,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }
        }

        if (playlists != null) {
            // Preserve stable identity when old releases mapped multiple remote IDs to the same local row.
            val seenCanonicalPlaylistIds = linkedSetOf<String>()
            val aliases = playlistIdMap.keys.groupBy { playlistIdMap[it] ?: it }
            for ((localId, keys) in aliases) {
                if (keys.size > 1 || nextPlaylists.containsKey(localId)) {
                    val owner = if (nextPlaylists.containsKey(localId)) localId else keys.sorted().first()
                    for (key in keys) {
                        if (key != owner) seenCanonicalPlaylistIds.add(key)
                    }
                }
            }
            for (record in playlists) {
                val canonicalId = canonicalPlaylistIdLocked(record.id)
                seenCanonicalPlaylistIds.add(canonicalId)
                val sanitizedTracks = record.tracks.map { it.copy(rawPayloadJson = null) }
                val existing = nextPlaylists[canonicalId]
                val existingKeys = existing?.tracks?.map { it.stableKey }
                val desiredKeys = sanitizedTracks.map { it.stableKey }
                if (existing == null || existing.isDeleted || existing.name != record.name || existingKeys != desiredKeys) {
                    nextPlaylists[canonicalId] = LwwPlaylistEntry(
                        playlistId = canonicalId,
                        name = record.name,
                        tracks = sanitizedTracks,
                        isDeleted = false,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }
            for ((canonicalId, existing) in nextPlaylists.toMap()) {
                if (!existing.isDeleted && canonicalId !in seenCanonicalPlaylistIds) {
                    nextPlaylists[canonicalId] = LwwPlaylistEntry(
                        playlistId = canonicalId,
                        name = existing.name,
                        tracks = emptyList(),
                        isDeleted = true,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }
        }

        if (folders != null) {
            val seenFolderKeys = linkedSetOf<String>()
            for (folder in folders) {
                val canonicalId = canonicalFolderIdLocked(folder.id)
                val key = IncrementalSyncSettingKey.playlistFolder(canonicalId)
                seenFolderKeys.add(key)
                val portable = portableFolderLocked(folder, canonicalId)
                val previous = nextSettings[key]
                val unchanged = if (previous != null && !previous.isDeleted && previous.value != null) {
                    val saved = runCatching { json.decodeFromString<SyncedPlaylistFolder>(previous.value) }.getOrNull()
                    saved != null &&
                        saved.id == portable.id &&
                        saved.playlistIds == portable.playlistIds &&
                        saved.name == portable.name &&
                        saved.icon == portable.icon &&
                        saved.accentHex == portable.accentHex
                } else {
                    false
                }
                if (unchanged) continue
                val encoded = encodePortableFolder(portable)
                if (previous == null || previous.isDeleted || previous.value != encoded) {
                    nextSettings[key] = LwwKeyValueEntry(
                        key = key,
                        value = encoded,
                        isDeleted = false,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }

            val order = folders.map { canonicalFolderIdLocked(it.id) }
            val orderKey = IncrementalSyncSettingKey.FOLDER_ORDER
            if (order.isNotEmpty() || nextSettings.containsKey(orderKey)) {
                val encodedOrder = compactJson.encodeToString(order)
                val existingOrder = nextSettings[orderKey]
                if (existingOrder == null || existingOrder.isDeleted || existingOrder.value != encodedOrder) {
                    nextSettings[orderKey] = LwwKeyValueEntry(
                        key = orderKey,
                        value = encodedOrder,
                        isDeleted = false,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }

            for ((key, existing) in nextSettings.toMap()) {
                if (key.startsWith(IncrementalSyncSettingKey.PLAYLIST_FOLDER_PREFIX) &&
                    !existing.isDeleted &&
                    key !in seenFolderKeys
                ) {
                    nextSettings[key] = LwwKeyValueEntry(
                        key = key,
                        value = null,
                        isDeleted = true,
                        updatedAt = now,
                        updatedByDeviceId = cfg.deviceId
                    )
                    mutated = true
                }
            }
        }

        if (mutated) {
            _state.value = current.copy(
                favorites = nextFavorites,
                playlists = nextPlaylists,
                settings = nextSettings
            )
            writeEnvelope()
        }
        return mutated
    }

    private data class StagedAppliedState(
        val applied: AppliedSyncCollections,
        val nextPlaylistIdMap: Map<String, String>,
        val nextFolderIdMap: Map<String, String>
    )

    private fun stageAppliedMergedStateLocked(
        mergedState: IncrementalSyncState,
        existingFolders: List<PlaylistFolder> = emptyList()
    ): StagedAppliedState {
        // 1. Preserve valid non-colliding aliases from older releases; new imports use canonical IDs directly.
        val mappedPlaylistIds = linkedMapOf<String, String>()
        val occupied = mergedState.playlists.keys.toMutableSet()
        for (key in playlistIdMap.keys.sorted()) {
            val localId = playlistIdMap[key] ?: continue
            if (mergedState.playlists[key]?.isDeleted == false && occupied.add(localId)) {
                mappedPlaylistIds[key] = localId
            }
        }

        // 2. Favorites (deterministic order by trackKey)
        val activeFavorites = mutableListOf<Track>()
        val deletedFavoriteKeys = linkedSetOf<String>()
        for (key in mergedState.favorites.keys.sorted()) {
            val entry = mergedState.favorites[key] ?: continue
            if (entry.isDeleted) {
                deletedFavoriteKeys.add(key)
            } else if (entry.track != null) {
                activeFavorites.add(entry.track.copy(rawPayloadJson = null))
            }
        }

        // 3. Playlists (deterministic order by canonical ID, preserving exact track ordering)
        val activePlaylists = mutableListOf<UserPlaylist>()
        val deletedPlaylistIds = linkedSetOf<String>()
        for (canonicalId in mergedState.playlists.keys.sorted()) {
            val entry = mergedState.playlists[canonicalId] ?: continue
            if (entry.isDeleted) {
                val targetLocalId = playlistIdMap[canonicalId]
                    ?.takeIf { occupied.add(it) }
                    ?: canonicalId
                deletedPlaylistIds.add(targetLocalId)
            } else {
                val resolvedId = mappedPlaylistIds[canonicalId] ?: canonicalId
                activePlaylists.add(
                    UserPlaylist(
                        id = resolvedId,
                        name = entry.name,
                        tracks = entry.tracks.map { it.copy(rawPayloadJson = null) }
                    )
                )
            }
        }

        // 4. Playlist folders: resolve competing playlist memberships newest-first, then sort by FOLDER_ORDER.
        val prefix = IncrementalSyncSettingKey.PLAYLIST_FOLDER_PREFIX
        val folderEntries = mergedState.settings.entries
            .filter { it.key.startsWith(prefix) }
            .sortedWith(
                compareByDescending<Map.Entry<String, LwwKeyValueEntry>> {
                    IncrementalSyncMerger.parseInstant(it.value.updatedAt)
                }.thenBy { it.key }
            )

        val folders = existingFolders.toMutableList()
        val claimedPlaylists = linkedSetOf<String>()
        val nextFolderMap = LinkedHashMap(folderIdMap)

        for ((key, entry) in folderEntries) {
            val canonicalFolderId = key.removePrefix(prefix)
            if (canonicalFolderId.isEmpty()) throw IncrementalSyncException.InvalidPayload()
            val localFolderId = folderIdMap[canonicalFolderId] ?: canonicalFolderId
            if (entry.isDeleted) {
                folders.removeAll { it.id == localFolderId }
                nextFolderMap.remove(canonicalFolderId)
                continue
            }
            val rawValue = entry.value ?: throw IncrementalSyncException.InvalidPayload()
            val decodedFolder = runCatching { json.decodeFromString<SyncedPlaylistFolder>(rawValue) }
                .getOrElse { throw IncrementalSyncException.InvalidPayload() }
            val resolvedMemberIds = decodedFolder.playlistIds
                .filter { pid -> mergedState.playlists[pid]?.isDeleted != true }
                .map { pid -> mappedPlaylistIds[pid] ?: pid }
                .filter { resolvedPid -> claimedPlaylists.add(resolvedPid) }

            val nextFolder = decodedFolder.toPlaylistFolder(
                resolvedId = localFolderId,
                resolvedPlaylistIds = resolvedMemberIds
            )
            val idx = folders.indexOfFirst { it.id == localFolderId }
            if (idx >= 0) folders[idx] = nextFolder else folders.add(nextFolder)
        }

        val orderEntry = mergedState.settings[IncrementalSyncSettingKey.FOLDER_ORDER]
        if (orderEntry != null && !orderEntry.isDeleted && orderEntry.value != null) {
            val rawOrder = runCatching { json.decodeFromString<List<String>>(orderEntry.value) }
                .getOrElse { throw IncrementalSyncException.InvalidPayload() }
            val localOrder = rawOrder.map { nextFolderMap[it] ?: it }
            val ranks = linkedMapOf<String, Int>()
            localOrder.forEachIndexed { idx, id ->
                if (!ranks.containsKey(id)) ranks[id] = idx
            }
            folders.sortWith(compareBy<PlaylistFolder> { ranks[it.id] ?: Int.MAX_VALUE }.thenBy { it.id })
        }

        // 5. Lyric offsets & custom theme
        val lyricOffsets = linkedMapOf<String, Double>()
        for ((key, entry) in mergedState.settings) {
            if (!entry.isDeleted && key.startsWith(IncrementalSyncSettingKey.LYRIC_OFFSET_PREFIX)) {
                val trackKey = key.removePrefix(IncrementalSyncSettingKey.LYRIC_OFFSET_PREFIX)
                val offset = entry.value?.toDoubleOrNull()
                if (trackKey.isNotEmpty() && offset != null && offset.isFinite()) {
                    lyricOffsets[trackKey] = offset
                }
            }
        }
        val themeCode = mergedState.settings[IncrementalSyncSettingKey.CUSTOM_THEME_SHARE_CODE]
            ?.takeIf { !it.isDeleted }
            ?.value

        return StagedAppliedState(
            applied = AppliedSyncCollections(
                activeFavorites = activeFavorites,
                deletedFavoriteKeys = deletedFavoriteKeys,
                activePlaylists = activePlaylists,
                deletedPlaylistIds = deletedPlaylistIds,
                folders = folders,
                lyricOffsets = lyricOffsets,
                customThemeShareCode = themeCode
            ),
            nextPlaylistIdMap = mappedPlaylistIds,
            nextFolderIdMap = nextFolderMap
        )
    }

    /**
     * Resolves merged CRDT state into deterministic local collections:
     * - Preserves non-colliding canonical playlist aliases and deterministic track ordering
     * - Resolves competing playlist folder memberships newest-first (exclusive membership)
     * - Applies `FOLDER_ORDER` (`playlistFolderOrder`) with deterministic tie-breaking
     */
    fun applyMergedState(
        mergedState: IncrementalSyncState,
        existingFolders: List<PlaylistFolder> = emptyList()
    ): AppliedSyncCollections = synchronized(stateLock) {
        val staged = stageAppliedMergedStateLocked(mergedState, existingFolders)
        playlistIdMap.clear()
        playlistIdMap.putAll(staged.nextPlaylistIdMap)
        folderIdMap.clear()
        folderIdMap.putAll(staged.nextFolderIdMap)
        staged.applied
    }

    suspend fun syncNow(
        localFavorites: List<Track>? = null,
        localPlaylists: List<UserPlaylist>? = null,
        localFolders: List<PlaylistFolder>? = null,
        onApplyCollections: (suspend (AppliedSyncCollections) -> Unit)? = null,
        now: String = isoNowSeconds(),
        localFavoritesProvider: (() -> List<Track>?)? = null,
        localPlaylistsProvider: (() -> List<UserPlaylist>?)? = null,
        localFoldersProvider: (() -> List<PlaylistFolder>?)? = null
    ): IncrementalSyncMergeResult {
        if (!syncInProgressFlag.compareAndSet(false, true)) {
            throw IncrementalSyncException.SyncInProgress()
        }
        _isSyncing.value = true
        _lastError.value = null
        try {
            val (cfg, pass) = stateMutex.withLock {
                synchronized(stateLock) {
                    if (_envelopeUnreadable) {
                        throw IncrementalSyncException.InvalidLocalState()
                    }
                    writeEnvelope()
                    val currentCfg = _config.value
                    currentCfg to effectivePassphrase(currentCfg)
                }
            }

            val remote = when (cfg.transportMode) {
                SyncTransportMode.CUSTOM_SERVER ->
                    client.fetchStateFromServer(cfg.serverBaseUrl, cfg.bearerToken, pass)
                SyncTransportMode.WEBDAV ->
                    client.fetchStateFromWebDav(cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
            }

            // Capture local changes AFTER network GET under lock so edits during a slow fetch are not overwritten.
            val (result, updatedState, staged) = stateMutex.withLock {
                synchronized(stateLock) {
                    val resolvedFavorites = localFavoritesProvider?.invoke() ?: localFavorites
                    val resolvedPlaylists = localPlaylistsProvider?.invoke() ?: localPlaylists
                    val resolvedFolders = localFoldersProvider?.invoke() ?: localFolders

                    if (resolvedFavorites != null || resolvedPlaylists != null || resolvedFolders != null) {
                        captureSnapshotLocked(
                            favorites = resolvedFavorites,
                            playlists = resolvedPlaylists,
                            folders = resolvedFolders,
                            now = now
                        )
                    }

                    val mergeResult = if (remote != null) {
                        IncrementalSyncMerger.merge(_state.value, remote)
                    } else {
                        IncrementalSyncMergeResult(_state.value, 0, 0, 0, 0, null)
                    }

                    val nextState = mergeResult.merged.copy(
                        lastSyncedAt = now,
                        deviceId = cfg.deviceId,
                        deviceName = cfg.deviceName
                    )

                    // Stage alias map updates without committing until onApplyCollections succeeds.
                    val stagedApply = stageAppliedMergedStateLocked(
                        mergedState = nextState,
                        existingFolders = resolvedFolders.orEmpty()
                    )
                    Triple(mergeResult, nextState, stagedApply)
                }
            }

            onApplyCollections?.invoke(staged.applied)

            // Only commit playlistIdMap/folderIdMap & applied baseline AFTER onApplyCollections succeeds.
            val previousSync = stateMutex.withLock {
                synchronized(stateLock) {
                    playlistIdMap.clear()
                    playlistIdMap.putAll(staged.nextPlaylistIdMap)
                    folderIdMap.clear()
                    folderIdMap.putAll(staged.nextFolderIdMap)
                    val prev = _state.value.lastSyncedAt
                    _state.value = updatedState.copy(lastSyncedAt = prev)
                    writeEnvelope()
                    prev
                }
            }

            when (cfg.transportMode) {
                SyncTransportMode.CUSTOM_SERVER ->
                    client.pushStateToServer(updatedState, cfg.serverBaseUrl, cfg.bearerToken, pass)
                SyncTransportMode.WEBDAV ->
                    client.pushStateToWebDav(updatedState, cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
            }

            stateMutex.withLock {
                synchronized(stateLock) {
                    _state.value = updatedState
                    try {
                        writeEnvelope()
                    } catch (err: Throwable) {
                        _state.value = updatedState.copy(lastSyncedAt = previousSync)
                        throw err
                    }
                }
            }

            result.remotePlaybackAvailable?.let { _lastRemotePlayback.value = it }
            return result.copy(merged = updatedState)
        } catch (err: Throwable) {
            _lastError.value = err.message
            throw err
        } finally {
            _isSyncing.value = false
            syncInProgressFlag.set(false)
        }
    }

    suspend fun pushLivePlayback(track: Track, positionSeconds: Double, isPlaying: Boolean) {
        val (cfg, pass, pb) = stateMutex.withLock {
            synchronized(stateLock) {
                if (_envelopeUnreadable) throw IncrementalSyncException.InvalidLocalState()
                val currentCfg = _config.value
                val currentPass = effectivePassphrase(currentCfg)
                val handoff = LivePlaybackHandoffState(
                    deviceId = currentCfg.deviceId,
                    deviceName = currentCfg.deviceName,
                    track = track,
                    positionSeconds = positionSeconds,
                    isPlaying = isPlaying,
                    updatedAt = isoNowSeconds()
                )
                Triple(currentCfg, currentPass, handoff)
            }
        }
        when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.pushLivePlaybackToServer(pb, cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.pushLivePlaybackToWebDav(pb, cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }
        stateMutex.withLock {
            synchronized(stateLock) {
                _state.value = _state.value.copy(livePlayback = pb)
                writeEnvelope()
            }
        }
    }

    suspend fun pullLivePlayback(): LivePlaybackHandoffState? {
        val cfg = _config.value
        val pass = effectivePassphrase(cfg)
        val remote = when (cfg.transportMode) {
            SyncTransportMode.CUSTOM_SERVER ->
                client.fetchLivePlaybackFromServer(cfg.serverBaseUrl, cfg.bearerToken, pass)
            SyncTransportMode.WEBDAV ->
                client.fetchLivePlaybackFromWebDav(cfg.webDavBaseUrl, cfg.webDavUsername, cfg.webDavPassword, pass)
        }
        if (remote != null) _lastRemotePlayback.value = remote
        return remote
    }

    private fun effectivePassphrase(cfg: CloudSyncConfig): String? {
        if (!cfg.e2eeEnabled) return null
        val pass = cfg.e2eePassphrase.trim()
        if (pass.isEmpty()) throw IncrementalSyncException.PassphraseRequired()
        return pass
    }

    private fun loadEnvelope() {
        if (!stateFile.exists()) {
            _state.value = IncrementalSyncState(
                deviceId = _config.value.deviceId,
                deviceName = _config.value.deviceName
            )
            return
        }
        val raw = runCatching { stateFile.readText(Charsets.UTF_8) }.getOrNull()
        if (raw.isNullOrBlank()) {
            markEnvelopeUnreadable()
            return
        }
        val parsedRoot = runCatching { json.parseToJsonElement(raw).jsonObject }.getOrNull()
        if (parsedRoot == null) {
            markEnvelopeUnreadable()
            return
        }
        val restoredEnvelope = if (parsedRoot.containsKey("state")) {
            runCatching { json.decodeFromString<PersistedSyncEnvelope>(raw) }.getOrNull()
        } else {
            runCatching {
                val legacyState = json.decodeFromString<IncrementalSyncState>(raw)
                PersistedSyncEnvelope(state = legacyState)
            }.getOrNull()
        }
        if (restoredEnvelope == null) {
            markEnvelopeUnreadable()
            return
        }
        _state.value = restoredEnvelope.state.copy(
            deviceId = _config.value.deviceId,
            deviceName = _config.value.deviceName
        )
        playlistIdMap.clear()
        playlistIdMap.putAll(restoredEnvelope.playlistIdMap)
        folderIdMap.clear()
        folderIdMap.putAll(restoredEnvelope.folderIdMap)
    }

    private fun markEnvelopeUnreadable() {
        _envelopeUnreadable = true
        _lastError.value = IncrementalSyncException.InvalidLocalState().message
    }

    private fun persistEnvelopeSafe() {
        runCatching { writeEnvelope() }
            .onFailure { _lastError.value = it.message }
    }

    private fun writeEnvelope() {
        if (_envelopeUnreadable) {
            throw IncrementalSyncException.InvalidLocalState()
        }
        val envelope = PersistedSyncEnvelope(
            state = _state.value,
            playlistIdMap = playlistIdMap.toMap(),
            folderIdMap = folderIdMap.toMap()
        )
        writeAtomicText(stateFile, json.encodeToString(envelope))
    }

    private fun writeAtomicText(file: File, content: String) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(content, Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(content, Charsets.UTF_8)
            tmp.delete()
        }
    }
}
