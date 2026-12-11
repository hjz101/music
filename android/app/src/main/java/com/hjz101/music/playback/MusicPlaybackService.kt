package com.hjz101.music.playback

import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.hjz101.music.MusicApplication

class MusicPlaybackService : MediaSessionService() {
    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        // Share the Application-owned ExoPlayer so UI, notification, lock screen & Bluetooth stay unified.
        val sharedPlayer = (application as MusicApplication).playerController.exoPlayer
        mediaSession = MediaSession.Builder(this, sharedPlayer).build()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = mediaSession

    override fun onDestroy() {
        mediaSession?.release()
        mediaSession = null
        super.onDestroy()
    }
}
