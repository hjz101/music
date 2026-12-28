package com.hjz101.music.hardware

import com.dokar.quickjs.QuickJs
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.BridgeHttpResponse
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import com.hjz101.music.plugin.QuickJsPluginRuntime
import com.hjz101.music.plugin.ShimSources
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.net.URI
import java.util.UUID

// MARK: - Redacted HTTP Trace Inspector (aligned with iOS PluginStudioService.swift)

data class PluginHttpTraceEntry(
    val id: String = UUID.randomUUID().toString(),
    val timestampMs: Long = System.currentTimeMillis(),
    val method: String,
    val url: String,
    val requestHeaders: Map<String, String> = emptyMap(),
    val statusCode: Int? = null,
    val latencyMs: Long = 0L,
    val responseHeaders: Map<String, String> = emptyMap(),
    val responseBodyPreview: String = "",
    val responseByteCount: Int = 0,
    val errorDescription: String? = null
) {
    val hostAndPath: String
        get() {
            val uri = runCatching { URI(url) }.getOrNull() ?: return url
            val host = uri.host.orEmpty()
            val path = uri.path.orEmpty().ifEmpty { "/" }
            return if (host.isEmpty()) path else "$host$path"
        }

    fun toCurlCommand(): String {
        val parts = mutableListOf("curl", "-X", method)
        for (key in requestHeaders.keys.sorted()) {
            val value = requestHeaders[key].orEmpty()
            parts.add("-H")
            parts.add("'${escapeSingleQuotes("$key: $value")}'")
        }
        parts.add("'${escapeSingleQuotes(url)}'")
        return parts.joinToString(" ")
    }

    private fun escapeSingleQuotes(s: String): String = s.replace("'", "'\\''")
}

class InspectingHttpBridgeClient(
    private val inner: HttpBridgeClient = OkHttpBridgeClient(),
    private val maxEntries: Int = 200,
    private val maxBodyPreviewBytes: Int = DEFAULT_MAX_BODY_PREVIEW_BYTES
) : HttpBridgeClient {
    private val lock = Any()
    private val entries = mutableListOf<PluginHttpTraceEntry>()

    override suspend fun send(request: BridgeHttpRequest): BridgeHttpResponse {
        val startNs = System.nanoTime()
        val redactedUrl = LogRedactor.redact(request.url)
        val redactedReqHeaders = sanitizeHeaders(request.headers)

        return try {
            val response = inner.send(request)
            val latencyMs = ((System.nanoTime() - startNs) / 1_000_000L).coerceAtLeast(0L)
            val redactedRespHeaders = sanitizeHeaders(response.headers)
            val rawBytes = response.body.toByteArray(Charsets.UTF_8)
            val preview = makeBodyPreview(response.body, rawBytes.size, maxBodyPreviewBytes)

            append(
                PluginHttpTraceEntry(
                    method = request.method.uppercase(),
                    url = redactedUrl,
                    requestHeaders = redactedReqHeaders,
                    statusCode = response.statusCode,
                    latencyMs = latencyMs,
                    responseHeaders = redactedRespHeaders,
                    responseBodyPreview = preview,
                    responseByteCount = rawBytes.size,
                    errorDescription = null
                )
            )
            response
        } catch (err: Throwable) {
            val latencyMs = ((System.nanoTime() - startNs) / 1_000_000L).coerceAtLeast(0L)
            append(
                PluginHttpTraceEntry(
                    method = request.method.uppercase(),
                    url = redactedUrl,
                    requestHeaders = redactedReqHeaders,
                    statusCode = null,
                    latencyMs = latencyMs,
                    errorDescription = LogRedactor.redact(err.message ?: err.javaClass.simpleName)
                )
            )
            throw err
        }
    }

    fun snapshotTraces(): List<PluginHttpTraceEntry> = synchronized(lock) { entries.toList() }

    fun clearTraces() = synchronized(lock) { entries.clear() }

    private fun append(entry: PluginHttpTraceEntry) = synchronized(lock) {
        entries.add(entry)
        if (entries.size > maxEntries) {
            entries.subList(0, entries.size - maxEntries).clear()
        }
    }

    companion object {
        const val DEFAULT_MAX_BODY_PREVIEW_BYTES = 16 * 1024
        private val SENSITIVE_HEADER_NAMES = setOf(
            "authorization",
            "cookie",
            "x-api-key",
            "proxy-authorization",
            "set-cookie",
            "x-request-key",
            "x-auth-token"
        )

        fun sanitizeHeaders(headers: Map<String, String>): Map<String, String> =
            headers.entries.associate { (k, v) ->
                if (k.lowercase() in SENSITIVE_HEADER_NAMES) {
                    k to "<redacted>"
                } else {
                    k to LogRedactor.redact(v)
                }
            }

        fun makeBodyPreview(body: String, byteCount: Int, limitBytes: Int): String {
            if (body.isEmpty()) return ""
            val bytes = body.toByteArray(Charsets.UTF_8)
            return if (bytes.size <= limitBytes) {
                LogRedactor.redact(body)
            } else {
                val truncated = String(bytes.copyOf(limitBytes), Charsets.UTF_8)
                "${LogRedactor.redact(truncated)}\n… [已截断，原始共 $byteCount 字节]"
            }
        }
    }
}

// MARK: - Protocol Validator (MusicFree / LX / QT / CR3)

enum class PluginValidationSeverity { ERROR, WARNING, INFO }

data class PluginValidationDiagnostic(
    val severity: PluginValidationSeverity,
    val code: String,
    val message: String,
    val line: Int? = null
)

data class PluginValidationReport(
    val detectedFormat: PluginProtocolKind?,
    val pluginName: String?,
    val version: String?,
    val declaredCapabilities: List<String>,
    val diagnostics: List<PluginValidationDiagnostic>,
    val isInstallable: Boolean
) {
    val errorCount: Int get() = diagnostics.count { it.severity == PluginValidationSeverity.ERROR }
    val warningCount: Int get() = diagnostics.count { it.severity == PluginValidationSeverity.WARNING }
}

object PluginProtocolValidator {
    private val nameHeaderRegex = Regex("""@name\s+([^\r\n]+)""")
    private val versionHeaderRegex = Regex("""@version\s+([^\r\n]+)""")
    private val mfPlatformRegex = Regex("""platform\s*:\s*['"]([^'"]+)['"]""")
    private val mfVersionRegex = Regex("""version\s*:\s*['"]([^'"]+)['"]""")
    private val secretLiteralRegex = Regex("""(?i)(api[_-]?key|secret|password|bearer)\s*[:=]\s*['"][A-Za-z0-9._\-]{12,}['"]""")

    suspend fun validate(script: String, checkJsSyntaxWithQuickJs: Boolean = true): PluginValidationReport {
        val trimmed = script.trim()
        if (trimmed.isEmpty()) {
            return PluginValidationReport(
                detectedFormat = null,
                pluginName = null,
                version = null,
                declaredCapabilities = emptyList(),
                diagnostics = listOf(
                    PluginValidationDiagnostic(
                        severity = PluginValidationSeverity.ERROR,
                        code = "EMPTY_SCRIPT",
                        message = "脚本内容为空，请输入插件代码或加载模板。"
                    )
                ),
                isInstallable = false
            )
        }

        val diagnostics = mutableListOf<PluginValidationDiagnostic>()
        var detected: PluginProtocolKind? = null
        var pluginName = nameHeaderRegex.find(trimmed)?.groupValues?.get(1)?.trim()
        var version = versionHeaderRegex.find(trimmed)?.groupValues?.get(1)?.trim()
        val capabilities = mutableListOf<String>()

        when (val result = PluginFormatDetector.detect(trimmed)) {
            is PluginDetectionResult.Supported -> {
                detected = result.protocol
                if (pluginName == null) pluginName = result.headerName
                if (version == null) version = result.headerVersion
            }
            is PluginDetectionResult.Unsupported -> {
                diagnostics.add(
                    PluginValidationDiagnostic(
                        severity = PluginValidationSeverity.ERROR,
                        code = "UNKNOWN_FORMAT",
                        message = result.reason
                    )
                )
            }
        }

        if (checkJsSyntaxWithQuickJs) {
            checkSyntaxWithQuickJs(trimmed)?.let { syntaxErr ->
                diagnostics.add(
                    PluginValidationDiagnostic(
                        severity = PluginValidationSeverity.ERROR,
                        code = "JS_SYNTAX_ERROR",
                        message = LogRedactor.redact(syntaxErr)
                    )
                )
            }
        }

        when (detected) {
            PluginProtocolKind.MUSICFREE -> {
                if (pluginName == null) pluginName = mfPlatformRegex.find(trimmed)?.groupValues?.get(1)
                if (version == null) version = mfVersionRegex.find(trimmed)?.groupValues?.get(1)
                if (trimmed.contains("search")) capabilities.add("search")
                if (trimmed.contains("getMediaSource")) capabilities.add("resolveMedia")
                if (trimmed.contains("getLyric")) capabilities.add("lyric")
                if (trimmed.contains("getTopLists")) capabilities.add("topLists")
                if (capabilities.isEmpty()) {
                    diagnostics.add(
                        PluginValidationDiagnostic(
                            severity = PluginValidationSeverity.WARNING,
                            code = "MF_NO_HANDLERS",
                            message = "未检测到 search / getMediaSource / getLyric 等常见 MusicFree 处理函数。"
                        )
                    )
                }
            }
            PluginProtocolKind.LX -> {
                if (!trimmed.contains("EVENT_NAMES.request") && !trimmed.contains("'request'") && !trimmed.contains("\"request\"")) {
                    diagnostics.add(
                        PluginValidationDiagnostic(
                            severity = PluginValidationSeverity.WARNING,
                            code = "LX_NO_REQUEST_HANDLER",
                            message = "LX 插件建议监听 lx.EVENT_NAMES.request 事件以解析音频直链。"
                        )
                    )
                } else {
                    capabilities.add("resolveMedia")
                }
                if (trimmed.contains("EVENT_NAMES.inited")) capabilities.add("inited")
            }
            PluginProtocolKind.QT -> {
                if (!trimmed.contains("getMusicUrl")) {
                    diagnostics.add(
                        PluginValidationDiagnostic(
                            severity = PluginValidationSeverity.ERROR,
                            code = "QT_MISSING_GET_MUSIC_URL",
                            message = "QT 插件缺少 getMusicUrl 方法。"
                        )
                    )
                } else {
                    capabilities.add("resolveMedia")
                }
            }
            PluginProtocolKind.CR3 -> {
                if (trimmed.contains("resolve")) capabilities.add("resolveMedia")
                if (trimmed.contains("search")) capabilities.add("search")
                if (trimmed.contains("lyrics")) capabilities.add("lyric")
                if (!trimmed.contains("manifest")) {
                    diagnostics.add(
                        PluginValidationDiagnostic(
                            severity = PluginValidationSeverity.WARNING,
                            code = "CR3_MISSING_MANIFEST",
                            message = "CR3 插件建议显式导出 manifest 元数据。"
                        )
                    )
                }
            }
            null -> Unit
        }

        // Security & portability lint checks
        if (Regex("""\beval\s*\(""").containsMatchIn(trimmed) || Regex("""new\s+Function\s*\(""").containsMatchIn(trimmed)) {
            diagnostics.add(
                PluginValidationDiagnostic(
                    severity = PluginValidationSeverity.WARNING,
                    code = "DYNAMIC_EVAL",
                    message = "检测到 eval / new Function 动态执行，可能触发安全审查或性能隐患。"
                )
            )
        }
        if (trimmed.contains("require('fs')") || trimmed.contains("require(\"fs\")") || trimmed.contains("child_process")) {
            diagnostics.add(
                PluginValidationDiagnostic(
                    severity = PluginValidationSeverity.ERROR,
                    code = "FORBIDDEN_NODE_MODULE",
                    message = "移动端 QuickJS 沙箱不支持 Node.js 文件系统或子进程模块（fs / child_process）。"
                )
            )
        }
        if (secretLiteralRegex.containsMatchIn(trimmed)) {
            diagnostics.add(
                PluginValidationDiagnostic(
                    severity = PluginValidationSeverity.WARNING,
                    code = "HARDCODED_SECRET",
                    message = "疑似在脚本中硬编码了密钥/口令，建议改用 env.getUserVariables() 动态注入。"
                )
            )
        }

        val hasErrors = diagnostics.any { it.severity == PluginValidationSeverity.ERROR }
        return PluginValidationReport(
            detectedFormat = detected,
            pluginName = pluginName,
            version = version,
            declaredCapabilities = capabilities.distinct(),
            diagnostics = diagnostics,
            isInstallable = detected != null && !hasErrors
        )
    }

    private suspend fun checkSyntaxWithQuickJs(script: String): String? {
        val qjs = runCatching { QuickJs.create(Dispatchers.Default) }.getOrNull() ?: return null
        return try {
            // Pass the script as a JSON-encoded string to `new Function(...)` so syntax is parsed
            // safely without executing top-level statements or allowing wrapper escape (`}); ...`).
            val encodedScript = Json.encodeToString(script)
            val checkExpr = """new Function("exports", "require", "module", "env", $encodedScript); null;"""
            withTimeout(SYNTAX_CHECK_TIMEOUT_MS) {
                qjs.evaluate<Any?>(checkExpr, "plugin-studio-draft.js")
            }
            null
        } catch (_: TimeoutCancellationException) {
            "JavaScript 语法校验超时（超过 ${SYNTAX_CHECK_TIMEOUT_MS}ms）"
        } catch (err: Throwable) {
            err.message ?: "JavaScript 语法错误"
        } finally {
            runCatching { qjs.close() }
        }
    }

    private const val SYNTAX_CHECK_TIMEOUT_MS = 1_500L
}

// MARK: - Live QuickJS Step Test Runner

data class PluginStudioStepResult(
    val success: Boolean,
    val stepName: String,
    val summary: String,
    val sampleTracks: List<Track> = emptyList(),
    val resolvedUrl: String? = null,
    val traces: List<PluginHttpTraceEntry> = emptyList(),
    val durationMs: Long = 0L
)

class PluginStudioService(
    private val shimsProvider: () -> ShimSources,
    private val baseHttpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    val inspectingClient = InspectingHttpBridgeClient(baseHttpClient)

    suspend fun runLoadAndTestStep(
        script: String,
        query: String = "晴天",
        samplePlatform: String = "tx",
        sampleTrackId: String = "demo-track-1",
        quality: AudioQuality = AudioQuality.Q320K
    ): PluginStudioStepResult {
        val startMs = System.currentTimeMillis()
        inspectingClient.clearTraces()

        val validation = PluginProtocolValidator.validate(script, checkJsSyntaxWithQuickJs = true)
        val protocol = validation.detectedFormat
        if (!validation.isInstallable || protocol == null) {
            val firstErr = validation.diagnostics.firstOrNull { it.severity == PluginValidationSeverity.ERROR }?.message
                ?: "插件校验未通过"
            return PluginStudioStepResult(
                success = false,
                stepName = "校验",
                summary = firstErr,
                traces = inspectingClient.snapshotTraces(),
                durationMs = System.currentTimeMillis() - startMs
            )
        }

        val runtime = QuickJsPluginRuntime(
            pluginId = "studio-preview",
            protocol = protocol,
            shims = shimsProvider(),
            httpClient = inspectingClient
        )
        return try {
            val meta = runtime.loadPlugin(script)
            when (protocol) {
                PluginProtocolKind.MUSICFREE -> {
                    val tracks = runCatching { runtime.searchMusicFree(query, page = 1) }.getOrDefault(emptyList())
                    val first = tracks.firstOrNull()
                    val resolved = if (first != null) {
                        runCatching { runtime.resolveMusicFreeMedia(first, quality) }.getOrNull()
                    } else null
                    PluginStudioStepResult(
                        success = true,
                        stepName = "加载 + 搜索 + 解析",
                        summary = "已加载「${meta.name} v${meta.version}」，搜索返回 ${tracks.size} 首${resolved?.let { "，首曲直链解析成功" }.orEmpty()}",
                        sampleTracks = tracks.take(10),
                        resolvedUrl = resolved?.url?.let { LogRedactor.redact(it) },
                        traces = inspectingClient.snapshotTraces(),
                        durationMs = System.currentTimeMillis() - startMs
                    )
                }
                PluginProtocolKind.LX -> {
                    val track = Track(id = sampleTrackId, sourceId = "studio", platformCode = samplePlatform, title = query, artist = "Studio")
                    val resolved = runtime.resolveLxMedia(track, samplePlatform, quality)
                    PluginStudioStepResult(
                        success = resolved != null,
                        stepName = "LX 直链解析",
                        summary = if (resolved != null) {
                            "已加载「${meta.name} v${meta.version}」，成功解析音质 ${resolved.quality.code}"
                        } else {
                            "已加载「${meta.name} v${meta.version}」，但未返回有效播放地址"
                        },
                        resolvedUrl = resolved?.url?.let { LogRedactor.redact(it) },
                        traces = inspectingClient.snapshotTraces(),
                        durationMs = System.currentTimeMillis() - startMs
                    )
                }
                PluginProtocolKind.QT -> {
                    val track = Track(id = sampleTrackId, sourceId = "studio", platformCode = samplePlatform, title = query, artist = "Studio")
                    val resolved = runtime.resolveQtMedia(track, samplePlatform, quality)
                    PluginStudioStepResult(
                        success = resolved != null,
                        stepName = "QT 直链解析",
                        summary = if (resolved != null) {
                            "已加载「${meta.name} v${meta.version}」，成功解析音质 ${resolved.quality.code}"
                        } else {
                            "已加载「${meta.name} v${meta.version}」，但未返回有效播放地址"
                        },
                        resolvedUrl = resolved?.url?.let { LogRedactor.redact(it) },
                        traces = inspectingClient.snapshotTraces(),
                        durationMs = System.currentTimeMillis() - startMs
                    )
                }
                PluginProtocolKind.CR3 -> {
                    val track = Track(id = sampleTrackId, sourceId = "studio", platformCode = samplePlatform, title = query, artist = "Studio")
                    val resolved = runtime.resolveCr3Media(track, samplePlatform, quality)
                    PluginStudioStepResult(
                        success = true,
                        stepName = "CR3 初始化 + 解析",
                        summary = "已加载「${meta.name} v${meta.version}」（平台：${meta.supportedPlatforms.joinToString()}）" +
                            if (resolved != null) "，解析成功" else "",
                        resolvedUrl = resolved?.url?.let { LogRedactor.redact(it) },
                        traces = inspectingClient.snapshotTraces(),
                        durationMs = System.currentTimeMillis() - startMs
                    )
                }
            }
        } catch (err: Throwable) {
            PluginStudioStepResult(
                success = false,
                stepName = "QuickJS 执行异常",
                summary = LogRedactor.redact(err.message ?: err.javaClass.simpleName),
                traces = inspectingClient.snapshotTraces(),
                durationMs = System.currentTimeMillis() - startMs
            )
        } finally {
            runtime.close()
        }
    }

    companion object {
        fun starterTemplate(protocol: PluginProtocolKind): String = when (protocol) {
            PluginProtocolKind.MUSICFREE -> """
                const axios = require("axios");
                module.exports = {
                  platform: "DemoMusicFree",
                  version: "1.0.0",
                  async search(query, page, type) {
                    const res = await axios.get("https://api.example.com/search?q=" + encodeURIComponent(query));
                    return { isEnd: true, data: res.data.items || [] };
                  },
                  async getMediaSource(musicItem, quality) {
                    return { url: "https://cdn.example.com/" + musicItem.id + ".mp3" };
                  }
                };
            """.trimIndent()
            PluginProtocolKind.LX -> """
                // @name DemoLXSource
                // @version 1.0.0
                lx.on(lx.EVENT_NAMES.request, ({ source, action, info }) => {
                  return new Promise((resolve, reject) => {
                    lx.request("https://api.example.com/url/" + info.musicInfo.id, { method: "GET" }, (err, resp) => {
                      if (err) reject(err);
                      else resolve(resp.body.url);
                    });
                  });
                });
                lx.send(lx.EVENT_NAMES.inited, { sources: { tx: { actions: ["musicUrl"], qualitys: ["128k", "320k", "flac"] } } });
            """.trimIndent()
            PluginProtocolKind.QT -> """
                // @name DemoQTSource
                // @version 1.0.0
                globalThis.MusicPlugin = {
                  info: { name: "DemoQTSource", version: "1.0.0" },
                  async getMusicUrl(source, songId, quality) {
                    return "https://cdn.example.com/" + source + "/" + songId + ".mp3";
                  }
                };
            """.trimIndent()
            PluginProtocolKind.CR3 -> """
                // ceru-js@1
                exports.manifest = { manifestVersion: 1, id: "demo-cr3", name: "DemoCR3", version: "1.0.0" };
                exports.register = (ctx) => {
                  ctx.registerMusicProvider({
                    id: "tx",
                    name: "Demo TX",
                    capabilities: ["resolveMedia"],
                    tracks: {
                      async resolve(ref, quality) {
                        return { ok: true, url: "https://cdn.example.com/" + ref.id + ".flac", quality };
                      }
                    }
                  });
                };
            """.trimIndent()
        }
    }
}

@Serializable
data class PluginStudioDraft(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val code: String,
    val updatedAtMs: Long = System.currentTimeMillis()
)

class PluginStudioDraftStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "plugin_studio_drafts.json")
    private val _drafts = MutableStateFlow<List<PluginStudioDraft>>(emptyList())
    val drafts: StateFlow<List<PluginStudioDraft>> = _drafts.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching { _drafts.value = json.decodeFromString(file.readText()) }
        }
    }

    fun saveDraft(draft: PluginStudioDraft) {
        val next = listOf(draft.copy(updatedAtMs = System.currentTimeMillis())) +
            _drafts.value.filterNot { it.id == draft.id }
        _drafts.value = next.take(30)
        runCatching { file.writeText(json.encodeToString(_drafts.value)) }
    }
}
