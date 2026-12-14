package com.hjz101.music.plugin

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.function
import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.TopListSummary
import com.hjz101.music.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.io.Closeable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

data class ShimSources(
    val coreShims: String,
    val bootstrapMusicFree: String,
    val bootstrapLx: String,
    val bootstrapQt: String
)

data class LoadedPluginMetadata(
    val name: String,
    val version: String,
    val supportedPlatforms: List<String>
)

class QuickJsPluginRuntime(
    val pluginId: String,
    val protocol: PluginProtocolKind,
    private val shims: ShimSources,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient(),
    private val userVariablesProvider: () -> Map<String, String> = { emptyMap() }
) : Closeable {
    private val json = Json { ignoreUnknownKeys = true }
    private val runtimeMutex = Mutex()
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val callSeq = AtomicInteger(1)
    private val pendingCalls = ConcurrentHashMap<Int, CompletableDeferred<String>>()
    private val timers = ConcurrentHashMap<Int, Job>()
    private val httpJobs = ConcurrentHashMap<Int, Job>()

    @Volatile
    private var isClosed = false
    private var quickJs: QuickJs? = null
    private var lxInitedDeferred = CompletableDeferred<String>()
    private var defaultPluginPlatform: String? = null

    suspend fun loadPlugin(code: String): LoadedPluginMetadata = runtimeMutex.withLock {
        closeInternal()
        isClosed = false
        lxInitedDeferred = CompletableDeferred()
        val qjs = QuickJs.create(Dispatchers.Default)
        quickJs = qjs

        qjs.function("__nativeLog") { _: Array<Any?> ->
            Unit
        }
        qjs.function("__nativeCrypto") { args: Array<Any?> ->
            val op = args.getOrNull(0)?.toString().orEmpty()
            val payload = args.getOrNull(1)?.toString() ?: "{}"
            NativeCryptoBridge.handle(op, payload)
        }
        qjs.function("__nativeGetUserVariables") { _: Array<Any?> ->
            val vars = userVariablesProvider()
            buildJsonObject {
                vars.forEach { (k, v) -> put(k, v) }
            }.toString()
        }
        qjs.function("__hostResolveCall") { args: Array<Any?> ->
            val id = (args.getOrNull(0) as? Number)?.toInt() ?: return@function Unit
            val payload = args.getOrNull(1)?.toString() ?: "{}"
            pendingCalls.remove(id)?.complete(payload)
            Unit
        }
        qjs.function("__hostLxInited") { args: Array<Any?> ->
            val payload = args.getOrNull(0)?.toString() ?: "{}"
            if (!lxInitedDeferred.isCompleted) {
                lxInitedDeferred.complete(payload)
            }
            Unit
        }
        qjs.function("__nativeSetTimeout") { args: Array<Any?> ->
            val timerId = (args.getOrNull(0) as? Number)?.toInt() ?: return@function Unit
            val delayMs = ((args.getOrNull(1) as? Number)?.toLong() ?: 0L).coerceIn(0L, 30_000L)
            timers[timerId] = ioScope.launch {
                delay(delayMs)
                timers.remove(timerId)
                if (!isClosed && quickJs === qjs) {
                    runCatching { qjs.evaluate<Any?>("__hostFireTimer($timerId);") }
                }
            }
            Unit
        }
        qjs.function("__nativeClearTimeout") { args: Array<Any?> ->
            val timerId = (args.getOrNull(0) as? Number)?.toInt() ?: return@function Unit
            timers.remove(timerId)?.cancel()
            Unit
        }
        qjs.function("__nativeHttpRequest") { args: Array<Any?> ->
            val reqJson = args.getOrNull(0)?.toString() ?: "{}"
            val reqId = (args.getOrNull(1) as? Number)?.toInt() ?: return@function Unit
            httpJobs[reqId] = ioScope.launch {
                try {
                    val respJson = executeNativeHttp(reqJson)
                    if (!isClosed && quickJs === qjs) {
                        val escaped = JsonPrimitive(respJson).toString()
                        runCatching { qjs.evaluate<Any?>("__hostResolveHttp($reqId, $escaped);") }
                    }
                } finally {
                    httpJobs.remove(reqId)
                }
            }
            Unit
        }

        // Load cross-platform core shims + protocol bootstrap from shared/js-shims/
        qjs.evaluate<Any?>(shims.coreShims, "core-shims.js")
        when (protocol) {
            PluginProtocolKind.MUSICFREE -> {
                qjs.evaluate<Any?>(shims.bootstrapMusicFree, "bootstrap-musicfree.js")
                val escapedCode = JsonPrimitive(code).toString()
                val metaJson = qjs.evaluate<String>("__loadMusicFreePlugin($escapedCode);")
                val metaObj = json.parseToJsonElement(metaJson).jsonObject
                val platformName = (metaObj["platform"] as? JsonPrimitive)?.contentOrNull ?: pluginId
                defaultPluginPlatform = PlatformCode.normalize(platformName)
                LoadedPluginMetadata(
                    name = platformName,
                    version = (metaObj["version"] as? JsonPrimitive)?.contentOrNull ?: "0.0.0",
                    supportedPlatforms = listOfNotNull(defaultPluginPlatform ?: platformName)
                )
            }
            PluginProtocolKind.LX -> {
                qjs.evaluate<Any?>(shims.bootstrapLx, "bootstrap-lx.js")
                qjs.evaluate<Any?>(code, "$pluginId.js")
                val syncInited = qjs.evaluate<String>("__lxGetInited();")
                val initedStr = if (syncInited.isNotBlank()) {
                    syncInited
                } else {
                    withTimeoutOrNull(300L) { lxInitedDeferred.await() } ?: ""
                }
                val platforms = parseLxPlatforms(initedStr)
                val detected = PluginFormatDetector.detect(code) as? PluginDetectionResult.Supported
                LoadedPluginMetadata(
                    name = detected?.headerName ?: pluginId,
                    version = detected?.headerVersion ?: "1.0.0",
                    supportedPlatforms = platforms
                )
            }
            PluginProtocolKind.QT -> {
                qjs.evaluate<Any?>(shims.bootstrapQt, "bootstrap-qt.js")
                qjs.evaluate<Any?>(code, "$pluginId.js")
                val infoStr = qjs.evaluate<String>("__qtGetInfo();")
                val infoObj = runCatching { json.parseToJsonElement(infoStr).jsonObject }.getOrNull()
                val detected = PluginFormatDetector.detect(code) as? PluginDetectionResult.Supported
                val name = (infoObj?.get("name") as? JsonPrimitive)?.contentOrNull
                    ?: detected?.headerName
                    ?: pluginId
                val version = (infoObj?.get("version") as? JsonPrimitive)?.contentOrNull
                    ?: detected?.headerVersion
                    ?: "1.0.0"
                val platforms = parseQtPlatforms(infoObj)
                LoadedPluginMetadata(
                    name = name,
                    version = version,
                    supportedPlatforms = platforms.ifEmpty { listOf("tx", "wy", "kw", "kg", "mg") }
                )
            }
        }
    }

    suspend fun searchMusicFree(query: String, page: Int = 1): List<Track> = runtimeMutex.withLock {
        require(protocol == PluginProtocolKind.MUSICFREE) { "Only MusicFree plugins support catalog search" }
        val argsJson = JsonArray(listOf(JsonPrimitive(query), JsonPrimitive(page), JsonPrimitive("music"))).toString()
        val payload = invokeAsyncCall("__mfInvoke", "search", argsJson)
        val obj = json.parseToJsonElement(payload).jsonObject
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") {
            throw IllegalStateException(LogRedactor.redact((obj["error"] as? JsonPrimitive)?.contentOrNull ?: "搜索失败"))
        }
        val valueObj = obj["value"] as? JsonObject ?: return emptyList()
        val dataArr = valueObj["data"] as? JsonArray ?: return emptyList()
        dataArr.mapNotNull { (it as? JsonObject)?.let(::parseTrackItem) }
    }

    suspend fun fetchMusicFreeTopLists(): List<TopListSummary> = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return emptyList()
        val payload = try {
            invokeAsyncCall("__mfInvoke", "getTopLists", "[]")
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return emptyList()
        }
        val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: return emptyList()
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") return emptyList()
        val groups = obj["value"] as? JsonArray ?: return emptyList()
        val results = mutableListOf<TopListSummary>()
        val seen = HashSet<String>()
        for (groupEl in groups) {
            val groupObj = groupEl as? JsonObject ?: continue
            val nested = groupObj["data"] as? JsonArray
            val candidates = nested ?: JsonArray(listOf(groupObj))
            for (itemEl in candidates) {
                val item = itemEl as? JsonObject ?: continue
                val id = (item["id"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: continue
                if (!seen.add(id)) continue
                val title = (item["title"] as? JsonPrimitive)?.contentOrNull
                    ?: (item["name"] as? JsonPrimitive)?.contentOrNull
                    ?: id
                val desc = (item["description"] as? JsonPrimitive)?.contentOrNull
                    ?: (item["updateFrequency"] as? JsonPrimitive)?.contentOrNull
                    ?: "每天更新"
                val artwork = (item["coverImg"] as? JsonPrimitive)?.contentOrNull
                    ?: (item["artwork"] as? JsonPrimitive)?.contentOrNull
                    ?: (item["pic"] as? JsonPrimitive)?.contentOrNull
                val period = (item["period"] as? JsonPrimitive)?.contentOrNull
                val platform = PlatformCode.normalize((item["platform"] as? JsonPrimitive)?.contentOrNull)
                    ?: defaultPluginPlatform
                    ?: pluginId
                results.add(
                    TopListSummary(
                        id = id,
                        platformCode = platform,
                        title = title,
                        description = desc,
                        artworkUrl = artwork,
                        period = period,
                        pluginId = pluginId,
                        rawPayloadJson = item.toString()
                    )
                )
            }
        }
        results
    }

    suspend fun fetchMusicFreeTopListDetail(topList: TopListSummary): List<Track> = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return emptyList()
        val itemObj = topList.rawPayloadJson?.let {
            runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull()
        } ?: buildJsonObject {
            put("id", topList.id)
            put("title", topList.title)
        }
        val argsJson = JsonArray(listOf(itemObj)).toString()
        val payload = try {
            invokeAsyncCall("__mfInvoke", "getTopListDetail", argsJson)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return emptyList()
        }
        val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: return emptyList()
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") return emptyList()
        val valEl = obj["value"] ?: return emptyList()
        val listArr = when (valEl) {
            is JsonArray -> valEl
            is JsonObject -> (valEl["musicList"] as? JsonArray) ?: (valEl["data"] as? JsonArray)
            else -> null
        } ?: return emptyList()
        listArr.mapNotNull { (it as? JsonObject)?.let(::parseTrackItem) }
    }

    suspend fun fetchMusicFreeRecommendSheets(page: Int = 1): List<RemotePlaylist> = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return emptyList()
        val defaultTag = buildJsonObject {
            put("id", "")
            put("title", "默认")
        }
        val argsJson = JsonArray(listOf(defaultTag, JsonPrimitive(page))).toString()
        val payload = try {
            invokeAsyncCall("__mfInvoke", "getRecommendSheetsByTag", argsJson)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return emptyList()
        }
        val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: return emptyList()
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") return emptyList()
        val valEl = obj["value"] ?: return emptyList()
        val dataArr = when (valEl) {
            is JsonArray -> valEl
            is JsonObject -> (valEl["data"] as? JsonArray) ?: (valEl["sheets"] as? JsonArray)
            else -> null
        } ?: return emptyList()
        val seen = HashSet<String>()
        dataArr.mapNotNull { el ->
            val item = el as? JsonObject ?: return@mapNotNull null
            val id = (item["id"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
            if (!seen.add(id)) return@mapNotNull null
            val title = (item["title"] as? JsonPrimitive)?.contentOrNull
                ?: (item["name"] as? JsonPrimitive)?.contentOrNull
                ?: id
            val creator = (item["artist"] as? JsonPrimitive)?.contentOrNull
                ?: (item["creator"] as? JsonPrimitive)?.contentOrNull
                ?: (item["author"] as? JsonPrimitive)?.contentOrNull
            val artwork = (item["artwork"] as? JsonPrimitive)?.contentOrNull
                ?: (item["coverImg"] as? JsonPrimitive)?.contentOrNull
                ?: (item["pic"] as? JsonPrimitive)?.contentOrNull
            val playCount = (item["playCount"] as? JsonPrimitive)?.longOrNull
            val trackCount = (item["worksNum"] as? JsonPrimitive)?.intOrNull
                ?: (item["trackCount"] as? JsonPrimitive)?.intOrNull
            val desc = (item["description"] as? JsonPrimitive)?.contentOrNull
            val platform = PlatformCode.normalize((item["platform"] as? JsonPrimitive)?.contentOrNull)
                ?: defaultPluginPlatform
                ?: pluginId
            RemotePlaylist(
                id = id,
                platformCode = platform,
                title = title,
                creator = creator,
                artworkUrl = artwork,
                playCount = playCount,
                trackCount = trackCount,
                description = desc,
                pluginId = pluginId,
                rawPayloadJson = item.toString()
            )
        }
    }

    suspend fun fetchMusicFreeSheetTracks(sheet: RemotePlaylist, page: Int = 1): List<Track> = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return emptyList()
        val itemObj = sheet.rawPayloadJson?.let {
            runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull()
        } ?: buildJsonObject {
            put("id", sheet.id)
            put("title", sheet.title)
        }
        val argsJson = JsonArray(listOf(itemObj, JsonPrimitive(page))).toString()
        val payload = try {
            invokeAsyncCall("__mfInvoke", "getMusicSheetInfo", argsJson)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return emptyList()
        }
        val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: return emptyList()
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") return emptyList()
        val valEl = obj["value"] ?: return emptyList()
        val listArr = when (valEl) {
            is JsonArray -> valEl
            is JsonObject -> (valEl["musicList"] as? JsonArray) ?: (valEl["data"] as? JsonArray)
            else -> null
        } ?: return emptyList()
        listArr.mapNotNull { (it as? JsonObject)?.let(::parseTrackItem) }
    }

    private fun parseTrackItem(item: JsonObject): Track? {
        val id = (item["id"] as? JsonPrimitive)?.contentOrNull
            ?: (item["songmid"] as? JsonPrimitive)?.contentOrNull
            ?: (item["hash"] as? JsonPrimitive)?.contentOrNull
            ?: (item["mid"] as? JsonPrimitive)?.contentOrNull
            ?: return null
        val title = (item["title"] as? JsonPrimitive)?.contentOrNull
            ?: (item["name"] as? JsonPrimitive)?.contentOrNull
            ?: id
        val artist = (item["artist"] as? JsonPrimitive)?.contentOrNull
            ?: (item["singer"] as? JsonPrimitive)?.contentOrNull
            ?: "未知歌手"
        val normalizedPlatform = PlatformCode.normalize((item["platform"] as? JsonPrimitive)?.contentOrNull)
            ?: defaultPluginPlatform
        return Track(
            id = id,
            sourceId = pluginId,
            platformCode = normalizedPlatform,
            title = title,
            artist = artist,
            album = (item["album"] as? JsonPrimitive)?.contentOrNull,
            artworkUrl = (item["artwork"] as? JsonPrimitive)?.contentOrNull
                ?: (item["pic"] as? JsonPrimitive)?.contentOrNull
                ?: (item["coverImg"] as? JsonPrimitive)?.contentOrNull,
            durationSec = (item["duration"] as? JsonPrimitive)?.doubleOrNull,
            rawPayloadJson = item.toString()
        )
    }

    suspend fun resolveMusicFreeMedia(track: Track, quality: AudioQuality): ResolvedMediaSource? = runtimeMutex.withLock {
        require(protocol == PluginProtocolKind.MUSICFREE)
        val rawObj = buildCanonicalMusicInfoObject(track)
        for (q in quality.fallbackChain()) {
            val argsJson = JsonArray(listOf(rawObj, JsonPrimitive(q.mfKey))).toString()
            val payload = try {
                invokeAsyncCall("__mfInvoke", "getMediaSource", argsJson)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                continue
            }
            val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: continue
            if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") continue
            val valObj = obj["value"] as? JsonObject ?: continue
            val url = (valObj["url"] as? JsonPrimitive)?.contentOrNull?.trim() ?: continue
            if (!url.startsWith("http://") && !url.startsWith("https://")) continue
            val headers = (valObj["headers"] as? JsonObject)
                ?.mapNotNull { (k, v) -> (v as? JsonPrimitive)?.contentOrNull?.let { k to it } }
                ?.toMap()
                ?: emptyMap()
            return ResolvedMediaSource(url = url, headers = headers, quality = q, resolverId = pluginId)
        }
        null
    }

    suspend fun resolveLxMedia(track: Track, sourcePlatform: String, quality: AudioQuality): ResolvedMediaSource? =
        runtimeMutex.withLock {
            require(protocol == PluginProtocolKind.LX)
            resolveDirectMedia(fnName = "__lxResolve", track = track, sourcePlatform = sourcePlatform, quality = quality)
        }

    suspend fun resolveQtMedia(track: Track, sourcePlatform: String, quality: AudioQuality): ResolvedMediaSource? =
        runtimeMutex.withLock {
            require(protocol == PluginProtocolKind.QT)
            val canonicalPlatform = PlatformCode.normalize(sourcePlatform) ?: "tx"
            val songId = track.id

            for (q in quality.fallbackChain()) {
                val callId = callSeq.getAndIncrement()
                val deferred = CompletableDeferred<String>()
                pendingCalls[callId] = deferred
                val payload = try {
                    val qjs = requireNotNull(quickJs) { "QuickJS runtime not initialized" }
                    val srcLit = JsonPrimitive(canonicalPlatform).toString()
                    val idLit = JsonPrimitive(songId).toString()
                    val qualLit = JsonPrimitive(q.lxKey).toString()
                    qjs.evaluate<Any?>("__qtResolve($callId, $srcLit, $idLit, $qualLit);")
                    withTimeout(15_000) { deferred.await() }
                } catch (c: CancellationException) {
                    throw c
                } catch (_: Throwable) {
                    continue
                } finally {
                    pendingCalls.remove(callId)
                }

                val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: continue
                if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") continue
                val valueEl = obj["value"]
                val url = when (valueEl) {
                    is JsonPrimitive -> valueEl.contentOrNull?.trim()
                    is JsonObject -> (valueEl["url"] as? JsonPrimitive)?.contentOrNull?.trim()
                    else -> null
                } ?: continue
                if (url.startsWith("http://") || url.startsWith("https://")) {
                    return ResolvedMediaSource(url = url, quality = q, resolverId = pluginId)
                }
            }
            null
        }

    private suspend fun resolveDirectMedia(
        fnName: String,
        track: Track,
        sourcePlatform: String,
        quality: AudioQuality
    ): ResolvedMediaSource? {
        val canonicalPlatform = PlatformCode.normalize(sourcePlatform) ?: "tx"
        val musicInfo = buildCanonicalMusicInfoObject(track).toString()

        for (q in quality.fallbackChain()) {
            val callId = callSeq.getAndIncrement()
            val deferred = CompletableDeferred<String>()
            pendingCalls[callId] = deferred
            val payload = try {
                val qjs = requireNotNull(quickJs) { "QuickJS runtime not initialized" }
                val srcLit = JsonPrimitive(canonicalPlatform).toString()
                val qualLit = JsonPrimitive(q.lxKey).toString()
                val infoLit = JsonPrimitive(musicInfo).toString()
                qjs.evaluate<Any?>("$fnName($callId, $srcLit, $qualLit, $infoLit);")
                withTimeout(15_000) { deferred.await() }
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                continue
            } finally {
                pendingCalls.remove(callId)
            }

            val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: continue
            if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") continue
            val valueEl = obj["value"]
            val url = when (valueEl) {
                is JsonPrimitive -> valueEl.contentOrNull?.trim()
                is JsonObject -> (valueEl["url"] as? JsonPrimitive)?.contentOrNull?.trim()
                else -> null
            } ?: continue
            if (url.startsWith("http://") || url.startsWith("https://")) {
                val headers = (valueEl as? JsonObject)?.get("headers")?.let { h ->
                    (h as? JsonObject)?.mapNotNull { (k, v) -> (v as? JsonPrimitive)?.contentOrNull?.let { k to it } }?.toMap()
                } ?: emptyMap()
                return ResolvedMediaSource(url = url, headers = headers, quality = q, resolverId = pluginId)
            }
        }
        return null
    }

    suspend fun fetchMusicFreeLyric(track: Track): LyricDocument? = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return null
        val rawObj = buildCanonicalMusicInfoObject(track)
        val argsJson = JsonArray(listOf(rawObj)).toString()
        val payload = try {
            invokeAsyncCall("__mfInvoke", "getLyric", argsJson)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return null
        }
        val obj = runCatching { json.parseToJsonElement(payload).jsonObject }.getOrNull() ?: return null
        if ((obj["ok"] as? JsonPrimitive)?.contentOrNull != "true") return null
        val valObj = obj["value"] as? JsonObject ?: return null

        val translation = (valObj["translation"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: (valObj["tlyric"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: (valObj["trans"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }

        // Prefer word-level YRC/QRC when a plugin provides it alongside standard LRC
        val wordLevelRaw = (valObj["yrc"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: (valObj["qrc"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
        val standardRaw = (valObj["rawLrc"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: (valObj["lyric"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: (valObj["lrc"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }

        if (wordLevelRaw != null) {
            val wordDoc = LrcParser.parse(wordLevelRaw, translation)
            if (wordDoc.isSynced && wordDoc.lines.isNotEmpty()) return wordDoc
        }
        val primary = standardRaw ?: return null
        return LrcParser.parse(primary, translation)
    }

    private fun buildCanonicalMusicInfoObject(track: Track): JsonObject {
        val base = track.rawPayloadJson?.let {
            runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull()
        }
        return buildJsonObject {
            base?.forEach { (k, v) -> put(k, v) }
            if (base == null || "id" !in base) put("id", track.id)
            if (base == null || "songmid" !in base) put("songmid", track.id)
            if (base == null || "hash" !in base) put("hash", track.id)
            if (base == null || "title" !in base) put("title", track.title)
            if (base == null || "name" !in base) put("name", track.title)
            if (base == null || "artist" !in base) put("artist", track.artist)
            if (base == null || "singer" !in base) put("singer", track.artist)
        }
    }

    private suspend fun invokeAsyncCall(fnName: String, method: String, argsJson: String): String {
        val qjs = requireNotNull(quickJs) { "QuickJS runtime not initialized" }
        val callId = callSeq.getAndIncrement()
        val deferred = CompletableDeferred<String>()
        pendingCalls[callId] = deferred
        val methodLit = JsonPrimitive(method).toString()
        val argsLit = JsonPrimitive(argsJson).toString()
        qjs.evaluate<Any?>("$fnName($callId, $methodLit, $argsLit);")
        return try {
            withTimeout(15_000) { deferred.await() }
        } finally {
            pendingCalls.remove(callId)
        }
    }

    private suspend fun executeNativeHttp(reqJson: String): String {
        return try {
            val obj = json.parseToJsonElement(reqJson).jsonObject
            val url = (obj["url"] as? JsonPrimitive)?.contentOrNull
                ?: return buildJsonObject { put("ok", false); put("error", "Missing URL") }.toString()
            val method = (obj["method"] as? JsonPrimitive)?.contentOrNull ?: "GET"
            val headers = (obj["headers"] as? JsonObject)
                ?.mapNotNull { (k, v) -> (v as? JsonPrimitive)?.contentOrNull?.let { k to it } }
                ?.toMap()
                ?: emptyMap()
            val body = (obj["body"] as? JsonPrimitive)?.contentOrNull
            val timeoutMs = (obj["timeoutMs"] as? JsonPrimitive)?.intOrNull?.toLong() ?: 15_000L
            val followMax = (obj["followMax"] as? JsonPrimitive)?.intOrNull ?: 5

            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = url,
                    method = method,
                    headers = headers,
                    body = body,
                    timeoutMs = timeoutMs,
                    followMax = followMax
                )
            )
            buildJsonObject {
                put("ok", true)
                put("statusCode", resp.statusCode)
                put("body", resp.body)
                put("headers", buildJsonObject {
                    resp.headers.forEach { (k, v) -> put(k, v) }
                })
            }.toString()
        } catch (c: CancellationException) {
            throw c
        } catch (err: Throwable) {
            buildJsonObject {
                put("ok", false)
                put("error", LogRedactor.redact(err.message ?: err.javaClass.simpleName))
            }.toString()
        }
    }

    private fun parseLxPlatforms(initedJson: String?): List<String> {
        if (initedJson.isNullOrBlank()) return emptyList()
        return runCatching {
            val root = json.parseToJsonElement(initedJson).jsonObject
            val sources = root["sources"]?.jsonObject ?: return emptyList()
            sources.keys.mapNotNull { PlatformCode.normalize(it) }.distinct()
        }.getOrDefault(emptyList())
    }

    private fun parseQtPlatforms(infoObj: JsonObject?): List<String> {
        if (infoObj == null) return emptyList()
        val sources = infoObj["sources"] as? JsonObject ?: return emptyList()
        return sources.keys.mapNotNull { PlatformCode.normalize(it) }.distinct()
    }

    private fun closeInternal() {
        isClosed = true
        timers.values.forEach { it.cancel() }
        timers.clear()
        httpJobs.values.forEach { it.cancel() }
        httpJobs.clear()
        pendingCalls.values.forEach { it.cancel() }
        pendingCalls.clear()
        quickJs?.close()
        quickJs = null
    }

    override fun close() {
        closeInternal()
        ioScope.cancel()
    }
}
