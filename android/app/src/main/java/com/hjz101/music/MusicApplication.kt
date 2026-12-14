package com.hjz101.music

import android.app.Application
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.storage.LibraryStore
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

    lateinit var libraryStore: LibraryStore
        private set

    lateinit var catalogService: CatalogService
        private set

    lateinit var playerController: MusicPlayerController
        private set

    override fun onCreate() {
        super.onCreate()
        val rootDir = File(filesDir, "music_android")
        val shims = PluginRepository.loadShimsFromAssets(this)
        repository = PluginRepository(
            storageDir = rootDir,
            shims = shims
        )
        libraryStore = LibraryStore(
            context = this,
            storageDir = rootDir
        )
        catalogService = CatalogService(repository)
        playerController = MusicPlayerController(this, repository, libraryStore)
        appScope.launch {
            repository.loadAllEnabled()
        }
    }
}
