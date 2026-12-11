package com.hjz101.music

import android.app.Application
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

class MusicApplication : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    lateinit var repository: PluginRepository
        private set

    lateinit var playerController: MusicPlayerController
        private set

    override fun onCreate() {
        super.onCreate()
        val shims = PluginRepository.loadShimsFromAssets(this)
        repository = PluginRepository(
            storageDir = File(filesDir, "music_android"),
            shims = shims
        )
        playerController = MusicPlayerController(this, repository)
        appScope.launch {
            repository.loadAllEnabled()
        }
    }
}
