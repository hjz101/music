package com.hjz101.music

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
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
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.MusicAppScreen
import com.hjz101.music.ui.components.KaraokeLyricText
import com.hjz101.music.ui.components.rememberSmoothPositionSec
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
                        val limited = stream.readNBytes(PluginRepository.MAX_SCRIPT_BYTES + 1)
                        if (limited.size > PluginRepository.MAX_SCRIPT_BYTES) {
                            error("插件脚本体积超过 5 MB 上限")
                        }
                        limited.toString(Charsets.UTF_8)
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
            Intent.ACTION_SEND -> {
                val sharedText = incoming.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: return
                val urlMatch = Regex("""https?://\S+""").find(sharedText)?.value ?: return
                lifecycleScope.launch {
                    statusBanner = "正在从系统分享导入链接..."
                    runCatching { app.repository.importFromUrlOrSubscription(urlMatch) }
                        .onSuccess { list ->
                            statusBanner = if (list.size == 1) {
                                "已通过分享导入音源：${list.first().name}"
                            } else {
                                "已通过分享批量导入 ${list.size} 个音源插件"
                            }
                        }
                        .onFailure { err -> statusBanner = "分享导入失败：${LogRedactor.redact(err.message ?: "不支持的链接")}" }
                }
            }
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
