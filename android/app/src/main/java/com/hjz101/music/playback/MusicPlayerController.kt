package com.hjz101.music.playback

import android.content.Context
import android.net.Uri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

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
    val lyrics: LyricDocument? = null,
    val errorMessage: String? = null
) {
    val currentTrack: Track? get() = queue.getOrNull(currentIndex)
}

class MusicPlayerController(
    context: Context,
    private val repository: PluginRepository
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val okHttpClient = OkHttpClient()
    private val dataSourceFactory = OkHttpDataSource.Factory(okHttpClient)

    private val exoPlayer: ExoPlayer = ExoPlayer.Builder(context.applicationContext)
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

    private var loadJob: Job? = null
    private var progressJob: Job? = null

    init {
        exoPlayer.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                _state.update { it.copy(isPlaying = isPlaying) }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_READY) {
                    val dur = exoPlayer.duration.takeIf { it > 0 } ?: 0L
                    _state.update { it.copy(durationMs = dur, isLoading = false) }
                } else if (playbackState == Player.STATE_ENDED) {
                    advance(manual = false)
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                _state.update {
                    it.copy(
                        isPlaying = false,
                        isLoading = false,
                        errorMessage = LogRedactor.redact(error.localizedMessage ?: "播放失败")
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
                delay(250)
            }
        }
    }

    fun playTracks(tracks: List<Track>, startIndex: Int = 0) {
        if (tracks.isEmpty()) return
        val clamped = startIndex.coerceIn(0, tracks.lastIndex)
        _state.update { it.copy(queue = tracks, currentIndex = clamped, errorMessage = null) }
        loadAndPlay(clamped)
    }

    fun togglePlayPause() {
        if (exoPlayer.isPlaying) {
            exoPlayer.pause()
        } else if (exoPlayer.mediaItemCount > 0) {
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

    private fun loadAndPlay(index: Int) {
        val curQueue = _state.value.queue
        val track = curQueue.getOrNull(index) ?: return
        loadJob?.cancel()
        exoPlayer.pause()
        _state.update {
            it.copy(
                currentIndex = index,
                isLoading = true,
                positionMs = 0L,
                durationMs = ((track.durationSec ?: 0.0) * 1000).toLong(),
                lyrics = null,
                errorMessage = null
            )
        }

        loadJob = scope.launch {
            val resolved = repository.resolveMedia(track, _state.value.preferredQuality)
            if (resolved == null) {
                _state.update { it.copy(isLoading = false, errorMessage = "无法解析该歌曲的播放链接") }
                return@launch
            }
            dataSourceFactory.setDefaultRequestProperties(resolved.headers)
            val metadata = MediaMetadata.Builder()
                .setTitle(track.title)
                .setArtist(track.artist)
                .setAlbumTitle(track.album)
                .apply { track.artworkUrl?.let { setArtworkUri(Uri.parse(it)) } }
                .build()
            val item = MediaItem.Builder()
                .setUri(resolved.url)
                .setMediaId(track.stableKey)
                .setMediaMetadata(metadata)
                .build()

            exoPlayer.setMediaItem(item)
            exoPlayer.prepare()
            exoPlayer.play()
            _state.update { it.copy(activeQuality = resolved.quality, isLoading = false) }

            val lyricDoc = repository.fetchLyrics(track)
            if (_state.value.currentTrack?.stableKey == track.stableKey) {
                _state.update { it.copy(lyrics = lyricDoc) }
            }
        }
    }

    fun release() {
        loadJob?.cancel()
        progressJob?.cancel()
        scope.cancel()
        exoPlayer.release()
    }
}
