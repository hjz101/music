package com.hjz101.music.storage

import android.content.Context
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import com.hjz101.music.plugin.QuickJsPluginRuntime
import com.hjz101.music.plugin.ShimSources
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

class PluginRepository(
    private val storageDir: File,
    private val shims: ShimSources,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val pluginsDir = File(storageDir, "plugins").apply { mkdirs() }
    private val pluginsManifestFile = File(storageDir, "plugins.json")
    private val favoritesFile = File(storageDir, "favorites.json")

    private val runtimes = mutableMapOf<String, QuickJsPluginRuntime>()

    private val _plugins = MutableStateFlow<List<InstalledPlugin>>(emptyList())
    val plugins: StateFlow<List<InstalledPlugin>> = _plugins.asStateFlow()

    private val _favorites = MutableStateFlow<List<Track>>(emptyList())
    val favorites: StateFlow<List<Track>> = _favorites.asStateFlow()

    init {
        storageDir.mkdirs()
        _plugins.value = readJsonList(pluginsManifestFile)
        _favorites.value = readJsonList(favoritesFile)
    }

    suspend fun loadAllEnabled() {
        for (plugin in _plugins.value.filter { it.isEnabled }) {
            if (runtimes.containsKey(plugin.id)) continue
            val scriptFile = File(pluginsDir, plugin.fileName)
            if (!scriptFile.exists()) continue
            runCatching {
                val rt = QuickJsPluginRuntime(plugin.id, plugin.protocol, shims, httpClient)
                rt.loadPlugin(scriptFile.readText(Charsets.UTF_8))
                runtimes[plugin.id] = rt
            }
        }
    }

    suspend fun importPlugin(code: String, sourceUrl: String? = null): InstalledPlugin {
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
        File(pluginsDir, fileName).writeText(code, Charsets.UTF_8)
        val record = InstalledPlugin(
            id = id,
            name = meta.name.ifBlank { detected.headerName ?: id },
            version = meta.version,
            protocol = detected.protocol,
            isEnabled = true,
            fileName = fileName,
            sourceUrl = sourceUrl,
            supportedPlatforms = meta.supportedPlatforms
        )
        runtimes[id] = runtime
        _plugins.value = _plugins.value + record
        writeJsonList(pluginsManifestFile, _plugins.value)
        return record
    }

    suspend fun importPluginFromUrl(url: String): InstalledPlugin {
        val resp = httpClient.send(BridgeHttpRequest(url = url, method = "GET"))
        if (resp.statusCode !in 200..299) {
            throw IllegalStateException("下载插件失败（HTTP ${resp.statusCode}）")
        }
        return importPlugin(resp.body, sourceUrl = url)
    }

    fun deletePlugin(pluginId: String) {
        runtimes.remove(pluginId)?.close()
        val target = _plugins.value.firstOrNull { it.id == pluginId } ?: return
        File(pluginsDir, target.fileName).delete()
        _plugins.value = _plugins.value.filterNot { it.id == pluginId }
        writeJsonList(pluginsManifestFile, _plugins.value)
    }

    suspend fun searchAll(query: String): List<Track> {
        val results = mutableListOf<Track>()
        val seen = mutableSetOf<String>()
        for (plugin in _plugins.value.filter { it.isEnabled && it.protocol == PluginProtocolKind.MUSICFREE }) {
            val rt = runtimes[plugin.id] ?: continue
            val list = runCatching { rt.searchMusicFree(query, page = 1) }.getOrDefault(emptyList())
            for (t in list) {
                if (seen.add(t.stableKey)) results.add(t)
            }
        }
        return results
    }

    suspend fun resolveMedia(track: Track, quality: AudioQuality): ResolvedMediaSource? {
        // 1. Try external LX resolvers first (matching iOS PlaybackResolver priority)
        val platform = track.platformCode ?: "tx"
        for (plugin in _plugins.value.filter { it.isEnabled && it.protocol == PluginProtocolKind.LX }) {
            val rt = runtimes[plugin.id] ?: continue
            val resolved = runCatching { rt.resolveLxMedia(track, platform, quality) }.getOrNull()
            if (resolved != null) return resolved
        }
        // 2. Fallback to origin MusicFree plugin
        val originRt = runtimes[track.sourceId]
        if (originRt != null && originRt.protocol == PluginProtocolKind.MUSICFREE) {
            return runCatching { originRt.resolveMusicFreeMedia(track, quality) }.getOrNull()
        }
        return null
    }

    suspend fun fetchLyrics(track: Track): LyricDocument? {
        val originRt = runtimes[track.sourceId] ?: return null
        return runCatching { originRt.fetchMusicFreeLyric(track) }.getOrNull()
    }

    fun toggleFavorite(track: Track) {
        val cur = _favorites.value
        val updated = if (cur.any { it.stableKey == track.stableKey }) {
            cur.filterNot { it.stableKey == track.stableKey }
        } else {
            listOf(track) + cur
        }
        _favorites.value = updated
        writeJsonList(favoritesFile, updated)
    }

    fun isFavorite(track: Track): Boolean = _favorites.value.any { it.stableKey == track.stableKey }

    fun closeAll() {
        runtimes.values.forEach { it.close() }
        runtimes.clear()
    }

    private inline fun <reified T> readJsonList(file: File): List<T> {
        if (!file.exists()) return emptyList()
        return runCatching { json.decodeFromString<List<T>>(file.readText(Charsets.UTF_8)) }
            .getOrDefault(emptyList())
    }

    private inline fun <reified T> writeJsonList(file: File, items: List<T>) {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(items), Charsets.UTF_8)
        tmp.renameTo(file)
    }

    companion object {
        fun loadShimsFromAssets(context: Context): ShimSources {
            fun readAsset(name: String): String =
                context.assets.open(name).bufferedReader(Charsets.UTF_8).use { it.readText() }
            return ShimSources(
                coreShims = readAsset("core-shims.js"),
                bootstrapMusicFree = readAsset("bootstrap-musicfree.js"),
                bootstrapLx = readAsset("bootstrap-lx.js"),
                bootstrapQt = readAsset("bootstrap-qt.js")
            )
        }
    }
}
