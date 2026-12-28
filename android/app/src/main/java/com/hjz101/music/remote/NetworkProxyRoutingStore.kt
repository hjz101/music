package com.hjz101.music.remote

import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.security.CredentialVault
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.Credentials
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import java.io.File
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.net.URLEncoder
import java.util.UUID

// MARK: - Per-Source Proxy & Mirror Routing Models (aligned with iOS NetworkProxyRoutingStore.swift)

@Serializable
enum class NetworkRouteScope(val displayName: String) {
    ALL("全部网络请求"),
    OFFICIAL_API("官方音乐接口"),
    JS_PLUGINS("JS 音源插件"),
    SCROBBLE("Scrobble 同步"),
    REMOTE_NAS("远端 NAS / 媒体库"),
    CUSTOM_HOST("自定义域名");

    fun matchesHost(host: String): Boolean {
        val lower = host.lowercase()
        return when (this) {
            ALL -> true
            OFFICIAL_API -> matchesAnySuffix(
                lower,
                listOf(
                    "music.163.com", "126.net", "y.qq.com", "qq.com",
                    "kugou.com", "kuwo.cn", "migu.cn", "bilibili.com", "itunes.apple.com"
                )
            )
            JS_PLUGINS -> matchesAnySuffix(
                lower,
                listOf(
                    "raw.githubusercontent.com", "github.com", "gist.githubusercontent.com",
                    "cdn.jsdelivr.net", "unpkg.com", "gitee.com"
                )
            )
            SCROBBLE -> matchesAnySuffix(
                lower,
                listOf(
                    "ws.audioscrobbler.com", "last.fm", "api.listenbrainz.org",
                    "listenbrainz.org", "libre.fm"
                )
            )
            REMOTE_NAS -> lower == "localhost" ||
                lower.endsWith(".local") ||
                lower.startsWith("192.168.") ||
                lower.startsWith("10.") ||
                lower.startsWith("100.") ||
                (lower.startsWith("172.") && lower.substringAfter("172.").substringBefore('.').toIntOrNull() in 16..31)
            CUSTOM_HOST -> false
        }
    }

    companion object {
        private fun matchesAnySuffix(host: String, suffixes: List<String>): Boolean =
            suffixes.any { suffix -> host == suffix || host.endsWith(".$suffix") }
    }
}

@Serializable
enum class NetworkProxyKind(val displayName: String) {
    DIRECT("直连"),
    HTTP("HTTP 代理"),
    SOCKS5("SOCKS5 代理"),
    MIRROR_DOMAIN("镜像 / 反代域名")
}

@Serializable
data class NetworkRoutingRule(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val enabled: Boolean = true,
    val scope: NetworkRouteScope = NetworkRouteScope.CUSTOM_HOST,
    val hostPattern: String = "",
    val proxyKind: NetworkProxyKind = NetworkProxyKind.DIRECT,
    val proxyHost: String = "",
    val proxyPort: Int = 7890,
    val mirrorBaseUrl: String = "",
    val username: String = "",
    val password: String = ""
) {
    fun matches(url: URI, scopeHint: NetworkRouteScope? = null): Boolean {
        if (!enabled) return false
        val host = url.host?.lowercase()?.takeIf { it.isNotBlank() } ?: return false
        val trimmedPattern = hostPattern.trim()
        if (trimmedPattern.isNotEmpty()) {
            if (!matchesHostPattern(host, trimmedPattern)) return false
            if (scopeHint != null && scope != NetworkRouteScope.ALL && scope != NetworkRouteScope.CUSTOM_HOST) {
                return scope == scopeHint
            }
            return true
        }
        return if (scopeHint != null) {
            scope == NetworkRouteScope.ALL || scope == scopeHint
        } else {
            scope.matchesHost(host)
        }
    }

    fun redactedSummary(): String = when (proxyKind) {
        NetworkProxyKind.DIRECT -> "直连"
        NetworkProxyKind.MIRROR_DOMAIN -> "镜像 -> ${LogRedactor.redact(mirrorBaseUrl)}"
        NetworkProxyKind.HTTP, NetworkProxyKind.SOCKS5 -> {
            val authTag = if (username.isNotBlank()) "（已配置认证 · <redacted>）" else ""
            "${proxyKind.displayName} ${proxyHost.trim()}:$proxyPort$authTag"
        }
    }

    companion object {
        fun isValidProxyHost(host: String): Boolean {
            val trimmed = host.trim()
            if (trimmed.isEmpty() || trimmed.length > 253) return false
            if (trimmed.any { it.isWhitespace() || it == '/' || it == '@' || it == '\\' || it == '?' || it == '#' }) {
                return false
            }
            return true
        }

        fun matchesHostPattern(host: String, patternList: String): Boolean {
            val lowerHost = host.lowercase()
            val tokens = patternList.split(',', ';', '\n')
                .map { it.trim().lowercase() }
                .filter { it.isNotEmpty() }
            for (token in tokens) {
                when {
                    token == "*" -> return true
                    token.startsWith("*.") -> {
                        val suffix = token.removePrefix("*.")
                        if (lowerHost == suffix || lowerHost.endsWith(".$suffix")) return true
                    }
                    token.endsWith(".*") -> {
                        val prefix = token.removeSuffix("*")
                        if (lowerHost.startsWith(prefix)) return true
                    }
                    token.startsWith(".") -> {
                        val bare = token.removePrefix(".")
                        if (lowerHost == bare || lowerHost.endsWith(token)) return true
                    }
                    lowerHost == token -> return true
                }
            }
            return false
        }
    }
}

data class NetworkRoutingDecision(
    val matchedRuleId: String? = null,
    val matchedRuleName: String? = null,
    val proxyKind: NetworkProxyKind = NetworkProxyKind.DIRECT,
    val effectiveUrl: String,
    val proxyHost: String? = null,
    val proxyPort: Int? = null,
    val username: String? = null,
    val password: String? = null
) {
    val isDirect: Boolean get() = proxyKind == NetworkProxyKind.DIRECT

    fun redactedDescription(): String = when (proxyKind) {
        NetworkProxyKind.DIRECT -> "直连 -> ${LogRedactor.redact(effectiveUrl)}"
        NetworkProxyKind.MIRROR_DOMAIN -> "镜像改写 -> ${LogRedactor.redact(effectiveUrl)}"
        NetworkProxyKind.HTTP, NetworkProxyKind.SOCKS5 -> {
            val auth = if (!username.isNullOrBlank()) " [auth:<redacted>]" else ""
            "${proxyKind.displayName} $proxyHost:$proxyPort$auth -> ${LogRedactor.redact(effectiveUrl)}"
        }
    }

    fun toJavaProxy(): Proxy {
        val host = proxyHost?.takeIf { NetworkRoutingRule.isValidProxyHost(it) } ?: return Proxy.NO_PROXY
        val port = proxyPort?.takeIf { it in 1..65535 } ?: return Proxy.NO_PROXY
        return when (proxyKind) {
            NetworkProxyKind.HTTP -> Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(host, port))
            NetworkProxyKind.SOCKS5 -> Proxy(Proxy.Type.SOCKS, InetSocketAddress.createUnresolved(host, port))
            NetworkProxyKind.DIRECT, NetworkProxyKind.MIRROR_DOMAIN -> Proxy.NO_PROXY
        }
    }

    fun buildOkHttpClient(base: OkHttpClient = OkHttpClient()): OkHttpClient {
        if (proxyKind == NetworkProxyKind.DIRECT || proxyKind == NetworkProxyKind.MIRROR_DOMAIN) {
            return base
        }
        val builder = base.newBuilder().proxy(toJavaProxy())
        if (proxyKind == NetworkProxyKind.HTTP && !username.isNullOrBlank()) {
            val credential = Credentials.basic(username, password.orEmpty())
            builder.proxyAuthenticator { _, response ->
                if (response.request.header("Proxy-Authorization") != null) return@proxyAuthenticator null
                response.request.newBuilder()
                    .header("Proxy-Authorization", credential)
                    .build()
            }
        }
        return builder.build()
    }
}

class NetworkProxyRoutingStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val credentialVault = CredentialVault(storageDir)
    private val file = File(storageDir, "network_proxy_routing_rules.json")

    private val _rules = MutableStateFlow<List<NetworkRoutingRule>>(emptyList())
    val rules: StateFlow<List<NetworkRoutingRule>> = _rules.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val rawList = json.decodeFromString<List<NetworkRoutingRule>>(file.readText(Charsets.UTF_8))
                val needsMigration = rawList.any { it.password.isNotEmpty() && !credentialVault.isEncrypted(it.password) }
                val decrypted = rawList.map { rule ->
                    rule.copy(password = credentialVault.decryptSecret(rule.password))
                }
                _rules.value = decrypted
                if (needsMigration) {
                    persist(decrypted)
                }
            }
        }
    }

    fun addRule(rule: NetworkRoutingRule) {
        validateRule(rule)
        val updated = _rules.value + rule
        _rules.value = updated
        persist(updated)
    }

    fun updateRule(rule: NetworkRoutingRule) {
        validateRule(rule)
        val updated = _rules.value.map { if (it.id == rule.id) rule else it }
        _rules.value = updated
        persist(updated)
    }

    fun deleteRule(id: String) {
        val updated = _rules.value.filterNot { it.id == id }
        _rules.value = updated
        persist(updated)
    }

    fun toggleRule(id: String, enabled: Boolean) {
        val updated = _rules.value.map { if (it.id == id) it.copy(enabled = enabled) else it }
        _rules.value = updated
        persist(updated)
    }

    fun replaceRules(newRules: List<NetworkRoutingRule>) {
        newRules.forEach { validateRule(it) }
        _rules.value = newRules
        persist(newRules)
    }

    fun clearAll() {
        _rules.value = emptyList()
        persist(emptyList())
    }

    fun resolve(urlString: String, scopeHint: NetworkRouteScope? = null): NetworkRoutingDecision =
        Companion.resolve(urlString, _rules.value, scopeHint)

    /**
     * OkHttp Interceptor that applies configured mirror domain rewrites dynamically per request.
     * Combine with `decision.buildOkHttpClient(base)` when HTTP/SOCKS5 proxy tunneling is needed.
     */
    fun mirrorRewriteInterceptor(scopeHint: NetworkRouteScope? = null): Interceptor = Interceptor { chain ->
        val request = chain.request()
        val decision = resolve(request.url.toString(), scopeHint)
        if (decision.proxyKind == NetworkProxyKind.MIRROR_DOMAIN) {
            val rewritten = decision.effectiveUrl.toHttpUrlOrNull()
            if (rewritten != null) {
                return@Interceptor chain.proceed(request.newBuilder().url(rewritten).build())
            }
        }
        chain.proceed(request)
    }

    fun clientForUrl(
        urlString: String,
        scopeHint: NetworkRouteScope? = null,
        baseClient: OkHttpClient = OkHttpClient()
    ): Pair<OkHttpClient, NetworkRoutingDecision> {
        val decision = resolve(urlString, scopeHint)
        val client = decision.buildOkHttpClient(baseClient)
        return client to decision
    }

    private fun persist(list: List<NetworkRoutingRule>) {
        runCatching {
            val encrypted = list.map { rule ->
                rule.copy(password = credentialVault.encryptSecret(rule.password))
            }
            CredentialVault.writeAtomicOwnerOnlyText(file, json.encodeToString(encrypted))
        }
    }

    companion object {
        fun validateRule(rule: NetworkRoutingRule) {
            when (rule.proxyKind) {
                NetworkProxyKind.HTTP, NetworkProxyKind.SOCKS5 -> {
                    require(NetworkRoutingRule.isValidProxyHost(rule.proxyHost)) { "代理主机地址无效" }
                    require(rule.proxyPort in 1..65535) { "代理端口必须在 1-65535 之间" }
                }
                NetworkProxyKind.MIRROR_DOMAIN -> {
                    val sample = rewriteMirrorUrl("https://example.com/test", rule.mirrorBaseUrl)
                    require(sample != null) { "镜像 / 反代地址必须是合法的 http/https 地址（不可内嵌账号密码）" }
                }
                NetworkProxyKind.DIRECT -> Unit
            }
        }

        fun resolve(
            urlString: String,
            rules: List<NetworkRoutingRule>,
            scopeHint: NetworkRouteScope? = null
        ): NetworkRoutingDecision {
            val uri = runCatching { URI(urlString.trim()) }.getOrNull()
                ?: return NetworkRoutingDecision(proxyKind = NetworkProxyKind.DIRECT, effectiveUrl = urlString)
            if (rules.isEmpty()) {
                return NetworkRoutingDecision(proxyKind = NetworkProxyKind.DIRECT, effectiveUrl = urlString)
            }

            for (rule in rules) {
                if (!rule.matches(uri, scopeHint)) continue
                when (rule.proxyKind) {
                    NetworkProxyKind.DIRECT -> return NetworkRoutingDecision(
                        matchedRuleId = rule.id,
                        matchedRuleName = rule.name,
                        proxyKind = NetworkProxyKind.DIRECT,
                        effectiveUrl = urlString
                    )
                    NetworkProxyKind.MIRROR_DOMAIN -> {
                        val rewritten = rewriteMirrorUrl(urlString, rule.mirrorBaseUrl)
                        if (rewritten != null) {
                            return NetworkRoutingDecision(
                                matchedRuleId = rule.id,
                                matchedRuleName = rule.name,
                                proxyKind = NetworkProxyKind.MIRROR_DOMAIN,
                                effectiveUrl = rewritten
                            )
                        }
                    }
                    NetworkProxyKind.HTTP, NetworkProxyKind.SOCKS5 -> {
                        val host = rule.proxyHost.trim()
                        if (NetworkRoutingRule.isValidProxyHost(host) && rule.proxyPort in 1..65535) {
                            return NetworkRoutingDecision(
                                matchedRuleId = rule.id,
                                matchedRuleName = rule.name,
                                proxyKind = rule.proxyKind,
                                effectiveUrl = urlString,
                                proxyHost = host,
                                proxyPort = rule.proxyPort,
                                username = rule.username.takeIf { it.isNotEmpty() },
                                password = rule.password.takeIf { it.isNotEmpty() }
                            )
                        }
                    }
                }
            }
            return NetworkRoutingDecision(proxyKind = NetworkProxyKind.DIRECT, effectiveUrl = urlString)
        }

        fun rewriteMirrorUrl(originalUrl: String, mirrorBaseUrl: String): String? {
            val trimmedMirror = mirrorBaseUrl.trim()
            if (trimmedMirror.isEmpty()) return null
            val origUri = runCatching { URI(originalUrl.trim()) }.getOrNull() ?: return null
            val origScheme = origUri.scheme?.lowercase() ?: return null
            if (origScheme != "http" && origScheme != "https") return null

            if (trimmedMirror.contains("{url}")) {
                val encoded = URLEncoder.encode(originalUrl.trim(), "UTF-8")
                val candidate = trimmedMirror.replace("{url}", encoded)
                val uri = runCatching { URI(candidate) }.getOrNull() ?: return null
                val scheme = uri.scheme?.lowercase()
                if ((scheme != "http" && scheme != "https") || uri.host.isNullOrBlank() || !uri.userInfo.isNullOrEmpty()) {
                    return null
                }
                return candidate
            }

            val mirrorUri = runCatching { URI(trimmedMirror) }.getOrNull() ?: return null
            val mirrorScheme = mirrorUri.scheme?.lowercase() ?: return null
            if ((mirrorScheme != "http" && mirrorScheme != "https") ||
                mirrorUri.host.isNullOrBlank() ||
                !mirrorUri.userInfo.isNullOrEmpty()
            ) {
                return null
            }

            val mirrorBasePath = (mirrorUri.rawPath ?: "").trimEnd('/')
            val origPath = (origUri.rawPath ?: "/").let { if (it.startsWith("/")) it else "/$it" }
            val combinedPath = if (mirrorBasePath.isEmpty()) origPath else mirrorBasePath + origPath
            val portPart = if (mirrorUri.port > 0) ":${mirrorUri.port}" else ""
            val queryPart = origUri.rawQuery?.let { "?$it" }.orEmpty()
            val fragmentPart = origUri.rawFragment?.let { "#$it" }.orEmpty()
            return "$mirrorScheme://${mirrorUri.host}$portPart$combinedPath$queryPart$fragmentPart"
        }

        val quickPresets: List<NetworkRoutingRule> = listOf(
            NetworkRoutingRule(
                name = "Last.fm 反代镜像",
                enabled = true,
                scope = NetworkRouteScope.SCROBBLE,
                hostPattern = "ws.audioscrobbler.com",
                proxyKind = NetworkProxyKind.MIRROR_DOMAIN,
                mirrorBaseUrl = "https://lastfm-proxy.example.com"
            ),
            NetworkRoutingRule(
                name = "ListenBrainz 代理",
                enabled = true,
                scope = NetworkRouteScope.SCROBBLE,
                hostPattern = "api.listenbrainz.org",
                proxyKind = NetworkProxyKind.HTTP,
                proxyHost = "127.0.0.1",
                proxyPort = 7890
            ),
            NetworkRoutingRule(
                name = "GitHub Raw 插件镜像",
                enabled = true,
                scope = NetworkRouteScope.JS_PLUGINS,
                hostPattern = "raw.githubusercontent.com",
                proxyKind = NetworkProxyKind.MIRROR_DOMAIN,
                mirrorBaseUrl = "https://ghfast.top/https://raw.githubusercontent.com"
            ),
            NetworkRoutingRule(
                name = "自定义 NAS SOCKS5 代理",
                enabled = true,
                scope = NetworkRouteScope.REMOTE_NAS,
                hostPattern = "*.local, 192.168.*",
                proxyKind = NetworkProxyKind.SOCKS5,
                proxyHost = "127.0.0.1",
                proxyPort = 1080
            )
        )
    }
}
