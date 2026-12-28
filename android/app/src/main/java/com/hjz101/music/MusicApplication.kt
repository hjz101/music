package com.hjz101.music

import android.app.Application
import android.os.Build
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import com.hjz101.music.account.OfficialAccountService
import com.hjz101.music.account.PlatformAccountStore
import com.hjz101.music.account.PlatformPlaylistImporter
import com.hjz101.music.audiocraft.AudioClipExporter
import com.hjz101.music.audiocraft.KaraokeSingAlongEngine
import com.hjz101.music.audiocraft.LocalScraperAndCueService
import com.hjz101.music.audiocraft.LosslessSpectrogramAnalyzer
import com.hjz101.music.audiocraft.SongRecognitionService
import com.hjz101.music.audiophile.DemucsHttpClient
import com.hjz101.music.audiophile.FourTrackStemMixer
import com.hjz101.music.audiophile.InstantDspStemsSeparator
import com.hjz101.music.audiophile.NativeDsdSoftDecoder
import com.hjz101.music.cast.DlnaCastService
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.curation.LocalLibraryAutoPipeline
import com.hjz101.music.curation.OfflineBundleExporter
import com.hjz101.music.curation.SmartRulePlaylistEngine
import com.hjz101.music.curation.StorageHealthConfig
import com.hjz101.music.curation.StorageHealthScanner
import com.hjz101.music.curation.TrackMetadataAndSocialService
import com.hjz101.music.curation.TrackTagStore
import com.hjz101.music.dsp.AudioDeviceAutoSwitchHelper
import com.hjz101.music.dsp.BatchAlbumLoudnessScanner
import com.hjz101.music.dsp.DeviceAudioProfileStore
import com.hjz101.music.dsp.HeadTrackingSpatialService
import com.hjz101.music.dsp.PlaybackPrecisionStore
import com.hjz101.music.dsp.ReplayGainStore
import com.hjz101.music.dsp.XinranAudioProcessor
import com.hjz101.music.hardware.AmbientSoundMixer
import com.hjz101.music.hardware.BeatHapticsEngine
import com.hjz101.music.hardware.CustomPlayerGesturesStore
import com.hjz101.music.hardware.MusicAlarmAndSleepService
import com.hjz101.music.hardware.PluginStudioService
import com.hjz101.music.hardware.XinranUrlRoute
import com.hjz101.music.lyrics.AmllLyricProvider
import com.hjz101.music.lyrics.FloatingLyricsOverlayController
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricPhoneticStore
import com.hjz101.music.lyrics.LyricSyncOffsetStore
import com.hjz101.music.lyrics.SpeechToLyricsService
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.StreamCacheManager
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.playback.ShakeToSkipManager
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.podcast.PodcastRadioService
import com.hjz101.music.remote.NetworkProxyRoutingStore
import com.hjz101.music.remote.OpenListConfigStore
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteTranscodePolicyStore
import com.hjz101.music.remote.SmbLocalStreamProxy
import com.hjz101.music.remote.SmbShareConfigStore
import com.hjz101.music.scrobble.ScrobbleService
import com.hjz101.music.smartplay.AudiobookPodcastProService
import com.hjz101.music.smartplay.AutoQueueRadioEngine
import com.hjz101.music.smartplay.AutoQueueRadioStore
import com.hjz101.music.smartplay.BpmAnalysisCache
import com.hjz101.music.smartplay.BpmAndBeatMixAnalyzer
import com.hjz101.music.storage.LibraryMaintenanceService
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.sync.EncryptedBackupEngine
import com.hjz101.music.sync.HandoffCommand
import com.hjz101.music.sync.HandoffDeviceInfo
import com.hjz101.music.sync.HandoffDeviceRole
import com.hjz101.music.sync.HandoffStatusResponse
import com.hjz101.music.sync.IncrementalCloudSyncStore
import com.hjz101.music.sync.LanDeviceHandoffProtocol
import com.hjz101.music.sync.LanDeviceHandoffService
import com.hjz101.music.sync.LanWebRemoteServer
import com.hjz101.music.sync.WebRemoteAction
import com.hjz101.music.sync.WebRemotePlaybackSnapshot
import com.hjz101.music.syncroom.SyncRoomService
import com.hjz101.music.transfer.WiFiTransferServer
import com.hjz101.music.ui.extras.PluginSubscriptionHubStore
import com.hjz101.music.ui.extras.SmartPromptPlaylistEngine
import com.hjz101.music.ui.extras.UiLayoutCustomizationStore
import com.hjz101.music.ui.library.PlaylistFolderStore
import com.hjz101.music.ui.screens.LongAudioBookmarkStore
import com.hjz101.music.ui.theme.CustomThemeStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.io.File

data class PendingPluginImport(
    val url: String,
    val sourceLabel: String
)

@OptIn(UnstableApi::class)
class MusicApplication : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private val _deepLinkEvent = MutableStateFlow<XinranUrlRoute?>(null)
    val deepLinkEvent: StateFlow<XinranUrlRoute?> = _deepLinkEvent.asStateFlow()

    private val _pendingPluginImport = MutableStateFlow<PendingPluginImport?>(null)
    val pendingPluginImport: StateFlow<PendingPluginImport?> = _pendingPluginImport.asStateFlow()

    fun emitDeepLinkEvent(route: XinranUrlRoute) {
        _deepLinkEvent.value = route
    }

    fun clearDeepLinkEvent() {
        _deepLinkEvent.value = null
    }

    suspend fun requestPluginImportConfirmation(url: String, sourceLabel: String): Boolean {
        val validated = withContext(Dispatchers.IO) { validateExternalPluginImportUrl(url) }
            ?: return false
        _pendingPluginImport.value = PendingPluginImport(url = validated, sourceLabel = sourceLabel)
        return true
    }

    fun clearPendingPluginImport() {
        _pendingPluginImport.value = null
    }

    lateinit var storageRootDir: File
        private set

    // ==================== Core Storage & Playback ====================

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

    // ==================== Wave 1: Accounts & Import ====================

    lateinit var accountStore: PlatformAccountStore
        private set

    lateinit var officialAccountService: OfficialAccountService
        private set

    lateinit var playlistImporter: PlatformPlaylistImporter
        private set

    // ==================== Wave 1: Lyrics & Overlay ====================

    lateinit var phoneticStore: LyricPhoneticStore
        private set

    lateinit var lyricSyncOffsetStore: LyricSyncOffsetStore
        private set

    lateinit var speechToLyricsService: SpeechToLyricsService
        private set

    lateinit var floatingLyricsController: FloatingLyricsOverlayController
        private set

    // ==================== Wave 1: Curation ====================

    lateinit var trackTagStore: TrackTagStore
        private set

    lateinit var smartRulePlaylistEngine: SmartRulePlaylistEngine
        private set

    lateinit var storageHealthScanner: StorageHealthScanner
        private set

    val offlineBundleExporter: OfflineBundleExporter = OfflineBundleExporter

    lateinit var trackMetadataService: TrackMetadataAndSocialService
        private set

    val localAutoPipeline: LocalLibraryAutoPipeline = LocalLibraryAutoPipeline

    // ==================== Wave 1: Audio DSP, SmartPlay & Audiophile ====================

    lateinit var xinranAudioProcessor: XinranAudioProcessor
        private set

    lateinit var replayGainStore: ReplayGainStore
        private set

    lateinit var batchLoudnessScanner: BatchAlbumLoudnessScanner
        private set

    lateinit var deviceAudioProfileStore: DeviceAudioProfileStore
        private set

    lateinit var audioDeviceAutoSwitchHelper: AudioDeviceAutoSwitchHelper
        private set

    lateinit var playbackPrecisionStore: PlaybackPrecisionStore
        private set

    lateinit var headTrackingSpatialService: HeadTrackingSpatialService
        private set

    val bpmAnalyzer: BpmAndBeatMixAnalyzer = BpmAndBeatMixAnalyzer

    lateinit var bpmAnalysisCache: BpmAnalysisCache
        private set

    val autoQueueRadioEngine: AutoQueueRadioEngine = AutoQueueRadioEngine

    lateinit var autoQueueRadioStore: AutoQueueRadioStore
        private set

    lateinit var audiobookPodcastService: AudiobookPodcastProService
        private set

    val dsdDecoder: NativeDsdSoftDecoder = NativeDsdSoftDecoder

    val stemsSeparationEngine: InstantDspStemsSeparator = InstantDspStemsSeparator

    lateinit var demucsHttpClient: DemucsHttpClient
        private set

    lateinit var stemMixer: FourTrackStemMixer
        private set

    // ==================== Wave 1: Remote, Sync & Hardware ====================

    lateinit var openListStore: OpenListConfigStore
        private set

    lateinit var smbConfigStore: SmbShareConfigStore
        private set

    lateinit var smbStreamProxy: SmbLocalStreamProxy
        private set

    lateinit var remoteTranscodeStore: RemoteTranscodePolicyStore
        private set

    lateinit var proxyRoutingStore: NetworkProxyRoutingStore
        private set

    val encryptedBackupEngine: EncryptedBackupEngine = EncryptedBackupEngine

    lateinit var cloudSyncEngine: IncrementalCloudSyncStore
        private set

    lateinit var lanHandoffService: LanDeviceHandoffService
        private set

    lateinit var lanWebRemoteServer: LanWebRemoteServer
        private set

    lateinit var beatHapticsEngine: BeatHapticsEngine
        private set

    lateinit var ambientSoundMixer: AmbientSoundMixer
        private set

    lateinit var musicAlarmAndSleepService: MusicAlarmAndSleepService
        private set

    lateinit var customGesturesStore: CustomPlayerGesturesStore
        private set

    lateinit var pluginStudioService: PluginStudioService
        private set

    // ==================== Wave 1: Theme & Library ====================

    lateinit var customThemeStore: CustomThemeStore
        private set

    lateinit var playlistFolderStore: PlaylistFolderStore
        private set

    // ==================== Wave 3: Full iOS Parity Services & Stores ====================

    lateinit var scrobbleService: ScrobbleService
        private set

    lateinit var syncRoomService: SyncRoomService
        private set

    lateinit var podcastRadioService: PodcastRadioService
        private set

    lateinit var dlnaCastService: DlnaCastService
        private set

    val losslessSpectrogramAnalyzer: LosslessSpectrogramAnalyzer = LosslessSpectrogramAnalyzer

    lateinit var localScraperAndCueService: LocalScraperAndCueService
        private set

    val audioClipExporter: AudioClipExporter = AudioClipExporter

    lateinit var karaokeSingAlongEngine: KaraokeSingAlongEngine
        private set

    lateinit var songRecognitionService: SongRecognitionService
        private set

    val smartPromptPlaylistEngine: SmartPromptPlaylistEngine = SmartPromptPlaylistEngine

    lateinit var pluginSubscriptionHubStore: PluginSubscriptionHubStore
        private set

    lateinit var uiLayoutCustomizationStore: UiLayoutCustomizationStore
        private set

    override fun onCreate() {
        super.onCreate()
        val rootDir = File(filesDir, "music_android").apply { mkdirs() }
        storageRootDir = rootDir
        val shims = PluginRepository.loadShimsFromAssets(this)

        proxyRoutingStore = NetworkProxyRoutingStore(rootDir)
        repository = PluginRepository(
            storageDir = rootDir,
            shims = shims,
            proxyRoutingStore = proxyRoutingStore
        )
        libraryStore = LibraryStore(
            context = this,
            storageDir = rootDir
        )
        catalogService = CatalogService(
            pluginRepository = repository,
            amllLyricProvider = AmllLyricProvider()
        )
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

        // Wave 1: Accounts & Import
        accountStore = PlatformAccountStore(rootDir)
        officialAccountService = OfficialAccountService(vault = accountStore.vault)
        playlistImporter = PlatformPlaylistImporter(
            catalogService = catalogService,
            accountService = officialAccountService,
            vault = accountStore.vault
        )

        // Wave 1: Lyrics & Overlay
        phoneticStore = LyricPhoneticStore(rootDir)
        lyricSyncOffsetStore = LyricSyncOffsetStore(rootDir)
        speechToLyricsService = SpeechToLyricsService(this)
        floatingLyricsController = FloatingLyricsOverlayController(this, rootDir)

        // Wave 1: Curation
        trackTagStore = TrackTagStore(rootDir)
        smartRulePlaylistEngine = SmartRulePlaylistEngine(rootDir)
        storageHealthScanner = StorageHealthScanner(StorageHealthConfig.forAppDirs(rootDir, cacheDir))
        trackMetadataService = TrackMetadataAndSocialService()

        // Wave 1: Audio DSP, SmartPlay & Audiophile
        xinranAudioProcessor = XinranAudioProcessor()
        replayGainStore = ReplayGainStore(rootDir)
        batchLoudnessScanner = BatchAlbumLoudnessScanner(replayGainStore)
        deviceAudioProfileStore = DeviceAudioProfileStore(rootDir)
        audioDeviceAutoSwitchHelper = AudioDeviceAutoSwitchHelper(
            context = this,
            profileStore = deviceAudioProfileStore,
            audioProcessor = xinranAudioProcessor
        )
        playbackPrecisionStore = PlaybackPrecisionStore(rootDir)
        playbackPrecisionStore.syncSilenceTrimToProcessor(xinranAudioProcessor)
        headTrackingSpatialService = HeadTrackingSpatialService(this, xinranAudioProcessor)
        bpmAnalysisCache = BpmAnalysisCache(rootDir)
        autoQueueRadioStore = AutoQueueRadioStore(rootDir)
        audiobookPodcastService = AudiobookPodcastProService(rootDir)
        demucsHttpClient = DemucsHttpClient()
        stemMixer = FourTrackStemMixer()

        // Wave 1: Remote, Sync & Hardware
        openListStore = OpenListConfigStore(rootDir)
        smbConfigStore = SmbShareConfigStore(rootDir)
        smbStreamProxy = SmbLocalStreamProxy()
        smbConfigStore.shares.value.forEach { smbStreamProxy.registerShare(it) }
        remoteTranscodeStore = RemoteTranscodePolicyStore(rootDir)
        cloudSyncEngine = IncrementalCloudSyncStore(rootDir)
        beatHapticsEngine = BeatHapticsEngine(context = this, storageDir = rootDir)
        ambientSoundMixer = AmbientSoundMixer()
        musicAlarmAndSleepService = MusicAlarmAndSleepService(storageDir = rootDir, context = this)
        customGesturesStore = CustomPlayerGesturesStore(rootDir)
        pluginStudioService = PluginStudioService(shimsProvider = { shims })

        // Wave 1: Theme & Library
        customThemeStore = CustomThemeStore(rootDir)
        playlistFolderStore = PlaylistFolderStore(rootDir)

        // Wave 3: Full iOS Parity Services & Stores
        val deviceLabel = Build.MODEL?.takeIf { it.isNotBlank() } ?: "Xinran Android"
        scrobbleService = ScrobbleService(rootDir)
        syncRoomService = SyncRoomService(initialDisplayName = deviceLabel)
        podcastRadioService = PodcastRadioService(rootDir)
        dlnaCastService = DlnaCastService(
            storageDir = rootDir,
            httpClient = OkHttpBridgeClient(allowPrivateHosts = true)
        )
        localScraperAndCueService = LocalScraperAndCueService(
            metadataOverrideStore = metadataOverrideStore,
            catalogService = catalogService
        )
        karaokeSingAlongEngine = KaraokeSingAlongEngine(
            context = this,
            audioProcessor = xinranAudioProcessor
        )
        songRecognitionService = SongRecognitionService(
            context = this,
            catalogService = catalogService
        )
        pluginSubscriptionHubStore = PluginSubscriptionHubStore(rootDir)
        uiLayoutCustomizationStore = UiLayoutCustomizationStore(rootDir)

        // Player Controller (wired with all Wave 1 + Wave 3 playback/DSP/lyrics/smartplay/scrobble/syncroom services)
        playerController = MusicPlayerController(
            context = this,
            repository = repository,
            libraryStore = libraryStore,
            streamCacheManager = streamCacheManager,
            offlineDownloadManager = offlineDownloadManager,
            remoteHeaderResolver = { url -> remoteLibraryManager.resolveRemoteHeaders(url) },
            lyricFetcher = { track -> catalogService.fetchLyrics(track) },
            audioProcessor = xinranAudioProcessor,
            officialAccountService = officialAccountService,
            accountStore = accountStore,
            playbackPrecisionStore = playbackPrecisionStore,
            autoQueueRadioStore = autoQueueRadioStore,
            autoQueueRadioEngine = autoQueueRadioEngine,
            audiobookPodcastService = audiobookPodcastService,
            dsdDecoder = dsdDecoder,
            floatingLyricsController = floatingLyricsController,
            beatHapticsEngine = beatHapticsEngine,
            customThemeStore = customThemeStore,
            replayGainStore = replayGainStore,
            bpmAnalysisCache = bpmAnalysisCache,
            lyricSyncOffsetStore = lyricSyncOffsetStore,
            lyricOverrideStore = lyricOverrideStore,
            musicAlarmAndSleepService = musicAlarmAndSleepService,
            scrobbleService = scrobbleService,
            syncRoomService = syncRoomService,
            remoteLibraryManager = remoteLibraryManager,
            remoteTranscodeStore = remoteTranscodeStore,
            smbStreamProxy = smbStreamProxy
        )
        playerController.setPureOfflineMode(customThemeStore.experience.value.pureOfflineMode)

        // Connect SyncRoom remote playback & drift provider to PlayerController
        syncRoomService.localPositionProvider = {
            playerController.state.value.positionMs / 1000.0
        }
        syncRoomService.onApplyRemotePlayback = { remoteTrack, remotePlaying, targetPosSec, shouldSeek ->
            appScope.launch {
                val current = playerController.state.value
                val targetMs = (targetPosSec * 1000.0).toLong().coerceAtLeast(0L)
                when {
                    remoteTrack != null && current.currentTrack?.stableKey != remoteTrack.stableKey -> {
                        playerController.playTrackAtPosition(
                            track = remoteTrack,
                            positionMs = targetMs,
                            autoplay = remotePlaying,
                            untrustedRemote = true
                        )
                    }
                    else -> {
                        if (shouldSeek) {
                            playerController.seekTo(targetMs)
                        }
                        if (remotePlaying && !current.isPlaying) {
                            playerController.togglePlayPause()
                        } else if (!remotePlaying && current.isPlaying) {
                            playerController.pause()
                        }
                    }
                }
            }
        }

        musicAlarmAndSleepService.onSleepTimerExpired = {
            appScope.launch { playerController.pause() }
        }

        // LAN Handoff & Web Remote wired to PlayerController
        lanHandoffService = LanDeviceHandoffService(
            context = this,
            deviceId = cloudSyncEngine.config.value.deviceId,
            deviceName = deviceLabel
        ).apply {
            statusProvider = {
                val st = playerController.state.value
                val cur = st.currentTrack
                HandoffStatusResponse(
                    ok = true,
                    message = "OK",
                    device = HandoffDeviceInfo(
                        deviceId = deviceId,
                        name = deviceName,
                        role = HandoffDeviceRole.ANDROID,
                        host = state.value.localHost ?: "127.0.0.1",
                        port = state.value.boundPort ?: LanDeviceHandoffProtocol.DEFAULT_PORT,
                        nowPlayingTitle = cur?.title,
                        nowPlayingArtist = cur?.artist,
                        isPlaying = st.isPlaying
                    ),
                    positionSeconds = st.positionMs / 1000.0,
                    durationSeconds = st.durationMs / 1000.0
                )
            }
            onCommandReceived = { envelope ->
                withContext(Dispatchers.Main) {
                    when (val cmd = envelope.command) {
                        HandoffCommand.Ping, HandoffCommand.RequestStatus -> Unit
                        is HandoffCommand.HandoffPlay -> playerController.playTrackAtPosition(
                            track = cmd.track,
                            positionMs = (cmd.positionSeconds * 1000.0).toLong().coerceAtLeast(0L),
                            autoplay = cmd.autoplay,
                            untrustedRemote = true
                        )
                        HandoffCommand.TogglePlayPause -> playerController.togglePlayPause()
                        HandoffCommand.NextTrack -> playerController.next()
                        HandoffCommand.PreviousTrack -> playerController.previous()
                        is HandoffCommand.Seek -> playerController.seekTo((cmd.seconds * 1000.0).toLong())
                        is HandoffCommand.SetVolume -> playerController.setVolume(cmd.volume)
                    }
                }
                statusProvider()
            }
        }

        lanWebRemoteServer = LanWebRemoteServer(
            snapshotProvider = {
                val st = playerController.state.value
                val cur = st.currentTrack
                WebRemotePlaybackSnapshot(
                    title = cur?.title ?: "未在播放",
                    artist = cur?.artist.orEmpty(),
                    album = cur?.album.orEmpty(),
                    artworkUrl = cur?.artworkUrl,
                    positionSeconds = st.positionMs / 1000.0,
                    durationSeconds = st.durationMs / 1000.0,
                    isPlaying = st.isPlaying,
                    volume = playerController.currentVolume,
                    playMode = st.playMode.name
                )
            },
            lyricProvider = {
                val st = playerController.state.value
                val cur = st.currentTrack
                val base = cur?.let { lyricOverrideStore.resolveDocument(it.stableKey, st.lyrics) } ?: st.lyrics
                if (cur != null && base != null) {
                    lyricSyncOffsetStore.applyOffset(base, cur.stableKey)
                } else {
                    base
                }
            },
            onAction = { action ->
                withContext(Dispatchers.Main) {
                    when (action) {
                        WebRemoteAction.TogglePlayPause -> playerController.togglePlayPause()
                        WebRemoteAction.Next -> playerController.next()
                        WebRemoteAction.Previous -> playerController.previous()
                        is WebRemoteAction.Seek -> playerController.seekTo((action.seconds * 1000.0).toLong())
                        is WebRemoteAction.SetVolume -> playerController.setVolume(action.volume)
                    }
                }
            }
        )

        audioDeviceAutoSwitchHelper.startMonitoring()

        shakeToSkipManager = ShakeToSkipManager(this) {
            playerController.next()
        }
        appScope.launch {
            repository.loadAllEnabled()
        }
    }

    companion object {
        /**
         * Validates external plugin/subscription import URLs from Intents / deep links / NFC:
         * requires `https://`, forbids embedded credentials, and rejects loopback/private/LAN/internal hosts.
         */
        fun validateExternalPluginImportUrl(rawUrl: String): String? {
            val trimmed = rawUrl.trim()
            val parsed = trimmed.toHttpUrlOrNull() ?: return null
            if (!parsed.scheme.equals("https", ignoreCase = true)) return null
            if (parsed.username.isNotEmpty() || parsed.password.isNotEmpty()) return null
            if (OkHttpBridgeClient.isBlockedPrivateHost(parsed.host)) return null
            return parsed.toString()
        }
    }
}
