package com.hjz101.music

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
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
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }

        val app = application as MusicApplication
        setContent {
            MaterialTheme {
                MusicAppScreen(
                    repository = app.repository,
                    playerController = app.playerController,
                    onPickJsPluginFile = {
                        pluginFilePicker.launch(arrayOf("text/javascript", "application/javascript", "text/plain", "*/*"))
                    },
                    statusBanner = statusBanner,
                    onClearBanner = { statusBanner = null }
                )
            }
        }
    }
}
