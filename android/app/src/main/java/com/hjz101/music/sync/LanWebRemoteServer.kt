package com.hjz101.music.sync

import com.hjz101.music.model.LyricDocument
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.jsonObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.OutputStream
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Semaphore

@Serializable
data class WebRemotePlaybackSnapshot(
    val title: String = "未在播放",
    val artist: String = "",
    val album: String = "",
    val artworkUrl: String? = null,
    val positionSeconds: Double = 0.0,
    val durationSeconds: Double = 0.0,
    val isPlaying: Boolean = false,
    val volume: Float = 1.0f,
    val playMode: String = "SEQUENTIAL"
)

@Serializable
data class WebRemoteLyricLineDto(
    val timeSec: Double,
    val text: String,
    val translation: String? = null
)

@Serializable
data class WebRemoteLyricsResponse(
    val isSynced: Boolean,
    val activeIndex: Int?,
    val lines: List<WebRemoteLyricLineDto>
)

data class LanWebRemoteState(
    val isRunning: Boolean = false,
    val serverUrl: String? = null,
    val lyricsUrl: String? = null,
    val boundPort: Int? = null,
    val pinCode: String = "",
    val requirePin: Boolean = true,
    val handledRequests: Int = 0,
    val lastCommand: String? = null,
    val lastError: String? = null
)

sealed interface WebRemoteAction {
    data object TogglePlayPause : WebRemoteAction
    data object Next : WebRemoteAction
    data object Previous : WebRemoteAction
    data class Seek(val seconds: Double) : WebRemoteAction
    data class SetVolume(val volume: Float) : WebRemoteAction
}

/**
 * Embedded LAN/Loopback ServerSocket HTTP server serving:
 * - `GET /`            -> Responsive Web Remote Control UI
 * - `GET /lyrics`      -> Big-Screen Live Synced Lyrics page
 * - `GET /api/status`  -> Playback snapshot JSON
 * - `GET /api/lyrics`  -> Active lyrics JSON
 * - `POST /api/control`-> Playback remote control with optional PIN/Token auth + lockout protection
 */
class LanWebRemoteServer(
    private val snapshotProvider: () -> WebRemotePlaybackSnapshot = { WebRemotePlaybackSnapshot() },
    private val lyricProvider: () -> LyricDocument? = { null },
    private val onAction: suspend (WebRemoteAction) -> Unit = {}
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val clientSemaphore = Semaphore(MAX_CONCURRENT_CLIENTS)
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null

    private val authLock = Any()
    private var consecutiveFailures = 0
    private var lockedUntilMs = 0L

    private val _state = MutableStateFlow(
        LanWebRemoteState(pinCode = LanDeviceHandoffProtocol.generatePairCode())
    )
    val state: StateFlow<LanWebRemoteState> = _state.asStateFlow()

    fun setRequirePin(enabled: Boolean) {
        synchronized(authLock) {
            consecutiveFailures = 0
            lockedUntilMs = 0L
        }
        _state.value = _state.value.copy(requirePin = enabled)
    }

    fun regeneratePin() {
        synchronized(authLock) {
            consecutiveFailures = 0
            lockedUntilMs = 0L
        }
        _state.value = _state.value.copy(pinCode = LanDeviceHandoffProtocol.generatePairCode())
    }

    fun start(preferredPort: Int = DEFAULT_PORT) {
        if (_state.value.isRunning) return
        runCatching {
            val socket = runCatching { ServerSocket(preferredPort) }.getOrElse { ServerSocket(0) }
            serverSocket = socket
            val port = socket.localPort
            val ip = LanDeviceHandoffProtocol.resolveLocalLanIpv4() ?: "127.0.0.1"
            val base = "http://$ip:$port"
            _state.value = _state.value.copy(
                isRunning = true,
                boundPort = port,
                serverUrl = base,
                lyricsUrl = "$base/lyrics",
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
        }.onFailure { err ->
            _state.value = _state.value.copy(isRunning = false, lastError = err.message ?: "启动网页遥控失败")
        }
    }

    fun stop() {
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
        _state.value = _state.value.copy(isRunning = false, boundPort = null, serverUrl = null, lyricsUrl = null)
    }

    private suspend fun handleClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 15_000
            val input = BufferedInputStream(client.getInputStream())
            val output = client.getOutputStream()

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
            val rawHost = headers["host"]?.trim().orEmpty()
            val hostOnly = LanDeviceHandoffProtocol.extractHostFromHeader(rawHost)
            if (hostOnly.isEmpty() || !LanDeviceHandoffProtocol.isPrivateLanHost(hostOnly)) {
                writeResponse(output, 403, "Forbidden", "text/plain; charset=utf-8", "Forbidden Host".toByteArray())
                return
            }

            _state.value = _state.value.copy(handledRequests = _state.value.handledRequests + 1)

            when {
                method == "GET" && (path == "/" || path == "/index.html") -> {
                    writeResponse(output, 200, "OK", "text/html; charset=utf-8", remoteControlHtml().toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/lyrics" -> {
                    writeResponse(output, 200, "OK", "text/html; charset=utf-8", bigScreenLyricsHtml().toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/api/status" -> {
                    val body = json.encodeToString(snapshotProvider()).toByteArray(Charsets.UTF_8)
                    writeResponse(output, 200, "OK", "application/json; charset=utf-8", body)
                }
                method == "GET" && path == "/api/lyrics" -> {
                    val snap = snapshotProvider()
                    val doc = lyricProvider()
                    val resp = WebRemoteLyricsResponse(
                        isSynced = doc?.isSynced ?: false,
                        activeIndex = doc?.activeLineIndex(snap.positionSeconds),
                        lines = doc?.lines?.map { WebRemoteLyricLineDto(it.timeSec, it.text, it.translation) }.orEmpty()
                    )
                    writeResponse(output, 200, "OK", "application/json; charset=utf-8", json.encodeToString(resp).toByteArray(Charsets.UTF_8))
                }
                method == "POST" && path == "/api/control" -> {
                    if (!LanDeviceHandoffProtocol.isAllowedSameOrigin(headers["origin"], rawHost)) {
                        writeResponse(output, 403, "Forbidden", "application/json; charset=utf-8", """{"ok":false,"error":"cross_origin_forbidden"}""".toByteArray())
                        return
                    }
                    if (!LanDeviceHandoffProtocol.isJsonContentType(headers["content-type"])) {
                        writeResponse(output, 415, "Unsupported Media Type", "application/json; charset=utf-8", """{"ok":false,"error":"unsupported_content_type"}""".toByteArray())
                        return
                    }
                    val token = extractAuthToken(headers, rawTarget)
                    when (val auth = verifyPin(token)) {
                        PinCheckResult.Valid -> Unit
                        PinCheckResult.Invalid -> {
                            writeResponse(output, 401, "Unauthorized", "application/json; charset=utf-8", """{"ok":false,"error":"invalid_pin"}""".toByteArray())
                            return
                        }
                        is PinCheckResult.Locked -> {
                            writeResponse(
                                output,
                                429,
                                "Too Many Requests",
                                "application/json; charset=utf-8",
                                """{"ok":false,"error":"locked","retryAfter":${auth.retryAfterSeconds}}""".toByteArray()
                            )
                            return
                        }
                    }

                    val len = headers["content-length"]?.toIntOrNull() ?: 0
                    if (len <= 0 || len > MAX_CONTROL_BODY_BYTES) {
                        writeResponse(output, 400, "Bad Request", "application/json; charset=utf-8", """{"ok":false,"error":"invalid_body"}""".toByteArray())
                        return
                    }
                    val bodyBytes = ByteArray(len)
                    var read = 0
                    while (read < len) {
                        val n = input.read(bodyBytes, read, len - read)
                        if (n <= 0) break
                        read += n
                    }
                    val payload = runCatching {
                        json.parseToJsonElement(bodyBytes.copyOf(read).toString(Charsets.UTF_8)).jsonObject
                    }.getOrNull()
                    val cmd = (payload?.get("action") as? JsonPrimitive)?.contentOrNull
                        ?: (payload?.get("command") as? JsonPrimitive)?.contentOrNull
                    val action = when (cmd) {
                        "toggle", "togglePlayPause", "playPause" -> WebRemoteAction.TogglePlayPause
                        "next" -> WebRemoteAction.Next
                        "prev", "previous" -> WebRemoteAction.Previous
                        "seek" -> {
                            val sec = (payload?.get("seconds") as? JsonPrimitive)?.doubleOrNull ?: 0.0
                            WebRemoteAction.Seek(sec.coerceAtLeast(0.0))
                        }
                        "volume" -> {
                            val vol = (payload?.get("volume") as? JsonPrimitive)?.floatOrNull ?: 1f
                            WebRemoteAction.SetVolume(vol.coerceIn(0f, 1f))
                        }
                        else -> null
                    }
                    if (action == null) {
                        writeResponse(output, 400, "Bad Request", "application/json; charset=utf-8", """{"ok":false,"error":"unknown_action"}""".toByteArray())
                        return
                    }
                    onAction(action)
                    _state.value = _state.value.copy(lastCommand = cmd)
                    writeResponse(output, 200, "OK", "application/json; charset=utf-8", """{"ok":true}""".toByteArray())
                }
                else -> {
                    writeResponse(output, 404, "Not Found", "text/plain; charset=utf-8", "Not Found".toByteArray())
                }
            }
        }
    }

    private sealed interface PinCheckResult {
        data object Valid : PinCheckResult
        data object Invalid : PinCheckResult
        data class Locked(val retryAfterSeconds: Int) : PinCheckResult
    }

    private fun verifyPin(candidate: String?): PinCheckResult = synchronized(authLock) {
        val st = _state.value
        if (!st.requirePin) return PinCheckResult.Valid
        val now = System.currentTimeMillis()
        if (lockedUntilMs > now) {
            val remaining = ((lockedUntilMs - now + 999L) / 1000L).toInt().coerceAtLeast(1)
            return PinCheckResult.Locked(remaining)
        }
        if (!candidate.isNullOrBlank() && LanDeviceHandoffProtocol.constantTimeEquals(candidate.trim(), st.pinCode)) {
            consecutiveFailures = 0
            lockedUntilMs = 0L
            return PinCheckResult.Valid
        }
        consecutiveFailures++
        if (consecutiveFailures >= 5) {
            lockedUntilMs = now + 30_000L
            consecutiveFailures = 0
            return PinCheckResult.Locked(30)
        }
        PinCheckResult.Invalid
    }

    private fun extractAuthToken(headers: Map<String, String>, rawTarget: String): String? {
        headers["x-xinran-pin"]?.takeIf { it.isNotBlank() }?.let { return it }
        headers["authorization"]?.removePrefix("Bearer ")?.trim()?.takeIf { it.isNotBlank() }?.let { return it }
        val query = rawTarget.substringAfter('?', "")
        return query.split('&').firstOrNull { it.startsWith("pin=") || it.startsWith("token=") }
            ?.substringAfter('=')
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

    private fun writeResponse(out: OutputStream, status: Int, reason: String, contentType: String, body: ByteArray) {
        val head = "HTTP/1.1 $status $reason\r\n" +
            "Content-Type: $contentType\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        out.write(head.toByteArray(Charsets.ISO_8859_1))
        out.write(body)
        out.flush()
    }

    private fun remoteControlHtml(): String = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Xinran Music · 网页遥控器</title>
        <style>
        body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:radial-gradient(circle at 20% 20%,#26305c,#0b0f1e 70%);color:#f4f6ff;font-family:-apple-system,BlinkMacSystemFont,sans-serif}
        .card{width:min(420px,92vw);padding:26px;border-radius:26px;background:rgba(24,31,56,.78);border:1px solid rgba(255,255,255,.16);backdrop-filter:blur(20px);text-align:center}
        h2{margin:6px 0 4px;font-size:20px}.sub{color:#a8b2d1;font-size:14px;margin-bottom:16px}
        .row{display:flex;gap:12px;justify-content:center;margin:16px 0}
        button{border:none;border-radius:16px;padding:12px 18px;font-size:15px;font-weight:600;background:#6366f1;color:#fff;cursor:pointer}
        button.alt{background:rgba(255,255,255,.14)}
        input[type=range]{width:100%;accent-color:#818cf8}
        input.pin{width:120px;padding:8px;border-radius:10px;border:1px solid rgba(255,255,255,.2);background:rgba(0,0,0,.25);color:#fff;text-align:center}
        a{color:#818cf8;text-decoration:none;font-size:13px}
        </style>
        </head>
        <body>
        <div class="card">
          <h2 id="title">Xinran Music</h2>
          <div class="sub" id="artist">等待连接...</div>
          <input id="seek" type="range" min="0" max="100" value="0" onchange="ctrl('seek',{seconds:+this.value})">
          <div class="row">
            <button class="alt" onclick="ctrl('previous')">上一首</button>
            <button id="playBtn" onclick="ctrl('togglePlayPause')">播放 / 暂停</button>
            <button class="alt" onclick="ctrl('next')">下一首</button>
          </div>
          <div class="row"><input id="pin" class="pin" placeholder="PIN (可选)"></div>
          <a href="/lyrics">打开大屏同步歌词 →</a>
        </div>
        <script>
        async function ctrl(action,extra={}){
          const pin=document.getElementById('pin').value.trim();
          await fetch('/api/control',{method:'POST',headers:{'Content-Type':'application/json',...(pin?{'X-Xinran-Pin':pin}:{})},body:JSON.stringify({action,...extra})});
          poll();
        }
        async function poll(){
          try{
            const r=await fetch('/api/status');const s=await r.json();
            document.getElementById('title').textContent=s.title||'未在播放';
            document.getElementById('artist').textContent=[s.artist,s.album].filter(Boolean).join(' · ');
            const sk=document.getElementById('seek');sk.max=Math.max(1,Math.floor(s.durationSeconds||1));sk.value=Math.floor(s.positionSeconds||0);
            document.getElementById('playBtn').textContent=s.isPlaying?'暂停':'播放';
          }catch(e){}
        }
        poll();setInterval(poll,1500);
        </script>
        </body></html>
    """.trimIndent()

    private fun bigScreenLyricsHtml(): String = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Xinran Music · 大屏同步歌词</title>
        <style>
        body{margin:0;background:#070a14;color:#e6ebff;font-family:-apple-system,BlinkMacSystemFont,sans-serif;overflow:hidden;display:flex;flex-direction:column;height:100vh}
        header{padding:18px 28px;display:flex;justify-content:space-between;align-items:center;border-bottom:1px solid rgba(255,255,255,.08)}
        main{flex:1;overflow-y:auto;padding:12vh 10vw;text-align:center}
        .line{margin:22px 0;font-size:clamp(20px,3vw,34px);opacity:.38;transition:all .35s ease}
        .line.active{opacity:1;transform:scale(1.06);font-weight:700;color:#fff;text-shadow:0 0 28px rgba(129,140,248,.65)}
        .trans{font-size:.6em;opacity:.75;margin-top:6px}
        a{color:#818cf8;text-decoration:none}
        </style>
        </head>
        <body>
        <header><div id="meta">Xinran Live Lyrics</div><a href="/">← 返回遥控器</a></header>
        <main id="lyrics"></main>
        <script>
        let lastSig='';
        async function tick(){
          try{
            const [st,ly]=await Promise.all([fetch('/api/status').then(r=>r.json()),fetch('/api/lyrics').then(r=>r.json())]);
            document.getElementById('meta').textContent=(st.title||'未在播放')+(st.artist?' — '+st.artist:'');
            const box=document.getElementById('lyrics');
            const lines=Array.isArray(ly.lines)?ly.lines:[];
            const sig=JSON.stringify([st.title||'',st.artist||'',lines]);
            if(sig!==lastSig){
              lastSig=sig;
              const frag=document.createDocumentFragment();
              if(lines.length){
                lines.forEach((l,i)=>{
                  const row=document.createElement('div');
                  row.className='line';
                  row.id='l'+i;
                  row.textContent=l.text||'';
                  if(l.translation){
                    const tr=document.createElement('div');
                    tr.className='trans';
                    tr.textContent=l.translation;
                    row.appendChild(tr);
                  }
                  frag.appendChild(row);
                });
              }else{
                const empty=document.createElement('div');
                empty.className='line active';
                empty.textContent='暂无同步歌词';
                frag.appendChild(empty);
              }
              box.replaceChildren(frag);
            }
            document.querySelectorAll('.line').forEach((el,i)=>el.classList.toggle('active',i===ly.activeIndex));
            if(ly.activeIndex!=null){const cur=document.getElementById('l'+ly.activeIndex);if(cur)cur.scrollIntoView({behavior:'smooth',block:'center'});}
          }catch(e){}
        }
        tick();setInterval(tick,800);
        </script>
        </body></html>
    """.trimIndent()

    companion object {
        const val DEFAULT_PORT = 8099
        private const val MAX_CONTROL_BODY_BYTES = 16 * 1024
        private const val MAX_CONCURRENT_CLIENTS = 16
    }
}
