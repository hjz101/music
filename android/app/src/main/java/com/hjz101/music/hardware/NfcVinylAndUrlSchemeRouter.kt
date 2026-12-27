package com.hjz101.music.hardware

import android.nfc.NdefMessage
import android.nfc.NdefRecord
import android.nfc.Tag
import android.nfc.tech.Ndef
import android.nfc.tech.NdefFormatable
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import kotlinx.serialization.Serializable
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder

// MARK: - NFC Vinyl Tag & QR Payload Codec (wire-compatible with iOS NFCVinylLinkCodec.swift)

@Serializable
enum class NfcVinylKind(val wireValue: String, val displayName: String) {
    TRACK("track", "单曲"),
    PLAYLIST("playlist", "歌单");

    companion object {
        fun fromWire(raw: String?): NfcVinylKind? =
            entries.firstOrNull { it.wireValue.equals(raw, ignoreCase = true) }
    }
}

@Serializable
data class NfcVinylPayload(
    val kind: NfcVinylKind,
    val id: String,
    val title: String? = null,
    val artist: String? = null,
    val sourceId: String? = null
) {
    val identityOnly: NfcVinylPayload get() = copy(title = null, artist = null)
}

object NfcVinylLinkCodec {
    const val SCHEME = "xinran"
    const val HOST = "nfc"
    const val MAX_TITLE_LENGTH = 48
    const val MAX_SECONDARY_LENGTH = 32
    const val MAX_ENCODED_BYTES = 1024

    fun payloadForTrack(track: Track): NfcVinylPayload = NfcVinylPayload(
        kind = NfcVinylKind.TRACK,
        id = track.id,
        title = track.title,
        artist = track.artist,
        sourceId = track.sourceId
    )

    fun payloadForPlaylist(playlistId: String, name: String): NfcVinylPayload = NfcVinylPayload(
        kind = NfcVinylKind.PLAYLIST,
        id = playlistId,
        title = name
    )

    fun encodeUriString(payload: NfcVinylPayload): String {
        val cleanId = payload.id.trim()
        require(cleanId.isNotEmpty()) { "曲目或歌单 ID 不能为空" }

        val items = mutableListOf(
            "kind" to payload.kind.wireValue,
            "id" to cleanId
        )
        payload.title?.trim()?.takeIf { it.isNotEmpty() }
            ?.take(MAX_TITLE_LENGTH)?.let { items.add("title" to it) }
        payload.artist?.trim()?.takeIf { it.isNotEmpty() }
            ?.take(MAX_SECONDARY_LENGTH)?.let { items.add("artist" to it) }
        payload.sourceId?.trim()?.takeIf { it.isNotEmpty() }
            ?.let { items.add("sourceId" to it) }

        val query = items.joinToString("&") { (k, v) ->
            "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
        }
        val uriStr = "$SCHEME://$HOST?$query"
        if (uriStr.toByteArray(Charsets.UTF_8).size > MAX_ENCODED_BYTES) {
            if (payload.title != null || payload.artist != null) {
                return encodeUriString(payload.identityOnly)
            }
            throw IllegalArgumentException("NFC 标签载荷过长，超出 $MAX_ENCODED_BYTES 字节上限")
        }
        return uriStr
    }

    fun decodeUriString(raw: String): NfcVinylPayload {
        val trimmed = raw.trim()
        require(trimmed.isNotEmpty()) { "无效的黑胶标签链接" }
        require(trimmed.toByteArray(Charsets.UTF_8).size <= MAX_ENCODED_BYTES * 2) { "标签内容过长" }
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: throw IllegalArgumentException("无效的 URI")
        require(uri.scheme.equals(SCHEME, ignoreCase = true)) { "不支持的协议：${uri.scheme}" }
        require(uri.host.equals(HOST, ignoreCase = true)) { "不支持的路径：${uri.host}" }

        val queryMap = parseQueryMap(uri.rawQuery.orEmpty())
        val kindStr = queryMap["kind"] ?: throw IllegalArgumentException("缺少 kind 参数")
        val kind = NfcVinylKind.fromWire(kindStr) ?: throw IllegalArgumentException("不支持的类型：$kindStr")
        val id = queryMap["id"]?.trim()?.takeIf { it.isNotEmpty() }
            ?: throw IllegalArgumentException("缺少 id 参数")

        return NfcVinylPayload(
            kind = kind,
            id = id,
            title = queryMap["title"]?.takeIf { it.isNotBlank() },
            artist = queryMap["artist"]?.takeIf { it.isNotBlank() },
            sourceId = queryMap["sourceid"]?.takeIf { it.isNotBlank() }
        )
    }

    /** Builds a standard Android NDEF URI record message for physical NFC vinyl tags. */
    fun buildNdefMessage(payload: NfcVinylPayload): NdefMessage {
        val uriString = encodeUriString(payload)
        return NdefMessage(arrayOf(NdefRecord.createUri(uriString)))
    }

    /** Extracts the first valid `xinran://nfc?...` payload from an Android NDEF message. */
    fun parseNdefMessage(message: NdefMessage): NfcVinylPayload? {
        for (record in message.records) {
            val uri = record.toUri()?.toString() ?: continue
            val decoded = runCatching { decodeUriString(uri) }.getOrNull()
            if (decoded != null) return decoded
        }
        return null
    }

    /** Writes an `NfcVinylPayload` to a tapped Android NFC Tag (supports both formatted NDEF and NdefFormatable tags). */
    fun writeToTag(tag: Tag, payload: NfcVinylPayload): Result<String> = runCatching {
        val uriString = encodeUriString(payload)
        val message = NdefMessage(arrayOf(NdefRecord.createUri(uriString)))
        val ndef = Ndef.get(tag)
        if (ndef != null) {
            ndef.connect()
            try {
                require(ndef.isWritable) { "该 NFC 标签为只读，无法写入" }
                require(message.toByteArray().size <= ndef.maxSize) { "NFC 标签容量不足" }
                ndef.writeNdefMessage(message)
            } finally {
                runCatching { ndef.close() }
            }
            return@runCatching uriString
        }
        val formatable = NdefFormatable.get(tag)
            ?: error("该标签不支持 NDEF 格式")
        formatable.connect()
        try {
            formatable.format(message)
        } finally {
            runCatching { formatable.close() }
        }
        uriString
    }

    /** Generates a printable QR code payload string identical to the NFC URI for seamless dual use. */
    fun buildQrPayload(payload: NfcVinylPayload): String = encodeUriString(payload)
}

// MARK: - `xinran://` External URL Scheme Router (play, search, playlist, import-plugin, theme, handoff, nfc, command)

sealed interface XinranUrlRoute {
    data class Search(val query: String, val platform: String? = null) : XinranUrlRoute
    data class PlayUrl(val url: String, val title: String? = null, val artist: String? = null) : XinranUrlRoute
    data class PlayTrack(val sourceId: String, val trackId: String) : XinranUrlRoute
    data class OpenPlaylist(val playlistId: String) : XinranUrlRoute
    data class ImportPlaylist(val url: String) : XinranUrlRoute
    data class ImportPlugin(val url: String) : XinranUrlRoute
    data class ImportTheme(val shareCode: String) : XinranUrlRoute
    data class Handoff(val host: String, val port: Int, val pairCode: String? = null) : XinranUrlRoute
    data class NfcVinyl(val payload: NfcVinylPayload) : XinranUrlRoute
    data class OpenCommand(val commandId: String) : XinranUrlRoute

    fun summaryDescription(): String = when (this) {
        is Search -> if (platform != null) "搜索「$query」（$platform）" else "聚合搜索「$query」"
        is PlayUrl -> "播放直链：${title ?: url}"
        is PlayTrack -> "播放曲目：$sourceId / $trackId"
        is OpenPlaylist -> "打开歌单：$playlistId"
        is ImportPlaylist -> "导入歌单：$url"
        is ImportPlugin -> "导入音源：$url"
        is ImportTheme -> "导入自定义主题皮肤"
        is Handoff -> "局域网接力：$host:$port"
        is NfcVinyl -> "NFC 黑胶卡片：${payload.kind.displayName} ${payload.title ?: payload.id}"
        is OpenCommand -> "执行指令：$commandId"
    }
}

object XinranUrlSchemeRouter {
    const val DEFAULT_SCHEME = "xinran"
    val SUPPORTED_SCHEMES = setOf("xinran", "musicapp")
    val RESERVED_HOSTS = setOf("action", "widget", "oauth", "oauth-callback", "callback")

    fun parse(rawUrl: String): XinranUrlRoute? {
        val trimmed = rawUrl.trim()
        if (trimmed.isEmpty()) return null
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme !in SUPPORTED_SCHEMES) return null

        val host = uri.host?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
        if (host in RESERVED_HOSTS) return null
        val q = parseQueryMap(uri.rawQuery.orEmpty())

        return when (host) {
            "search" -> {
                val query = (q["q"] ?: q["query"])?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                val platform = q["platform"]?.trim()?.takeIf { it.isNotEmpty() }?.let { PlatformCode.normalize(it) }
                XinranUrlRoute.Search(query, platform)
            }
            "play" -> {
                val rawMedia = q["url"]?.trim()
                if (!rawMedia.isNullOrEmpty()) {
                    if (!isSafeHttpUrl(rawMedia)) return null
                    XinranUrlRoute.PlayUrl(
                        url = rawMedia,
                        title = q["title"]?.trim()?.takeIf { it.isNotEmpty() },
                        artist = q["artist"]?.trim()?.takeIf { it.isNotEmpty() }
                    )
                } else {
                    val src = (q["source"] ?: q["sourceid"])?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                    val tid = (q["trackid"] ?: q["id"])?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                    XinranUrlRoute.PlayTrack(src, tid)
                }
            }
            "playlist" -> {
                val url = q["url"]?.trim()
                if (!url.isNullOrEmpty()) {
                    if (!isSafeHttpUrl(url)) return null
                    XinranUrlRoute.ImportPlaylist(url)
                } else {
                    val id = q["id"]?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                    XinranUrlRoute.OpenPlaylist(id)
                }
            }
            "import-playlist" -> {
                val url = q["url"]?.trim()?.takeIf { isSafeHttpUrl(it) } ?: return null
                XinranUrlRoute.ImportPlaylist(url)
            }
            "import-plugin" -> {
                val url = q["url"]?.trim()?.takeIf { isSafeHttpUrl(it) } ?: return null
                XinranUrlRoute.ImportPlugin(url)
            }
            "theme" -> {
                val code = (q["code"] ?: q["sharecode"] ?: q["data"])?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                if (!code.startsWith("XINRAN-THEME:")) return null
                XinranUrlRoute.ImportTheme(code)
            }
            "handoff" -> {
                val rawHost = q["host"]?.trim()?.takeIf { it.isNotEmpty() } ?: return null
                if (!LanDeviceHandoffProtocol.isPrivateLanHost(rawHost)) return null
                val port = q["port"]?.toIntOrNull()?.takeIf { it in 1..65535 } ?: LanDeviceHandoffProtocol.DEFAULT_PORT
                val pair = (q["paircode"] ?: q["pin"])?.trim()?.takeIf { it.isNotEmpty() }
                XinranUrlRoute.Handoff(rawHost, port, pair)
            }
            "nfc" -> {
                val payload = runCatching { NfcVinylLinkCodec.decodeUriString(trimmed) }.getOrNull() ?: return null
                XinranUrlRoute.NfcVinyl(payload)
            }
            "command" -> {
                val id = (q["name"] ?: q["id"])?.trim()?.takeIf { it.matches(Regex("^[a-zA-Z0-9._-]{1,64}$")) } ?: return null
                XinranUrlRoute.OpenCommand(id)
            }
            else -> null
        }
    }

    fun buildUrl(route: XinranUrlRoute, scheme: String = DEFAULT_SCHEME): String? {
        val cleanScheme = scheme.trim().lowercase()
        if (cleanScheme !in SUPPORTED_SCHEMES) return null
        fun enc(v: String) = URLEncoder.encode(v, "UTF-8")

        return when (route) {
            is XinranUrlRoute.Search -> {
                val q = route.query.trim().takeIf { it.isNotEmpty() } ?: return null
                val platformPart = route.platform?.let { "&platform=${enc(it)}" }.orEmpty()
                "$cleanScheme://search?q=${enc(q)}$platformPart"
            }
            is XinranUrlRoute.PlayUrl -> {
                if (!isSafeHttpUrl(route.url)) return null
                val t = route.title?.trim()?.takeIf { it.isNotEmpty() }?.let { "&title=${enc(it)}" }.orEmpty()
                val a = route.artist?.trim()?.takeIf { it.isNotEmpty() }?.let { "&artist=${enc(it)}" }.orEmpty()
                "$cleanScheme://play?url=${enc(route.url)}$t$a"
            }
            is XinranUrlRoute.PlayTrack -> {
                "$cleanScheme://play?source=${enc(route.sourceId)}&trackId=${enc(route.trackId)}"
            }
            is XinranUrlRoute.OpenPlaylist -> "$cleanScheme://playlist?id=${enc(route.playlistId)}"
            is XinranUrlRoute.ImportPlaylist -> {
                if (!isSafeHttpUrl(route.url)) return null
                "$cleanScheme://import-playlist?url=${enc(route.url)}"
            }
            is XinranUrlRoute.ImportPlugin -> {
                if (!isSafeHttpUrl(route.url)) return null
                "$cleanScheme://import-plugin?url=${enc(route.url)}"
            }
            is XinranUrlRoute.ImportTheme -> {
                if (!route.shareCode.startsWith("XINRAN-THEME:")) return null
                "$cleanScheme://theme?code=${enc(route.shareCode)}"
            }
            is XinranUrlRoute.Handoff -> {
                if (!LanDeviceHandoffProtocol.isPrivateLanHost(route.host)) return null
                val pin = route.pairCode?.takeIf { it.isNotBlank() }?.let { "&pairCode=${enc(it)}" }.orEmpty()
                "$cleanScheme://handoff?host=${enc(route.host)}&port=${route.port}$pin"
            }
            is XinranUrlRoute.NfcVinyl -> runCatching { NfcVinylLinkCodec.encodeUriString(route.payload) }.getOrNull()
            is XinranUrlRoute.OpenCommand -> "$cleanScheme://command?name=${enc(route.commandId)}"
        }
    }

    fun isSafeHttpUrl(raw: String): Boolean {
        val uri = runCatching { URI(raw.trim()) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase() ?: return false
        return (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank() && uri.userInfo.isNullOrEmpty()
    }
}

private fun parseQueryMap(rawQuery: String): Map<String, String> {
    if (rawQuery.isBlank()) return emptyMap()
    val map = linkedMapOf<String, String>()
    for (pair in rawQuery.split('&')) {
        val idx = pair.indexOf('=')
        if (idx <= 0) continue
        val key = runCatching { URLDecoder.decode(pair.substring(0, idx), "UTF-8") }
            .getOrDefault(pair.substring(0, idx)).lowercase()
        val value = runCatching { URLDecoder.decode(pair.substring(idx + 1), "UTF-8") }
            .getOrDefault(pair.substring(idx + 1))
        if (key !in map) map[key] = value
    }
    return map
}
