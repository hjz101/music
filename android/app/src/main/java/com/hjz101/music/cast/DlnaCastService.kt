package com.hjz101.music.cast

import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.File
import java.io.StringReader
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.net.URI
import javax.xml.parsers.SAXParserFactory

@Serializable
data class DlnaRendererDevice(
    val id: String,
    val name: String,
    val locationUrl: String,
    val avTransportUrl: String,
    val renderingControlUrl: String? = null,
    val manufacturer: String? = null,
    val modelName: String? = null,
    val isManual: Boolean = false
)

data class SsdpDiscoveryHit(
    val locationUrl: String,
    val searchTarget: String? = null,
    val usn: String? = null,
    val server: String? = null
)

sealed class DlnaCastException(message: String) : Exception(message) {
    class InvalidAddress(detail: String = "无效的局域网设备地址或描述 XML 链接") : DlnaCastException(detail)
    class UnsafeXml : DlnaCastException("设备描述 XML 包含不安全的 DTD/ENTITY 声明，已拒绝解析")
    class NoAvTransportService : DlnaCastException("该设备未暴露 UPnP AVTransport:1 投屏服务")
    class SoapActionFailed(val statusCode: Int, detail: String = "") :
        DlnaCastException("DLNA SOAP 指令执行失败（HTTP $statusCode）${if (detail.isBlank()) "" else "：${LogRedactor.redact(detail)}"}")
}

data class DlnaCastUiState(
    val devices: List<DlnaRendererDevice> = emptyList(),
    val activeDevice: DlnaRendererDevice? = null,
    val castingTrackTitle: String? = null,
    val remoteVolume: Int = 50,
    val isScanning: Boolean = false,
    val isBusy: Boolean = false,
    val statusMessage: String? = null,
    val lastError: String? = null
)

/**
 * Pure UPnP/DLNA protocol primitives:
 * - SSDP `M-SEARCH` builder & response parser (private LAN LOCATION validation)
 * - XXE-safe UPnP device description XML parser (`AVTransport:1` & `RenderingControl:1`)
 * - XML-escaped DIDL-Lite metadata & SOAP envelope builders (`SetAVTransportURI`, `Play`, `Pause`, `Stop`, `Seek`, `SetVolume`)
 */
object DlnaProtocol {
    const val SSDP_MULTICAST_HOST = "239.255.255.250"
    const val SSDP_PORT = 1900
    const val ST_MEDIA_RENDERER = "urn:schemas-upnp-org:device:MediaRenderer:1"
    const val SERVICE_AV_TRANSPORT = "urn:schemas-upnp-org:service:AVTransport:1"
    const val SERVICE_RENDERING_CONTROL = "urn:schemas-upnp-org:service:RenderingControl:1"

    private val unsafeDtdOrEntityRegex = Regex("""<!\s*(?:DOCTYPE|ENTITY)\b""", RegexOption.IGNORE_CASE)

    fun buildSsdpMSearchPayload(
        searchTarget: String = ST_MEDIA_RENDERER,
        mxSeconds: Int = 2
    ): String = buildString {
        append("M-SEARCH * HTTP/1.1\r\n")
        append("HOST: $SSDP_MULTICAST_HOST:$SSDP_PORT\r\n")
        append("MAN: \"ssdp:discover\"\r\n")
        append("MX: ${mxSeconds.coerceIn(1, 5)}\r\n")
        append("ST: $searchTarget\r\n")
        append("\r\n")
    }

    /**
     * Validates that a URL is an `http://` or `https://` endpoint pointing to a private LAN / loopback host.
     */
    fun isPrivateLanHttpUrl(rawUrl: String?): Boolean {
        val trimmed = rawUrl?.trim().orEmpty()
        if (trimmed.isEmpty()) return false
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") return false
        val host = uri.host ?: return false
        return LanDeviceHandoffProtocol.isPrivateLanHost(host)
    }

    /**
     * Parses a raw SSDP UDP response packet and validates that `LOCATION` is a safe private LAN HTTP URL.
     */
    fun parseSsdpResponse(rawPacketText: String): SsdpDiscoveryHit? {
        if (rawPacketText.isBlank()) return null
        val lines = rawPacketText.split("\r\n", "\n")
        var location: String? = null
        var st: String? = null
        var usn: String? = null
        var server: String? = null
        for (line in lines) {
            val idx = line.indexOf(':')
            if (idx <= 0) continue
            val key = line.substring(0, idx).trim().lowercase()
            val value = line.substring(idx + 1).trim()
            when (key) {
                "location" -> if (location == null) location = value
                "st" -> if (st == null) st = value
                "usn" -> if (usn == null) usn = value
                "server" -> if (server == null) server = value
            }
        }
        val loc = location?.takeIf { isPrivateLanHttpUrl(it) } ?: return null
        return SsdpDiscoveryHit(locationUrl = loc, searchTarget = st, usn = usn, server = server)
    }

    /**
     * Parses a UPnP device description XML document with strict XXE protection and locates
     * `AVTransport:1` and `RenderingControl:1` controlURLs resolved against [locationUrl].
     */
    fun parseDeviceDescriptionXml(
        xmlText: String,
        locationUrl: String,
        isManual: Boolean = false
    ): DlnaRendererDevice {
        if (!isPrivateLanHttpUrl(locationUrl)) {
            throw DlnaCastException.InvalidAddress("仅允许解析局域网内的 DLNA 描述链接")
        }
        if (xmlText.isBlank()) {
            throw DlnaCastException.InvalidAddress("设备描述 XML 为空")
        }
        if (unsafeDtdOrEntityRegex.containsMatchIn(xmlText)) {
            throw DlnaCastException.UnsafeXml()
        }

        val factory = SAXParserFactory.newInstance().apply {
            isNamespaceAware = true
            isValidating = false
            runCatching { isXIncludeAware = false }
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
            runCatching { setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false) }
        }

        val handler = UpnpDeviceSaxHandler()
        try {
            factory.newSAXParser().parse(InputSource(StringReader(xmlText)), handler)
        } catch (e: DlnaCastException) {
            throw e
        } catch (e: Exception) {
            val msg = e.message.orEmpty()
            if (msg.contains("DOCTYPE", ignoreCase = true) || msg.contains("ENTITY", ignoreCase = true)) {
                throw DlnaCastException.UnsafeXml()
            }
            throw DlnaCastException.InvalidAddress("解析 UPnP XML 失败：${LogRedactor.redact(msg)}")
        }

        val baseUri = URI(locationUrl)
        val rawAv = handler.avTransportControlUrl?.takeIf { it.isNotBlank() }
            ?: throw DlnaCastException.NoAvTransportService()
        val avResolved = resolveRelativeUrl(baseUri, rawAv)
            ?.takeIf { isPrivateLanHttpUrl(it) }
            ?: throw DlnaCastException.NoAvTransportService()

        val rcResolved = handler.renderingControlUrl
            ?.takeIf { it.isNotBlank() }
            ?.let { resolveRelativeUrl(baseUri, it) }
            ?.takeIf { isPrivateLanHttpUrl(it) }

        val friendlyName = handler.friendlyName.ifBlank { baseUri.host ?: "DLNA 播放器" }
        val deviceId = handler.udn.ifBlank { locationUrl }

        return DlnaRendererDevice(
            id = deviceId,
            name = friendlyName,
            locationUrl = locationUrl,
            avTransportUrl = avResolved,
            renderingControlUrl = rcResolved,
            manufacturer = handler.manufacturer.takeIf { it.isNotBlank() },
            modelName = handler.modelName.takeIf { it.isNotBlank() },
            isManual = isManual
        )
    }

    private fun resolveRelativeUrl(baseUri: URI, relativeOrAbsolute: String): String? =
        runCatching { baseUri.resolve(relativeOrAbsolute.trim()).toString() }.getOrNull()

    /**
     * Escapes XML special characters (`&`, `<`, `>`, `"`, `'`) to prevent XML/SOAP injection.
     */
    fun xmlEscape(raw: String): String = buildString(raw.length + 16) {
        for (ch in raw) {
            when (ch) {
                '&' -> append("&amp;")
                '<' -> append("&lt;")
                '>' -> append("&gt;")
                '"' -> append("&quot;")
                '\'' -> append("&apos;")
                else -> append(ch)
            }
        }
    }

    fun formatUpnpRelTime(positionSeconds: Double): String {
        val total = if (positionSeconds.isFinite()) positionSeconds.toLong().coerceAtLeast(0L) else 0L
        val h = total / 3600L
        val m = (total % 3600L) / 60L
        val s = total % 60L
        return "%02d:%02d:%02d".format(h, m, s)
    }

    fun buildDidlLiteMetadata(
        title: String,
        artist: String,
        streamUrl: String,
        album: String? = null,
        artworkUrl: String? = null,
        mimeType: String = "audio/mpeg"
    ): String {
        val albumTag = album?.trim()?.takeIf { it.isNotEmpty() }
            ?.let { "\n    <upnp:album>${xmlEscape(it)}</upnp:album>" }
            .orEmpty()
        val artTag = artworkUrl?.trim()?.takeIf { it.isNotEmpty() }
            ?.let { "\n    <upnp:albumArtURI>${xmlEscape(it)}</upnp:albumArtURI>" }
            .orEmpty()
        return """<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
  <item id="0" parentID="-1" restricted="1">
    <dc:title>${xmlEscape(title)}</dc:title>
    <dc:creator>${xmlEscape(artist)}</dc:creator>
    <upnp:artist>${xmlEscape(artist)}</upnp:artist>$albumTag$artTag
    <upnp:class>object.item.audioItem.musicTrack</upnp:class>
    <res protocolInfo="http-get:*:${xmlEscape(mimeType)}:*">${xmlEscape(streamUrl)}</res>
  </item>
</DIDL-Lite>"""
    }

    fun wrapSoapEnvelope(actionBody: String): String =
        """<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>
    $actionBody
  </s:Body>
</s:Envelope>"""

    fun buildSetAvTransportUriSoap(streamUrl: String, didlLiteMetadata: String): String =
        wrapSoapEnvelope(
            """<u:SetAVTransportURI xmlns:u="$SERVICE_AV_TRANSPORT">
      <InstanceID>0</InstanceID>
      <CurrentURI>${xmlEscape(streamUrl)}</CurrentURI>
      <CurrentURIMetaData>${xmlEscape(didlLiteMetadata)}</CurrentURIMetaData>
    </u:SetAVTransportURI>"""
        )

    fun buildPlaySoap(): String =
        wrapSoapEnvelope(
            """<u:Play xmlns:u="$SERVICE_AV_TRANSPORT">
      <InstanceID>0</InstanceID>
      <Speed>1</Speed>
    </u:Play>"""
        )

    fun buildPauseSoap(): String =
        wrapSoapEnvelope(
            """<u:Pause xmlns:u="$SERVICE_AV_TRANSPORT">
      <InstanceID>0</InstanceID>
    </u:Pause>"""
        )

    fun buildStopSoap(): String =
        wrapSoapEnvelope(
            """<u:Stop xmlns:u="$SERVICE_AV_TRANSPORT">
      <InstanceID>0</InstanceID>
    </u:Stop>"""
        )

    fun buildSeekSoap(positionSeconds: Double): String =
        wrapSoapEnvelope(
            """<u:Seek xmlns:u="$SERVICE_AV_TRANSPORT">
      <InstanceID>0</InstanceID>
      <Unit>REL_TIME</Unit>
      <Target>${xmlEscape(formatUpnpRelTime(positionSeconds))}</Target>
    </u:Seek>"""
        )

    fun buildSetVolumeSoap(volumePercent: Int): String {
        val clamped = volumePercent.coerceIn(0, 100)
        return wrapSoapEnvelope(
            """<u:SetVolume xmlns:u="$SERVICE_RENDERING_CONTROL">
      <InstanceID>0</InstanceID>
      <Channel>Master</Channel>
      <DesiredVolume>$clamped</DesiredVolume>
    </u:SetVolume>"""
        )
    }

    private class UpnpDeviceSaxHandler : DefaultHandler() {
        var friendlyName: String = ""
        var udn: String = ""
        var manufacturer: String = ""
        var modelName: String = ""
        var avTransportControlUrl: String? = null
        var renderingControlUrl: String? = null

        private var inService = false
        private var currentServiceType = ""
        private var currentControlUrl = ""
        private val buf = StringBuilder()

        override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes?) {
            val tag = (localName?.takeIf { it.isNotEmpty() } ?: qName.orEmpty()).lowercase()
            buf.setLength(0)
            if (tag == "service") {
                inService = true
                currentServiceType = ""
                currentControlUrl = ""
            }
        }

        override fun characters(ch: CharArray, start: Int, length: Int) {
            if (buf.length < 4096) {
                buf.append(ch, start, minOf(length, 4096 - buf.length))
            }
        }

        override fun endElement(uri: String?, localName: String?, qName: String?) {
            val tag = (localName?.takeIf { it.isNotEmpty() } ?: qName.orEmpty()).lowercase()
            val text = buf.toString().trim()
            if (inService) {
                when (tag) {
                    "servicetype" -> currentServiceType = text
                    "controlurl" -> currentControlUrl = text
                    "service" -> {
                        if (currentServiceType.contains("AVTransport", ignoreCase = true) && currentControlUrl.isNotEmpty()) {
                            avTransportControlUrl = currentControlUrl
                        } else if (currentServiceType.contains("RenderingControl", ignoreCase = true) && currentControlUrl.isNotEmpty()) {
                            renderingControlUrl = currentControlUrl
                        }
                        inService = false
                    }
                }
            } else {
                when (tag) {
                    "friendlyname" -> if (friendlyName.isEmpty()) friendlyName = text
                    "udn" -> if (udn.isEmpty()) udn = text
                    "manufacturer" -> if (manufacturer.isEmpty()) manufacturer = text
                    "modelname" -> if (modelName.isEmpty()) modelName = text
                }
            }
            buf.setLength(0)
        }
    }
}

/**
 * Pure-Kotlin UPnP/DLNA MediaRenderer controller supporting SSDP UDP discovery,
 * manual LAN IP/XML probing, XML-escaped SOAP transport controls, and volume control.
 */
class DlnaCastService(
    private val storageDir: File,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val savedDevicesFile = File(storageDir, "dlna_manual_devices.json")

    private val _state = MutableStateFlow(DlnaCastUiState())
    val state: StateFlow<DlnaCastUiState> = _state.asStateFlow()

    init {
        storageDir.mkdirs()
        loadSavedDevices()
    }

    /**
     * Broadcasts SSDP `M-SEARCH` (`urn:schemas-upnp-org:device:MediaRenderer:1`) over UDP
     * and fetches each discovered renderer's description XML.
     */
    suspend fun scanLan(timeoutMs: Long = 2_400L): List<DlnaRendererDevice> {
        _state.update { it.copy(isScanning = true, lastError = null, statusMessage = "正在通过 SSDP 扫描局域网 DLNA 设备…") }
        val discovered = mutableListOf<DlnaRendererDevice>()
        try {
            val hits = withContext(Dispatchers.IO) { sendSsdpMSearch(timeoutMs) }
            for (hit in hits) {
                val device = runCatching { fetchDeviceDescription(hit.locationUrl, isManual = false) }.getOrNull()
                if (device != null) {
                    upsertDevice(device)
                    discovered.add(device)
                }
            }
            _state.update {
                it.copy(
                    isScanning = false,
                    statusMessage = if (discovered.isNotEmpty()) {
                        "扫描完成，发现 ${discovered.size} 台局域网 DLNA 设备"
                    } else {
                        "未通过 SSDP 组播发现设备，可输入局域网设备 IP 或描述 XML 链接手动添加"
                    }
                )
            }
        } catch (err: Throwable) {
            _state.update {
                it.copy(
                    isScanning = false,
                    lastError = LogRedactor.redact("SSDP 扫描失败：${err.message.orEmpty()}")
                )
            }
        }
        return discovered
    }

    suspend fun addManualDevice(input: String): Result<DlnaRendererDevice> {
        val trimmed = input.trim()
        if (trimmed.isEmpty()) {
            val err = DlnaCastException.InvalidAddress()
            _state.update { it.copy(lastError = err.message) }
            return Result.failure(err)
        }
        _state.update { it.copy(isScanning = true, lastError = null, statusMessage = "正在探测局域网设备…") }

        val candidates = buildCandidateDescriptionUrls(trimmed)
        if (candidates.isEmpty()) {
            val err = DlnaCastException.InvalidAddress("仅允许添加私有局域网 IP 或描述 XML 链接")
            _state.update { it.copy(isScanning = false, lastError = err.message) }
            return Result.failure(err)
        }

        for (candidateUrl in candidates) {
            val attempt = runCatching { fetchDeviceDescription(candidateUrl, isManual = true) }
            if (attempt.isSuccess) {
                val device = attempt.getOrThrow()
                upsertDevice(device)
                persistManualDevices()
                _state.update {
                    it.copy(
                        isScanning = false,
                        statusMessage = "已识别并添加「${device.name}」",
                        lastError = null
                    )
                }
                return Result.success(device)
            }
        }

        val err = DlnaCastException.InvalidAddress("未在 $trimmed 探测到有效的 DLNA 描述 XML，请核对局域网地址")
        _state.update { it.copy(isScanning = false, lastError = err.message) }
        return Result.failure(err)
    }

    suspend fun removeDevice(deviceId: String) = mutex.withLock {
        val next = _state.value.devices.filterNot { it.id == deviceId }
        val active = _state.value.activeDevice?.takeIf { it.id != deviceId }
        _state.update { it.copy(devices = next, activeDevice = active) }
        persistManualDevicesLocked(next)
    }

    suspend fun castTrack(
        track: Track,
        streamUrl: String,
        device: DlnaRendererDevice,
        mimeType: String = guessMimeType(streamUrl)
    ): Result<Unit> {
        val cleanStream = streamUrl.trim()
        val uri = runCatching { URI(cleanStream) }.getOrNull()
        val scheme = uri?.scheme?.lowercase()
        if (uri == null || (scheme != "http" && scheme != "https") || uri.host.isNullOrBlank()) {
            val err = DlnaCastException.InvalidAddress("投屏音频链接必须为有效的 http:// 或 https:// 地址")
            _state.update { it.copy(lastError = err.message) }
            return Result.failure(err)
        }

        _state.update { it.copy(isBusy = true, lastError = null, statusMessage = "正在推送「${track.title}」到 ${device.name}…") }
        return runCatching {
            val didl = DlnaProtocol.buildDidlLiteMetadata(
                title = track.title,
                artist = track.artist,
                streamUrl = cleanStream,
                album = track.album,
                artworkUrl = track.artworkUrl,
                mimeType = mimeType
            )
            sendSoap(
                controlUrl = device.avTransportUrl,
                serviceType = DlnaProtocol.SERVICE_AV_TRANSPORT,
                action = "SetAVTransportURI",
                soapXml = DlnaProtocol.buildSetAvTransportUriSoap(cleanStream, didl)
            )
            sendSoap(
                controlUrl = device.avTransportUrl,
                serviceType = DlnaProtocol.SERVICE_AV_TRANSPORT,
                action = "Play",
                soapXml = DlnaProtocol.buildPlaySoap()
            )
            _state.update {
                it.copy(
                    activeDevice = device,
                    castingTrackTitle = track.title,
                    isBusy = false,
                    statusMessage = "正在「${device.name}」播放「${track.title}」",
                    lastError = null
                )
            }
        }.onFailure { err ->
            _state.update {
                it.copy(
                    isBusy = false,
                    lastError = LogRedactor.redact(err.message ?: "投屏推送失败")
                )
            }
        }
    }

    suspend fun play(): Result<Unit> = sendTransportAction("Play", DlnaProtocol.buildPlaySoap(), "已恢复播放")

    suspend fun pause(): Result<Unit> = sendTransportAction("Pause", DlnaProtocol.buildPauseSoap(), "已暂停投屏")

    suspend fun stop(): Result<Unit> = sendTransportAction("Stop", DlnaProtocol.buildStopSoap(), "已停止投屏")

    suspend fun seek(positionSeconds: Double): Result<Unit> =
        sendTransportAction(
            action = "Seek",
            soapXml = DlnaProtocol.buildSeekSoap(positionSeconds),
            successMessage = "已跳转至 ${DlnaProtocol.formatUpnpRelTime(positionSeconds)}"
        )

    suspend fun setVolume(percent: Int): Result<Unit> {
        val device = _state.value.activeDevice
            ?: return Result.failure(DlnaCastException.InvalidAddress("当前未连接投屏设备"))
        val rcUrl = device.renderingControlUrl
            ?: return Result.failure(DlnaCastException.InvalidAddress("该设备不支持远程音量调节"))
        val clamped = percent.coerceIn(0, 100)
        return runCatching {
            sendSoap(
                controlUrl = rcUrl,
                serviceType = DlnaProtocol.SERVICE_RENDERING_CONTROL,
                action = "SetVolume",
                soapXml = DlnaProtocol.buildSetVolumeSoap(clamped)
            )
            _state.update {
                it.copy(
                    remoteVolume = clamped,
                    statusMessage = "已将「${device.name}」音量调至 $clamped%",
                    lastError = null
                )
            }
        }.onFailure { err ->
            _state.update { it.copy(lastError = LogRedactor.redact(err.message ?: "音量调节失败")) }
        }
    }

    private suspend fun sendTransportAction(
        action: String,
        soapXml: String,
        successMessage: String
    ): Result<Unit> {
        val device = _state.value.activeDevice
            ?: return Result.failure(DlnaCastException.InvalidAddress("当前未连接投屏设备"))
        _state.update { it.copy(isBusy = true, lastError = null) }
        return runCatching {
            sendSoap(
                controlUrl = device.avTransportUrl,
                serviceType = DlnaProtocol.SERVICE_AV_TRANSPORT,
                action = action,
                soapXml = soapXml
            )
            _state.update {
                it.copy(
                    isBusy = false,
                    statusMessage = "${device.name}：$successMessage",
                    lastError = null
                )
            }
        }.onFailure { err ->
            _state.update {
                it.copy(
                    isBusy = false,
                    lastError = LogRedactor.redact(err.message ?: "控制指令失败")
                )
            }
        }
    }

    private suspend fun sendSoap(
        controlUrl: String,
        serviceType: String,
        action: String,
        soapXml: String
    ) = withContext(Dispatchers.IO) {
        if (!DlnaProtocol.isPrivateLanHttpUrl(controlUrl)) {
            throw DlnaCastException.InvalidAddress("拒绝向非局域网地址发送 SOAP 指令")
        }
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = controlUrl,
                method = "POST",
                headers = mapOf(
                    "Content-Type" to "text/xml; charset=\"utf-8\"",
                    "SOAPACTION" to "\"$serviceType#$action\""
                ),
                body = soapXml,
                timeoutMs = 8_000
            )
        )
        if (resp.statusCode !in 200..299) {
            throw DlnaCastException.SoapActionFailed(resp.statusCode, resp.body.take(160))
        }
    }

    private suspend fun fetchDeviceDescription(locationUrl: String, isManual: Boolean): DlnaRendererDevice =
        withContext(Dispatchers.IO) {
            if (!DlnaProtocol.isPrivateLanHttpUrl(locationUrl)) {
                throw DlnaCastException.InvalidAddress("仅允许探测私有局域网内的 DLNA 设备")
            }
            val resp = httpClient.send(
                BridgeHttpRequest(
                    url = locationUrl,
                    method = "GET",
                    headers = mapOf("Accept" to "text/xml, application/xml"),
                    timeoutMs = 4_500
                )
            )
            if (resp.statusCode !in 200..299) {
                throw DlnaCastException.InvalidAddress("获取设备描述失败（HTTP ${resp.statusCode}）")
            }
            DlnaProtocol.parseDeviceDescriptionXml(resp.body, locationUrl, isManual = isManual)
        }

    private fun buildCandidateDescriptionUrls(input: String): List<String> {
        val candidates = mutableListOf<String>()
        if (input.startsWith("http://", ignoreCase = true) || input.startsWith("https://", ignoreCase = true)) {
            if (DlnaProtocol.isPrivateLanHttpUrl(input)) {
                candidates.add(input)
            }
        }
        val stripped = input
            .removePrefix("http://")
            .removePrefix("https://")
            .substringBefore('/')
            .trim()
        if (stripped.isEmpty()) return candidates

        val hostOnly = LanDeviceHandoffProtocol.extractHostFromHeader(stripped)
        if (!LanDeviceHandoffProtocol.isPrivateLanHost(hostOnly)) {
            return candidates
        }

        if (stripped.contains(':')) {
            candidates.addAll(
                listOf(
                    "http://$stripped/description.xml",
                    "http://$stripped/rootDesc.xml",
                    "http://$stripped/dmr/description.xml",
                    "http://$stripped/xml/device_description.xml"
                )
            )
        } else {
            candidates.addAll(
                listOf(
                    "http://$stripped:49152/description.xml",
                    "http://$stripped:49153/description.xml",
                    "http://$stripped:1400/xml/device_description.xml",
                    "http://$stripped:9197/dmr",
                    "http://$stripped:8200/rootDesc.xml",
                    "http://$stripped:52235/dmr/description.xml"
                )
            )
        }
        return candidates.distinct()
    }

    private fun sendSsdpMSearch(timeoutMs: Long): List<SsdpDiscoveryHit> {
        val hitsByLocation = linkedMapOf<String, SsdpDiscoveryHit>()
        val payload = DlnaProtocol.buildSsdpMSearchPayload().toByteArray(Charsets.UTF_8)
        DatagramSocket().use { socket ->
            socket.soTimeout = 350
            val dest = InetAddress.getByName(DlnaProtocol.SSDP_MULTICAST_HOST)
            val sendPacket = DatagramPacket(payload, payload.size, dest, DlnaProtocol.SSDP_PORT)
            socket.send(sendPacket)

            val deadline = System.currentTimeMillis() + timeoutMs.coerceIn(500L, 6_000L)
            val buf = ByteArray(4096)
            while (System.currentTimeMillis() < deadline) {
                val recvPacket = DatagramPacket(buf, buf.size)
                try {
                    socket.receive(recvPacket)
                    val text = String(recvPacket.data, 0, recvPacket.length, Charsets.UTF_8)
                    val hit = DlnaProtocol.parseSsdpResponse(text)
                    if (hit != null) {
                        hitsByLocation.putIfAbsent(hit.locationUrl, hit)
                    }
                } catch (_: SocketTimeoutException) {
                    // continue until deadline
                }
            }
        }
        return hitsByLocation.values.toList()
    }

    private suspend fun upsertDevice(device: DlnaRendererDevice) = mutex.withLock {
        val current = _state.value.devices.toMutableList()
        val idx = current.indexOfFirst { it.id == device.id || it.avTransportUrl == device.avTransportUrl }
        if (idx >= 0) current[idx] = device else current.add(device)
        _state.update { it.copy(devices = current) }
    }

    private fun loadSavedDevices() {
        if (!savedDevicesFile.exists()) return
        runCatching {
            val saved = json.decodeFromString<List<DlnaRendererDevice>>(savedDevicesFile.readText(Charsets.UTF_8))
                .filter { DlnaProtocol.isPrivateLanHttpUrl(it.avTransportUrl) }
            _state.update { it.copy(devices = saved) }
        }
    }

    private suspend fun persistManualDevices() = mutex.withLock {
        persistManualDevicesLocked(_state.value.devices)
    }

    private suspend fun persistManualDevicesLocked(devices: List<DlnaRendererDevice>) = withContext(Dispatchers.IO) {
        val manualOnly = devices.filter { it.isManual }
        storageDir.mkdirs()
        val tmp = File(storageDir, "${savedDevicesFile.name}.tmp")
        val content = json.encodeToString(manualOnly)
        tmp.writeText(content, Charsets.UTF_8)
        if (!tmp.renameTo(savedDevicesFile)) {
            savedDevicesFile.writeText(content, Charsets.UTF_8)
            tmp.delete()
        }
    }

    companion object {
        fun guessMimeType(url: String): String {
            val lower = url.substringBefore('?').lowercase()
            return when {
                lower.endsWith(".flac") -> "audio/flac"
                lower.endsWith(".wav") -> "audio/wav"
                lower.endsWith(".m4a") || lower.endsWith(".aac") -> "audio/mp4"
                lower.endsWith(".ogg") || lower.endsWith(".opus") -> "audio/ogg"
                else -> "audio/mpeg"
            }
        }
    }
}
