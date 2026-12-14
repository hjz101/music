package com.hjz101.music

import android.app.Application
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.StreamCacheManager
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.playback.ShakeToSkipManager
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.storage.LibraryMaintenanceService
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.transfer.WiFiTransferServer
import com.hjz101.music.ui.screens.LongAudioBookmarkStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

class MusicApplication : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    lateinit var storageRootDir: File
        private set

    lateinit var repository: PluginRepository
        private set

    lateinit var libraryStore: LibraryStore
        private set

    lateinit var catalogService: CatalogService
        private set

    lateinit var lyricOverrideStore: LyricOverrideStore
        private set

    lateinit var bookmarkStore: LongAudioBookmarkStore
        private set

    lateinit var metadataOverrideStore: LocalMetadataOverrideStore
        private set

    lateinit var remoteLibraryManager: RemoteLibraryManager
        private set

    lateinit var maintenanceService: LibraryMaintenanceService
        private set

    lateinit var wifiTransferServer: WiFiTransferServer
        private set

    lateinit var streamCacheManager: StreamCacheManager
        private set

    lateinit var offlineDownloadManager: OfflineDownloadManager
        private set

    lateinit var playerController: MusicPlayerController
        private set

    lateinit var shakeToSkipManager: ShakeToSkipManager
        private set

    override fun onCreate() {
        super.onCreate()
        val rootDir = File(filesDir, "music_android").apply { mkdirs() }
        storageRootDir = rootDir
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
        lyricOverrideStore = LyricOverrideStore(rootDir)
        bookmarkStore = LongAudioBookmarkStore(rootDir)
        metadataOverrideStore = LocalMetadataOverrideStore(rootDir)
        remoteLibraryManager = RemoteLibraryManager(rootDir)
        maintenanceService = LibraryMaintenanceService(
            repository = repository,
            libraryStore = libraryStore,
            bookmarkStore = bookmarkStore,
            metadataOverrideStore = metadataOverrideStore,
            remoteLibraryManager = remoteLibraryManager
        )
        wifiTransferServer = WiFiTransferServer(
            importDir = File(rootDir, "wifi_imports"),
            onAudioImported = { importedTrack ->
                libraryStore.addImportedLocalTrack(importedTrack)
            }
        )
        streamCacheManager = StreamCacheManager(File(cacheDir, "stream_cache"))
        offlineDownloadManager = OfflineDownloadManager(
            directory = File(rootDir, "offline_downloads"),
            mediaResolver = { track, quality -> repository.resolveMedia(track, quality) }
        )
        playerController = MusicPlayerController(
            context = this,
            repository = repository,
            libraryStore = libraryStore,
            streamCacheManager = streamCacheManager,
            offlineDownloadManager = offlineDownloadManager,
            remoteHeaderResolver = { url -> remoteLibraryManager.resolveRemoteHeaders(url) },
            lyricFetcher = { track -> catalogService.fetchLyrics(track) }
        )
        shakeToSkipManager = ShakeToSkipManager(this) {
            playerController.next()
        }
        appScope.launch {
            repository.loadAllEnabled()
        }
    }
}
