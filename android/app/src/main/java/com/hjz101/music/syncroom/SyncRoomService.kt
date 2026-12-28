package com.hjz101.music.syncroom

import com.hjz101.music.model.Track
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.io.BufferedInputStream
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.math.abs

enum class SyncRoomMode {
    IDLE,
    HOSTING_LAN,
    JOINED_LAN,
    WEBSOCKET_RELAY
}

@Serializable
data class SyncRoomMember(
    val id: String,
    val name: String,
    val isHost: Boolean = false,
    val lastSeenMs: Long = System.currentTimeMillis()
)

@Serializable
data class SyncRoomChatMessage(
    val id: String = UUID.randomUUID().toString(),
    val senderId: String,
    val senderName: String,
    val text: String,
    val isReaction: Boolean = false,
    val timestampMs: Long = System.currentTimeMillis()
)

@Serializable
data class SyncRoomPlaybackState(
    val track: Track? = null,
    val isPlaying: Boolean = false,
    val positionSeconds: Double = 0.0,
    val updatedAtMs: Long = System.currentTimeMillis(),
    val updatedByMemberId: String = "",
    val updatedByName: String = "",
    val stateVersion: Long = 0L
) {
    fun sanitized(): SyncRoomPlaybackState = copy(
        track = track?.copy(rawPayloadJson = null),
        positionSeconds = if (positionSeconds.isFinite()) positionSeconds.coerceAtLeast(0.0) else 0.0
    )
}

@Serializable
data class SyncRoomSnapshot(
    val roomCode: String,
    val hostId: String,
    val hostName: String,
    val playback: SyncRoomPlaybackState = SyncRoomPlaybackState(),
    val members: List<SyncRoomMember> = emptyList(),
    val chatMessages: List<SyncRoomChatMessage> = emptyList(),
    val serverTimeMs: Long = System.currentTimeMillis()
)

@Serializable
data class SyncRoomJoinRequest(
    val roomCode: String,
    val memberId: String,
    val memberName: String
)

@Serializable
data class SyncRoomRelayMessage(
    val kind: String, // "syncState", "chat", "reaction", "snapshot"
    val roomCode: String = "",
    val senderId: String = "",
    val senderName: String = "",
    val playback: SyncRoomPlaybackState? = null,
    val chat: SyncRoomChatMessage? = null,
    val snapshot: SyncRoomSnapshot? = null
)

data class SyncRoomDriftDecision(
    val expectedRemotePositionSec: Double,
    val driftSeconds: Double,
    val shouldSeek: Boolean
)

data class SyncRoomUiState(
    val mode: SyncRoomMode = SyncRoomMode.IDLE,
    val roomCode: String = "",
    val localMemberId: String = "",
    val localDisplayName: String = "欣然用户",
    val hostAddressUrl: String? = null,
    val boundPort: Int? = null,
    val playback: SyncRoomPlaybackState = SyncRoomPlaybackState(),
    val members: List<SyncRoomMember> = emptyList(),
    val chatMessages: List<SyncRoomChatMessage> = emptyList(),
    val lastDriftSeconds: Double? = null,
    val statusMessage: String? = null,
    val lastError: String? = null
) {
    val isActive: Boolean get() = mode != SyncRoomMode.IDLE
}

/**
 * Pure drift correction & deterministic room state merge helpers.
 */
object SyncRoomProtocol {
    const val DEFAULT_PORT = 8199
    const val ROOM_CODE_LENGTH = 6
    const val DRIFT_SEEK_THRESHOLD_SEC = 1.2
    const val MAX_TRANSIT_COMPENSATION_SEC = 3.0
    const val MAX_CHAT_LOG_SIZE = 80
    const val MAX_ROOM_MEMBERS = 32
    const val MAX_CHAT_TEXT_LENGTH = 200
    const val MAX_MEMBER_NAME_LENGTH = 24
    const val MAX_HTTP_BODY_BYTES = 256 * 1024

    private const val CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    private val secureRandom = SecureRandom()

    fun generateRoomCode(): String = buildString(ROOM_CODE_LENGTH) {
        repeat(ROOM_CODE_LENGTH) {
            append(CODE_ALPHABET[secureRandom.nextInt(CODE_ALPHABET.length)])
        }
    }

    fun normalizeRoomCode(raw: String): String {
        val cleaned = raw.uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }
        return if (cleaned.length >= ROOM_CODE_LENGTH) {
            cleaned.take(ROOM_CODE_LENGTH)
        } else if (cleaned.isNotEmpty()) {
            cleaned
        } else {
            generateRoomCode()
        }
    }

    /**
     * Validates and parses a private LAN host endpoint (`192.168.1.10:8199` or `http://192.168.1.10:8199`).
     */
    fun parsePrivateLanEndpoint(raw: String, defaultPort: Int = DEFAULT_PORT): String? {
        val parsed = LanDeviceHandoffProtocol.parseManualEndpoint(raw, defaultPort) ?: return null
        val (host, port) = parsed
        val hostPart = if (host.contains(":")) "[$host]" else host
        return "http://$hostPart:$port"
    }

    /**
     * Computes drift-corrected playback target and whether local player should seek (>1.2s threshold).
     */
    fun calculateDrift(
        remotePositionSec: Double,
        remoteUpdatedAtMs: Long,
        isPlaying: Boolean,
        localPositionSec: Double,
        nowMs: Long = System.currentTimeMillis(),
        maxTransitCompensationSec: Double = MAX_TRANSIT_COMPENSATION_SEC,
        seekThresholdSec: Double = DRIFT_SEEK_THRESHOLD_SEC
    ): SyncRoomDriftDecision {
        val safeRemote = if (remotePositionSec.isFinite()) remotePositionSec.coerceAtLeast(0.0) else 0.0
        val safeLocal = if (localPositionSec.isFinite()) localPositionSec.coerceAtLeast(0.0) else 0.0
        val transitSec = if (isPlaying) {
            ((nowMs - remoteUpdatedAtMs).toDouble() / 1000.0).coerceIn(0.0, maxTransitCompensationSec)
        } else {
            0.0
        }
        val expected = safeRemote + transitSec
        val drift = expected - safeLocal
        return SyncRoomDriftDecision(
            expectedRemotePositionSec = expected,
            driftSeconds = drift,
            shouldSeek = abs(drift) > seekThresholdSec
        )
    }

    /**
     * Deterministic state merge for multi-user Listen Together room snapshots:
     * - Picks newer playback by `(stateVersion, updatedAtMs, updatedByMemberId)`
     * - Merges member roster keeping latest `lastSeenMs`
     * - Deduplicates and orders chat messages by `(timestampMs, id)` capped at [MAX_CHAT_LOG_SIZE]
     */
    fun mergeSnapshot(local: SyncRoomSnapshot, incoming: SyncRoomSnapshot): SyncRoomSnapshot {
        val chosenPlayback = pickNewerPlayback(local.playback, incoming.playback)

        val memberMap = linkedMapOf<String, SyncRoomMember>()
        for (m in local.members) {
            memberMap[m.id] = m
        }
        for (m in incoming.members) {
            val prev = memberMap[m.id]
            if (prev == null || m.lastSeenMs >= prev.lastSeenMs) {
                memberMap[m.id] = m
            }
        }
        val mergedMembers = memberMap.values.sortedWith(
            compareByDescending<SyncRoomMember> { it.isHost }.thenBy { it.name.lowercase() }.thenBy { it.id }
        ).take(MAX_ROOM_MEMBERS)

        val chatById = linkedMapOf<String, SyncRoomChatMessage>()
        for (msg in local.chatMessages) chatById[msg.id] = msg
        for (msg in incoming.chatMessages) {
            chatById[msg.id] = msg.copy(
                senderName = msg.senderName.trim().take(MAX_MEMBER_NAME_LENGTH).ifEmpty { "好友" },
                text = msg.text.trim().take(MAX_CHAT_TEXT_LENGTH)
            )
        }
        val mergedChat = chatById.values
            .sortedWith(compareBy<SyncRoomChatMessage> { it.timestampMs }.thenBy { it.id })
            .takeLast(MAX_CHAT_LOG_SIZE)

        return local.copy(
            roomCode = incoming.roomCode.ifBlank { local.roomCode },
            hostId = incoming.hostId.ifBlank { local.hostId },
            hostName = incoming.hostName.ifBlank { local.hostName },
            playback = chosenPlayback,
            members = mergedMembers,
            chatMessages = mergedChat,
            serverTimeMs = maxOf(local.serverTimeMs, incoming.serverTimeMs)
        )
    }

    fun pickNewerPlayback(
        local: SyncRoomPlaybackState,
        incoming: SyncRoomPlaybackState
    ): SyncRoomPlaybackState {
        if (incoming.stateVersion != local.stateVersion) {
            return if (incoming.stateVersion > local.stateVersion) incoming else local
        }
        if (incoming.updatedAtMs != local.updatedAtMs) {
            return if (incoming.updatedAtMs > local.updatedAtMs) incoming else local
        }
        return if (incoming.updatedByMemberId >= local.updatedByMemberId) incoming else local
    }
}

/**
 * Multi-user Listen Together Sync Room engine:
 * - Host mode: Embedded LAN HTTP + SSE (`text/event-stream`) server with private LAN Host validation & 6-char room code.
 * - Guest mode: Real-time SSE listener with automatic HTTP polling fallback + drift-corrected sync (`>1.2s`).
 * - Optional WebSocket relay mode (`ws://` / `wss://`) for remote friends.
 */
class SyncRoomService(
    initialDisplayName: String = "欣然用户",
    private val okHttpClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS) // allow long-lived SSE/WebSocket streams
        .writeTimeout(8, TimeUnit.SECONDS)
        .build()
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val localMemberId = UUID.randomUUID().toString().take(12)

    private val stateLock = Any()
    private val authLock = Any()
    private var consecutiveAuthFailures = 0
    private var authLockedUntilMs = 0L
    private val clientSemaphore = Semaphore(MAX_CONCURRENT_CLIENTS)
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private var guestJob: Job? = null
    private var sseClients = CopyOnWriteArrayList<SseClientHandle>()
    private var webSocket: WebSocket? = null

    private var roomSnapshot = SyncRoomSnapshot(
        roomCode = "",
        hostId = localMemberId,
        hostName = initialDisplayName
    )

    @Volatile
    private var isApplyingRemoteEvent = false

    private val _state = MutableStateFlow(
        SyncRoomUiState(
            localMemberId = localMemberId,
            localDisplayName = initialDisplayName.trim().ifEmpty { "欣然用户" }
        )
    )
    val state: StateFlow<SyncRoomUiState> = _state.asStateFlow()

    /**
     * Callback invoked when a remote playback change should be applied to the local player.
     * Parameters: `(track, isPlaying, targetPositionSeconds, shouldSeek)`
     */
    var onApplyRemotePlayback: ((Track?, Boolean, Double, Boolean) -> Unit)? = null

    /**
     * Supplies the local player's current position (seconds) so drift correction can decide whether to seek.
     */
    var localPositionProvider: () -> Double = { 0.0 }

    private class SseClientHandle(
        val socket: Socket,
        val channel: Channel<ByteArray> = Channel(capacity = SSE_CHANNEL_CAPACITY, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    )

    fun updateDisplayName(name: String) {
        val clean = name.trim().take(24).ifEmpty { "欣然用户" }
        _state.update { it.copy(localDisplayName = clean) }
    }

    // ==================== Host LAN Room ====================

    fun startHostRoom(
        roomCodeInput: String = "",
        preferredPort: Int = SyncRoomProtocol.DEFAULT_PORT,
        initialTrack: Track? = null,
        initialPlaying: Boolean = false,
        initialPositionSec: Double = 0.0
    ): Result<String> {
        leaveRoom()
        val code = SyncRoomProtocol.normalizeRoomCode(roomCodeInput)
        val displayName = _state.value.localDisplayName
        return runCatching {
            val socket = runCatching { ServerSocket(preferredPort) }.getOrElse { ServerSocket(0) }
            serverSocket = socket
            val port = socket.localPort
            val lanIp = LanDeviceHandoffProtocol.resolveLocalLanIpv4() ?: "127.0.0.1"
            val hostUrl = "http://$lanIp:$port"
            val now = System.currentTimeMillis()
            val hostMember = SyncRoomMember(id = localMemberId, name = displayName, isHost = true, lastSeenMs = now)
            val initPlayback = SyncRoomPlaybackState(
                track = initialTrack?.copy(rawPayloadJson = null),
                isPlaying = initialPlaying,
                positionSeconds = initialPositionSec.coerceAtLeast(0.0),
                updatedAtMs = now,
                updatedByMemberId = localMemberId,
                updatedByName = displayName,
                stateVersion = 1L
            )
            synchronized(stateLock) {
                roomSnapshot = SyncRoomSnapshot(
                    roomCode = code,
                    hostId = localMemberId,
                    hostName = displayName,
                    playback = initPlayback,
                    members = listOf(hostMember),
                    chatMessages = emptyList(),
                    serverTimeMs = now
                )
            }
            _state.update {
                it.copy(
                    mode = SyncRoomMode.HOSTING_LAN,
                    roomCode = code,
                    hostAddressUrl = hostUrl,
                    boundPort = port,
                    playback = initPlayback,
                    members = listOf(hostMember),
                    chatMessages = emptyList(),
                    statusMessage = "已创建局域网一起听房间 #$code（$hostUrl）",
                    lastError = null
                )
            }
            synchronized(authLock) {
                consecutiveAuthFailures = 0
                authLockedUntilMs = 0L
            }
            acceptJob = scope.launch {
                while (isActive && !socket.isClosed) {
                    val client = runCatching { socket.accept() }.getOrNull() ?: break
                    if (!clientSemaphore.tryAcquire()) {
                        runCatching { client.close() }
                        continue
                    }
                    launch {
                        try {
                            handleHostClient(client)
                        } finally {
                            clientSemaphore.release()
                        }
                    }
                }
            }
            hostUrl
        }.onFailure { err ->
            _state.update {
                it.copy(
                    mode = SyncRoomMode.IDLE,
                    lastError = LogRedactor.redact("创建一起听房间失败：${err.message.orEmpty()}")
                )
            }
        }
    }

    // ==================== Guest LAN Room ====================

    suspend fun joinLanRoom(hostInput: String, roomCodeInput: String): Result<SyncRoomSnapshot> {
        leaveRoom()
        val baseUrl = SyncRoomProtocol.parsePrivateLanEndpoint(hostInput)
        if (baseUrl == null) {
            val err = IllegalArgumentException("仅允许连接局域网或本机 Host 地址（如 192.168.1.20:8199）")
            _state.update { st -> st.copy(lastError = err.message) }
            return Result.failure(err)
        }
        val code = SyncRoomProtocol.normalizeRoomCode(roomCodeInput)
        val displayName = _state.value.localDisplayName

        return withContext(Dispatchers.IO) {
            runCatching {
                val joinBody = json.encodeToString(
                    SyncRoomJoinRequest(roomCode = code, memberId = localMemberId, memberName = displayName)
                )
                val req = Request.Builder()
                    .url("$baseUrl/api/sync/join")
                    .header("X-Room-Code", code)
                    .post(joinBody.toRequestBody("application/json; charset=utf-8".toMediaType()))
                    .build()
                val snapshot = okHttpClient.newCall(req).execute().use { resp ->
                    if (resp.code == 403 || resp.code == 401) error("房间口令错误或被房主拒绝")
                    if (!resp.isSuccessful) error("加入房间失败（HTTP ${resp.code}）")
                    val text = resp.body?.string().orEmpty()
                    json.decodeFromString<SyncRoomSnapshot>(text)
                }
                synchronized(stateLock) { roomSnapshot = snapshot }
                _state.update {
                    it.copy(
                        mode = SyncRoomMode.JOINED_LAN,
                        roomCode = code,
                        hostAddressUrl = baseUrl,
                        playback = snapshot.playback,
                        members = snapshot.members,
                        chatMessages = snapshot.chatMessages,
                        statusMessage = "已加入 ${snapshot.hostName} 的房间 #$code",
                        lastError = null
                    )
                }
                applyIncomingSnapshot(snapshot)
                startGuestSyncLoop(baseUrl, code)
                snapshot
            }.onFailure { err ->
                _state.update {
                    it.copy(
                        mode = SyncRoomMode.IDLE,
                        lastError = LogRedactor.redact(err.message ?: "连接一起听房间失败")
                    )
                }
            }
        }
    }

    // ==================== WebSocket Relay Room ====================

    fun connectWebSocketRelay(relayUrlInput: String, roomCodeInput: String): Result<Unit> {
        leaveRoom()
        val trimmed = relayUrlInput.trim()
        val uri = runCatching { URI(trimmed) }.getOrNull()
        val scheme = uri?.scheme?.lowercase()
        if (uri == null || (scheme != "ws" && scheme != "wss") || uri.host.isNullOrBlank()) {
            val err = IllegalArgumentException("中继地址必须为合法的 ws:// 或 wss:// URL")
            _state.update { it.copy(lastError = err.message) }
            return Result.failure(err)
        }
        val code = SyncRoomProtocol.normalizeRoomCode(roomCodeInput)
        val sep = if (trimmed.contains("?")) "&" else "?"
        val finalUrl = "$trimmed${sep}room=$code"
        val displayName = _state.value.localDisplayName
        val now = System.currentTimeMillis()
        val selfMember = SyncRoomMember(id = localMemberId, name = displayName, isHost = false, lastSeenMs = now)
        synchronized(stateLock) {
            roomSnapshot = SyncRoomSnapshot(
                roomCode = code,
                hostId = "relay",
                hostName = "中继房间",
                members = listOf(selfMember),
                serverTimeMs = now
            )
        }
        _state.update {
            it.copy(
                mode = SyncRoomMode.WEBSOCKET_RELAY,
                roomCode = code,
                hostAddressUrl = trimmed,
                members = listOf(selfMember),
                statusMessage = "正在连接中继房间 #$code…",
                lastError = null
            )
        }

        val req = Request.Builder().url(finalUrl).build()
        webSocket = okHttpClient.newWebSocket(
            req,
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    _state.update { it.copy(statusMessage = "已连接中继房间 #$code", lastError = null) }
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    runCatching {
                        val msg = json.decodeFromString<SyncRoomRelayMessage>(text)
                        handleRelayMessage(msg)
                    }
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    _state.update {
                        it.copy(lastError = LogRedactor.redact("中继连接异常：${t.message.orEmpty()}"))
                    }
                }
            }
        )
        return Result.success(Unit)
    }

    // ==================== Broadcast Playback & Chat ====================

    suspend fun broadcastPlaybackState(
        track: Track?,
        isPlaying: Boolean,
        positionSeconds: Double
    ) {
        val currentState = _state.value
        if (!currentState.isActive || isApplyingRemoteEvent) return
        val now = System.currentTimeMillis()
        val updatedPlayback = synchronized(stateLock) {
            val nextVer = roomSnapshot.playback.stateVersion + 1L
            SyncRoomPlaybackState(
                track = track?.copy(rawPayloadJson = null),
                isPlaying = isPlaying,
                positionSeconds = positionSeconds.takeIf { it.isFinite() }?.coerceAtLeast(0.0) ?: 0.0,
                updatedAtMs = now,
                updatedByMemberId = localMemberId,
                updatedByName = currentState.localDisplayName,
                stateVersion = nextVer
            )
        }

        when (currentState.mode) {
            SyncRoomMode.HOSTING_LAN -> {
                val snap = synchronized(stateLock) {
                    roomSnapshot = roomSnapshot.copy(playback = updatedPlayback, serverTimeMs = now)
                    roomSnapshot
                }
                publishSnapshotToUi(snap, status = track?.let { "已广播播放状态：${it.title}" })
                broadcastSse(snap)
            }
            SyncRoomMode.JOINED_LAN -> {
                val baseUrl = currentState.hostAddressUrl ?: return
                withContext(Dispatchers.IO) {
                    runCatching {
                        val req = Request.Builder()
                            .url("$baseUrl/api/sync/playback")
                            .header("X-Room-Code", currentState.roomCode)
                            .post(json.encodeToString(updatedPlayback).toRequestBody("application/json; charset=utf-8".toMediaType()))
                            .build()
                        okHttpClient.newCall(req).execute().use { resp ->
                            if (resp.isSuccessful) {
                                val text = resp.body?.string().orEmpty()
                                val snap = json.decodeFromString<SyncRoomSnapshot>(text)
                                synchronized(stateLock) {
                                    roomSnapshot = SyncRoomProtocol.mergeSnapshot(roomSnapshot, snap)
                                }
                                publishSnapshotToUi(roomSnapshot, status = track?.let { "已同步给房主：${it.title}" })
                            }
                        }
                    }.onFailure { err ->
                        _state.update { it.copy(lastError = LogRedactor.redact("同步播放状态失败：${err.message.orEmpty()}")) }
                    }
                }
            }
            SyncRoomMode.WEBSOCKET_RELAY -> {
                val relay = SyncRoomRelayMessage(
                    kind = "syncState",
                    roomCode = currentState.roomCode,
                    senderId = localMemberId,
                    senderName = currentState.localDisplayName,
                    playback = updatedPlayback
                )
                webSocket?.send(json.encodeToString(relay))
                _state.update { it.copy(playback = updatedPlayback) }
            }
            SyncRoomMode.IDLE -> Unit
        }
    }

    suspend fun sendChatMessage(text: String, isReaction: Boolean = false) {
        val clean = text.trim().take(200)
        val currentState = _state.value
        if (clean.isEmpty() || !currentState.isActive) return
        val chat = SyncRoomChatMessage(
            senderId = localMemberId,
            senderName = currentState.localDisplayName,
            text = clean,
            isReaction = isReaction,
            timestampMs = System.currentTimeMillis()
        )
        when (currentState.mode) {
            SyncRoomMode.HOSTING_LAN -> {
                val snap = synchronized(stateLock) {
                    val nextLogs = (roomSnapshot.chatMessages + chat).takeLast(SyncRoomProtocol.MAX_CHAT_LOG_SIZE)
                    roomSnapshot = roomSnapshot.copy(chatMessages = nextLogs, serverTimeMs = System.currentTimeMillis())
                    roomSnapshot
                }
                publishSnapshotToUi(snap)
                broadcastSse(snap)
            }
            SyncRoomMode.JOINED_LAN -> {
                val baseUrl = currentState.hostAddressUrl ?: return
                withContext(Dispatchers.IO) {
                    runCatching {
                        val req = Request.Builder()
                            .url("$baseUrl/api/sync/chat")
                            .header("X-Room-Code", currentState.roomCode)
                            .post(json.encodeToString(chat).toRequestBody("application/json; charset=utf-8".toMediaType()))
                            .build()
                        okHttpClient.newCall(req).execute().use { resp ->
                            if (resp.isSuccessful) {
                                val snap = json.decodeFromString<SyncRoomSnapshot>(resp.body?.string().orEmpty())
                                synchronized(stateLock) {
                                    roomSnapshot = SyncRoomProtocol.mergeSnapshot(roomSnapshot, snap)
                                }
                                publishSnapshotToUi(roomSnapshot)
                            }
                        }
                    }
                }
            }
            SyncRoomMode.WEBSOCKET_RELAY -> {
                val relay = SyncRoomRelayMessage(
                    kind = if (isReaction) "reaction" else "chat",
                    roomCode = currentState.roomCode,
                    senderId = localMemberId,
                    senderName = currentState.localDisplayName,
                    chat = chat
                )
                webSocket?.send(json.encodeToString(relay))
                val snap = synchronized(stateLock) {
                    val nextLogs = (roomSnapshot.chatMessages + chat).takeLast(SyncRoomProtocol.MAX_CHAT_LOG_SIZE)
                    roomSnapshot = roomSnapshot.copy(chatMessages = nextLogs)
                    roomSnapshot
                }
                publishSnapshotToUi(snap)
            }
            SyncRoomMode.IDLE -> Unit
        }
    }

    fun leaveRoom() {
        val current = _state.value
        if (current.mode == SyncRoomMode.JOINED_LAN && current.hostAddressUrl != null) {
            val base = current.hostAddressUrl
            val code = current.roomCode
            scope.launch {
                runCatching {
                    val body = json.encodeToString(
                        SyncRoomJoinRequest(code, localMemberId, current.localDisplayName)
                    )
                    val req = Request.Builder()
                        .url("$base/api/sync/leave")
                        .header("X-Room-Code", code)
                        .post(body.toRequestBody("application/json; charset=utf-8".toMediaType()))
                        .build()
                    okHttpClient.newCall(req).execute().close()
                }
            }
        }
        acceptJob?.cancel()
        acceptJob = null
        guestJob?.cancel()
        guestJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
        for (client in sseClients) {
            client.channel.close()
            runCatching { client.socket.close() }
        }
        sseClients.clear()
        synchronized(authLock) {
            consecutiveAuthFailures = 0
            authLockedUntilMs = 0L
        }
        webSocket?.close(1000, "leave")
        webSocket = null
        _state.update {
            it.copy(
                mode = SyncRoomMode.IDLE,
                roomCode = "",
                hostAddressUrl = null,
                boundPort = null,
                members = emptyList(),
                chatMessages = emptyList(),
                lastDriftSeconds = null,
                statusMessage = null,
                lastError = null
            )
        }
    }

    // ==================== Guest SSE + Polling Loop ====================

    private fun startGuestSyncLoop(baseUrl: String, code: String) {
        guestJob?.cancel()
        guestJob = scope.launch {
            while (isActive && _state.value.mode == SyncRoomMode.JOINED_LAN) {
                val sseConnected = runCatching { consumeSseStream(baseUrl, code) }.isSuccess
                if (!isActive || _state.value.mode != SyncRoomMode.JOINED_LAN) break
                if (!sseConnected) {
                    // Fallback HTTP poll before retrying SSE
                    pollHostStateOnce(baseUrl, code)
                    delay(1_200L)
                } else {
                    delay(500L)
                }
            }
        }
    }

    private fun consumeSseStream(baseUrl: String, code: String) {
        val req = Request.Builder()
            .url("$baseUrl/api/sync/events")
            .header("Accept", "text/event-stream")
            .header("X-Room-Code", code)
            .get()
            .build()
        okHttpClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) error("SSE failed HTTP ${resp.code}")
            val stream = resp.body?.byteStream() ?: error("Empty SSE stream")
            BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                while (_state.value.mode == SyncRoomMode.JOINED_LAN) {
                    val line = reader.readLine() ?: break
                    if (line.startsWith("data:")) {
                        val payload = line.removePrefix("data:").trim()
                        if (payload.isNotEmpty()) {
                            runCatching {
                                val snap = json.decodeFromString<SyncRoomSnapshot>(payload)
                                applyIncomingSnapshot(snap)
                            }
                        }
                    }
                }
            }
        }
    }

    private fun pollHostStateOnce(baseUrl: String, code: String) {
        runCatching {
            val req = Request.Builder()
                .url("$baseUrl/api/sync/state")
                .header("X-Room-Code", code)
                .get()
                .build()
            okHttpClient.newCall(req).execute().use { resp ->
                if (resp.isSuccessful) {
                    val snap = json.decodeFromString<SyncRoomSnapshot>(resp.body?.string().orEmpty())
                    applyIncomingSnapshot(snap)
                }
            }
        }
    }

    private fun handleRelayMessage(msg: SyncRoomRelayMessage) {
        if (msg.senderId == localMemberId) return
        val merged = synchronized(stateLock) {
            var next = roomSnapshot
            msg.snapshot?.let { next = SyncRoomProtocol.mergeSnapshot(next, it) }
            msg.playback?.let { pb ->
                next = next.copy(playback = SyncRoomProtocol.pickNewerPlayback(next.playback, pb))
            }
            msg.chat?.let { c ->
                val sanitizedChat = c.copy(
                    senderName = c.senderName.trim().take(SyncRoomProtocol.MAX_MEMBER_NAME_LENGTH).ifEmpty { "好友" },
                    text = c.text.trim().take(SyncRoomProtocol.MAX_CHAT_TEXT_LENGTH)
                )
                val list = (next.chatMessages + sanitizedChat).distinctBy { it.id }.takeLast(SyncRoomProtocol.MAX_CHAT_LOG_SIZE)
                next = next.copy(chatMessages = list)
            }
            roomSnapshot = next
            next
        }
        applyIncomingSnapshot(merged)
    }

    private fun applyIncomingSnapshot(incoming: SyncRoomSnapshot) {
        val (prevPlayback, merged) = synchronized(stateLock) {
            val prev = roomSnapshot.playback
            val m = SyncRoomProtocol.mergeSnapshot(roomSnapshot, incoming)
            roomSnapshot = m
            prev to m
        }
        val pb = merged.playback
        val drift = SyncRoomProtocol.calculateDrift(
            remotePositionSec = pb.positionSeconds,
            remoteUpdatedAtMs = pb.updatedAtMs,
            isPlaying = pb.isPlaying,
            localPositionSec = localPositionProvider()
        )
        val trackChanged = pb.track?.stableKey != prevPlayback.track?.stableKey
        val playStateChanged = pb.isPlaying != prevPlayback.isPlaying
        val isFromRemote = pb.updatedByMemberId.isNotEmpty() && pb.updatedByMemberId != localMemberId

        publishSnapshotToUi(
            snapshot = merged,
            driftSec = drift.driftSeconds,
            status = if (isFromRemote && pb.track != null && (trackChanged || playStateChanged)) {
                "已同步 ${pb.updatedByName} 的播放：${pb.track.title}"
            } else {
                _state.value.statusMessage
            }
        )

        if (isFromRemote && (trackChanged || playStateChanged || drift.shouldSeek)) {
            isApplyingRemoteEvent = true
            runCatching {
                onApplyRemotePlayback?.invoke(
                    pb.track,
                    pb.isPlaying,
                    drift.expectedRemotePositionSec,
                    trackChanged || drift.shouldSeek
                )
            }
            scope.launch {
                delay(450L)
                isApplyingRemoteEvent = false
            }
        }
    }

    private fun publishSnapshotToUi(
        snapshot: SyncRoomSnapshot,
        driftSec: Double? = _state.value.lastDriftSeconds,
        status: String? = _state.value.statusMessage
    ) {
        _state.update {
            it.copy(
                playback = snapshot.playback,
                members = snapshot.members,
                chatMessages = snapshot.chatMessages,
                lastDriftSeconds = driftSec,
                statusMessage = status
            )
        }
    }

    // ==================== Host Embedded HTTP/SSE Server ====================

    private suspend fun handleHostClient(socket: Socket) {
        var keepOpenForSse = false
        try {
            socket.soTimeout = 15_000
            val input = BufferedInputStream(socket.getInputStream())
            val output = socket.getOutputStream()

            val headerBytes = readUntilHeadersEnd(input) ?: return
            val lines = headerBytes.toString(Charsets.ISO_8859_1).split("\r\n")
            val reqLine = lines.firstOrNull()?.split(" ") ?: return
            if (reqLine.size < 2) return
            val method = reqLine[0].uppercase()
            val rawTarget = reqLine[1]
            val path = rawTarget.substringBefore('?')

            val headers = mutableMapOf<String, String>()
            for (line in lines.drop(1)) {
                val idx = line.indexOf(':')
                if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }

            // DNS-rebinding defense: reject missing, empty, or non-private Host headers
            val rawHost = headers["host"].orEmpty()
            val hostOnly = LanDeviceHandoffProtocol.extractHostFromHeader(rawHost)
            if (hostOnly.isEmpty() || !LanDeviceHandoffProtocol.isPrivateLanHost(hostOnly)) {
                writeHttpResponse(output, 403, "Forbidden", "text/plain; charset=utf-8", "Forbidden Host".toByteArray())
                return
            }

            if (method == "POST") {
                if (!LanDeviceHandoffProtocol.isAllowedSameOrigin(headers["origin"], rawHost)) {
                    writeHttpResponse(output, 403, "Forbidden", "application/json; charset=utf-8", """{"error":"cross_origin_forbidden"}""".toByteArray())
                    return
                }
                if (!LanDeviceHandoffProtocol.isJsonContentType(headers["content-type"])) {
                    writeHttpResponse(output, 415, "Unsupported Media Type", "application/json; charset=utf-8", """{"error":"unsupported_content_type"}""".toByteArray())
                    return
                }
            }

            val expectedCode = synchronized(stateLock) { roomSnapshot.roomCode }
            val suppliedCode = headers["x-room-code"]?.trim().orEmpty()
            when (val auth = verifyRoomCodeWithLockout(suppliedCode, expectedCode)) {
                RoomCodeCheckResult.Valid -> Unit
                RoomCodeCheckResult.Invalid -> {
                    writeHttpResponse(output, 403, "Forbidden", "application/json; charset=utf-8", """{"error":"invalid_room_code"}""".toByteArray())
                    return
                }
                is RoomCodeCheckResult.Locked -> {
                    writeHttpResponse(
                        output,
                        429,
                        "Too Many Requests",
                        "application/json; charset=utf-8",
                        """{"error":"locked","retryAfter":${auth.retryAfterSeconds}}""".toByteArray()
                    )
                    return
                }
            }

            val contentLength = headers["content-length"]?.toIntOrNull()?.coerceAtLeast(0) ?: 0
            if (contentLength > SyncRoomProtocol.MAX_HTTP_BODY_BYTES) {
                writeHttpResponse(output, 413, "Payload Too Large", "text/plain; charset=utf-8", "Payload Too Large".toByteArray())
                return
            }
            val bodyBytes = if (contentLength > 0) readExactBytes(input, contentLength) else ByteArray(0)

            when {
                method == "GET" && path == "/api/sync/state" -> {
                    val snap = synchronized(stateLock) { roomSnapshot.copy(serverTimeMs = System.currentTimeMillis()) }
                    writeHttpResponse(output, 200, "OK", "application/json; charset=utf-8", json.encodeToString(snap).toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/api/sync/events" -> {
                    keepOpenForSse = true
                    socket.soTimeout = 0
                    val sseHeader = buildString {
                        append("HTTP/1.1 200 OK\r\n")
                        append("Content-Type: text/event-stream; charset=utf-8\r\n")
                        append("Cache-Control: no-cache\r\n")
                        append("Connection: keep-alive\r\n\r\n")
                    }
                    val initialSnap = synchronized(stateLock) { roomSnapshot }
                    val initialBytes = sseHeader.toByteArray(Charsets.ISO_8859_1) +
                        "data: ${json.encodeToString(initialSnap)}\n\n".toByteArray(Charsets.UTF_8)
                    if (!writeFrameWithTimeout(socket, output, initialBytes)) {
                        runCatching { socket.close() }
                        return
                    }
                    val handle = SseClientHandle(socket)
                    sseClients.add(handle)
                    try {
                        while (!socket.isClosed && _state.value.mode == SyncRoomMode.HOSTING_LAN) {
                            val receiveResult = withTimeoutOrNull(SSE_KEEPALIVE_INTERVAL_MS) {
                                handle.channel.receiveCatching()
                            }
                            val payload = when {
                                receiveResult == null -> ": keepalive\n\n".toByteArray(Charsets.UTF_8)
                                receiveResult.isClosed -> break
                                else -> receiveResult.getOrNull() ?: break
                            }
                            if (!writeFrameWithTimeout(socket, output, payload)) break
                        }
                    } finally {
                        sseClients.remove(handle)
                        handle.channel.close()
                        runCatching { socket.close() }
                    }
                }
                method == "POST" && path == "/api/sync/join" -> {
                    val req = json.decodeFromString<SyncRoomJoinRequest>(bodyBytes.toString(Charsets.UTF_8))
                    val now = System.currentTimeMillis()
                    val cleanName = req.memberName.trim().take(SyncRoomProtocol.MAX_MEMBER_NAME_LENGTH).ifEmpty { "好友" }
                    val snap = synchronized(stateLock) {
                        val existingWithoutSelf = roomSnapshot.members.filterNot { it.id == req.memberId }
                        if (existingWithoutSelf.size >= SyncRoomProtocol.MAX_ROOM_MEMBERS) {
                            null
                        } else {
                            val member = SyncRoomMember(
                                id = req.memberId,
                                name = cleanName,
                                isHost = false,
                                lastSeenMs = now
                            )
                            val updatedMembers = existingWithoutSelf + member
                            roomSnapshot = roomSnapshot.copy(members = updatedMembers, serverTimeMs = now)
                            roomSnapshot
                        }
                    }
                    if (snap == null) {
                        writeHttpResponse(output, 403, "Forbidden", "application/json; charset=utf-8", """{"error":"room_full"}""".toByteArray())
                        return
                    }
                    publishSnapshotToUi(snap, status = "$cleanName 加入了房间（当前 ${snap.members.size} 人）")
                    broadcastSse(snap)
                    writeHttpResponse(output, 200, "OK", "application/json; charset=utf-8", json.encodeToString(snap).toByteArray(Charsets.UTF_8))
                }
                method == "POST" && path == "/api/sync/leave" -> {
                    val req = json.decodeFromString<SyncRoomJoinRequest>(bodyBytes.toString(Charsets.UTF_8))
                    val cleanName = req.memberName.trim().take(SyncRoomProtocol.MAX_MEMBER_NAME_LENGTH).ifEmpty { "好友" }
                    val snap = synchronized(stateLock) {
                        val updatedMembers = roomSnapshot.members.filterNot { it.id == req.memberId }
                        roomSnapshot = roomSnapshot.copy(members = updatedMembers, serverTimeMs = System.currentTimeMillis())
                        roomSnapshot
                    }
                    publishSnapshotToUi(snap, status = "$cleanName 离开了房间")
                    broadcastSse(snap)
                    writeHttpResponse(output, 200, "OK", "application/json; charset=utf-8", """{"ok":true}""".toByteArray())
                }
                method == "POST" && path == "/api/sync/playback" -> {
                    val pb = json.decodeFromString<SyncRoomPlaybackState>(bodyBytes.toString(Charsets.UTF_8)).sanitized()
                    val snap = synchronized(stateLock) {
                        val bumped = pb.copy(stateVersion = maxOf(pb.stateVersion, roomSnapshot.playback.stateVersion + 1L))
                        roomSnapshot = roomSnapshot.copy(playback = bumped, serverTimeMs = System.currentTimeMillis())
                        roomSnapshot
                    }
                    applyIncomingSnapshot(snap)
                    broadcastSse(snap)
                    writeHttpResponse(output, 200, "OK", "application/json; charset=utf-8", json.encodeToString(snap).toByteArray(Charsets.UTF_8))
                }
                method == "POST" && path == "/api/sync/chat" -> {
                    val rawMsg = json.decodeFromString<SyncRoomChatMessage>(bodyBytes.toString(Charsets.UTF_8))
                    val sanitizedMsg = rawMsg.copy(
                        senderName = rawMsg.senderName.trim().take(SyncRoomProtocol.MAX_MEMBER_NAME_LENGTH).ifEmpty { "好友" },
                        text = rawMsg.text.trim().take(SyncRoomProtocol.MAX_CHAT_TEXT_LENGTH)
                    )
                    if (sanitizedMsg.text.isEmpty()) {
                        writeHttpResponse(output, 400, "Bad Request", "application/json; charset=utf-8", """{"error":"empty_message"}""".toByteArray())
                        return
                    }
                    val snap = synchronized(stateLock) {
                        val nextLogs = (roomSnapshot.chatMessages + sanitizedMsg)
                            .distinctBy { it.id }
                            .takeLast(SyncRoomProtocol.MAX_CHAT_LOG_SIZE)
                        roomSnapshot = roomSnapshot.copy(chatMessages = nextLogs, serverTimeMs = System.currentTimeMillis())
                        roomSnapshot
                    }
                    publishSnapshotToUi(snap)
                    broadcastSse(snap)
                    writeHttpResponse(output, 200, "OK", "application/json; charset=utf-8", json.encodeToString(snap).toByteArray(Charsets.UTF_8))
                }
                else -> {
                    writeHttpResponse(output, 404, "Not Found", "text/plain; charset=utf-8", "Not Found".toByteArray())
                }
            }
        } catch (_: Throwable) {
            // Ignore malformed client drops
        } finally {
            if (!keepOpenForSse) {
                runCatching { socket.close() }
            }
        }
    }

    private sealed interface RoomCodeCheckResult {
        data object Valid : RoomCodeCheckResult
        data object Invalid : RoomCodeCheckResult
        data class Locked(val retryAfterSeconds: Int) : RoomCodeCheckResult
    }

    private fun verifyRoomCodeWithLockout(suppliedCode: String, expectedCode: String): RoomCodeCheckResult = synchronized(authLock) {
        if (expectedCode.isEmpty()) return RoomCodeCheckResult.Valid
        val now = System.currentTimeMillis()
        if (authLockedUntilMs > now) {
            val remaining = ((authLockedUntilMs - now + 999L) / 1000L).toInt().coerceAtLeast(1)
            return RoomCodeCheckResult.Locked(remaining)
        }
        if (LanDeviceHandoffProtocol.constantTimeEquals(suppliedCode.uppercase(), expectedCode.uppercase())) {
            consecutiveAuthFailures = 0
            authLockedUntilMs = 0L
            return RoomCodeCheckResult.Valid
        }
        consecutiveAuthFailures++
        if (consecutiveAuthFailures >= MAX_ROOM_CODE_FAILURES) {
            authLockedUntilMs = now + ROOM_CODE_LOCKOUT_MS
            consecutiveAuthFailures = 0
            return RoomCodeCheckResult.Locked((ROOM_CODE_LOCKOUT_MS / 1000L).toInt())
        }
        RoomCodeCheckResult.Invalid
    }

    private suspend fun writeFrameWithTimeout(socket: Socket, output: OutputStream, frame: ByteArray): Boolean {
        val watchdog = scope.launch {
            delay(SSE_WRITE_TIMEOUT_MS)
            runCatching { socket.close() }
        }
        return try {
            withContext(Dispatchers.IO) {
                output.write(frame)
                output.flush()
            }
            true
        } catch (_: Throwable) {
            false
        } finally {
            watchdog.cancel()
        }
    }

    private fun broadcastSse(snapshot: SyncRoomSnapshot) {
        if (sseClients.isEmpty()) return
        val frame = "data: ${json.encodeToString(snapshot)}\n\n".toByteArray(Charsets.UTF_8)
        for (client in sseClients) {
            val result = client.channel.trySend(frame)
            if (result.isClosed) {
                sseClients.remove(client)
                runCatching { client.socket.close() }
            }
        }
    }

    private fun readUntilHeadersEnd(input: BufferedInputStream): ByteArray? {
        val baos = ByteArrayOutputStream()
        var state = 0
        while (baos.size() < 16 * 1024) {
            val b = input.read()
            if (b == -1) return null
            baos.write(b)
            state = when (state) {
                0 -> if (b == '\r'.code) 1 else 0
                1 -> if (b == '\n'.code) 2 else if (b == '\r'.code) 1 else 0
                2 -> if (b == '\r'.code) 3 else 0
                3 -> if (b == '\n'.code) return baos.toByteArray() else 0
                else -> 0
            }
        }
        return null
    }

    private fun readExactBytes(input: BufferedInputStream, count: Int): ByteArray {
        val buf = ByteArray(count)
        var offset = 0
        while (offset < count) {
            val n = input.read(buf, offset, count - offset)
            if (n <= 0) break
            offset += n
        }
        return if (offset == count) buf else buf.copyOf(offset)
    }

    private fun writeHttpResponse(
        output: OutputStream,
        status: Int,
        reason: String,
        contentType: String,
        body: ByteArray
    ) {
        val header = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: $contentType\r\n")
            append("Content-Length: ${body.size}\r\n")
            append("Connection: close\r\n\r\n")
        }
        output.write(header.toByteArray(Charsets.ISO_8859_1))
        output.write(body)
        output.flush()
    }

    companion object {
        private const val MAX_CONCURRENT_CLIENTS = 32
        private const val SSE_CHANNEL_CAPACITY = 16
        private const val SSE_KEEPALIVE_INTERVAL_MS = 15_000L
        private const val SSE_WRITE_TIMEOUT_MS = 5_000L
        private const val MAX_ROOM_CODE_FAILURES = 5
        private const val ROOM_CODE_LOCKOUT_MS = 30_000L
    }
}
