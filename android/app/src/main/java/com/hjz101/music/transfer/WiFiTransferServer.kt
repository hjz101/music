package com.hjz101.music.transfer

import com.hjz101.music.model.Track
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.OutputStream
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Semaphore

data class WiFiTransferState(
    val isRunning: Boolean = false,
    val serverUrl: String? = null,
    val receivedFiles: List<String> = emptyList(),
    val lastError: String? = null
)

/**
 * Pure-Kotlin LAN HTTP server for browser-to-phone audio transfer ("局域网 Wi-Fi 传歌").
 * Zero third-party server dependencies; accepts raw audio uploads via POST /upload?name=<filename>.
 */
class WiFiTransferServer(
    private val importDir: File,
    private val onAudioImported: suspend (Track) -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val clientSemaphore = Semaphore(MAX_CONCURRENT_CLIENTS)
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null

    private val _state = MutableStateFlow(WiFiTransferState())
    val state: StateFlow<WiFiTransferState> = _state.asStateFlow()

    val boundPort: Int? get() = serverSocket?.localPort?.takeIf { it > 0 }

    fun start(port: Int = 8088) {
        if (_state.value.isRunning) return
        importDir.mkdirs()
        runCatching {
            val socket = ServerSocket(port)
            serverSocket = socket
            val actualPort = socket.localPort
            val ip = detectLocalIpAddress() ?: "127.0.0.1"
            _state.value = WiFiTransferState(
                isRunning = true,
                serverUrl = "http://$ip:$actualPort",
                receivedFiles = _state.value.receivedFiles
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
            _state.value = _state.value.copy(isRunning = false, lastError = err.message ?: "启动服务失败")
        }
    }

    fun stop() {
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
        _state.value = _state.value.copy(isRunning = false, serverUrl = null)
    }

    private suspend fun handleClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 30_000
            val input = BufferedInputStream(client.getInputStream())
            val output = client.getOutputStream()

            val headerBytes = readUntilHeadersEnd(input) ?: return
            val headerText = headerBytes.toString(Charsets.ISO_8859_1)
            val lines = headerText.split("\r\n")
            val requestLine = lines.firstOrNull()?.split(" ") ?: return
            if (requestLine.size < 2) return
            val method = requestLine[0].uppercase()
            val rawPath = requestLine[1]

            val headers = mutableMapOf<String, String>()
            for (line in lines.drop(1)) {
                val idx = line.indexOf(':')
                if (idx > 0) {
                    headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
                }
            }

            // DNS-rebinding defense: reject missing, empty, or non-private Host headers
            val rawHost = headers["host"].orEmpty()
            val hostOnly = LanDeviceHandoffProtocol.extractHostFromHeader(rawHost)
            if (hostOnly.isEmpty() || !LanDeviceHandoffProtocol.isPrivateLanHost(hostOnly)) {
                writeHttpResponse(output, 403, "text/plain; charset=utf-8", "Forbidden Host".toByteArray())
                return
            }

            when {
                method == "GET" && (rawPath == "/" || rawPath.startsWith("/?")) -> {
                    writeHttpResponse(output, 200, "text/html; charset=utf-8", uploadPageHtml().toByteArray(Charsets.UTF_8))
                }

                method == "POST" && rawPath.startsWith("/upload") -> {
                    if (!LanDeviceHandoffProtocol.isAllowedSameOrigin(headers["origin"], rawHost)) {
                        writeHttpResponse(output, 403, "text/plain; charset=utf-8", "Cross-Origin Forbidden".toByteArray())
                        return
                    }
                    val contentLength = headers["content-length"]?.toLongOrNull() ?: 0L
                    if (contentLength <= 0L || contentLength > 200L * 1024 * 1024) {
                        writeHttpResponse(output, 400, "text/plain; charset=utf-8", "无效文件大小（上限 200MB）".toByteArray())
                        return
                    }
                    val rawName = rawPath.substringAfter("name=", "track_${System.currentTimeMillis()}.mp3")
                        .substringBefore("&")
                        .let { runCatching { java.net.URLDecoder.decode(it, "UTF-8") }.getOrDefault(it) }
                    val safeName = sanitizeUploadFileName(rawName)
                    if (safeName == null) {
                        writeHttpResponse(output, 400, "text/plain; charset=utf-8", "非法文件名".toByteArray())
                        return
                    }
                    val canonicalRoot = importDir.canonicalFile
                    val targetFile = File(canonicalRoot, safeName)
                    val canonicalTarget = targetFile.canonicalFile
                    if (canonicalTarget.parentFile != canonicalRoot) {
                        writeHttpResponse(output, 400, "text/plain; charset=utf-8", "非法文件路径".toByteArray())
                        return
                    }
                    canonicalTarget.outputStream().use { fos ->
                        val buf = ByteArray(16 * 1024)
                        var remaining = contentLength
                        while (remaining > 0) {
                            val toRead = minOf(buf.size.toLong(), remaining).toInt()
                            val n = input.read(buf, 0, toRead)
                            if (n <= 0) break
                            fos.write(buf, 0, n)
                            remaining -= n
                        }
                    }

                    val trackUri = runCatching { android.net.Uri.fromFile(canonicalTarget).toString() }
                        .getOrNull()
                        ?.takeIf { it.isNotBlank() }
                        ?: canonicalTarget.toURI().toString()
                    val track = Track(
                        id = trackUri,
                        sourceId = "local",
                        platformCode = "local",
                        title = safeName.substringBeforeLast('.'),
                        artist = "Wi-Fi 传歌",
                        album = "局域网导入"
                    )
                    onAudioImported(track)
                    _state.value = _state.value.copy(
                        receivedFiles = listOf(safeName) + _state.value.receivedFiles
                    )
                    val respJson = buildJsonObject {
                        put("ok", true)
                        put("file", safeName)
                    }.toString()
                    writeHttpResponse(output, 200, "application/json; charset=utf-8", respJson.toByteArray(Charsets.UTF_8))
                }

                else -> {
                    writeHttpResponse(output, 404, "text/plain; charset=utf-8", "Not Found".toByteArray())
                }
            }
        }
    }

    private fun readUntilHeadersEnd(input: BufferedInputStream): ByteArray? {
        val out = ByteArrayOutputStream()
        var matched = 0
        while (out.size() < 32 * 1024) {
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

    private fun writeHttpResponse(out: OutputStream, status: Int, contentType: String, body: ByteArray) {
        val statusText = when (status) {
            200 -> "OK"
            400 -> "Bad Request"
            403 -> "Forbidden"
            else -> "Not Found"
        }
        val head = "HTTP/1.1 $status $statusText\r\n" +
            "Content-Type: $contentType\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Connection: close\r\n\r\n"
        out.write(head.toByteArray(Charsets.ISO_8859_1))
        out.write(body)
        out.flush()
    }

    private fun detectLocalIpAddress(): String? {
        return runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (ni in interfaces) {
                if (!ni.isUp || ni.isLoopback) continue
                for (addr in ni.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress
                        if (!ip.isNullOrBlank()) return ip
                    }
                }
            }
            null
        }.getOrNull()
    }

    private fun uploadPageHtml(): String = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width,initial-scale=1" />
          <title>欣然 · 局域网 Wi-Fi 传歌</title>
          <style>
            body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#f4f7fb;color:#141a24;margin:0;padding:32px;display:flex;justify-content:center}
            .card{max-width:520px;width:100%;background:rgba(255,255,255,.86);border-radius:24px;padding:28px;box-shadow:0 18px 42px rgba(20,30,50,.08)}
            h1{margin:0 0 6px;font-size:24px} p{color:#5e6c82;margin:0 0 20px}
            .drop{border:2px dashed #93b0e8;border-radius:18px;padding:32px;text-align:center;cursor:pointer;background:#f8fbff}
            .btn{margin-top:16px;padding:12px 22px;border:none;border-radius:999px;background:#161d29;color:#fff;font-weight:600;cursor:pointer}
            #log{margin-top:16px;font-size:14px;color:#2f5ea8;line-height:1.7}
          </style>
        </head>
        <body>
          <div class="card">
            <h1>欣然 · 局域网传歌</h1>
            <p>支持直接上传 MP3 / FLAC / WAV / M4A / OGG 到手机本地曲库</p>
            <div class="drop" onclick="document.getElementById('f').click()">
              点击选择或拖拽音频文件到此区域
              <input id="f" type="file" accept="audio/*" multiple style="display:none" onchange="uploadFiles(this.files)" />
            </div>
            <div id="log"></div>
          </div>
          <script>
            async function uploadFiles(files){
              const log = document.getElementById('log');
              for (const file of files){
                log.innerHTML += '正在上传：' + file.name + '...<br>';
                const res = await fetch('/upload?name=' + encodeURIComponent(file.name), { method: 'POST', body: file });
                log.innerHTML += (res.ok ? '✅ 已传至手机：' : '❌ 失败：') + file.name + '<br>';
              }
            }
          </script>
        </body>
        </html>
    """.trimIndent()

    companion object {
        private const val MAX_CONCURRENT_CLIENTS = 8

        fun sanitizeUploadFileName(rawName: String): String? {
            val trimmed = rawName.trim()
            if (trimmed.isEmpty()) return "upload_${System.currentTimeMillis()}.mp3"
            if (trimmed.contains('\u0000') || trimmed.contains("..") || trimmed.contains('/') || trimmed.contains('\\')) {
                return null
            }
            val cleaned = trimmed.replace(Regex("[\\\\/:*?\"<>|\\r\\n\\t]"), "_").trim()
            if (cleaned.isEmpty() || cleaned == "." || cleaned == ".." || cleaned.contains("..")) {
                return null
            }
            return cleaned.take(180)
        }
    }
}
