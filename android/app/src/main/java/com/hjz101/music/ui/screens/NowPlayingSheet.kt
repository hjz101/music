package com.hjz101.music.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.AutoStories
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.NightlightRound
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Spa
import androidx.compose.material.icons.filled.Style
import androidx.compose.material.icons.filled.Subtitles
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.hjz101.music.MusicApplication
import com.hjz101.music.audiocraft.ClipExportSheet
import com.hjz101.music.audiocraft.KaraokeSingAlongSheet
import com.hjz101.music.audiocraft.LosslessSpectrogramSheet
import com.hjz101.music.audiocraft.SongRecognitionSheet
import com.hjz101.music.audiophile.DsdDecodeOptions
import com.hjz101.music.audiophile.HiResAudioInspection
import com.hjz101.music.audiophile.HiResFormatInspector
import com.hjz101.music.audiophile.StemsBackendMode
import com.hjz101.music.audiophile.StemsMixerLabSheet
import com.hjz101.music.audiophile.HiResAndDsdInspectorSheet
import com.hjz101.music.cast.DlnaCastSheet
import com.hjz101.music.curation.TrackCreditsCommentsMvSheet
import com.hjz101.music.dsp.ConvolverAndHeadTrackingSheet
import com.hjz101.music.dsp.ParametricEqAndSpatialSheet
import com.hjz101.music.dsp.PitchAndAbRepeatSheet
import com.hjz101.music.hardware.AmbientSoundMixerSheet
import com.hjz101.music.hardware.BeatHapticsSheet
import com.hjz101.music.hardware.BedsideVinylClockSheet
import com.hjz101.music.hardware.CustomPlayerGesturesConfig
import com.hjz101.music.hardware.CustomPlayerGesturesSheet
import com.hjz101.music.hardware.MusicAlarmAndSleepSheet
import com.hjz101.music.hardware.PlayerGestureAction
import com.hjz101.music.hardware.PlayerGestureTrigger
import com.hjz101.music.lyrics.FloatingLyricsControlsSheet
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricPhoneticAnnotator
import com.hjz101.music.lyrics.LyricPhoneticConfig
import com.hjz101.music.lyrics.LyricPhoneticMode
import com.hjz101.music.lyrics.LyricPhoneticSettingsSheet
import com.hjz101.music.lyrics.LyricTimelineEditorSheet
import com.hjz101.music.lyrics.SpeechToLyricsSheet
import com.hjz101.music.model.EqPreset
import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.offline.DownloadState
import com.hjz101.music.offline.DownloadTaskRecord
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.podcast.PodcastRadioService
import com.hjz101.music.smartplay.AudiobookPodcastProSheet
import com.hjz101.music.smartplay.AutoQueueRadioEngine
import com.hjz101.music.smartplay.AutoQueueRadioSheet
import com.hjz101.music.smartplay.BpmAndBeatMixAnalyzer
import com.hjz101.music.smartplay.SmartDjCrossfadeConfig
import com.hjz101.music.smartplay.SmartDjCrossfadeSheet
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.sync.LanDeviceHandoffSheet
import com.hjz101.music.sync.LanWebRemoteSheet
import com.hjz101.music.syncroom.SyncRoomSheet
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.KaraokeLyricText
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LocalHazeState
import com.hjz101.music.ui.components.rememberSmoothPositionSec
import com.hjz101.music.ui.extras.LyricSourcePickerSheet
import com.hjz101.music.ui.library.ArtistAllTracksDialog
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.AppExperienceConfig
import com.hjz101.music.ui.theme.CustomThemeConfig
import com.hjz101.music.ui.theme.CustomThemeStudioSheet
import com.hjz101.music.ui.theme.GlobalFontAndLyricStyleSheet
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.LyricStyleConfig
import com.hjz101.music.ui.theme.NowPlayingArchitecture
import com.hjz101.music.ui.theme.OrbitVisualStyle
import com.hjz101.music.ui.theme.PastelMeshBackground
import com.hjz101.music.ui.theme.rememberArtworkPalette
import com.hjz101.music.ui.visuals.AgslAudioShaderStage
import com.hjz101.music.ui.visuals.AgslShaderSettingsSheet
import com.hjz101.music.ui.visuals.NowPlayingArchitecturePickerSheet
import com.hjz101.music.ui.visuals.Orbit360ArtworkStage
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

private val PageLabels = listOf("推荐", "歌曲", "歌词")

@Composable
fun NowPlayingSheet(
    state: PlaybackUiState,
    isFavorite: Boolean,
    isCached: Boolean,
    lyricOverrideStore: LyricOverrideStore,
    bookmarkStore: LongAudioBookmarkStore,
    metadataOverrideStore: LocalMetadataOverrideStore,
    onDismiss: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Long) -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onSelectQueueIndex: (Int) -> Unit,
    onRemoveQueueIndex: (Int) -> Unit,
    onToggleEq: (Boolean) -> Unit,
    onSelectEqPreset: (EqPreset) -> Unit,
    onEqBandChange: (Int, Int) -> Unit,
    onSetSleepTimer: (Int?) -> Unit,
    onDownloadCurrent: () -> Unit,
    onEnterLyricsPiP: () -> Unit,
    onOpenArtistDetail: (String) -> Unit,
    onRefreshLyrics: () -> Unit,
    onNotify: (String) -> Unit
) {
    val rawTrack = state.currentTrack ?: return
    val context = LocalContext.current
    val app = remember(context) { context.applicationContext as? MusicApplication }
    val metadataMap by metadataOverrideStore.overrides.collectAsState()
    val track = remember(rawTrack, metadataMap) { metadataOverrideStore.applyOverride(rawTrack) }

    val colors = LocalXinranColors.current
    val playerHazeState = remember { HazeState() }
    val artworkPalette = rememberArtworkPalette(track.artworkUrl)
    val scope = rememberCoroutineScope()

    // Wave 2A reactive state from MusicApplication
    val customTheme = app?.customThemeStore?.themeConfig?.collectAsState()?.value ?: CustomThemeConfig()
    val lyricStyle = app?.customThemeStore?.lyricStyle?.collectAsState()?.value ?: LyricStyleConfig()
    val experience = app?.customThemeStore?.experience?.collectAsState()?.value ?: AppExperienceConfig()
    val hasWallpaper = app?.customThemeStore?.hasWallpaper?.collectAsState()?.value ?: false
    val gesturesConfig = app?.customGesturesStore?.config?.collectAsState()?.value ?: CustomPlayerGesturesConfig()
    val phoneticConfig = app?.phoneticStore?.config?.collectAsState()?.value ?: LyricPhoneticConfig()
    val syncOffsets = app?.lyricSyncOffsetStore?.offsetsSec?.collectAsState()?.value ?: emptyMap()
    val liveTelemetry = app?.xinranAudioProcessor?.telemetry?.collectAsState()?.value ?: state.audioTelemetry
    val downloadTasks = app?.offlineDownloadManager?.tasks?.collectAsState()?.value ?: emptyMap()
    val favoriteTracks = app?.repository?.favorites?.collectAsState()?.value ?: emptyList()
    val historyEntries = app?.libraryStore?.history?.collectAsState()?.value ?: emptyList()
    val userPlaylists = app?.libraryStore?.playlists?.collectAsState()?.value ?: emptyList()
    val localTracks = app?.libraryStore?.localTracks?.collectAsState()?.value ?: emptyList()
    val autoRadioPrefs = app?.autoQueueRadioStore?.prefs?.collectAsState()?.value

    val dynamicAccent = remember(customTheme, artworkPalette, colors.accentPrimary) {
        if (customTheme.isEnabled) {
            CustomThemeConfig.parseHexColor(customTheme.primaryHex, colors.accentPrimary)
        } else {
            artworkPalette?.vibrant ?: colors.accentPrimary
        }
    }
    val dynamicSecondary = remember(customTheme, artworkPalette, colors.accentSecondary) {
        if (customTheme.isEnabled) {
            CustomThemeConfig.parseHexColor(customTheme.secondaryHex, colors.accentSecondary)
        } else {
            artworkPalette?.muted ?: colors.accentSecondary
        }
    }

    val telemetryBands = remember(liveTelemetry) {
        if (liveTelemetry.bandLevels.isNotEmpty() && liveTelemetry.bandLevels.any { it > 0.001f }) {
            liveTelemetry.bandLevels.toFloatArray()
        } else {
            null
        }
    }
    val telemetryEnergy = remember(liveTelemetry) {
        val rms = max(liveTelemetry.rmsLeft, liveTelemetry.rmsRight)
        if (rms > 0.001f) (rms * 2.2f).coerceIn(0.08f, 1f) else null
    }

    val currentDownloadTask: DownloadTaskRecord? = downloadTasks[track.stableKey]
    val isTrackDownloaded = isCached || currentDownloadTask?.state == DownloadState.COMPLETED

    // Lyrics resolution (LyricOverrideStore + LyricSyncOffsetStore real-time sync offset)
    val lyricOverrides by lyricOverrideStore.overrides.collectAsState()
    val currentLyricOverride = lyricOverrides[track.stableKey]
    val syncOffsetSec = syncOffsets[track.stableKey] ?: 0.0
    val baseDoc = remember(state.lyrics, currentLyricOverride) {
        lyricOverrideStore.resolveDocument(track.stableKey, state.lyrics)
    }
    val doc = remember(baseDoc, syncOffsetSec) {
        if (baseDoc == null || syncOffsetSec == 0.0 || !baseDoc.isSynced) {
            baseDoc
        } else {
            baseDoc.copy(
                lines = baseDoc.lines.map { line ->
                    line.copy(
                        timeSec = max(0.0, line.timeSec + syncOffsetSec),
                        endTimeSec = line.endTimeSec?.let { max(0.0, it + syncOffsetSec) },
                        words = line.words.map { w ->
                            val s = max(0.0, w.startSec + syncOffsetSec)
                            val e = max(s + 0.02, w.endSec + syncOffsetSec)
                            w.copy(startSec = s, endSec = e)
                        }
                    )
                }
            )
        }
    }
    val rawLyricForMetadata = remember(doc, currentLyricOverride) {
        currentLyricOverride?.customLrc?.takeIf { it.isNotBlank() }
            ?: doc?.lines?.joinToString("\n") { it.text }
    }
    val phoneticLines = remember(doc, phoneticConfig.mode) {
        if (doc == null || phoneticConfig.mode == LyricPhoneticMode.OFF) {
            emptyList()
        } else {
            LyricPhoneticAnnotator.annotateDocument(doc, phoneticConfig.mode)
        }
    }

    // 3-Page HorizontalPager (0 = 推荐, 1 = 歌曲 [default], 2 = 歌词)
    val pagerState = rememberPagerState(initialPage = 1, pageCount = { PageLabels.size })

    var isDragging by remember(track.stableKey) { mutableStateOf(false) }
    var dragPositionMs by remember(track.stableKey) { mutableFloatStateOf(0f) }

    // Page 2 Lyrics preferences
    var showLyricMiniCover by remember { mutableStateOf(true) }
    var karaokeEnabled by remember { mutableStateOf(true) }
    var showLyricToolsMenu by remember { mutableStateOf(false) }
    var showLyricFontStyleSheet by remember { mutableStateOf(false) }
    var showPhoneticSheet by remember { mutableStateOf(false) }
    var showTimelineEditorSheet by remember { mutableStateOf(false) }
    var showSpeechToLyricsSheet by remember { mutableStateOf(false) }
    var showFloatingLyricsSheet by remember { mutableStateOf(false) }
    var showLyricSourcePicker by remember { mutableStateOf(false) }
    var showCustomLrcEditor by remember { mutableStateOf(false) }
    var customLrcInput by remember(track.stableKey) { mutableStateOf(currentLyricOverride?.customLrc.orEmpty()) }

    // Top / Core modal states
    var showSourceSwitcher by remember { mutableStateOf(false) }
    var showQueue by remember { mutableStateOf(false) }
    var showMoreTools by remember { mutableStateOf(false) }
    var showVisualsSwitcher by remember { mutableStateOf(false) }
    var showArchitecturePicker by remember { mutableStateOf(false) }
    var showShaderSettings by remember { mutableStateOf(false) }
    var showThemeStudio by remember { mutableStateOf(false) }

    // Artist All Tracks Dialog state
    var artistDialogName by remember { mutableStateOf<String?>(null) }
    var artistDialogTracks by remember { mutableStateOf<List<Track>>(emptyList()) }

    // All Wave 1 Tool Sheets
    var showParametricEq by remember { mutableStateOf(false) }
    var showConvolverHeadTracking by remember { mutableStateOf(false) }
    var showPitchAbRepeat by remember { mutableStateOf(false) }
    var showStemsMixer by remember { mutableStateOf(false) }
    var showHiResDsdInspector by remember { mutableStateOf(false) }
    var showSystemEq by remember { mutableStateOf(false) }
    var showSmartDjCrossfade by remember { mutableStateOf(false) }
    var showAutoQueueRadio by remember { mutableStateOf(false) }
    var showAudiobookPodcast by remember { mutableStateOf(false) }
    var showBeatHaptics by remember { mutableStateOf(false) }
    var showAmbientMixer by remember { mutableStateOf(false) }
    var showBedsideClock by remember { mutableStateOf(false) }
    var showAlarmAndSleep by remember { mutableStateOf(false) }
    var showLanHandoff by remember { mutableStateOf(false) }
    var showLanWebRemote by remember { mutableStateOf(false) }
    var showDlnaCast by remember { mutableStateOf(false) }
    var showSyncRoom by remember { mutableStateOf(false) }
    var showLosslessSpectrogram by remember { mutableStateOf(false) }
    var showClipExport by remember { mutableStateOf(false) }
    var showKaraokeSingAlong by remember { mutableStateOf(false) }
    var showSongRecognition by remember { mutableStateOf(false) }
    var showCreditsCommentsMv by remember { mutableStateOf(false) }
    var showCustomGestures by remember { mutableStateOf(false) }
    var showSleepTimer by remember { mutableStateOf(false) }
    var showDrivingMode by remember { mutableStateOf(false) }
    var showLyricPoster by remember { mutableStateOf(false) }
    var showPomodoro by remember { mutableStateOf(false) }
    var showBookmarks by remember { mutableStateOf(false) }
    var showInspector by remember { mutableStateOf(false) }

    // Audiophile / SmartDJ UI state backed by MusicPlayerController
    val dsdOptions = app?.playerController?.dsdDecodeOptions?.collectAsState()?.value ?: DsdDecodeOptions()
    var inspectedHiRes by remember(track.stableKey) { mutableStateOf<HiResAudioInspection?>(null) }
    var stemsBackendMode by remember { mutableStateOf(StemsBackendMode.INSTANT_ON_DEVICE_DSP) }
    var stemsProgress by remember { mutableFloatStateOf(0f) }
    var isSeparatingStems by remember { mutableStateOf(false) }
    var demucsServerUrl by remember { mutableStateOf("http://192.168.1.100:8000") }
    var demucsStatusText by remember { mutableStateOf<String?>(null) }
    val smartDjConfig = app?.playerController?.smartDjConfig?.collectAsState()?.value ?: SmartDjCrossfadeConfig()

    val smoothPositionSec = rememberSmoothPositionSec(state.positionMs, state.isPlaying && !isDragging)
    val activeIdx = doc?.activeLineIndex(smoothPositionSec)
    val activeLyricLineText = if (doc != null && activeIdx != null) doc.lines.getOrNull(activeIdx)?.text else null
    val lyricListState = rememberLazyListState()

    LaunchedEffect(activeIdx, pagerState.currentPage) {
        if (pagerState.currentPage == 2 && activeIdx != null && activeIdx >= 0) {
            lyricListState.animateScrollToItem((activeIdx - 2).coerceAtLeast(0))
        }
    }

    // Build combined local + library track pool for recommendations & artist lookup
    val libraryPool = remember(state.queue, favoriteTracks, historyEntries, userPlaylists, localTracks) {
        buildList {
            addAll(state.queue)
            addAll(favoriteTracks)
            addAll(historyEntries.map { it.track })
            userPlaylists.forEach { addAll(it.tracks) }
            addAll(localTracks)
        }
    }
    val recentHistoryKeys = remember(historyEntries) {
        historyEntries.take(20).map { it.track.stableKey }.toSet()
    }
    val favoriteKeySet = remember(favoriteTracks) {
        favoriteTracks.map { it.stableKey }.toSet()
    }
    val bpmCacheMap = remember(app, track.stableKey) {
        app?.bpmAnalysisCache?.all() ?: emptyMap()
    }
    val currentBpm = remember(bpmCacheMap, track.stableKey) {
        bpmCacheMap[track.stableKey]
    }
    val nextTrack = state.queue.getOrNull(state.currentIndex + 1)
    val nextBpm = remember(bpmCacheMap, nextTrack?.stableKey) {
        nextTrack?.let { bpmCacheMap[it.stableKey] }
    }
    val relatedRecommendations = remember(track.stableKey, libraryPool, autoRadioPrefs?.mode, bpmCacheMap) {
        AutoQueueRadioEngine.recommendNext(
            seed = track,
            candidates = libraryPool,
            existingQueueKeys = emptySet(),
            recentHistoryKeys = recentHistoryKeys,
            mode = autoRadioPrefs?.mode ?: com.hjz101.music.smartplay.AutoQueueRadioMode.BALANCED_DISCOVERY,
            limit = 12,
            bpmCache = bpmCacheMap
        )
    }

    // Helper: open ArtistAllTracksDialog (fetches online + merges local pool)
    fun openArtistTracks(artistName: String) {
        val clean = artistName.trim()
        if (clean.isEmpty()) return
        if (app == null) {
            onOpenArtistDetail(clean)
            return
        }
        artistDialogName = clean
        artistDialogTracks = libraryPool
            .filter { it.artist.contains(clean, ignoreCase = true) }
            .distinctBy { it.stableKey }
        scope.launch {
            val fetched = runCatching {
                app.catalogService.fetchArtistTracks(
                    artistName = clean,
                    platformCode = track.platformCode,
                    localPool = libraryPool
                )
            }.getOrDefault(emptyList())
            if (artistDialogName == clean && fetched.isNotEmpty()) {
                artistDialogTracks = fetched
            }
        }
    }

    // Helper: trigger download via Wave 2A OfflineDownloadManager
    fun triggerTrackDownload() {
        if (app == null) {
            onDownloadCurrent()
            return
        }
        when (currentDownloadTask?.state) {
            DownloadState.DOWNLOADING, DownloadState.QUEUED -> {
                app.offlineDownloadManager.cancel(track.stableKey)
                onNotify("已取消下载「${track.title}」")
            }
            DownloadState.COMPLETED -> {
                onNotify("「${track.title}」已完成离线缓存")
            }
            else -> {
                app.offlineDownloadManager.enqueue(track, state.preferredQuality)
                onNotify("开始离线下载「${track.title}」(${state.preferredQuality.displayName})")
            }
        }
    }

    // Helper: execute configurable custom player gesture
    fun dispatchGestureAction(action: PlayerGestureAction) {
        when (action) {
            PlayerGestureAction.NONE -> Unit
            PlayerGestureAction.PLAY_PAUSE -> onTogglePlay()
            PlayerGestureAction.NEXT_TRACK -> onNext()
            PlayerGestureAction.PREVIOUS_TRACK -> onPrev()
            PlayerGestureAction.TOGGLE_FAVORITE -> onToggleFav()
            PlayerGestureAction.SEEK_FORWARD_15S ->
                onSeek((state.positionMs + 15_000L).coerceAtMost(state.durationMs.coerceAtLeast(1L)))
            PlayerGestureAction.SEEK_BACKWARD_15S ->
                onSeek((state.positionMs - 15_000L).coerceAtLeast(0L))
            PlayerGestureAction.OPEN_LYRICS -> scope.launch {
                val target = if (pagerState.currentPage == 2) 1 else 2
                pagerState.animateScrollToPage(target)
            }
            PlayerGestureAction.OPEN_QUEUE -> showQueue = true
            PlayerGestureAction.SHOW_EQUALIZER -> showParametricEq = true
            PlayerGestureAction.TOGGLE_BEDSIDE_CLOCK -> showBedsideClock = true
        }
    }

    // Helper: locate local/cached audio file for Hi-Res inspection or Stems
    fun resolveLocalFileForCurrentTrack(): File? {
        if (app == null) return null
        return app.offlineDownloadManager.completedFile(track.stableKey)
            ?: app.libraryStore.localCachedFile(track.stableKey)
            ?: app.streamCacheManager.completeCachedFile(track, state.preferredQuality)?.first
            ?: track.takeIf { it.sourceId == "local" && !it.id.contains("://") }?.id?.let(::File)?.takeIf { it.exists() }
    }

    LaunchedEffect(showHiResDsdInspector, track.stableKey) {
        if (showHiResDsdInspector) {
            inspectedHiRes = withContext(Dispatchers.IO) {
                resolveLocalFileForCurrentTrack()?.let { HiResFormatInspector.inspectFile(it) }
            }
        }
    }

    // Dispatch More Tools menu selections
    fun handleToolDestination(dest: NowPlayingToolDestination) {
        when (dest) {
            NowPlayingToolDestination.PARAMETRIC_EQ -> showParametricEq = true
            NowPlayingToolDestination.CONVOLVER_HEAD_TRACKING -> showConvolverHeadTracking = true
            NowPlayingToolDestination.PITCH_AB_REPEAT -> showPitchAbRepeat = true
            NowPlayingToolDestination.STEMS_MIXER -> showStemsMixer = true
            NowPlayingToolDestination.HIRES_DSD_INSPECTOR -> showHiResDsdInspector = true
            NowPlayingToolDestination.LOSSLESS_SPECTROGRAM -> showLosslessSpectrogram = true
            NowPlayingToolDestination.CLIP_EXPORT -> showClipExport = true
            NowPlayingToolDestination.KARAOKE_SING_ALONG -> showKaraokeSingAlong = true
            NowPlayingToolDestination.SYSTEM_EQ -> showSystemEq = true
            NowPlayingToolDestination.SMART_DJ_CROSSFADE -> showSmartDjCrossfade = true
            NowPlayingToolDestination.AUTO_QUEUE_RADIO -> showAutoQueueRadio = true
            NowPlayingToolDestination.AUDIOBOOK_PODCAST -> showAudiobookPodcast = true
            NowPlayingToolDestination.BOOKMARKS -> showBookmarks = true
            NowPlayingToolDestination.BEAT_HAPTICS -> showBeatHaptics = true
            NowPlayingToolDestination.AMBIENT_MIXER -> showAmbientMixer = true
            NowPlayingToolDestination.BEDSIDE_CLOCK -> showBedsideClock = true
            NowPlayingToolDestination.ALARM_AND_SLEEP -> showAlarmAndSleep = true
            NowPlayingToolDestination.DLNA_CAST -> showDlnaCast = true
            NowPlayingToolDestination.SYNC_ROOM -> showSyncRoom = true
            NowPlayingToolDestination.SONG_RECOGNITION -> showSongRecognition = true
            NowPlayingToolDestination.LAN_HANDOFF -> showLanHandoff = true
            NowPlayingToolDestination.LAN_WEB_REMOTE -> showLanWebRemote = true
            NowPlayingToolDestination.CREDITS_COMMENTS_MV -> showCreditsCommentsMv = true
            NowPlayingToolDestination.ARTIST_ALL_TRACKS -> openArtistTracks(track.artist)
            NowPlayingToolDestination.TRACK_INSPECTOR -> showInspector = true
            NowPlayingToolDestination.CUSTOM_GESTURES -> showCustomGestures = true
            NowPlayingToolDestination.VISUALS_SWITCHER -> showVisualsSwitcher = true
            NowPlayingToolDestination.THEME_STUDIO -> showThemeStudio = true
            NowPlayingToolDestination.DRIVING_MODE -> showDrivingMode = true
            NowPlayingToolDestination.POMODORO -> showPomodoro = true
        }
    }

    val isDarkSkinArchitecture = customTheme.layoutArchitecture in setOf(
        NowPlayingArchitecture.CLASSIC_VINYL_DECK,
        NowPlayingArchitecture.RETRO_TTPLAYER,
        NowPlayingArchitecture.EDITORIAL_MAGAZINE
    ) && pagerState.currentPage == 1

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false
        )
    ) {
        val dialogView = LocalView.current
        DisposableEffect(dialogView, pagerState.currentPage, showDrivingMode, showBedsideClock) {
            val keepAwake = pagerState.currentPage == 2 || showDrivingMode || showBedsideClock
            dialogView.keepScreenOn = keepAwake
            onDispose { dialogView.keepScreenOn = false }
        }

        CompositionLocalProvider(LocalHazeState provides playerHazeState) {
            Box(Modifier.fillMaxSize()) {
                // 1. Backdrop Layer: PastelMesh + Artwork Palette + Custom Wallpaper + 120Hz AGSL Audio Shader
                PastelMeshBackground(
                    modifier = Modifier
                        .fillMaxSize()
                        .hazeSource(playerHazeState)
                ) {
                    val wallpaperPath = app?.customThemeStore?.wallpaperPath
                    if (hasWallpaper && wallpaperPath != null) {
                        AsyncImage(
                            model = File(wallpaperPath),
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier
                                .fillMaxSize()
                                .alpha(customTheme.backgroundImageOpacity.toFloat().coerceIn(0.08f, 0.85f))
                        )
                    }
                    if (artworkPalette != null) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(
                                    Brush.verticalGradient(
                                        listOf(
                                            dynamicAccent.copy(alpha = if (colors.isDark) 0.34f else 0.18f),
                                            dynamicSecondary.copy(alpha = if (colors.isDark) 0.20f else 0.11f),
                                            Color.Transparent
                                        )
                                    )
                                )
                        )
                    }
                    if (experience.agslShaderPreset.isActive) {
                        AgslAudioShaderStage(
                            preset = experience.agslShaderPreset,
                            isPlaying = state.isPlaying,
                            primaryColor = dynamicAccent,
                            secondaryColor = dynamicSecondary,
                            spectrumBands = telemetryBands,
                            intensity = experience.agslIntensity,
                            highRefreshRate = experience.agslHighRefreshRate,
                            isActive = !showDrivingMode && !showBedsideClock,
                            modifier = Modifier
                                .fillMaxSize()
                                .alpha(if (colors.isDark || isDarkSkinArchitecture) 0.85f else 0.42f)
                        )
                    }
                    // Architecture dark veil on Song page when using classic dark skins
                    if (isDarkSkinArchitecture) {
                        val archBg = when (customTheme.layoutArchitecture) {
                            NowPlayingArchitecture.CLASSIC_VINYL_DECK ->
                                Brush.verticalGradient(listOf(Color(0xE81C1917), Color(0xF011100F), Color(0xEC231D18)))
                            NowPlayingArchitecture.RETRO_TTPLAYER ->
                                Brush.verticalGradient(listOf(Color(0xEC171C24), Color(0xF20E1218), Color(0xEE1B212B)))
                            NowPlayingArchitecture.EDITORIAL_MAGAZINE ->
                                Brush.verticalGradient(listOf(Color(0xCC0E1016), Color(0xEE0E1016)))
                            NowPlayingArchitecture.APPLE_MUSIC_FLUID ->
                                Brush.verticalGradient(listOf(Color.Transparent, Color.Transparent))
                        }
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(archBg)
                        )
                    }
                }

                // 2. Main 3-Page Scaffold
                val topPrimaryText = if (isDarkSkinArchitecture) Color(0xFFF8FAFC) else colors.textPrimary
                val topSecondaryText = if (isDarkSkinArchitecture) Color(0xFFB8C0D0) else colors.textSecondary

                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .statusBarsPadding()
                        .navigationBarsPadding()
                        .pointerInput(gesturesConfig) {
                            // Two-finger tap gesture detector
                            awaitPointerEventScope {
                                while (true) {
                                    val event = awaitPointerEvent()
                                    val pressed = event.changes.count { it.pressed }
                                    if (pressed == 2 && event.changes.all { it.pressed && !it.previousPressed }) {
                                        val act = gesturesConfig.actionFor(PlayerGestureTrigger.TWO_FINGER_TAP)
                                        if (act != PlayerGestureAction.NONE) {
                                            dispatchGestureAction(act)
                                        }
                                    }
                                }
                            }
                        }
                ) {
                    // Unified Top Bar: Dismiss | [推荐 | 歌曲 | 歌词] | Visuals | More
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = onDismiss) {
                            Icon(
                                Icons.Default.KeyboardArrowDown,
                                contentDescription = "收起播放器",
                                tint = topPrimaryText
                            )
                        }

                        // 3-Page Tabs (`推荐 | 歌曲 | 歌词`)
                        Row(
                            modifier = Modifier.weight(1f),
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            PageLabels.forEachIndexed { idx, label ->
                                val selected = pagerState.currentPage == idx
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(50))
                                        .clickable {
                                            scope.launch { pagerState.animateScrollToPage(idx) }
                                        }
                                        .padding(horizontal = 14.dp, vertical = 6.dp)
                                ) {
                                    Text(
                                        text = label,
                                        style = MaterialTheme.typography.titleSmall,
                                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                        color = if (selected) topPrimaryText else topSecondaryText.copy(alpha = 0.72f)
                                    )
                                    Spacer(Modifier.height(3.dp))
                                    Box(
                                        modifier = Modifier
                                            .width(if (selected) 16.dp else 0.dp)
                                            .height(2.5.dp)
                                            .clip(CircleShape)
                                            .background(if (selected) dynamicAccent else Color.Transparent)
                                    )
                                }
                            }
                        }

                        IconButton(onClick = { showVisualsSwitcher = true }) {
                            Icon(
                                Icons.Default.AutoAwesome,
                                contentDescription = "视觉形态与着色器",
                                tint = if (experience.agslShaderPreset.isActive) dynamicAccent else topSecondaryText
                            )
                        }
                        IconButton(onClick = { showMoreTools = true }) {
                            Icon(
                                Icons.Default.MoreHoriz,
                                contentDescription = "更多工具",
                                tint = topPrimaryText
                            )
                        }
                    }

                    // Playback Channel Badge & One-Tap Source / Quality / Speed Switcher Pill
                    val channelLabel = state.playbackChannelLabel.ifBlank {
                        state.activeResolverName ?: "智能通道"
                    }
                    val qualityShort = (state.activeQuality ?: state.preferredQuality).displayName
                    val speedOrPitchTag = buildString {
                        if (abs(state.playbackRate - 1.0f) >= 0.03f) {
                            append(String.format(Locale.US, "%.2gx", state.playbackRate))
                        }
                        if (abs(state.pitchSemitones) >= 0.05f) {
                            if (isNotEmpty()) append(" ")
                            append(String.format(Locale.US, "%+.1f半音", state.pitchSemitones))
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 2.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(50))
                                .background(
                                    if (isDarkSkinArchitecture) Color.White.copy(alpha = 0.12f)
                                    else dynamicAccent.copy(alpha = 0.14f)
                                )
                                .border(
                                    0.7.dp,
                                    dynamicAccent.copy(alpha = 0.32f),
                                    RoundedCornerShape(50)
                                )
                                .clickable { showSourceSwitcher = true }
                                .padding(horizontal = 12.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(if (state.isPlaying) Color(0xFF10B981) else dynamicAccent)
                            )
                            Text(
                                text = channelLabel,
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                color = if (isDarkSkinArchitecture) Color.White else dynamicAccent,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = "·",
                                style = MaterialTheme.typography.labelSmall,
                                color = topSecondaryText
                            )
                            Text(
                                text = qualityShort + if (state.qualityVerified) " ✓" else "",
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = topPrimaryText.copy(alpha = 0.88f),
                                maxLines = 1
                            )
                            if (speedOrPitchTag.isNotEmpty()) {
                                Text(
                                    text = "· $speedOrPitchTag",
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = dynamicSecondary,
                                    maxLines = 1
                                )
                            }
                            Text(
                                text = "▾",
                                style = MaterialTheme.typography.labelSmall,
                                color = topSecondaryText
                            )
                        }
                    }

                    // 3-Page HorizontalPager (Full-width smooth swipe, never fights Sliders or LazyColumns)
                    HorizontalPager(
                        state = pagerState,
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth(),
                        beyondViewportPageCount = 1
                    ) { page ->
                        when (page) {
                            0 -> NowPlayingRecommendPage(
                                track = track,
                                state = state,
                                rawLyricText = rawLyricForMetadata,
                                telemetry = liveTelemetry,
                                bpmText = currentBpm?.takeIf { it.isReliable }?.let { "${it.bpm.toInt()} BPM" },
                                recommendations = relatedRecommendations,
                                accentColor = dynamicAccent,
                                secondaryColor = dynamicSecondary,
                                onOpenArtist = { openArtistTracks(it) },
                                onOpenCreditsCommentsMv = { showCreditsCommentsMv = true },
                                onOpenSourceSwitcher = { showSourceSwitcher = true },
                                onOpenAutoQueueSettings = { showAutoQueueRadio = true },
                                onPlayRecommended = { tracks, index ->
                                    app?.playerController?.playTracks(tracks, index)
                                    onNotify("开始播放推荐曲目「${tracks[index].title}」")
                                },
                                onAddNext = { recTrack ->
                                    app?.playerController?.addNextInQueue(recTrack)
                                    onNotify("已将「${recTrack.title}」加入下一首播放")
                                }
                            )

                            1 -> NowPlayingSongPage(
                                track = track,
                                state = state,
                                architecture = customTheme.layoutArchitecture,
                                orbitStyle = experience.orbitVisualStyle,
                                motionArtworkFrame = experience.motionArtworkEnabled,
                                audioEnergy = telemetryEnergy,
                                spectrumBands = telemetryBands,
                                isFavorite = isFavorite,
                                isDownloaded = isTrackDownloaded,
                                downloadTask = currentDownloadTask,
                                isDragging = isDragging,
                                dragPositionMs = dragPositionMs,
                                accentColor = dynamicAccent,
                                secondaryColor = dynamicSecondary,
                                gesturesConfig = gesturesConfig,
                                onDragChange = { dragging, posMs ->
                                    isDragging = dragging
                                    dragPositionMs = posMs
                                },
                                onSeek = onSeek,
                                onTogglePlay = onTogglePlay,
                                onPrev = onPrev,
                                onNext = onNext,
                                onCycleMode = onCycleMode,
                                onToggleFav = onToggleFav,
                                onDownloadClick = { triggerTrackDownload() },
                                onTapArtist = { openArtistTracks(track.artist) },
                                onOpenQueue = { showQueue = true },
                                onOpenParametricEq = { showParametricEq = true },
                                onOpenStems = { showStemsMixer = true },
                                onOpenSleepAlarm = { showAlarmAndSleep = true },
                                onOpenAmbient = { showAmbientMixer = true },
                                onOpenVisualsSwitcher = { showVisualsSwitcher = true },
                                onOpenMoreTools = { showMoreTools = true },
                                onGestureAction = { dispatchGestureAction(it) }
                            )

                            2 -> NowPlayingLyricsPage(
                                track = track,
                                doc = doc,
                                phoneticLines = phoneticLines,
                                phoneticConfig = phoneticConfig,
                                lyricStyle = lyricStyle,
                                smoothPositionSec = smoothPositionSec,
                                activeIdx = activeIdx,
                                lyricListState = lyricListState,
                                syncOffsetSec = syncOffsetSec,
                                showMiniCover = showLyricMiniCover,
                                karaokeEnabled = karaokeEnabled,
                                isPlaying = state.isPlaying,
                                accentColor = dynamicAccent,
                                onToggleMiniCover = { showLyricMiniCover = !showLyricMiniCover },
                                onToggleKaraoke = { karaokeEnabled = !karaokeEnabled },
                                onTogglePlay = onTogglePlay,
                                onSeek = onSeek,
                                onTapArtist = { openArtistTracks(track.artist) },
                                onOpenFontStyleSheet = { showLyricFontStyleSheet = true },
                                onOpenLyricToolsMenu = { showLyricToolsMenu = true }
                            )
                        }
                    }
                }

                // 3. Thin Edge Swipe Gesture Zones (respects customGesturesStore without blocking HorizontalPager)
                val leftEdgeAction = gesturesConfig.actionFor(PlayerGestureTrigger.LEFT_EDGE_SWIPE)
                if (leftEdgeAction != PlayerGestureAction.NONE) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.CenterStart)
                            .width(18.dp)
                            .fillMaxHeight(0.55f)
                            .pointerInput(leftEdgeAction) {
                                var accum = 0f
                                detectHorizontalDragGestures(
                                    onDragStart = { accum = 0f },
                                    onDragEnd = {
                                        if (accum > 48f) dispatchGestureAction(leftEdgeAction)
                                    },
                                    onHorizontalDrag = { _, dragAmount -> accum += dragAmount }
                                )
                            }
                    )
                }
                val rightEdgeAction = gesturesConfig.actionFor(PlayerGestureTrigger.RIGHT_EDGE_SWIPE)
                if (rightEdgeAction != PlayerGestureAction.NONE) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.CenterEnd)
                            .width(18.dp)
                            .fillMaxHeight(0.55f)
                            .pointerInput(rightEdgeAction) {
                                var accum = 0f
                                detectHorizontalDragGestures(
                                    onDragStart = { accum = 0f },
                                    onDragEnd = {
                                        if (accum < -48f) dispatchGestureAction(rightEdgeAction)
                                    },
                                    onHorizontalDrag = { _, dragAmount -> accum += dragAmount }
                                )
                            }
                    )
                }
            }
        }
    }

    // ==================== Modal Sheets & Wave 1 Tool Dialogs ====================

    if (showSourceSwitcher) {
        PlaybackSourceAndQualitySheet(
            app = app,
            track = track,
            state = state,
            accentColor = dynamicAccent,
            onOpenPitchAndAb = { showPitchAbRepeat = true },
            onNotify = onNotify,
            onDismiss = { showSourceSwitcher = false }
        )
    }

    if (showQueue) {
        ExpandableQueueModalSheet(
            app = app,
            queue = state.queue,
            currentIndex = state.currentIndex,
            playMode = state.playMode,
            accentColor = dynamicAccent,
            onCycleMode = onCycleMode,
            onSelectIndex = { idx ->
                onSelectQueueIndex(idx)
                showQueue = false
            },
            onPlayNext = { nextItem ->
                app?.playerController?.addNextInQueue(nextItem)
                onNotify("已将「${nextItem.title}」移至下一首播放")
            },
            onRemoveIndex = onRemoveQueueIndex,
            onClearOthers = {
                val cur = state.currentTrack
                if (cur != null) {
                    app?.playerController?.playTracks(listOf(cur), 0)
                    onNotify("已清空其它队列曲目")
                }
            },
            onOpenAutoQueueSettings = {
                showQueue = false
                showAutoQueueRadio = true
            },
            onDismiss = { showQueue = false }
        )
    }

    if (showMoreTools) {
        NowPlayingMoreToolsSheet(
            accentColor = dynamicAccent,
            secondaryColor = dynamicSecondary,
            onSelectTool = { handleToolDestination(it) },
            onDismiss = { showMoreTools = false }
        )
    }

    if (showVisualsSwitcher && app != null) {
        NowPlayingVisualsSwitcherSheet(
            store = app.customThemeStore,
            accentColor = dynamicAccent,
            onOpenFullArchitecturePicker = { showArchitecturePicker = true },
            onOpenFullShaderSettings = { showShaderSettings = true },
            onOpenThemeStudio = { showThemeStudio = true },
            onDismiss = { showVisualsSwitcher = false }
        )
    }

    if (showArchitecturePicker && app != null) {
        NowPlayingArchitecturePickerSheet(
            store = app.customThemeStore,
            accentPrimary = dynamicAccent,
            accentSecondary = dynamicSecondary,
            onDismiss = { showArchitecturePicker = false }
        )
    }

    if (showShaderSettings && app != null) {
        AgslShaderSettingsSheet(
            store = app.customThemeStore,
            primaryColor = dynamicAccent,
            secondaryColor = dynamicSecondary,
            onDismiss = { showShaderSettings = false }
        )
    }

    if (showThemeStudio && app != null) {
        CustomThemeStudioSheet(
            store = app.customThemeStore,
            onDismiss = { showThemeStudio = false },
            onNotify = onNotify
        )
    }

    if (showLyricFontStyleSheet && app != null) {
        GlobalFontAndLyricStyleSheet(
            store = app.customThemeStore,
            onDismiss = { showLyricFontStyleSheet = false }
        )
    }

    if (showLyricToolsMenu) {
        LyricToolsExpandableSheet(
            syncOffsetSec = syncOffsetSec,
            phoneticModeLabel = phoneticConfig.mode.displayName,
            hasLyrics = doc != null && doc.lines.isNotEmpty(),
            accentColor = dynamicAccent,
            onNudgeOffset = { delta ->
                scope.launch {
                    val next = app?.lyricSyncOffsetStore?.nudgeOffset(track.stableKey, delta)
                        ?: ((currentLyricOverride?.offsetSec ?: 0.0) + delta).also {
                            lyricOverrideStore.setOffset(track.stableKey, it)
                        }
                    onNotify(String.format(Locale.US, "歌词时间偏移：%+.1fs", next))
                }
            },
            onResetOffset = {
                scope.launch {
                    app?.lyricSyncOffsetStore?.setOffset(track.stableKey, 0.0)
                    lyricOverrideStore.setOffset(track.stableKey, 0.0)
                    onNotify("已重置歌词时间偏移")
                }
            },
            onOpenPhonetics = { showLyricToolsMenu = false; showPhoneticSheet = true },
            onOpenTimelineEditor = { showLyricToolsMenu = false; showTimelineEditorSheet = true },
            onOpenSpeechToLyrics = { showLyricToolsMenu = false; showSpeechToLyricsSheet = true },
            onOpenFloatingLyrics = { showLyricToolsMenu = false; showFloatingLyricsSheet = true },
            onOpenPiPLyrics = { showLyricToolsMenu = false; onEnterLyricsPiP() },
            onOpenSharePoster = {
                showLyricToolsMenu = false
                if (doc != null && doc.lines.isNotEmpty()) showLyricPoster = true
            },
            onOpenLyricSourcePicker = { showLyricToolsMenu = false; showLyricSourcePicker = true },
            onRefreshLyrics = { showLyricToolsMenu = false; onRefreshLyrics() },
            onOpenCustomLrc = { showLyricToolsMenu = false; showCustomLrcEditor = true },
            onDismiss = { showLyricToolsMenu = false }
        )
    }

    if (showLyricSourcePicker) {
        LyricSourcePickerSheet(
            track = track,
            lyricOverrideStore = lyricOverrideStore,
            catalogService = app?.catalogService,
            pluginRepository = app?.repository,
            playerController = app?.playerController,
            onApplied = {
                app?.playerController?.refreshActiveLyrics()
                onNotify("已应用新词源并刷新歌词")
            },
            onDismiss = { showLyricSourcePicker = false }
        )
    }

    if (showPhoneticSheet && app != null) {
        val sampleLine = doc?.lines?.firstOrNull { it.text.isNotBlank() }?.text
            ?: "君の名は / 사랑해요 / 唔該晒"
        LyricPhoneticSettingsSheet(
            store = app.phoneticStore,
            sampleLine = sampleLine,
            onDismiss = { showPhoneticSheet = false }
        )
    }

    if (showTimelineEditorSheet) {
        val editDoc = doc ?: LyricDocument(lines = emptyList(), isSynced = true)
        LyricTimelineEditorSheet(
            document = editDoc,
            trackTitle = track.title,
            trackArtist = track.artist,
            initialOffsetSec = syncOffsetSec,
            onSaveLrc = { lrcContent, newOffset ->
                scope.launch {
                    lyricOverrideStore.setCustomLrc(track.stableKey, lrcContent)
                    app?.lyricSyncOffsetStore?.setOffset(track.stableKey, newOffset)
                    onNotify("已保存歌词时间轴修改")
                }
                showTimelineEditorSheet = false
            },
            onExportSrt = { srt ->
                if (srt.isNotBlank()) onNotify("已生成 SRT 字幕（${srt.length} 字符）")
            },
            onDismiss = { showTimelineEditorSheet = false }
        )
    }

    if (showSpeechToLyricsSheet && app != null) {
        SpeechToLyricsSheet(
            service = app.speechToLyricsService,
            trackTitle = track.title,
            trackArtist = track.artist,
            playbackPositionProvider = { state.positionMs / 1000.0 },
            onApplyLrc = { generatedLrc ->
                scope.launch {
                    lyricOverrideStore.setCustomLrc(track.stableKey, generatedLrc)
                    onNotify("已应用语音转写 LRC 歌词")
                }
                showSpeechToLyricsSheet = false
            },
            onDismiss = { showSpeechToLyricsSheet = false }
        )
    }

    if (showFloatingLyricsSheet && app != null) {
        FloatingLyricsControlsSheet(
            controller = app.floatingLyricsController,
            onDismiss = { showFloatingLyricsSheet = false }
        )
    }

    if (artistDialogName != null) {
        ArtistAllTracksDialog(
            artistName = artistDialogName!!,
            tracks = artistDialogTracks,
            favoriteTrackKeys = favoriteKeySet,
            currentTrackKey = track.stableKey,
            onPlayTracks = { tracks, index ->
                app?.playerController?.playTracks(tracks, index)
                artistDialogName = null
            },
            onToggleTrackFavorite = { clicked ->
                scope.launch { app?.repository?.toggleFavorite(clicked) }
            },
            onDismiss = { artistDialogName = null }
        )
    }

    // DSP & Audiophile Sheets
    if (showParametricEq && app != null) {
        ParametricEqAndSpatialSheet(
            processor = app.xinranAudioProcessor,
            onDismiss = { showParametricEq = false }
        )
    }

    if (showConvolverHeadTracking && app != null) {
        ConvolverAndHeadTrackingSheet(
            processor = app.xinranAudioProcessor,
            headTrackingService = app.headTrackingSpatialService,
            onPickCustomWavIr = { onNotify("可在设置中导入自定义 WAV 脉冲响应文件") },
            onDismiss = { showConvolverHeadTracking = false }
        )
    }

    if (showPitchAbRepeat && app != null) {
        PitchAndAbRepeatSheet(
            store = app.playbackPrecisionStore,
            currentTrackKey = track.stableKey,
            currentPositionMs = state.positionMs,
            trackDurationMs = state.durationMs,
            onApplyPitch = { cfg ->
                app.playerController.setPlaybackSpeedAndPitch(
                    state.playbackRate,
                    cfg.totalSemitones.toFloat()
                )
            },
            onSeekToMs = onSeek,
            onDismiss = { showPitchAbRepeat = false }
        )
    }

    if (showStemsMixer && app != null) {
        StemsMixerLabSheet(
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
                    demucsStatusText = "正在连接 Demucs 服务端…"
                    val res = app.demucsHttpClient.checkHealth(demucsServerUrl)
                    demucsStatusText = res.fold(
                        onSuccess = { "在线 · 模型 ${it.model}" },
                        onFailure = { "连接失败：${it.message}" }
                    )
                }
            },
            onStartSeparate = {
                if (!isSeparatingStems) {
                    scope.launch {
                        val localFile = resolveLocalFileForCurrentTrack()
                        if (localFile == null) {
                            onNotify("请先离线下载当前曲目或播放本地 WAV 音频后再分轨")
                            return@launch
                        }
                        isSeparatingStems = true
                        stemsProgress = 0.05f
                        val outDir = File(context.cacheDir, "stems/${track.stableKey.hashCode()}")
                        val result = runCatching {
                            val separated = if (stemsBackendMode == StemsBackendMode.SELF_HOSTED_DEMUCS) {
                                app.demucsHttpClient.separateAndDownload(
                                    baseUrl = demucsServerUrl,
                                    apiToken = null,
                                    audioFile = localFile,
                                    trackKey = track.stableKey,
                                    outputDir = outDir,
                                    onProgress = { stemsProgress = it }
                                )
                            } else {
                                app.stemsSeparationEngine.separateWavFileToDir(
                                    sourceWav = localFile,
                                    trackKey = track.stableKey,
                                    outputDir = outDir,
                                    onProgress = { stemsProgress = it }
                                )
                            }
                            withContext(Dispatchers.IO) {
                                app.stemMixer.loadStemsFromFiles(separated)
                            }
                            separated
                        }
                        isSeparatingStems = false
                        result.fold(
                            onSuccess = { files ->
                                stemsProgress = 1f
                                onNotify("分轨完成（${files.files.size} 轨）并已载入混音器，点击播放即可试听")
                            },
                            onFailure = { err ->
                                stemsProgress = 0f
                                onNotify("分轨提示：${err.message ?: "请使用本地 WAV 或 Demucs 服务端"}")
                            }
                        )
                    }
                }
            },
            onDismiss = { showStemsMixer = false }
        )
    }

    if (showHiResDsdInspector) {
        val dsdCacheDir = remember(context) { File(context.cacheDir, "dsd_pcm_cache") }
        var cachedWavCount by remember(showHiResDsdInspector) { mutableIntStateOf(0) }
        LaunchedEffect(showHiResDsdInspector, dsdCacheDir) {
            cachedWavCount = withContext(Dispatchers.IO) {
                dsdCacheDir.listFiles()?.count { it.extension.equals("wav", ignoreCase = true) } ?: 0
            }
        }
        HiResAndDsdInspectorSheet(
            options = dsdOptions,
            inspectedAudio = inspectedHiRes,
            cachedWavCount = cachedWavCount,
            onOptionsChange = { app?.playerController?.setDsdDecodeOptions(it.clamped()) },
            onInspectLocalFile = {
                scope.launch {
                    val found = withContext(Dispatchers.IO) {
                        resolveLocalFileForCurrentTrack()?.let { HiResFormatInspector.inspectFile(it) }
                    }
                    inspectedHiRes = found
                    if (found == null) {
                        onNotify("当前为在线流媒体，请播放本地 DSD/FLAC/APE/WV/OGG 文件检测")
                    }
                }
            },
            onClearDsdCache = {
                scope.launch {
                    withContext(Dispatchers.IO) {
                        dsdCacheDir.listFiles()?.forEach { it.delete() }
                    }
                    cachedWavCount = 0
                    onNotify("已清理 DSD 软解缓存")
                }
            },
            onDismiss = { showHiResDsdInspector = false }
        )
    }

    if (showSystemEq) {
        EqualizerSheetDialog(
            state = state,
            onToggleEq = onToggleEq,
            onSelectPreset = onSelectEqPreset,
            onBandChange = onEqBandChange,
            onDismiss = { showSystemEq = false }
        )
    }

    // SmartPlay Sheets
    if (showSmartDjCrossfade) {
        val previewPlan = remember(smartDjConfig, currentBpm, nextBpm, state.durationMs) {
            BpmAndBeatMixAnalyzer.planSmartCrossfade(
                outgoing = currentBpm,
                incoming = nextBpm,
                outgoingDurationSec = (state.durationMs / 1000.0).coerceAtLeast(30.0),
                config = smartDjConfig
            )
        }
        SmartDjCrossfadeSheet(
            config = smartDjConfig,
            currentBpm = currentBpm,
            nextBpm = nextBpm,
            previewPlan = previewPlan,
            onConfigChange = { app?.playerController?.setSmartDjConfig(it) },
            onDismiss = { showSmartDjCrossfade = false }
        )
    }

    if (showAutoQueueRadio && app != null) {
        AutoQueueRadioSheet(
            store = app.autoQueueRadioStore,
            previewCandidates = relatedRecommendations.take(8),
            onEnqueueNow = {
                val picks = relatedRecommendations.take(autoRadioPrefs?.batchSize ?: 5)
                if (picks.isNotEmpty()) {
                    picks.asReversed().forEach { app.playerController.addNextInQueue(it.track) }
                    app.autoQueueRadioStore.recordEnqueueSummary(picks.size, picks.first().reason)
                    onNotify("已向队列续排 ${picks.size} 首相似曲目")
                } else {
                    onNotify("暂无可续排的相似曲目")
                }
            },
            onDismiss = { showAutoQueueRadio = false }
        )
    }

    if (showAudiobookPodcast && app != null) {
        val chapters = remember(track.stableKey) {
            app.audiobookPodcastService.getChapters(track.stableKey)
        }
        AudiobookPodcastProSheet(
            service = app.audiobookPodcastService,
            currentTrack = track,
            currentPositionSec = state.positionMs / 1000.0,
            chapters = chapters,
            onJumpToChapter = { ch -> onSeek((ch.startSec * 1000.0).toLong()) },
            onApplySpeed = { rate ->
                app.playerController.setPlaybackSpeedAndPitch(rate, state.pitchSemitones)
                onNotify("播客倍速已设为 ${String.format(Locale.US, "%.2gx", rate)}")
            },
            onDismiss = { showAudiobookPodcast = false }
        )
    }

    // Hardware, Sleep, Sync & Social Sheets
    if (showBeatHaptics && app != null) {
        BeatHapticsSheet(
            engine = app.beatHapticsEngine,
            onDismiss = { showBeatHaptics = false }
        )
    }

    if (showAmbientMixer && app != null) {
        AmbientSoundMixerSheet(
            mixer = app.ambientSoundMixer,
            onDismiss = { showAmbientMixer = false }
        )
    }

    if (showBedsideClock) {
        BedsideVinylClockSheet(
            currentTrack = track,
            isPlaying = state.isPlaying,
            activeLyricLine = activeLyricLineText,
            onTogglePlayPause = onTogglePlay,
            onNext = onNext,
            onPrevious = onPrev,
            onDismiss = { showBedsideClock = false }
        )
    }

    if (showAlarmAndSleep && app != null) {
        MusicAlarmAndSleepSheet(
            service = app.musicAlarmAndSleepService,
            onNotify = onNotify,
            onDismiss = { showAlarmAndSleep = false }
        )
    }

    if (showLanHandoff && app != null) {
        LanDeviceHandoffSheet(
            service = app.lanHandoffService,
            currentTrack = track,
            currentPositionSec = state.positionMs / 1000.0,
            onNotify = onNotify,
            onDismiss = { showLanHandoff = false }
        )
    }

    if (showLanWebRemote && app != null) {
        LanWebRemoteSheet(
            server = app.lanWebRemoteServer,
            onDismiss = { showLanWebRemote = false }
        )
    }

    if (showDlnaCast && app != null) {
        DlnaCastSheet(
            service = app.dlnaCastService,
            currentTrack = track,
            currentPositionSec = state.positionMs / 1000.0,
            resolveStreamUrlForTrack = { target ->
                when {
                    target.sourceId == "direct_url" || target.sourceId == "remote" -> target.id
                    target.sourceId == PodcastRadioService.SOURCE_ID -> PodcastRadioService.extractStreamUrl(target)
                    else -> app.repository.resolveMedia(target, state.preferredQuality)?.url
                }
            },
            onNotify = onNotify,
            onDismiss = { showDlnaCast = false }
        )
    }

    if (showSyncRoom && app != null) {
        SyncRoomSheet(
            service = app.syncRoomService,
            currentTrack = track,
            currentPositionSec = state.positionMs / 1000.0,
            isPlaying = state.isPlaying,
            onNotify = onNotify,
            onDismiss = { showSyncRoom = false }
        )
    }

    if (showLosslessSpectrogram) {
        val localAudioFile = remember(track.stableKey, showLosslessSpectrogram) {
            resolveLocalFileForCurrentTrack()
        }
        val localAudioUri = remember(track.stableKey, showLosslessSpectrogram) {
            track.takeIf { it.sourceId == "local" && it.id.contains("://") }?.id?.let(android.net.Uri::parse)
        }
        LosslessSpectrogramSheet(
            track = track,
            audioFile = localAudioFile,
            audioUri = localAudioUri,
            onDismiss = { showLosslessSpectrogram = false }
        )
    }

    if (showClipExport) {
        val localAudioFile = remember(track.stableKey, showClipExport) {
            resolveLocalFileForCurrentTrack()
        }
        val localAudioUri = remember(track.stableKey, showClipExport) {
            track.takeIf { it.sourceId == "local" && it.id.contains("://") }?.id?.let(android.net.Uri::parse)
        }
        ClipExportSheet(
            track = track,
            sourceFile = localAudioFile,
            sourceUri = localAudioUri,
            totalDurationMs = state.durationMs.takeIf { it > 0L }
                ?: (((track.durationSec ?: 180.0) * 1000.0).toLong().coerceAtLeast(15_000L)),
            onPreviewFromMs = { ms -> onSeek(ms) },
            onDismiss = { showClipExport = false }
        )
    }

    if (showKaraokeSingAlong && app != null) {
        KaraokeSingAlongSheet(
            engine = app.karaokeSingAlongEngine,
            track = track,
            lyrics = doc,
            currentPositionMs = state.positionMs,
            isBackingPlaying = state.isPlaying,
            onToggleBackingPlayPause = onTogglePlay,
            onDismiss = { showKaraokeSingAlong = false }
        )
    }

    if (showSongRecognition && app != null) {
        val indexableTracks = remember(showSongRecognition) {
            buildList {
                app.libraryStore.cachedTracks.value.forEach { entry ->
                    val f = File(entry.localPath)
                    if (f.exists()) add(entry.track to f)
                }
                app.libraryStore.localTracks.value.forEach { lt ->
                    if (!lt.id.contains("://")) {
                        val f = File(lt.id)
                        if (f.exists()) add(lt to f)
                    }
                }
            }
        }
        SongRecognitionSheet(
            service = app.songRecognitionService,
            indexableLocalTracks = indexableTracks,
            onPlayTracks = { tracks ->
                if (tracks.isNotEmpty()) {
                    app.playerController.playTracks(tracks, 0)
                    showSongRecognition = false
                }
            },
            onSearchQuery = { query ->
                showSongRecognition = false
                onNotify("已识别曲目：$query")
            },
            onDismiss = { showSongRecognition = false }
        )
    }

    if (showCreditsCommentsMv && app != null) {
        TrackCreditsCommentsMvSheet(
            track = track,
            rawLyric = rawLyricForMetadata,
            service = app.trackMetadataService,
            onDismiss = { showCreditsCommentsMv = false }
        )
    }

    if (showCustomGestures && app != null) {
        CustomPlayerGesturesSheet(
            store = app.customGesturesStore,
            onDismiss = { showCustomGestures = false }
        )
    }

    if (showSleepTimer) {
        SleepTimerSheetDialog(
            remainingSec = state.sleepTimerRemainingSec,
            onSelectMinutes = onSetSleepTimer,
            onDismiss = { showSleepTimer = false }
        )
    }

    if (showDrivingMode) {
        DrivingModeDialog(
            state = state,
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onDismiss = { showDrivingMode = false }
        )
    }

    if (showLyricPoster && doc != null) {
        LyricSharePosterDialog(
            track = track,
            lines = doc.lines,
            onDismiss = { showLyricPoster = false }
        )
    }

    if (showPomodoro) {
        FocusPomodoroDialog(
            isMusicPlaying = state.isPlaying,
            onToggleMusic = onTogglePlay,
            onDismiss = { showPomodoro = false }
        )
    }

    if (showBookmarks) {
        BookmarksSheetDialog(
            currentTrack = track,
            currentPositionMs = state.positionMs,
            bookmarkStore = bookmarkStore,
            onJumpToMs = onSeek,
            onDismiss = { showBookmarks = false }
        )
    }

    if (showInspector) {
        TrackInspectorDialog(
            track = rawTrack,
            overrideStore = metadataOverrideStore,
            onSaved = onNotify,
            onDismiss = { showInspector = false }
        )
    }

    if (showCustomLrcEditor) {
        AlertDialog(
            onDismissRequest = { showCustomLrcEditor = false },
            title = { Text("自定义 LRC 歌词覆盖") },
            text = {
                OutlinedTextField(
                    value = customLrcInput,
                    onValueChange = { customLrcInput = it },
                    minLines = 5,
                    maxLines = 9,
                    placeholder = { Text("[00:12.00]粘贴自定义 LRC 歌词...") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showCustomLrcEditor = false
                        scope.launch {
                            lyricOverrideStore.setCustomLrc(track.stableKey, customLrcInput)
                            onNotify("已更新当前曲目歌词")
                        }
                    }
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showCustomLrcEditor = false }) { Text("取消") }
            }
        )
    }
}

// ==================== Page 1: Song Page (4 Architecture Skins, ZERO Inline Lyrics) ====================

@Composable
private fun NowPlayingSongPage(
    track: Track,
    state: PlaybackUiState,
    architecture: NowPlayingArchitecture,
    orbitStyle: OrbitVisualStyle,
    motionArtworkFrame: Boolean,
    audioEnergy: Float?,
    spectrumBands: FloatArray?,
    isFavorite: Boolean,
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    isDragging: Boolean,
    dragPositionMs: Float,
    accentColor: Color,
    secondaryColor: Color,
    gesturesConfig: CustomPlayerGesturesConfig,
    onDragChange: (Boolean, Float) -> Unit,
    onSeek: (Long) -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onDownloadClick: () -> Unit,
    onTapArtist: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenParametricEq: () -> Unit,
    onOpenStems: () -> Unit,
    onOpenSleepAlarm: () -> Unit,
    onOpenAmbient: () -> Unit,
    onOpenVisualsSwitcher: () -> Unit,
    onOpenMoreTools: () -> Unit,
    onGestureAction: (PlayerGestureAction) -> Unit
) {
    val swipeUpAction = gesturesConfig.actionFor(PlayerGestureTrigger.SWIPE_UP)
    val swipeDownAction = gesturesConfig.actionFor(PlayerGestureTrigger.SWIPE_DOWN)
    val verticalGestureModifier = if (swipeUpAction != PlayerGestureAction.NONE || swipeDownAction != PlayerGestureAction.NONE) {
        Modifier.pointerInput(swipeUpAction, swipeDownAction) {
            var totalDy = 0f
            detectVerticalDragGestures(
                onDragStart = { totalDy = 0f },
                onDragEnd = {
                    when {
                        totalDy < -90f && swipeUpAction != PlayerGestureAction.NONE -> onGestureAction(swipeUpAction)
                        totalDy > 90f && swipeDownAction != PlayerGestureAction.NONE -> onGestureAction(swipeDownAction)
                    }
                },
                onVerticalDrag = { _, dragAmount -> totalDy += dragAmount }
            )
        }
    } else {
        Modifier
    }

    val coverGestureModifier = Modifier.pointerInput(gesturesConfig) {
        detectTapGestures(
            onDoubleTap = {
                val act = gesturesConfig.actionFor(PlayerGestureTrigger.COVER_DOUBLE_TAP)
                if (act != PlayerGestureAction.NONE) onGestureAction(act)
            },
            onLongPress = {
                val act = gesturesConfig.actionFor(PlayerGestureTrigger.COVER_LONG_PRESS)
                if (act != PlayerGestureAction.NONE) onGestureAction(act)
            }
        )
    }

    val dur = state.durationMs.coerceAtLeast(1L)
    val sliderValue = if (isDragging) {
        dragPositionMs.coerceIn(0f, dur.toFloat())
    } else {
        state.positionMs.coerceIn(0L, dur).toFloat()
    }

    when (architecture) {
        NowPlayingArchitecture.APPLE_MUSIC_FLUID -> SongPageFluidLayout(
            track = track,
            state = state,
            orbitStyle = orbitStyle,
            motionArtworkFrame = motionArtworkFrame,
            audioEnergy = audioEnergy,
            spectrumBands = spectrumBands,
            isFavorite = isFavorite,
            isDownloaded = isDownloaded,
            downloadTask = downloadTask,
            sliderValue = sliderValue,
            durationMs = dur,
            accentColor = accentColor,
            secondaryColor = secondaryColor,
            rootModifier = verticalGestureModifier,
            coverGestureModifier = coverGestureModifier,
            onSliderChange = { onDragChange(true, it) },
            onSliderFinished = {
                onDragChange(false, sliderValue)
                onSeek(sliderValue.toLong())
            },
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onCycleMode = onCycleMode,
            onToggleFav = onToggleFav,
            onDownloadClick = onDownloadClick,
            onTapArtist = onTapArtist,
            onOpenQueue = onOpenQueue,
            onOpenParametricEq = onOpenParametricEq,
            onOpenStems = onOpenStems,
            onOpenSleepAlarm = onOpenSleepAlarm,
            onOpenAmbient = onOpenAmbient,
            onOpenVisualsSwitcher = onOpenVisualsSwitcher,
            onOpenMoreTools = onOpenMoreTools
        )

        NowPlayingArchitecture.CLASSIC_VINYL_DECK -> SongPageVinylDeckLayout(
            track = track,
            state = state,
            isFavorite = isFavorite,
            isDownloaded = isDownloaded,
            downloadTask = downloadTask,
            sliderValue = sliderValue,
            durationMs = dur,
            accentColor = accentColor,
            rootModifier = verticalGestureModifier,
            coverGestureModifier = coverGestureModifier,
            onSliderChange = { onDragChange(true, it) },
            onSliderFinished = {
                onDragChange(false, sliderValue)
                onSeek(sliderValue.toLong())
            },
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onCycleMode = onCycleMode,
            onToggleFav = onToggleFav,
            onDownloadClick = onDownloadClick,
            onTapArtist = onTapArtist,
            onOpenQueue = onOpenQueue,
            onOpenParametricEq = onOpenParametricEq,
            onOpenStems = onOpenStems,
            onOpenSleepAlarm = onOpenSleepAlarm,
            onOpenVisualsSwitcher = onOpenVisualsSwitcher,
            onOpenMoreTools = onOpenMoreTools
        )

        NowPlayingArchitecture.RETRO_TTPLAYER -> SongPageRetroTTPlayerLayout(
            track = track,
            state = state,
            orbitStyle = orbitStyle,
            audioEnergy = audioEnergy,
            spectrumBands = spectrumBands,
            isFavorite = isFavorite,
            isDownloaded = isDownloaded,
            downloadTask = downloadTask,
            sliderValue = sliderValue,
            durationMs = dur,
            accentColor = accentColor,
            secondaryColor = secondaryColor,
            rootModifier = verticalGestureModifier,
            coverGestureModifier = coverGestureModifier,
            onSliderChange = { onDragChange(true, it) },
            onSliderFinished = {
                onDragChange(false, sliderValue)
                onSeek(sliderValue.toLong())
            },
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onCycleMode = onCycleMode,
            onToggleFav = onToggleFav,
            onDownloadClick = onDownloadClick,
            onTapArtist = onTapArtist,
            onOpenQueue = onOpenQueue,
            onOpenParametricEq = onOpenParametricEq,
            onOpenVisualsSwitcher = onOpenVisualsSwitcher,
            onOpenMoreTools = onOpenMoreTools
        )

        NowPlayingArchitecture.EDITORIAL_MAGAZINE -> SongPageEditorialMagazineLayout(
            track = track,
            state = state,
            orbitStyle = orbitStyle,
            audioEnergy = audioEnergy,
            spectrumBands = spectrumBands,
            isFavorite = isFavorite,
            isDownloaded = isDownloaded,
            downloadTask = downloadTask,
            sliderValue = sliderValue,
            durationMs = dur,
            accentColor = accentColor,
            secondaryColor = secondaryColor,
            rootModifier = verticalGestureModifier,
            coverGestureModifier = coverGestureModifier,
            onSliderChange = { onDragChange(true, it) },
            onSliderFinished = {
                onDragChange(false, sliderValue)
                onSeek(sliderValue.toLong())
            },
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onCycleMode = onCycleMode,
            onToggleFav = onToggleFav,
            onDownloadClick = onDownloadClick,
            onTapArtist = onTapArtist,
            onOpenQueue = onOpenQueue,
            onOpenParametricEq = onOpenParametricEq,
            onOpenVisualsSwitcher = onOpenVisualsSwitcher,
            onOpenMoreTools = onOpenMoreTools
        )
    }
}

@Composable
private fun SongPageFluidLayout(
    track: Track,
    state: PlaybackUiState,
    orbitStyle: OrbitVisualStyle,
    motionArtworkFrame: Boolean,
    audioEnergy: Float?,
    spectrumBands: FloatArray?,
    isFavorite: Boolean,
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    sliderValue: Float,
    durationMs: Long,
    accentColor: Color,
    secondaryColor: Color,
    rootModifier: Modifier,
    coverGestureModifier: Modifier,
    onSliderChange: (Float) -> Unit,
    onSliderFinished: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onDownloadClick: () -> Unit,
    onTapArtist: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenParametricEq: () -> Unit,
    onOpenStems: () -> Unit,
    onOpenSleepAlarm: () -> Unit,
    onOpenAmbient: () -> Unit,
    onOpenVisualsSwitcher: () -> Unit,
    onOpenMoreTools: () -> Unit
) {
    val colors = LocalXinranColors.current
    val coverScale by animateFloatAsState(
        targetValue = if (state.isPlaying) 1.0f else 0.92f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "fluid_cover_scale"
    )

    Column(
        modifier = rootModifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Spacer(Modifier.weight(0.55f))

        // 360° surround visualizer AROUND the cover — tapping triggers ripple/sparkle burst, NEVER jumps to lyrics
        Box(
            modifier = coverGestureModifier
                .graphicsLayer { scaleX = coverScale; scaleY = coverScale },
            contentAlignment = Alignment.Center
        ) {
            Orbit360ArtworkStage(
                artworkUrl = track.artworkUrl,
                style = orbitStyle,
                isPlaying = state.isPlaying,
                primaryColor = accentColor,
                secondaryColor = secondaryColor,
                artworkSize = 224.dp,
                stageSize = 312.dp,
                audioEnergy = audioEnergy,
                spectrumBands = spectrumBands,
                motionArtworkFrame = motionArtworkFrame
            )
        }

        Spacer(Modifier.weight(0.45f))

        // Title, Clickable Artist, Download & Favorite Row
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    text = track.title,
                    style = MaterialTheme.typography.headlineSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(Modifier.height(3.dp))
                Text(
                    text = "${track.artist} ›",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.clickable(onClick = onTapArtist)
                )
            }
            DownloadActionButton(
                isDownloaded = isDownloaded,
                downloadTask = downloadTask,
                accentColor = accentColor,
                inactiveTint = colors.textSecondary,
                onClick = onDownloadClick
            )
            IconButton(onClick = onToggleFav) {
                Icon(
                    imageVector = if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                    contentDescription = "收藏",
                    tint = if (isFavorite) Color(0xFFEC4899) else colors.textSecondary
                )
            }
        }

        Spacer(Modifier.height(10.dp))

        // Progress Scrubber (NO inline lyrics above or below!)
        SongProgressScrubber(
            sliderValue = sliderValue,
            durationMs = durationMs,
            accentColor = accentColor,
            labelColor = colors.textSecondary,
            onValueChange = onSliderChange,
            onValueChangeFinished = onSliderFinished
        )

        Spacer(Modifier.height(10.dp))

        // Liquid Glass Transport Capsule
        LiquidGlassCapsule(modifier = Modifier.fillMaxWidth()) {
            SongTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                iconTint = colors.textPrimary,
                secondaryTint = colors.textSecondary,
                playBg = colors.accentInk,
                playFg = colors.accentInkForeground,
                onCycleMode = onCycleMode,
                onPrev = onPrev,
                onTogglePlay = onTogglePlay,
                onNext = onNext,
                onOpenQueue = onOpenQueue
            )
        }

        Spacer(Modifier.height(10.dp))

        // Clean compact utility bar (NO inline lyrics!)
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onOpenParametricEq) {
                Icon(
                    Icons.Default.Equalizer,
                    contentDescription = "DSP 与均衡器",
                    tint = if (state.eqEnabled) accentColor else colors.textSecondary
                )
            }
            IconButton(onClick = onOpenStems) {
                Icon(Icons.Default.Layers, contentDescription = "AI 分轨混音", tint = colors.textSecondary)
            }
            IconButton(onClick = onOpenAmbient) {
                Icon(Icons.Default.Spa, contentDescription = "五层白噪音", tint = colors.textSecondary)
            }
            IconButton(onClick = onOpenSleepAlarm) {
                Icon(
                    Icons.Default.Timer,
                    contentDescription = "睡眠定时与闹钟",
                    tint = if (state.sleepTimerRemainingSec != null) accentColor else colors.textSecondary
                )
            }
            IconButton(onClick = onOpenVisualsSwitcher) {
                Icon(Icons.Default.Style, contentDescription = "形态皮肤", tint = colors.textSecondary)
            }
            IconButton(onClick = onOpenMoreTools) {
                Icon(Icons.Default.MoreHoriz, contentDescription = "更多工具", tint = colors.textSecondary)
            }
        }

        Spacer(Modifier.height(4.dp))
    }
}

@Composable
private fun SongPageVinylDeckLayout(
    track: Track,
    state: PlaybackUiState,
    isFavorite: Boolean,
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    sliderValue: Float,
    durationMs: Long,
    accentColor: Color,
    rootModifier: Modifier,
    coverGestureModifier: Modifier,
    onSliderChange: (Float) -> Unit,
    onSliderFinished: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onDownloadClick: () -> Unit,
    onTapArtist: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenParametricEq: () -> Unit,
    onOpenStems: () -> Unit,
    onOpenSleepAlarm: () -> Unit,
    onOpenVisualsSwitcher: () -> Unit,
    onOpenMoreTools: () -> Unit
) {
    val infinite = rememberInfiniteTransition(label = "song_vinyl_deck")
    val spinDeg by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 12_000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "song_platter_spin"
    )
    val tonearmAngle by animateFloatAsState(
        targetValue = if (state.isPlaying) 24f else 2f,
        animationSpec = spring(dampingRatio = 0.75f, stiffness = Spring.StiffnessLow),
        label = "song_tonearm_angle"
    )
    val warmGold = Color(0xFFF5D0A9)
    val amber = Color(0xFFF59E0B)

    Column(
        modifier = rootModifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Spacer(Modifier.weight(0.5f))

        // Brushed aluminum turntable deck + rotating vinyl + animated tonearm
        Box(
            modifier = coverGestureModifier
                .size(296.dp)
                .clip(RoundedCornerShape(32.dp))
                .background(
                    Brush.linearGradient(
                        listOf(Color(0xFF2B2724), Color(0xFF1A1715), Color(0xFF332D27))
                    )
                )
                .border(1.2.dp, Color(0x44F5D0A9), RoundedCornerShape(32.dp)),
            contentAlignment = Alignment.Center
        ) {
            Box(
                modifier = Modifier
                    .size(244.dp)
                    .rotate(if (state.isPlaying) spinDeg else 0f),
                contentAlignment = Alignment.Center
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val r = size.minDimension / 2f
                    val c = Offset(size.width / 2f, size.height / 2f)
                    drawCircle(color = Color(0xFF8C7B6B).copy(alpha = 0.35f), radius = r, center = c)
                    drawCircle(
                        brush = Brush.radialGradient(
                            listOf(Color(0xFF23252C), Color(0xFF0A0B0E), Color(0xFF1A1D24))
                        ),
                        radius = r - 6.dp.toPx(),
                        center = c
                    )
                    for (g in 1..8) {
                        drawCircle(
                            color = Color.White.copy(alpha = 0.055f),
                            radius = r * (0.44f + g * 0.062f),
                            center = c,
                            style = Stroke(width = 1f)
                        )
                    }
                    for (d in 0 until 24) {
                        val a = (d / 24f) * (2f * PI.toFloat())
                        val dotR = r - 3.dp.toPx()
                        drawCircle(
                            color = warmGold.copy(alpha = 0.45f),
                            radius = 1.6.dp.toPx(),
                            center = Offset(c.x + cos(a) * dotR, c.y + sin(a) * dotR)
                        )
                    }
                }

                Box(
                    modifier = Modifier
                        .size(102.dp)
                        .clip(CircleShape)
                        .border(2.dp, Color(0x66F5D0A9), CircleShape)
                        .background(accentColor.copy(alpha = 0.35f)),
                    contentAlignment = Alignment.Center
                ) {
                    if (!track.artworkUrl.isNullOrBlank()) {
                        AsyncImage(
                            model = track.artworkUrl,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize()
                        )
                    } else {
                        Icon(Icons.Default.Album, contentDescription = null, tint = warmGold, modifier = Modifier.size(40.dp))
                    }
                    Box(
                        modifier = Modifier
                            .size(14.dp)
                            .clip(CircleShape)
                            .background(Color(0xFFD6C3A5))
                    )
                }
            }

            // Pivoted metallic tonearm
            Canvas(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 16.dp, end = 20.dp)
                    .size(width = 64.dp, height = 152.dp)
            ) {
                val pivot = Offset(size.width * 0.65f, 16.dp.toPx())
                val rad = Math.toRadians(tonearmAngle.toDouble())
                val armLen = size.height * 0.72f
                val tip = Offset(
                    x = pivot.x - (sin(rad) * armLen).toFloat(),
                    y = pivot.y + (cos(rad) * armLen).toFloat()
                )
                drawLine(Color(0xFFD4C4B0), pivot, tip, strokeWidth = 4.dp.toPx(), cap = StrokeCap.Round)
                drawCircle(Color(0xFFE7DAC9), radius = 11.dp.toPx(), center = pivot)
                drawCircle(Color(0xFF3E3731), radius = 5.dp.toPx(), center = pivot)
                drawCircle(amber, radius = 5.dp.toPx(), center = tip)
            }
        }

        Spacer(Modifier.weight(0.45f))

        Text(
            text = track.title,
            fontSize = 22.sp,
            fontWeight = FontWeight.Bold,
            color = Color(0xFFFAF5EE),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(4.dp))
        Text(
            text = "${track.artist} ›",
            fontSize = 14.sp,
            color = Color(0xFFD6C3A5),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.clickable(onClick = onTapArtist)
        )

        Spacer(Modifier.height(12.dp))

        SongProgressScrubber(
            sliderValue = sliderValue,
            durationMs = durationMs,
            accentColor = amber,
            labelColor = Color(0xFFD6C3A5),
            onValueChange = onSliderChange,
            onValueChangeFinished = onSliderFinished
        )

        Spacer(Modifier.height(8.dp))

        SongTransportRow(
            isPlaying = state.isPlaying,
            playMode = state.playMode,
            iconTint = warmGold,
            secondaryTint = Color(0xFFD6C3A5),
            playBg = amber,
            playFg = Color(0xFF1A140F),
            onCycleMode = onCycleMode,
            onPrev = onPrev,
            onTogglePlay = onTogglePlay,
            onNext = onNext,
            onOpenQueue = onOpenQueue
        )

        Spacer(Modifier.height(8.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onToggleFav) {
                Icon(
                    if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                    contentDescription = "收藏",
                    tint = if (isFavorite) Color(0xFFFB7185) else Color(0xFFD6C3A5)
                )
            }
            DownloadActionButton(
                isDownloaded = isDownloaded,
                downloadTask = downloadTask,
                accentColor = amber,
                inactiveTint = Color(0xFFD6C3A5),
                onClick = onDownloadClick
            )
            IconButton(onClick = onOpenParametricEq) {
                Icon(Icons.Default.Equalizer, contentDescription = "DSP", tint = Color(0xFFD6C3A5))
            }
            IconButton(onClick = onOpenStems) {
                Icon(Icons.Default.Layers, contentDescription = "分轨", tint = Color(0xFFD6C3A5))
            }
            IconButton(onClick = onOpenSleepAlarm) {
                Icon(Icons.Default.Timer, contentDescription = "定时", tint = Color(0xFFD6C3A5))
            }
            IconButton(onClick = onOpenVisualsSwitcher) {
                Icon(Icons.Default.Style, contentDescription = "皮肤", tint = warmGold)
            }
            IconButton(onClick = onOpenMoreTools) {
                Icon(Icons.Default.MoreHoriz, contentDescription = "更多", tint = Color(0xFFD6C3A5))
            }
        }
    }
}

@Composable
private fun SongPageRetroTTPlayerLayout(
    track: Track,
    state: PlaybackUiState,
    orbitStyle: OrbitVisualStyle,
    audioEnergy: Float?,
    spectrumBands: FloatArray?,
    isFavorite: Boolean,
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    sliderValue: Float,
    durationMs: Long,
    accentColor: Color,
    secondaryColor: Color,
    rootModifier: Modifier,
    coverGestureModifier: Modifier,
    onSliderChange: (Float) -> Unit,
    onSliderFinished: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onDownloadClick: () -> Unit,
    onTapArtist: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenParametricEq: () -> Unit,
    onOpenVisualsSwitcher: () -> Unit,
    onOpenMoreTools: () -> Unit
) {
    val ledGreen = Color(0xFF39FF88)
    val ledAmber = Color(0xFFFFC145)
    val infinite = rememberInfiniteTransition(label = "retro_tt_led")
    val barPhase by infinite.animateFloat(
        initialValue = 0f,
        targetValue = (2f * PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1500, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "retro_tt_phase"
    )

    Column(
        modifier = rootModifier
            .fillMaxSize()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // LCD / LED Dot-Matrix Deck Panel
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.dp))
                .background(Color(0xFF09120D))
                .border(2.dp, Color(0xFF3A4452), RoundedCornerShape(18.dp))
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = formatDurationMs(sliderValue.toLong()),
                    fontFamily = FontFamily.Monospace,
                    fontSize = 26.sp,
                    fontWeight = FontWeight.Bold,
                    color = ledGreen
                )
                Column(horizontalAlignment = Alignment.End) {
                    Text(
                        text = (state.activeQuality ?: state.preferredQuality).displayName.uppercase(),
                        fontFamily = FontFamily.Monospace,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        color = ledAmber
                    )
                    Text(
                        text = if (state.isPlaying) "STEREO · PLAY" else "STEREO · PAUSED",
                        fontFamily = FontFamily.Monospace,
                        fontSize = 10.sp,
                        color = ledGreen.copy(alpha = 0.72f)
                    )
                }
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color(0xFF0D1E15))
                    .border(0.8.dp, ledGreen.copy(alpha = 0.3f), RoundedCornerShape(8.dp))
                    .clickable(onClick = onTapArtist)
                    .padding(horizontal = 10.dp, vertical = 7.dp)
            ) {
                Text(
                    text = "♪ ${track.title} - ${track.artist} ›",
                    fontFamily = FontFamily.Monospace,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = ledGreen,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }

            // 20-column segmented LED spectrum driven by live audio telemetry
            Canvas(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(82.dp)
            ) {
                val cols = 20
                val gap = 4.dp.toPx()
                val colW = (size.width - gap * (cols - 1)) / cols
                for (c in 0 until cols) {
                    val level = if (state.isPlaying) {
                        if (spectrumBands != null && spectrumBands.isNotEmpty()) {
                            spectrumBands[(c * spectrumBands.size / cols).coerceIn(0, spectrumBands.lastIndex)]
                                .coerceIn(0.08f, 1f)
                        } else {
                            (0.2f + 0.72f * abs(sin(barPhase + c * 0.42f))).coerceIn(0.1f, 1f)
                        }
                    } else {
                        0.12f
                    }
                    val segments = 10
                    val activeSegs = (level * segments).toInt().coerceIn(1, segments)
                    val segH = (size.height - (segments - 1) * 3f) / segments
                    for (s in 0 until segments) {
                        val y = size.height - (s + 1) * segH - s * 3f
                        val lit = s < activeSegs
                        val color = when {
                            !lit -> Color(0xFF142A1E)
                            s >= 8 -> Color(0xFFFF4D4D)
                            s >= 6 -> ledAmber
                            else -> ledGreen
                        }
                        drawRoundRect(
                            color = color,
                            topLeft = Offset(c * (colW + gap), y),
                            size = Size(colW, segH),
                            cornerRadius = CornerRadius(2f, 2f)
                        )
                    }
                }
            }
        }

        // Interactive 360° cover stage (NO inline lyrics!)
        Box(modifier = coverGestureModifier, contentAlignment = Alignment.Center) {
            Orbit360ArtworkStage(
                artworkUrl = track.artworkUrl,
                style = orbitStyle,
                isPlaying = state.isPlaying,
                primaryColor = ledGreen,
                secondaryColor = secondaryColor,
                artworkSize = 148.dp,
                stageSize = 212.dp,
                audioEnergy = audioEnergy,
                spectrumBands = spectrumBands
            )
        }

        Spacer(Modifier.weight(1f))

        SongProgressScrubber(
            sliderValue = sliderValue,
            durationMs = durationMs,
            accentColor = ledGreen,
            labelColor = Color(0xFF9CA3AF),
            onValueChange = onSliderChange,
            onValueChangeFinished = onSliderFinished
        )

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(20.dp))
                .background(Color(0xFF232A36))
                .border(1.dp, Color(0xFF475569), RoundedCornerShape(20.dp))
                .padding(vertical = 6.dp, horizontal = 6.dp)
        ) {
            SongTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                iconTint = ledGreen,
                secondaryTint = Color(0xFF9CA3AF),
                playBg = ledGreen,
                playFg = Color(0xFF06160D),
                onCycleMode = onCycleMode,
                onPrev = onPrev,
                onTogglePlay = onTogglePlay,
                onNext = onNext,
                onOpenQueue = onOpenQueue
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceEvenly
        ) {
            IconButton(onClick = onToggleFav) {
                Icon(
                    if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                    contentDescription = "收藏",
                    tint = if (isFavorite) Color(0xFFFF4D8D) else Color(0xFF9CA3AF)
                )
            }
            DownloadActionButton(
                isDownloaded = isDownloaded,
                downloadTask = downloadTask,
                accentColor = ledGreen,
                inactiveTint = Color(0xFF9CA3AF),
                onClick = onDownloadClick
            )
            IconButton(onClick = onOpenParametricEq) {
                Icon(Icons.Default.Equalizer, contentDescription = "DSP", tint = Color(0xFF9CA3AF))
            }
            IconButton(onClick = onOpenVisualsSwitcher) {
                Icon(Icons.Default.Style, contentDescription = "皮肤", tint = ledAmber)
            }
            IconButton(onClick = onOpenMoreTools) {
                Icon(Icons.Default.MoreHoriz, contentDescription = "更多", tint = accentColor)
            }
        }
    }
}

@Composable
private fun SongPageEditorialMagazineLayout(
    track: Track,
    state: PlaybackUiState,
    orbitStyle: OrbitVisualStyle,
    audioEnergy: Float?,
    spectrumBands: FloatArray?,
    isFavorite: Boolean,
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    sliderValue: Float,
    durationMs: Long,
    accentColor: Color,
    secondaryColor: Color,
    rootModifier: Modifier,
    coverGestureModifier: Modifier,
    onSliderChange: (Float) -> Unit,
    onSliderFinished: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onDownloadClick: () -> Unit,
    onTapArtist: () -> Unit,
    onOpenQueue: () -> Unit,
    onOpenParametricEq: () -> Unit,
    onOpenVisualsSwitcher: () -> Unit,
    onOpenMoreTools: () -> Unit
) {
    Box(modifier = rootModifier.fillMaxSize()) {
        // 58% Full-bleed poster artwork hero with subtle scrim
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.58f)
                .padding(horizontal = 16.dp, vertical = 6.dp)
                .clip(RoundedCornerShape(26.dp))
                .background(
                    Brush.linearGradient(
                        listOf(accentColor.copy(alpha = 0.5f), secondaryColor.copy(alpha = 0.4f))
                    )
                ),
            contentAlignment = Alignment.Center
        ) {
            if (!track.artworkUrl.isNullOrBlank()) {
                AsyncImage(
                    model = track.artworkUrl,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize()
                )
            } else {
                Icon(
                    Icons.Default.AutoStories,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.35f),
                    modifier = Modifier.size(92.dp)
                )
            }
            // Subtle interactive 360° orbit halo & tap burst centered on poster
            Box(modifier = coverGestureModifier) {
                Orbit360ArtworkStage(
                    artworkUrl = track.artworkUrl,
                    style = orbitStyle,
                    isPlaying = state.isPlaying,
                    primaryColor = accentColor,
                    secondaryColor = secondaryColor,
                    artworkSize = 180.dp,
                    stageSize = 264.dp,
                    audioEnergy = audioEnergy,
                    spectrumBands = spectrumBands
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color.Transparent,
                            0.7f to Color.Transparent,
                            1.0f to Color(0xCC0E1016)
                        )
                    )
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 24.dp, vertical = 8.dp)
        ) {
            Spacer(Modifier.weight(1f))

            Text(
                text = "NOW FEATURING",
                fontSize = 11.sp,
                letterSpacing = 2.4.sp,
                fontWeight = FontWeight.Bold,
                color = secondaryColor
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = track.title,
                fontFamily = FontFamily.Serif,
                fontSize = 28.sp,
                lineHeight = 34.sp,
                fontWeight = FontWeight.Bold,
                color = Color(0xFFF8FAFC),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(4.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "${track.artist} ›",
                    fontFamily = FontFamily.Serif,
                    fontSize = 16.sp,
                    color = Color.White.copy(alpha = 0.80f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .weight(1f)
                        .clickable(onClick = onTapArtist)
                )
                DownloadActionButton(
                    isDownloaded = isDownloaded,
                    downloadTask = downloadTask,
                    accentColor = secondaryColor,
                    inactiveTint = Color.White.copy(alpha = 0.82f),
                    onClick = onDownloadClick
                )
                IconButton(onClick = onToggleFav) {
                    Icon(
                        if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (isFavorite) Color(0xFFFB7185) else Color.White.copy(alpha = 0.85f)
                    )
                }
            }

            Spacer(Modifier.height(10.dp))

            SongProgressScrubber(
                sliderValue = sliderValue,
                durationMs = durationMs,
                accentColor = secondaryColor,
                labelColor = Color.White.copy(alpha = 0.72f),
                onValueChange = onSliderChange,
                onValueChangeFinished = onSliderFinished
            )

            Spacer(Modifier.height(6.dp))

            SongTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                iconTint = Color.White,
                secondaryTint = Color.White.copy(alpha = 0.78f),
                playBg = Color.White,
                playFg = Color(0xFF0E1016),
                onCycleMode = onCycleMode,
                onPrev = onPrev,
                onTogglePlay = onTogglePlay,
                onNext = onNext,
                onOpenQueue = onOpenQueue
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceEvenly
            ) {
                IconButton(onClick = onOpenParametricEq) {
                    Icon(Icons.Default.Equalizer, contentDescription = "DSP", tint = Color.White.copy(alpha = 0.78f))
                }
                IconButton(onClick = onOpenVisualsSwitcher) {
                    Icon(Icons.Default.Style, contentDescription = "形态", tint = secondaryColor)
                }
                IconButton(onClick = onOpenMoreTools) {
                    Icon(Icons.Default.MoreHoriz, contentDescription = "更多", tint = Color.White.copy(alpha = 0.78f))
                }
            }
        }
    }
}

@Composable
private fun DownloadActionButton(
    isDownloaded: Boolean,
    downloadTask: DownloadTaskRecord?,
    accentColor: Color,
    inactiveTint: Color,
    onClick: () -> Unit
) {
    val activeDownload = downloadTask?.takeIf {
        it.state == DownloadState.DOWNLOADING || it.state == DownloadState.QUEUED
    }
    IconButton(onClick = onClick) {
        when {
            activeDownload != null -> {
                Box(contentAlignment = Alignment.Center, modifier = Modifier.size(28.dp)) {
                    val prog = activeDownload.progress
                    if (prog > 0.02f) {
                        CircularProgressIndicator(
                            progress = { prog },
                            strokeWidth = 2.5.dp,
                            color = accentColor,
                            modifier = Modifier.size(24.dp)
                        )
                    } else {
                        CircularProgressIndicator(
                            strokeWidth = 2.5.dp,
                            color = accentColor,
                            modifier = Modifier.size(24.dp)
                        )
                    }
                    Text(
                        text = "${(prog * 100).toInt()}",
                        fontSize = 8.sp,
                        fontWeight = FontWeight.Bold,
                        color = accentColor
                    )
                }
            }
            isDownloaded -> {
                Icon(
                    Icons.Default.CheckCircle,
                    contentDescription = "已离线缓存",
                    tint = Color(0xFF10B981)
                )
            }
            else -> {
                Icon(
                    Icons.Default.Download,
                    contentDescription = "离线下载",
                    tint = inactiveTint
                )
            }
        }
    }
}

@Composable
private fun SongProgressScrubber(
    sliderValue: Float,
    durationMs: Long,
    accentColor: Color,
    labelColor: Color,
    onValueChange: (Float) -> Unit,
    onValueChangeFinished: () -> Unit
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Slider(
            value = sliderValue.coerceIn(0f, durationMs.toFloat()),
            onValueChange = onValueChange,
            onValueChangeFinished = onValueChangeFinished,
            valueRange = 0f..durationMs.toFloat(),
            colors = SliderDefaults.colors(
                thumbColor = accentColor,
                activeTrackColor = accentColor,
                inactiveTrackColor = accentColor.copy(alpha = 0.22f)
            )
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(formatDurationMs(sliderValue.toLong()), style = MaterialTheme.typography.labelSmall, color = labelColor)
            Text(formatDurationMs(durationMs), style = MaterialTheme.typography.labelSmall, color = labelColor)
        }
    }
}

@Composable
private fun SongTransportRow(
    isPlaying: Boolean,
    playMode: PlayMode,
    iconTint: Color,
    secondaryTint: Color,
    playBg: Color,
    playFg: Color,
    onCycleMode: () -> Unit,
    onPrev: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit,
    onOpenQueue: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.CenterVertically
    ) {
        IconButton(onClick = onCycleMode) {
            val icon = when (playMode) {
                PlayMode.SEQUENTIAL -> Icons.AutoMirrored.Filled.FormatListBulleted
                PlayMode.LOOP_ALL -> Icons.Default.Repeat
                PlayMode.LOOP_ONE -> Icons.Default.RepeatOne
                PlayMode.SHUFFLE -> Icons.Default.Shuffle
            }
            Icon(icon, contentDescription = "播放模式", tint = secondaryTint)
        }
        IconButton(onClick = onPrev) {
            Icon(Icons.Default.SkipPrevious, contentDescription = "上一首", tint = iconTint, modifier = Modifier.size(32.dp))
        }
        Box(
            modifier = Modifier
                .size(58.dp)
                .clip(CircleShape)
                .background(playBg)
                .clickable(onClick = onTogglePlay),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                contentDescription = "播放/暂停",
                tint = playFg,
                modifier = Modifier.size(32.dp)
            )
        }
        IconButton(onClick = onNext) {
            Icon(Icons.Default.SkipNext, contentDescription = "下一首", tint = iconTint, modifier = Modifier.size(32.dp))
        }
        IconButton(onClick = onOpenQueue) {
            Icon(Icons.AutoMirrored.Filled.QueueMusic, contentDescription = "队列", tint = secondaryTint)
        }
    }
}

// ==================== Page 2: High-FPS Karaoke Lyrics Page ====================

@Composable
private fun NowPlayingLyricsPage(
    track: Track,
    doc: LyricDocument?,
    phoneticLines: List<String?>,
    phoneticConfig: LyricPhoneticConfig,
    lyricStyle: LyricStyleConfig,
    smoothPositionSec: Double,
    activeIdx: Int?,
    lyricListState: androidx.compose.foundation.lazy.LazyListState,
    syncOffsetSec: Double,
    showMiniCover: Boolean,
    karaokeEnabled: Boolean,
    isPlaying: Boolean,
    accentColor: Color,
    onToggleMiniCover: () -> Unit,
    onToggleKaraoke: () -> Unit,
    onTogglePlay: () -> Unit,
    onSeek: (Long) -> Unit,
    onTapArtist: () -> Unit,
    onOpenFontStyleSheet: () -> Unit,
    onOpenLyricToolsMenu: () -> Unit
) {
    val colors = LocalXinranColors.current
    val customFont = remember(lyricStyle.fontFamily) { lyricStyle.fontFamily.toComposeFontFamily() }
    val activeColor = remember(lyricStyle.activeColorHex, accentColor, colors.isDark) {
        val parsed = CustomThemeConfig.parseHexColor(lyricStyle.activeColorHex, accentColor)
        if (!colors.isDark && lyricStyle.activeColorHex.equals("#FFFFFF", ignoreCase = true)) {
            accentColor
        } else {
            parsed
        }
    }
    val inactiveColor = remember(lyricStyle.inactiveColorHex, colors.textSecondary) {
        CustomThemeConfig.parseHexColor(lyricStyle.inactiveColorHex, colors.textSecondary)
    }
    val strokeColor = remember(lyricStyle.strokeColorHex) {
        CustomThemeConfig.parseHexColor(lyricStyle.strokeColorHex, Color(0xFF111827))
    }
    val activeLineStyle = remember(lyricStyle, customFont, activeColor, strokeColor) {
        val shadow = when {
            lyricStyle.glowEnabled && lyricStyle.glowRadiusDp > 0.5f -> Shadow(
                color = activeColor.copy(alpha = 0.45f),
                offset = Offset(0f, 0f),
                blurRadius = lyricStyle.glowRadiusDp * 2f
            )
            lyricStyle.strokeEnabled -> Shadow(
                color = strokeColor.copy(alpha = 0.85f),
                offset = Offset(1.5f, 1.5f),
                blurRadius = 2.5f
            )
            else -> null
        }
        androidx.compose.ui.text.TextStyle(
            fontFamily = customFont,
            fontSize = lyricStyle.fontSizeSp.sp,
            lineHeight = (lyricStyle.fontSizeSp * 1.38f).sp,
            fontWeight = FontWeight.Bold,
            shadow = shadow
        )
    }
    val inactiveLineStyle = remember(lyricStyle, customFont) {
        val sz = (lyricStyle.fontSizeSp * 0.78f).coerceAtLeast(14f)
        androidx.compose.ui.text.TextStyle(
            fontFamily = customFont,
            fontSize = sz.sp,
            lineHeight = (sz * 1.35f).sp,
            fontWeight = FontWeight.Normal
        )
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 20.dp, vertical = 6.dp)
    ) {
        // Optional collapsible mini cover header
        AnimatedVisibility(visible = showMiniCover) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 10.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfaceGlass)
                    .border(0.7.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                ArtworkBox(url = track.artworkUrl, sizeDp = 44, cornerRadiusDp = 10)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = track.title,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "${track.artist} ›",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.clickable(onClick = onTapArtist)
                    )
                }
                if (abs(syncOffsetSec) >= 0.05) {
                    Text(
                        text = String.format(Locale.US, "%+.1fs", syncOffsetSec),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = accentColor,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(accentColor.copy(alpha = 0.14f))
                            .padding(horizontal = 8.dp, vertical = 3.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                }
                IconButton(onClick = onTogglePlay) {
                    Icon(
                        imageVector = if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                        contentDescription = "播放/暂停",
                        tint = accentColor
                    )
                }
            }
        }

        // Main synced lyrics list
        if (doc != null && doc.lines.isNotEmpty()) {
            LazyColumn(
                state = lyricListState,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentPadding = PaddingValues(vertical = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                itemsIndexed(doc.lines, key = { idx, _ -> "lrc:$idx" }) { idx, line ->
                    val isActive = idx == activeIdx
                    val phonetic = phoneticLines.getOrNull(idx)
                    val itemAlignment = when (line.alignment) {
                        LyricAlignment.START -> Alignment.Start
                        LyricAlignment.END -> Alignment.End
                        LyricAlignment.CENTER -> Alignment.CenterHorizontally
                    }
                    val itemTextAlign = when (line.alignment) {
                        LyricAlignment.START -> TextAlign.Start
                        LyricAlignment.END -> TextAlign.End
                        LyricAlignment.CENTER -> TextAlign.Center
                    }
                    Column(
                        horizontalAlignment = itemAlignment,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .clickable {
                                if (doc.isSynced) onSeek((line.timeSec * 1000.0).toLong())
                            }
                            .padding(vertical = 4.dp, horizontal = 8.dp)
                    ) {
                        if (!phonetic.isNullOrBlank()) {
                            Text(
                                text = phonetic,
                                textAlign = itemTextAlign,
                                fontFamily = customFont,
                                fontSize = (12f * phoneticConfig.fontScale).sp,
                                color = (if (isActive) activeColor else inactiveColor)
                                    .copy(alpha = phoneticConfig.opacity * if (isActive) 1f else 0.72f)
                            )
                            Spacer(Modifier.height(2.dp))
                        }
                        if (isActive && karaokeEnabled && doc.isSynced) {
                            KaraokeLyricText(
                                line = line,
                                nextLineTimeSec = doc.lines.getOrNull(idx + 1)?.timeSec,
                                positionSec = smoothPositionSec,
                                activeColor = activeColor,
                                inactiveColor = inactiveColor.copy(alpha = 0.55f),
                                style = activeLineStyle,
                                textAlign = itemTextAlign
                            )
                        } else {
                            Text(
                                text = line.text,
                                textAlign = itemTextAlign,
                                style = if (isActive) activeLineStyle else inactiveLineStyle,
                                color = if (isActive) activeColor else inactiveColor.copy(alpha = 0.72f)
                            )
                        }
                        if (!line.translation.isNullOrBlank()) {
                            Spacer(Modifier.height(3.dp))
                            Text(
                                text = line.translation,
                                textAlign = itemTextAlign,
                                fontFamily = customFont,
                                fontSize = (lyricStyle.fontSizeSp * 0.64f).coerceIn(12f, 18f).sp,
                                color = if (isActive) colors.textPrimary.copy(alpha = 0.82f) else colors.textTertiary
                            )
                        }
                    }
                }
            }
        } else {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentAlignment = Alignment.Center
            ) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Text(
                        text = "暂无歌词",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textSecondary
                    )
                    Text(
                        text = "点击右下角「歌词工具」可重搜歌词、语音转歌词或导入 LRC",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textTertiary,
                        textAlign = TextAlign.Center
                    )
                }
            }
        }

        // Compact bottom lyric tools bar: Cover Toggle | Font & Color | Karaoke | Expandable Lyric Tools Menu
        LiquidGlassCapsule(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 6.dp, bottom = 4.dp)
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically
            ) {
                CompactLyricBarChip(
                    icon = Icons.Default.Image,
                    label = if (showMiniCover) "隐藏封面" else "显示封面",
                    active = showMiniCover,
                    accentColor = accentColor,
                    onClick = onToggleMiniCover
                )
                CompactLyricBarChip(
                    icon = Icons.Default.TextFields,
                    label = "字体配色",
                    active = false,
                    accentColor = accentColor,
                    onClick = onOpenFontStyleSheet
                )
                CompactLyricBarChip(
                    icon = Icons.Default.GraphicEq,
                    label = when {
                        !karaokeEnabled -> "逐字关"
                        doc?.hasWordTiming == true -> "逐字·精"
                        else -> "逐字开"
                    },
                    active = karaokeEnabled,
                    accentColor = accentColor,
                    onClick = onToggleKaraoke
                )
                CompactLyricBarChip(
                    icon = Icons.Default.Tune,
                    label = "歌词工具",
                    active = abs(syncOffsetSec) >= 0.05 || phoneticConfig.mode != LyricPhoneticMode.OFF,
                    accentColor = accentColor,
                    onClick = onOpenLyricToolsMenu
                )
            }
        }
    }
}

@Composable
private fun CompactLyricBarChip(
    icon: ImageVector,
    label: String,
    active: Boolean,
    accentColor: Color,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (active) accentColor.copy(alpha = 0.16f) else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp)
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = if (active) accentColor else colors.textSecondary,
            modifier = Modifier.size(16.dp)
        )
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
            color = if (active) accentColor else colors.textPrimary,
            maxLines = 1
        )
    }
}

// ==================== Expandable Lyric Tools Bottom Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LyricToolsExpandableSheet(
    syncOffsetSec: Double,
    phoneticModeLabel: String,
    hasLyrics: Boolean,
    accentColor: Color,
    onNudgeOffset: (Double) -> Unit,
    onResetOffset: () -> Unit,
    onOpenPhonetics: () -> Unit,
    onOpenTimelineEditor: () -> Unit,
    onOpenSpeechToLyrics: () -> Unit,
    onOpenFloatingLyrics: () -> Unit,
    onOpenPiPLyrics: () -> Unit,
    onOpenSharePoster: () -> Unit,
    onOpenLyricSourcePicker: () -> Unit,
    onRefreshLyrics: () -> Unit,
    onOpenCustomLrc: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "歌词增强工具箱",
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    modifier = Modifier.weight(1f)
                )
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            // Real-time Lyric Sync Offset (±0.2s / Reset)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "音画同步偏移",
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = String.format(Locale.US, "当前偏移 %+.1f 秒（负值提前 / 正值延后）", syncOffsetSec),
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary
                    )
                }
                Text(
                    text = "-0.2s",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfaceGlassStrong)
                        .clickable { onNudgeOffset(-0.2) }
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
                Text(
                    text = "归零",
                    style = MaterialTheme.typography.labelMedium,
                    color = accentColor,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(accentColor.copy(alpha = 0.14f))
                        .clickable(onClick = onResetOffset)
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
                Text(
                    text = "+0.2s",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfaceGlassStrong)
                        .clickable { onNudgeOffset(0.2) }
                        .padding(horizontal = 10.dp, vertical = 6.dp)
                )
            }

            HorizontalDivider(color = colors.borderHairline)

            // 2-Column Tool Grid
            val items = listOf(
                Triple(Icons.Default.Translate, "外语与粤语注音", phoneticModeLabel) to onOpenPhonetics,
                Triple(Icons.Default.Edit, "时间轴可视化编辑", "逐行微调 / 导出 SRT") to onOpenTimelineEditor,
                Triple(Icons.Default.Mic, "AI 语音转歌词", "实时识别生成 LRC") to onOpenSpeechToLyrics,
                Triple(Icons.Default.Subtitles, "桌面悬浮歌词", "系统级悬浮窗样式") to onOpenFloatingLyrics,
                Triple(Icons.Default.PictureInPictureAlt, "画中画小窗歌词", "PiP 伴随模式") to onOpenPiPLyrics,
                Triple(Icons.Default.Share, "分享歌词海报", if (hasLyrics) "生成高颜值卡片" else "暂无可用歌词") to onOpenSharePoster,
                Triple(Icons.Default.Lyrics, "手动切换词源", "AMLL / 多源检索覆盖") to onOpenLyricSourcePicker,
                Triple(Icons.Default.Refresh, "重新匹配歌词", "AMLL TTML / 词库重搜") to onRefreshLyrics,
                Triple(Icons.Default.NightlightRound, "粘贴自定义 LRC", "手动覆盖当前歌词") to onOpenCustomLrc
            )
            items.chunked(2).forEach { pair ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    pair.forEach { (meta, action) ->
                        Row(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.surfaceGlass)
                                .border(0.7.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                .clickable(onClick = action)
                                .padding(horizontal = 12.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(meta.first, contentDescription = null, tint = accentColor, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = meta.second,
                                    style = MaterialTheme.typography.labelLarge,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = meta.third,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(10.dp))
        }
    }
}

private fun formatDurationMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
}
