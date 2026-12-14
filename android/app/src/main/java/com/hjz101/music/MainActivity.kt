package com.hjz101.music

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.MusicAppScreen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private var statusBanner by mutableStateOf<String?>(null)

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

        handleShareIntent(intent)

        val app = application as MusicApplication
        setContent {
            MusicAppScreen(
                repository = app.repository,
                libraryStore = app.libraryStore,
                catalogService = app.catalogService,
                playerController = app.playerController,
                onPickJsPluginFile = {
                    pluginFilePicker.launch(arrayOf("text/javascript", "application/javascript", "text/plain", "*/*"))
                },
                onRequestScanLocalMusic = { requestAndScanLocalAudio() },
                statusBanner = statusBanner,
                onClearBanner = { statusBanner = null }
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShareIntent(intent)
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

    private fun handleShareIntent(incoming: Intent?) {
        if (incoming?.action != Intent.ACTION_SEND) return
        val sharedText = incoming.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: return
        val urlMatch = Regex("""https?://\S+""").find(sharedText)?.value ?: return
        val app = application as MusicApplication
        lifecycleScope.launch {
            statusBanner = "正在从系统分享导入链接..."
            runCatching { app.repository.importPluginFromUrl(urlMatch) }
                .onSuccess { imported -> statusBanner = "已通过分享导入音源：${imported.name}" }
                .onFailure { err -> statusBanner = "分享导入失败：${LogRedactor.redact(err.message ?: "不支持的链接")}" }
        }
    }
}
