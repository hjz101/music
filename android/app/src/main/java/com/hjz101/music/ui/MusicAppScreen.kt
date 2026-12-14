package com.hjz101.music.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.navigation.RootTabScaffold
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.XinranTheme

private const val PREFS_NAME = "xinran_ui_prefs"
private const val KEY_APPEARANCE_MODE = "appearance_mode"

@Composable
fun MusicAppScreen(
    repository: PluginRepository,
    libraryStore: LibraryStore,
    catalogService: CatalogService,
    playerController: MusicPlayerController,
    onPickJsPluginFile: () -> Unit,
    onRequestScanLocalMusic: () -> Unit,
    statusBanner: String?,
    onClearBanner: () -> Unit
) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE) }
    var appearanceMode by remember {
        mutableStateOf(AppearanceMode.fromKey(prefs.getString(KEY_APPEARANCE_MODE, null)))
    }

    XinranTheme(appearanceMode = appearanceMode) {
        RootTabScaffold(
            repository = repository,
            libraryStore = libraryStore,
            catalogService = catalogService,
            playerController = playerController,
            appearanceMode = appearanceMode,
            onAppearanceChange = { next ->
                appearanceMode = next
                prefs.edit().putString(KEY_APPEARANCE_MODE, next.key).apply()
            },
            onPickJsPluginFile = onPickJsPluginFile,
            onRequestScanLocalMusic = onRequestScanLocalMusic,
            statusBanner = statusBanner,
            onClearBanner = onClearBanner
        )
    }
}
