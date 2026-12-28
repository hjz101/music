package com.hjz101.music.hardware

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.hjz101.music.MusicApplication
import kotlinx.coroutines.launch

/**
 * Non-exported BroadcastReceiver triggered by [android.app.AlarmManager] for
 * [MusicAlarmAndSleepService.ACTION_MUSIC_ALARM]. Wakes playback with a gradual fade-in
 * and reschedules repeating alarms.
 */
class MusicAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != MusicAlarmAndSleepService.ACTION_MUSIC_ALARM) return
        val app = context.applicationContext as? MusicApplication ?: return
        val config = app.musicAlarmAndSleepService.alarm.value
        if (!config.enabled) return

        val pendingResult = goAsync()
        app.appScope.launch {
            try {
                val fallbackTracks = buildList {
                    addAll(app.repository.favorites.value.shuffled())
                    if (isEmpty()) addAll(app.libraryStore.localTracks.value.shuffled())
                    if (isEmpty()) addAll(app.libraryStore.cachedTracks.value.map { it.track }.shuffled())
                }
                app.playerController.startAlarmFadeIn(config, fallbackTracks)
                if (config.repeatDays.isNotEmpty()) {
                    app.musicAlarmAndSleepService.updateAlarm(config)
                } else {
                    app.musicAlarmAndSleepService.updateAlarm(config.copy(enabled = false))
                }
            } finally {
                pendingResult.finish()
            }
        }
    }
}
