package com.hjz101.music.playback

import android.content.Context
import android.content.Intent
import android.media.audiofx.Equalizer
import android.net.Uri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.EqPreset
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.StreamCacheManager
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.PluginRepository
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
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import com.hjz101.music.model.ResolvedMediaSource
import java.util.concurrent.TimeUnit
import okhttp3.Request
import kotlinx.coroutines.withContext
import java.io.IOException
import java.util.concurrent.atomic.AtomicLong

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
    val sleepTimerRemainingSec: Int? = null
) {
    val currentTrack: Track? get() = queue.getOrNull(currentIndex)
}

class MusicPlayerController(
    context: Context,
    private val repository: PluginRepository,
    private val libraryStore: LibraryStore? = null,
    private val streamCacheManager: StreamCacheManager? = null,
    private val offlineDownloadManager: OfflineDownloadManager? = null,
    private val remoteHeaderResolver: (String) -> Map<String, String> = { emptyMap() },
    private val lyricFetcher: suspend (Track) -> LyricDocument? = { repository.fetchLyrics(it) }
) {
    private val appContext = context.applicationContext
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

    val exoPlayer: ExoPlayer = ExoPlayer.Builder(appContext)
        .setMediaSourceFactory(DefaultMediaSourceFactory(dataSourceFactory))
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                .setUsage(C.USAGE_MEDIA)
                .build(),
            true
        )
        .setHandleAudioBecomingNoisy(true)
        .build()

    private val _state = MutableStateFlow(PlaybackUiState())
    val state: StateFlow<PlaybackUiState> = _state.asStateFlow()

    private var equalizer: Equalizer? = null
    private var loadJob: Job? = null
    private var activeResolverId: String? = null
    private var activeStreamCacheKey: String? = null
    private var pendingCacheCandidate: Pair<Track, ResolvedMediaSource>? = null
    private var activeFailedResolvers: Set<String> = emptySet()
    private var progressJob: Job? = null
    private var sleepTimerJob: Job? = null

    init {
        exoPlayer.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                _state.update { it.copy(isPlaying = isPlaying) }
                XinranWidgetProvider.updateAllWidgets(appContext, isPlayingOverride = isPlaying)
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
                        val (cachedTrack, cachedSource) = candidate
                        streamCacheManager?.let { cache ->
                            cache.activeKey = cache.cacheKey(cachedTrack, cachedSource.quality)
                            scope.launch {
                                runCatching { cache.cacheRemoteInBackground(cachedTrack, cachedSource, okHttpClient) }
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
                if (exoPlayer.isPlaying) {
                    val pos = exoPlayer.currentPosition.coerceAtLeast(0L)
                    val dur = exoPlayer.duration.takeIf { it > 0 } ?: _state.value.durationMs
                    _state.update { it.copy(positionMs = pos, durationMs = dur) }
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

    fun refreshLyrics(onComplete: (Boolean) -> Unit = {}) {
        val track = _state.value.currentTrack ?: return
        val gen = loadGeneration.get()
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
        val nextIdx = when {
            !manual && cur.playMode == PlayMode.LOOP_ONE -> cur.currentIndex
            cur.playMode == PlayMode.SHUFFLE && cur.queue.size > 1 -> {
                (cur.queue.indices - cur.currentIndex).random()
            }
            cur.currentIndex + 1 < cur.queue.size -> cur.currentIndex + 1
            cur.playMode == PlayMode.LOOP_ALL || manual -> 0
            else -> {
                exoPlayer.pause()
                return
            }
        }
        loadAndPlay(nextIdx)
    }

    private fun loadAndPlay(
        index: Int,
        failedResolvers: Set<String> = emptySet(),
        skipStreamCache: Boolean = false
    ) {
        val curQueue = _state.value.queue
        val track = curQueue.getOrNull(index) ?: return
        val gen = loadGeneration.incrementAndGet()
        activeResolverId = null
        activeStreamCacheKey = null
        pendingCacheCandidate = null
        activeFailedResolvers = failedResolvers
        loadJob?.cancel()
        exoPlayer.stop()
        exoPlayer.clearMediaItems()
        _state.update {
            it.copy(
                currentIndex = index,
                isLoading = true,
                positionMs = 0L,
                durationMs = ((track.durationSec ?: 0.0) * 1000).toLong(),
                qualityVerified = false,
                qualityDetail = null,
                lyrics = null,
                errorMessage = null
            )
        }

        loadJob = scope.launch {
            // 1. Direct local MediaStore track, permanent offline download, library cache, or LRU stream cache
            val offlineFile = offlineDownloadManager?.completedFile(track.stableKey)
            val localFile = offlineFile ?: libraryStore?.localCachedFile(track.stableKey)
            val streamHit = if (!skipStreamCache && failedResolvers.isEmpty() && localFile == null &&
                track.sourceId != "local" && track.sourceId != "remote"
            ) {
                streamCacheManager?.completeCachedFile(track, _state.value.preferredQuality)
            } else {
                null
            }
            val directUri: Uri? = when {
                track.sourceId == "local" -> Uri.parse(track.id)
                track.sourceId == "remote" -> Uri.parse(track.id)
                localFile != null -> Uri.fromFile(localFile)
                streamHit != null -> Uri.fromFile(streamHit.first)
                else -> null
            }

            val resolvedQuality: AudioQuality
            var resolvedQualityVerified = false
            var resolvedQualityDetail: String? = null
            val targetUri: Uri
            var explicitMimeType: String? = null
            if (directUri != null) {
                val hdrs = if (track.sourceId == "remote") remoteHeaderResolver(track.id) else emptyMap()
                applyStreamHeaders(hdrs)
                targetUri = directUri
                resolvedQuality = streamHit?.second ?: AudioQuality.FLAC
                val hitKey = streamHit?.let { streamCacheManager?.cacheKey(track, it.second) }
                activeStreamCacheKey = hitKey
                streamCacheManager?.activeKey = hitKey
            } else {
                val tried = failedResolvers.toMutableSet()
                var chosen: ResolvedMediaSource? = null
                var chosenProbe: AudioProbeResult? = null
                var lastProbeFailure: String? = null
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
                // Defer disk caching until ExoPlayer reaches STATE_READY
                if (chosenKind == AudioStreamKind.PROGRESSIVE) {
                    pendingCacheCandidate = track to resolved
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
            exoPlayer.play()
            _state.update {
                it.copy(
                    activeQuality = resolvedQuality,
                    qualityVerified = resolvedQualityVerified,
                    qualityDetail = resolvedQualityDetail,
                    isLoading = false
                )
            }
            XinranWidgetProvider.updateAllWidgets(
                appContext,
                titleOverride = track.title,
                artistOverride = track.artist,
                isPlayingOverride = true
            )

            // Record into timestamped play history for Sound Filmstrip & Listening Stats
            scope.launch {
                runCatching { libraryStore?.recordPlay(track) }
            }

            val lyricDoc = runCatching { lyricFetcher(track) }.getOrNull()
            ensureActive()
            if (loadGeneration.get() == gen && _state.value.currentTrack?.stableKey == track.stableKey) {
                _state.update { it.copy(lyrics = lyricDoc) }
            }
        }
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
        runCatching { equalizer?.release() }
        equalizer = null
        scope.cancel()
        exoPlayer.release()
    }

    companion object {
        private const val MAX_RESOLVER_FAILOVER_ATTEMPTS = 12
    }
}
