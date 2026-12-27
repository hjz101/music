package com.hjz101.music.remote

import com.hjz101.music.model.AudioQuality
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
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.util.UUID

// MARK: - Transcode Policy Models (aligned with iOS RemoteTranscodeAndSyncService.swift)

@Serializable
enum class RemoteAudioCodec(
    val displayName: String,
    val shortLabel: String,
    val subsonicFormat: String?,
    val jellyfinAudioCodec: String?,
    val jellyfinTranscodingContainer: String?,
    val plexAudioCodec: String?
) {
    ORIGINAL("原始音质（直出）", "原码率", null, null, null, null),
    OPUS("Opus（省流量高音质）", "Opus", "opus", "opus", "ogg", "opus"),
    AAC("AAC（全平台兼容）", "AAC", "aac", "aac", "aac", "aac"),
    MP3("MP3（最高兼容性）", "MP3", "mp3", "mp3", "mp3", "mp3")
}

data class RemoteTranscodeSetting(
    val codec: RemoteAudioCodec,
    val bitrateKbps: Int
) {
    val clampedBitrateKbps: Int = bitrateKbps.coerceIn(64, 320)

    val mappedAudioQuality: AudioQuality
        get() = when (codec) {
            RemoteAudioCodec.ORIGINAL -> AudioQuality.FLAC
            RemoteAudioCodec.OPUS, RemoteAudioCodec.AAC, RemoteAudioCodec.MP3 ->
                if (clampedBitrateKbps <= 160) AudioQuality.Q128K else AudioQuality.Q320K
        }
}

@Serializable
data class RemoteTranscodePolicy(
    val enabled: Boolean = false,
    val wifiCodec: RemoteAudioCodec = RemoteAudioCodec.ORIGINAL,
    val wifiBitrateKbps: Int = 320,
    val cellularCodec: RemoteAudioCodec = RemoteAudioCodec.AAC,
    val cellularBitrateKbps: Int = 160
) {
    fun effectiveSetting(isCellular: Boolean): RemoteTranscodeSetting? {
        if (!enabled) return null
        val codec = if (isCellular) cellularCodec else wifiCodec
        if (codec == RemoteAudioCodec.ORIGINAL) return null
        val bitrate = (if (isCellular) cellularBitrateKbps else wifiBitrateKbps).coerceIn(64, 320)
        return RemoteTranscodeSetting(codec = codec, bitrateKbps = bitrate)
    }

    companion object {
        val AVAILABLE_BITRATES_KBPS = listOf(96, 128, 160, 192, 256, 320)
    }
}

class RemoteTranscodePolicyStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "remote_transcode_policy.json")

    private val _policy = MutableStateFlow(RemoteTranscodePolicy())
    val policy: StateFlow<RemoteTranscodePolicy> = _policy.asStateFlow()

    private val _isCellular = MutableStateFlow(false)
    val isCellular: StateFlow<Boolean> = _isCellular.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching { _policy.value = json.decodeFromString(file.readText()) }
        }
    }

    fun updatePolicy(updated: RemoteTranscodePolicy) {
        val sanitized = updated.copy(
            wifiBitrateKbps = updated.wifiBitrateKbps.coerceIn(64, 320),
            cellularBitrateKbps = updated.cellularBitrateKbps.coerceIn(64, 320)
        )
        _policy.value = sanitized
        persist(sanitized)
    }

    fun updateNetworkState(isCellular: Boolean) {
        _isCellular.value = isCellular
    }

    fun resetToDefault() = updatePolicy(RemoteTranscodePolicy())

    fun activeTranscodeSetting(isCellularOverride: Boolean? = null): RemoteTranscodeSetting? =
        _policy.value.effectiveSetting(isCellular = isCellularOverride ?: _isCellular.value)

    private fun persist(policy: RemoteTranscodePolicy) {
        runCatching {
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(policy))
            if (!tmp.renameTo(file)) {
                file.writeText(tmp.readText())
                tmp.delete()
            }
        }
    }
}

// MARK: - Transcode URL Builder (Subsonic / Jellyfin / Plex)

object RemoteTranscodeUrlBuilder {
    fun subsonicTranscodeQueryParams(codec: RemoteAudioCodec, bitrateKbps: Int): List<Pair<String, String>> {
        val format = codec.subsonicFormat ?: return emptyList()
        val clamped = bitrateKbps.coerceIn(64, 320)
        return listOf("format" to format, "maxBitRate" to clamped.toString())
    }

    fun buildSubsonicStreamUrl(
        baseUrl: String,
        authQueryParams: List<Pair<String, String>>,
        songId: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ): String {
        val normalized = validateHttpBaseUrl(baseUrl)
        val params = buildList {
            addAll(authQueryParams)
            add("id" to songId)
            addAll(subsonicTranscodeQueryParams(codec, bitrateKbps))
        }
        return "$normalized/rest/stream.view?${encodeQuery(params)}"
    }

    fun buildJellyfinUniversalUrl(
        baseUrl: String,
        itemId: String,
        userId: String?,
        token: String,
        deviceId: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ): String {
        val normalized = validateHttpBaseUrl(baseUrl)
        val cleanId = encPathSegment(itemId)
        return if (codec == RemoteAudioCodec.ORIGINAL) {
            val params = listOf("static" to "true", "api_key" to token)
            "$normalized/Audio/$cleanId/stream?${encodeQuery(params)}"
        } else {
            val clamped = bitrateKbps.coerceIn(64, 320)
            val params = buildList {
                userId?.trim()?.takeIf { it.isNotEmpty() }?.let { add("userId" to it) }
                add("deviceId" to deviceId)
                add("container" to "opus,aac,mp3,flac,m4a,ogg")
                codec.jellyfinAudioCodec?.let { add("audioCodec" to it) }
                codec.jellyfinTranscodingContainer?.let { add("transcodingContainer" to it) }
                add("maxStreamingBitrate" to (clamped * 1000).toString())
                add("transcodingProtocol" to "http")
                add("api_key" to token)
            }
            "$normalized/Audio/$cleanId/universal?${encodeQuery(params)}"
        }
    }

    fun buildPlexTranscodeUrl(
        baseUrl: String,
        ratingKey: String,
        partKey: String?,
        token: String,
        clientIdentifier: String,
        codec: RemoteAudioCodec,
        bitrateKbps: Int
    ): String {
        val normalized = validateHttpBaseUrl(baseUrl)
        return if (codec == RemoteAudioCodec.ORIGINAL) {
            val cleanPart = partKey?.trim()?.takeIf { it.isNotEmpty() }
                ?: throw IllegalArgumentException("缺少直连媒体路径参数")
            val prefixed = if (cleanPart.startsWith("/")) cleanPart else "/$cleanPart"
            "$normalized$prefixed?${encodeQuery(listOf("X-Plex-Token" to token))}"
        } else {
            val clamped = bitrateKbps.coerceIn(64, 320)
            val params = buildList {
                add("path" to "/library/metadata/$ratingKey")
                add("protocol" to "http")
                add("directPlay" to "0")
                add("directStream" to "0")
                add("musicBitrate" to clamped.toString())
                add("X-Plex-Client-Identifier" to clientIdentifier)
                add("X-Plex-Token" to token)
                codec.plexAudioCodec?.let { add("audioCodec" to it) }
            }
            "$normalized/music/:/transcode/universal/start.mp3?${encodeQuery(params)}"
        }
    }

    private fun validateHttpBaseUrl(raw: String): String {
        val trimmed = raw.trim().trimEnd('/')
        val uri = runCatching { URI(trimmed) }.getOrNull()
            ?: throw IllegalArgumentException("远程服务器基础地址无效（仅支持 http/https）")
        val scheme = uri.scheme?.lowercase()
        if ((scheme != "http" && scheme != "https") || uri.host.isNullOrBlank() || !uri.userInfo.isNullOrEmpty()) {
            throw IllegalArgumentException("远程服务器基础地址无效（仅支持无内嵌凭证的 http/https）")
        }
        return trimmed
    }

    private fun encodeQuery(params: List<Pair<String, String>>): String =
        params.joinToString("&") { (k, v) ->
            "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
        }

    private fun encPathSegment(seg: String): String =
        URLEncoder.encode(seg, "UTF-8").replace("+", "%20")
}

// MARK: - Persistent Offline Sync Queue with Retry

@Serializable
enum class RemoteMediaServerType(val displayName: String) {
    SUBSONIC("OpenSubsonic / Navidrome"),
    JELLYFIN("Jellyfin / Emby"),
    PLEX("Plex"),
    WEBDAV("WebDAV"),
    OPENLIST("OpenList / AList")
}

@Serializable
enum class RemoteOfflineSyncActionType {
    SCROBBLE_PLAY,
    FAVORITE,
    UNFAVORITE,
    PROGRESS
}

@Serializable
data class RemoteOfflineSyncEvent(
    val id: String = UUID.randomUUID().toString(),
    val sourceId: String,
    val serverType: RemoteMediaServerType,
    val trackId: String,
    val trackTitle: String? = null,
    val actionType: RemoteOfflineSyncActionType,
    val progressSeconds: Double? = null,
    val createdAtMs: Long = System.currentTimeMillis(),
    val retryCount: Int = 0,
    val maxRetries: Int = 5,
    val lastError: String? = null
) {
    val displayAction: String
        get() = when (actionType) {
            RemoteOfflineSyncActionType.SCROBBLE_PLAY -> "播放记录同步"
            RemoteOfflineSyncActionType.FAVORITE -> "收藏同步"
            RemoteOfflineSyncActionType.UNFAVORITE -> "取消收藏同步"
            RemoteOfflineSyncActionType.PROGRESS -> {
                val secs = (progressSeconds ?: 0.0).toInt().coerceAtLeast(0)
                "进度同步 (%02d:%02d)".format(secs / 60, secs % 60)
            }
        }
}

data class RemoteOfflineSyncFlushSummary(
    val attempted: Int,
    val succeeded: Int,
    val failed: Int,
    val remaining: Int
)

class RemoteOfflineSyncQueueStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "remote_offline_sync_queue.json")
    private val mutex = Mutex()

    private val _events = MutableStateFlow<List<RemoteOfflineSyncEvent>>(emptyList())
    val events: StateFlow<List<RemoteOfflineSyncEvent>> = _events.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching { _events.value = json.decodeFromString(file.readText()) }
        }
    }

    suspend fun enqueue(event: RemoteOfflineSyncEvent) = mutex.withLock {
        withContext(Dispatchers.IO) {
            val current = _events.value.toMutableList()
            // Coalesce duplicate progress/favorite toggles for the same source + track
            when (event.actionType) {
                RemoteOfflineSyncActionType.PROGRESS -> {
                    current.removeAll {
                        it.sourceId == event.sourceId &&
                            it.trackId == event.trackId &&
                            it.actionType == RemoteOfflineSyncActionType.PROGRESS
                    }
                }
                RemoteOfflineSyncActionType.FAVORITE, RemoteOfflineSyncActionType.UNFAVORITE -> {
                    current.removeAll {
                        it.sourceId == event.sourceId &&
                            it.trackId == event.trackId &&
                            (it.actionType == RemoteOfflineSyncActionType.FAVORITE ||
                                it.actionType == RemoteOfflineSyncActionType.UNFAVORITE)
                    }
                }
                RemoteOfflineSyncActionType.SCROBBLE_PLAY -> Unit
            }
            current.add(event)
            val trimmed = if (current.size > 500) current.takeLast(500) else current
            _events.value = trimmed
            persist(trimmed)
        }
    }

    suspend fun remove(id: String) = mutex.withLock {
        withContext(Dispatchers.IO) {
            val updated = _events.value.filterNot { it.id == id }
            _events.value = updated
            persist(updated)
        }
    }

    suspend fun clearAll() = mutex.withLock {
        withContext(Dispatchers.IO) {
            _events.value = emptyList()
            persist(emptyList())
        }
    }

    suspend fun resetRetries() = mutex.withLock {
        withContext(Dispatchers.IO) {
            val updated = _events.value.map { it.copy(retryCount = 0, lastError = null) }
            _events.value = updated
            persist(updated)
        }
    }

    suspend fun flush(
        executor: suspend (RemoteOfflineSyncEvent) -> Unit
    ): RemoteOfflineSyncFlushSummary = mutex.withLock {
        withContext(Dispatchers.IO) {
            val snapshot = _events.value
            val remaining = mutableListOf<RemoteOfflineSyncEvent>()
            var attempted = 0
            var succeeded = 0
            var failed = 0

            for (event in snapshot) {
                if (event.retryCount >= event.maxRetries) {
                    remaining.add(event)
                    continue
                }
                attempted++
                val result = runCatching { executor(event) }
                if (result.isSuccess) {
                    succeeded++
                } else {
                    failed++
                    remaining.add(
                        event.copy(
                            retryCount = event.retryCount + 1,
                            lastError = result.exceptionOrNull()?.message ?: "同步失败"
                        )
                    )
                }
            }
            _events.value = remaining
            persist(remaining)
            RemoteOfflineSyncFlushSummary(
                attempted = attempted,
                succeeded = succeeded,
                failed = failed,
                remaining = remaining.size
            )
        }
    }

    private fun persist(list: List<RemoteOfflineSyncEvent>) {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(list))
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText())
            tmp.delete()
        }
    }
}
