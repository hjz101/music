package com.hjz101.music.plugin

import com.hjz101.music.model.PluginProtocolKind

sealed interface PluginDetectionResult {
    data class Supported(
        val protocol: PluginProtocolKind,
        val headerName: String?,
        val headerVersion: String?
    ) : PluginDetectionResult

    data class Unsupported(val reason: String) : PluginDetectionResult
}

object PluginFormatDetector {
    private val nameHeaderRegex = Regex("""@name\s+([^\r\n]+)""")
    private val versionHeaderRegex = Regex("""@version\s+([^\r\n]+)""")

    fun detect(code: String): PluginDetectionResult {
        val trimmed = code.trim()
        if (trimmed.isEmpty()) {
            return PluginDetectionResult.Unsupported("插件脚本内容为空")
        }

        // Reject proprietary encrypted blobs cleanly
        if (trimmed.contains("CR3_ENCRYPTED") || trimmed.startsWith("CR3:")) {
            return PluginDetectionResult.Unsupported("暂不支持加密的 CR3 专有二进制格式音源")
        }

        val headerName = nameHeaderRegex.find(trimmed)?.groupValues?.get(1)?.trim()
        val headerVersion = versionHeaderRegex.find(trimmed)?.groupValues?.get(1)?.trim()

        // CeruMusic v2/v3 (CR3 / ceru-js@1) protocol
        if (trimmed.contains("ceru-js@1")
            || (trimmed.contains("exports.manifest") && trimmed.contains("manifestVersion"))
            || trimmed.contains("__ceruRequire")
        ) {
            return PluginDetectionResult.Supported(PluginProtocolKind.CR3, headerName, headerVersion)
        }

        // LX Music protocol
        if (trimmed.contains("globalThis.lx")
            || trimmed.contains("globalThis['lx']")
            || trimmed.contains("globalThis[\"lx\"]")
            || Regex("""\blx\.(on|send|EVENT_NAMES)\b""").containsMatchIn(trimmed)
        ) {
            return PluginDetectionResult.Supported(PluginProtocolKind.LX, headerName, headerVersion)
        }

        // QT protocol (defines globalThis.MusicPlugin = { info, getMusicUrl } per shared/js-shims/bootstrap-qt.js)
        if (trimmed.contains("globalThis.MusicPlugin")
            || Regex("""\bMusicPlugin\s*=""").containsMatchIn(trimmed)
            || (trimmed.contains("getMusicUrl") && !trimmed.contains("module.exports"))
        ) {
            return PluginDetectionResult.Supported(PluginProtocolKind.QT, headerName, headerVersion)
        }

        // MusicFree CommonJS plugin
        if (trimmed.contains("module.exports") && (
                trimmed.contains("platform") ||
                    trimmed.contains("getMediaSource") ||
                    trimmed.contains("search")
                )
        ) {
            return PluginDetectionResult.Supported(PluginProtocolKind.MUSICFREE, headerName, headerVersion)
        }

        return PluginDetectionResult.Unsupported("未识别的音源插件协议（仅支持 MusicFree / LX / QT / CR3）")
    }
}
