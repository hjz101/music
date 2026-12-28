package com.hjz101.music.playback

import android.content.Context
import android.content.Intent
import android.media.audiofx.Equalizer
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.hjz101.music.account.OfficialAccountService
import com.hjz101.music.account.PlatformAccountStore
import com.hjz101.music.audiophile.DsdDecodeOptions
import com.hjz101.music.audiophile.NativeDsdSoftDecoder
import com.hjz101.music.dsp.AbRepeatAction
import com.hjz101.music.dsp.AbRepeatPhase
import com.hjz101.music.dsp.AudioTelemetry
import com.hjz101.music.dsp.PlaybackPrecisionStore
import com.hjz101.music.dsp.ReplayGainStore
import com.hjz101.music.dsp.XinranAudioProcessor
import com.hjz101.music.hardware.BeatHapticsEngine
import com.hjz101.music.hardware.MusicAlarmAndSleepService
import com.hjz101.music.hardware.MusicAlarmConfig
import com.hjz101.music.lyrics.FloatingLyricsOverlayController
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricSyncOffsetStore
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.EqPreset
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.StreamCacheManager
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.podcast.PodcastRadioService
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteTranscodePolicyStore
import com.hjz101.music.remote.SmbLocalStreamProxy
import com.hjz101.music.scrobble.ScrobbleService
import com.hjz101.music.smartplay.AudiobookPodcastProService
import com.hjz101.music.smartplay.AutoQueueRadioEngine
import com.hjz101.music.smartplay.AutoQueueRadioStore
import com.hjz101.music.smartplay.BpmAnalysisCache
import com.hjz101.music.smartplay.ShowPlaybackProfile
import com.hjz101.music.smartplay.SmartDjCrossfadeConfig
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.syncroom.SyncRoomService
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.widget.XinranWidgetProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.roundToInt

data class PlaybackUiState(
    val queue: List<Track> = emptyList(),
    val currentIndex: Int = -1,
    val isPlaying: Boolean = false,
    val isLoading: Boolean = false,
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val playMode: PlayMode = PlayMode.SEQUENTIAL,
    val preferredQuality: AudioQuality = AudioQuality.FLAC,
    val activeQuality: AudioQuality? = null,
    val qualityVerified: Boolean = false,
    val qualityDetail: String? = null,
    val lyrics: LyricDocument? = null,
    val errorMessage: String? = null,
    val eqEnabled: Boolean = false,
    val eqPreset: EqPreset = EqPreset.FLAT,
    val eqBandLevelsMb: List<Int> = EqPreset.FLAT.bandLevelsMb,
    val sleepTimerRemainingSec: Int? = null,
    val playbackChannelLabel: String = "",
    val activeResolverName: String? = null,
    val preferredSourceOverride: String? = null,
    val playbackRate: Float = 1.0f,
    val pitchSemitones: Float = 0f,
    val allowMultiAppAudio: Boolean = false,
    val cacheWhileListening: Boolean = true,
    val pureOfflineMode: Boolean = false,
    val audioTelemetry: AudioTelemetry = AudioTelemetry(),
    val abLoopActive: Boolean = false
) {
    val currentTrack: Track? get() = queue.getOrNull(currentIndex)
}

@OptIn(UnstableApi::class)
class MusicPlayerController(
    context: Context,
    private val repository: PluginRepository,
    private val libraryStore: LibraryStore? = null,
    private val streamCacheManager: StreamCacheManager? = null,
    private val offlineDownloadManager: OfflineDownloadManager? = null,
    private val remoteHeaderResolver: (String) -> Map<String, String> = { emptyMap() },
    private val lyricFetcher: suspend (Track) -> LyricDocument? = { repository.fetchLyrics(it) },
    val audioProcessor: XinranAudioProcessor = XinranAudioProcessor(),
    private val officialAccountService: OfficialAccountService? = null,
    private val accountStore: PlatformAccountStore? = null,
    private val playbackPrecisionStore: PlaybackPrecisionStore? = null,
    private val autoQueueRadioStore: AutoQueueRadioStore? = null,
    private val autoQueueRadioEngine: AutoQueueRadioEngine = AutoQueueRadioEngine,
    private val audiobookPodcastService: AudiobookPodcastProService? = null,
    private val dsdDecoder: NativeDsdSoftDecoder = NativeDsdSoftDecoder,
    private val floatingLyricsController: FloatingLyricsOverlayController? = null,
    private val beatHapticsEngine: BeatHapticsEngine? = null,
    private val customThemeStore: CustomThemeStore? = null,
    private val replayGainStore: ReplayGainStore? = null,
    private val bpmAnalysisCache: BpmAnalysisCache? = null,
    private val lyricSyncOffsetStore: LyricSyncOffsetStore? = null,
    private val lyricOverrideStore: LyricOverrideStore? = null,
    private val musicAlarmAndSleepService: MusicAlarmAndSleepService? = null,
    private val scrobbleService: ScrobbleService? = null,
    private val syncRoomService: SyncRoomService? = null,
    private val remoteLibraryManager: RemoteLibraryManager? = null,
    private val remoteTranscodeStore: RemoteTranscodePolicyStore? = null,
    private val smbStreamProxy: SmbLocalStreamProxy? = null
) {
    private val appContext = context.applicationContext
    val dsdCacheDir: File = File(appContext.cacheDir, "dsd_pcm_cache")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val loadGeneration = AtomicLong(0L)

    private val safeRedirectInterceptor = Interceptor { chain ->
        val sensitive = setOf("authorization", "cookie", "proxy-authorization", "x-api-key", "x-request-key")
        var req = chain.request()
        var redirects = 0
        while (true) {
            val resp = chain.proceed(req)
            if (resp.code in setOf(301, 302, 303, 307, 308) && redirects < 5) {
                val loc = resp.header("Location")
                val nextUrl = if (!loc.isNullOrBlank()) req.url.resolve(loc) else null
                if (nextUrl != null && (nextUrl.scheme == "http" || nextUrl.scheme == "https")) {
                    resp.close()
                    val sameOrigin = req.url.scheme == nextUrl.scheme &&
                        req.url.host == nextUrl.host &&
                        req.url.port == nextUrl.port
                    val schemeDowngrade = req.url.scheme == "https" && nextUrl.scheme == "http"
                    val builder = req.newBuilder().url(nextUrl)
                    if (!sameOrigin || schemeDowngrade) {
                        for (name in req.headers.names()) {
                            if (name.lowercase() in sensitive) builder.removeHeader(name)
                        }
                    }
                    req = builder.build()
                    redirects++
                    continue
                }
            }
            return@Interceptor resp
        }
        @Suppress("UNREACHABLE_CODE")
        error("Unreachable")
    }

    private val okHttpClient = OkHttpClient.Builder()
        .followRedirects(false)
        .followSslRedirects(false)
        .addInterceptor(safeRedirectInterceptor)
        .build()

    private val defaultStreamUserAgent =
        "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

    private val httpDataSourceFactory = OkHttpDataSource.Factory(okHttpClient)
        .setUserAgent(defaultStreamUserAgent)
    private val dataSourceFactory = DefaultDataSource.Factory(appContext, httpDataSourceFactory)

    private val initialAllowMultiApp: Boolean =
        customThemeStore?.experience?.value?.allowMultiAppAudio ?: false
    private val initialCacheWhileListening: Boolean =
        customThemeStore?.experience?.value?.cacheWhileListening ?: true
    private val initialPureOfflineMode: Boolean =
        customThemeStore?.experience?.value?.pureOfflineMode ?: false
    private val initialPitchSemitones: Float =
        playbackPrecisionStore?.pitchShift?.value?.totalSemitones?.toFloat() ?: 0f

    private val renderersFactory = object : DefaultRenderersFactory(appContext) {
        override fun buildAudioSink(
            context: Context,
            enableFloatOutput: Boolean,
            enableAudioTrackPlaybackParams: Boolean
        ): AudioSink {
            return DefaultAudioSink.Builder(context)
                .setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioProcessors(arrayOf(audioProcessor))
                .build()
        }
    }

    val exoPlayer: ExoPlayer = ExoPlayer.Builder(appContext, renderersFactory)
        .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                .setUsage(C.USAGE_MEDIA)
                .build(),
            !initialAllowMultiApp
        )
        .setHandleAudioBecomingNoisy(true)
        .build()

    val audioTelemetryFlow: StateFlow<AudioTelemetry> = audioProcessor.telemetry

    private val _dsdDecodeOptions = MutableStateFlow(DsdDecodeOptions())
    val dsdDecodeOptions: StateFlow<DsdDecodeOptions> = _dsdDecodeOptions.asStateFlow()

    private val _smartDjConfig = MutableStateFlow(SmartDjCrossfadeConfig())
    val smartDjConfig: StateFlow<SmartDjCrossfadeConfig> = _smartDjConfig.asStateFlow()

    fun setDsdDecodeOptions(options: DsdDecodeOptions) {
        _dsdDecodeOptions.value = options.clamped()
    }

    fun setSmartDjConfig(config: SmartDjCrossfadeConfig) {
        _smartDjConfig.value = config
    }

    private val _state = MutableStateFlow(
        PlaybackUiState(
            pitchSemitones = initialPitchSemitones,
            allowMultiAppAudio = initialAllowMultiApp,
            cacheWhileListening = initialCacheWhileListening,
            pureOfflineMode = initialPureOfflineMode
        )
    )
    val state: StateFlow<PlaybackUiState> = _state.asStateFlow()

    private var equalizer: Equalizer? = null
    private var loadJob: Job? = null
    private var activeResolverId: String? = null
    private var activeStreamCacheKey: String? = null
    private var pendingCacheCandidate: Pair<Track, ResolvedMediaSource>? = null
    private var activeFailedResolvers: Set<String> = emptySet()
    private var progressJob: Job? = null
    private var sleepTimerJob: Job? = null
    private var alarmFadeInJob: Job? = null
    private var lastFloatingLyricKey: String? = null
    private var lastEpisodeProgressSaveMs: Long = 0L
    private var lastScrobbleReportMs: Long = 0L
    private var scrobbleJob: Job? = null

    @Volatile
    var currentVolume: Float = 1.0f
        private set

    init {
        if (initialPitchSemitones != 0f) {
            exoPlayer.playbackParameters = PlaybackParameters(
                1.0f,
                2.0.pow(initialPitchSemitones / 12.0).toFloat()
            )
        }
        exoPlayer.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                _state.update { it.copy(isPlaying = isPlaying) }
                XinranWidgetProvider.updateAllWidgets(appContext, isPlayingOverride = isPlaying)
                val cur = _state.value
                if (syncRoomService?.state?.value?.isActive == true) {
                    val posSec = exoPlayer.currentPosition.coerceAtLeast(0L) / 1000.0
                    scope.launch {
                        runCatching {
                            syncRoomService.broadcastPlaybackState(cur.currentTrack, isPlaying, posSec)
                        }
                    }
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_READY) {
                    val dur = exoPlayer.duration.takeIf { it > 0 } ?: 0L
                    _state.update { it.copy(durationMs = dur, isLoading = false) }
                    ensureEqualizerAttached()
                    // Only cache to disk after ExoPlayer confirms the stream is genuinely playable
                    val candidate = pendingCacheCandidate
                    if (candidate != null) {
                        pendingCacheCandidate = null
                        if (_state.value.cacheWhileListening) {
                            val (cachedTrack, cachedSource) = candidate
                            streamCacheManager?.let { cache ->
                                cache.activeKey = cache.cacheKey(cachedTrack, cachedSource.quality)
                                scope.launch {
                                    runCatching { cache.cacheRemoteInBackground(cachedTrack, cachedSource, okHttpClient) }
                                }
                            }
                        }
                    }
                } else if (playbackState == Player.STATE_ENDED) {
                    advance(manual = false)
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                pendingCacheCandidate = null
                val idx = _state.value.currentIndex
                val badCacheKey = activeStreamCacheKey
                if (badCacheKey != null && idx >= 0) {
                    // Self-heal corrupted stream cache file and fall back to fresh online resolution
                    activeStreamCacheKey = null
                    streamCacheManager?.removeEntry(badCacheKey)
                    loadAndPlay(idx, failedResolvers = activeFailedResolvers, skipStreamCache = true)
                    return
                }
                val failedId = activeResolverId
                if (failedId != null && idx >= 0 && activeFailedResolvers.size < MAX_RESOLVER_FAILOVER_ATTEMPTS) {
                    val nextFailed = activeFailedResolvers + failedId
                    activeResolverId = null
                    loadAndPlay(idx, failedResolvers = nextFailed, skipStreamCache = true)
                    return
                }
                val detail = formatPlaybackError(error)
                _state.update {
                    it.copy(
                        isPlaying = false,
                        isLoading = false,
                        errorMessage = LogRedactor.redact(detail)
                    )
                }
            }
        })

        progressJob = scope.launch {
            while (isActive) {
                val telemetry = audioProcessor.telemetry.value
                val abActive = playbackPrecisionStore?.abPhase?.value is AbRepeatPhase.Looping
                if (exoPlayer.isPlaying) {
                    val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
                    val dur = exoPlayer.duration.takeIf { it > 0 } ?: _state.value.durationMs
                    _state.update {
                        it.copy(
                            positionMs = pos,
                            durationMs = dur,
                            audioTelemetry = telemetry,
                            abLoopActive = abActive
                        )
                    }

                    // 1. A-B loop bounds check
                    playbackPrecisionStore?.evaluateAbPlayback(pos)?.let { action ->
                        if (action is AbRepeatAction.SeekTo) {
                            exoPlayer.seekTo(action.positionMs)
                        }
                    }

                    // 2. Beat haptics feedback from low-frequency band telemetry
                    if (beatHapticsEngine?.config?.value?.enabled == true) {
                        val b0 = telemetry.bandLevels.getOrNull(0) ?: 0f
                        val b1 = telemetry.bandLevels.getOrNull(1) ?: 0f
                        val bassEnergy = (b0 * 0.65f + b1 * 0.35f)
                            .takeIf { it > 0.01f }
                            ?: max(telemetry.peakLeft, telemetry.peakRight)
                        beatHapticsEngine.onAudioEnergySample(bassEnergy.coerceIn(0f, 1f))
                    }

                    // 3. Floating desktop lyrics sync
                    if (floatingLyricsController?.isShowing?.value == true) {
                        val curState = _state.value
                        val track = curState.currentTrack
                        if (track != null) {
                            val baseDoc = lyricOverrideStore?.resolveDocument(track.stableKey, curState.lyrics)
                                ?: curState.lyrics
                            val resolvedDoc = baseDoc?.let {
                                lyricSyncOffsetStore?.applyOffset(it, track.stableKey) ?: it
                            }
                            val activeIdx = resolvedDoc?.activeLineIndex(pos / 1000.0)
                            val activeLine = if (activeIdx != null) resolvedDoc.lines.getOrNull(activeIdx) else null
                            val primaryText = activeLine?.text ?: "${track.title} · ${track.artist}"
                            val translationText = activeLine?.translation
                            val key = "${track.stableKey}|$primaryText|${translationText.orEmpty()}"
                            if (key != lastFloatingLyricKey) {
                                lastFloatingLyricKey = key
                                floatingLyricsController.updateLyric(primaryText, translationText)
                            }
                        }
                    }

                    // 4. Audiobook/Podcast skip-outro & periodic resume checkpoint
                    val track = _state.value.currentTrack
                    if (track != null && audiobookPodcastService != null) {
                        val showKey = ShowPlaybackProfile.showKeyFor(track)
                        val hasProfile = audiobookPodcastService.showProfiles.value.containsKey(showKey)
                        if (hasProfile) {
                            if (audiobookPodcastService.shouldSkipOutro(showKey, pos, dur)) {
                                advance(manual = false)
                            } else {
                                val now = System.currentTimeMillis()
                                if (now - lastEpisodeProgressSaveMs >= 5_000L) {
                                    lastEpisodeProgressSaveMs = now
                                    audiobookPodcastService.recordEpisodeProgress(
                                        episodeKey = track.stableKey,
                                        showKey = showKey,
                                        positionMs = pos,
                                        durationMs = dur
                                    )
                                }
                            }
                        }
                    }

                    // 5. ListenBrainz / Last.fm automatic NowPlaying & 50%/4-min Scrobble threshold
                    if (track != null && scrobbleService != null && !_state.value.pureOfflineMode) {
                        val scState = scrobbleService.state.value
                        if (scState.listenBrainzEnabled || scState.lastFmEnabled) {
                            val nowMs = System.currentTimeMillis()
                            if (nowMs - lastScrobbleReportMs >= 1_000L && scrobbleJob?.isActive != true) {
                                lastScrobbleReportMs = nowMs
                                val posSec = pos / 1000.0
                                val durSec = (dur.takeIf { it > 0L }?.div(1000.0)) ?: (track.durationSec ?: 0.0)
                                scrobbleJob = scope.launch {
                                    runCatching {
                                        scrobbleService.onPlaybackProgress(
                                            track = track,
                                            positionSeconds = posSec,
                                            durationSeconds = durSec,
                                            isPlaying = true
                                        )
                                    }
                                }
                            }
                        }
                    }
                } else if (_state.value.abLoopActive != abActive) {
                    _state.update { it.copy(abLoopActive = abActive) }
                }
                delay(100)
            }
        }
    }

    fun playTracks(tracks: List<Track>, startIndex: Int = 0) {
        if (tracks.isEmpty()) return
        val clamped = startIndex.coerceIn(0, tracks.lastIndex)
        _state.update { it.copy(queue = tracks, currentIndex = clamped, errorMessage = null) }
        loadAndPlay(clamped)
    }

    fun playAtQueueIndex(index: Int) {
        val cur = _state.value
        if (index !in cur.queue.indices) return
        loadAndPlay(index)
    }

    fun addNextInQueue(track: Track) {
        _state.update { cur ->
            if (cur.queue.isEmpty()) {
                cur.copy(queue = listOf(track), currentIndex = 0)
            } else {
                val insertAt = (cur.currentIndex + 1).coerceIn(0, cur.queue.size)
                val updated = cur.queue.toMutableList().apply { add(insertAt, track) }
                cur.copy(queue = updated)
            }
        }
    }

    fun removeFromQueue(index: Int) {
        val cur = _state.value
        if (index !in cur.queue.indices) return
        val updated = cur.queue.toMutableList().apply { removeAt(index) }
        if (updated.isEmpty()) {
            exoPlayer.stop()
            exoPlayer.clearMediaItems()
            _state.update { it.copy(queue = emptyList(), currentIndex = -1, isPlaying = false, positionMs = 0L) }
            return
        }
        val newIndex = when {
            index < cur.currentIndex -> cur.currentIndex - 1
            index == cur.currentIndex -> index.coerceAtMost(updated.lastIndex)
            else -> cur.currentIndex
        }
        _state.update { it.copy(queue = updated, currentIndex = newIndex) }
        if (index == cur.currentIndex) {
            loadAndPlay(newIndex)
        }
    }

    fun togglePlayPause() {
        if (exoPlayer.isPlaying) {
            exoPlayer.pause()
        } else if (exoPlayer.playerError != null || exoPlayer.playbackState == Player.STATE_IDLE) {
            val idx = _state.value.currentIndex
            if (idx >= 0) {
                loadAndPlay(idx)
            }
        } else if (exoPlayer.mediaItemCount > 0) {
            ensureMediaServiceStarted()
            exoPlayer.play()
        } else if (_state.value.currentIndex >= 0) {
            loadAndPlay(_state.value.currentIndex)
        }
    }

    fun seekTo(positionMs: Long) {
        val target = positionMs.coerceAtLeast(0L)
        exoPlayer.seekTo(target)
        _state.update { it.copy(positionMs = target) }
        val cur = _state.value
        if (syncRoomService?.state?.value?.isActive == true) {
            scope.launch {
                runCatching {
                    syncRoomService.broadcastPlaybackState(cur.currentTrack, cur.isPlaying, target / 1000.0)
                }
            }
        }
    }

    fun next() = advance(manual = true)

    fun previous() {
        val cur = _state.value
        if (cur.queue.isEmpty()) return
        if (cur.positionMs > 5_000L) {
            seekTo(0L)
            return
        }
        val prevIdx = if (cur.currentIndex > 0) cur.currentIndex - 1 else cur.queue.lastIndex
        loadAndPlay(prevIdx)
    }

    fun cyclePlayMode() {
        _state.update { it.copy(playMode = it.playMode.next()) }
    }

    fun setPreferredQuality(quality: AudioQuality) {
        _state.update { it.copy(preferredQuality = quality) }
    }

    fun setAllowMultiAppAudio(enabled: Boolean) {
        _state.update { it.copy(allowMultiAppAudio = enabled) }
        val attrs = AudioAttributes.Builder()
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .setUsage(C.USAGE_MEDIA)
            .build()
        exoPlayer.setAudioAttributes(attrs, !enabled)
        customThemeStore?.let { store ->
            store.updateExperience(store.experience.value.copy(allowMultiAppAudio = enabled))
        }
    }

    fun setCacheWhileListening(enabled: Boolean) {
        _state.update { it.copy(cacheWhileListening = enabled) }
        customThemeStore?.let { store ->
            store.updateExperience(store.experience.value.copy(cacheWhileListening = enabled))
        }
    }

    fun setPureOfflineMode(enabled: Boolean) {
        _state.update { it.copy(pureOfflineMode = enabled) }
    }

    fun setPlaybackSpeedAndPitch(speed: Float, pitchSemitones: Float) {
        val clampedSpeed = speed.coerceIn(0.5f, 3.0f)
        val clampedPitch = pitchSemitones.coerceIn(-12f, 12f)
        val pitchMultiplier = 2.0.pow(clampedPitch / 12.0).toFloat()
        exoPlayer.playbackParameters = PlaybackParameters(clampedSpeed, pitchMultiplier)
        _state.update {
            it.copy(
                playbackRate = clampedSpeed,
                pitchSemitones = clampedPitch
            )
        }
        playbackPrecisionStore?.let { store ->
            val wholeSemitones = clampedPitch.roundToInt().coerceIn(-12, 12)
            val cents = ((clampedPitch - wholeSemitones) * 100f).roundToInt().coerceIn(-50, 50)
            store.setPitchShift(wholeSemitones, cents)
        }
    }

    fun setPreferredSourceOverride(overrideId: String?) {
        val normalized = overrideId?.trim()?.takeIf {
            it.isNotEmpty() && !it.equals("auto", ignoreCase = true)
        }
        _state.update { it.copy(preferredSourceOverride = normalized) }
    }

    fun switchPlaybackSourceAndReplay(overrideId: String?) {
        setPreferredSourceOverride(overrideId)
        val cur = _state.value
        if (cur.currentIndex in cur.queue.indices) {
            loadAndPlay(
                index = cur.currentIndex,
                skipStreamCache = true,
                initialSeekMs = cur.positionMs.takeIf { it > 1_000L }
            )
        }
    }

    fun playDirectStreamUrl(url: String, title: String = "外部链接", artist: String = "外部直链") {
        val cleanedUrl = url.trim()
        if (cleanedUrl.isEmpty()) return
        val lower = cleanedUrl.lowercase()
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            _state.update { it.copy(errorMessage = "仅支持 http/https 外部直链音频") }
            return
        }
        val track = Track(
            id = cleanedUrl,
            sourceId = "direct_url",
            platformCode = null,
            title = title.ifBlank { "外部链接" },
            artist = artist.ifBlank { "外部直链" }
        )
        playTracks(listOf(track), startIndex = 0)
    }

    fun playTrackAtPosition(
        track: Track,
        positionMs: Long,
        autoplay: Boolean = true,
        untrustedRemote: Boolean = false
    ) {
        if (untrustedRemote && !isAllowedUntrustedTrack(track)) {
            _state.update {
                it.copy(
                    isLoading = false,
                    isPlaying = false,
                    errorMessage = "已拦截来自远端的不安全音频地址"
                )
            }
            return
        }
        _state.update { it.copy(queue = listOf(track), currentIndex = 0, errorMessage = null) }
        loadAndPlay(
            index = 0,
            initialSeekMs = positionMs.coerceAtLeast(0L).takeIf { it > 0L },
            autoplay = autoplay
        )
    }

    fun startAlarmFadeIn(config: MusicAlarmConfig, fallbackTracks: List<Track> = emptyList()) {
        alarmFadeInJob?.cancel()
        val cur = _state.value
        val canResumeQueue = cur.queue.isNotEmpty() && cur.currentIndex in cur.queue.indices
        if (!canResumeQueue && fallbackTracks.isEmpty()) return

        setVolume(config.fadeInVolumeAt(0.0))
        if (canResumeQueue) {
            if (!exoPlayer.isPlaying) {
                togglePlayPause()
            }
        } else {
            playTracks(fallbackTracks, startIndex = 0)
        }

        val totalSecs = config.fadeInSeconds.coerceAtLeast(1)
        alarmFadeInJob = scope.launch {
            val stepMs = 500L
            var elapsedMs = 0L
            val totalMs = totalSecs * 1000L
            while (isActive && elapsedMs < totalMs) {
                delay(stepMs)
                elapsedMs += stepMs
                setVolume(config.fadeInVolumeAt(elapsedMs / 1000.0))
            }
            if (isActive) {
                setVolume(config.targetVolume.coerceIn(0.05f, 1.0f))
            }
        }
    }

    fun pause() {
        exoPlayer.pause()
    }

    fun setVolume(volume: Float) {
        val clamped = volume.coerceIn(0f, 1f)
        currentVolume = clamped
        exoPlayer.volume = clamped
    }

    fun refreshLyrics(onComplete: (Boolean) -> Unit = {}) {
        val track = _state.value.currentTrack ?: return
        val gen = loadGeneration.get()
        if (_state.value.pureOfflineMode) {
            refreshActiveLyrics()
            onComplete(_state.value.lyrics != null)
            return
        }
        scope.launch {
            val doc = runCatching { repository.fetchLyrics(track, preferBestMatch = true) }.getOrNull()
            if (loadGeneration.get() == gen && _state.value.currentTrack?.stableKey == track.stableKey) {
                if (doc != null) {
                    _state.update { it.copy(lyrics = doc) }
                }
                onComplete(doc != null)
            }
        }
    }

    /**
     * Immediately reloads active track lyrics from [LyricOverrideStore] (e.g. after picking a manual
     * lyric source in `LyricSourcePickerSheet`), or falls back to re-fetching if the override was cleared.
     */
    fun refreshActiveLyrics() {
        val track = _state.value.currentTrack ?: return
        lastFloatingLyricKey = null
        val overridden = lyricOverrideStore?.resolveDocument(track.stableKey, null)
        if (overridden != null) {
            _state.update { it.copy(lyrics = overridden) }
            return
        }
        if (_state.value.pureOfflineMode) {
            _state.update { it.copy(lyrics = null) }
        } else {
            refreshLyrics()
        }
    }

    // ==================== Equalizer ====================

    fun setEqEnabled(enabled: Boolean) {
        _state.update { it.copy(eqEnabled = enabled) }
        ensureEqualizerAttached()
        applyEqualizerState()
    }

    fun applyEqPreset(preset: EqPreset) {
        _state.update {
            it.copy(
                eqEnabled = true,
                eqPreset = preset,
                eqBandLevelsMb = preset.bandLevelsMb
            )
        }
        ensureEqualizerAttached()
        applyEqualizerState()
    }

    fun setEqBandLevel(bandIndex: Int, levelMb: Int) {
        val clamped = levelMb.coerceIn(-1200, 1200)
        _state.update { cur ->
            val updated = cur.eqBandLevelsMb.toMutableList()
            if (bandIndex in updated.indices) {
                updated[bandIndex] = clamped
            }
            cur.copy(eqEnabled = true, eqBandLevelsMb = updated)
        }
        ensureEqualizerAttached()
        applyEqualizerState()
    }

    private fun ensureEqualizerAttached() {
        if (equalizer != null) return
        val sessionId = exoPlayer.audioSessionId
        if (sessionId == C.AUDIO_SESSION_ID_UNSET || sessionId <= 0) return
        runCatching {
            equalizer = Equalizer(0, sessionId)
            applyEqualizerState()
        }
    }

    private fun applyEqualizerState() {
        val eq = equalizer ?: return
        val cur = _state.value
        runCatching {
            eq.enabled = cur.eqEnabled
            val numBands = eq.numberOfBands.toInt()
            val minLevel = eq.bandLevelRange[0].toInt()
            val maxLevel = eq.bandLevelRange[1].toInt()
            for (i in 0 until numBands) {
                val target = cur.eqBandLevelsMb.getOrElse(i) { 0 }.coerceIn(minLevel, maxLevel)
                eq.setBandLevel(i.toShort(), target.toShort())
            }
        }
    }

    // ==================== Sleep Timer ====================

    fun setSleepTimerMinutes(minutes: Int?) {
        sleepTimerJob?.cancel()
        if (minutes == null || minutes <= 0) {
            _state.update { it.copy(sleepTimerRemainingSec = null) }
            return
        }
        var remaining = minutes * 60
        _state.update { it.copy(sleepTimerRemainingSec = remaining) }
        sleepTimerJob = scope.launch {
            while (remaining > 0 && isActive) {
                delay(1_000L)
                remaining--
                _state.update { it.copy(sleepTimerRemainingSec = remaining) }
            }
            if (isActive) {
                exoPlayer.pause()
                _state.update { it.copy(sleepTimerRemainingSec = null) }
            }
        }
    }

    // ==================== Playback Loading ====================

    private fun advance(manual: Boolean) {
        val cur = _state.value
        if (cur.queue.isEmpty()) return
        if (!manual && musicAlarmAndSleepService?.onTrackCompleted() == true) {
            exoPlayer.pause()
            return
        }
        val nextIdx = when {
            !manual && cur.playMode == PlayMode.LOOP_ONE -> cur.currentIndex
            cur.playMode == PlayMode.SHUFFLE && cur.queue.size > 1 -> {
                (cur.queue.indices - cur.currentIndex).random()
            }
            cur.currentIndex + 1 < cur.queue.size -> cur.currentIndex + 1
            cur.playMode == PlayMode.LOOP_ALL || manual -> 0
            else -> {
                val radioStore = autoQueueRadioStore
                val seedTrack = cur.currentTrack
                if (!manual && radioStore != null && radioStore.prefs.value.enabled && seedTrack != null) {
                    val prefs = radioStore.prefs.value
                    val candidatePool = buildList {
                        libraryStore?.let { ls ->
                            addAll(ls.localTracks.value)
                            ls.playlists.value.forEach { addAll(it.tracks) }
                            addAll(ls.history.value.map { it.track })
                        }
                        addAll(repository.favorites.value)
                    }
                    val recentKeys = libraryStore?.history?.value
                        ?.take(20)
                        ?.map { it.track.stableKey }
                        ?.toSet()
                        .orEmpty()
                    val recommendations = autoQueueRadioEngine.recommendNext(
                        seed = seedTrack,
                        candidates = candidatePool,
                        existingQueueKeys = cur.queue.map { it.stableKey }.toSet(),
                        recentHistoryKeys = recentKeys,
                        mode = prefs.mode,
                        limit = prefs.batchSize,
                        bpmCache = bpmAnalysisCache?.all().orEmpty()
                    )
                    if (recommendations.isNotEmpty()) {
                        val addedTracks = recommendations.map { it.track }
                        radioStore.recordEnqueueSummary(addedTracks.size, recommendations.firstOrNull()?.reason)
                        val nextQueue = cur.queue + addedTracks
                        val startNext = cur.queue.size
                        _state.update { it.copy(queue = nextQueue) }
                        loadAndPlay(startNext)
                        return
                    }
                }
                exoPlayer.pause()
                return
            }
        }
        loadAndPlay(nextIdx)
    }

    private fun loadAndPlay(
        index: Int,
        failedResolvers: Set<String> = emptySet(),
        skipStreamCache: Boolean = false,
        initialSeekMs: Long? = null,
        autoplay: Boolean = true
    ) {
        val curQueue = _state.value.queue
        val track = curQueue.getOrNull(index) ?: return
        val gen = loadGeneration.incrementAndGet()
        activeResolverId = null
        activeStreamCacheKey = null
        pendingCacheCandidate = null
        activeFailedResolvers = failedResolvers
        lastFloatingLyricKey = null
        playbackPrecisionStore?.resetAb()
        loadJob?.cancel()
        exoPlayer.stop()
        exoPlayer.clearMediaItems()
        _state.update {
            it.copy(
                currentIndex = index,
                isLoading = true,
                positionMs = initialSeekMs ?: 0L,
                durationMs = ((track.durationSec ?: 0.0) * 1000).toLong(),
                qualityVerified = false,
                qualityDetail = null,
                lyrics = null,
                errorMessage = null,
                abLoopActive = false
            )
        }

        // Apply ReplayGain dB compensation for this track if configured
        replayGainStore?.let { rg ->
            val gainDb = rg.resolvePlaybackGainDb(track.stableKey, track.album)
            audioProcessor.updateConfig { cfg -> cfg.copy(replayGainDb = gainDb) }
        }

        loadJob = scope.launch {
            val isOfflineMode = _state.value.pureOfflineMode
            val sourceOverride = _state.value.preferredSourceOverride
            val isSmbLogicalTrack = track.id.startsWith(SmbLocalStreamProxy.LOGICAL_ID_PREFIX)
            val isRemoteTrack = track.sourceId == "remote" ||
                track.platformCode == "smb" ||
                isSmbLogicalTrack ||
                track.id.startsWith("http://127.0.0.1:")
            val isDirectUrlTrack = track.sourceId == "direct_url"
            val podcastRadioStreamUrl = if (track.sourceId == PodcastRadioService.SOURCE_ID) {
                PodcastRadioService.extractStreamUrl(track)
            } else {
                null
            }

            // 1. Direct local MediaStore track, permanent offline download, library cache, or LRU stream cache
            val offlineFile = offlineDownloadManager?.completedFile(track.stableKey)
            val localFile = offlineFile ?: libraryStore?.localCachedFile(track.stableKey)
            val streamHit = if (!skipStreamCache &&
                sourceOverride == null &&
                failedResolvers.isEmpty() &&
                localFile == null &&
                track.sourceId != "local" &&
                !isRemoteTrack &&
                !isDirectUrlTrack &&
                podcastRadioStreamUrl == null
            ) {
                streamCacheManager?.completeCachedFile(track, _state.value.preferredQuality)
            } else {
                null
            }

            // Pure offline mode guard: block all remote/online streams unless local or cached offline
            val isStrictlyLocalOrCached = track.sourceId == "local" || localFile != null || streamHit != null
            if (isOfflineMode && !isStrictlyLocalOrCached) {
                _state.update {
                    it.copy(
                        isLoading = false,
                        isPlaying = false,
                        errorMessage = "纯离线模式已开启：仅可播放本地音频或已离线缓存曲目，请关闭纯离线模式后再播放在线歌曲"
                    )
                }
                return@launch
            }

            var resolvedRemoteUrl: String? = null
            if (localFile == null && streamHit == null && isRemoteTrack) {
                if (isSmbLogicalTrack) {
                    val smbUrl = withContext(Dispatchers.IO) {
                        smbStreamProxy?.resolvePlaybackUrl(track.id)
                    }
                    ensureActive()
                    if (loadGeneration.get() != gen) return@launch
                    if (smbUrl == null) {
                        _state.update {
                            it.copy(
                                isLoading = false,
                                isPlaying = false,
                                errorMessage = "SMB 共享未就绪或路径无效，请在 SMB 浏览页检查共享配置"
                            )
                        }
                        return@launch
                    }
                    resolvedRemoteUrl = smbUrl
                } else {
                    val baseRemoteUrl = track.id
                    resolvedRemoteUrl = if (
                        remoteLibraryManager != null &&
                        remoteTranscodeStore != null &&
                        (baseRemoteUrl.startsWith("http://", ignoreCase = true) ||
                            baseRemoteUrl.startsWith("https://", ignoreCase = true))
                    ) {
                        remoteLibraryManager.resolveTranscodedStreamUrl(baseRemoteUrl, remoteTranscodeStore)
                    } else {
                        baseRemoteUrl
                    }
                }
            }

            val directUri: Uri? = when {
                track.sourceId == "local" -> Uri.parse(track.id)
                localFile != null -> Uri.fromFile(localFile)
                streamHit != null -> Uri.fromFile(streamHit.first)
                podcastRadioStreamUrl != null -> Uri.parse(podcastRadioStreamUrl)
                isDirectUrlTrack -> Uri.parse(track.id)
                resolvedRemoteUrl != null -> Uri.parse(resolvedRemoteUrl)
                else -> null
            }

            var resolvedQuality: AudioQuality
            var resolvedQualityVerified = false
            var resolvedQualityDetail: String? = null
            var targetUri: Uri
            var explicitMimeType: String? = null
            var channelLabel: String
            var resolverDisplayName: String?

            if (directUri != null) {
                val effectiveHeaderUrl = resolvedRemoteUrl ?: track.id
                val hdrs = if (isRemoteTrack && !isSmbLogicalTrack) remoteHeaderResolver(effectiveHeaderUrl) else emptyMap()
                applyStreamHeaders(hdrs)
                targetUri = directUri
                if (podcastRadioStreamUrl != null && podcastRadioStreamUrl.contains(".m3u8", ignoreCase = true)) {
                    explicitMimeType = MimeTypes.APPLICATION_M3U8
                }
                resolvedQuality = streamHit?.second ?: AudioQuality.FLAC
                val hitKey = streamHit?.let { streamCacheManager?.cacheKey(track, it.second) }
                activeStreamCacheKey = hitKey
                streamCacheManager?.activeKey = hitKey
                channelLabel = when {
                    podcastRadioStreamUrl != null -> if (track.platformCode == "radio") "全球网络电台" else "播客 RSS"
                    isDirectUrlTrack -> "外部直链"
                    isSmbLogicalTrack -> "局域网 SMB"
                    isRemoteTrack -> "远端曲库"
                    track.sourceId == "local" -> "本地文件"
                    else -> "本地缓存"
                }
                resolverDisplayName = when {
                    podcastRadioStreamUrl != null -> if (track.platformCode == "radio") "网络电台" else "播客"
                    isDirectUrlTrack -> "直链"
                    isSmbLogicalTrack -> "SMB 代理"
                    isRemoteTrack -> "远端曲库"
                    track.sourceId == "local" -> "本地曲库"
                    streamHit != null -> "边播边存"
                    else -> "离线缓存"
                }

                // Transparent soft-decoding for local DSD (.dsf / .dff) files
                val dsdCandidateFile = localFile
                    ?: directUri.takeIf { it.scheme == "file" }?.path?.let { File(it) }
                    ?: track.takeIf { it.sourceId == "local" && !it.id.contains("://") }?.id?.let { File(it) }
                if (dsdCandidateFile != null && dsdCandidateFile.exists() && dsdDecoder.isDsdFile(dsdCandidateFile)) {
                    val activeDsdOptions = _dsdDecodeOptions.value.clamped()
                    val decodedWav = runCatching {
                        dsdDecoder.decodeToCachedWav(
                            sourceFile = dsdCandidateFile,
                            cacheDir = dsdCacheDir,
                            options = activeDsdOptions
                        )
                    }.getOrNull()
                    ensureActive()
                    if (loadGeneration.get() != gen) return@launch
                    if (decodedWav != null) {
                        targetUri = Uri.fromFile(decodedWav)
                        resolvedQuality = AudioQuality.FLAC24
                        resolvedQualityVerified = true
                        resolvedQualityDetail = "DSD→PCM ${activeDsdOptions.targetSampleRate.shortLabel}"
                        channelLabel = "本地 DSD 软解"
                        resolverDisplayName = "DSD 软解引擎"
                    }
                }
            } else {
                val tried = failedResolvers.toMutableSet()
                var chosen: ResolvedMediaSource? = null
                var chosenProbe: AudioProbeResult? = null
                var lastProbeFailure: String? = null
                val platform = PlatformCode.normalize(track.platformCode)

                // 2a. Try Official Account Direct Link first when logged in & override is null or "official"
                val officialSvc = officialAccountService
                val officialResolverId = platform?.let { "official_account::$it" }
                val shouldTryOfficial = officialSvc != null &&
                    platform != null &&
                    officialResolverId !in tried &&
                    (sourceOverride == "official" ||
                        (sourceOverride == null && (accountStore == null || accountStore.preferOfficialPlayback.value)))
                if (shouldTryOfficial) {
                    ensureActive()
                    if (loadGeneration.get() != gen) return@launch
                    val officialCandidate = try {
                        officialSvc.resolveOfficialMediaUrl(platform, track, _state.value.preferredQuality)
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        null
                    }
                    if (officialCandidate != null) {
                        val probe = probePlayableAudio(officialCandidate)
                        if (probe.kind != AudioStreamKind.INVALID) {
                            chosen = officialCandidate
                            chosenProbe = probe
                        } else {
                            lastProbeFailure = probe.errorReason
                            tried.add(officialCandidate.resolverId)
                        }
                    } else if (officialResolverId != null && accountStore?.cookieHeader(platform) != null) {
                        tried.add(officialResolverId)
                    }
                }

                // 2b. If specific JS plugin override requested, attempt it first before general failover
                if (chosen == null && sourceOverride != null && sourceOverride != "official" && sourceOverride !in tried) {
                    ensureActive()
                    if (loadGeneration.get() != gen) return@launch
                    val excludeOthers = repository.plugins.value
                        .map { it.id }
                        .filterNot { it == sourceOverride }
                        .toSet() + tried
                    val overrideCandidate = try {
                        repository.resolveMedia(track, _state.value.preferredQuality, excludeResolverIds = excludeOthers)
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        null
                    }
                    if (overrideCandidate != null) {
                        val probe = probePlayableAudio(overrideCandidate)
                        if (probe.kind != AudioStreamKind.INVALID) {
                            chosen = overrideCandidate
                            chosenProbe = probe
                        } else {
                            lastProbeFailure = probe.errorReason
                            tried.add(overrideCandidate.resolverId)
                        }
                    } else {
                        tried.add(sourceOverride)
                    }
                }

                // 2c. Standard JS plugin resolver failover (LX / QT -> CR3 -> MusicFree)
                var attempts = 0
                while (attempts < MAX_RESOLVER_FAILOVER_ATTEMPTS && chosen == null) {
                    attempts++
                    ensureActive()
                    if (loadGeneration.get() != gen) return@launch
                    val candidate = try {
                        repository.resolveMedia(track, _state.value.preferredQuality, excludeResolverIds = tried)
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        null
                    } ?: break

                    val probe = probePlayableAudio(candidate)
                    if (probe.kind != AudioStreamKind.INVALID) {
                        chosen = candidate
                        chosenProbe = probe
                    } else {
                        lastProbeFailure = probe.errorReason
                        tried.add(candidate.resolverId)
                    }
                }
                ensureActive()
                if (loadGeneration.get() != gen) return@launch
                val resolved = chosen
                if (resolved == null) {
                    val msg = if (lastProbeFailure != null) {
                        "已尝试 ${tried.size} 个音源均无法播放（$lastProbeFailure）"
                    } else {
                        "无法解析该歌曲的播放链接，请确认已导入可用 LX / QT / CR3 音源插件"
                    }
                    _state.update { it.copy(isLoading = false, errorMessage = LogRedactor.redact(msg)) }
                    return@launch
                }
                activeResolverId = resolved.resolverId
                activeFailedResolvers = tried
                val chosenKind = chosenProbe?.kind ?: AudioStreamKind.PROGRESSIVE
                if (chosenKind == AudioStreamKind.HLS) {
                    explicitMimeType = MimeTypes.APPLICATION_M3U8
                }
                applyStreamHeaders(resolved.headers)
                targetUri = Uri.parse(resolved.url)
                resolvedQuality = chosenProbe?.verifiedQuality ?: resolved.quality
                resolvedQualityVerified = chosenProbe?.verifiedQuality != null
                resolvedQualityDetail = chosenProbe?.qualityDetail
                if (resolved.resolverId.startsWith("official_account::")) {
                    val platCode = resolved.resolverId.removePrefix("official_account::")
                    resolverDisplayName = "官方直链"
                    channelLabel = "官方直链 · ${platformShortDisplayName(platCode)}"
                } else {
                    val pluginName = repository.plugins.value
                        .firstOrNull { it.id == resolved.resolverId }
                        ?.name
                        ?: resolved.resolverId
                    resolverDisplayName = pluginName
                    channelLabel = "JS 音源 · $pluginName"
                }
                // Defer disk caching until ExoPlayer reaches STATE_READY
                if (chosenKind == AudioStreamKind.PROGRESSIVE && _state.value.cacheWhileListening) {
                    pendingCacheCandidate = track to resolved
                }
            }

            // Resolve initial seek position (explicit override > audiobook/podcast resume or skip-intro)
            val effectiveSeekMs = initialSeekMs ?: audiobookPodcastService?.let { pod ->
                val showKey = ShowPlaybackProfile.showKeyFor(track)
                val hasProfile = pod.showProfiles.value.containsKey(showKey) ||
                    pod.getResumePositionMs(track.stableKey) > 0L
                if (hasProfile) {
                    val profile = pod.getShowProfileForTrack(track)
                    if (profile.playbackRate != _state.value.playbackRate) {
                        setPlaybackSpeedAndPitch(profile.playbackRate, _state.value.pitchSemitones)
                    }
                    pod.resolveStartPositionMs(track.stableKey, showKey).takeIf { it > 0L }
                } else {
                    null
                }
            }

            val metadata = MediaMetadata.Builder()
                .setTitle(track.title)
                .setArtist(track.artist)
                .setAlbumTitle(track.album)
                .apply { track.artworkUrl?.let { setArtworkUri(Uri.parse(it)) } }
                .build()
            val item = MediaItem.Builder()
                .setUri(targetUri)
                .setMediaId(track.stableKey)
                .setMediaMetadata(metadata)
                .apply { explicitMimeType?.let { setMimeType(it) } }
                .build()

            ensureMediaServiceStarted()
            exoPlayer.setMediaItem(item)
            exoPlayer.prepare()
            if (effectiveSeekMs != null && effectiveSeekMs > 0L) {
                exoPlayer.seekTo(effectiveSeekMs)
            }
            if (autoplay) {
                exoPlayer.play()
            } else {
                exoPlayer.pause()
            }
            _state.update {
                it.copy(
                    activeQuality = resolvedQuality,
                    qualityVerified = resolvedQualityVerified,
                    qualityDetail = resolvedQualityDetail,
                    playbackChannelLabel = channelLabel,
                    activeResolverName = resolverDisplayName,
                    isLoading = false
                )
            }
            XinranWidgetProvider.updateAllWidgets(
                appContext,
                titleOverride = track.title,
                artistOverride = track.artist,
                isPlayingOverride = autoplay
            )

            // Record into timestamped play history for Sound Filmstrip & Listening Stats
            scope.launch {
                runCatching { libraryStore?.recordPlay(track) }
            }

            // Report NowPlaying to ScrobbleService and broadcast to SyncRoom on track change
            if (!isOfflineMode && scrobbleService != null) {
                lastScrobbleReportMs = System.currentTimeMillis()
                val startSec = (effectiveSeekMs ?: 0L) / 1000.0
                val durSec = track.durationSec ?: 0.0
                scope.launch {
                    runCatching {
                        scrobbleService.onPlaybackProgress(
                            track = track,
                            positionSeconds = startSec,
                            durationSeconds = durSec,
                            isPlaying = autoplay
                        )
                    }
                }
            }
            if (syncRoomService?.state?.value?.isActive == true) {
                scope.launch {
                    runCatching {
                        syncRoomService.broadcastPlaybackState(
                            track = track,
                            isPlaying = autoplay,
                            positionSeconds = (effectiveSeekMs ?: 0L) / 1000.0
                        )
                    }
                }
            }

            val lyricDoc = if (isOfflineMode) {
                lyricOverrideStore?.resolveDocument(track.stableKey, null)
            } else {
                runCatching { lyricFetcher(track) }.getOrNull()
            }
            ensureActive()
            if (loadGeneration.get() == gen && _state.value.currentTrack?.stableKey == track.stableKey) {
                _state.update { it.copy(lyrics = lyricDoc) }
            }
        }
    }

    private fun platformShortDisplayName(code: String): String = when (PlatformCode.normalize(code)) {
        "wy" -> "网易云"
        "tx" -> "QQ音乐"
        "kg" -> "酷狗"
        "kw" -> "酷我"
        "mg" -> "咪咕"
        "qs" -> "汽水"
        else -> code.uppercase()
    }

    private data class AudioProbeResult(
        val kind: AudioStreamKind,
        val errorReason: String? = null,
        val verifiedQuality: AudioQuality? = null,
        val qualityDetail: String? = null
    )

    private suspend fun probePlayableAudio(source: ResolvedMediaSource): AudioProbeResult = withContext(Dispatchers.IO) {
        val probeClient = okHttpClient.newBuilder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(5, TimeUnit.SECONDS)
            .build()
        val reqBuilder = Request.Builder()
            .url(source.url)
            .header("User-Agent", defaultStreamUserAgent)
            .header("Range", "bytes=0-127")
        for ((k, v) in source.headers) {
            if (k.isNotBlank() && v.isNotBlank()) reqBuilder.header(k, v)
        }
        try {
            probeClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (resp.code !in 200..299) {
                    return@withContext AudioProbeResult(AudioStreamKind.INVALID, "HTTP ${resp.code}")
                }
                val ct = resp.header("Content-Type")?.lowercase().orEmpty()
                val bytes = resp.body?.byteStream()?.let { stream ->
                    val buf = ByteArray(128)
                    var total = 0
                    while (total < buf.size) {
                        val n = stream.read(buf, total, buf.size - total)
                        if (n <= 0) break
                        total += n
                    }
                    if (total > 0) buf.copyOf(total) else ByteArray(0)
                } ?: ByteArray(0)
                if (bytes.isEmpty()) {
                    return@withContext AudioProbeResult(AudioStreamKind.INVALID, "音频流为空")
                }
                val sniffed = AudioStreamSniffer.sniff(bytes)
                if (sniffed != AudioStreamKind.INVALID) {
                    val qualityProbe = AudioQualityProbe.inspectHeader(bytes, ct, source.quality)
                    val detail = qualityProbe?.let { qp ->
                        if (qp.sampleRateHz != null && qp.bitDepth != null) {
                            val khz = if (qp.sampleRateHz % 1000 == 0) {
                                "${qp.sampleRateHz / 1000}kHz"
                            } else {
                                String.format(java.util.Locale.US, "%.1fkHz", qp.sampleRateHz / 1000.0)
                            }
                            "$khz/${qp.bitDepth}bit"
                        } else {
                            null
                        }
                    }
                    return@withContext AudioProbeResult(
                        kind = sniffed,
                        verifiedQuality = qualityProbe?.detectedQuality,
                        qualityDetail = detail
                    )
                }
                if (ct.startsWith("text/html") || ct.startsWith("application/json") || ct.startsWith("text/plain")) {
                    return@withContext AudioProbeResult(AudioStreamKind.INVALID, "返回非音频内容($ct)")
                }
                AudioProbeResult(AudioStreamKind.INVALID, "非标准音频流或加密数据")
            }
        } catch (c: CancellationException) {
            throw c
        } catch (err: Throwable) {
            AudioProbeResult(AudioStreamKind.INVALID, err.localizedMessage ?: "连接超时")
        }
    }

    private fun applyStreamHeaders(headers: Map<String, String>) {
        val merged = LinkedHashMap<String, String>()
        merged["User-Agent"] = defaultStreamUserAgent
        for ((k, v) in headers) {
            if (k.isNotBlank() && v.isNotBlank()) {
                merged[k] = v
            }
        }
        httpDataSourceFactory.setDefaultRequestProperties(merged)
    }

    private fun formatPlaybackError(error: PlaybackException): String {
        val cause = error.cause
        return when (cause) {
            is HttpDataSource.InvalidResponseCodeException ->
                "音频流拒绝访问（HTTP ${cause.responseCode}），建议换源或降低音质重试"
            is HttpDataSource.HttpDataSourceException ->
                "音频流网络加载失败：${cause.cause?.localizedMessage ?: cause.localizedMessage ?: "连接中断"}"
            else -> {
                val rootMsg = cause?.localizedMessage?.takeIf { it.isNotBlank() }
                if (rootMsg != null) "播放失败：$rootMsg" else (error.localizedMessage ?: "播放失败")
            }
        }
    }

    private fun ensureMediaServiceStarted() {
        runCatching {
            appContext.startService(Intent(appContext, MusicPlaybackService::class.java))
        }
    }

    fun release() {
        loadGeneration.incrementAndGet()
        loadJob?.cancel()
        progressJob?.cancel()
        sleepTimerJob?.cancel()
        alarmFadeInJob?.cancel()
        runCatching { equalizer?.release() }
        equalizer = null
        scope.cancel()
        exoPlayer.release()
    }

    companion object {
        private const val MAX_RESOLVER_FAILOVER_ATTEMPTS = 12

        /**
         * Validates tracks coming from untrusted remote sources (Handoff, SyncRoom, Cloud Resume).
         * Blocks `local` tracks, `file://`, `content://`, raw paths, and any non-http/https/smb URI scheme.
         */
        fun isAllowedUntrustedTrack(track: Track): Boolean {
            if (track.sourceId.equals("local", ignoreCase = true)) return false
            val rawId = track.id.trim()
            if (rawId.isEmpty()) return false
            val lower = rawId.lowercase()
            if (lower.startsWith("file:") ||
                lower.startsWith("content:") ||
                lower.startsWith("android.resource:") ||
                lower.startsWith("asset:") ||
                lower.startsWith("data:") ||
                rawId.startsWith("/") ||
                rawId.startsWith("\\")
            ) {
                return false
            }
            if ("://" in rawId) {
                val scheme = lower.substringBefore("://")
                return scheme == "http" || scheme == "https" || scheme == "smb"
            }
            return true
        }
    }
}
