package com.hjz101.music.plugin

import com.hjz101.music.remote.NetworkProxyKind
import com.hjz101.music.remote.NetworkProxyRoutingStore
import com.hjz101.music.remote.NetworkRouteScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.net.InetAddress
import java.net.UnknownHostException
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
        .build(),
    private val proxyRoutingStore: NetworkProxyRoutingStore? = null,
    private val allowPrivateHosts: Boolean = false,
    private val routeScopeHint: NetworkRouteScope? = null
) : HttpBridgeClient {
    companion object {
        private const val MAX_BODY_BYTES = 16L * 1024 * 1024
        private val SENSITIVE_HEADERS = setOf(
            "authorization", "cookie", "proxy-authorization", "x-api-key", "x-request-key", "x-auth-token"
        )

        /**
         * Returns true if [host] is a loopback, private LAN, link-local, CGNAT, ULA, or internal host
         * that plugin requests must not reach (SSRF defense).
         */
        fun isBlockedPrivateHost(host: String): Boolean {
            val clean = host.trim().lowercase().removePrefix("[").removeSuffix("]").trimEnd('.')
            if (clean.isEmpty()) return true
            if (clean == "localhost" ||
                clean.endsWith(".localhost") ||
                clean.endsWith(".local") ||
                clean.endsWith(".internal")
            ) {
                return true
            }
            val resolved = runCatching { InetAddress.getAllByName(clean) }.getOrNull() ?: return false
            return resolved.isEmpty() || resolved.any { isBlockedPrivateAddress(it) }
        }

        fun isBlockedPrivateAddress(addr: InetAddress): Boolean {
            if (addr.isAnyLocalAddress ||
                addr.isLoopbackAddress ||
                addr.isLinkLocalAddress ||
                addr.isSiteLocalAddress ||
                addr.isMulticastAddress
            ) {
                return true
            }
            val bytes = addr.address
            return when (bytes.size) {
                4 -> isBlockedIpv4Bytes(bytes, 0)
                16 -> {
                    val b0 = bytes[0].toInt() and 0xFF
                    val b1 = bytes[1].toInt() and 0xFF
                    // IPv6 ULA fc00::/7
                    if ((b0 and 0xFE) == 0xFC) return true
                    // IPv6 link-local fe80::/10
                    if (b0 == 0xFE && (b1 and 0xC0) == 0x80) return true
                    // IPv4-mapped IPv6 ::ffff:0:0/96
                    val isV4Mapped = (0..9).all { bytes[it].toInt() == 0 } &&
                        (bytes[10].toInt() and 0xFF) == 0xFF &&
                        (bytes[11].toInt() and 0xFF) == 0xFF
                    if (isV4Mapped) return isBlockedIpv4Bytes(bytes, 12)
                    // IPv4-compatible IPv6 ::/96
                    val isV4Compat = (0..11).all { bytes[it].toInt() == 0 }
                    if (isV4Compat) return isBlockedIpv4Bytes(bytes, 12)
                    false
                }
                else -> true
            }
        }

        private fun isBlockedIpv4Bytes(bytes: ByteArray, offset: Int): Boolean {
            val b0 = bytes[offset].toInt() and 0xFF
            val b1 = bytes[offset + 1].toInt() and 0xFF
            return b0 == 0 || // 0.0.0.0/8
                b0 == 10 || // 10.0.0.0/8
                (b0 == 100 && b1 in 64..127) || // CGNAT 100.64.0.0/10
                b0 == 127 || // 127.0.0.0/8
                (b0 == 169 && b1 == 254) || // Link-local 169.254.0.0/16
                (b0 == 172 && b1 in 16..31) || // 172.16.0.0/12
                (b0 == 192 && b1 == 168) || // 192.168.0.0/16
                b0 >= 224 // Multicast & reserved
        }
    }

    override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse = withContext(Dispatchers.IO) {
        val parsed = request.url.toHttpUrlOrNull()
            ?: throw IOException("仅支持有效的 http/https 地址")
        if (parsed.scheme != "http" && parsed.scheme != "https") {
            throw IOException("禁止非 http/https 协议请求")
        }

        val timeoutMs = request.timeoutMs.coerceIn(1_000, 60_000)
        val timeoutBaseClient = baseClient.newBuilder()
            .connectTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .writeTimeout(timeoutMs, TimeUnit.MILLISECONDS)
            .build()

        val maxRedirects = request.followMax.coerceIn(0, 10)
        var currentUrl = parsed
        var currentMethod = request.method.uppercase()
        var currentHeaders = request.headers
        var currentBody = request.body
        var redirects = 0

        while (true) {
            val decision = proxyRoutingStore?.resolve(currentUrl.toString(), routeScopeHint)
            val targetUrl = if (decision?.proxyKind == NetworkProxyKind.MIRROR_DOMAIN) {
                decision.effectiveUrl.toHttpUrlOrNull() ?: currentUrl
            } else {
                currentUrl
            }

            val usesTunnelProxy = decision != null &&
                (decision.proxyKind == NetworkProxyKind.HTTP || decision.proxyKind == NetworkProxyKind.SOCKS5)

            val hopClient = if (!allowPrivateHosts) {
                if (isBlockedPrivateHost(targetUrl.host)) {
                    throw IOException("已拦截插件对本机或局域网私网地址的请求")
                }
                val routed = decision?.buildOkHttpClient(timeoutBaseClient) ?: timeoutBaseClient
                if (usesTunnelProxy) {
                    routed
                } else {
                    val pinnedAddrs = resolveValidatedPublicAddresses(targetUrl.host)
                    routed.newBuilder()
                        .dns(object : Dns {
                            override fun lookup(hostname: String): List<InetAddress> {
                                if (hostname.equals(targetUrl.host, ignoreCase = true)) {
                                    return pinnedAddrs
                                }
                                return resolveValidatedPublicAddresses(hostname)
                            }
                        })
                        .build()
                }
            } else {
                decision?.buildOkHttpClient(timeoutBaseClient) ?: timeoutBaseClient
            }

            val reqBuilder = Request.Builder().url(targetUrl)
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

            hopClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (resp.code in setOf(301, 302, 303, 307, 308) && redirects < maxRedirects) {
                    val loc = resp.header("Location")
                    val nextUrl = if (!loc.isNullOrBlank()) targetUrl.resolve(loc) else null
                    if (nextUrl != null && (nextUrl.scheme == "http" || nextUrl.scheme == "https")) {
                        // Block HTTPS -> HTTP downgrade
                        if (targetUrl.scheme == "https" && nextUrl.scheme == "http") {
                            throw IOException("已拦截不安全的 HTTPS -> HTTP 重定向降级")
                        }
                        if (!allowPrivateHosts && isBlockedPrivateHost(nextUrl.host)) {
                            throw IOException("已拦截重定向至本机或局域网私网地址")
                        }
                        // Strip sensitive headers cross-origin
                        val sameOrigin = targetUrl.scheme == nextUrl.scheme &&
                            targetUrl.host == nextUrl.host &&
                            targetUrl.port == nextUrl.port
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

    private fun resolveValidatedPublicAddresses(hostname: String): List<InetAddress> {
        val clean = hostname.trim().lowercase().removePrefix("[").removeSuffix("]").trimEnd('.')
        if (clean.isEmpty() || clean == "localhost" || clean.endsWith(".localhost") || clean.endsWith(".local") || clean.endsWith(".internal")) {
            throw UnknownHostException("Blocked private host: $hostname")
        }
        val addrs = InetAddress.getAllByName(clean).toList()
        if (addrs.isEmpty() || addrs.any { isBlockedPrivateAddress(it) }) {
            throw UnknownHostException("Blocked private address for host: $hostname")
        }
        return addrs
    }
}
