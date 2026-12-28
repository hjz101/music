package com.hjz101.music.scrobble

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.net.URLEncoder
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

@Serializable
data class PendingScrobbleEntry(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val artist: String,
    val album: String? = null,
    val durationSeconds: Int? = null,
    val listenedAtEpoch: Long,
    val attempts: Int = 0,
    val lastError: String? = null
)

@Serializable
data class ScrobbleHistoryEntry(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val artist: String,
    val album: String? = null,
    val listenedAtEpoch: Long,
    val services: List<String> = emptyList()
)

data class LastFmMobileSession(
    val username: String,
    val sessionKey: String
)

@Serializable
private data class ScrobblePrefs(
    val listenBrainzEnabled: Boolean = false,
    val lastFmEnabled: Boolean = false
)

@Serializable
private data class ScrobbleSecretPayload(
    val listenBrainzToken: String = "",
    val lastFmApiKey: String = "",
    val lastFmApiSecret: String = "",
    val lastFmSessionKey: String = ""
)

data class ScrobbleUiState(
    val listenBrainzEnabled: Boolean = false,
    val lastFmEnabled: Boolean = false,
    val hasListenBrainzToken: Boolean = false,
    val hasLastFmCredentials: Boolean = false,
    val pendingEntries: List<PendingScrobbleEntry> = emptyList(),
    val historyEntries: List<ScrobbleHistoryEntry> = emptyList(),
    val isSyncing: Boolean = false,
    val lastStatusMessage: String? = null,
    val lastError: String? = null
)

/**
 * AES-256-GCM secret storage backed by AndroidKeyStore when available, falling back to an
 * owner-only random 256-bit key file for JVM unit tests and unsupported devices.
 */
internal class ScrobbleSecretCipher(
    private val storageDir: File,
    private val keyAlias: String = "xinran_scrobble_secrets_aes256_gcm_v1"
) {
    private val fallbackKeyFile = File(storageDir, ".scrobble_secrets.key")
    private val random = SecureRandom()

    companion object {
        private const val FORMAT_VERSION: Byte = 1
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }

    fun encrypt(plainBytes: ByteArray): ByteArray {
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val iv = ByteArray(GCM_IV_BYTES)
        val actualIv = try {
            random.nextBytes(iv)
            cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            iv
        } catch (_: Throwable) {
            cipher.init(Cipher.ENCRYPT_MODE, key)
            cipher.iv
        }
        require(actualIv.size == GCM_IV_BYTES) { "Unexpected GCM IV length: ${actualIv.size}" }
        val ciphertext = cipher.doFinal(plainBytes)
        val out = ByteArray(1 + GCM_IV_BYTES + ciphertext.size)
        out[0] = FORMAT_VERSION
        System.arraycopy(actualIv, 0, out, 1, GCM_IV_BYTES)
        System.arraycopy(ciphertext, 0, out, 1 + GCM_IV_BYTES, ciphertext.size)
        return out
    }

    fun decrypt(blob: ByteArray): ByteArray {
        if (blob.size <= 1 + GCM_IV_BYTES + 16) {
            throw IllegalArgumentException("Encrypted scrobble secret blob too short")
        }
        if (blob[0] != FORMAT_VERSION) {
            throw IllegalArgumentException("Unsupported scrobble secret format version: ${blob[0]}")
        }
        val iv = blob.copyOfRange(1, 1 + GCM_IV_BYTES)
        val ciphertext = blob.copyOfRange(1 + GCM_IV_BYTES, blob.size)
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }

    private fun resolveOrCreateKey(): SecretKey {
        val ksKey = runCatching {
            val ks = KeyStore.getInstance("AndroidKeyStore")
            ks.load(null)
            (ks.getKey(keyAlias, null) as? SecretKey) ?: run {
                val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                val spec = KeyGenParameterSpec.Builder(
                    keyAlias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
                generator.init(spec)
                generator.generateKey()
            }
        }.getOrNull()
        if (ksKey != null) return ksKey

        storageDir.mkdirs()
        if (fallbackKeyFile.exists() && fallbackKeyFile.length() == 32L) {
            return SecretKeySpec(fallbackKeyFile.readBytes(), "AES")
        }
        val raw = ByteArray(32).also { random.nextBytes(it) }
        val tmp = File(storageDir, ".scrobble_secrets.key.tmp")
        tmp.writeBytes(raw)
        applyOwnerOnlyPermissions(tmp)
        if (!tmp.renameTo(fallbackKeyFile)) {
            fallbackKeyFile.writeBytes(raw)
            tmp.delete()
        }
        applyOwnerOnlyPermissions(fallbackKeyFile)
        return SecretKeySpec(raw, "AES")
    }

    private fun applyOwnerOnlyPermissions(file: File) {
        file.setReadable(false, false)
        file.setWritable(false, false)
        file.setReadable(true, true)
        file.setWritable(true, true)
    }
}

/**
 * Pure protocol helpers for ListenBrainz (`/1/submit-listens`) and Last.fm API v2.0.
 */
object ScrobbleProtocol {
    const val LISTENBRAINZ_SUBMIT_URL = "https://api.listenbrainz.org/1/submit-listens"
    const val LASTFM_API_URL = "https://ws.audioscrobbler.com/2.0/"
    const val MIN_DURATION_SEC = 30.0
    const val MAX_THRESHOLD_SEC = 240.0

    /**
     * Standard Last.fm & ListenBrainz scrobble threshold rule:
     * Track duration must be >= 30s, and listened duration must be >= 50% or >= 240s (4 min).
     */
    fun shouldScrobble(playedSeconds: Double, durationSeconds: Double): Boolean {
        if (!playedSeconds.isFinite() || !durationSeconds.isFinite()) return false
        if (durationSeconds < MIN_DURATION_SEC) return false
        val threshold = minOf(MAX_THRESHOLD_SEC, durationSeconds * 0.5)
        return playedSeconds >= threshold
    }

    /**
     * Computes Last.fm `api_sig` MD5 hex digest over UTF-8 sorted key+value pairs
     * (excluding `format` and `callback`) concatenated with [apiSecret].
     */
    fun makeLastFmSignature(params: Map<String, String>, apiSecret: String): String {
        val sb = StringBuilder()
        for (key in params.keys.sorted()) {
            if (key == "format" || key == "callback") continue
            sb.append(key).append(params[key].orEmpty())
        }
        sb.append(apiSecret)
        val digest = MessageDigest.getInstance("MD5").digest(sb.toString().toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    /**
     * Builds the exact ListenBrainz `/1/submit-listens` JSON payload for `playing_now` or `single`.
     */
    fun buildListenBrainzPayloadJson(entry: PendingScrobbleEntry, listenType: String): String {
        val meta = buildJsonObject {
            put("artist_name", entry.artist)
            put("track_name", entry.title)
            entry.album?.trim()?.takeIf { it.isNotEmpty() }?.let { put("release_name", it) }
            put(
                "additional_info",
                buildJsonObject {
                    put("media_player", "Xinran Music")
                    entry.durationSeconds?.takeIf { it > 0 }?.let { put("duration_ms", it * 1000L) }
                }
            )
        }
        val listenItem = buildJsonObject {
            if (listenType == "single") {
                put("listened_at", entry.listenedAtEpoch)
            }
            put("track_metadata", meta)
        }
        val root = buildJsonObject {
            put("listen_type", listenType)
            put("payload", buildJsonArray { add(listenItem) })
        }
        return root.toString()
    }

    /**
     * Encodes form parameters into `application/x-www-form-urlencoded` body.
     */
    fun encodeFormBody(params: Map<String, String>): String =
        params.entries
            .sortedBy { it.key }
            .joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }

    /**
     * Parses a Last.fm API error if present in the response body (Last.fm may return HTTP 200 with `{"error": ...}`).
     */
    fun parseLastFmErrorMessage(body: String, json: Json = Json { ignoreUnknownKeys = true }): String? {
        val obj = runCatching { json.parseToJsonElement(body).jsonObject }.getOrNull() ?: return null
        val errCode = (obj["error"] as? JsonPrimitive)?.intOrNull ?: return null
        val msg = (obj["message"] as? JsonPrimitive)?.contentOrNull.orEmpty()
        return LogRedactor.redact("Last.fm 错误 ($errCode): ${msg.ifBlank { "请求被拒绝" }}")
    }
}

/**
 * ListenBrainz & Last.fm scrobbling engine with encrypted private token storage,
 * automatic playback threshold tracking, persistent offline retry queue, and recent history.
 */
class ScrobbleService(
    private val storageDir: File,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val flushInProgress = AtomicBoolean(false)
    private val cipher = ScrobbleSecretCipher(storageDir)

    private val prefsFile = File(storageDir, "scrobble_prefs.json")
    private val secretsFile = File(storageDir, "scrobble_secrets.enc")
    private val pendingFile = File(storageDir, "scrobble_pending.json")
    private val historyFile = File(storageDir, "scrobble_history.json")

    private var secrets = ScrobbleSecretPayload()
    private var prefs = ScrobblePrefs()

    // Active playback session tracker for automatic NowPlaying + Scrobble trigger
    private var trackedTrackKey: String? = null
    private var trackedStartedAtEpoch: Long = 0L
    private var nowPlayingSubmittedForKey: String? = null
    private var scrobbledForKey: String? = null

    private val _state = MutableStateFlow(ScrobbleUiState())
    val state: StateFlow<ScrobbleUiState> = _state.asStateFlow()

    init {
        storageDir.mkdirs()
        loadInitialState()
    }

    val hasListenBrainzToken: Boolean
        get() = secrets.listenBrainzToken.isNotBlank()

    val hasLastFmCredentials: Boolean
        get() = secrets.lastFmApiKey.isNotBlank() &&
            secrets.lastFmApiSecret.isNotBlank() &&
            secrets.lastFmSessionKey.isNotBlank()

    suspend fun setListenBrainzEnabled(enabled: Boolean) = mutex.withLock {
        val next = enabled && hasListenBrainzToken
        prefs = prefs.copy(listenBrainzEnabled = next)
        persistPrefsLocked()
        publishStateLocked()
    }

    suspend fun setLastFmEnabled(enabled: Boolean) = mutex.withLock {
        val next = enabled && hasLastFmCredentials
        prefs = prefs.copy(lastFmEnabled = next)
        persistPrefsLocked()
        publishStateLocked()
    }

    suspend fun saveListenBrainzToken(token: String) = mutex.withLock {
        val cleaned = token.trim()
        secrets = secrets.copy(listenBrainzToken = cleaned)
        prefs = prefs.copy(listenBrainzEnabled = cleaned.isNotEmpty())
        persistSecretsLocked()
        persistPrefsLocked()
        publishStateLocked(
            statusMessage = if (cleaned.isEmpty()) "已清除 ListenBrainz Token" else "已保存 ListenBrainz Token 并开启自动打卡",
            errorMessage = null
        )
    }

    suspend fun saveLastFmCredentials(apiKey: String, apiSecret: String, sessionKey: String) = mutex.withLock {
        val k = apiKey.trim()
        val s = apiSecret.trim()
        val sk = sessionKey.trim()
        val valid = k.isNotEmpty() && s.isNotEmpty() && sk.isNotEmpty()
        secrets = if (valid) {
            secrets.copy(lastFmApiKey = k, lastFmApiSecret = s, lastFmSessionKey = sk)
        } else {
            secrets.copy(lastFmApiKey = "", lastFmApiSecret = "", lastFmSessionKey = "")
        }
        prefs = prefs.copy(lastFmEnabled = valid)
        persistSecretsLocked()
        persistPrefsLocked()
        publishStateLocked(
            statusMessage = if (valid) "已保存 Last.fm 凭证并开启自动打卡" else "已清除 Last.fm 凭证",
            errorMessage = null
        )
    }

    /**
     * Authenticates with Last.fm `auth.getMobileSession` using MD5-signed request and stores the session key.
     */
    suspend fun authenticateLastFmMobileSession(
        apiKey: String,
        apiSecret: String,
        username: String,
        password: String
    ): LastFmMobileSession {
        val k = apiKey.trim()
        val s = apiSecret.trim()
        val u = username.trim()
        val p = password
        require(k.isNotEmpty() && s.isNotEmpty() && u.isNotEmpty() && p.isNotEmpty()) {
            "请完整填写 API Key、Shared Secret、用户名和密码"
        }

        val params = linkedMapOf(
            "method" to "auth.getMobileSession",
            "api_key" to k,
            "username" to u,
            "password" to p
        )
        val sig = ScrobbleProtocol.makeLastFmSignature(params, s)
        params["api_sig"] = sig
        params["format"] = "json"

        val resp = withContext(Dispatchers.IO) {
            httpClient.send(
                BridgeHttpRequest(
                    url = ScrobbleProtocol.LASTFM_API_URL,
                    method = "POST",
                    headers = mapOf("Content-Type" to "application/x-www-form-urlencoded"),
                    body = ScrobbleProtocol.encodeFormBody(params),
                    timeoutMs = 12_000
                )
            )
        }
        ScrobbleProtocol.parseLastFmErrorMessage(resp.body, json)?.let { err ->
            _state.update { it.copy(lastError = err) }
            throw IllegalStateException(err)
        }
        if (resp.statusCode !in 200..299) {
            val err = LogRedactor.redact("Last.fm 认证失败（HTTP ${resp.statusCode}）")
            _state.update { it.copy(lastError = err) }
            throw IllegalStateException(err)
        }
        val root = runCatching { json.parseToJsonElement(resp.body).jsonObject }.getOrNull()
        val sessionObj = root?.get("session")?.jsonObject
        val sk = (sessionObj?.get("key") as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
        val resolvedName = (sessionObj?.get("name") as? JsonPrimitive)?.contentOrNull?.trim().orEmpty().ifBlank { u }
        if (sk.isEmpty()) {
            val err = "Last.fm 返回数据缺少 session.key"
            _state.update { it.copy(lastError = err) }
            throw IllegalStateException(err)
        }
        saveLastFmCredentials(k, s, sk)
        return LastFmMobileSession(username = resolvedName, sessionKey = sk)
    }

    /**
     * Convenience playback progress observer: sends NowPlaying once per track and auto-scrobbles
     * once the 50% / 4-minute threshold is met.
     */
    suspend fun onPlaybackProgress(
        track: Track,
        positionSeconds: Double,
        durationSeconds: Double,
        isPlaying: Boolean,
        nowEpochSec: Long = System.currentTimeMillis() / 1000L
    ) {
        if (!prefs.listenBrainzEnabled && !prefs.lastFmEnabled) return
        val key = track.stableKey
        if (trackedTrackKey != key) {
            trackedTrackKey = key
            trackedStartedAtEpoch = nowEpochSec
            nowPlayingSubmittedForKey = null
            scrobbledForKey = null
        }
        if (isPlaying && nowPlayingSubmittedForKey != key) {
            nowPlayingSubmittedForKey = key
            submitNowPlaying(track, nowEpochSec)
        }
        if (scrobbledForKey != key && ScrobbleProtocol.shouldScrobble(positionSeconds, durationSeconds)) {
            scrobbledForKey = key
            submitScrobble(track, trackedStartedAtEpoch)
        }
    }

    suspend fun submitNowPlaying(
        track: Track,
        nowEpochSec: Long = System.currentTimeMillis() / 1000L
    ): Boolean {
        val (activePrefs, activeSecrets) = mutex.withLock { prefs to secrets }
        if (!activePrefs.listenBrainzEnabled && !activePrefs.lastFmEnabled) return false
        val entry = trackToEntry(track, nowEpochSec)
        var anyAttempted = false
        var allOk = true

        if (activePrefs.listenBrainzEnabled && activeSecrets.listenBrainzToken.isNotBlank()) {
            anyAttempted = true
            val ok = sendListenBrainz(entry, "playing_now", activeSecrets.listenBrainzToken).first
            if (!ok) allOk = false
        }
        if (activePrefs.lastFmEnabled && hasValidLastFm(activeSecrets)) {
            anyAttempted = true
            val ok = sendLastFm(entry, "track.updateNowPlaying", activeSecrets).first
            if (!ok) allOk = false
        }
        return anyAttempted && allOk
    }

    suspend fun submitScrobble(
        track: Track,
        startedAtEpochSec: Long = System.currentTimeMillis() / 1000L
    ): Boolean {
        val (activePrefs, _) = mutex.withLock { prefs to secrets }
        if (!activePrefs.listenBrainzEnabled && !activePrefs.lastFmEnabled) return false
        val entry = trackToEntry(track, startedAtEpochSec)
        val delivery = deliverEntry(entry)
        if (delivery.succeeded) {
            mutex.withLock {
                appendHistoryLocked(
                    ScrobbleHistoryEntry(
                        title = entry.title,
                        artist = entry.artist,
                        album = entry.album,
                        listenedAtEpoch = entry.listenedAtEpoch,
                        services = delivery.services
                    )
                )
                publishStateLocked(statusMessage = "已打卡：${track.title}", errorMessage = null)
            }
            if (_state.value.pendingEntries.isNotEmpty()) {
                flushPendingQueue()
            }
            return true
        } else {
            mutex.withLock {
                val updated = _state.value.pendingEntries + entry.copy(
                    attempts = entry.attempts + 1,
                    lastError = delivery.errorMessage
                )
                val capped = if (updated.size > MAX_PENDING_ENTRIES) updated.takeLast(MAX_PENDING_ENTRIES) else updated
                persistPendingLocked(capped)
                _state.update {
                    it.copy(
                        pendingEntries = capped,
                        lastStatusMessage = "网络波动，已暂存离线打卡队列（待传 ${capped.size} 条）",
                        lastError = delivery.errorMessage
                    )
                }
            }
            return false
        }
    }

    suspend fun flushPendingQueue(): Int {
        if (!flushInProgress.compareAndSet(false, true)) return 0
        try {
            val snapshot = mutex.withLock {
                if (_state.value.pendingEntries.isEmpty()) return 0
                _state.update { it.copy(isSyncing = true, lastError = null) }
                _state.value.pendingEntries.toList()
            }

            val succeededIds = hashSetOf<String>()
            val failedUpdates = hashMapOf<String, PendingScrobbleEntry>()
            val succeededHistory = mutableListOf<ScrobbleHistoryEntry>()
            var lastErr: String? = null

            for (entry in snapshot) {
                val result = deliverEntry(entry)
                if (result.succeeded) {
                    succeededIds.add(entry.id)
                    succeededHistory.add(
                        ScrobbleHistoryEntry(
                            title = entry.title,
                            artist = entry.artist,
                            album = entry.album,
                            listenedAtEpoch = entry.listenedAtEpoch,
                            services = result.services
                        )
                    )
                } else {
                    lastErr = result.errorMessage
                    failedUpdates[entry.id] = entry.copy(
                        attempts = entry.attempts + 1,
                        lastError = result.errorMessage
                    )
                }
            }

            mutex.withLock {
                // Merge against current queue so entries appended while flushing are never lost.
                val mergedPending = _state.value.pendingEntries.mapNotNull { current ->
                    when {
                        current.id in succeededIds -> null
                        current.id in failedUpdates -> failedUpdates[current.id]
                        else -> current
                    }
                }
                persistPendingLocked(mergedPending)
                if (succeededHistory.isNotEmpty()) {
                    val nextHistory = (succeededHistory.reversed() + _state.value.historyEntries).take(MAX_HISTORY_ENTRIES)
                    persistHistoryLocked(nextHistory)
                    _state.update { it.copy(historyEntries = nextHistory) }
                }
                val msg = when {
                    succeededHistory.isNotEmpty() && mergedPending.isEmpty() ->
                        "已补传 ${succeededHistory.size} 条离线打卡记录"
                    succeededHistory.isNotEmpty() ->
                        "已补传 ${succeededHistory.size} 条，仍有 ${mergedPending.size} 条待重试"
                    else -> _state.value.lastStatusMessage
                }
                _state.update {
                    it.copy(
                        pendingEntries = mergedPending,
                        isSyncing = false,
                        lastStatusMessage = msg,
                        lastError = lastErr
                    )
                }
            }
            return succeededHistory.size
        } finally {
            _state.update { if (it.isSyncing) it.copy(isSyncing = false) else it }
            flushInProgress.set(false)
        }
    }

    suspend fun clearPendingQueue() = mutex.withLock {
        persistPendingLocked(emptyList())
        _state.update {
            it.copy(
                pendingEntries = emptyList(),
                lastStatusMessage = "已清空离线打卡队列",
                lastError = null
            )
        }
    }

    suspend fun clearHistory() = mutex.withLock {
        persistHistoryLocked(emptyList())
        _state.update { it.copy(historyEntries = emptyList()) }
    }

    private data class DeliveryResult(
        val succeeded: Boolean,
        val services: List<String>,
        val errorMessage: String?
    )

    private suspend fun deliverEntry(entry: PendingScrobbleEntry): DeliveryResult {
        val (activePrefs, activeSecrets) = mutex.withLock { prefs to secrets }
        var anyAttempted = false
        var allOk = true
        val services = mutableListOf<String>()
        var lastError: String? = null

        if (activePrefs.listenBrainzEnabled && activeSecrets.listenBrainzToken.isNotBlank()) {
            anyAttempted = true
            val (ok, err) = sendListenBrainz(entry, "single", activeSecrets.listenBrainzToken)
            if (ok) services.add("ListenBrainz") else {
                allOk = false
                lastError = err
            }
        }
        if (activePrefs.lastFmEnabled && hasValidLastFm(activeSecrets)) {
            anyAttempted = true
            val (ok, err) = sendLastFm(entry, "track.scrobble", activeSecrets)
            if (ok) services.add("Last.fm") else {
                allOk = false
                lastError = err
            }
        }
        return DeliveryResult(
            succeeded = anyAttempted && allOk,
            services = services,
            errorMessage = lastError?.let { LogRedactor.redact(it) }
        )
    }

    private suspend fun sendListenBrainz(
        entry: PendingScrobbleEntry,
        listenType: String,
        token: String
    ): Pair<Boolean, String?> = withContext(Dispatchers.IO) {
        runCatching {
            val payload = ScrobbleProtocol.buildListenBrainzPayloadJson(entry, listenType)
            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = ScrobbleProtocol.LISTENBRAINZ_SUBMIT_URL,
                    method = "POST",
                    headers = mapOf(
                        "Authorization" to "Token $token",
                        "Content-Type" to "application/json"
                    ),
                    body = payload,
                    timeoutMs = 10_000
                )
            )
            if (resp.statusCode in 200..299) {
                true to null
            } else {
                false to LogRedactor.redact("ListenBrainz 返回 HTTP ${resp.statusCode}")
            }
        }.getOrElse { err ->
            false to LogRedactor.redact("ListenBrainz 请求异常：${err.message.orEmpty()}")
        }
    }

    private suspend fun sendLastFm(
        entry: PendingScrobbleEntry,
        method: String,
        activeSecrets: ScrobbleSecretPayload
    ): Pair<Boolean, String?> = withContext(Dispatchers.IO) {
        runCatching {
            val params = linkedMapOf(
                "method" to method,
                "api_key" to activeSecrets.lastFmApiKey,
                "sk" to activeSecrets.lastFmSessionKey,
                "artist" to entry.artist,
                "track" to entry.title
            )
            entry.album?.trim()?.takeIf { it.isNotEmpty() }?.let { params["album"] = it }
            entry.durationSeconds?.takeIf { it > 0 }?.let { params["duration"] = it.toString() }
            if (method == "track.scrobble") {
                params["timestamp"] = entry.listenedAtEpoch.toString()
            }
            val sig = ScrobbleProtocol.makeLastFmSignature(params, activeSecrets.lastFmApiSecret)
            params["api_sig"] = sig
            params["format"] = "json"

            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = ScrobbleProtocol.LASTFM_API_URL,
                    method = "POST",
                    headers = mapOf("Content-Type" to "application/x-www-form-urlencoded"),
                    body = ScrobbleProtocol.encodeFormBody(params),
                    timeoutMs = 10_000
                )
            )
            val apiError = ScrobbleProtocol.parseLastFmErrorMessage(resp.body, json)
            if (apiError != null) {
                false to apiError
            } else if (resp.statusCode in 200..299) {
                true to null
            } else {
                false to LogRedactor.redact("Last.fm 返回 HTTP ${resp.statusCode}")
            }
        }.getOrElse { err ->
            false to LogRedactor.redact("Last.fm 请求异常：${err.message.orEmpty()}")
        }
    }

    private fun hasValidLastFm(s: ScrobbleSecretPayload): Boolean =
        s.lastFmApiKey.isNotBlank() && s.lastFmApiSecret.isNotBlank() && s.lastFmSessionKey.isNotBlank()

    private fun trackToEntry(track: Track, epochSec: Long): PendingScrobbleEntry = PendingScrobbleEntry(
        title = track.title.trim().ifEmpty { "Unknown Track" },
        artist = track.artist.trim().ifEmpty { "Unknown Artist" },
        album = track.album?.trim()?.takeIf { it.isNotEmpty() },
        durationSeconds = track.durationSec?.takeIf { it.isFinite() && it > 0 }?.toInt(),
        listenedAtEpoch = epochSec
    )

    private fun loadInitialState() {
        if (prefsFile.exists()) {
            runCatching { prefs = json.decodeFromString<ScrobblePrefs>(prefsFile.readText(Charsets.UTF_8)) }
        }
        if (secretsFile.exists()) {
            runCatching {
                val plain = cipher.decrypt(secretsFile.readBytes())
                secrets = json.decodeFromString<ScrobbleSecretPayload>(plain.toString(Charsets.UTF_8))
            }
        }
        val pending = if (pendingFile.exists()) {
            runCatching { json.decodeFromString<List<PendingScrobbleEntry>>(pendingFile.readText(Charsets.UTF_8)) }
                .getOrDefault(emptyList())
        } else {
            emptyList()
        }
        val history = if (historyFile.exists()) {
            runCatching { json.decodeFromString<List<ScrobbleHistoryEntry>>(historyFile.readText(Charsets.UTF_8)) }
                .getOrDefault(emptyList())
        } else {
            emptyList()
        }
        _state.value = ScrobbleUiState(
            listenBrainzEnabled = prefs.listenBrainzEnabled && hasListenBrainzToken,
            lastFmEnabled = prefs.lastFmEnabled && hasLastFmCredentials,
            hasListenBrainzToken = hasListenBrainzToken,
            hasLastFmCredentials = hasLastFmCredentials,
            pendingEntries = pending,
            historyEntries = history
        )
    }

    private suspend fun persistPrefsLocked() = withContext(Dispatchers.IO) {
        writeAtomicBytes(prefsFile, json.encodeToString(prefs).toByteArray(Charsets.UTF_8))
    }

    private suspend fun persistSecretsLocked() = withContext(Dispatchers.IO) {
        if (secrets == ScrobbleSecretPayload()) {
            if (secretsFile.exists()) secretsFile.delete()
        } else {
            val plain = json.encodeToString(secrets).toByteArray(Charsets.UTF_8)
            writeAtomicBytes(secretsFile, cipher.encrypt(plain))
        }
    }

    private suspend fun persistPendingLocked(entries: List<PendingScrobbleEntry>) = withContext(Dispatchers.IO) {
        writeAtomicBytes(pendingFile, json.encodeToString(entries).toByteArray(Charsets.UTF_8))
    }

    private suspend fun persistHistoryLocked(entries: List<ScrobbleHistoryEntry>) = withContext(Dispatchers.IO) {
        writeAtomicBytes(historyFile, json.encodeToString(entries).toByteArray(Charsets.UTF_8))
    }

    private suspend fun appendHistoryLocked(item: ScrobbleHistoryEntry) {
        val next = (listOf(item) + _state.value.historyEntries).take(MAX_HISTORY_ENTRIES)
        persistHistoryLocked(next)
        _state.update { it.copy(historyEntries = next) }
    }

    private fun publishStateLocked(statusMessage: String? = _state.value.lastStatusMessage, errorMessage: String? = _state.value.lastError) {
        _state.update {
            it.copy(
                listenBrainzEnabled = prefs.listenBrainzEnabled && hasListenBrainzToken,
                lastFmEnabled = prefs.lastFmEnabled && hasLastFmCredentials,
                hasListenBrainzToken = hasListenBrainzToken,
                hasLastFmCredentials = hasLastFmCredentials,
                lastStatusMessage = statusMessage,
                lastError = errorMessage
            )
        }
    }

    private fun writeAtomicBytes(target: File, data: ByteArray) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${target.name}.tmp")
        tmp.writeBytes(data)
        tmp.setReadable(false, false)
        tmp.setWritable(false, false)
        tmp.setReadable(true, true)
        tmp.setWritable(true, true)
        if (!tmp.renameTo(target)) {
            target.writeBytes(data)
            tmp.delete()
        }
        target.setReadable(false, false)
        target.setWritable(false, false)
        target.setReadable(true, true)
        target.setWritable(true, true)
    }

    companion object {
        private const val MAX_PENDING_ENTRIES = 200
        private const val MAX_HISTORY_ENTRIES = 200
    }
}
