package com.hjz101.music.tile

import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.hjz101.music.MainActivity
import com.hjz101.music.MusicApplication
import com.hjz101.music.playback.PlaybackUiState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/**
 * Android Quick Settings Tile for Xinran Music:
 * - Shows active play/pause state, current track title, and artist (via API 29+ `qsTile.subtitle`)
 * - Single tap toggles playback via [com.hjz101.music.playback.MusicPlayerController.togglePlayPause]
 *   (or opens [MainActivity] when no track is loaded)
 * - Long-click / open action cleanly launches [MainActivity] using API 34+ `PendingIntent`
 *   with a minSdk 26-compatible legacy `Intent` fallback.
 */
class XinranQuickSettingsTileService : TileService() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var stateCollectorJob: Job? = null

    private data class TilePlaybackSnapshot(
        val title: String?,
        val artist: String?,
        val isPlaying: Boolean
    )

    override fun onStartListening() {
        super.onStartListening()
        val app = applicationContext as? MusicApplication
        if (app == null) {
            renderSnapshot(TilePlaybackSnapshot(null, null, false))
            return
        }
        renderSnapshot(app.playerController.state.value.toTileSnapshot())
        stateCollectorJob?.cancel()
        stateCollectorJob = serviceScope.launch {
            app.playerController.state
                .map { it.toTileSnapshot() }
                .distinctUntilChanged()
                .collect { snapshot -> renderSnapshot(snapshot) }
        }
    }

    override fun onStopListening() {
        stateCollectorJob?.cancel()
        stateCollectorJob = null
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        val app = applicationContext as? MusicApplication
        val controller = app?.playerController
        val currentState = controller?.state?.value
        if (controller != null && currentState?.currentTrack != null) {
            controller.togglePlayPause()
            renderSnapshot(
                TilePlaybackSnapshot(
                    title = currentState.currentTrack?.title,
                    artist = currentState.currentTrack?.artist,
                    isPlaying = !currentState.isPlaying
                )
            )
        } else {
            openMainActivity()
        }
    }

    override fun onDestroy() {
        stateCollectorJob?.cancel()
        serviceScope.cancel()
        super.onDestroy()
    }

    /**
     * Launches [MainActivity] and collapses the Quick Settings shade,
     * cleanly guarding API 34+ `PendingIntent` vs legacy `Intent` for `minSdk = 26`.
     */
    fun openMainActivity() {
        val launch = Runnable { launchMainActivityAndCollapse() }
        if (isLocked) {
            unlockAndRun(launch)
        } else {
            launch.run()
        }
    }

    private fun launchMainActivityAndCollapse() {
        val intent = buildMainActivityIntent(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                REQUEST_CODE_OPEN_APP,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    private fun renderSnapshot(snapshot: TilePlaybackSnapshot) {
        val tile = qsTile ?: return
        val hasTrack = !snapshot.title.isNullOrBlank()
        val displayTitle = snapshot.title?.takeIf { it.isNotBlank() } ?: DEFAULT_TILE_LABEL
        val displayArtist = snapshot.artist?.takeIf { it.isNotBlank() } ?: "未知歌手"

        tile.state = if (snapshot.isPlaying) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = displayTitle
        tile.icon = Icon.createWithResource(
            this,
            if (snapshot.isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
        )

        val subtitleText = if (hasTrack) {
            val stateLabel = if (snapshot.isPlaying) "播放中" else "已暂停"
            "$displayArtist · $stateLabel"
        } else {
            "轻触打开欣然音乐"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = subtitleText
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            tile.contentDescription = "$displayTitle，$subtitleText"
        }
        tile.updateTile()
    }

    private fun PlaybackUiState.toTileSnapshot(): TilePlaybackSnapshot = TilePlaybackSnapshot(
        title = currentTrack?.title,
        artist = currentTrack?.artist,
        isPlaying = isPlaying
    )

    companion object {
        private const val DEFAULT_TILE_LABEL = "欣然音乐"
        private const val REQUEST_CODE_OPEN_APP = 3011

        fun buildMainActivityIntent(context: Context): Intent =
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }

        fun requestListeningUpdate(context: Context) {
            runCatching {
                requestListeningState(
                    context.applicationContext,
                    ComponentName(context.applicationContext, XinranQuickSettingsTileService::class.java)
                )
            }
        }
    }
}
