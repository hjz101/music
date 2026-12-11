package com.hjz101.music.plugin

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

data class BridgeHttpRequest(
    val url: String,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: String? = null,
    val timeoutMs: Long = 15_000,
    val followMax: Int = 5
)

data class BridgeHttpResponse(
    val statusCode: Int,
    val headers: Map<String, String>,
    val body: String
)

interface HttpBridgeClient {
    suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse
}

object LogRedactor {
    private val secretParamRegex = Regex(
        """(?i)([?&](?:token|key|api[_-]?key|secret|password|pass|auth|cookie|sign|vkey|mask|t|s)=)[^&\s]+"""
    )
    private val userInfoRegex = Regex("""(https?://)([^/\s@]+)@""")
    private val ceruKeyRegex = Regex("""CERU_KEY-[A-Za-z0-9_\-]+""")
    private val bearerRegex = Regex("""(?i)(Bearer\s+)[A-Za-z0-9._\-+/=]+""")
    private val headerSecretRegex = Regex(
        """(?i)("?(?:authorization|cookie|x-api-key|x-request-key|x-auth-token|apiKey|password)"?\s*[:=]\s*"?)([^",\s\r\n}]+)"""
    )

    fun redact(text: String): String {
        var out = secretParamRegex.replace(text, "$1<redacted>")
        out = userInfoRegex.replace(out, "$1<redacted>@")
        out = ceruKeyRegex.replace(out, "CERU_KEY-<redacted>")
        out = bearerRegex.replace(out, "$1<redacted>")
        out = headerSecretRegex.replace(out, "$1<redacted>")
        return out
    }
}

class OkHttpBridgeClient(
    private val baseClient: OkHttpClient = OkHttpClient.Builder()
        .followRedirects(false)
        .followSslRedirects(false)
        .build()
) : HttpBridgeClient {
    companion object {
        private const val MAX_BODY_BYTES = 16L * 1024 * 1024
        private val SENSITIVE_HEADERS = setOf(
            "authorization", "cookie", "proxy-authorization", "x-api-key", "x-request-key", "x-auth-token"
        )
    }

    override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse = withContext(Dispatchers.IO) {
        val parsed = request.url.toHttpUrlOrNull()
            ?: throw IOException("仅支持有效的 http/https 地址")
        if (parsed.scheme != "http" && parsed.scheme != "https") {
            throw IOException("禁止非 http/https 协议请求")
        }

        val client = baseClient.newBuilder()
            .connectTimeout(request.timeoutMs.coerceIn(1_000, 60_000), TimeUnit.MILLISECONDS)
            .readTimeout(request.timeoutMs.coerceIn(1_000, 60_000), TimeUnit.MILLISECONDS)
            .writeTimeout(request.timeoutMs.coerceIn(1_000, 60_000), TimeUnit.MILLISECONDS)
            .build()

        val maxRedirects = request.followMax.coerceIn(0, 10)
        var currentUrl = parsed
        var currentMethod = request.method.uppercase()
        var currentHeaders = request.headers
        var currentBody = request.body
        var redirects = 0

        while (true) {
            val reqBuilder = Request.Builder().url(currentUrl)
            for ((k, v) in currentHeaders) {
                reqBuilder.header(k, v)
            }
            val methodNeedsBody = currentMethod in setOf("POST", "PUT", "PATCH", "DELETE")
            val bodyObj = if (methodNeedsBody && currentBody != null) {
                val contentType = currentHeaders.entries
                    .firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }
                    ?.value?.toMediaTypeOrNull()
                currentBody.toRequestBody(contentType)
            } else if (currentMethod == "POST" || currentMethod == "PUT") {
                "".toRequestBody(null)
            } else {
                null
            }
            reqBuilder.method(currentMethod, bodyObj)

            client.newCall(reqBuilder.build()).execute().use { resp ->
                if (resp.code in setOf(301, 302, 303, 307, 308) && redirects < maxRedirects) {
                    val loc = resp.header("Location")
                    val nextUrl = if (!loc.isNullOrBlank()) currentUrl.resolve(loc) else null
                    if (nextUrl != null && (nextUrl.scheme == "http" || nextUrl.scheme == "https")) {
                        // Block HTTPS -> HTTP downgrade
                        if (currentUrl.scheme == "https" && nextUrl.scheme == "http") {
                            throw IOException("已拦截不安全的 HTTPS -> HTTP 重定向降级")
                        }
                        // Strip sensitive headers cross-origin
                        val sameOrigin = currentUrl.scheme == nextUrl.scheme &&
                            currentUrl.host == nextUrl.host &&
                            currentUrl.port == nextUrl.port
                        if (!sameOrigin) {
                            currentHeaders = currentHeaders.filterKeys { it.lowercase() !in SENSITIVE_HEADERS }
                        }
                        if (resp.code == 303 || ((resp.code == 301 || resp.code == 302) && currentMethod == "POST")) {
                            currentMethod = "GET"
                            currentBody = null
                            currentHeaders = currentHeaders.filterKeys {
                                !it.equals("Content-Type", ignoreCase = true) &&
                                    !it.equals("Content-Length", ignoreCase = true)
                            }
                        }
                        currentUrl = nextUrl
                        redirects++
                        continue
                    }
                }

                val respBody = resp.body
                val bytes = respBody?.source()?.let { source ->
                    source.request(MAX_BODY_BYTES + 1)
                    if (source.buffer.size > MAX_BODY_BYTES) {
                        throw IOException("响应体超过 16 MB 上限")
                    }
                    source.readByteArray()
                } ?: ByteArray(0)

                val outHeaders = mutableMapOf<String, String>()
                for (name in resp.headers.names()) {
                    outHeaders[name] = resp.headers.values(name).joinToString(", ")
                }
                return@withContext BridgeHttpResponse(
                    statusCode = resp.code,
                    headers = outHeaders,
                    body = bytes.toString(Charsets.UTF_8)
                )
            }
        }
        @Suppress("UNREACHABLE_CODE")
        error("Unreachable")
    }
}
