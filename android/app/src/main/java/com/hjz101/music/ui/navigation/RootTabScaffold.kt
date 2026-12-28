package com.hjz101.music.ui.navigation

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AirplanemodeActive
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.MusicApplication
import com.hjz101.music.account.PlatformAccountHubSheet
import com.hjz101.music.account.PlaylistImportSheet
import com.hjz101.music.audiocraft.ClipExportSheet
import com.hjz101.music.audiocraft.KaraokeSingAlongSheet
import com.hjz101.music.audiocraft.LocalScraperAndCueSheet
import com.hjz101.music.audiocraft.LosslessSpectrogramSheet
import com.hjz101.music.audiocraft.SongRecognitionSheet
import com.hjz101.music.audiophile.HiResAndDsdInspectorSheet
import com.hjz101.music.audiophile.HiResAudioInspection
import com.hjz101.music.audiophile.HiResFormatInspector
import com.hjz101.music.audiophile.StemsBackendMode
import com.hjz101.music.audiophile.StemsMixerLabSheet
import com.hjz101.music.cast.DlnaCastSheet
import com.hjz101.music.curation.BundleTrackItem
import com.hjz101.music.curation.CarDapBundleExportSheet
import com.hjz101.music.curation.LibraryDeduplicatorSheet
import com.hjz101.music.curation.LocalLibraryAutoPipelineSheet
import com.hjz101.music.curation.SmartRulePlaylistsSheet
import com.hjz101.music.curation.SmartRuleTrackContext
import com.hjz101.music.curation.StorageHealthCleanerSheet
import com.hjz101.music.curation.TrackCreditsCommentsMvSheet
import com.hjz101.music.dsp.BatchLufsScannerSheet
import com.hjz101.music.dsp.BatchScanItem
import com.hjz101.music.dsp.ConvolverAndHeadTrackingSheet
import com.hjz101.music.dsp.DeviceAudioProfilesSheet
import com.hjz101.music.dsp.ParametricEqAndSpatialSheet
import com.hjz101.music.dsp.PitchAndAbRepeatSheet
import com.hjz101.music.hardware.AmbientSoundMixerSheet
import com.hjz101.music.hardware.BeatHapticsSheet
import com.hjz101.music.hardware.BedsideVinylClockSheet
import com.hjz101.music.hardware.CustomPlayerGesturesSheet
import com.hjz101.music.hardware.MusicAlarmAndSleepSheet
import com.hjz101.music.hardware.NfcVinylAndUrlSchemeSheet
import com.hjz101.music.hardware.NfcVinylKind
import com.hjz101.music.hardware.PluginStudioSheet
import com.hjz101.music.hardware.XinranUrlRoute
import com.hjz101.music.lyrics.FloatingLyricsControlsSheet
import com.hjz101.music.lyrics.LyricPhoneticSettingsSheet
import com.hjz101.music.lyrics.LyricTimelineEditorSheet
import com.hjz101.music.lyrics.SpeechToLyricsSheet
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.podcast.PodcastRadioService
import com.hjz101.music.podcast.PodcastRadioSheet
import com.hjz101.music.remote.NetworkProxyRoutingSheet
import com.hjz101.music.remote.OpenListAndSmbBrowserSheet
import com.hjz101.music.remote.RemoteOfflineSyncActionType
import com.hjz101.music.remote.RemoteOfflineSyncFlushSummary
import com.hjz101.music.remote.RemoteOfflineSyncQueueStore
import com.hjz101.music.remote.RemoteTranscodeAndSyncSheet
import com.hjz101.music.scrobble.ScrobbleSettingsSheet
import com.hjz101.music.smartplay.AudiobookPodcastProSheet
import com.hjz101.music.smartplay.AutoQueueRadioSheet
import com.hjz101.music.smartplay.ShowPlaybackProfile
import com.hjz101.music.smartplay.SmartDjCrossfadeSheet
import com.hjz101.music.sync.EncryptedBackupSheet
import com.hjz101.music.sync.IncrementalCloudSyncSheet
import com.hjz101.music.sync.LanDeviceHandoffSheet
import com.hjz101.music.sync.LanWebRemoteSheet
import com.hjz101.music.syncroom.SyncRoomSheet
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.components.LocalHazeState
import com.hjz101.music.ui.extras.ListeningWrappedStoryDialog
import com.hjz101.music.ui.extras.LyricSourcePickerSheet
import com.hjz101.music.ui.extras.MiniPlayerStyle
import com.hjz101.music.ui.extras.PluginSubscriptionHubSheet
import com.hjz101.music.ui.extras.SmartPromptPlaylistSheet
import com.hjz101.music.ui.extras.UiLayoutCustomizationSheet
import com.hjz101.music.ui.library.ArtistAllTracksDialog
import com.hjz101.music.ui.library.ListeningRecapPosterDialog
import com.hjz101.music.ui.library.PlaylistFoldersDialog
import com.hjz101.music.ui.screens.DiscoverScreen
import com.hjz101.music.ui.screens.LibraryMaintenanceDialog
import com.hjz101.music.ui.screens.LibraryScreen
import com.hjz101.music.ui.screens.LosslessTranscodeDialog
import com.hjz101.music.ui.screens.NowPlayingSheet
import com.hjz101.music.ui.screens.PlazaScreen
import com.hjz101.music.ui.screens.RemoteLibraryDialog
import com.hjz101.music.ui.screens.SearchScreen
import com.hjz101.music.ui.screens.SettingsExtraShortcuts
import com.hjz101.music.ui.screens.SettingsScreen
import com.hjz101.music.ui.screens.SleepTimerSheetDialog
import com.hjz101.music.ui.screens.SourcesHubScreen
import com.hjz101.music.ui.screens.WiFiTransferDialog
import com.hjz101.music.ui.settings.SettingsNavigationActions
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.CustomThemeConfig
import com.hjz101.music.ui.theme.CustomThemeStudioSheet
import com.hjz101.music.ui.theme.GlobalFontAndLyricStyleSheet
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import com.hjz101.music.ui.theme.rememberArtworkPalette
import com.hjz101.music.ui.visuals.AgslShaderSettingsSheet
import com.hjz101.music.ui.visuals.NowPlayingArchitecturePickerSheet
import com.hjz101.music.ui.visuals.QuickCommandId
import com.hjz101.music.ui.visuals.QuickCommandPaletteDialog
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private data class CoarsePlaybackSnapshot(
    val queue: List<Track> = emptyList(),
    val currentIndex: Int = -1,
    val isPlaying: Boolean = false,
    val isLoading: Boolean = false,
    val durationMs: Long = 0L,
    val playMode: PlayMode = PlayMode.SEQUENTIAL,
    val preferredQuality: AudioQuality = AudioQuality.FLAC,
    val activeQuality: AudioQuality? = null,
    val qualityDetail: String? = null,
    val errorMessage: String? = null,
    val playbackChannelLabel: String = "",
    val playbackRate: Float = 1.0f,
    val pitchSemitones: Float = 0f,
    val lyrics: LyricDocument? = null,
    val sleepTimerRemainingSec: Int? = null
) {
    val currentTrack: Track? get() = queue.getOrNull(currentIndex)

    companion object {
        fun from(s: PlaybackUiState): CoarsePlaybackSnapshot = CoarsePlaybackSnapshot(
            queue = s.queue,
            currentIndex = s.currentIndex,
            isPlaying = s.isPlaying,
            isLoading = s.isLoading,
            durationMs = s.durationMs,
            playMode = s.playMode,
            preferredQuality = s.preferredQuality,
            activeQuality = s.activeQuality,
            qualityDetail = s.qualityDetail,
            errorMessage = s.errorMessage,
            playbackChannelLabel = s.playbackChannelLabel,
            playbackRate = s.playbackRate,
            pitchSemitones = s.pitchSemitones,
            lyrics = s.lyrics,
            sleepTimerRemainingSec = s.sleepTimerRemainingSec
        )
    }
}

@Composable
private fun LivePlaybackHost(
    playerController: MusicPlayerController,
    content: @Composable (PlaybackUiState) -> Unit
) {
    val liveState by playerController.state.collectAsState()
    content(liveState)
}

private enum class RootTab(val index: Int, val label: String, val icon: ImageVector) {
    DISCOVER(0, "发现", Icons.Default.Explore),
    PLAZA(1, "广场", Icons.Default.AutoAwesome),
    SOURCES(2, "音源", Icons.Default.GraphicEq),
    ME(3, "我的", Icons.Default.LibraryMusic)
}

private enum class ActiveToolSheet {
    // Audio DSP, SmartPlay & Audiophile
    PARAMETRIC_EQ,
    CONVOLVER_SPATIAL,
    BATCH_LUFS,
    DEVICE_AUDIO_PROFILES,
    PITCH_AB_REPEAT,
    SMART_DJ_CROSSFADE,
    AUTO_QUEUE_RADIO,
    AUDIOBOOK_PODCAST_PRO,
    DSD_HIRES_LAB,
    AI_STEMS_MIXER,
    LOSSLESS_TRANSCODE,

    // Sources & Remote
    PLATFORM_ACCOUNTS,
    PLAYLIST_IMPORT,
    REMOTE_LIBRARY,
    OPENLIST_SMB,
    REMOTE_TRANSCODE_SYNC,
    NETWORK_PROXY,
    PLUGIN_STUDIO,

    // Appearance & Lyrics
    CUSTOM_THEME_STUDIO,
    FONT_AND_LYRIC_STYLE,
    NOW_PLAYING_ARCHITECTURE,
    AGSL_SHADER_STAGE,
    FLOATING_LYRICS,
    LYRIC_PHONETICS,
    LYRIC_TIMELINE_EDITOR,
    SPEECH_TO_LYRICS,

    // Library & Backup
    PLAYLIST_FOLDERS,
    LISTENING_RECAP_POSTER,
    LIBRARY_DEDUPLICATOR,
    SMART_RULE_PLAYLISTS,
    STORAGE_HEALTH_CLEANER,
    CAR_DAP_EXPORT,
    LOCAL_AUTO_PIPELINE,
    ENCRYPTED_BACKUP,
    CLOUD_SYNC,
    WIFI_TRANSFER,
    LIBRARY_MAINTENANCE,

    // Hardware & Tools
    LAN_HANDOFF,
    LAN_WEB_REMOTE,
    BEAT_HAPTICS,
    AMBIENT_MIXER,
    MUSIC_ALARM_SLEEP,
    BEDSIDE_VINYL_CLOCK,
    NFC_URL_AUTOMATION,
    CUSTOM_GESTURES,
    TRACK_CREDITS_SOCIAL,
    SLEEP_TIMER,

    // Wave 3: Full iOS Parity Modules
    SCROBBLE,
    SYNC_ROOM,
    PODCAST_RADIO,
    DLNA_CAST,
    LOSSLESS_SPECTROGRAM,
    LOCAL_SCRAPER_CUE,
    CLIP_EXPORT,
    KARAOKE_SING_ALONG,
    SONG_RECOGNITION,
    SMART_PROMPT_PLAYLIST,
    WRAPPED_STORY,
    LYRIC_SOURCE_PICKER,
    PLUGIN_SUBSCRIPTION_HUB,
    UI_LAYOUT_CUSTOMIZATION
}

@Composable
fun RootTabScaffold(
    app: MusicApplication,
    appearanceMode: AppearanceMode,
    shakeToSkipEnabled: Boolean,
    requestedTabIndex: Int?,
    onClearRequestedTab: () -> Unit,
    deepLinkEvent: XinranUrlRoute? = null,
    onClearDeepLink: () -> Unit = {},
    onAppearanceChange: (AppearanceMode) -> Unit,
    onToggleShakeToSkip: (Boolean) -> Unit,
    onPickJsPluginFile: () -> Unit,
    onRequestScanLocalMusic: () -> Unit,
    onEnterLyricsPiP: () -> Unit,
    statusBanner: String?,
    onClearBanner: () -> Unit
) {
    val repository = app.repository
    val libraryStore = app.libraryStore
    val catalogService = app.catalogService
    val playerController = app.playerController

    val playback by remember(playerController) {
        playerController.state
            .map { CoarsePlaybackSnapshot.from(it) }
            .distinctUntilChanged()
    }.collectAsState(initial = CoarsePlaybackSnapshot.from(playerController.state.value))
    val pendingPluginImport by app.pendingPluginImport.collectAsState()
    val smartDjConfig by playerController.smartDjConfig.collectAsState()
    val dsdOptions by playerController.dsdDecodeOptions.collectAsState()
    val favorites by repository.favorites.collectAsState()
    val playlists by libraryStore.playlists.collectAsState()
    val history by libraryStore.history.collectAsState()
    val cachedTracks by libraryStore.cachedTracks.collectAsState()
    val localTracks by libraryStore.localTracks.collectAsState()
    val plugins by repository.plugins.collectAsState()
    val accountSessions by app.accountStore.sessions.collectAsState()
    val remoteSources by app.remoteLibraryManager.sources.collectAsState()
    val openListConfigs by app.openListStore.configs.collectAsState()
    val smbShares by app.smbConfigStore.shares.collectAsState()
    val customTheme by app.customThemeStore.themeConfig.collectAsState()
    val experience by app.customThemeStore.experience.collectAsState()
    val dspConfig by app.xinranAudioProcessor.config.collectAsState()
    val lufsScanProgress by app.batchLoudnessScanner.progress.collectAsState()
    val activeAudioRoute by app.audioDeviceAutoSwitchHelper.activeRoute.collectAsState()
    val autoQueuePrefs by app.autoQueueRadioStore.prefs.collectAsState()
    val uiLayoutPrefs by app.uiLayoutCustomizationStore.preferences.collectAsState()
    val pluginHubState by app.pluginSubscriptionHubStore.state.collectAsState()

    val favoriteKeys = remember(favorites) { favorites.map { it.stableKey }.toSet() }
    val cachedKeys = remember(cachedTracks) { cachedTracks.map { it.track.stableKey }.toSet() }
    val scope = rememberCoroutineScope()
    val hazeState = remember { HazeState() }

    val remoteSyncQueueStore = remember(app.storageRootDir) {
        RemoteOfflineSyncQueueStore(app.storageRootDir)
    }

    var selectedTab by remember {
        mutableIntStateOf(app.uiLayoutCustomizationStore.preferences.value.defaultStartupTab)
    }
    var showNowPlaying by remember { mutableStateOf(false) }
    var showSearchOverlay by remember { mutableStateOf(false) }
    var showSettingsOverlay by remember { mutableStateOf(false) }
    var showCommandPalette by remember { mutableStateOf(false) }
    var showUrlImportDialog by remember { mutableStateOf(false) }
    var pluginUrlInput by remember { mutableStateOf("") }
    var activeToolSheet by remember { mutableStateOf<ActiveToolSheet?>(null) }

    // Artist All-Tracks Dialog state
    var inspectingArtist by remember { mutableStateOf<String?>(null) }
    var inspectingArtistTracks by remember { mutableStateOf<List<Track>>(emptyList()) }

    // Search state
    var searchQuery by remember { mutableStateOf("") }
    var searchResults by remember { mutableStateOf<List<Track>>(emptyList()) }
    var isSearching by remember { mutableStateOf(false) }
    var localNotice by remember { mutableStateOf<String?>(null) }

    // DSD / Stems local UI states (smartDjConfig & dsdOptions live on playerController)
    var inspectedHiRes by remember { mutableStateOf<HiResAudioInspection?>(null) }
    var stemsBackendMode by remember { mutableStateOf(StemsBackendMode.INSTANT_ON_DEVICE_DSP) }
    var stemsProgress by remember { mutableFloatStateOf(0f) }
    var isSeparatingStems by remember { mutableStateOf(false) }
    var demucsServerUrl by remember { mutableStateOf("http://127.0.0.1:8765") }
    var demucsStatusText by remember { mutableStateOf<String?>(null) }

    val libraryPool = remember(favorites, history, localTracks, cachedTracks, playlists) {
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in favorites + cachedTracks.map { it.track } + localTracks + history.map { it.track } + playlists.flatMap { it.tracks }) {
                if (seen.add(t.stableKey)) add(t)
            }
        }
    }

    fun openArtist(artistName: String) {
        val clean = artistName.trim()
        if (clean.isEmpty()) return
        inspectingArtist = clean
        val localMatches = libraryPool.filter { it.artist.contains(clean, ignoreCase = true) }
        inspectingArtistTracks = localMatches
        if (!experience.pureOfflineMode) {
            scope.launch {
                val merged = catalogService.fetchArtistTracks(
                    artistName = clean,
                    platformCode = null,
                    localPool = localMatches
                )
                if (inspectingArtist == clean && merged.isNotEmpty()) {
                    inspectingArtistTracks = merged
                }
            }
        }
    }

    fun triggerSearch(overrideQuery: String? = null) {
        val q = (overrideQuery ?: searchQuery).trim()
        if (q.isEmpty()) return
        searchQuery = q
        scope.launch {
            isSearching = true
            localNotice = null
            val localMatches = libraryPool.filter {
                it.title.contains(q, ignoreCase = true) ||
                    it.artist.contains(q, ignoreCase = true) ||
                    (it.album?.contains(q, ignoreCase = true) == true)
            }
            val remoteMatches = if (experience.pureOfflineMode) {
                emptyList()
            } else {
                catalogService.searchAll(q)
            }
            val seen = LinkedHashSet<String>()
            searchResults = buildList {
                for (t in remoteMatches + localMatches) {
                    if (seen.add(t.stableKey)) add(t)
                }
            }
            if (searchResults.isEmpty()) {
                localNotice = when {
                    experience.pureOfflineMode -> "纯离线模式：本地与缓存曲库未找到「$q」"
                    plugins.isEmpty() -> "未找到相关歌曲，可在「音源」导入插件扩展曲库"
                    !repository.hasSearchCapablePlugin() -> "当前仅安装了播放解析源，可在「音源」导入 MusicFree 搜索插件"
                    else -> "未找到相关歌曲"
                }
            }
            isSearching = false
        }
    }

    fun importPluginFromUrl(url: String) {
        val clean = url.trim()
        if (clean.isEmpty()) return
        scope.launch {
            localNotice = "正在拉取插件或订阅链接..."
            runCatching { repository.importFromUrlOrSubscription(clean) }
                .onSuccess { list ->
                    localNotice = if (list.size == 1) {
                        "已导入音源：${list.first().name}"
                    } else {
                        "已从订阅批量导入 ${list.size} 个音源插件"
                    }
                }
                .onFailure {
                    localNotice = "导入失败：${LogRedactor.redact(it.message ?: "未知错误")}"
                }
        }
    }

    fun setPureOfflineMode(enabled: Boolean) {
        app.customThemeStore.updateExperience(experience.copy(pureOfflineMode = enabled))
        localNotice = if (enabled) "已开启纯离线模式（零网络请求）" else "已退出纯离线模式"
    }

    fun handleQuickCommand(commandId: QuickCommandId) {
        showCommandPalette = false
        when (commandId) {
            QuickCommandId.PARAMETRIC_EQ -> activeToolSheet = ActiveToolSheet.PARAMETRIC_EQ
            QuickCommandId.BATCH_LUFS -> activeToolSheet = ActiveToolSheet.BATCH_LUFS
            QuickCommandId.DEVICE_AUDIO_PROFILES -> activeToolSheet = ActiveToolSheet.DEVICE_AUDIO_PROFILES
            QuickCommandId.CONVOLVER_SPATIAL -> activeToolSheet = ActiveToolSheet.CONVOLVER_SPATIAL
            QuickCommandId.DSD_HIRES_LAB -> activeToolSheet = ActiveToolSheet.DSD_HIRES_LAB
            QuickCommandId.AI_STEMS_MIXER -> activeToolSheet = ActiveToolSheet.AI_STEMS_MIXER
            QuickCommandId.SMART_DJ_CROSSFADE -> activeToolSheet = ActiveToolSheet.SMART_DJ_CROSSFADE
            QuickCommandId.AUTO_QUEUE_RADIO -> activeToolSheet = ActiveToolSheet.AUTO_QUEUE_RADIO
            QuickCommandId.PITCH_AB_REPEAT -> activeToolSheet = ActiveToolSheet.PITCH_AB_REPEAT
            QuickCommandId.AUDIOBOOK_PODCAST_PRO -> activeToolSheet = ActiveToolSheet.AUDIOBOOK_PODCAST_PRO
            QuickCommandId.CUSTOM_THEME_STUDIO -> activeToolSheet = ActiveToolSheet.CUSTOM_THEME_STUDIO
            QuickCommandId.NOW_PLAYING_ARCHITECTURE -> activeToolSheet = ActiveToolSheet.NOW_PLAYING_ARCHITECTURE
            QuickCommandId.AGSL_SHADER_STAGE -> activeToolSheet = ActiveToolSheet.AGSL_SHADER_STAGE
            QuickCommandId.FONT_AND_LYRIC_STYLE -> activeToolSheet = ActiveToolSheet.FONT_AND_LYRIC_STYLE
            QuickCommandId.LYRIC_PHONETICS -> activeToolSheet = ActiveToolSheet.LYRIC_PHONETICS
            QuickCommandId.SPEECH_TO_LYRICS -> activeToolSheet = ActiveToolSheet.SPEECH_TO_LYRICS
            QuickCommandId.PLATFORM_ACCOUNTS -> activeToolSheet = ActiveToolSheet.PLATFORM_ACCOUNTS
            QuickCommandId.ADD_REMOTE_SOURCE -> activeToolSheet = ActiveToolSheet.REMOTE_LIBRARY
            QuickCommandId.PLUGIN_SUBSCRIPTION_HUB -> activeToolSheet = ActiveToolSheet.PLUGIN_SUBSCRIPTION_HUB
            QuickCommandId.WIFI_TRANSFER -> activeToolSheet = ActiveToolSheet.WIFI_TRANSFER
            QuickCommandId.INCREMENTAL_CLOUD_SYNC -> activeToolSheet = ActiveToolSheet.CLOUD_SYNC
            QuickCommandId.LAN_HANDOFF -> activeToolSheet = ActiveToolSheet.LAN_HANDOFF
            QuickCommandId.WEB_REMOTE_CONTROL -> activeToolSheet = ActiveToolSheet.LAN_WEB_REMOTE
            QuickCommandId.SLEEP_TIMER -> activeToolSheet = ActiveToolSheet.SLEEP_TIMER
            QuickCommandId.MUSIC_ALARM -> activeToolSheet = ActiveToolSheet.MUSIC_ALARM_SLEEP
            QuickCommandId.BEDSIDE_VINYL_CLOCK -> activeToolSheet = ActiveToolSheet.BEDSIDE_VINYL_CLOCK
            QuickCommandId.PLAYLIST_FOLDERS -> activeToolSheet = ActiveToolSheet.PLAYLIST_FOLDERS
            QuickCommandId.STORAGE_CLEANER -> activeToolSheet = ActiveToolSheet.STORAGE_HEALTH_CLEANER
            QuickCommandId.LISTENING_HEATMAP_RECAP -> activeToolSheet = ActiveToolSheet.LISTENING_RECAP_POSTER
            QuickCommandId.TOGGLE_OFFLINE_MODE -> setPureOfflineMode(!experience.pureOfflineMode)
            QuickCommandId.LOSSLESS_SPECTROGRAM -> activeToolSheet = ActiveToolSheet.LOSSLESS_SPECTROGRAM
            QuickCommandId.KARAOKE_SING_ALONG -> activeToolSheet = ActiveToolSheet.KARAOKE_SING_ALONG
            QuickCommandId.AUDIO_CLIP_EXPORT -> activeToolSheet = ActiveToolSheet.CLIP_EXPORT
            QuickCommandId.SONG_RECOGNITION -> activeToolSheet = ActiveToolSheet.SONG_RECOGNITION
            QuickCommandId.LOCAL_SCRAPER_CUE -> activeToolSheet = ActiveToolSheet.LOCAL_SCRAPER_CUE
            QuickCommandId.SMART_PROMPT_PLAYLIST -> activeToolSheet = ActiveToolSheet.SMART_PROMPT_PLAYLIST
            QuickCommandId.WRAPPED_STORY -> activeToolSheet = ActiveToolSheet.WRAPPED_STORY
            QuickCommandId.LYRIC_SOURCE_PICKER -> activeToolSheet = ActiveToolSheet.LYRIC_SOURCE_PICKER
            QuickCommandId.UI_LAYOUT_CUSTOMIZATION -> activeToolSheet = ActiveToolSheet.UI_LAYOUT_CUSTOMIZATION
            QuickCommandId.SCROBBLE_SETTINGS -> activeToolSheet = ActiveToolSheet.SCROBBLE
            QuickCommandId.SYNC_ROOM -> activeToolSheet = ActiveToolSheet.SYNC_ROOM
            QuickCommandId.PODCAST_RADIO -> activeToolSheet = ActiveToolSheet.PODCAST_RADIO
            QuickCommandId.DLNA_CAST -> activeToolSheet = ActiveToolSheet.DLNA_CAST
        }
    }

    fun handleUrlRoute(route: XinranUrlRoute) {
        when (route) {
            is XinranUrlRoute.PlayUrl -> {
                playerController.playDirectStreamUrl(
                    url = route.url,
                    title = route.title ?: "外部链接",
                    artist = route.artist ?: "外部直链"
                )
                localNotice = "正在播放外部链接：${route.title ?: "直链音频"}"
            }
            is XinranUrlRoute.PlayTrack -> {
                val match = libraryPool.firstOrNull {
                    it.id == route.trackId && it.sourceId == route.sourceId
                } ?: libraryPool.firstOrNull { it.id == route.trackId }
                if (match != null) {
                    playerController.playTracks(listOf(match), 0)
                    localNotice = "正在播放：${match.title}"
                } else {
                    localNotice = "本地曲库未找到曲目 ${route.trackId}"
                }
            }
            is XinranUrlRoute.Search -> {
                showSettingsOverlay = false
                showSearchOverlay = true
                searchQuery = route.query
                triggerSearch(route.query)
            }
            is XinranUrlRoute.OpenPlaylist -> {
                val pl = playlists.firstOrNull { it.id == route.playlistId }
                if (pl != null && pl.tracks.isNotEmpty()) {
                    playerController.playTracks(pl.tracks, 0)
                    localNotice = "已打开歌单「${pl.name}」"
                } else {
                    selectedTab = RootTab.ME.index
                    localNotice = "未找到歌单 ID：${route.playlistId}"
                }
            }
            is XinranUrlRoute.ImportPlaylist -> {
                activeToolSheet = ActiveToolSheet.PLAYLIST_IMPORT
                localNotice = "已打开歌单导入：${route.url}"
            }
            is XinranUrlRoute.ImportPlugin -> {
                scope.launch {
                    val accepted = app.requestPluginImportConfirmation(route.url, sourceLabel = "深链路由")
                    if (!accepted) {
                        localNotice = "已拦截不安全的插件链接：仅允许公网 HTTPS 地址"
                    }
                }
            }
            is XinranUrlRoute.ImportTheme -> {
                val imported = app.customThemeStore.importShareCode(route.shareCode)
                localNotice = if (imported != null) {
                    "已应用自定义主题「${imported.name}」"
                } else {
                    "主题分享码无效或已损坏"
                }
            }
            is XinranUrlRoute.Handoff -> {
                activeToolSheet = ActiveToolSheet.LAN_HANDOFF
                localNotice = "准备接力到 ${route.host}:${route.port}"
            }
            is XinranUrlRoute.NfcVinyl -> {
                val payload = route.payload
                when (payload.kind) {
                    NfcVinylKind.TRACK -> {
                        val match = libraryPool.firstOrNull {
                            it.id == payload.id && (payload.sourceId == null || it.sourceId == payload.sourceId)
                        } ?: libraryPool.firstOrNull { it.id == payload.id }
                        if (match != null) {
                            playerController.playTracks(listOf(match), 0)
                            localNotice = "NFC 黑胶触发播放：${match.title}"
                        } else if (!payload.title.isNullOrBlank()) {
                            showSearchOverlay = true
                            triggerSearch(payload.title)
                        } else {
                            localNotice = "未找到 NFC 标签关联的曲目"
                        }
                    }
                    NfcVinylKind.PLAYLIST -> {
                        val pl = playlists.firstOrNull { it.id == payload.id }
                        if (pl != null && pl.tracks.isNotEmpty()) {
                            playerController.playTracks(pl.tracks, 0)
                            localNotice = "NFC 黑胶触发歌单：${pl.name}"
                        } else {
                            selectedTab = RootTab.ME.index
                            localNotice = "未找到 NFC 关联歌单"
                        }
                    }
                }
            }
            is XinranUrlRoute.OpenCommand -> {
                val matched = QuickCommandId.entries.firstOrNull {
                    it.name.equals(route.commandId, ignoreCase = true)
                }
                if (matched != null) {
                    handleQuickCommand(matched)
                } else {
                    showCommandPalette = true
                }
            }
        }
    }

    // Handle Android Shortcuts / MainActivity requestedTabIndex cleanly
    LaunchedEffect(requestedTabIndex) {
        when (requestedTabIndex) {
            null -> Unit
            2 -> {
                showSettingsOverlay = false
                showSearchOverlay = true
                onClearRequestedTab()
            }
            1 -> {
                selectedTab = RootTab.DISCOVER.index
                onClearRequestedTab()
            }
            in 0..3 -> {
                selectedTab = requestedTabIndex
                onClearRequestedTab()
            }
            else -> onClearRequestedTab()
        }
    }

    // Observe deep-link events from MainActivity / MusicApplication
    LaunchedEffect(deepLinkEvent) {
        val route = deepLinkEvent ?: return@LaunchedEffect
        handleUrlRoute(route)
        onClearDeepLink()
    }

    val effectiveNotice = statusBanner ?: localNotice ?: playback.errorMessage
    val hasMiniPlayer = playback.currentTrack != null
    val contentBottomPadding = if (hasMiniPlayer) 186.dp else 112.dp

    val settingsActions = remember(experience, playback.preferredQuality) {
        SettingsNavigationActions(
            onOpenQuickCommandPalette = { showCommandPalette = true },
            // Category 1: Audio & Acoustic Lab
            onOpenParametricEq = { activeToolSheet = ActiveToolSheet.PARAMETRIC_EQ },
            onCyclePreferredQuality = {
                val qualities = AudioQuality.entries
                val nextIdx = (qualities.indexOf(playback.preferredQuality) + 1) % qualities.size
                val next = qualities[nextIdx]
                playerController.setPreferredQuality(next)
                localNotice = "默认在线音质已切换为 ${next.displayName}"
            },
            onToggleMultiAppAudio = { enabled ->
                app.customThemeStore.updateExperience(experience.copy(allowMultiAppAudio = enabled))
                playerController.setAllowMultiAppAudio(enabled)
            },
            onToggleCacheWhileListening = { enabled ->
                app.customThemeStore.updateExperience(experience.copy(cacheWhileListening = enabled))
                playerController.setCacheWhileListening(enabled)
            },
            onToggleGaplessPlayback = { enabled ->
                localNotice = if (enabled) "已保持无缝播放引擎开启" else "无缝播放已切换"
            },
            onOpenLufsScanner = { activeToolSheet = ActiveToolSheet.BATCH_LUFS },
            onOpenDeviceAudioProfiles = { activeToolSheet = ActiveToolSheet.DEVICE_AUDIO_PROFILES },
            onOpenPitchAbRepeat = { activeToolSheet = ActiveToolSheet.PITCH_AB_REPEAT },
            onOpenConvolverSpatial = { activeToolSheet = ActiveToolSheet.CONVOLVER_SPATIAL },
            onOpenSmartDjCrossfade = { activeToolSheet = ActiveToolSheet.SMART_DJ_CROSSFADE },
            onOpenDsdHiResLab = { activeToolSheet = ActiveToolSheet.DSD_HIRES_LAB },
            onOpenAiStemsMixer = { activeToolSheet = ActiveToolSheet.AI_STEMS_MIXER },
            onOpenAudiobookPodcastPro = { activeToolSheet = ActiveToolSheet.AUDIOBOOK_PODCAST_PRO },
            onOpenLosslessTranscode = { activeToolSheet = ActiveToolSheet.LOSSLESS_TRANSCODE },
            onOpenLosslessSpectrogram = { activeToolSheet = ActiveToolSheet.LOSSLESS_SPECTROGRAM },
            onOpenKaraokeSingAlong = { activeToolSheet = ActiveToolSheet.KARAOKE_SING_ALONG },
            onOpenClipExport = { activeToolSheet = ActiveToolSheet.CLIP_EXPORT },
            // Category 2: Sources & Cloud Storage
            onOpenPlatformAccounts = { activeToolSheet = ActiveToolSheet.PLATFORM_ACCOUNTS },
            onOpenPluginSubscriptionHub = { activeToolSheet = ActiveToolSheet.PLUGIN_SUBSCRIPTION_HUB },
            onOpenPluginStudio = { activeToolSheet = ActiveToolSheet.PLUGIN_STUDIO },
            onImportPluginFile = onPickJsPluginFile,
            onImportPluginUrl = { showUrlImportDialog = true },
            onOpenRemoteLibrary = { activeToolSheet = ActiveToolSheet.REMOTE_LIBRARY },
            onOpenPodcastRadio = { activeToolSheet = ActiveToolSheet.PODCAST_RADIO },
            onOpenWiFiTransfer = { activeToolSheet = ActiveToolSheet.WIFI_TRANSFER },
            // Category 3: Appearance & Lyrics
            onAppearanceModeChange = onAppearanceChange,
            onOpenCustomThemeStudio = { activeToolSheet = ActiveToolSheet.CUSTOM_THEME_STUDIO },
            onOpenNowPlayingArchitecture = { activeToolSheet = ActiveToolSheet.NOW_PLAYING_ARCHITECTURE },
            onOpenAgslShaderStage = { activeToolSheet = ActiveToolSheet.AGSL_SHADER_STAGE },
            onOpenFontAndLyricStyle = { activeToolSheet = ActiveToolSheet.FONT_AND_LYRIC_STYLE },
            onOpenUiLayoutCustomization = { activeToolSheet = ActiveToolSheet.UI_LAYOUT_CUSTOMIZATION },
            onOpenLyricSourcePicker = { activeToolSheet = ActiveToolSheet.LYRIC_SOURCE_PICKER },
            onOpenLyricPhonetics = { activeToolSheet = ActiveToolSheet.LYRIC_PHONETICS },
            onOpenSpeechToLyrics = { activeToolSheet = ActiveToolSheet.SPEECH_TO_LYRICS },
            onOpenCreativeVisualHub = {
                showSettingsOverlay = false
                selectedTab = RootTab.PLAZA.index
            },
            // Category 4: Library & Backup
            onOpenStorageCleaner = { activeToolSheet = ActiveToolSheet.STORAGE_HEALTH_CLEANER },
            onOpenIncrementalCloudSync = { activeToolSheet = ActiveToolSheet.CLOUD_SYNC },
            onOpenEncryptedBackup = { activeToolSheet = ActiveToolSheet.ENCRYPTED_BACKUP },
            onOpenLibraryMaintenance = { activeToolSheet = ActiveToolSheet.LIBRARY_MAINTENANCE },
            onOpenPlaylistFolders = { activeToolSheet = ActiveToolSheet.PLAYLIST_FOLDERS },
            onOpenSmartPlaylists = { activeToolSheet = ActiveToolSheet.SMART_RULE_PLAYLISTS },
            onOpenSmartPromptPlaylist = { activeToolSheet = ActiveToolSheet.SMART_PROMPT_PLAYLIST },
            onOpenListeningHeatmap = { activeToolSheet = ActiveToolSheet.LISTENING_RECAP_POSTER },
            onOpenWrappedStory = { activeToolSheet = ActiveToolSheet.WRAPPED_STORY },
            onOpenLocalScraperAndCue = { activeToolSheet = ActiveToolSheet.LOCAL_SCRAPER_CUE },
            onOpenScrobble = { activeToolSheet = ActiveToolSheet.SCROBBLE },
            // Category 5: Hardware & Lab Tools
            onOpenSleepTimer = { activeToolSheet = ActiveToolSheet.SLEEP_TIMER },
            onOpenBedsideVinylClock = { activeToolSheet = ActiveToolSheet.BEDSIDE_VINYL_CLOCK },
            onOpenLanHandoff = { activeToolSheet = ActiveToolSheet.LAN_HANDOFF },
            onOpenWebRemote = { activeToolSheet = ActiveToolSheet.LAN_WEB_REMOTE },
            onOpenDlnaCast = { activeToolSheet = ActiveToolSheet.DLNA_CAST },
            onOpenSyncRoom = { activeToolSheet = ActiveToolSheet.SYNC_ROOM },
            onOpenSongRecognition = { activeToolSheet = ActiveToolSheet.SONG_RECOGNITION },
            onOpenAmbientMixer = { activeToolSheet = ActiveToolSheet.AMBIENT_MIXER },
            onOpenMusicAlarm = { activeToolSheet = ActiveToolSheet.MUSIC_ALARM_SLEEP },
            onOpenAutoQueueRadio = { activeToolSheet = ActiveToolSheet.AUTO_QUEUE_RADIO },
            onToggleShakeToSkip = onToggleShakeToSkip,
            onTogglePureOfflineMode = { enabled -> setPureOfflineMode(enabled) }
        )
    }

    val settingsExtraShortcuts = remember {
        SettingsExtraShortcuts(
            onOpenFloatingLyrics = { activeToolSheet = ActiveToolSheet.FLOATING_LYRICS },
            onOpenLyricTimelineEditor = { activeToolSheet = ActiveToolSheet.LYRIC_TIMELINE_EDITOR },
            onOpenOpenListSmb = { activeToolSheet = ActiveToolSheet.OPENLIST_SMB },
            onOpenProxyRouting = { activeToolSheet = ActiveToolSheet.NETWORK_PROXY },
            onOpenRemoteTranscodeSync = { activeToolSheet = ActiveToolSheet.REMOTE_TRANSCODE_SYNC },
            onOpenBeatHaptics = { activeToolSheet = ActiveToolSheet.BEAT_HAPTICS },
            onOpenNfcUrlAutomation = { activeToolSheet = ActiveToolSheet.NFC_URL_AUTOMATION },
            onOpenCustomGestures = { activeToolSheet = ActiveToolSheet.CUSTOM_GESTURES },
            onOpenDeduplicator = { activeToolSheet = ActiveToolSheet.LIBRARY_DEDUPLICATOR },
            onOpenCarDapExport = { activeToolSheet = ActiveToolSheet.CAR_DAP_EXPORT },
            onOpenLocalAutoPipeline = { activeToolSheet = ActiveToolSheet.LOCAL_AUTO_PIPELINE },
            onOpenTrackCredits = { activeToolSheet = ActiveToolSheet.TRACK_CREDITS_SOCIAL },
            onOpenPitchAbRepeat = { activeToolSheet = ActiveToolSheet.PITCH_AB_REPEAT },
            onOpenPlaylistImport = { activeToolSheet = ActiveToolSheet.PLAYLIST_IMPORT }
        )
    }

    CompositionLocalProvider(LocalHazeState provides hazeState) {
        Box(modifier = Modifier.fillMaxSize()) {
            PastelMeshBackground(
                modifier = Modifier
                    .fillMaxSize()
                    .hazeSource(state = hazeState)
            ) {
                when (selectedTab) {
                    RootTab.DISCOVER.index -> DiscoverScreen(
                        catalogService = catalogService,
                        libraryPool = libraryPool,
                        favorites = favorites,
                        cachedTracks = cachedTracks,
                        localTracks = localTracks,
                        history = history,
                        accountSessions = accountSessions,
                        pureOfflineMode = experience.pureOfflineMode,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onOpenSearch = { showSearchOverlay = true },
                        onOpenCommandPalette = { showCommandPalette = true },
                        onOpenPlatformAccounts = { activeToolSheet = ActiveToolSheet.PLATFORM_ACCOUNTS },
                        onOpenArtist = { artist -> openArtist(artist) },
                        onDisablePureOffline = { setPureOfflineMode(false) },
                        onNotify = { msg -> localNotice = msg },
                        discoverSections = uiLayoutPrefs.discoverSections,
                        onOpenSongRecognition = { activeToolSheet = ActiveToolSheet.SONG_RECOGNITION }
                    )

                    RootTab.PLAZA.index -> PlazaScreen(
                        catalogService = catalogService,
                        libraryPool = libraryPool,
                        favorites = favorites,
                        playlists = playlists,
                        history = history,
                        cachedTracks = cachedTracks,
                        localTracks = localTracks,
                        pureOfflineMode = experience.pureOfflineMode,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onOpenCommandPalette = { showCommandPalette = true },
                        onOpenAudiobookPodcast = { activeToolSheet = ActiveToolSheet.AUDIOBOOK_PODCAST_PRO },
                        onOpenAutoQueueRadio = { activeToolSheet = ActiveToolSheet.AUTO_QUEUE_RADIO },
                        onOpenAgslShader = { activeToolSheet = ActiveToolSheet.AGSL_SHADER_STAGE },
                        onOpenTrackCredits = { activeToolSheet = ActiveToolSheet.TRACK_CREDITS_SOCIAL },
                        onOpenPodcastRadio = { activeToolSheet = ActiveToolSheet.PODCAST_RADIO },
                        onOpenSongRecognition = { activeToolSheet = ActiveToolSheet.SONG_RECOGNITION },
                        onOpenWrappedStory = { activeToolSheet = ActiveToolSheet.WRAPPED_STORY }
                    )

                    RootTab.SOURCES.index -> SourcesHubScreen(
                        plugins = plugins,
                        accountSessions = accountSessions,
                        remoteServerCount = remoteSources.size,
                        openListSmbCount = openListConfigs.size + smbShares.size,
                        pluginConfigDir = File(app.storageRootDir, "plugin_configs"),
                        catalogService = catalogService,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onOpenPlatformAccounts = { activeToolSheet = ActiveToolSheet.PLATFORM_ACCOUNTS },
                        onOpenPlaylistImport = { activeToolSheet = ActiveToolSheet.PLAYLIST_IMPORT },
                        onPickJsPluginFile = onPickJsPluginFile,
                        onImportPluginUrl = { url -> importPluginFromUrl(url) },
                        onDeletePlugin = { id -> scope.launch { repository.deletePlugin(id) } },
                        onOpenPluginStudio = { activeToolSheet = ActiveToolSheet.PLUGIN_STUDIO },
                        onOpenRemoteLibrary = { activeToolSheet = ActiveToolSheet.REMOTE_LIBRARY },
                        onOpenOpenListSmb = { activeToolSheet = ActiveToolSheet.OPENLIST_SMB },
                        onOpenProxyRouting = { activeToolSheet = ActiveToolSheet.NETWORK_PROXY },
                        onOpenRemoteTranscodeSync = { activeToolSheet = ActiveToolSheet.REMOTE_TRANSCODE_SYNC },
                        onOpenWiFiTransfer = { activeToolSheet = ActiveToolSheet.WIFI_TRANSFER },
                        onOpenCommandPalette = { showCommandPalette = true },
                        onNotify = { msg -> localNotice = msg },
                        subscriptionCount = pluginHubState.entries.size,
                        onOpenPluginSubscriptionHub = { activeToolSheet = ActiveToolSheet.PLUGIN_SUBSCRIPTION_HUB }
                    )

                    else -> LibraryScreen(
                        libraryStore = libraryStore,
                        favorites = favorites,
                        playlists = playlists,
                        history = history,
                        cachedTracks = cachedTracks,
                        localTracks = localTracks,
                        accountSessions = accountSessions,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onCreatePlaylist = { name ->
                            scope.launch {
                                libraryStore.createPlaylist(name)
                                localNotice = "已创建歌单「$name」"
                            }
                        },
                        onScanLocalMusic = onRequestScanLocalMusic,
                        onOpenSettings = { showSettingsOverlay = true },
                        onOpenCommandPalette = { showCommandPalette = true },
                        onOpenPlatformAccounts = { activeToolSheet = ActiveToolSheet.PLATFORM_ACCOUNTS },
                        onOpenRecapPoster = { activeToolSheet = ActiveToolSheet.LISTENING_RECAP_POSTER },
                        onOpenPlaylistFolders = { activeToolSheet = ActiveToolSheet.PLAYLIST_FOLDERS },
                        onOpenSmartPlaylists = { activeToolSheet = ActiveToolSheet.SMART_RULE_PLAYLISTS },
                        onOpenPlaylistImport = { activeToolSheet = ActiveToolSheet.PLAYLIST_IMPORT },
                        onOpenDeduplicator = { activeToolSheet = ActiveToolSheet.LIBRARY_DEDUPLICATOR },
                        onOpenStorageHealth = { activeToolSheet = ActiveToolSheet.STORAGE_HEALTH_CLEANER },
                        onOpenAutoPipeline = { activeToolSheet = ActiveToolSheet.LOCAL_AUTO_PIPELINE },
                        onOpenCarDapExport = { activeToolSheet = ActiveToolSheet.CAR_DAP_EXPORT },
                        onOpenMaintenance = { activeToolSheet = ActiveToolSheet.LIBRARY_MAINTENANCE },
                        onOpenArtist = { artist -> openArtist(artist) },
                        onOpenSmartPromptPlaylist = { activeToolSheet = ActiveToolSheet.SMART_PROMPT_PLAYLIST },
                        onOpenWrappedStory = { activeToolSheet = ActiveToolSheet.WRAPPED_STORY },
                        onOpenLocalScraperAndCue = { activeToolSheet = ActiveToolSheet.LOCAL_SCRAPER_CUE }
                    )
                }
            }

            // Pure Offline Mode slim top indicator pill (when active & no status banner overlapping)
            AnimatedVisibility(
                visible = experience.pureOfflineMode && effectiveNotice.isNullOrBlank(),
                enter = fadeIn() + slideInVertically { -it },
                exit = fadeOut() + slideOutVertically { -it },
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(top = 4.dp)
            ) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color(0xFF10B981).copy(alpha = 0.92f))
                        .clickable { setPureOfflineMode(false) }
                        .padding(horizontal = 12.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.AirplanemodeActive,
                        contentDescription = null,
                        tint = Color.White,
                        modifier = Modifier.size(13.dp)
                    )
                    Text(
                        text = "纯离线模式 · 轻点恢复联网",
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = Color.White
                    )
                }
            }

            // Floating top Liquid Glass status banner
            AnimatedVisibility(
                visible = !effectiveNotice.isNullOrBlank(),
                enter = fadeIn() + slideInVertically { -it },
                exit = fadeOut() + slideOutVertically { -it },
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 8.dp)
            ) {
                val colors = LocalXinranColors.current
                LiquidGlassCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 18.dp,
                    strong = true,
                    enableAgsl = true
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = effectiveNotice.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        IconButton(
                            onClick = {
                                localNotice = null
                                onClearBanner()
                            },
                            modifier = Modifier.size(28.dp)
                        ) {
                            Icon(
                                Icons.Default.Close,
                                contentDescription = "关闭提示",
                                tint = colors.textSecondary,
                                modifier = Modifier.size(16.dp)
                            )
                        }
                    }
                }
            }

            // Floating bottom overlay: Liquid Glass MiniPlayerBar + 4-Tab Liquid Glass Dock
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(
                        horizontal = if (uiLayoutPrefs.miniPlayerStyle == MiniPlayerStyle.DOCKED_BAR) 6.dp else 14.dp,
                        vertical = 10.dp
                    ),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                AnimatedVisibility(
                    visible = hasMiniPlayer,
                    enter = fadeIn() + slideInVertically { it / 2 },
                    exit = fadeOut() + slideOutVertically { it / 2 }
                ) {
                    LiquidMiniPlayerBar(
                        currentTrack = playback.currentTrack,
                        isPlaying = playback.isPlaying,
                        miniPlayerStyle = uiLayoutPrefs.miniPlayerStyle,
                        artworkCornerRadiusDp = uiLayoutPrefs.artworkCornerRadiusDp,
                        onOpen = { showNowPlaying = true },
                        onTogglePlay = { playerController.togglePlayPause() },
                        onNext = { playerController.next() }
                    )
                }

                LiquidGlassBottomDock(
                    selectedTab = selectedTab,
                    showLabels = uiLayoutPrefs.showTabBarLabels,
                    onSelectTab = { selectedTab = it }
                )
            }
        }
    }

    // ==================== Full-Screen Overlays (Search & Settings Plan D) ====================

    if (showSearchOverlay) {
        Dialog(
            onDismissRequest = { showSearchOverlay = false },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
        ) {
            PastelMeshBackground(modifier = Modifier.fillMaxSize()) {
                SearchScreen(
                    query = searchQuery,
                    onQueryChange = { searchQuery = it },
                    results = searchResults,
                    isSearching = isSearching,
                    favoriteKeys = favoriteKeys,
                    currentTrackKey = playback.currentTrack?.stableKey,
                    bottomPadding = 28.dp,
                    pureOfflineMode = experience.pureOfflineMode,
                    onBack = { showSearchOverlay = false },
                    onDisablePureOffline = { setPureOfflineMode(false) },
                    onSearch = { triggerSearch() },
                    onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                    onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                    onOpenArtist = { artist -> openArtist(artist) }
                )
            }
        }
    }

    if (showSettingsOverlay) {
        Dialog(
            onDismissRequest = { showSettingsOverlay = false },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
        ) {
            PastelMeshBackground(modifier = Modifier.fillMaxSize()) {
                SettingsScreen(
                    app = app,
                    appearanceMode = appearanceMode,
                    shakeToSkipEnabled = shakeToSkipEnabled,
                    actions = settingsActions,
                    extraShortcuts = settingsExtraShortcuts,
                    bottomPadding = 32.dp,
                    onCloseSettings = { showSettingsOverlay = false }
                )
            }
        }
    }

    if (showCommandPalette) {
        QuickCommandPaletteDialog(
            store = app.customThemeStore,
            onSelectCommand = { cmd -> handleQuickCommand(cmd) },
            onDismiss = { showCommandPalette = false }
        )
    }

    if (showUrlImportDialog) {
        AlertDialog(
            onDismissRequest = { showUrlImportDialog = false },
            title = { Text("导入 JS 插件或订阅链接") },
            text = {
                OutlinedTextField(
                    value = pluginUrlInput,
                    onValueChange = { pluginUrlInput = it },
                    singleLine = true,
                    placeholder = { Text("https://.../plugin.js 或 plugins.json") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        importPluginFromUrl(pluginUrlInput)
                        pluginUrlInput = ""
                        showUrlImportDialog = false
                    }
                ) { Text("导入") }
            },
            dismissButton = {
                TextButton(onClick = { showUrlImportDialog = false }) { Text("取消") }
            }
        )
    }

    pendingPluginImport?.let { pending ->
        AlertDialog(
            onDismissRequest = {
                app.clearPendingPluginImport()
                localNotice = "已取消外部插件导入"
            },
            title = { Text("确认导入外部 JS 音源插件") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "来源：${pending.sourceLabel}",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold
                    )
                    Text(
                        text = "该外部链接将下载并执行 JS 音源脚本，请确认来源可信。",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.error
                    )
                    Text(
                        text = pending.url,
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
                    )
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val targetUrl = pending.url
                        app.clearPendingPluginImport()
                        scope.launch {
                            val validated = withContext(Dispatchers.IO) {
                                MusicApplication.validateExternalPluginImportUrl(targetUrl)
                            }
                            if (validated == null) {
                                localNotice = "已拦截不安全的插件链接：仅允许公网 HTTPS 地址"
                                return@launch
                            }
                            importPluginFromUrl(validated)
                        }
                    }
                ) { Text("确认导入") }
            },
            dismissButton = {
                TextButton(
                    onClick = {
                        app.clearPendingPluginImport()
                        localNotice = "已取消外部插件导入"
                    }
                ) { Text("取消") }
            }
        )
    }

    // ==================== NowPlayingSheet (EXISTING SIGNATURE PRESERVED 100%) ====================

    if (showNowPlaying && playback.currentTrack != null) {
        LivePlaybackHost(playerController) { livePlayback ->
            val activeTrack = livePlayback.currentTrack ?: return@LivePlaybackHost
            NowPlayingSheet(
                state = livePlayback,
                isFavorite = activeTrack.stableKey in favoriteKeys,
                isCached = activeTrack.stableKey in cachedKeys,
                lyricOverrideStore = app.lyricOverrideStore,
                bookmarkStore = app.bookmarkStore,
                metadataOverrideStore = app.metadataOverrideStore,
                onDismiss = { showNowPlaying = false },
                onTogglePlay = { playerController.togglePlayPause() },
                onPrev = { playerController.previous() },
                onNext = { playerController.next() },
                onSeek = { playerController.seekTo(it) },
                onCycleMode = { playerController.cyclePlayMode() },
                onToggleFav = { scope.launch { repository.toggleFavorite(activeTrack) } },
                onSelectQueueIndex = { idx -> playerController.playAtQueueIndex(idx) },
                onRemoveQueueIndex = { idx -> playerController.removeFromQueue(idx) },
                onToggleEq = { enabled -> playerController.setEqEnabled(enabled) },
                onSelectEqPreset = { preset -> playerController.applyEqPreset(preset) },
                onEqBandChange = { band, level -> playerController.setEqBandLevel(band, level) },
                onSetSleepTimer = { mins -> playerController.setSleepTimerMinutes(mins) },
                onDownloadCurrent = {
                    scope.launch {
                        if (activeTrack.sourceId == "local") {
                            localNotice = "该歌曲已是本地音频"
                            return@launch
                        }
                        localNotice = "正在离线缓存《${activeTrack.title}》..."
                        runCatching {
                            val resolved = repository.resolveMedia(activeTrack, livePlayback.preferredQuality)
                                ?: error("未获取到可下载音频流")
                            libraryStore.cacheTrackAudio(activeTrack, resolved)
                        }.onSuccess {
                            localNotice = "已离线缓存《${activeTrack.title}》"
                        }.onFailure { err ->
                            localNotice = "缓存失败：${LogRedactor.redact(err.message ?: "未知错误")}"
                        }
                    }
                },
                onEnterLyricsPiP = {
                    showNowPlaying = false
                    onEnterLyricsPiP()
                },
                onOpenArtistDetail = { artistName ->
                    showNowPlaying = false
                    openArtist(artistName)
                },
                onRefreshLyrics = {
                    localNotice = "正在跨源重新匹配精准歌词..."
                    playerController.refreshLyrics { found ->
                        localNotice = if (found) "已重新匹配歌词" else "未找到更准确的歌词"
                    }
                },
                onNotify = { msg -> localNotice = msg }
            )
        }
    }

    // ==================== Unified Phase 1–4 ActiveToolSheet Host ====================

    val activeTrackOrFallback = playback.currentTrack ?: libraryPool.firstOrNull()

    when (activeToolSheet) {
        null -> Unit

        // Audio DSP, SmartPlay & Audiophile
        ActiveToolSheet.PARAMETRIC_EQ -> ParametricEqAndSpatialSheet(
            processor = app.xinranAudioProcessor,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.CONVOLVER_SPATIAL -> ConvolverAndHeadTrackingSheet(
            processor = app.xinranAudioProcessor,
            headTrackingService = app.headTrackingSpatialService,
            onPickCustomWavIr = { localNotice = "已内置音乐厅 / 录音棚 / 爵士酒吧等 IR 脉冲，直接点击启用" },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.BATCH_LUFS -> BatchLufsScannerSheet(
            store = app.replayGainStore,
            scanProgress = lufsScanProgress,
            onStartBatchScan = {
                scope.launch {
                    val items = cachedTracks.mapNotNull { entry ->
                        val f = File(entry.localPath)
                        if (f.exists()) {
                            BatchScanItem(
                                trackKey = entry.track.stableKey,
                                title = entry.track.title,
                                albumKey = entry.track.album ?: entry.track.artist,
                                file = f
                            )
                        } else null
                    }
                    if (items.isEmpty()) {
                        localNotice = "暂无已缓存的本地文件可供 LUFS 响度扫描"
                    } else {
                        app.batchLoudnessScanner.scanBatch(items)
                        localNotice = "已完成 ${items.size} 首曲目的 EBU R128 响度分析"
                    }
                }
            },
            onClearMeasurements = {
                app.replayGainStore.clearAll()
                localNotice = "已清除所有响度测量记录"
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.DEVICE_AUDIO_PROFILES -> DeviceAudioProfilesSheet(
            store = app.deviceAudioProfileStore,
            activeRoute = activeAudioRoute,
            currentConfig = dspConfig,
            onApplyProfile = { profile ->
                app.xinranAudioProcessor.updateConfig { profile.dspConfig }
                localNotice = "已应用外设配置：${profile.displayName}"
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.PITCH_AB_REPEAT -> LivePlaybackHost(playerController) { livePlayback ->
            PitchAndAbRepeatSheet(
                store = app.playbackPrecisionStore,
                currentTrackKey = livePlayback.currentTrack?.stableKey ?: "global",
                currentPositionMs = livePlayback.positionMs,
                trackDurationMs = livePlayback.durationMs,
                onApplyPitch = { pitchCfg ->
                    playerController.setPlaybackSpeedAndPitch(
                        speed = livePlayback.playbackRate,
                        pitchSemitones = pitchCfg.totalSemitones.toFloat()
                    )
                },
                onSeekToMs = { ms -> playerController.seekTo(ms) },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SMART_DJ_CROSSFADE -> {
            val curKey = playback.currentTrack?.stableKey
            val nextKey = playback.queue.getOrNull(playback.currentIndex + 1)?.stableKey
            val curBpm = curKey?.let { app.bpmAnalysisCache.get(it) }
            val nextBpm = nextKey?.let { app.bpmAnalysisCache.get(it) }
            val outDurSec = (playback.durationMs / 1000.0).takeIf { it > 1.0 } ?: 180.0
            val previewPlan = remember(smartDjConfig, curBpm, nextBpm, outDurSec) {
                app.bpmAnalyzer.planSmartCrossfade(curBpm, nextBpm, outDurSec, smartDjConfig)
            }
            SmartDjCrossfadeSheet(
                config = smartDjConfig,
                currentBpm = curBpm,
                nextBpm = nextBpm,
                previewPlan = previewPlan,
                onConfigChange = { playerController.setSmartDjConfig(it) },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.AUTO_QUEUE_RADIO -> {
            val previewCandidates = remember(playback.currentTrack?.stableKey, libraryPool, autoQueuePrefs.mode) {
                val seed = playback.currentTrack ?: libraryPool.firstOrNull()
                if (seed == null) {
                    emptyList()
                } else {
                    app.autoQueueRadioEngine.recommendNext(
                        seed = seed,
                        candidates = libraryPool,
                        existingQueueKeys = playback.queue.map { it.stableKey }.toSet(),
                        recentHistoryKeys = history.take(15).map { it.track.stableKey }.toSet(),
                        mode = autoQueuePrefs.mode,
                        limit = autoQueuePrefs.batchSize,
                        bpmCache = app.bpmAnalysisCache.all()
                    )
                }
            }
            AutoQueueRadioSheet(
                store = app.autoQueueRadioStore,
                previewCandidates = previewCandidates,
                onEnqueueNow = {
                    val tracksToAdd = previewCandidates.map { it.track }
                    if (tracksToAdd.isNotEmpty()) {
                        tracksToAdd.asReversed().forEach { playerController.addNextInQueue(it) }
                        app.autoQueueRadioStore.recordEnqueueSummary(tracksToAdd.size, previewCandidates.firstOrNull()?.reason)
                        localNotice = "已续排 ${tracksToAdd.size} 首相似曲目"
                    } else {
                        localNotice = "当前曲库暂无更多可推荐曲目"
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.AUDIOBOOK_PODCAST_PRO -> LivePlaybackHost(playerController) { livePlayback ->
            val targetTrack = livePlayback.currentTrack ?: libraryPool.firstOrNull() ?: Track(
                id = "podcast-demo",
                sourceId = "local",
                title = "播客与有声书模式",
                artist = "欣然有声实验室"
            )
            val chapters = remember(targetTrack.stableKey) {
                app.audiobookPodcastService.getChapters(targetTrack.stableKey)
            }
            AudiobookPodcastProSheet(
                service = app.audiobookPodcastService,
                currentTrack = targetTrack,
                currentPositionSec = livePlayback.positionMs / 1000.0,
                chapters = chapters,
                onJumpToChapter = { ch -> playerController.seekTo((ch.startSec * 1000.0).toLong()) },
                onApplySpeed = { speed ->
                    playerController.setPlaybackSpeedAndPitch(speed, livePlayback.pitchSemitones)
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.DSD_HIRES_LAB -> {
            val dsdCacheDir = playerController.dsdCacheDir
            var cachedWavCount by remember(activeToolSheet) { mutableIntStateOf(0) }
            LaunchedEffect(activeToolSheet, dsdCacheDir) {
                cachedWavCount = withContext(Dispatchers.IO) {
                    dsdCacheDir.listFiles()?.count { it.extension.equals("wav", ignoreCase = true) } ?: 0
                }
            }
            HiResAndDsdInspectorSheet(
                options = dsdOptions,
                inspectedAudio = inspectedHiRes,
                cachedWavCount = cachedWavCount,
                onOptionsChange = { playerController.setDsdDecodeOptions(it) },
                onInspectLocalFile = {
                    scope.launch {
                        val inspected = withContext(Dispatchers.IO) {
                            val candidate = cachedTracks.firstOrNull()?.localPath?.let(::File)
                            if (candidate != null && candidate.exists()) {
                                candidate.name to HiResFormatInspector.inspectFile(candidate)
                            } else {
                                null
                            }
                        }
                        if (inspected != null) {
                            inspectedHiRes = inspected.second
                            localNotice = "已检验音频：${inspected.first}"
                        } else {
                            localNotice = "暂无可检验的本地/缓存音频文件"
                        }
                    }
                },
                onClearDsdCache = {
                    scope.launch {
                        withContext(Dispatchers.IO) {
                            dsdCacheDir.listFiles()?.forEach { it.delete() }
                        }
                        cachedWavCount = 0
                        localNotice = "已清空 DSD 软解 WAV 缓存"
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.AI_STEMS_MIXER -> StemsMixerLabSheet(
            mixer = app.stemMixer,
            backendMode = stemsBackendMode,
            separationProgress = stemsProgress,
            isSeparating = isSeparatingStems,
            demucsServerUrl = demucsServerUrl,
            demucsStatusText = demucsStatusText,
            onBackendChange = { stemsBackendMode = it },
            onServerUrlChange = { demucsServerUrl = it },
            onTestServerHealth = {
                scope.launch {
                    demucsStatusText = "正在检测服务器..."
                    app.demucsHttpClient.checkHealth(demucsServerUrl)
                        .onSuccess { h -> demucsStatusText = "在线 · 模型 ${h.model} (${h.status})" }
                        .onFailure { err -> demucsStatusText = "连接失败：${LogRedactor.redact(err.message ?: "不可达")}" }
                }
            },
            onStartSeparate = {
                scope.launch {
                    val cur = playback.currentTrack
                    val cached = withContext(Dispatchers.IO) {
                        cur?.let { t ->
                            app.offlineDownloadManager.completedFile(t.stableKey)
                                ?: libraryStore.localCachedFile(t.stableKey)
                                ?: t.takeIf { it.sourceId == "local" && !it.id.contains("://") }
                                    ?.id?.let(::File)?.takeIf { it.exists() }
                        }
                    }
                    if (cur == null || cached == null) {
                        localNotice = "请先离线缓存当前歌曲后再进行 4 轨分轨分离"
                        return@launch
                    }
                    isSeparatingStems = true
                    stemsProgress = 0.25f
                    val outDir = File(app.storageRootDir, "stems_out/${cur.stableKey.hashCode().toUInt().toString(16)}")
                    runCatching {
                        val separated = if (stemsBackendMode == StemsBackendMode.SELF_HOSTED_DEMUCS) {
                            app.demucsHttpClient.separateAndDownload(
                                baseUrl = demucsServerUrl,
                                apiToken = null,
                                audioFile = cached,
                                trackKey = cur.stableKey,
                                outputDir = outDir
                            )
                        } else {
                            app.stemsSeparationEngine.separateWavFileToDir(
                                sourceWav = cached,
                                trackKey = cur.stableKey,
                                outputDir = outDir
                            )
                        }
                        withContext(Dispatchers.IO) {
                            app.stemMixer.loadStemsFromFiles(separated)
                        }
                        separated
                    }.onSuccess {
                        stemsProgress = 1f
                        localNotice = "4 轨分轨分离完成并已载入混音器，点击播放即可混音试听"
                    }.onFailure { err ->
                        localNotice = "分轨失败：${LogRedactor.redact(err.message ?: "仅支持 WAV 或远程 Demucs 服务")}"
                    }
                    isSeparatingStems = false
                }
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LOSSLESS_TRANSCODE -> LosslessTranscodeDialog(
            localTracks = localTracks,
            outputDir = File(app.storageRootDir, "transcoded_wav"),
            onTranscoded = { newTrack ->
                scope.launch {
                    libraryStore.addImportedLocalTrack(newTrack)
                    localNotice = "已生成无损 WAV 并加入本地曲库"
                }
            },
            onDismiss = { activeToolSheet = null }
        )

        // Sources & Remote
        ActiveToolSheet.PLATFORM_ACCOUNTS -> PlatformAccountHubSheet(
            accountStore = app.accountStore,
            accountService = app.officialAccountService,
            playlistImporter = app.playlistImporter,
            onImportCompleted = { imported ->
                scope.launch {
                    val created = libraryStore.createPlaylist(imported.title)
                    for (t in imported.tracks.asReversed()) {
                        libraryStore.addTrackToPlaylist(created.id, t)
                    }
                    localNotice = "已导入歌单「${imported.title}」（${imported.tracks.size} 首）"
                }
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.PLAYLIST_IMPORT -> PlaylistImportSheet(
            importer = app.playlistImporter,
            onImported = { imported ->
                scope.launch {
                    val created = libraryStore.createPlaylist(imported.title)
                    for (t in imported.tracks.asReversed()) {
                        libraryStore.addTrackToPlaylist(created.id, t)
                    }
                    localNotice = "已导入歌单「${imported.title}」（${imported.tracks.size} 首）"
                }
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.REMOTE_LIBRARY -> RemoteLibraryDialog(
            remoteManager = app.remoteLibraryManager,
            maintenanceService = app.maintenanceService,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.OPENLIST_SMB -> OpenListAndSmbBrowserSheet(
            openListStore = app.openListStore,
            smbStore = app.smbConfigStore,
            smbProxy = app.smbStreamProxy,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.REMOTE_TRANSCODE_SYNC -> RemoteTranscodeAndSyncSheet(
            policyStore = app.remoteTranscodeStore,
            queueStore = remoteSyncQueueStore,
            onFlushQueue = {
                if (experience.pureOfflineMode) {
                    localNotice = "纯离线模式已开启，已跳过远端队列同步"
                    RemoteOfflineSyncFlushSummary(0, 0, 0, remoteSyncQueueStore.events.value.size)
                } else {
                    val remaining = remoteSyncQueueStore.events.value.size
                    val summary = if (remaining == 0) {
                        RemoteOfflineSyncFlushSummary(0, 0, 0, 0)
                    } else {
                        remoteSyncQueueStore.flush { event ->
                            val dispatchedRemote = app.remoteLibraryManager.dispatchOfflineSyncEvent(event)
                            if (!dispatchedRemote) {
                                val matchedTrack = libraryPool.firstOrNull {
                                    it.id == event.trackId || it.stableKey == event.trackId
                                }
                                when (event.actionType) {
                                    RemoteOfflineSyncActionType.FAVORITE -> {
                                        if (matchedTrack != null && matchedTrack.stableKey !in favoriteKeys) {
                                            repository.toggleFavorite(matchedTrack)
                                        }
                                    }
                                    RemoteOfflineSyncActionType.UNFAVORITE -> {
                                        if (matchedTrack != null && matchedTrack.stableKey in favoriteKeys) {
                                            repository.toggleFavorite(matchedTrack)
                                        }
                                    }
                                    RemoteOfflineSyncActionType.SCROBBLE_PLAY -> {
                                        if (matchedTrack != null) {
                                            libraryStore.recordPlay(matchedTrack)
                                        }
                                    }
                                    RemoteOfflineSyncActionType.PROGRESS -> {
                                        val posMs = ((event.progressSeconds ?: 0.0) * 1000.0).toLong().coerceAtLeast(0L)
                                        if (matchedTrack != null && posMs > 0L) {
                                            app.audiobookPodcastService.recordEpisodeProgress(
                                                episodeKey = matchedTrack.stableKey,
                                                showKey = ShowPlaybackProfile.showKeyFor(matchedTrack),
                                                positionMs = posMs,
                                                durationMs = ((matchedTrack.durationSec ?: 0.0) * 1000.0).toLong().coerceAtLeast(posMs)
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    runCatching { app.scrobbleService.flushPendingQueue() }
                    summary
                }
            },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.NETWORK_PROXY -> NetworkProxyRoutingSheet(
            store = app.proxyRoutingStore,
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.PLUGIN_STUDIO -> PluginStudioSheet(
            studioService = app.pluginStudioService,
            onInstallValidatedScript = { name, code ->
                scope.launch {
                    runCatching { repository.importPlugin(code) }
                        .onSuccess { localNotice = "已安装插件：$name" }
                        .onFailure { err -> localNotice = "安装失败：${LogRedactor.redact(err.message ?: "脚本错误")}" }
                }
            },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        // Appearance & Lyrics
        ActiveToolSheet.CUSTOM_THEME_STUDIO -> CustomThemeStudioSheet(
            store = app.customThemeStore,
            onDismiss = { activeToolSheet = null },
            onNotify = { msg -> localNotice = msg }
        )

        ActiveToolSheet.FONT_AND_LYRIC_STYLE -> GlobalFontAndLyricStyleSheet(
            store = app.customThemeStore,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.NOW_PLAYING_ARCHITECTURE -> {
            val colors = LocalXinranColors.current
            NowPlayingArchitecturePickerSheet(
                store = app.customThemeStore,
                accentPrimary = CustomThemeConfig.parseHexColor(customTheme.primaryHex, colors.accentPrimary),
                accentSecondary = CustomThemeConfig.parseHexColor(customTheme.secondaryHex, colors.accentSecondary),
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.AGSL_SHADER_STAGE -> {
            val colors = LocalXinranColors.current
            AgslShaderSettingsSheet(
                store = app.customThemeStore,
                primaryColor = CustomThemeConfig.parseHexColor(customTheme.primaryHex, colors.accentPrimary),
                secondaryColor = CustomThemeConfig.parseHexColor(customTheme.secondaryHex, colors.accentSecondary),
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.FLOATING_LYRICS -> FloatingLyricsControlsSheet(
            controller = app.floatingLyricsController,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LYRIC_PHONETICS -> LyricPhoneticSettingsSheet(
            store = app.phoneticStore,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LYRIC_TIMELINE_EDITOR -> {
            val cur = playback.currentTrack
            val doc = playback.lyrics ?: LyricDocument(lines = emptyList(), isSynced = true)
            val initOffset = cur?.let { app.lyricOverrideStore.get(it.stableKey)?.offsetSec } ?: 0.0
            LyricTimelineEditorSheet(
                document = doc,
                trackTitle = cur?.title ?: "未播放歌曲",
                trackArtist = cur?.artist ?: "欣然音乐",
                initialOffsetSec = initOffset,
                onSaveLrc = { lrcContent, offsetSec ->
                    if (cur != null) {
                        scope.launch {
                            app.lyricOverrideStore.setCustomLrc(cur.stableKey, lrcContent)
                            app.lyricOverrideStore.setOffset(cur.stableKey, offsetSec)
                            localNotice = "已保存《${cur.title}》自定义歌词时间轴"
                        }
                    } else {
                        localNotice = "请先播放一首歌曲再保存歌词"
                    }
                },
                onExportSrt = { _ -> localNotice = "已生成 SRT 字幕文本" },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SPEECH_TO_LYRICS -> {
            val cur = playback.currentTrack
            SpeechToLyricsSheet(
                service = app.speechToLyricsService,
                trackTitle = cur?.title ?: "当前曲目",
                trackArtist = cur?.artist ?: "",
                playbackPositionProvider = { playerController.state.value.positionMs / 1000.0 },
                onApplyLrc = { lrc ->
                    if (cur != null) {
                        scope.launch {
                            app.lyricOverrideStore.setCustomLrc(cur.stableKey, lrc)
                            localNotice = "已将听音识词结果应用到《${cur.title}》"
                        }
                    } else {
                        localNotice = "已生成 LRC 歌词文本"
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        // Library & Backup
        ActiveToolSheet.PLAYLIST_FOLDERS -> PlaylistFoldersDialog(
            folderStore = app.playlistFolderStore,
            allPlaylists = playlists,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LISTENING_RECAP_POSTER -> {
            val stats = remember(history) { libraryStore.computeListeningStats(daysWindow = 365) }
            val colors = LocalXinranColors.current
            ListeningRecapPosterDialog(
                stats = stats,
                history = history,
                primaryColor = colors.accentPrimary,
                secondaryColor = colors.accentSecondary,
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.LIBRARY_DEDUPLICATOR -> {
            val qualityMap = remember(cachedTracks) {
                cachedTracks.associate { entry ->
                    val q = AudioQuality.entries.firstOrNull { it.code == entry.qualityCode } ?: AudioQuality.Q320K
                    entry.track.stableKey to q
                }
            }
            LibraryDeduplicatorSheet(
                tracks = libraryPool,
                downloadedQualityByKey = qualityMap,
                onRemoveDuplicates = { removableKeys ->
                    scope.launch {
                        for (track in favorites) {
                            if (track.stableKey in removableKeys) {
                                repository.toggleFavorite(track)
                            }
                        }
                        for (pl in playlists) {
                            for (key in removableKeys) {
                                libraryStore.removeTrackFromPlaylist(pl.id, key)
                            }
                        }
                        localNotice = "已清理 ${removableKeys.size} 首重复曲目"
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SMART_RULE_PLAYLISTS -> {
            val tagMap by app.trackTagStore.tagsByTrack.collectAsState()
            val historyMap = remember(history) { history.associateBy { it.track.stableKey } }
            val contexts = remember(libraryPool, tagMap, historyMap, favoriteKeys) {
                libraryPool.map { t ->
                    val hist = historyMap[t.stableKey]
                    SmartRuleTrackContext(
                        track = t,
                        tags = tagMap[t.stableKey].orEmpty(),
                        playCount = hist?.playCount ?: 0,
                        lastPlayedAtMs = hist?.lastPlayedAtMs,
                        isFavorite = t.stableKey in favoriteKeys
                    )
                }
            }
            SmartRulePlaylistsSheet(
                engine = app.smartRulePlaylistEngine,
                tagStore = app.trackTagStore,
                contexts = contexts,
                onPlayTracks = { name, list ->
                    if (list.isNotEmpty()) {
                        playerController.playTracks(list, 0)
                        localNotice = "正在播放智能歌单「$name」（${list.size} 首）"
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.STORAGE_HEALTH_CLEANER -> StorageHealthCleanerSheet(
            scanner = app.storageHealthScanner,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.CAR_DAP_EXPORT -> {
            val bundleItems = remember(cachedTracks, favorites) {
                val base = if (cachedTracks.isNotEmpty()) {
                    cachedTracks.map { entry ->
                        BundleTrackItem(
                            track = entry.track,
                            audioFile = File(entry.localPath).takeIf { it.exists() },
                            lrcContent = app.lyricOverrideStore.get(entry.track.stableKey)?.customLrc
                        )
                    }
                } else {
                    favorites.map { t ->
                        BundleTrackItem(
                            track = t,
                            audioFile = libraryStore.localCachedFile(t.stableKey),
                            lrcContent = app.lyricOverrideStore.get(t.stableKey)?.customLrc
                        )
                    }
                }
                base
            }
            CarDapBundleExportSheet(
                playlistName = "欣然离线歌单",
                items = bundleItems,
                outputDir = File(app.storageRootDir, "car_dap_exports"),
                onExported = { res ->
                    localNotice = "已导出车载/DAP 包：${res.zipFile.name}（${res.exportedAudioCount} 首）"
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.LOCAL_AUTO_PIPELINE -> LocalLibraryAutoPipelineSheet(
            tracks = localTracks.ifEmpty { libraryPool },
            tagStore = app.trackTagStore,
            onApplyReport = { report ->
                localNotice = "本地整理完成：分析 ${report.totalScanned} 首，生成标签 ${report.autoTagsByTrackKey.size} 条"
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.ENCRYPTED_BACKUP -> {
            val backupDir = remember(app.storageRootDir) { File(app.storageRootDir, "backups").apply { mkdirs() } }
            EncryptedBackupSheet(
                onExportEncrypted = { password, mode ->
                    val payload = app.encryptedBackupEngine.exportPayload(
                        favorites = favorites,
                        playlists = playlists,
                        playHistory = history,
                        remoteSources = remoteSources
                    )
                    val encrypted = app.encryptedBackupEngine.exportEncrypted(
                        payload = payload,
                        password = password,
                        kdfMode = mode
                    )
                    val file = app.encryptedBackupEngine.writeBackupToFile(backupDir, encrypted, encrypted = true)
                    file.absolutePath
                },
                onExportPlain = {
                    val payload = app.encryptedBackupEngine.exportPayload(
                        favorites = favorites,
                        playlists = playlists,
                        playHistory = history,
                        remoteSources = remoteSources
                    )
                    val plain = app.encryptedBackupEngine.encodePlainJson(payload)
                    val file = app.encryptedBackupEngine.writeBackupToFile(backupDir, plain, encrypted = false)
                    file.absolutePath
                },
                onImportFromPath = { filePath, password ->
                    val file = File(filePath)
                    require(file.exists()) { "找不到备份文件：$filePath" }
                    val imported = app.encryptedBackupEngine.importBackup(file.readBytes(), password)
                    scope.launch {
                        for (t in imported.favorites) {
                            if (t.stableKey !in favoriteKeys) repository.toggleFavorite(t)
                        }
                        for (pl in imported.playlists) {
                            val created = libraryStore.createPlaylist(pl.name)
                            for (t in pl.tracks.asReversed()) libraryStore.addTrackToPlaylist(created.id, t)
                        }
                    }
                    "已恢复 ${imported.favorites.size} 首收藏与 ${imported.playlists.size} 个歌单"
                },
                onNotify = { msg -> localNotice = msg },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.CLOUD_SYNC -> LivePlaybackHost(playerController) { livePlayback ->
            IncrementalCloudSyncSheet(
                store = app.cloudSyncEngine,
                currentTrack = livePlayback.currentTrack,
                currentPositionSec = livePlayback.positionMs / 1000.0,
                isPlaying = livePlayback.isPlaying,
                onResumeRemotePlayback = { remotePb ->
                    val remoteTrack = remotePb.track
                    playerController.playTrackAtPosition(
                        track = remoteTrack,
                        positionMs = (remotePb.positionSeconds * 1000.0).toLong().coerceAtLeast(0L),
                        autoplay = remotePb.isPlaying,
                        untrustedRemote = true
                    )
                    localNotice = "已接续跨端播放：${remoteTrack.title}"
                },
                onNotify = { msg -> localNotice = msg },
                onDismiss = { activeToolSheet = null },
                localFavoritesProvider = { repository.favorites.value },
                localPlaylistsProvider = { libraryStore.playlists.value },
                localFoldersProvider = { app.playlistFolderStore.folders.value },
                onApplyCollections = { applied ->
                    repository.replaceFavorites(applied.activeFavorites)
                    libraryStore.replacePlaylists(applied.activePlaylists)
                    withContext(Dispatchers.IO) {
                        app.playlistFolderStore.replaceFolders(applied.folders)
                        for ((trackKey, offsetSec) in applied.lyricOffsets) {
                            app.lyricSyncOffsetStore.setOffset(trackKey, offsetSec)
                        }
                        applied.customThemeShareCode?.takeIf { it.isNotBlank() }?.let { code ->
                            app.customThemeStore.importShareCode(code)
                        }
                    }
                }
            )
        }

        ActiveToolSheet.WIFI_TRANSFER -> WiFiTransferDialog(
            server = app.wifiTransferServer,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LIBRARY_MAINTENANCE -> LibraryMaintenanceDialog(
            maintenanceService = app.maintenanceService,
            favorites = favorites,
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        // Hardware & Tools
        ActiveToolSheet.LAN_HANDOFF -> LivePlaybackHost(playerController) { livePlayback ->
            LanDeviceHandoffSheet(
                service = app.lanHandoffService,
                currentTrack = livePlayback.currentTrack,
                currentPositionSec = livePlayback.positionMs / 1000.0,
                onNotify = { msg -> localNotice = msg },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.LAN_WEB_REMOTE -> LanWebRemoteSheet(
            server = app.lanWebRemoteServer,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.BEAT_HAPTICS -> BeatHapticsSheet(
            engine = app.beatHapticsEngine,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.AMBIENT_MIXER -> AmbientSoundMixerSheet(
            mixer = app.ambientSoundMixer,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.MUSIC_ALARM_SLEEP -> MusicAlarmAndSleepSheet(
            service = app.musicAlarmAndSleepService,
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.BEDSIDE_VINYL_CLOCK -> LivePlaybackHost(playerController) { livePlayback ->
            val activeLyric = remember(livePlayback.lyrics, livePlayback.positionMs) {
                val posSec = livePlayback.positionMs / 1000.0
                livePlayback.lyrics?.lines?.lastOrNull { it.timeSec <= posSec }?.text
            }
            BedsideVinylClockSheet(
                currentTrack = livePlayback.currentTrack,
                isPlaying = livePlayback.isPlaying,
                activeLyricLine = activeLyric,
                onTogglePlayPause = { playerController.togglePlayPause() },
                onNext = { playerController.next() },
                onPrevious = { playerController.previous() },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.NFC_URL_AUTOMATION -> NfcVinylAndUrlSchemeSheet(
            currentTrack = playback.currentTrack,
            onExecuteRoute = { route ->
                activeToolSheet = null
                handleUrlRoute(route)
            },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.CUSTOM_GESTURES -> CustomPlayerGesturesSheet(
            store = app.customGesturesStore,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.TRACK_CREDITS_SOCIAL -> {
            val target = activeTrackOrFallback ?: Track(
                id = "credits-demo",
                sourceId = "local",
                title = "未在播放歌曲",
                artist = "欣然音乐"
            )
            val rawLyricText = remember(playback.lyrics) {
                playback.lyrics?.lines?.joinToString("\n") { it.text }
            }
            TrackCreditsCommentsMvSheet(
                track = target,
                rawLyric = rawLyricText,
                service = app.trackMetadataService,
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SLEEP_TIMER -> SleepTimerSheetDialog(
            remainingSec = playback.sleepTimerRemainingSec,
            onSelectMinutes = { mins ->
                playerController.setSleepTimerMinutes(mins)
                localNotice = if (mins != null) "已设置 $mins 分钟后渐弱停止播放" else "已取消助眠定时"
            },
            onDismiss = { activeToolSheet = null }
        )

        // ==================== Wave 3: Full iOS Parity Sheets ====================

        ActiveToolSheet.SCROBBLE -> ScrobbleSettingsSheet(
            service = app.scrobbleService,
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.SYNC_ROOM -> LivePlaybackHost(playerController) { livePlayback ->
            SyncRoomSheet(
                service = app.syncRoomService,
                currentTrack = livePlayback.currentTrack,
                currentPositionSec = livePlayback.positionMs / 1000.0,
                isPlaying = livePlayback.isPlaying,
                onNotify = { msg -> localNotice = msg },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.PODCAST_RADIO -> PodcastRadioSheet(
            service = app.podcastRadioService,
            onPlayTracks = { list, idx ->
                playerController.playTracks(list, idx)
                activeToolSheet = null
            },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.DLNA_CAST -> LivePlaybackHost(playerController) { livePlayback ->
            DlnaCastSheet(
                service = app.dlnaCastService,
                currentTrack = livePlayback.currentTrack,
                currentPositionSec = livePlayback.positionMs / 1000.0,
                resolveStreamUrlForTrack = { target ->
                    when {
                        target.sourceId == "direct_url" || target.sourceId == "remote" -> target.id
                        target.sourceId == PodcastRadioService.SOURCE_ID -> PodcastRadioService.extractStreamUrl(target)
                        else -> repository.resolveMedia(target, livePlayback.preferredQuality)?.url
                    }
                },
                onNotify = { msg -> localNotice = msg },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.LOSSLESS_SPECTROGRAM -> {
            val target = activeTrackOrFallback
            var localFile by remember(target?.stableKey, playback.preferredQuality) { mutableStateOf<File?>(null) }
            LaunchedEffect(target?.stableKey, playback.preferredQuality) {
                localFile = withContext(Dispatchers.IO) {
                    target?.let { t ->
                        app.offlineDownloadManager.completedFile(t.stableKey)
                            ?: libraryStore.localCachedFile(t.stableKey)
                            ?: app.streamCacheManager.completeCachedFile(t, playback.preferredQuality)?.first
                            ?: t.takeIf { it.sourceId == "local" && !it.id.contains("://") }
                                ?.id?.let(::File)?.takeIf { it.exists() }
                    }
                }
            }
            val localUri = target?.takeIf { it.sourceId == "local" && it.id.contains("://") }?.id?.let(android.net.Uri::parse)
            LosslessSpectrogramSheet(
                track = target,
                audioFile = localFile,
                audioUri = localUri,
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.LOCAL_SCRAPER_CUE -> LocalScraperAndCueSheet(
            service = app.localScraperAndCueService,
            localTracks = localTracks,
            onPlayCueSegment = { linkedTrack, cueEntry ->
                playerController.playTrackAtPosition(linkedTrack, cueEntry.startMs, autoplay = true)
                localNotice = "正在播放 CUE 分轨：${cueEntry.title}"
            },
            onOverridesApplied = { updated ->
                localNotice = "已更新 ${updated.size} 首本地曲目元数据"
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.CLIP_EXPORT -> {
            val target = activeTrackOrFallback ?: Track(
                id = "clip-demo",
                sourceId = "local",
                title = "未在播放歌曲",
                artist = "欣然音乐"
            )
            var localFile by remember(target.stableKey, playback.preferredQuality) { mutableStateOf<File?>(null) }
            LaunchedEffect(target.stableKey, playback.preferredQuality) {
                localFile = withContext(Dispatchers.IO) {
                    app.offlineDownloadManager.completedFile(target.stableKey)
                        ?: libraryStore.localCachedFile(target.stableKey)
                        ?: app.streamCacheManager.completeCachedFile(target, playback.preferredQuality)?.first
                        ?: target.takeIf { it.sourceId == "local" && !it.id.contains("://") }
                            ?.id?.let(::File)?.takeIf { it.exists() }
                }
            }
            val localUri = target.takeIf { it.sourceId == "local" && it.id.contains("://") }?.id?.let(android.net.Uri::parse)
            ClipExportSheet(
                track = target,
                sourceFile = localFile,
                sourceUri = localUri,
                totalDurationMs = playback.durationMs.takeIf { playback.currentTrack?.stableKey == target.stableKey && it > 0L }
                    ?: (((target.durationSec ?: 180.0) * 1000.0).toLong().coerceAtLeast(15_000L)),
                onPreviewFromMs = { ms ->
                    if (playback.currentTrack?.stableKey == target.stableKey) {
                        playerController.seekTo(ms)
                    } else {
                        playerController.playTrackAtPosition(target, ms, autoplay = true)
                    }
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.KARAOKE_SING_ALONG -> LivePlaybackHost(playerController) { livePlayback ->
            KaraokeSingAlongSheet(
                engine = app.karaokeSingAlongEngine,
                track = livePlayback.currentTrack,
                lyrics = livePlayback.lyrics,
                currentPositionMs = livePlayback.positionMs,
                isBackingPlaying = livePlayback.isPlaying,
                onToggleBackingPlayPause = { playerController.togglePlayPause() },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SONG_RECOGNITION -> {
            var indexableTracks by remember { mutableStateOf<List<Pair<Track, File>>>(emptyList()) }
            LaunchedEffect(localTracks, cachedTracks) {
                indexableTracks = withContext(Dispatchers.IO) {
                    buildList {
                        cachedTracks.forEach { entry ->
                            val f = File(entry.localPath)
                            if (f.exists()) add(entry.track to f)
                        }
                        localTracks.forEach { lt ->
                            if (!lt.id.contains("://")) {
                                val f = File(lt.id)
                                if (f.exists()) add(lt to f)
                            }
                        }
                    }
                }
            }
            SongRecognitionSheet(
                service = app.songRecognitionService,
                indexableLocalTracks = indexableTracks,
                onPlayTracks = { tracks ->
                    if (tracks.isNotEmpty()) {
                        playerController.playTracks(tracks, 0)
                        activeToolSheet = null
                    }
                },
                onSearchQuery = { q ->
                    activeToolSheet = null
                    showSettingsOverlay = false
                    showSearchOverlay = true
                    triggerSearch(q)
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.SMART_PROMPT_PLAYLIST -> SmartPromptPlaylistSheet(
            libraryStore = libraryStore,
            pluginRepository = repository,
            catalogService = catalogService,
            trackTagStore = app.trackTagStore,
            allowRemoteSearch = !experience.pureOfflineMode,
            onPlayTracks = { list, idx ->
                playerController.playTracks(list, idx)
                activeToolSheet = null
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.WRAPPED_STORY -> ListeningWrappedStoryDialog(
            history = history,
            favorites = favorites,
            playlists = playlists,
            onPlayTrack = { t ->
                playerController.playTracks(listOf(t), 0)
                activeToolSheet = null
            },
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.LYRIC_SOURCE_PICKER -> {
            val target = activeTrackOrFallback ?: Track(
                id = "lyric-demo",
                sourceId = "local",
                title = "未在播放歌曲",
                artist = "欣然音乐"
            )
            LyricSourcePickerSheet(
                track = target,
                lyricOverrideStore = app.lyricOverrideStore,
                catalogService = catalogService,
                pluginRepository = repository,
                playerController = playerController,
                onApplied = {
                    playerController.refreshActiveLyrics()
                    localNotice = "已更新「${target.title}」的歌词源"
                },
                onDismiss = { activeToolSheet = null }
            )
        }

        ActiveToolSheet.PLUGIN_SUBSCRIPTION_HUB -> PluginSubscriptionHubSheet(
            store = app.pluginSubscriptionHubStore,
            pluginRepository = repository,
            onDismiss = { activeToolSheet = null }
        )

        ActiveToolSheet.UI_LAYOUT_CUSTOMIZATION -> UiLayoutCustomizationSheet(
            store = app.uiLayoutCustomizationStore,
            onDismiss = { activeToolSheet = null }
        )
    }

    // ==================== Artist All-Tracks Dialog ====================

    inspectingArtist?.let { artist ->
        ArtistAllTracksDialog(
            artistName = artist,
            tracks = inspectingArtistTracks,
            favoriteTrackKeys = favoriteKeys,
            currentTrackKey = playback.currentTrack?.stableKey,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onToggleTrackFavorite = { t -> scope.launch { repository.toggleFavorite(t) } },
            onDismiss = {
                inspectingArtist = null
                inspectingArtistTracks = emptyList()
            }
        )
    }
}

@Composable
private fun LiquidMiniPlayerBar(
    currentTrack: Track?,
    isPlaying: Boolean,
    miniPlayerStyle: MiniPlayerStyle = MiniPlayerStyle.FLOATING_CAPSULE,
    artworkCornerRadiusDp: Int = 20,
    onOpen: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit
) {
    val track = currentTrack ?: return
    val colors = LocalXinranColors.current
    val palette = rememberArtworkPalette(track.artworkUrl)
    val content: @Composable () -> Unit = {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (palette != null) {
                        Modifier.background(
                            Brush.horizontalGradient(
                                listOf(
                                    palette.vibrant.copy(alpha = if (colors.isDark) 0.22f else 0.12f),
                                    Color.Transparent
                                )
                            )
                        )
                    } else {
                        Modifier
                    }
                )
                .padding(start = 10.dp, end = 6.dp, top = 7.dp, bottom = 7.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            ArtworkBox(
                url = track.artworkUrl,
                sizeDp = 42,
                cornerRadiusDp = artworkCornerRadiusDp.coerceIn(8, 21)
            )
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    text = track.title,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    text = track.artist,
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = onTogglePlay) {
                Icon(
                    imageVector = if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                    contentDescription = "播放/暂停",
                    tint = colors.textPrimary
                )
            }
            IconButton(onClick = onNext) {
                Icon(
                    imageVector = Icons.Default.SkipNext,
                    contentDescription = "下一首",
                    tint = colors.textPrimary
                )
            }
        }
    }

    if (miniPlayerStyle == MiniPlayerStyle.DOCKED_BAR) {
        LiquidGlassCard(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpen),
            cornerRadius = 16.dp,
            strong = true
        ) {
            content()
        }
    } else {
        LiquidGlassCapsule(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpen),
            strong = true
        ) {
            content()
        }
    }
}

@Composable
private fun LiquidGlassBottomDock(
    selectedTab: Int,
    showLabels: Boolean = true,
    onSelectTab: (Int) -> Unit
) {
    val colors = LocalXinranColors.current
    LiquidGlassCapsule(
        modifier = Modifier.fillMaxWidth(),
        strong = true
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            RootTab.entries.forEach { tab ->
                val isSelected = selectedTab == tab.index
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(CircleShape)
                        .background(
                            if (isSelected) {
                                colors.accentPrimary.copy(alpha = if (colors.isDark) 0.28f else 0.14f)
                            } else {
                                Color.Transparent
                            }
                        )
                        .clickable { onSelectTab(tab.index) }
                        .padding(vertical = if (showLabels) 7.dp else 11.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(
                        imageVector = tab.icon,
                        contentDescription = tab.label,
                        tint = if (isSelected) colors.accentPrimary else colors.textSecondary,
                        modifier = Modifier.size(21.dp)
                    )
                    if (showLabels) {
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = tab.label,
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = if (isSelected) FontWeight.Bold else FontWeight.Medium,
                            color = if (isSelected) colors.accentPrimary else colors.textSecondary
                        )
                    }
                }
            }
        }
    }
}
