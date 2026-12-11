package com.hjz101.music

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.MusicAppScreen
import kotlinx.coroutines.launch
import java.io.File

class MainActivity : ComponentActivity() {
    private lateinit var repository: PluginRepository
    private lateinit var playerController: MusicPlayerController
    private var statusBanner by mutableStateOf<String?>(null)

    private val pluginFilePicker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@registerForActivityResult
        lifecycleScope.launch {
            runCatching {
                val code = contentResolver.openInputStream(uri)?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }
                    ?: error("无法读取所选插件文件")
                repository.importPlugin(code)
            }.onSuccess { imported ->
                statusBanner = "已导入音源插件：${imported.name}"
            }.onFailure { err ->
                statusBanner = "导入插件失败：${LogRedactor.redact(err.message ?: "未知错误")}"
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val shims = PluginRepository.loadShimsFromAssets(this)
        repository = PluginRepository(
            storageDir = File(filesDir, "music_android"),
            shims = shims
        )
        playerController = MusicPlayerController(this, repository)
        lifecycleScope.launch {
            repository.loadAllEnabled()
        }

        setContent {
            MaterialTheme {
                MusicAppScreen(
                    repository = repository,
                    playerController = playerController,
                    onPickJsPluginFile = {
                        pluginFilePicker.launch(arrayOf("text/javascript", "application/javascript", "text/plain", "*/*"))
                    },
                    statusBanner = statusBanner,
                    onClearBanner = { statusBanner = null }
                )
            }
        }
    }

    override fun onDestroy() {
        playerController.release()
        repository.closeAll()
        super.onDestroy()
    }
}
