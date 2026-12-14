package com.hjz101.music.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import com.hjz101.music.MainActivity
import com.hjz101.music.MusicApplication
import com.hjz101.music.R

class XinranWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        val app = context.applicationContext as? MusicApplication
        val state = app?.playerController?.state?.value
        val title = state?.currentTrack?.title ?: "欣然音乐"
        val artist = state?.currentTrack?.artist ?: "点击进入曲库开始播放"
        val isPlaying = state?.isPlaying == true

        for (widgetId in appWidgetIds) {
            val views = buildViews(context, title, artist, isPlaying)
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        val app = context.applicationContext as? MusicApplication ?: return
        when (intent.action) {
            ACTION_TOGGLE_PLAY -> {
                app.playerController.togglePlayPause()
                updateAllWidgets(context)
            }
            ACTION_NEXT -> {
                app.playerController.next()
                updateAllWidgets(context)
            }
            ACTION_PREV -> {
                app.playerController.previous()
                updateAllWidgets(context)
            }
        }
    }

    companion object {
        const val ACTION_TOGGLE_PLAY = "com.hjz101.music.widget.ACTION_TOGGLE_PLAY"
        const val ACTION_NEXT = "com.hjz101.music.widget.ACTION_NEXT"
        const val ACTION_PREV = "com.hjz101.music.widget.ACTION_PREV"

        fun updateAllWidgets(
            context: Context,
            titleOverride: String? = null,
            artistOverride: String? = null,
            isPlayingOverride: Boolean? = null
        ) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, XinranWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return

            val app = context.applicationContext as? MusicApplication
            val state = app?.playerController?.state?.value
            val title = titleOverride ?: state?.currentTrack?.title ?: "欣然音乐"
            val artist = artistOverride ?: state?.currentTrack?.artist ?: "点击进入曲库开始播放"
            val isPlaying = isPlayingOverride ?: (state?.isPlaying == true)

            for (id in ids) {
                manager.updateAppWidget(id, buildViews(context, title, artist, isPlaying))
            }
        }

        private fun buildViews(
            context: Context,
            title: String,
            artist: String,
            isPlaying: Boolean
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.widget_xinran_player)
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_artist, artist)
            views.setTextViewText(R.id.widget_btn_play, if (isPlaying) "❚❚" else "▶")

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(
                context, 0, openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)
            views.setOnClickPendingIntent(R.id.widget_btn_prev, broadcastPending(context, 1, ACTION_PREV))
            views.setOnClickPendingIntent(R.id.widget_btn_play, broadcastPending(context, 2, ACTION_TOGGLE_PLAY))
            views.setOnClickPendingIntent(R.id.widget_btn_next, broadcastPending(context, 3, ACTION_NEXT))
            return views
        }

        private fun broadcastPending(context: Context, reqCode: Int, action: String): PendingIntent {
            val intent = Intent(context, XinranWidgetProvider::class.java).apply { this.action = action }
            return PendingIntent.getBroadcast(
                context, reqCode, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }
    }
}
