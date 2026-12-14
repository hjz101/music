package com.hjz101.music.storage

import android.content.Context
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import com.hjz101.music.plugin.QuickJsPluginRuntime
import com.hjz101.music.plugin.ShimSources
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class PluginRepository(
    private val storageDir: File,
    private val shims: ShimSources,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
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
        val record = InstalledPlugin(
            id = id,
            name = meta.name.ifBlank { detected.headerName ?: id },
            version = meta.version,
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
        val parsed = url.trim().toHttpUrlOrNull()
            ?: throw IllegalArgumentException("仅支持有效的 http/https 插件地址")
        if (parsed.username.isNotEmpty() || parsed.password.isNotEmpty()) {
            throw IllegalArgumentException("禁止导入包含内嵌账号密码的 URL")
        }
        val resp = httpClient.send(BridgeHttpRequest(url = parsed.toString(), method = "GET"))
        if (resp.statusCode !in 200..299) {
            throw IllegalStateException("下载插件失败（HTTP ${resp.statusCode}）")
        }
        return importPlugin(resp.body, sourceUrl = parsed.toString())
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

    suspend fun resolveMedia(
        track: Track,
        quality: AudioQuality,
        excludeResolverIds: Set<String> = emptySet()
    ): ResolvedMediaSource? {
        val platform = PlatformCode.normalize(track.platformCode) ?: "tx"
        // 1. Prioritize LX & QT direct resolvers over CR3 / MusicFree (matching iOS PlaybackResolver priority)
        val primaryResolvers = _plugins.value.filter {
            it.isEnabled &&
                it.id !in excludeResolverIds &&
                (it.protocol == PluginProtocolKind.LX || it.protocol == PluginProtocolKind.QT) &&
                (it.supportedPlatforms.isEmpty() || it.supportedPlatforms.any { p -> PlatformCode.normalize(p) == platform })
        }
        for (plugin in primaryResolvers) {
            val rt = runtimes[plugin.id] ?: continue
            val resolved = try {
                when (plugin.protocol) {
                    PluginProtocolKind.LX -> rt.resolveLxMedia(track, platform, quality)
                    PluginProtocolKind.QT -> rt.resolveQtMedia(track, platform, quality)
                    else -> null
                }
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            if (resolved != null) return resolved
        }

        // 2. Fallback to CR3 resolvers
        val cr3Resolvers = _plugins.value.filter {
            it.isEnabled &&
                it.id !in excludeResolverIds &&
                it.protocol == PluginProtocolKind.CR3 &&
                (it.supportedPlatforms.isEmpty() || it.supportedPlatforms.any { p -> PlatformCode.normalize(p) == platform })
        }
        for (plugin in cr3Resolvers) {
            val rt = runtimes[plugin.id] ?: continue
            val resolved = try {
                rt.resolveCr3Media(track, platform, quality)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            if (resolved != null) return resolved
        }

        // 3. Fallback to origin MusicFree plugin
        val originRt = runtimes[track.sourceId]
        if (originRt != null && originRt.protocol == PluginProtocolKind.MUSICFREE && originRt.pluginId !in excludeResolverIds) {
            return try {
                originRt.resolveMusicFreeMedia(track, quality)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
        }
        return null
    }

    suspend fun fetchLyrics(track: Track): LyricDocument? {
        val originPluginId = track.sourceId.substringBefore("::")
        val originRt = runtimes[track.sourceId] ?: runtimes[originPluginId]
        if (originRt != null) {
            val doc = try {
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
            if (doc != null && doc.lines.isNotEmpty()) return doc
        }
        // Fallback to any enabled CR3 plugin that can fetch lyrics for this platform
        for (plugin in _plugins.value.filter { it.isEnabled && it.protocol == PluginProtocolKind.CR3 }) {
            val rt = runtimes[plugin.id] ?: continue
            val doc = try {
                rt.fetchCr3Lyric(track)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            if (doc != null && doc.lines.isNotEmpty()) return doc
        }
        return null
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
