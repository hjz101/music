package com.hjz101.music.storage

import android.content.Context
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.TopListSummary
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import com.hjz101.music.plugin.QuickJsPluginRuntime
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.remote.NetworkProxyRoutingStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class PluginRepository(
    private val storageDir: File,
    private val shims: ShimSources,
    httpClient: HttpBridgeClient? = null,
    proxyRoutingStore: NetworkProxyRoutingStore? = null
) {
    private val httpClient: HttpBridgeClient =
        httpClient ?: OkHttpBridgeClient(proxyRoutingStore = proxyRoutingStore)
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val pluginsDir = File(storageDir, "plugins").apply { mkdirs() }
    private val pluginsManifestFile = File(storageDir, "plugins.json")
    private val favoritesFile = File(storageDir, "favorites.json")

    private val repoMutex = Mutex()
    private val runtimes = ConcurrentHashMap<String, QuickJsPluginRuntime>()

    private val _plugins = MutableStateFlow<List<InstalledPlugin>>(emptyList())
    val plugins: StateFlow<List<InstalledPlugin>> = _plugins.asStateFlow()

    private val _favorites = MutableStateFlow<List<Track>>(emptyList())
    val favorites: StateFlow<List<Track>> = _favorites.asStateFlow()

    init {
        storageDir.mkdirs()
        _plugins.value = readJsonList(pluginsManifestFile)
        _favorites.value = readJsonList(favoritesFile)
    }

    fun hasSearchCapablePlugin(): Boolean =
        _plugins.value.any { it.isEnabled && it.protocol == PluginProtocolKind.MUSICFREE }

    suspend fun loadAllEnabled() = repoMutex.withLock {
        val snapshot = _plugins.value.filter { it.isEnabled }
        for (plugin in snapshot) {
            if (runtimes.containsKey(plugin.id)) continue
            val scriptFile = File(pluginsDir, plugin.fileName)
            if (!scriptFile.exists()) continue
            val code = withContext(Dispatchers.IO) { runCatching { scriptFile.readText(Charsets.UTF_8) }.getOrNull() }
                ?: continue
            val rt = QuickJsPluginRuntime(plugin.id, plugin.protocol, shims, httpClient)
            try {
                rt.loadPlugin(code)
                runtimes[plugin.id] = rt
            } catch (c: CancellationException) {
                rt.close()
                throw c
            } catch (_: Throwable) {
                rt.close()
            }
        }
    }

    suspend fun importPlugin(code: String, sourceUrl: String? = null): InstalledPlugin {
        if (code.toByteArray(Charsets.UTF_8).size > MAX_SCRIPT_BYTES) {
            throw IllegalArgumentException("插件脚本体积超过 5 MB 上限")
        }
        val detected = when (val result = PluginFormatDetector.detect(code)) {
            is PluginDetectionResult.Supported -> result
            is PluginDetectionResult.Unsupported -> throw IllegalArgumentException(result.reason)
        }
        val id = UUID.randomUUID().toString().take(12)
        val runtime = QuickJsPluginRuntime(id, detected.protocol, shims, httpClient)
        val meta = try {
            runtime.loadPlugin(code)
        } catch (err: Throwable) {
            runtime.close()
            throw err
        }

        val fileName = "$id.js"
        val cleanVersion = meta.version.trim().trimStart('v', 'V').ifBlank { "1.0.0" }
        val record = InstalledPlugin(
            id = id,
            name = meta.name.ifBlank { detected.headerName ?: id },
            version = cleanVersion,
            protocol = detected.protocol,
            isEnabled = true,
            fileName = fileName,
            sourceUrl = sourceUrl?.let { LogRedactor.redact(it) },
            supportedPlatforms = meta.supportedPlatforms
        )
        repoMutex.withLock {
            withContext(Dispatchers.IO) {
                File(pluginsDir, fileName).writeText(code, Charsets.UTF_8)
            }
            runtimes[id] = runtime
            _plugins.update { it + record }
            withContext(Dispatchers.IO) {
                writeJsonListAtomically(pluginsManifestFile, _plugins.value)
            }
        }
        return record
    }

    suspend fun importPluginFromUrl(url: String): InstalledPlugin {
        val imported = importFromUrlOrSubscription(url)
        return imported.firstOrNull() ?: throw IllegalStateException("未在订阅链接中找到可导入的插件")
    }

    /**
     * Supports both single `.js` plugin URLs and MusicFree-compatible `plugins.json` subscription URLs
     * (`{"plugins":[{"name":"...","url":"https://...js"}]}` or a bare JSON array).
     */
    suspend fun importFromUrlOrSubscription(url: String): List<InstalledPlugin> {
        val parsed = url.trim().toHttpUrlOrNull()
            ?: throw IllegalArgumentException("仅支持有效的 http/https 插件或订阅地址")
        if (parsed.username.isNotEmpty() || parsed.password.isNotEmpty()) {
            throw IllegalArgumentException("禁止导入包含内嵌账号密码的 URL")
        }
        val resp = httpClient.send(BridgeHttpRequest(url = parsed.toString(), method = "GET"))
        if (resp.statusCode !in 200..299) {
            throw IllegalStateException("下载插件失败（HTTP ${resp.statusCode}）")
        }
        val trimmedBody = resp.body.trimStart('\uFEFF').trim()
        if (trimmedBody.startsWith("{") || trimmedBody.startsWith("[")) {
            val urls = extractSubscriptionPluginUrls(trimmedBody)
            if (urls.isEmpty()) {
                throw IllegalArgumentException("JSON 订阅中未找到有效的插件 url 字段")
            }
            val imported = mutableListOf<InstalledPlugin>()
            val existingUrls = _plugins.value.mapNotNull { it.sourceUrl }.toSet()
            for (pluginUrl in urls.take(30)) {
                val redacted = LogRedactor.redact(pluginUrl)
                if (redacted in existingUrls) continue
                runCatching {
                    val subResp = httpClient.send(BridgeHttpRequest(url = pluginUrl, method = "GET"))
                    if (subResp.statusCode in 200..299) {
                        importPlugin(subResp.body, sourceUrl = pluginUrl)
                    } else {
                        null
                    }
                }.getOrNull()?.let { imported.add(it) }
            }
            if (imported.isEmpty()) {
                throw IllegalStateException("订阅中的插件均已安装或下载失败")
            }
            return imported
        }
        return listOf(importPlugin(resp.body, sourceUrl = parsed.toString()))
    }

    private fun extractSubscriptionPluginUrls(rawJson: String): List<String> {
        val root = runCatching { json.parseToJsonElement(rawJson) }.getOrNull() ?: return emptyList()
        val array = when (root) {
            is JsonArray -> root
            is JsonObject -> (root["plugins"] as? JsonArray) ?: (root["data"] as? JsonArray)
            else -> null
        } ?: return emptyList()

        return array.mapNotNull { el ->
            when (el) {
                is JsonObject -> el["url"]?.jsonPrimitive?.contentOrNull?.trim()
                else -> el.jsonPrimitive.contentOrNull?.trim()
            }?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
        }.distinct()
    }

    suspend fun deletePlugin(pluginId: String) = repoMutex.withLock {
        val target = _plugins.value.firstOrNull { it.id == pluginId } ?: return@withLock
        runtimes.remove(pluginId)?.close()
        _plugins.update { list -> list.filterNot { it.id == pluginId } }
        withContext(Dispatchers.IO) {
            File(pluginsDir, target.fileName).delete()
            writeJsonListAtomically(pluginsManifestFile, _plugins.value)
        }
    }

    private fun matchingMusicFreePlugins(platformCode: String?): List<InstalledPlugin> {
        val enabled = _plugins.value.filter { it.isEnabled && it.protocol == PluginProtocolKind.MUSICFREE }
        if (platformCode.isNullOrBlank()) return enabled
        val normalized = PlatformCode.normalize(platformCode) ?: platformCode
        val matched = enabled.filter { plugin ->
            plugin.supportedPlatforms.any { PlatformCode.normalize(it) == normalized }
        }
        return matched.ifEmpty { enabled }
    }

    suspend fun searchAll(query: String, platformCode: String? = null): List<Track> {
        val normalizedPlatform = platformCode?.let { PlatformCode.normalize(it) ?: it.lowercase() }
        val results = mutableListOf<Track>()
        val seen = mutableSetOf<String>()
        val catalogPlugins = _plugins.value.filter {
            it.isEnabled && (it.protocol == PluginProtocolKind.MUSICFREE || it.protocol == PluginProtocolKind.CR3)
        }
        for (plugin in catalogPlugins) {
            val rt = runtimes[plugin.id] ?: continue
            val list = try {
                when (plugin.protocol) {
                    PluginProtocolKind.MUSICFREE -> {
                        if (normalizedPlatform != null &&
                            plugin.supportedPlatforms.isNotEmpty() &&
                            plugin.supportedPlatforms.none { PlatformCode.normalize(it) == normalizedPlatform }
                        ) {
                            emptyList()
                        } else {
                            rt.searchMusicFree(query, page = 1)
                        }
                    }
                    PluginProtocolKind.CR3 -> rt.searchCr3(query, platformCode = normalizedPlatform)
                    else -> emptyList()
                }
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                emptyList()
            }
            for (t in list) {
                if (seen.add(t.stableKey)) results.add(t)
            }
        }
        return results
    }

    suspend fun fetchTopLists(platformCode: String? = null): List<TopListSummary> {
        val results = mutableListOf<TopListSummary>()
        val seen = HashSet<String>()
        for (plugin in matchingMusicFreePlugins(platformCode)) {
            val rt = runtimes[plugin.id] ?: continue
            val list = try {
                rt.fetchMusicFreeTopLists()
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                emptyList()
            }
            for (item in list) { if (seen.add("${item.pluginId}:${item.id}")) results.add(item) }
            if (results.isNotEmpty()) break
        }
        return results
    }

    suspend fun fetchTopListDetail(topList: TopListSummary): List<Track> {
        val targetRt = topList.pluginId?.let { runtimes[it] }
            ?: matchingMusicFreePlugins(topList.platformCode).firstNotNullOfOrNull { runtimes[it.id] }
            ?: return emptyList()
        return try {
            targetRt.fetchMusicFreeTopListDetail(topList)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }
    }

    suspend fun fetchRecommendSheets(platformCode: String? = null, page: Int = 1): List<RemotePlaylist> {
        val results = mutableListOf<RemotePlaylist>()
        val seen = HashSet<String>()
        for (plugin in matchingMusicFreePlugins(platformCode)) {
            val rt = runtimes[plugin.id] ?: continue
            val list = try {
                rt.fetchMusicFreeRecommendSheets(page)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                emptyList()
            }
            for (item in list) { if (seen.add("${item.pluginId}:${item.id}")) results.add(item) }
            if (results.isNotEmpty()) break
        }
        return results
    }

    suspend fun fetchSheetTracks(sheet: RemotePlaylist, page: Int = 1): List<Track> {
        val targetRt = sheet.pluginId?.let { runtimes[it] }
            ?: matchingMusicFreePlugins(sheet.platformCode).firstNotNullOfOrNull { runtimes[it.id] }
            ?: return emptyList()
        return try {
            targetRt.fetchMusicFreeSheetTracks(sheet, page)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }
    }

    suspend fun resolveMedia(
        track: Track,
        quality: AudioQuality,
        excludeResolverIds: Set<String> = emptySet()
    ): ResolvedMediaSource? {
        val platform = PlatformCode.normalize(track.platformCode) ?: "tx"
        // Build ordered resolver tasks preserving strict priority: LX/QT -> CR3 -> origin MusicFree
        val tasks = mutableListOf<suspend () -> ResolvedMediaSource?>()

        val primaryResolvers = _plugins.value.filter {
            it.isEnabled &&
                it.id !in excludeResolverIds &&
                (it.protocol == PluginProtocolKind.LX || it.protocol == PluginProtocolKind.QT) &&
                (it.supportedPlatforms.isEmpty() || it.supportedPlatforms.any { p -> PlatformCode.normalize(p) == platform })
        }
        for (plugin in primaryResolvers) {
            val rt = runtimes[plugin.id] ?: continue
            tasks.add {
                when (plugin.protocol) {
                    PluginProtocolKind.LX -> rt.resolveLxMedia(track, platform, quality)
                    PluginProtocolKind.QT -> rt.resolveQtMedia(track, platform, quality)
                    else -> null
                }
            }
        }

        val cr3Resolvers = _plugins.value.filter {
            it.isEnabled &&
                it.id !in excludeResolverIds &&
                it.protocol == PluginProtocolKind.CR3 &&
                (it.supportedPlatforms.isEmpty() || it.supportedPlatforms.any { p -> PlatformCode.normalize(p) == platform })
        }
        for (plugin in cr3Resolvers) {
            val rt = runtimes[plugin.id] ?: continue
            tasks.add { rt.resolveCr3Media(track, platform, quality) }
        }

        val originRt = runtimes[track.sourceId]
        if (originRt != null && originRt.protocol == PluginProtocolKind.MUSICFREE && originRt.pluginId !in excludeResolverIds) {
            tasks.add { originRt.resolveMusicFreeMedia(track, quality) }
        }

        if (tasks.isEmpty()) return null
        if (tasks.size == 1) {
            return withTimeoutOrNull(PER_SOURCE_RESOLVE_TIMEOUT_MS) {
                try {
                    tasks[0]()
                } catch (c: CancellationException) {
                    throw c
                } catch (_: Throwable) {
                    null
                }
            }
        }

        // Race all eligible resolvers concurrently while honoring deterministic priority order
        return withTimeoutOrNull(TOTAL_RESOLVE_TIMEOUT_MS) {
            coroutineScope {
                val deferreds = tasks.map { task ->
                    async {
                        withTimeoutOrNull(PER_SOURCE_RESOLVE_TIMEOUT_MS) {
                            try {
                                task()
                            } catch (c: CancellationException) {
                                throw c
                            } catch (_: Throwable) {
                                null
                            }
                        }
                    }
                }
                var winner: ResolvedMediaSource? = null
                for (i in deferreds.indices) {
                    val result = deferreds[i].await()
                    if (result != null) {
                        winner = result
                        for (j in (i + 1) until deferreds.size) {
                            deferreds[j].cancel()
                        }
                        break
                    }
                }
                winner
            }
        }
    }

    suspend fun fetchLyrics(track: Track, preferBestMatch: Boolean = false): LyricDocument? {
        var bestDoc: LyricDocument? = null
        var bestScore = 0

        val originPluginId = track.sourceId.substringBefore("::")
        val originRt = runtimes[track.sourceId] ?: runtimes[originPluginId]
        if (originRt != null) {
            val originDoc = try {
                when (originRt.protocol) {
                    PluginProtocolKind.MUSICFREE -> originRt.fetchMusicFreeLyric(track)
                    PluginProtocolKind.CR3 -> originRt.fetchCr3Lyric(track)
                    else -> null
                }
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            val originScore = com.hjz101.music.lyrics.LyricMatcher.scoreLyricDocument(originDoc)
            if (originDoc != null && originScore > bestScore) {
                bestDoc = originDoc
                bestScore = originScore
            }
            // Fast path: origin returned solid synced (or word-level) lyrics and caller didn't force cross-plugin re-match
            if (!preferBestMatch && (bestScore >= 115 || bestScore >= 80)) {
                return bestDoc
            }
        }

        // Cross-plugin accurate fallback (also serves local/remote tracks & low-quality/missing origin lyrics)
        val query = com.hjz101.music.lyrics.LyricMatcher.buildSearchQuery(track)
        if (query.isBlank()) return bestDoc

        val otherPlugins = _plugins.value.filter {
            it.isEnabled &&
                it.protocol == PluginProtocolKind.MUSICFREE &&
                (preferBestMatch || it.id != track.sourceId || bestScore < 65)
        }
        val rankedCandidates = mutableListOf<Pair<Double, Track>>()
        for (plugin in otherPlugins) {
            val rt = runtimes[plugin.id] ?: continue
            val hits = try {
                rt.searchMusicFree(query, page = 1)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                emptyList()
            }
            for (cand in hits.take(8)) {
                if (cand.stableKey == track.stableKey) continue
                val matchScore = com.hjz101.music.lyrics.LyricMatcher.scoreCandidateTrack(track, cand)
                if (matchScore >= 42.0) {
                    rankedCandidates.add(matchScore to cand)
                }
            }
        }

        val topCandidates = rankedCandidates
            .sortedByDescending { it.first }
            .distinctBy { it.second.stableKey }
            .take(3)

        for ((_, cand) in topCandidates) {
            val rt = runtimes[cand.sourceId] ?: continue
            val doc = try {
                rt.fetchMusicFreeLyric(cand)

            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            val score = com.hjz101.music.lyrics.LyricMatcher.scoreLyricDocument(doc)
            if (doc != null && score > bestScore) {
                bestDoc = doc
                bestScore = score
            }
            if (bestScore >= 115) break
        }

        // Fallback to any enabled CR3 plugin that can fetch lyrics for this platform
        if (bestScore < 115) {
            for (plugin in _plugins.value.filter { it.isEnabled && it.protocol == PluginProtocolKind.CR3 }) {
                val rt = runtimes[plugin.id] ?: continue
                val doc = try {
                    rt.fetchCr3Lyric(track)
                } catch (c: CancellationException) {
                    throw c
                } catch (_: Throwable) {
                    null
                }
                val score = com.hjz101.music.lyrics.LyricMatcher.scoreLyricDocument(doc)
                if (doc != null && score > bestScore) {
                    bestDoc = doc
                    bestScore = score
                }
                if (bestScore >= 115) break
            }
        }

        return bestDoc
    }

    suspend fun toggleFavorite(track: Track) = repoMutex.withLock {
        _favorites.update { cur ->
            if (cur.any { it.stableKey == track.stableKey }) {
                cur.filterNot { it.stableKey == track.stableKey }
            } else {
                listOf(track) + cur
            }
        }
        val snapshot = _favorites.value
        withContext(Dispatchers.IO) {
            writeJsonListAtomically(favoritesFile, snapshot)
        }
    }

    suspend fun replaceFavorites(tracks: List<Track>) = repoMutex.withLock {
        val deduped = tracks.distinctBy { it.stableKey }
        _favorites.value = deduped
        withContext(Dispatchers.IO) {
            writeJsonListAtomically(favoritesFile, deduped)
        }
    }

    fun closeAll() {
        runtimes.values.forEach { it.close() }
        runtimes.clear()
    }

    private inline fun <reified T> readJsonList(file: File): List<T> {
        if (!file.exists()) return emptyList()
        return runCatching { json.decodeFromString<List<T>>(file.readText(Charsets.UTF_8)) }
            .getOrDefault(emptyList())
    }

    private inline fun <reified T> writeJsonListAtomically(file: File, items: List<T>) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(items), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            tmp.copyTo(file, overwrite = true)
            tmp.delete()
        }
    }

    companion object {
        const val MAX_SCRIPT_BYTES = 5 * 1024 * 1024
        private const val PER_SOURCE_RESOLVE_TIMEOUT_MS = 8_000L
        private const val TOTAL_RESOLVE_TIMEOUT_MS = 15_000L

        fun loadShimsFromAssets(context: Context): ShimSources {
            fun readAsset(name: String): String =
                context.assets.open(name).bufferedReader(Charsets.UTF_8).use { it.readText() }
            return ShimSources(
                coreShims = readAsset("core-shims.js"),
                bootstrapMusicFree = readAsset("bootstrap-musicfree.js"),
                bootstrapLx = readAsset("bootstrap-lx.js"),
                bootstrapQt = readAsset("bootstrap-qt.js"),
                bootstrapCr3 = readAsset("bootstrap-cr3.js")
            )
        }
    }
}
