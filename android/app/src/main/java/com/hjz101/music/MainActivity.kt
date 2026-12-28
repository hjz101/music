package com.hjz101.music

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.nfc.NdefMessage
import android.nfc.NfcAdapter
import android.os.Build
import android.os.Bundle
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.hjz101.music.hardware.NfcVinylKind
import com.hjz101.music.hardware.NfcVinylLinkCodec
import com.hjz101.music.hardware.NfcVinylPayload
import com.hjz101.music.hardware.XinranUrlRoute
import com.hjz101.music.hardware.XinranUrlSchemeRouter
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.sync.HandoffCommand
import com.hjz101.music.ui.MusicAppScreen
import com.hjz101.music.ui.components.KaraokeLyricText
import com.hjz101.music.ui.components.rememberSmoothPositionSec
import com.hjz101.music.ui.theme.CustomThemeConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.InputStream

class MainActivity : ComponentActivity() {
    private var statusBanner by mutableStateOf<String?>(null)
    private var requestedTabIndex by mutableStateOf<Int?>(null)
    private var inPipMode by mutableStateOf(false)

    private val notificationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { /* User decision handled by OS */ }

    private val audioPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        if (granted) {
            triggerLocalAudioScan()
        } else {
            statusBanner = "需要音频读取权限才能扫描本机音乐"
        }
    }

    private val pluginFilePicker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@registerForActivityResult
        val app = application as MusicApplication
        lifecycleScope.launch {
            runCatching {
                val code = withContext(Dispatchers.IO) {
                    contentResolver.openInputStream(uri)?.use { stream ->
                        readBoundedUtf8(stream, PluginRepository.MAX_SCRIPT_BYTES)
                    } ?: error("无法读取所选插件文件")
                }
                app.repository.importPlugin(code)
            }.onSuccess { imported ->
                statusBanner = "已导入音源插件：${imported.name}"
            }.onFailure { err ->
                statusBanner = "导入插件失败：${LogRedactor.redact(err.message ?: "未知错误")}"
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }

        handleIncomingIntent(intent)

        val app = application as MusicApplication
        setContent {
            if (inPipMode) {
                FloatingLyricsPipOverlay(app = app)
            } else {
                MusicAppScreen(
                    app = app,
                    requestedTabIndex = requestedTabIndex,
                    onClearRequestedTab = { requestedTabIndex = null },
                    onPickJsPluginFile = {
                        pluginFilePicker.launch(arrayOf("text/javascript", "application/javascript", "text/plain", "*/*"))
                    },
                    onRequestScanLocalMusic = { requestAndScanLocalAudio() },
                    onEnterLyricsPiP = { enterLyricsPipMode() },
                    statusBanner = statusBanner,
                    onClearBanner = { statusBanner = null }
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPipMode = isInPictureInPictureMode
    }

    private fun enterLyricsPipMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
        ) {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 7))
                .build()
            enterPictureInPictureMode(params)
        } else {
            statusBanner = "当前设备不支持画中画悬浮歌词"
        }
    }

    private fun requestAndScanLocalAudio() {
        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        if (ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED) {
            triggerLocalAudioScan()
        } else {
            audioPermissionLauncher.launch(perm)
        }
    }

    private fun triggerLocalAudioScan() {
        val app = application as MusicApplication
        lifecycleScope.launch {
            val found = app.libraryStore.scanLocalAudio()
            statusBanner = "本机音频扫描完成：共找到 ${found.size} 首歌曲"
        }
    }

    private fun handleIncomingIntent(incoming: Intent?) {
        val action = incoming?.action ?: return
        val app = application as MusicApplication
        when (action) {
            "com.hjz101.music.SHORTCUT_RESUME" -> {
                app.playerController.togglePlayPause()
                requestedTabIndex = 0
            }
            "com.hjz101.music.SHORTCUT_SEARCH" -> {
                requestedTabIndex = 2
            }
            "com.hjz101.music.SHORTCUT_DISCOVER" -> {
                requestedTabIndex = 1
            }
            Intent.ACTION_VIEW -> {
                val rawUri = incoming.dataString ?: return
                val route = XinranUrlSchemeRouter.parse(rawUri)
                if (route != null) {
                    handleXinranRoute(route, app, sourceLabel = "外部深链")
                } else {
                    statusBanner = "不支持的外部链接格式"
                }
            }
            NfcAdapter.ACTION_NDEF_DISCOVERED -> {
                val payload = extractNfcVinylPayload(incoming)
                if (payload != null) {
                    handleXinranRoute(XinranUrlRoute.NfcVinyl(payload), app, sourceLabel = "NFC 标签")
                } else {
                    incoming.dataString?.let { XinranUrlSchemeRouter.parse(it) }?.let {
                        handleXinranRoute(it, app, sourceLabel = "NFC 标签")
                    }
                }
            }
            Intent.ACTION_SEND -> {
                val sharedText = incoming.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: return
                if (sharedText.startsWith(CustomThemeConfig.SHARE_PREFIX)) {
                    handleXinranRoute(XinranUrlRoute.ImportTheme(sharedText), app, sourceLabel = "系统分享")
                    return
                }
                XinranUrlSchemeRouter.parse(sharedText)?.let { route ->
                    handleXinranRoute(route, app, sourceLabel = "系统分享")
                    return
                }
                val urlMatch = Regex("""https?://\S+""").find(sharedText)?.value ?: return
                lifecycleScope.launch {
                    val accepted = app.requestPluginImportConfirmation(urlMatch, sourceLabel = "系统分享")
                    statusBanner = if (accepted) {
                        "收到外部插件导入请求，请在弹窗中确认来源可信"
                    } else {
                        "已拦截不安全的插件链接：仅允许公网 HTTPS 地址"
                    }
                }
            }
        }
    }

    private fun extractNfcVinylPayload(incoming: Intent): NfcVinylPayload? {
        val rawMessages: Array<*>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            incoming.getParcelableArrayExtra(NfcAdapter.EXTRA_NDEF_MESSAGES, NdefMessage::class.java)
        } else {
            @Suppress("DEPRECATION")
            incoming.getParcelableArrayExtra(NfcAdapter.EXTRA_NDEF_MESSAGES)
        }
        rawMessages?.forEach { item ->
            val msg = item as? NdefMessage ?: return@forEach
            NfcVinylLinkCodec.parseNdefMessage(msg)?.let { return it }
        }
        return null
    }

    private fun handleXinranRoute(
        route: XinranUrlRoute,
        app: MusicApplication,
        sourceLabel: String = "外部链接"
    ) {
        when (route) {
            is XinranUrlRoute.PlayUrl -> {
                app.playerController.playDirectStreamUrl(
                    url = route.url,
                    title = route.title ?: "外部链接",
                    artist = route.artist ?: "外部直链"
                )
                statusBanner = "正在播放外部链接：${route.title ?: "直链音频"}"
            }
            is XinranUrlRoute.PlayTrack -> {
                val allKnown = buildList {
                    addAll(app.libraryStore.localTracks.value)
                    addAll(app.repository.favorites.value)
                    app.libraryStore.playlists.value.forEach { addAll(it.tracks) }
                    addAll(app.libraryStore.history.value.map { it.track })
                }
                val match = allKnown.firstOrNull {
                    it.id == route.trackId && it.sourceId == route.sourceId
                } ?: allKnown.firstOrNull { it.id == route.trackId }
                if (match != null) {
                    app.playerController.playTracks(listOf(match), 0)
                    statusBanner = "正在播放：${match.title}"
                } else {
                    app.emitDeepLinkEvent(route)
                    statusBanner = route.summaryDescription()
                }
            }
            is XinranUrlRoute.Search -> {
                requestedTabIndex = 2
                app.emitDeepLinkEvent(route)
                statusBanner = route.summaryDescription()
            }
            is XinranUrlRoute.OpenPlaylist -> {
                requestedTabIndex = 0
                val playlist = app.libraryStore.playlists.value.firstOrNull { it.id == route.playlistId }
                if (playlist != null && playlist.tracks.isNotEmpty()) {
                    app.playerController.playTracks(playlist.tracks, 0)
                    statusBanner = "已打开歌单：${playlist.name}"
                } else {
                    app.emitDeepLinkEvent(route)
                    statusBanner = route.summaryDescription()
                }
            }
            is XinranUrlRoute.ImportPlaylist -> {
                lifecycleScope.launch {
                    statusBanner = "正在导入外部歌单..."
                    runCatching { app.playlistImporter.importPlaylist(route.url) }
                        .onSuccess { imported ->
                            val created = app.libraryStore.createPlaylist(imported.title)
                            for (t in imported.tracks.asReversed()) {
                                app.libraryStore.addTrackToPlaylist(created.id, t)
                            }
                            requestedTabIndex = 0
                            statusBanner = "已导入歌单「${imported.title}」（共 ${imported.tracks.size} 首）"
                        }
                        .onFailure { err ->
                            statusBanner = "歌单导入失败：${LogRedactor.redact(err.message ?: "不支持的链接")}"
                        }
                }
            }
            is XinranUrlRoute.ImportPlugin -> {
                lifecycleScope.launch {
                    val accepted = app.requestPluginImportConfirmation(route.url, sourceLabel = sourceLabel)
                    statusBanner = if (accepted) {
                        "收到外部插件导入请求，请在弹窗中确认来源可信"
                    } else {
                        "已拦截不安全的插件链接：仅允许公网 HTTPS 地址"
                    }
                }
            }
            is XinranUrlRoute.ImportTheme -> {
                val imported = app.customThemeStore.importShareCode(route.shareCode)
                statusBanner = if (imported != null) {
                    "已应用自定义主题：${imported.name}"
                } else {
                    "主题分享码无效或已损坏"
                }
            }
            is XinranUrlRoute.Handoff -> {
                app.emitDeepLinkEvent(route)
                lifecycleScope.launch {
                    val current = app.playerController.state.value.currentTrack
                    val posSec = app.playerController.state.value.positionMs / 1000.0
                    val cmd = if (current != null) {
                        HandoffCommand.HandoffPlay(current, posSec, autoplay = true)
                    } else {
                        HandoffCommand.RequestStatus
                    }
                    runCatching {
                        app.lanHandoffService.sendCommand(route.host, route.port, cmd, route.pairCode)
                    }.onSuccess { resp ->
                        statusBanner = if (resp.ok) {
                            "局域网接力成功：${route.host}:${route.port}"
                        } else {
                            "局域网接力返回：${resp.message}"
                        }
                    }.onFailure { err ->
                        statusBanner = "局域网接力失败：${LogRedactor.redact(err.message ?: "连接失败")}"
                    }
                }
            }
            is XinranUrlRoute.NfcVinyl -> {
                handleNfcVinylPayload(route.payload, app)
            }
            is XinranUrlRoute.OpenCommand -> {
                app.customThemeStore.recordRecentCommand(route.commandId)
                app.emitDeepLinkEvent(route)
                statusBanner = route.summaryDescription()
            }
        }
    }

    private fun handleNfcVinylPayload(payload: NfcVinylPayload, app: MusicApplication) {
        when (payload.kind) {
            NfcVinylKind.PLAYLIST -> {
                requestedTabIndex = 0
                val playlist = app.libraryStore.playlists.value.firstOrNull { it.id == payload.id }
                if (playlist != null && playlist.tracks.isNotEmpty()) {
                    app.playerController.playTracks(playlist.tracks, 0)
                    statusBanner = "NFC 黑胶已播放歌单：${playlist.name}"
                } else {
                    app.emitDeepLinkEvent(XinranUrlRoute.NfcVinyl(payload))
                    statusBanner = "未找到 NFC 歌单：${payload.title ?: payload.id}"
                }
            }
            NfcVinylKind.TRACK -> {
                val allKnown = buildList {
                    addAll(app.libraryStore.localTracks.value)
                    addAll(app.repository.favorites.value)
                    app.libraryStore.playlists.value.forEach { addAll(it.tracks) }
                    addAll(app.libraryStore.history.value.map { it.track })
                }
                val direct = allKnown.firstOrNull { t ->
                    t.id == payload.id && (payload.sourceId.isNullOrBlank() || t.sourceId == payload.sourceId)
                } ?: allKnown.firstOrNull { it.id == payload.id }
                if (direct != null) {
                    app.playerController.playTracks(listOf(direct), 0)
                    statusBanner = "NFC 黑胶正在播放：${direct.title}"
                    return
                }
                val query = listOfNotNull(payload.title, payload.artist).joinToString(" ").trim()
                if (query.isNotEmpty()) {
                    lifecycleScope.launch {
                        statusBanner = "正在检索 NFC 黑胶曲目：$query"
                        val found = runCatching { app.catalogService.searchAll(query) }.getOrDefault(emptyList())
                        val picked = found.firstOrNull { it.id == payload.id } ?: found.firstOrNull()
                        if (picked != null) {
                            app.playerController.playTracks(listOf(picked), 0)
                            statusBanner = "NFC 黑胶正在播放：${picked.title}"
                        } else {
                            app.emitDeepLinkEvent(XinranUrlRoute.NfcVinyl(payload))
                            statusBanner = "未检索到 NFC 黑胶曲目：$query"
                        }
                    }
                } else {
                    app.emitDeepLinkEvent(XinranUrlRoute.NfcVinyl(payload))
                    statusBanner = "已识别 NFC 黑胶卡片：${payload.id}"
                }
            }
        }
    }

    companion object {
        /**
         * API 26-compatible bounded UTF-8 reader avoiding API 33 `InputStream.readNBytes(Int)`.
         */
        fun readBoundedUtf8(
            stream: InputStream,
            maxBytes: Int = PluginRepository.MAX_SCRIPT_BYTES
        ): String {
            require(maxBytes >= 0) { "maxBytes must be non-negative" }
            val out = ByteArrayOutputStream()
            val buf = ByteArray(8 * 1024)
            var total = 0
            while (true) {
                val read = stream.read(buf)
                if (read < 0) break
                total += read
                if (total > maxBytes) {
                    error("插件脚本体积超过 5 MB 上限")
                }
                out.write(buf, 0, read)
            }
            return out.toByteArray().toString(Charsets.UTF_8)
        }
    }
}

@Composable
private fun FloatingLyricsPipOverlay(app: MusicApplication) {
    val state by app.playerController.state.collectAsState()
    val track = state.currentTrack
    val resolvedDoc = track?.let { app.lyricOverrideStore.resolveDocument(it.stableKey, state.lyrics) }
    val smoothPositionSec = rememberSmoothPositionSec(state.positionMs, state.isPlaying)
    val activeIdx = resolvedDoc?.activeLineIndex(smoothPositionSec)
    val activeLine = if (activeIdx != null) resolvedDoc.lines.getOrNull(activeIdx) else null
    val nextLineSec = if (activeIdx != null) resolvedDoc.lines.getOrNull(activeIdx + 1)?.timeSec else null

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.linearGradient(
                    listOf(Color(0xFF141B2D), Color(0xFF1E2942), Color(0xFF121826))
                )
            )
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(
            text = track?.let { "${it.title} · ${it.artist}" } ?: "欣然",
            style = MaterialTheme.typography.labelSmall,
            color = Color(0xFF93B4FF),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        if (activeLine != null && resolvedDoc?.isSynced == true) {
            KaraokeLyricText(
                line = activeLine,
                nextLineTimeSec = nextLineSec,
                positionSec = smoothPositionSec,
                activeColor = Color.White,
                inactiveColor = Color.White.copy(alpha = 0.45f),
                style = MaterialTheme.typography.titleSmall,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
        } else {
            Text(
                text = activeLine?.text ?: "♪ 正在播放 ♪",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
        }
        val translation = activeLine?.translation
        if (!translation.isNullOrBlank()) {
            Text(
                text = translation,
                style = MaterialTheme.typography.labelSmall,
                color = Color.White.copy(alpha = 0.72f),
                textAlign = TextAlign.Center,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}
