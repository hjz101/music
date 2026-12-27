package com.hjz101.music.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.hjz101.music.MusicApplication
import com.hjz101.music.ui.navigation.RootTabScaffold
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.XinranTheme

private const val PREFS_NAME = "xinran_ui_prefs"
private const val KEY_APPEARANCE_MODE = "appearance_mode"
private const val KEY_SHAKE_TO_SKIP = "shake_to_skip"

@Composable
fun MusicAppScreen(
    app: MusicApplication,
    requestedTabIndex: Int?,
    onClearRequestedTab: () -> Unit,
    onPickJsPluginFile: () -> Unit,
    onRequestScanLocalMusic: () -> Unit,
    onEnterLyricsPiP: () -> Unit,
    statusBanner: String?,
    onClearBanner: () -> Unit
) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE) }
    var appearanceMode by remember {
        mutableStateOf(AppearanceMode.fromKey(prefs.getString(KEY_APPEARANCE_MODE, null)))
    }
    var shakeToSkipEnabled by remember {
        val initial = prefs.getBoolean(KEY_SHAKE_TO_SKIP, false)
        app.shakeToSkipManager.setEnabled(initial)
        mutableStateOf(initial)
    }

    val customTheme by app.customThemeStore.themeConfig.collectAsState()
    val experience by app.customThemeStore.experience.collectAsState()
    val deepLinkEvent by app.deepLinkEvent.collectAsState()

    val effectiveAppearanceMode = if (experience.autoFollowSystemTheme) {
        AppearanceMode.SYSTEM
    } else {
        appearanceMode
    }

    LaunchedEffect(experience.allowMultiAppAudio) {
        app.playerController.setAllowMultiAppAudio(experience.allowMultiAppAudio)
    }

    LaunchedEffect(experience.cacheWhileListening) {
        app.playerController.setCacheWhileListening(experience.cacheWhileListening)
    }

    LaunchedEffect(experience.pureOfflineMode) {
        app.playerController.setPureOfflineMode(experience.pureOfflineMode)
    }

    XinranTheme(
        appearanceMode = effectiveAppearanceMode,
        customTheme = customTheme,
        fontFamilyOption = experience.globalFontFamily
    ) {
        RootTabScaffold(
            app = app,
            appearanceMode = effectiveAppearanceMode,
            shakeToSkipEnabled = shakeToSkipEnabled,
            requestedTabIndex = requestedTabIndex,
            onClearRequestedTab = onClearRequestedTab,
            deepLinkEvent = deepLinkEvent,
            onClearDeepLink = { app.clearDeepLinkEvent() },
            onAppearanceChange = { next ->
                appearanceMode = next
                prefs.edit().putString(KEY_APPEARANCE_MODE, next.key).apply()
                app.customThemeStore.updateExperience(
                    experience.copy(autoFollowSystemTheme = next == AppearanceMode.SYSTEM)
                )
            },
            onToggleShakeToSkip = { enabled ->
                shakeToSkipEnabled = enabled
                app.shakeToSkipManager.setEnabled(enabled)
                prefs.edit().putBoolean(KEY_SHAKE_TO_SKIP, enabled).apply()
            },
            onPickJsPluginFile = onPickJsPluginFile,
            onRequestScanLocalMusic = onRequestScanLocalMusic,
            onEnterLyricsPiP = onEnterLyricsPiP,
            statusBanner = statusBanner,
            onClearBanner = onClearBanner
        )
    }
}
