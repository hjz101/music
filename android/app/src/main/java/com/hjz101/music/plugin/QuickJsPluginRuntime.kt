package com.hjz101.music.plugin

import com.dokar.quickjs.QuickJs
import com.dokar.quickjs.binding.function
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.lyrics.LrcParser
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
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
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

    private var quickJs: QuickJs? = null
    private var lxInitedJson: String? = null

    suspend fun loadPlugin(code: String): LoadedPluginMetadata = runtimeMutex.withLock {
        closeInternal()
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
            lxInitedJson = args.getOrNull(0)?.toString()
            Unit
        }
        qjs.function("__nativeSetTimeout") { args: Array<Any?> ->
            val timerId = (args.getOrNull(0) as? Number)?.toInt() ?: return@function Unit
            val delayMs = ((args.getOrNull(1) as? Number)?.toLong() ?: 0L).coerceIn(0L, 30_000L)
            timers[timerId] = ioScope.launch {
                delay(delayMs)
                timers.remove(timerId)
                try {
                    qjs.evaluate<Any?>("__hostFireTimer($timerId);")
                } catch (_: Throwable) {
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
            ioScope.launch {
                val respJson = executeNativeHttp(reqJson)
                try {
                    val escaped = JsonPrimitive(respJson).toString()
                    qjs.evaluate<Any?>("__hostResolveHttp($reqId, $escaped);")
                } catch (_: Throwable) {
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
                LoadedPluginMetadata(
                    name = metaObj["platform"]?.jsonPrimitive?.contentOrNull ?: pluginId,
                    version = metaObj["version"]?.jsonPrimitive?.contentOrNull ?: "0.0.0",
                    supportedPlatforms = listOfNotNull(metaObj["platform"]?.jsonPrimitive?.contentOrNull)
                )
            }
            PluginProtocolKind.LX -> {
                qjs.evaluate<Any?>(shims.bootstrapLx, "bootstrap-lx.js")
                qjs.evaluate<Any?>(code, "$pluginId.js")
                val initedStr = lxInitedJson ?: qjs.evaluate<String>("__lxGetInited();")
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
                val detected = PluginFormatDetector.detect(code) as? PluginDetectionResult.Supported
                LoadedPluginMetadata(
                    name = detected?.headerName ?: pluginId,
                    version = detected?.headerVersion ?: "1.0.0",
                    supportedPlatforms = listOf("tx", "wy", "kw", "kg", "mg")
                )
            }
        }
    }

    suspend fun searchMusicFree(query: String, page: Int = 1): List<Track> = runtimeMutex.withLock {
        require(protocol == PluginProtocolKind.MUSICFREE) { "Only MusicFree plugins support catalog search" }
        val argsJson = JsonArray(listOf(JsonPrimitive(query), JsonPrimitive(page), JsonPrimitive("music"))).toString()
        val payload = invokeAsyncCall("__mfInvoke", "search", argsJson)
        val obj = json.parseToJsonElement(payload).jsonObject
        if (obj["ok"]?.jsonPrimitive?.content != "true") {
            throw IllegalStateException(LogRedactor.redact(obj["error"]?.jsonPrimitive?.contentOrNull ?: "搜索失败"))
        }
        val valueObj = obj["value"] as? JsonObject ?: return emptyList()
        val dataArr = valueObj["data"] as? JsonArray ?: return emptyList()
        dataArr.mapNotNull { el ->
            val item = el as? JsonObject ?: return@mapNotNull null
            val id = item["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
            val title = item["title"]?.jsonPrimitive?.contentOrNull ?: id
            val artist = item["artist"]?.jsonPrimitive?.contentOrNull ?: "未知歌手"
            Track(
                id = id,
                sourceId = pluginId,
                platformCode = item["platform"]?.jsonPrimitive?.contentOrNull,
                title = title,
                artist = artist,
                album = item["album"]?.jsonPrimitive?.contentOrNull,
                artworkUrl = item["artwork"]?.jsonPrimitive?.contentOrNull,
                durationSec = item["duration"]?.jsonPrimitive?.doubleOrNull,
                rawPayloadJson = item.toString()
            )
        }
    }

    suspend fun resolveMusicFreeMedia(track: Track, quality: AudioQuality): ResolvedMediaSource? = runtimeMutex.withLock {
        require(protocol == PluginProtocolKind.MUSICFREE)
        val rawObj = track.rawPayloadJson?.let {
            runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull()
        } ?: buildJsonObject {
            put("id", track.id)
            put("title", track.title)
            put("artist", track.artist)
        }
        for (q in quality.fallbackChain()) {
            val argsJson = JsonArray(listOf(rawObj, JsonPrimitive(q.mfKey))).toString()
            val payload = runCatching { invokeAsyncCall("__mfInvoke", "getMediaSource", argsJson) }.getOrNull()
                ?: continue
            val obj = json.parseToJsonElement(payload).jsonObject
            if (obj["ok"]?.jsonPrimitive?.content != "true") continue
            val valObj = obj["value"] as? JsonObject ?: continue
            val url = valObj["url"]?.jsonPrimitive?.contentOrNull?.trim() ?: continue
            if (!url.startsWith("http://") && !url.startsWith("https://")) continue
            val headers = (valObj["headers"] as? JsonObject)?.mapValues { it.value.jsonPrimitive.content } ?: emptyMap()
            return ResolvedMediaSource(url = url, headers = headers, quality = q, resolverId = pluginId)
        }
        null
    }

    suspend fun resolveLxMedia(track: Track, sourcePlatform: String, quality: AudioQuality): ResolvedMediaSource? =
        runtimeMutex.withLock {
            require(protocol == PluginProtocolKind.LX)
            val musicInfo = track.rawPayloadJson ?: buildJsonObject {
                put("songmid", track.id)
                put("id", track.id)
                put("name", track.title)
                put("singer", track.artist)
            }.toString()

            for (q in quality.fallbackChain()) {
                val callId = callSeq.getAndIncrement()
                val deferred = CompletableDeferred<String>()
                pendingCalls[callId] = deferred
                val qjs = requireNotNull(quickJs) { "QuickJS runtime not initialized" }
                val srcLit = JsonPrimitive(sourcePlatform).toString()
                val qualLit = JsonPrimitive(q.lxKey).toString()
                val infoLit = JsonPrimitive(musicInfo).toString()
                qjs.evaluate<Any?>("__lxResolve($callId, $srcLit, $qualLit, $infoLit);")
                val payload = runCatching { withTimeout(15_000) { deferred.await() } }.getOrNull() ?: continue
                val obj = json.parseToJsonElement(payload).jsonObject
                if (obj["ok"]?.jsonPrimitive?.content != "true") continue
                val url = obj["value"]?.jsonPrimitive?.contentOrNull?.trim() ?: continue
                if (url.startsWith("http://") || url.startsWith("https://")) {
                    return ResolvedMediaSource(url = url, quality = q, resolverId = pluginId)
                }
            }
            null
        }

    suspend fun fetchMusicFreeLyric(track: Track): LyricDocument? = runtimeMutex.withLock {
        if (protocol != PluginProtocolKind.MUSICFREE) return null
        val rawObj = track.rawPayloadJson?.let {
            runCatching { json.parseToJsonElement(it).jsonObject }.getOrNull()
        } ?: buildJsonObject {
            put("id", track.id)
            put("title", track.title)
            put("artist", track.artist)
        }
        val argsJson = JsonArray(listOf(rawObj)).toString()
        val payload = runCatching { invokeAsyncCall("__mfInvoke", "getLyric", argsJson) }.getOrNull() ?: return null
        val obj = json.parseToJsonElement(payload).jsonObject
        if (obj["ok"]?.jsonPrimitive?.content != "true") return null
        val valObj = obj["value"] as? JsonObject ?: return null
        val rawLrc = valObj["rawLrc"]?.jsonPrimitive?.contentOrNull ?: return null
        val translation = valObj["translation"]?.jsonPrimitive?.contentOrNull
        return LrcParser.parse(rawLrc, translation)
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
            val url = obj["url"]?.jsonPrimitive?.contentOrNull
                ?: return buildJsonObject { put("ok", false); put("error", "Missing URL") }.toString()
            val method = obj["method"]?.jsonPrimitive?.contentOrNull ?: "GET"
            val headers = (obj["headers"] as? JsonObject)
                ?.mapValues { it.value.jsonPrimitive.contentOrNull ?: "" }
                ?: emptyMap()
            val body = obj["body"]?.jsonPrimitive?.contentOrNull
            val timeoutMs = obj["timeoutMs"]?.jsonPrimitive?.intOrNull?.toLong() ?: 15_000L
            val followMax = obj["followMax"]?.jsonPrimitive?.intOrNull ?: 5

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
            sources.keys.toList()
        }.getOrDefault(emptyList())
    }

    private fun closeInternal() {
        timers.values.forEach { it.cancel() }
        timers.clear()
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
