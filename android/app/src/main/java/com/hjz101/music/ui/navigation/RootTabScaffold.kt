package com.hjz101.music.ui.navigation

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.MusicApplication
import com.hjz101.music.model.Track
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.components.LocalHazeState
import com.hjz101.music.ui.screens.DiscoverScreen
import com.hjz101.music.ui.screens.EntityDetailDialog
import com.hjz101.music.ui.screens.LibraryMaintenanceDialog
import com.hjz101.music.ui.screens.LibraryScreen
import com.hjz101.music.ui.screens.LosslessTranscodeDialog
import com.hjz101.music.ui.screens.NowPlayingSheet
import com.hjz101.music.ui.screens.RemoteLibraryDialog
import com.hjz101.music.ui.screens.SearchScreen
import com.hjz101.music.ui.screens.SettingsScreen
import com.hjz101.music.ui.screens.SourcesHubScreen
import com.hjz101.music.ui.screens.WiFiTransferDialog
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import com.hjz101.music.ui.theme.rememberArtworkPalette
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import kotlinx.coroutines.launch
import java.io.File

private enum class RootTab(val index: Int, val label: String, val icon: ImageVector) {
    LIBRARY(0, "曲库", Icons.Default.LibraryMusic),
    DISCOVER(1, "发现", Icons.Default.AutoAwesome),
    SEARCH(2, "搜索", Icons.Default.Search),
    SOURCES(3, "音源", Icons.Default.GraphicEq),
    SETTINGS(4, "设置", Icons.Default.Tune)
}

@Composable
fun RootTabScaffold(
    app: MusicApplication,
    appearanceMode: AppearanceMode,
    shakeToSkipEnabled: Boolean,
    requestedTabIndex: Int?,
    onClearRequestedTab: () -> Unit,
    onAppearanceChange: (AppearanceMode) -> Unit,
    onToggleShakeToSkip: (Boolean) -> Unit,
    onPickJsPluginFile: () -> Unit,
    onRequestScanLocalMusic: () -> Unit,
    onEnterLyricsPiP: () -> Unit,
    statusBanner: String?,
    onClearBanner: () -> Unit
) {
    val repository = app.repository
    val libraryStore = app.libraryStore
    val catalogService = app.catalogService
    val playerController = app.playerController

    val playback by playerController.state.collectAsState()
    val favorites by repository.favorites.collectAsState()
    val playlists by libraryStore.playlists.collectAsState()
    val history by libraryStore.history.collectAsState()
    val cachedTracks by libraryStore.cachedTracks.collectAsState()
    val localTracks by libraryStore.localTracks.collectAsState()
    val favoriteKeys = remember(favorites) { favorites.map { it.stableKey }.toSet() }
    val cachedKeys = remember(cachedTracks) { cachedTracks.map { it.track.stableKey }.toSet() }
    val plugins by repository.plugins.collectAsState()
    val scope = rememberCoroutineScope()
    val hazeState = remember { HazeState() }

    var selectedTab by remember { mutableIntStateOf(0) }
    var showNowPlaying by remember { mutableStateOf(false) }
    var showRemoteLibrary by remember { mutableStateOf(false) }
    var showWiFiTransfer by remember { mutableStateOf(false) }
    var showMaintenance by remember { mutableStateOf(false) }
    var showLosslessTranscode by remember { mutableStateOf(false) }
    var inspectingArtist by remember { mutableStateOf<String?>(null) }

    var searchQuery by remember { mutableStateOf("") }
    var searchResults by remember { mutableStateOf<List<Track>>(emptyList()) }
    var isSearching by remember { mutableStateOf(false) }
    var localNotice by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(requestedTabIndex) {
        if (requestedTabIndex != null && requestedTabIndex in 0..4) {
            selectedTab = requestedTabIndex
            onClearRequestedTab()
        }
    }

    val effectiveNotice = statusBanner ?: localNotice ?: playback.errorMessage
    val hasMiniPlayer = playback.currentTrack != null
    val contentBottomPadding = if (hasMiniPlayer) 186.dp else 112.dp

    val libraryPool = remember(favorites, history, localTracks, playlists) {
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in favorites + history.map { it.track } + localTracks + playlists.flatMap { it.tracks }) {
                if (seen.add(t.stableKey)) add(t)
            }
        }
    }

    fun triggerSearch(overrideQuery: String? = null) {
        val q = (overrideQuery ?: searchQuery).trim()
        if (q.isEmpty()) return
        searchQuery = q
        scope.launch {
            isSearching = true
            localNotice = null
            val remoteMatches = catalogService.searchAll(q)
            val localMatches = libraryPool.filter {
                it.title.contains(q, ignoreCase = true) ||
                    it.artist.contains(q, ignoreCase = true) ||
                    (it.album?.contains(q, ignoreCase = true) == true)
            }
            val seen = LinkedHashSet<String>()
            searchResults = buildList {
                for (t in remoteMatches + localMatches) {
                    if (seen.add(t.stableKey)) add(t)
                }
            }
            if (searchResults.isEmpty()) {
                localNotice = when {
                    plugins.isEmpty() -> "请先在「设置」导入音源插件"
                    !repository.hasSearchCapablePlugin() -> "当前仅安装了 LX/QT 播放解析源，请在「设置」导入 MusicFree 搜索插件或 plugins.json 订阅"
                    else -> "未找到相关歌曲"
                }
            }
            isSearching = false
        }
    }

    CompositionLocalProvider(LocalHazeState provides hazeState) {
        Box(modifier = Modifier.fillMaxSize()) {
            PastelMeshBackground(
                modifier = Modifier
                    .fillMaxSize()
                    .hazeSource(state = hazeState)
            ) {
                when (selectedTab) {
                    RootTab.LIBRARY.index -> LibraryScreen(
                        libraryStore = libraryStore,
                        favorites = favorites,
                        playlists = playlists,
                        history = history,
                        cachedTracks = cachedTracks,
                        localTracks = localTracks,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onCreatePlaylist = { name ->
                            scope.launch {
                                libraryStore.createPlaylist(name)
                                localNotice = "已创建歌单「$name」"
                            }
                        },
                        onScanLocalMusic = onRequestScanLocalMusic
                    )

                    RootTab.DISCOVER.index -> DiscoverScreen(
                        catalogService = catalogService,
                        libraryPool = libraryPool,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onJumpToSearch = { selectedTab = RootTab.SEARCH.index },
                        onJumpToSources = { selectedTab = RootTab.SOURCES.index }
                    )

                    RootTab.SEARCH.index -> SearchScreen(
                        query = searchQuery,
                        onQueryChange = { searchQuery = it },
                        results = searchResults,
                        isSearching = isSearching,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onSearch = { triggerSearch() },
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } }
                    )

                    RootTab.SOURCES.index -> SourcesHubScreen(
                        plugins = plugins,
                        catalogService = catalogService,
                        favoriteKeys = favoriteKeys,
                        currentTrackKey = playback.currentTrack?.stableKey,
                        bottomPadding = contentBottomPadding,
                        onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
                        onToggleFavorite = { track -> scope.launch { repository.toggleFavorite(track) } },
                        onOpenSettings = { selectedTab = RootTab.SETTINGS.index }
                    )

                    else -> SettingsScreen(
                        plugins = plugins,
                        appearanceMode = appearanceMode,
                        shakeToSkipEnabled = shakeToSkipEnabled,
                        pluginConfigDir = File(app.storageRootDir, "plugin_configs"),
                        bottomPadding = contentBottomPadding,
                        onAppearanceChange = onAppearanceChange,
                        onToggleShakeToSkip = onToggleShakeToSkip,
                        onOpenRemoteLibrary = { showRemoteLibrary = true },
                        onOpenWiFiTransfer = { showWiFiTransfer = true },
                        onOpenLibraryMaintenance = { showMaintenance = true },
                        onOpenLosslessTranscode = { showLosslessTranscode = true },
                        onPickJsPluginFile = onPickJsPluginFile,
                        onImportPluginUrl = { url ->
                            scope.launch {
                                localNotice = "正在拉取插件或订阅链接..."
                                runCatching { repository.importFromUrlOrSubscription(url) }
                                    .onSuccess { list ->
                                        localNotice = if (list.size == 1) {
                                            "已导入音源：${list.first().name}"
                                        } else {
                                            "已从订阅批量导入 ${list.size} 个音源插件"
                                        }
                                    }
                                    .onFailure { localNotice = "导入失败：${LogRedactor.redact(it.message ?: "未知错误")}" }
                            }
                        },
                        onDeletePlugin = { id ->
                            scope.launch { repository.deletePlugin(id) }
                        },
                        onNotify = { msg -> localNotice = msg }
                    )
                }
            }

            // Floating top Liquid Glass status banner
            AnimatedVisibility(
                visible = !effectiveNotice.isNullOrBlank(),
                enter = fadeIn() + slideInVertically { -it },
                exit = fadeOut() + slideOutVertically { -it },
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .statusBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 8.dp)
            ) {
                val colors = LocalXinranColors.current
                LiquidGlassCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 18.dp,
                    strong = true,
                    enableAgsl = true
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = effectiveNotice.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        IconButton(
                            onClick = {
                                localNotice = null
                                onClearBanner()
                            },
                            modifier = Modifier.size(28.dp)
                        ) {
                            Icon(
                                Icons.Default.Close,
                                contentDescription = "关闭提示",
                                tint = colors.textSecondary,
                                modifier = Modifier.size(16.dp)
                            )
                        }
                    }
                }
            }

            // Floating bottom overlay: Liquid Glass MiniPlayerBar + 5-Tab Liquid Glass Dock
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                AnimatedVisibility(
                    visible = hasMiniPlayer,
                    enter = fadeIn() + slideInVertically { it / 2 },
                    exit = fadeOut() + slideOutVertically { it / 2 }
                ) {
                    LiquidMiniPlayerBar(
                        state = playback,
                        onOpen = { showNowPlaying = true },
                        onTogglePlay = { playerController.togglePlayPause() },
                        onNext = { playerController.next() }
                    )
                }

                LiquidGlassBottomDock(
                    selectedTab = selectedTab,
                    onSelectTab = { selectedTab = it }
                )
            }
        }
    }

    if (showNowPlaying && playback.currentTrack != null) {
        val activeTrack = playback.currentTrack!!
        NowPlayingSheet(
            state = playback,
            isFavorite = activeTrack.stableKey in favoriteKeys,
            isCached = activeTrack.stableKey in cachedKeys,
            lyricOverrideStore = app.lyricOverrideStore,
            bookmarkStore = app.bookmarkStore,
            metadataOverrideStore = app.metadataOverrideStore,
            onDismiss = { showNowPlaying = false },
            onTogglePlay = { playerController.togglePlayPause() },
            onPrev = { playerController.previous() },
            onNext = { playerController.next() },
            onSeek = { playerController.seekTo(it) },
            onCycleMode = { playerController.cyclePlayMode() },
            onToggleFav = { scope.launch { repository.toggleFavorite(activeTrack) } },
            onSelectQueueIndex = { idx -> playerController.playAtQueueIndex(idx) },
            onRemoveQueueIndex = { idx -> playerController.removeFromQueue(idx) },
            onToggleEq = { enabled -> playerController.setEqEnabled(enabled) },
            onSelectEqPreset = { preset -> playerController.applyEqPreset(preset) },
            onEqBandChange = { band, level -> playerController.setEqBandLevel(band, level) },
            onSetSleepTimer = { mins -> playerController.setSleepTimerMinutes(mins) },
            onDownloadCurrent = {
                scope.launch {
                    if (activeTrack.sourceId == "local") {
                        localNotice = "该歌曲已是本地音频"
                        return@launch
                    }
                    localNotice = "正在离线缓存《${activeTrack.title}》..."
                    runCatching {
                        val resolved = repository.resolveMedia(activeTrack, playback.preferredQuality)
                            ?: error("未获取到可下载音频流")
                        libraryStore.cacheTrackAudio(activeTrack, resolved)
                    }.onSuccess {
                        localNotice = "已离线缓存《${activeTrack.title}》"
                    }.onFailure { err ->
                        localNotice = "缓存失败：${LogRedactor.redact(err.message ?: "未知错误")}"
                    }
                }
            },
            onEnterLyricsPiP = {
                showNowPlaying = false
                onEnterLyricsPiP()
            },
            onOpenArtistDetail = { artistName ->
                showNowPlaying = false
                inspectingArtist = artistName
            },
            onRefreshLyrics = {
                localNotice = "正在跨源重新匹配精准歌词..."
                playerController.refreshLyrics { found ->
                    localNotice = if (found) "已重新匹配歌词" else "未找到更准确的歌词"
                }
            },
            onNotify = { msg -> localNotice = msg }
        )
    }

    if (showRemoteLibrary) {
        RemoteLibraryDialog(
            remoteManager = app.remoteLibraryManager,
            maintenanceService = app.maintenanceService,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onNotify = { msg -> localNotice = msg },
            onDismiss = { showRemoteLibrary = false }
        )
    }

    if (showWiFiTransfer) {
        WiFiTransferDialog(
            server = app.wifiTransferServer,
            onDismiss = { showWiFiTransfer = false }
        )
    }

    if (showMaintenance) {
        LibraryMaintenanceDialog(
            maintenanceService = app.maintenanceService,
            favorites = favorites,
            onNotify = { msg -> localNotice = msg },
            onDismiss = { showMaintenance = false }
        )
    }

    if (showLosslessTranscode) {
        LosslessTranscodeDialog(
            localTracks = localTracks,
            outputDir = File(app.storageRootDir, "transcoded_wav"),
            onTranscoded = { newTrack ->
                scope.launch {
                    libraryStore.addImportedLocalTrack(newTrack)
                    localNotice = "已生成无损 WAV 并加入本地曲库"
                }
            },
            onDismiss = { showLosslessTranscode = false }
        )
    }

    inspectingArtist?.let { artist ->
        val artistTracks = remember(libraryPool, artist) {
            libraryPool.filter { it.artist.contains(artist, ignoreCase = true) }
        }
        EntityDetailDialog(
            entityType = "ARTIST · 歌手聚合",
            entityName = artist,
            tracks = artistTracks,
            favoriteKeys = favoriteKeys,
            currentTrackKey = playback.currentTrack?.stableKey,
            onPlayTracks = { list, idx -> playerController.playTracks(list, idx) },
            onToggleFavorite = { t -> scope.launch { repository.toggleFavorite(t) } },
            onDismiss = { inspectingArtist = null }
        )
    }
}

@Composable
private fun LiquidMiniPlayerBar(
    state: PlaybackUiState,
    onOpen: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit
) {
    val track = state.currentTrack ?: return
    val colors = LocalXinranColors.current
    val palette = rememberArtworkPalette(track.artworkUrl)
    LiquidGlassCapsule(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen),
        strong = true
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (palette != null) {
                        Modifier.background(
                            Brush.horizontalGradient(
                                listOf(
                                    palette.vibrant.copy(alpha = if (colors.isDark) 0.22f else 0.12f),
                                    Color.Transparent
                                )
                            )
                        )
                    } else {
                        Modifier
                    }
                )
                .padding(start = 10.dp, end = 6.dp, top = 7.dp, bottom = 7.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            ArtworkBox(url = track.artworkUrl, sizeDp = 42, cornerRadiusDp = 21)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    text = track.title,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    text = track.artist,
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = onTogglePlay) {
                Icon(
                    imageVector = if (state.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                    contentDescription = "播放/暂停",
                    tint = colors.textPrimary
                )
            }
            IconButton(onClick = onNext) {
                Icon(
                    imageVector = Icons.Default.SkipNext,
                    contentDescription = "下一首",
                    tint = colors.textPrimary
                )
            }
        }
    }
}

@Composable
private fun LiquidGlassBottomDock(
    selectedTab: Int,
    onSelectTab: (Int) -> Unit
) {
    val colors = LocalXinranColors.current
    LiquidGlassCapsule(
        modifier = Modifier.fillMaxWidth(),
        strong = true
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically
        ) {
            RootTab.entries.forEach { tab ->
                val isSelected = selectedTab == tab.index
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(CircleShape)
                        .background(
                            if (isSelected) {
                                colors.accentPrimary.copy(alpha = if (colors.isDark) 0.28f else 0.14f)
                            } else {
                                Color.Transparent
                            }
                        )
                        .clickable { onSelectTab(tab.index) }
                        .padding(vertical = 7.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(
                        imageVector = tab.icon,
                        contentDescription = tab.label,
                        tint = if (isSelected) colors.accentPrimary else colors.textSecondary,
                        modifier = Modifier.size(21.dp)
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = tab.label,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = if (isSelected) FontWeight.Bold else FontWeight.Medium,
                        color = if (isSelected) colors.accentPrimary else colors.textSecondary
                    )
                }
            }
        }
    }
}
