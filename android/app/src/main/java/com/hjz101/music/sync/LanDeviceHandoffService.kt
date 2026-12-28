package com.hjz101.music.sync

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import com.hjz101.music.model.Track
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.security.SecureRandom
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID
import java.util.concurrent.Semaphore

// MARK: - Protocol Models (wire-compatible with iOS/macOS LANDeviceHandoffProtocol.swift)

@Serializable
enum class HandoffDeviceRole(val wireValue: String, val displayName: String) {
    @SerialName("ios") IOS("ios", "iPhone"),
    @SerialName("macOS") MAC_OS("macOS", "Mac"),
    @SerialName("iPadOS") IPAD_OS("iPadOS", "iPad"),
    @SerialName("android") ANDROID("android", "Android");

    companion object {
        fun fromWire(raw: String?): HandoffDeviceRole =
            entries.firstOrNull { it.wireValue.equals(raw, ignoreCase = true) } ?: ANDROID
    }
}

@Serializable
data class HandoffDeviceInfo(
    val deviceId: String,
    val name: String,
    val role: HandoffDeviceRole = HandoffDeviceRole.ANDROID,
    val host: String,
    val port: Int,
    val nowPlayingTitle: String? = null,
    val nowPlayingArtist: String? = null,
    val isPlaying: Boolean = false
)

sealed interface HandoffCommand {
    data object Ping : HandoffCommand
    data class HandoffPlay(val track: Track, val positionSeconds: Double, val autoplay: Boolean = true) : HandoffCommand
    data object TogglePlayPause : HandoffCommand
    data object NextTrack : HandoffCommand
    data object PreviousTrack : HandoffCommand
    data class Seek(val seconds: Double) : HandoffCommand
    data class SetVolume(val volume: Float) : HandoffCommand
    data object RequestStatus : HandoffCommand

    fun shortDescription(): String = when (this) {
        Ping -> "心跳探测"
        is HandoffPlay -> "接力播放「${track.title}」"
        TogglePlayPause -> "切换播放/暂停"
        NextTrack -> "下一首"
        PreviousTrack -> "上一首"
        is Seek -> {
            val s = seconds.takeIf { it.isFinite() }?.toInt()?.coerceAtLeast(0) ?: 0
            "跳转至 %d:%02d".format(s / 60, s % 60)
        }
        is SetVolume -> "音量 ${(volume.coerceIn(0f, 1f) * 100).toInt()}%"
        RequestStatus -> "查询播放状态"
    }
}

data class HandoffEnvelope(
    val version: Int = LanDeviceHandoffProtocol.PROTOCOL_VERSION,
    val senderDeviceId: String,
    val senderName: String,
    val senderRole: HandoffDeviceRole = HandoffDeviceRole.ANDROID,
    val pairCode: String? = null,
    val timestamp: String = Instant.now().truncatedTo(ChronoUnit.SECONDS).toString(),
    val command: HandoffCommand
) {
    fun verifyPairCode(expected: String?): Boolean {
        val cleanExpected = expected?.trim().orEmpty()
        if (cleanExpected.isEmpty()) return true
        val candidate = pairCode?.trim().orEmpty()
        if (candidate.isEmpty()) return false
        return LanDeviceHandoffProtocol.constantTimeEquals(candidate, cleanExpected)
    }
}

@Serializable
data class HandoffStatusResponse(
    val ok: Boolean,
    val message: String,
    val device: HandoffDeviceInfo? = null,
    val positionSeconds: Double? = null,
    val durationSeconds: Double? = null
)

// MARK: - Codec & Framing (100% compatible with iOS Swift Codable JSON + HTTP/1.1 + 4-byte length prefix)

object LanDeviceHandoffProtocol {
    const val NSD_SERVICE_TYPE = "_xinran-handoff._tcp."
    const val BONJOUR_SERVICE_TYPE = "_xinran-handoff._tcp"
    const val DEFAULT_PORT = 8197
    const val API_PATH = "/api/handoff"
    const val PROTOCOL_VERSION = 1
    const val MAX_PAYLOAD_BYTES = 256 * 1024

    private val secureRandom = SecureRandom()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun encodeEnvelope(envelope: HandoffEnvelope): ByteArray {
        val cmdJson = encodeCommandJson(envelope.command)
        val root = buildJsonObject {
            put("version", envelope.version)
            put("senderDeviceId", envelope.senderDeviceId)
            put("senderName", envelope.senderName)
            put("senderRole", envelope.senderRole.wireValue)
            envelope.pairCode?.trim()?.takeIf { it.isNotEmpty() }?.let { put("pairCode", it) }
            put("timestamp", envelope.timestamp)
            put("command", cmdJson)
        }
        return root.toString().toByteArray(Charsets.UTF_8)
    }

    fun decodeEnvelope(data: ByteArray): HandoffEnvelope {
        if (data.size > MAX_PAYLOAD_BYTES) throw IllegalArgumentException("Payload exceeds 256 KB limit")
        val root = json.parseToJsonElement(data.toString(Charsets.UTF_8)).jsonObject
        val version = (root["version"] as? JsonPrimitive)?.contentOrNull?.toIntOrNull() ?: PROTOCOL_VERSION
        val senderDeviceId = (root["senderDeviceId"] as? JsonPrimitive)?.contentOrNull
            ?: throw IllegalArgumentException("Missing senderDeviceId")
        val senderName = (root["senderName"] as? JsonPrimitive)?.contentOrNull ?: "Unknown Device"
        val senderRole = HandoffDeviceRole.fromWire((root["senderRole"] as? JsonPrimitive)?.contentOrNull)
        val pairCode = (root["pairCode"] as? JsonPrimitive)?.contentOrNull
        val timestamp = (root["timestamp"] as? JsonPrimitive)?.contentOrNull
            ?: Instant.now().truncatedTo(ChronoUnit.SECONDS).toString()
        val cmdObj = root["command"]?.jsonObject ?: throw IllegalArgumentException("Missing command")
        val command = decodeCommandJson(cmdObj)
        return HandoffEnvelope(version, senderDeviceId, senderName, senderRole, pairCode, timestamp, command)
    }

    fun encodeResponse(response: HandoffStatusResponse): ByteArray =
        json.encodeToString(response).toByteArray(Charsets.UTF_8)

    fun decodeResponse(data: ByteArray): HandoffStatusResponse {
        if (data.size > MAX_PAYLOAD_BYTES) throw IllegalArgumentException("Response exceeds 256 KB limit")
        return json.decodeFromString(data.toString(Charsets.UTF_8))
    }

    private fun encodeCommandJson(command: HandoffCommand): JsonObject = when (command) {
        HandoffCommand.Ping -> buildJsonObject { put("ping", buildJsonObject {}) }
        HandoffCommand.TogglePlayPause -> buildJsonObject { put("togglePlayPause", buildJsonObject {}) }
        HandoffCommand.NextTrack -> buildJsonObject { put("nextTrack", buildJsonObject {}) }
        HandoffCommand.PreviousTrack -> buildJsonObject { put("previousTrack", buildJsonObject {}) }
        HandoffCommand.RequestStatus -> buildJsonObject { put("requestStatus", buildJsonObject {}) }
        is HandoffCommand.Seek -> buildJsonObject {
            put("seek", buildJsonObject { put("seconds", command.seconds) })
        }
        is HandoffCommand.SetVolume -> buildJsonObject {
            put("setVolume", buildJsonObject { put("_0", command.volume) })
        }
        is HandoffCommand.HandoffPlay -> buildJsonObject {
            put(
                "handoffPlay",
                buildJsonObject {
                    put("track", WireTrackSerializer.toJsonObject(command.track.copy(rawPayloadJson = null)))
                    put("positionSeconds", command.positionSeconds)
                    put("autoplay", command.autoplay)
                }
            )
        }
    }

    private fun decodeCommandJson(obj: JsonObject): HandoffCommand = when {
        "ping" in obj -> HandoffCommand.Ping
        "togglePlayPause" in obj -> HandoffCommand.TogglePlayPause
        "nextTrack" in obj -> HandoffCommand.NextTrack
        "previousTrack" in obj -> HandoffCommand.PreviousTrack
        "requestStatus" in obj -> HandoffCommand.RequestStatus
        "seek" in obj -> {
            val inner = obj["seek"]?.jsonObject
            val secs = (inner?.get("seconds") as? JsonPrimitive)?.doubleOrNull ?: 0.0
            HandoffCommand.Seek(secs)
        }
        "setVolume" in obj -> {
            val inner = obj["setVolume"]?.jsonObject
            val vol = (inner?.get("_0") as? JsonPrimitive)?.floatOrNull
                ?: (inner?.get("volume") as? JsonPrimitive)?.floatOrNull
                ?: 1f
            HandoffCommand.SetVolume(vol.coerceIn(0f, 1f))
        }
        "handoffPlay" in obj -> {
            val inner = obj["handoffPlay"]?.jsonObject ?: throw IllegalArgumentException("Invalid handoffPlay")
            val trackObj = inner["track"]?.jsonObject ?: throw IllegalArgumentException("Missing track in handoffPlay")
            val track = WireTrackSerializer.fromJsonObject(trackObj)
            val pos = (inner["positionSeconds"] as? JsonPrimitive)?.doubleOrNull ?: 0.0
            val autoplay = (inner["autoplay"] as? JsonPrimitive)?.booleanOrNull ?: true
            HandoffCommand.HandoffPlay(track, pos, autoplay)
        }
        else -> throw IllegalArgumentException("Unknown handoff command keys: ${obj.keys}")
    }

    fun encodeLengthPrefixedFrame(payload: ByteArray): ByteArray {
        if (payload.size > MAX_PAYLOAD_BYTES) throw IllegalArgumentException("Frame too large")
        val len = payload.size
        val out = ByteArray(4 + len)
        out[0] = ((len ushr 24) and 0xFF).toByte()
        out[1] = ((len ushr 16) and 0xFF).toByte()
        out[2] = ((len ushr 8) and 0xFF).toByte()
        out[3] = (len and 0xFF).toByte()
        System.arraycopy(payload, 0, out, 4, len)
        return out
    }

    fun decodeLengthPrefixedFrame(buffer: ByteArray): Pair<ByteArray, Int>? {
        if (buffer.size < 4) return null
        val len = ((buffer[0].toInt() and 0xFF) shl 24) or
            ((buffer[1].toInt() and 0xFF) shl 16) or
            ((buffer[2].toInt() and 0xFF) shl 8) or
            (buffer[3].toInt() and 0xFF)
        if (len < 0 || len > MAX_PAYLOAD_BYTES || buffer.size < 4 + len) return null
        return buffer.copyOfRange(4, 4 + len) to (4 + len)
    }

    fun extractHostFromHeader(rawHost: String): String {
        val trimmed = rawHost.trim()
        if (trimmed.isEmpty()) return ""
        return if (trimmed.startsWith("[")) {
            trimmed.substringAfter('[').substringBefore(']')
        } else {
            trimmed.substringBefore(':')
        }
    }

    /**
     * CSRF / cross-origin defense for embedded LAN HTTP servers:
     * - Absent `Origin` header is allowed (native apps / non-browser clients).
     * - Present `Origin` must be `http`/`https` with a private LAN host matching the request's `Host` (host + port).
     */
    fun isAllowedSameOrigin(originHeader: String?, hostHeader: String?): Boolean {
        val rawOrigin = originHeader?.trim().orEmpty()
        if (rawOrigin.isEmpty()) return true
        if (rawOrigin.equals("null", ignoreCase = true)) return false
        val originUri = runCatching { URI(rawOrigin) }.getOrNull() ?: return false
        val scheme = originUri.scheme?.lowercase() ?: return false
        if (scheme != "http" && scheme != "https") return false
        val originHost = originUri.host?.trim()?.lowercase()?.removePrefix("[")?.removeSuffix("]")
            ?.takeIf { it.isNotEmpty() } ?: return false
        if (!isPrivateLanHost(originHost)) return false

        val rawHost = hostHeader?.trim().orEmpty()
        if (rawHost.isEmpty()) return false
        val reqHost = extractHostFromHeader(rawHost).lowercase()
        if (reqHost != originHost) return false

        val reqPort = extractPortFromHostHeader(rawHost) ?: if (scheme == "https") 443 else 80
        val originPort = if (originUri.port > 0) originUri.port else if (scheme == "https") 443 else 80
        return reqPort == originPort
    }

    private fun extractPortFromHostHeader(rawHost: String): Int? {
        val trimmed = rawHost.trim()
        return if (trimmed.startsWith("[")) {
            val rest = trimmed.substringAfter(']', "")
            if (rest.startsWith(":")) rest.substring(1).toIntOrNull() else null
        } else if (trimmed.contains(':')) {
            trimmed.substringAfter(':').toIntOrNull()
        } else {
            null
        }
    }

    fun isJsonContentType(contentTypeHeader: String?): Boolean {
        val raw = contentTypeHeader?.trim()?.lowercase().orEmpty()
        return raw == "application/json" || raw.startsWith("application/json;")
    }

    fun isPrivateLanHost(host: String): Boolean {
        val clean = host.trim().lowercase().removePrefix("[").removeSuffix("]")
        if (clean == "localhost" || clean == "127.0.0.1" || clean == "::1") return true
        if (clean.endsWith(".local")) return true
        val parts = clean.split('.')
        if (parts.size == 4) {
            val octets = parts.map { it.toIntOrNull() ?: return false }
            if (octets.any { it !in 0..255 }) return false
            val a = octets[0]
            val b = octets[1]
            return a == 10 ||
                (a == 172 && b in 16..31) ||
                (a == 192 && b == 168) ||
                (a == 169 && b == 254) ||
                (a == 100 && b in 64..127)
        }
        return false
    }

    fun parseManualEndpoint(raw: String, defaultPort: Int = DEFAULT_PORT): Pair<String, Int>? {
        var trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        if (trimmed.startsWith("http://", ignoreCase = true)) {
            trimmed = trimmed.substring("http://".length)
        } else if (trimmed.startsWith("https://", ignoreCase = true)) {
            return null
        }
        trimmed = trimmed.substringBefore('/')
        if (trimmed.isEmpty() || trimmed.contains('@')) return null

        val host: String
        val port: Int
        if (trimmed.startsWith("[")) {
            val close = trimmed.indexOf(']')
            if (close < 0) return null
            host = trimmed.substring(1, close)
            val rest = trimmed.substring(close + 1)
            port = if (rest.isEmpty()) defaultPort
            else if (rest.startsWith(":")) rest.substring(1).toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            else return null
        } else if (trimmed.count { it == ':' } == 1) {
            host = trimmed.substringBefore(':')
            port = trimmed.substringAfter(':').toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        } else {
            host = trimmed
            port = defaultPort
        }
        if (!isPrivateLanHost(host)) return null
        return host to port
    }

    fun generatePairCode(): String {
        val value = secureRandom.nextInt(10_000)
        return "%04d".format(value)
    }

    fun constantTimeEquals(a: String, b: String): Boolean {
        val ab = a.toByteArray(Charsets.UTF_8)
        val bb = b.toByteArray(Charsets.UTF_8)
        if (ab.size != bb.size) return false
        var diff = 0
        for (i in ab.indices) diff = diff or (ab[i].toInt() xor bb[i].toInt())
        return diff == 0
    }

    fun resolveLocalLanIpv4(): String? = runCatching {
        val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
        var fallback: String? = null
        for (ni in interfaces) {
            if (!ni.isUp || ni.isLoopback) continue
            for (addr in ni.inetAddresses) {
                if (addr is Inet4Address && !addr.isLoopbackAddress) {
                    val ip = addr.hostAddress ?: continue
                    if (isPrivateLanHost(ip)) {
                        if (ni.name.startsWith("wlan") || ni.name == "en0") return ip
                        if (fallback == null) fallback = ip
                    }
                }
            }
        }
        fallback
    }.getOrNull()
}

// MARK: - Android NsdManager Discovery/Registration + HTTP/JSON Handoff Service

data class LanHandoffServiceState(
    val isRunning: Boolean = false,
    val localHost: String? = null,
    val boundPort: Int? = null,
    val pairCode: String = "",
    val requirePairCode: Boolean = true,
    val peers: List<HandoffDeviceInfo> = emptyList(),
    val lastEvent: String? = null,
    val lastError: String? = null
)

class LanDeviceHandoffService(
    private val context: Context? = null,
    val deviceId: String = UUID.randomUUID().toString(),
    val deviceName: String = "Xinran Android"
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val clientSemaphore = Semaphore(MAX_CONCURRENT_CLIENTS)
    private val authLock = Any()
    private var consecutiveAuthFailures = 0
    private var authLockedUntilMs = 0L
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private var nsdManager: NsdManager? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null

    private val _state = MutableStateFlow(
        LanHandoffServiceState(pairCode = LanDeviceHandoffProtocol.generatePairCode())
    )
    val state: StateFlow<LanHandoffServiceState> = _state.asStateFlow()

    var statusProvider: () -> HandoffStatusResponse = {
        HandoffStatusResponse(
            ok = true,
            message = "OK",
            device = HandoffDeviceInfo(
                deviceId = deviceId,
                name = deviceName,
                role = HandoffDeviceRole.ANDROID,
                host = _state.value.localHost ?: "127.0.0.1",
                port = _state.value.boundPort ?: LanDeviceHandoffProtocol.DEFAULT_PORT
            )
        )
    }
    var onCommandReceived: suspend (HandoffEnvelope) -> HandoffStatusResponse = { statusProvider() }

    fun setRequirePairCode(required: Boolean) {
        synchronized(authLock) {
            consecutiveAuthFailures = 0
            authLockedUntilMs = 0L
        }
        _state.value = _state.value.copy(requirePairCode = required)
    }

    fun regeneratePairCode() {
        synchronized(authLock) {
            consecutiveAuthFailures = 0
            authLockedUntilMs = 0L
        }
        _state.value = _state.value.copy(pairCode = LanDeviceHandoffProtocol.generatePairCode())
    }

    fun start(preferredPort: Int = LanDeviceHandoffProtocol.DEFAULT_PORT) {
        if (_state.value.isRunning) return
        runCatching {
            val socket = runCatching { ServerSocket(preferredPort) }.getOrElse { ServerSocket(0) }
            serverSocket = socket
            val port = socket.localPort
            val host = LanDeviceHandoffProtocol.resolveLocalLanIpv4() ?: "127.0.0.1"
            _state.value = _state.value.copy(
                isRunning = true,
                localHost = host,
                boundPort = port,
                lastError = null
            )
            acceptJob = scope.launch {
                while (isActive && !socket.isClosed) {
                    val client = runCatching { socket.accept() }.getOrNull() ?: break
                    if (!clientSemaphore.tryAcquire()) {
                        runCatching { client.close() }
                        continue
                    }
                    launch {
                        try {
                            handleClient(client)
                        } finally {
                            clientSemaphore.release()
                        }
                    }
                }
            }
            registerNsdService(port)
            startNsdDiscovery()
        }.onFailure { err ->
            _state.value = _state.value.copy(isRunning = false, lastError = err.message ?: "启动局域网接力失败")
        }
    }

    fun stop() {
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
        stopNsd()
        _state.value = _state.value.copy(isRunning = false, boundPort = null)
    }

    suspend fun sendCommand(
        host: String,
        port: Int,
        command: HandoffCommand,
        pairCode: String? = null
    ): HandoffStatusResponse = withContext(Dispatchers.IO) {
        if (!LanDeviceHandoffProtocol.isPrivateLanHost(host)) {
            throw IllegalArgumentException("仅允许向局域网私网地址发送接力指令")
        }
        val envelope = HandoffEnvelope(
            senderDeviceId = deviceId,
            senderName = deviceName,
            senderRole = HandoffDeviceRole.ANDROID,
            pairCode = pairCode,
            command = command
        )
        val body = LanDeviceHandoffProtocol.encodeEnvelope(envelope)
        val reqHead = "POST ${LanDeviceHandoffProtocol.API_PATH} HTTP/1.1\r\n" +
            "Host: $host:$port\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Connection: close\r\n\r\n"

        Socket().use { sock ->
            sock.connect(InetSocketAddress(host, port), 5_000)
            sock.soTimeout = 10_000
            val out = sock.getOutputStream()
            out.write(reqHead.toByteArray(Charsets.ISO_8859_1))
            out.write(body)
            out.flush()

            val respBytes = readBoundedBytes(sock.getInputStream(), MAX_RESPONSE_BYTES)
            val sep = "\r\n\r\n".toByteArray(Charsets.ISO_8859_1)
            val bodyStart = indexOfBytes(respBytes, sep)
            if (bodyStart < 0) throw IllegalStateException("对端返回无效 HTTP 响应")
            val jsonBody = respBytes.copyOfRange(bodyStart + sep.size, respBytes.size)
            LanDeviceHandoffProtocol.decodeResponse(jsonBody)
        }
    }

    private fun readBoundedBytes(input: java.io.InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(8 * 1024)
        var total = 0
        while (true) {
            val n = input.read(buf)
            if (n <= 0) break
            total += n
            if (total > maxBytes) {
                throw IllegalStateException("对端响应超过体积上限")
            }
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }

    private sealed interface PairCodeCheckResult {
        data object Valid : PairCodeCheckResult
        data object Invalid : PairCodeCheckResult
        data class Locked(val retryAfterSeconds: Int) : PairCodeCheckResult
    }

    private fun verifyPairCodeWithLockout(envelope: HandoffEnvelope): PairCodeCheckResult = synchronized(authLock) {
        val st = _state.value
        if (!st.requirePairCode) return PairCodeCheckResult.Valid
        val now = System.currentTimeMillis()
        if (authLockedUntilMs > now) {
            val remaining = ((authLockedUntilMs - now + 999L) / 1000L).toInt().coerceAtLeast(1)
            return PairCodeCheckResult.Locked(remaining)
        }
        if (envelope.verifyPairCode(st.pairCode)) {
            consecutiveAuthFailures = 0
            authLockedUntilMs = 0L
            return PairCodeCheckResult.Valid
        }
        consecutiveAuthFailures++
        if (consecutiveAuthFailures >= MAX_PAIR_FAILURES) {
            authLockedUntilMs = now + PAIR_LOCKOUT_MS
            consecutiveAuthFailures = 0
            return PairCodeCheckResult.Locked((PAIR_LOCKOUT_MS / 1000L).toInt())
        }
        PairCodeCheckResult.Invalid
    }

    private suspend fun handleClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 10_000
            val input = BufferedInputStream(client.getInputStream())
            val output = client.getOutputStream()

            val headerBytes = readUntilHeadersEnd(input) ?: return
            val headerText = headerBytes.toString(Charsets.ISO_8859_1)
            val lines = headerText.split("\r\n")
            val reqLine = lines.firstOrNull()?.split(" ") ?: return
            if (reqLine.size < 2) return
            val method = reqLine[0].uppercase()
            val path = reqLine[1].substringBefore('?')

            val headers = mutableMapOf<String, String>()
            for (line in lines.drop(1)) {
                val idx = line.indexOf(':')
                if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }

            // DNS-rebinding defense: reject missing, empty, or non-private Host headers
            val rawHost = headers["host"].orEmpty()
            val hostOnly = LanDeviceHandoffProtocol.extractHostFromHeader(rawHost)
            if (hostOnly.isEmpty() || !LanDeviceHandoffProtocol.isPrivateLanHost(hostOnly)) {
                writeJsonResponse(output, 403, "Forbidden", HandoffStatusResponse(false, "Forbidden Host"))
                return
            }

            if (method == "GET" && path == "/api/status") {
                writeJsonResponse(output, 200, "OK", statusProvider())
                return
            }

            if (method != "POST" || path != LanDeviceHandoffProtocol.API_PATH) {
                writeJsonResponse(output, 404, "Not Found", HandoffStatusResponse(false, "Not Found"))
                return
            }

            // Cross-origin CSRF & Content-Type defense on POST
            if (!LanDeviceHandoffProtocol.isAllowedSameOrigin(headers["origin"], rawHost)) {
                writeJsonResponse(output, 403, "Forbidden", HandoffStatusResponse(false, "Cross-Origin Forbidden"))
                return
            }
            if (!LanDeviceHandoffProtocol.isJsonContentType(headers["content-type"])) {
                writeJsonResponse(output, 415, "Unsupported Media Type", HandoffStatusResponse(false, "Content-Type must be application/json"))
                return
            }

            val contentLen = headers["content-length"]?.toIntOrNull() ?: 0
            if (contentLen <= 0 || contentLen > LanDeviceHandoffProtocol.MAX_PAYLOAD_BYTES) {
                writeJsonResponse(output, 413, "Payload Too Large", HandoffStatusResponse(false, "Payload too large"))
                return
            }

            val body = ByteArray(contentLen)
            var read = 0
            while (read < contentLen) {
                val n = input.read(body, read, contentLen - read)
                if (n <= 0) break
                read += n
            }

            val envelope = runCatching { LanDeviceHandoffProtocol.decodeEnvelope(body.copyOf(read)) }
                .getOrElse {
                    writeJsonResponse(output, 400, "Bad Request", HandoffStatusResponse(false, "Invalid JSON"))
                    return
                }

            when (val auth = verifyPairCodeWithLockout(envelope)) {
                PairCodeCheckResult.Valid -> Unit
                PairCodeCheckResult.Invalid -> {
                    writeJsonResponse(output, 403, "Forbidden", HandoffStatusResponse(false, "配对码校验失败"))
                    return
                }
                is PairCodeCheckResult.Locked -> {
                    writeJsonResponse(
                        output,
                        429,
                        "Too Many Requests",
                        HandoffStatusResponse(false, "配对码错误次数过多，请 ${auth.retryAfterSeconds} 秒后重试")
                    )
                    return
                }
            }

            _state.value = _state.value.copy(
                lastEvent = "${envelope.senderName}：${envelope.command.shortDescription()}"
            )
            val response = runCatching { onCommandReceived(envelope) }
                .getOrElse { HandoffStatusResponse(false, it.message ?: "执行失败") }
            writeJsonResponse(output, if (response.ok) 200 else 500, if (response.ok) "OK" else "Error", response)
        }
    }

    private fun registerNsdService(port: Int) {
        val ctx = context ?: return
        runCatching {
            val mgr = ctx.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
            nsdManager = mgr
            val info = NsdServiceInfo().apply {
                serviceName = "Xinran-${deviceName.take(20)}-${deviceId.take(4)}"
                serviceType = LanDeviceHandoffProtocol.NSD_SERVICE_TYPE
                setPort(port)
                setAttribute("deviceId", deviceId)
                setAttribute("role", HandoffDeviceRole.ANDROID.wireValue)
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {}
                override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
                override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
            }
            registrationListener = listener
            mgr.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    @Suppress("DEPRECATION")
    private fun startNsdDiscovery() {
        val mgr = nsdManager ?: return
        runCatching {
            val listener = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(regType: String) {}
                override fun onServiceFound(service: NsdServiceInfo) {
                    if (!service.serviceType.contains("xinran-handoff")) return
                    runCatching {
                        mgr.resolveService(
                            service,
                            object : NsdManager.ResolveListener {
                                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                                override fun onServiceResolved(resolved: NsdServiceInfo) {
                                    val host = resolved.host?.hostAddress ?: return
                                    val port = resolved.port
                                    if (!LanDeviceHandoffProtocol.isPrivateLanHost(host)) return
                                    val remoteId = resolved.attributes["deviceId"]?.toString(Charsets.UTF_8)
                                        ?: "$host:$port"
                                    if (remoteId == deviceId) return
                                    val role = HandoffDeviceRole.fromWire(resolved.attributes["role"]?.toString(Charsets.UTF_8))
                                    val peer = HandoffDeviceInfo(
                                        deviceId = remoteId,
                                        name = resolved.serviceName,
                                        role = role,
                                        host = host,
                                        port = port
                                    )
                                    val updated = _state.value.peers.filterNot { it.deviceId == peer.deviceId } + peer
                                    _state.value = _state.value.copy(peers = updated)
                                }
                            }
                        )
                    }
                }

                override fun onServiceLost(service: NsdServiceInfo) {
                    _state.value = _state.value.copy(
                        peers = _state.value.peers.filterNot { it.name == service.serviceName }
                    )
                }

                override fun onDiscoveryStopped(serviceType: String) {}
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            }
            discoveryListener = listener
            mgr.discoverServices(LanDeviceHandoffProtocol.NSD_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    private fun stopNsd() {
        val mgr = nsdManager ?: return
        registrationListener?.let { runCatching { mgr.unregisterService(it) } }
        discoveryListener?.let { runCatching { mgr.stopServiceDiscovery(it) } }
        registrationListener = null
        discoveryListener = null
    }

    private fun readUntilHeadersEnd(input: BufferedInputStream): ByteArray? {
        val out = ByteArrayOutputStream()
        var matched = 0
        while (out.size() < 16 * 1024) {
            val b = input.read()
            if (b == -1) return null
            out.write(b)
            matched = when {
                matched == 0 && b == '\r'.code -> 1
                matched == 1 && b == '\n'.code -> 2
                matched == 2 && b == '\r'.code -> 3
                matched == 3 && b == '\n'.code -> 4
                else -> 0
            }
            if (matched == 4) return out.toByteArray()
        }
        return null
    }

    private fun writeJsonResponse(out: OutputStream, status: Int, reason: String, resp: HandoffStatusResponse) {
        val body = LanDeviceHandoffProtocol.encodeResponse(resp)
        val head = "HTTP/1.1 $status $reason\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Connection: close\r\n\r\n"
        out.write(head.toByteArray(Charsets.ISO_8859_1))
        out.write(body)
        out.flush()
    }

    private fun indexOfBytes(haystack: ByteArray, needle: ByteArray): Int {
        outer@ for (i in 0..(haystack.size - needle.size)) {
            for (j in needle.indices) {
                if (haystack[i + j] != needle[j]) continue@outer
            }
            return i
        }
        return -1
    }

    companion object {
        private const val MAX_CONCURRENT_CLIENTS = 16
        private const val MAX_RESPONSE_BYTES = LanDeviceHandoffProtocol.MAX_PAYLOAD_BYTES + 16_384
        private const val MAX_PAIR_FAILURES = 5
        private const val PAIR_LOCKOUT_MS = 30_000L
    }
}
