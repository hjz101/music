package com.hjz101.music.ui.extras

import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.CancellationException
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
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.File
import java.util.UUID

@Serializable
data class PluginSubscriptionEntry(
    val id: String = UUID.randomUUID().toString().take(12),
    val name: String = "",
    val url: String,
    val autoUpdate: Boolean = true,
    val lastSyncedAtMs: Long? = null,
    val pluginCount: Int = 0,
    val lastError: String? = null
)

@Serializable
data class PluginSubscriptionHubState(
    val autoUpdateOnLaunch: Boolean = true,
    val entries: List<PluginSubscriptionEntry> = emptyList()
)

sealed class SubscriptionUrlValidation {
    data class Valid(val normalizedUrl: String) : SubscriptionUrlValidation()
    data class Invalid(val reason: String) : SubscriptionUrlValidation()
}

data class SubscriptionRefreshResult(
    val entryId: String,
    val success: Boolean,
    val syncedCount: Int,
    val errorMessage: String? = null
)

/**
 * Persistent store managing multiple JS plugin subscription URLs with strict SSRF/URL validation,
 * per-subscription auto-update toggles, sync metadata, and one-tap refresh delegation to [PluginRepository].
 */
class PluginSubscriptionHubStore(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val file = File(storageDir, "plugin_subscriptions.json")
    private val mutex = Mutex()

    private val _state = MutableStateFlow(PluginSubscriptionHubState())
    val state: StateFlow<PluginSubscriptionHubState> = _state.asStateFlow()

    val entries: List<PluginSubscriptionEntry>
        get() = _state.value.entries

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val loaded = json.decodeFromString<PluginSubscriptionHubState>(file.readText(Charsets.UTF_8))
                val safeEntries = loaded.entries.filter {
                    validateSubscriptionUrl(it.url) is SubscriptionUrlValidation.Valid
                }
                _state.value = loaded.copy(entries = safeEntries)
            }
        }
    }

    suspend fun addSubscription(
        url: String,
        name: String = "",
        autoUpdate: Boolean = true
    ): Result<PluginSubscriptionEntry> = mutex.withLock {
        val validated = when (val check = validateSubscriptionUrl(url)) {
            is SubscriptionUrlValidation.Valid -> check.normalizedUrl
            is SubscriptionUrlValidation.Invalid -> return Result.failure(IllegalArgumentException(check.reason))
        }
        val current = _state.value
        if (current.entries.any { it.url.equals(validated, ignoreCase = true) }) {
            return Result.failure(IllegalArgumentException("该订阅地址已存在"))
        }
        val entry = PluginSubscriptionEntry(
            id = UUID.randomUUID().toString().take(12),
            name = name.trim(),
            url = validated,
            autoUpdate = autoUpdate
        )
        val next = current.copy(entries = listOf(entry) + current.entries)
        _state.value = next
        persist(next)
        Result.success(entry)
    }

    suspend fun updateSubscription(
        id: String,
        name: String? = null,
        url: String? = null,
        autoUpdate: Boolean? = null
    ): Result<PluginSubscriptionEntry> = mutex.withLock {
        val current = _state.value
        val existing = current.entries.firstOrNull { it.id == id }
            ?: return Result.failure(IllegalArgumentException("未找到对应订阅记录"))

        val nextUrl = if (url != null) {
            when (val check = validateSubscriptionUrl(url)) {
                is SubscriptionUrlValidation.Valid -> {
                    val dup = current.entries.any {
                        it.id != id && it.url.equals(check.normalizedUrl, ignoreCase = true)
                    }
                    if (dup) return Result.failure(IllegalArgumentException("目标订阅地址已存在"))
                    check.normalizedUrl
                }
                is SubscriptionUrlValidation.Invalid -> {
                    return Result.failure(IllegalArgumentException(check.reason))
                }
            }
        } else {
            existing.url
        }

        val updated = existing.copy(
            name = name?.trim() ?: existing.name,
            url = nextUrl,
            autoUpdate = autoUpdate ?: existing.autoUpdate
        )
        val next = current.copy(
            entries = current.entries.map { if (it.id == id) updated else it }
        )
        _state.value = next
        persist(next)
        Result.success(updated)
    }

    suspend fun deleteSubscription(id: String): Boolean = mutex.withLock {
        val current = _state.value
        val filtered = current.entries.filterNot { it.id == id }
        if (filtered.size == current.entries.size) return false
        val next = current.copy(entries = filtered)
        _state.value = next
        persist(next)
        true
    }

    suspend fun setAutoUpdateOnLaunch(enabled: Boolean) = mutex.withLock {
        val next = _state.value.copy(autoUpdateOnLaunch = enabled)
        _state.value = next
        persist(next)
    }

    suspend fun recordSyncResult(
        id: String,
        syncedCount: Int,
        errorMessage: String? = null,
        syncedAtMs: Long = System.currentTimeMillis()
    ) = mutex.withLock {
        val current = _state.value
        val nextEntries = current.entries.map { entry ->
            if (entry.id != id) {
                entry
            } else {
                entry.copy(
                    lastSyncedAtMs = if (errorMessage == null) syncedAtMs else entry.lastSyncedAtMs,
                    pluginCount = if (errorMessage == null) syncedCount.coerceAtLeast(0) else entry.pluginCount,
                    lastError = errorMessage?.let { LogRedactor.redact(it) }
                )
            }
        }
        val next = current.copy(entries = nextEntries)
        _state.value = next
        persist(next)
    }

    suspend fun refreshSingle(
        id: String,
        repository: PluginRepository
    ): SubscriptionRefreshResult {
        val entry = _state.value.entries.firstOrNull { it.id == id }
            ?: return SubscriptionRefreshResult(id, success = false, syncedCount = 0, errorMessage = "未找到对应订阅")

        val validation = validateSubscriptionUrl(entry.url)
        if (validation is SubscriptionUrlValidation.Invalid) {
            recordSyncResult(id, syncedCount = entry.pluginCount, errorMessage = validation.reason)
            return SubscriptionRefreshResult(id, success = false, syncedCount = 0, errorMessage = validation.reason)
        }

        return try {
            val imported = repository.importFromUrlOrSubscription(entry.url)
            val count = imported.size
            recordSyncResult(id, syncedCount = count, errorMessage = null)
            SubscriptionRefreshResult(id, success = true, syncedCount = count)
        } catch (c: CancellationException) {
            throw c
        } catch (t: Throwable) {
            val safeError = LogRedactor.redact(t.message ?: "订阅刷新失败")
            // "订阅中的插件均已安装" means subscription itself was reachable and up to date
            if (safeError.contains("均已安装")) {
                val installedCount = repository.plugins.value.count { it.sourceUrl != null }
                val effectiveCount = entry.pluginCount.coerceAtLeast(if (installedCount > 0) 1 else 0)
                recordSyncResult(id, syncedCount = effectiveCount, errorMessage = null)
                SubscriptionRefreshResult(id, success = true, syncedCount = 0)
            } else {
                recordSyncResult(id, syncedCount = entry.pluginCount, errorMessage = safeError)
                SubscriptionRefreshResult(id, success = false, syncedCount = 0, errorMessage = safeError)
            }
        }
    }

    suspend fun refreshAll(
        repository: PluginRepository,
        onlyAutoUpdate: Boolean = false
    ): List<SubscriptionRefreshResult> {
        val targets = _state.value.entries.filter { !onlyAutoUpdate || it.autoUpdate }
        val results = mutableListOf<SubscriptionRefreshResult>()
        for (entry in targets) {
            results.add(refreshSingle(entry.id, repository))
        }
        return results
    }

    private suspend fun persist(stateToWrite: PluginSubscriptionHubState) = withContext(Dispatchers.IO) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(stateToWrite), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }

    companion object {
        private val ipv4Regex = Regex("""^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$""")

        /**
         * Validates a plugin subscription URL and blocks SSRF targets:
         * - Only `http` / `https` schemes allowed
         * - No embedded username/password credentials
         * - Rejects loopback, RFC1918 private networks, link-local / cloud metadata,
         *   CGNAT, multicast, IPv6 ULA/link-local/loopback, and `.local` / `.internal` hostnames.
         */
        fun validateSubscriptionUrl(rawUrl: String): SubscriptionUrlValidation {
            val trimmed = rawUrl.trim()
            if (trimmed.isEmpty()) {
                return SubscriptionUrlValidation.Invalid("请输入订阅地址")
            }
            val parsed = trimmed.toHttpUrlOrNull()
                ?: return SubscriptionUrlValidation.Invalid("仅支持有效的 http/https 订阅 URL")
            if (parsed.scheme != "http" && parsed.scheme != "https") {
                return SubscriptionUrlValidation.Invalid("仅支持 http 或 https 协议")
            }
            if (parsed.username.isNotEmpty() || parsed.password.isNotEmpty()) {
                return SubscriptionUrlValidation.Invalid("禁止使用包含账号密码的 URL")
            }

            val host = parsed.host.trim().trim('[', ']').lowercase()
            if (host.isEmpty()) {
                return SubscriptionUrlValidation.Invalid("订阅地址缺少有效主机名")
            }
            if (isBlockedHost(host)) {
                return SubscriptionUrlValidation.Invalid("已拦截内网/回环/元数据地址（SSRF 防护）")
            }
            return SubscriptionUrlValidation.Valid(parsed.toString())
        }

        private fun isBlockedHost(host: String): Boolean {
            if (host == "localhost" ||
                host.endsWith(".localhost") ||
                host.endsWith(".local") ||
                host.endsWith(".internal") ||
                host.endsWith(".home.arpa") ||
                host == "metadata.google.internal"
            ) {
                return true
            }

            // IPv4 literal check (OkHttp canonicalizes hex/octal/integer IPv4 to dotted quad)
            val ipv4Match = ipv4Regex.matchEntire(host)
            if (ipv4Match != null) {
                val o1 = ipv4Match.groupValues[1].toIntOrNull() ?: return true
                val o2 = ipv4Match.groupValues[2].toIntOrNull() ?: return true
                val o3 = ipv4Match.groupValues[3].toIntOrNull() ?: return true
                val o4 = ipv4Match.groupValues[4].toIntOrNull() ?: return true
                if (o1 !in 0..255 || o2 !in 0..255 || o3 !in 0..255 || o4 !in 0..255) return true
                return isBlockedIpv4(o1, o2)
            }

            // IPv6 literal check
            if (host.contains(':')) {
                val normalized = host.substringBefore('%').lowercase()
                if (normalized == "::" || normalized == "::1" || normalized == "0:0:0:0:0:0:0:1") {
                    return true
                }
                if (normalized.startsWith("fe8") ||
                    normalized.startsWith("fe9") ||
                    normalized.startsWith("fea") ||
                    normalized.startsWith("feb") ||
                    normalized.startsWith("fc") ||
                    normalized.startsWith("fd") ||
                    normalized.startsWith("ff")
                ) {
                    return true
                }
                if (normalized.startsWith("::ffff:")) {
                    val mapped = normalized.removePrefix("::ffff:")
                    val mappedMatch = ipv4Regex.matchEntire(mapped)
                    if (mappedMatch != null) {
                        val o1 = mappedMatch.groupValues[1].toIntOrNull() ?: return true
                        val o2 = mappedMatch.groupValues[2].toIntOrNull() ?: return true
                        return isBlockedIpv4(o1, o2)
                    }
                    // Hex-encoded IPv4-mapped IPv6 like ::ffff:7f00:1 or ::ffff:a9fe:a9fe
                    val parts = mapped.split(':')
                    if (parts.size == 2) {
                        val hi = parts[0].toIntOrNull(16) ?: return true
                        val o1 = (hi ushr 8) and 0xFF
                        val o2 = hi and 0xFF
                        return isBlockedIpv4(o1, o2)
                    }
                    return true
                }
            }
            return false
        }

        private fun isBlockedIpv4(o1: Int, o2: Int): Boolean = when {
            o1 == 0 -> true // 0.0.0.0/8
            o1 == 10 -> true // 10.0.0.0/8
            o1 == 127 -> true // 127.0.0.0/8 loopback
            o1 == 169 && o2 == 254 -> true // 169.254.0.0/16 link-local & cloud metadata
            o1 == 172 && o2 in 16..31 -> true // 172.16.0.0/12
            o1 == 192 && o2 == 168 -> true // 192.168.0.0/16
            o1 == 100 && o2 in 64..127 -> true // 100.64.0.0/10 CGNAT
            o1 >= 224 -> true // Multicast / reserved / broadcast
            else -> false
        }
    }
}
