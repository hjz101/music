package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AirplanemodeActive
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.FormatListNumbered
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.account.PlatformAccountSession
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.CachedTrackEntry
import com.hjz101.music.model.FeaturedChartPreview
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.PlatformPortalSnapshot
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.creative.MoodCompassRadarView
import com.hjz101.music.ui.creative.MusicUniverseCanvas
import com.hjz101.music.ui.creative.SoundFilmstripTimelineView
import com.hjz101.music.ui.creative.VinylCrateItem
import com.hjz101.music.ui.creative.VinylCrateStackView
import com.hjz101.music.ui.extras.DiscoverSectionVisibility
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import kotlinx.coroutines.launch

private data class DiscoverPlatformTab(
    val code: String,
    val label: String,
    val title: String,
    val accentStart: Color,
    val accentEnd: Color
)

private val DiscoverPlatforms = listOf(
    DiscoverPlatformTab("kg", "酷狗", "酷狗音乐", Color(0xFF60A5FA), Color(0xFF2563EB)),
    DiscoverPlatformTab("tx", "QQ", "QQ 音乐", Color(0xFF34D399), Color(0xFF10B981)),
    DiscoverPlatformTab("wy", "网易云", "网易云音乐", Color(0xFFFB7185), Color(0xFFE11D48)),
    DiscoverPlatformTab("kw", "酷我", "酷我音乐", Color(0xFFFBBF24), Color(0xFFD97706)),
    DiscoverPlatformTab("mg", "咪咕", "咪咕音乐", Color(0xFFF472B6), Color(0xFFDB2777)),
    DiscoverPlatformTab("qs", "汽水", "汽水音乐", Color(0xFF2DD4BF), Color(0xFF0D9488))
)

private val QuickCategoryCapsules = listOf(
    "排行榜" to Icons.Default.FormatListNumbered,
    "专辑榜" to Icons.Default.Album,
    "新专速递" to Icons.Default.AutoAwesome,
    "发现歌单" to Icons.Default.LibraryMusic
)

@Composable
fun DiscoverScreen(
    catalogService: CatalogService,
    libraryPool: List<Track>,
    favorites: List<Track>,
    cachedTracks: List<CachedTrackEntry>,
    localTracks: List<Track>,
    history: List<PlayHistoryEntry>,
    accountSessions: Map<String, PlatformAccountSession>,
    pureOfflineMode: Boolean,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenCommandPalette: () -> Unit,
    onOpenPlatformAccounts: () -> Unit,
    onOpenArtist: (String) -> Unit,
    onDisablePureOffline: () -> Unit,
    onNotify: (String) -> Unit,
    discoverSections: DiscoverSectionVisibility = DiscoverSectionVisibility(),
    onOpenSongRecognition: () -> Unit = {}
) {
    if (pureOfflineMode) {
        PureOfflineDiscoverHome(
            localTracks = localTracks,
            cachedTracks = cachedTracks,
            favorites = favorites,
            history = history,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            bottomPadding = bottomPadding,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onOpenSearch = onOpenSearch,
            onOpenCommandPalette = onOpenCommandPalette,
            onOpenArtist = onOpenArtist,
            onDisablePureOffline = onDisablePureOffline
        )
        return
    }

    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    var selectedPlatformCode by remember { mutableStateOf("kg") }
    var snapshot by remember { mutableStateOf<PlatformPortalSnapshot?>(null) }
    var isLoading by remember { mutableStateOf(false) }
    var freshBatchOffset by remember { mutableIntStateOf(0) }
    var openedTrackSheetTitle by remember { mutableStateOf<String?>(null) }
    var openedTrackSheetList by remember { mutableStateOf<List<Track>>(emptyList()) }
    var showPlatformPortal by remember { mutableStateOf(false) }

    val activePlatform = remember(selectedPlatformCode) {
        DiscoverPlatforms.firstOrNull { it.code == selectedPlatformCode } ?: DiscoverPlatforms.first()
    }

    fun loadSnapshot(platformCode: String, force: Boolean = false) {
        scope.launch {
            isLoading = true
            runCatching {
                catalogService.loadPortalSnapshot(platformCode, forceRefresh = force)
            }.onSuccess { snap ->
                snapshot = snap
                freshBatchOffset = 0
            }.onFailure {
                onNotify("刷新「${activePlatform.label}」推荐失败，已展示可用曲目")
            }
            isLoading = false
        }
    }

    LaunchedEffect(selectedPlatformCode) {
        loadSnapshot(selectedPlatformCode, force = false)
    }

    val activeAccount = remember(accountSessions, selectedPlatformCode) {
        accountSessions[selectedPlatformCode] ?: accountSessions.values.firstOrNull()
    }

    val freshPool = remember(snapshot, libraryPool) {
        val snapTracks = snapshot?.let { it.freshTracks.ifEmpty { it.daily30Tracks } }.orEmpty()
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in snapTracks + libraryPool) {
                if (seen.add(t.stableKey)) add(t)
            }
        }
    }

    val daily30Tracks = remember(snapshot, libraryPool, selectedPlatformCode) {
        snapshot?.daily30Tracks?.takeIf { it.isNotEmpty() }
            ?: CatalogService.buildDaily30(libraryPool, selectedPlatformCode)
    }

    val freshPages = remember(freshPool, freshBatchOffset) {
        if (freshPool.isEmpty()) {
            emptyList()
        } else {
            val start = freshBatchOffset % freshPool.size
            val rotated = freshPool.drop(start) + freshPool.take(start)
            rotated.take(15).chunked(3)
        }
    }

    val heroCharts = remember(snapshot, freshPool, selectedPlatformCode) {
        val fromSnap = snapshot?.featuredCharts.orEmpty()
        if (fromSnap.size >= 2) {
            fromSnap.take(2)
        } else {
            buildList {
                fromSnap.firstOrNull()?.let { add(it) }
                if (size < 1) {
                    add(
                        FeaturedChartPreview(
                            summary = com.hjz101.music.model.TopListSummary(
                                id = "$selectedPlatformCode-soar",
                                platformCode = selectedPlatformCode,
                                title = "飙升榜",
                                description = "全网热度实时上升"
                            ),
                            previewTracks = freshPool.take(2),
                            allTracks = freshPool.take(20),
                            origin = com.hjz101.music.model.CatalogOrigin.OFFICIAL
                        )
                    )
                }
                if (size < 2) {
                    val newSlice = freshPool.drop(2).ifEmpty { freshPool }
                    add(
                        FeaturedChartPreview(
                            summary = com.hjz101.music.model.TopListSummary(
                                id = "$selectedPlatformCode-new",
                                platformCode = selectedPlatformCode,
                                title = "新歌榜",
                                description = "每日新声精选"
                            ),
                            previewTracks = newSlice.take(2),
                            allTracks = newSlice.take(20),
                            origin = com.hjz101.music.model.CatalogOrigin.OFFICIAL
                        )
                    )
                }
            }
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 10.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        // 1. Top row: Logged-in Account Avatar + Search Pill + Quick Command Palette
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(42.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(listOf(activePlatform.accentStart, activePlatform.accentEnd))
                        )
                        .border(1.dp, Color.White.copy(alpha = 0.45f), CircleShape)
                        .clickable(onClick = onOpenPlatformAccounts),
                    contentAlignment = Alignment.Center
                ) {
                    if (activeAccount?.avatarUrl != null) {
                        ArtworkBox(url = activeAccount.avatarUrl, sizeDp = 42, cornerRadiusDp = 21)
                    } else if (activeAccount != null) {
                        Text(
                            text = activeAccount.nickname.take(1).uppercase(),
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = Color.White
                        )
                    } else {
                        Text(
                            text = activePlatform.label.take(1),
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.ExtraBold,
                            color = Color.White
                        )
                    }
                    if (activeAccount != null) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .size(11.dp)
                                .clip(CircleShape)
                                .background(Color(0xFF10B981))
                                .border(1.5.dp, colors.backgroundBase, CircleShape)
                        )
                    }
                }

                LiquidGlassCapsule(
                    modifier = Modifier
                        .weight(1f)
                        .height(42.dp)
                        .clickable(onClick = onOpenSearch),
                    strong = false
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(horizontal = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.Search,
                            contentDescription = "搜索",
                            tint = colors.textSecondary,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = "搜索歌曲、歌手或专辑",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textTertiary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }

                IconButton(
                    onClick = onOpenSongRecognition,
                    modifier = Modifier
                        .size(42.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.Default.Mic,
                        contentDescription = "听歌识曲",
                        tint = Color(0xFFF43F5E),
                        modifier = Modifier.size(20.dp)
                    )
                }

                IconButton(
                    onClick = onOpenCommandPalette,
                    modifier = Modifier
                        .size(42.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.Default.Terminal,
                        contentDescription = "快捷指令面板",
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
        }

        // 2. 6-Platform Switcher Capsules (酷狗 / QQ / 网易云 / 酷我 / 咪咕 / 汽水)
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                DiscoverPlatforms.forEach { platform ->
                    val selected = platform.code == selectedPlatformCode
                    val isLoggedIn = accountSessions.containsKey(platform.code)
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(
                                if (selected) {
                                    Brush.horizontalGradient(listOf(platform.accentStart, platform.accentEnd))
                                } else {
                                    Brush.horizontalGradient(listOf(colors.surfacePill, colors.surfacePill))
                                }
                            )
                            .border(
                                width = 0.75.dp,
                                color = if (selected) Color.Transparent else colors.borderHairline,
                                shape = CircleShape
                            )
                            .clickable { selectedPlatformCode = platform.code }
                            .padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        if (isLoggedIn) {
                            Box(
                                modifier = Modifier
                                    .size(6.dp)
                                    .clip(CircleShape)
                                    .background(if (selected) Color.White else Color(0xFF10B981))
                            )
                        }
                        Text(
                            text = platform.label,
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                            color = if (selected) Color.White else colors.textPrimary
                        )
                    }
                }
            }
        }

        // 3. Dual Hero Chart Cards (飙升榜 & 新歌榜)
        if (discoverSections.showHeroCharts) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    val soarChart = heroCharts.getOrNull(0)
                    val newChart = heroCharts.getOrNull(1)
                    if (soarChart != null) {
                        HeroChartCard(
                            chart = soarChart,
                            fallbackTitle = "飙升榜",
                            gradient = listOf(Color(0xFF6366F1), Color(0xFF8B5CF6)),
                            onOpen = {
                                openedTrackSheetTitle = "${activePlatform.label} · ${soarChart.summary.title}"
                                openedTrackSheetList = soarChart.allTracks
                            },
                            onQuickPlay = {
                                if (soarChart.allTracks.isNotEmpty()) {
                                    onPlayTracks(soarChart.allTracks, 0)
                                } else {
                                    onNotify("正在加载榜单曲目...")
                                }
                            },
                            modifier = Modifier.weight(1f)
                        )
                    }
                    if (newChart != null) {
                        HeroChartCard(
                            chart = newChart,
                            fallbackTitle = "新歌榜",
                            gradient = listOf(Color(0xFFEC4899), Color(0xFFF97316)),
                            onOpen = {
                                openedTrackSheetTitle = "${activePlatform.label} · ${newChart.summary.title}"
                                openedTrackSheetList = newChart.allTracks
                            },
                            onQuickPlay = {
                                if (newChart.allTracks.isNotEmpty()) {
                                    onPlayTracks(newChart.allTracks, 0)
                                } else {
                                    onNotify("正在加载新歌榜曲目...")
                                }
                            },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }
            }
        }

        // 4. Quick Category Capsules (排行榜 / 专辑榜 / 新专速递 / 发现歌单)
        if (discoverSections.showQuickCapsules) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    QuickCategoryCapsules.forEach { (label, icon) ->
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.surfacePill)
                                .border(0.75.dp, colors.borderHairline, CircleShape)
                                .clickable { showPlatformPortal = true }
                                .padding(horizontal = 13.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Icon(
                                imageVector = icon,
                                contentDescription = null,
                                tint = activePlatform.accentStart,
                                modifier = Modifier.size(16.dp)
                            )
                            Text(
                                text = label,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                        }
                    }
                }
            }
        }

        // 5. Dual Feature Cards (每日 30 首 & 私人漫游)
        if (discoverSections.showDaily30AndFm) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    DiscoverFeatureCard(
                        title = "每日 30 首",
                        subtitle = if (daily30Tracks.isNotEmpty()) "${daily30Tracks.size} 首专属日推" else "按今日口味生成",
                        icon = Icons.Default.AutoAwesome,
                        gradient = listOf(Color(0xFF0EA5E9), Color(0xFF6366F1)),
                        onClick = {
                            if (daily30Tracks.isNotEmpty()) {
                                openedTrackSheetTitle = "${activePlatform.label} · 每日 30 首"
                                openedTrackSheetList = daily30Tracks
                            } else {
                                loadSnapshot(selectedPlatformCode, force = true)
                                onNotify("正在生成今日 30 首推荐...")
                            }
                        },
                        onPlay = {
                            if (daily30Tracks.isNotEmpty()) {
                                onPlayTracks(daily30Tracks, 0)
                            } else {
                                onNotify("暂无可播曲目，请先刷新或导入音源")
                            }
                        },
                        modifier = Modifier.weight(1f)
                    )

                    DiscoverFeatureCard(
                        title = "私人漫游",
                        subtitle = "相似风格 · 无缝畅听",
                        icon = Icons.Default.Radio,
                        gradient = listOf(Color(0xFF10B981), Color(0xFF0D9488)),
                        onClick = {
                            val roamPool = (freshPool + libraryPool).distinctBy { it.stableKey }.shuffled()
                            if (roamPool.isNotEmpty()) {
                                onPlayTracks(roamPool.take(30), 0)
                                onNotify("已开启私人漫游（${roamPool.take(30).size} 首）")
                            } else {
                                onNotify("曲库为空，请先收藏或联网加载推荐")
                            }
                        },
                        onPlay = {
                            val roamPool = (freshPool + libraryPool).distinctBy { it.stableKey }.shuffled()
                            if (roamPool.isNotEmpty()) {
                                onPlayTracks(roamPool.take(30), 0)
                            } else {
                                onNotify("暂无漫游曲目")
                            }
                        },
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }

        // 6. 今天，听点新鲜的 (Horizontal paginated 3-row track cards + 换一批)
        if (discoverSections.showFreshToday) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "今天，听点新鲜的",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "${activePlatform.title} · 点击歌手查看全曲目",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                            .border(0.75.dp, colors.borderHairline, CircleShape)
                            .clickable {
                                if (freshPool.size > 3) {
                                    freshBatchOffset = (freshBatchOffset + 3) % freshPool.size
                                } else {
                                    loadSnapshot(selectedPlatformCode, force = true)
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.Refresh,
                            contentDescription = "换一批",
                            tint = colors.accentPrimary,
                            modifier = Modifier.size(14.dp)
                        )
                        Text(
                            text = "换一批",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.accentPrimary
                        )
                    }
                }
            }

            item {
                when {
                    isLoading && freshPages.isEmpty() -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(180.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            CircularProgressIndicator(color = colors.accentPrimary)
                        }
                    }

                    freshPages.isEmpty() -> {
                        EmptyStateCard(
                            title = "暂未获取到推荐歌曲",
                            subtitle = "切换上方平台或在「音源」登录官方账号 / 导入插件",
                            modifier = Modifier.height(180.dp)
                        )
                    }

                    else -> {
                        LazyRow(
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            contentPadding = PaddingValues(end = 8.dp)
                        ) {
                            itemsIndexed(freshPages, key = { pageIdx, _ -> "fresh-page:$selectedPlatformCode:$freshBatchOffset:$pageIdx" }) { pageIdx, pageTracks ->
                                Column(
                                    modifier = Modifier.width(292.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    pageTracks.forEachIndexed { rowIdx, track ->
                                        val absoluteIdx = (pageIdx * 3 + rowIdx).coerceIn(0, freshPool.lastIndex.coerceAtLeast(0))
                                        FreshTrackCompactCard(
                                            track = track,
                                            isFavorite = track.stableKey in favoriteKeys,
                                            isPlaying = currentTrackKey == track.stableKey,
                                            onPlay = {
                                                val playlist = freshPages.flatten()
                                                onPlayTracks(playlist, absoluteIdx.coerceIn(0, playlist.lastIndex.coerceAtLeast(0)))
                                            },
                                            onToggleFav = { onToggleFavorite(track) },
                                            onOpenArtist = {
                                                val artist = track.artist.trim()
                                                if (artist.isNotEmpty()) onOpenArtist(artist)
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 7. Recommended Playlists strip (if available)
        val recommendPlaylists = snapshot?.recommendPlaylists.orEmpty()
        if (discoverSections.showPlaylists && recommendPlaylists.isNotEmpty()) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "发现歌单",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    Text(
                        text = "全部 >",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(CircleShape)
                            .clickable { showPlatformPortal = true }
                            .padding(horizontal = 8.dp, vertical = 4.dp)
                    )
                }
            }

            item {
                LazyRow(
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    items(recommendPlaylists.take(10), key = { "rec:${it.platformCode}:${it.id}" }) { pl ->
                        DiscoverPlaylistCard(
                            playlist = pl,
                            onClick = {
                                scope.launch {
                                    onNotify("正在加载歌单「${pl.title}」...")
                                    val tracks = catalogService.loadPlaylistTracks(pl)
                                    if (tracks.isNotEmpty()) {
                                        openedTrackSheetTitle = pl.title
                                        openedTrackSheetList = tracks
                                    } else {
                                        onNotify("未获取到该歌单曲目")
                                    }
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    if (showPlatformPortal) {
        PlatformPortalDialog(
            platformCode = activePlatform.code,
            platformTitle = activePlatform.title,
            accentStart = activePlatform.accentStart,
            accentEnd = activePlatform.accentEnd,
            catalogService = catalogService,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onDismiss = { showPlatformPortal = false }
        )
    }

    openedTrackSheetTitle?.let { sheetTitle ->
        DiscoverTrackListDialog(
            title = sheetTitle,
            tracks = openedTrackSheetList,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onOpenArtist = { artist ->
                openedTrackSheetTitle = null
                onOpenArtist(artist)
            },
            onDismiss = { openedTrackSheetTitle = null }
        )
    }
}

@Composable
private fun PureOfflineDiscoverHome(
    localTracks: List<Track>,
    cachedTracks: List<CachedTrackEntry>,
    favorites: List<Track>,
    history: List<PlayHistoryEntry>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenCommandPalette: () -> Unit,
    onOpenArtist: (String) -> Unit,
    onDisablePureOffline: () -> Unit
) {
    val colors = LocalXinranColors.current
    val offlinePool = remember(localTracks, cachedTracks, favorites) {
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in localTracks + cachedTracks.map { it.track } + favorites) {
                if (seen.add(t.stableKey)) add(t)
            }
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = bottomPadding),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "PURE OFFLINE MODE",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color(0xFF10B981),
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = "离线音乐主页",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                IconButton(
                    onClick = onOpenSearch,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(Icons.Default.Search, contentDescription = "离线搜索", tint = colors.textPrimary)
                }
                Spacer(Modifier.width(8.dp))
                IconButton(
                    onClick = onOpenCommandPalette,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(Icons.Default.Terminal, contentDescription = "快捷指令", tint = colors.accentPrimary)
                }
            }
        }

        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 24.dp,
                strong = true
            ) {
                Column(
                    modifier = Modifier.padding(18.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .clip(CircleShape)
                                .background(Color(0xFF10B981).copy(alpha = 0.2f)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(
                                imageVector = Icons.Default.AirplanemodeActive,
                                contentDescription = null,
                                tint = Color(0xFF10B981)
                            )
                        }
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "纯离线零流量模式运行中",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = "已屏蔽一切在线网络请求，专注本地与已下载曲库",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Button(
                            onClick = {
                                if (offlinePool.isNotEmpty()) onPlayTracks(offlinePool.shuffled(), 0)
                            },
                            enabled = offlinePool.isNotEmpty(),
                            shape = CircleShape,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = Color(0xFF10B981),
                                contentColor = Color.White
                            ),
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("随机畅听（${offlinePool.size}）")
                        }
                        OutlinedButton(
                            onClick = onDisablePureOffline,
                            shape = CircleShape
                        ) {
                            Text("退出纯离线")
                        }
                    }
                }
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                OfflineQuickStatCard(
                    title = "本地音乐",
                    count = localTracks.size,
                    icon = Icons.Default.FolderOpen,
                    tint = Color(0xFF3B82F6),
                    onClick = { if (localTracks.isNotEmpty()) onPlayTracks(localTracks, 0) },
                    modifier = Modifier.weight(1f)
                )
                OfflineQuickStatCard(
                    title = "离线下载",
                    count = cachedTracks.size,
                    icon = Icons.Default.CloudDone,
                    tint = Color(0xFF10B981),
                    onClick = { if (cachedTracks.isNotEmpty()) onPlayTracks(cachedTracks.map { it.track }, 0) },
                    modifier = Modifier.weight(1f)
                )
                OfflineQuickStatCard(
                    title = "我喜欢",
                    count = favorites.size,
                    icon = Icons.Default.Favorite,
                    tint = Color(0xFFEC4899),
                    onClick = { if (favorites.isNotEmpty()) onPlayTracks(favorites, 0) },
                    modifier = Modifier.weight(1f)
                )
            }
        }

        if (offlinePool.isEmpty() && history.isEmpty()) {
            item {
                EmptyStateCard(
                    title = "本机暂无离线曲目",
                    subtitle = "前往「我的」扫描本地音频，或退出纯离线模式后缓存歌曲",
                    modifier = Modifier.height(220.dp)
                )
            }
        } else {
            item {
                Text(
                    text = "可离线播放曲目（${offlinePool.size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textSecondary
                )
            }
            itemsIndexed(offlinePool.take(30), key = { idx, t -> "off:${t.stableKey}:$idx" }) { idx, track ->
                FreshTrackCompactCard(
                    track = track,
                    isFavorite = track.stableKey in favoriteKeys,
                    isPlaying = currentTrackKey == track.stableKey,
                    onPlay = { onPlayTracks(offlinePool, idx) },
                    onToggleFav = { onToggleFavorite(track) },
                    onOpenArtist = {
                        val artist = track.artist.trim()
                        if (artist.isNotEmpty()) onOpenArtist(artist)
                    }
                )
            }
        }
    }
}

@Composable
private fun OfflineQuickStatCard(
    title: String,
    count: Int,
    icon: ImageVector,
    tint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, colors.borderHairline, shape)
            .clickable(onClick = onClick)
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary
        )
        Text(
            text = "$count 首",
            style = MaterialTheme.typography.labelSmall,
            color = colors.textSecondary
        )
    }
}

@Composable
private fun HeroChartCard(
    chart: FeaturedChartPreview,
    fallbackTitle: String,
    gradient: List<Color>,
    onOpen: () -> Unit,
    onQuickPlay: () -> Unit,
    modifier: Modifier = Modifier
) {
    val shape = RoundedCornerShape(22.dp)
    Box(
        modifier = modifier
            .height(148.dp)
            .clip(shape)
            .background(Brush.linearGradient(gradient))
            .border(1.dp, Color.White.copy(alpha = 0.35f), shape)
            .clickable(onClick = onOpen)
            .padding(14.dp)
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = chart.summary.title.ifBlank { fallbackTitle },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.ExtraBold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = chart.summary.description.ifBlank { "每日更新" },
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = 0.82f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.25f))
                        .clickable(onClick = onQuickPlay),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = Icons.Default.PlayArrow,
                        contentDescription = "播放榜单",
                        tint = Color.White,
                        modifier = Modifier.size(18.dp)
                    )
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val preview = chart.previewTracks.take(2)
                if (preview.isEmpty()) {
                    Text(
                        text = "轻点查看完整榜单",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = 0.85f)
                    )
                } else {
                    preview.forEachIndexed { idx, track ->
                        Text(
                            text = "${idx + 1}. ${track.title} - ${track.artist}",
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.White.copy(alpha = 0.94f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DiscoverFeatureCard(
    title: String,
    subtitle: String,
    icon: ImageVector,
    gradient: List<Color>,
    onClick: () -> Unit,
    onPlay: () -> Unit,
    modifier: Modifier = Modifier
) {
    val shape = RoundedCornerShape(20.dp)
    Row(
        modifier = modifier
            .height(84.dp)
            .clip(shape)
            .background(Brush.linearGradient(gradient))
            .border(1.dp, Color.White.copy(alpha = 0.30f), shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 13.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(3.dp)
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = Color.White,
                modifier = Modifier.size(18.dp)
            )
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 1
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.labelSmall,
                color = Color.White.copy(alpha = 0.86f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        Box(
            modifier = Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.24f))
                .clickable(onClick = onPlay),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = Icons.Default.PlayArrow,
                contentDescription = "播放",
                tint = Color.White,
                modifier = Modifier.size(18.dp)
            )
        }
    }
}

@Composable
private fun FreshTrackCompactCard(
    track: Track,
    isFavorite: Boolean,
    isPlaying: Boolean,
    onPlay: () -> Unit,
    onToggleFav: () -> Unit,
    onOpenArtist: () -> Unit
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(16.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(
                if (isPlaying) {
                    colors.accentPrimary.copy(alpha = if (colors.isDark) 0.24f else 0.14f)
                } else {
                    colors.surfacePill
                }
            )
            .border(
                width = 0.75.dp,
                color = if (isPlaying) colors.accentPrimary.copy(alpha = 0.45f) else colors.borderHairline,
                shape = shape
            )
            .clickable(onClick = onPlay)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        ArtworkBox(url = track.artworkUrl, sizeDp = 44, cornerRadiusDp = 12)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = track.title,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = if (isPlaying) FontWeight.Bold else FontWeight.SemiBold,
                color = if (isPlaying) colors.accentPrimary else colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(2.dp))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable(onClick = onOpenArtist)
                        .padding(vertical = 1.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.Person,
                        contentDescription = null,
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(11.dp)
                    )
                    Text(
                        text = track.artist.ifBlank { "未知歌手" },
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accentPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
        IconButton(
            onClick = onToggleFav,
            modifier = Modifier.size(32.dp)
        ) {
            Icon(
                imageVector = if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                contentDescription = "收藏",
                tint = if (isFavorite) Color(0xFFEC4899) else colors.textTertiary,
                modifier = Modifier.size(18.dp)
            )
        }
    }
}

@Composable
private fun DiscoverPlaylistCard(
    playlist: RemotePlaylist,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier = Modifier
            .width(126.dp)
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, colors.borderHairline, shape)
            .clickable(onClick = onClick)
            .padding(8.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        ArtworkBox(url = playlist.artworkUrl, sizeDp = 110, cornerRadiusDp = 14)
        Text(
            text = playlist.title,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = colors.textPrimary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            lineHeight = 16.sp
        )
    }
}

@Composable
private fun DiscoverTrackListDialog(
    title: String,
    tracks: List<Track>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenArtist: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    ) {
        PastelMeshBackground {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .statusBarsPadding()
                    .navigationBarsPadding()
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = title,
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "共 ${tracks.size} 首曲目",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                    if (tracks.isNotEmpty()) {
                        Button(
                            onClick = { onPlayTracks(tracks, 0) },
                            shape = CircleShape,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = colors.accentInk,
                                contentColor = colors.accentInkForeground
                            )
                        ) {
                            Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(16.dp))
                            Text("播放全部")
                        }
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                if (tracks.isEmpty()) {
                    EmptyStateCard(title = "暂无曲目", subtitle = "请稍后刷新或切换平台")
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        itemsIndexed(tracks, key = { idx, t -> "dtl:${t.stableKey}:$idx" }) { idx, track ->
                            FreshTrackCompactCard(
                                track = track,
                                isFavorite = track.stableKey in favoriteKeys,
                                isPlaying = currentTrackKey == track.stableKey,
                                onPlay = { onPlayTracks(tracks, idx) },
                                onToggleFav = { onToggleFavorite(track) },
                                onOpenArtist = {
                                    val artist = track.artist.trim()
                                    if (artist.isNotEmpty()) onOpenArtist(artist)
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}

// ==================== Tab 1: Plaza Screen (广场 · 创意视听 + 播客电台 + 榜单) ====================

enum class PlazaCreativeMode(val title: String, val icon: ImageVector) {
    MOOD_COMPASS("心境罗盘", Icons.Default.Explore),
    UNIVERSE("音乐星图", Icons.Default.AutoAwesome),
    VINYL_CRATE("3D 黑胶箱", Icons.Default.Album),
    FILMSTRIP("声音胶片", Icons.Default.Movie)
}

@Composable
fun PlazaScreen(
    catalogService: CatalogService,
    libraryPool: List<Track>,
    favorites: List<Track>,
    playlists: List<UserPlaylist>,
    history: List<PlayHistoryEntry>,
    cachedTracks: List<CachedTrackEntry>,
    localTracks: List<Track>,
    pureOfflineMode: Boolean,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenCommandPalette: () -> Unit,
    onOpenAudiobookPodcast: () -> Unit,
    onOpenAutoQueueRadio: () -> Unit,
    onOpenAgslShader: () -> Unit,
    onOpenTrackCredits: () -> Unit,
    onOpenPodcastRadio: () -> Unit = onOpenAudiobookPodcast,
    onOpenSongRecognition: () -> Unit = {},
    onOpenWrappedStory: () -> Unit = {}
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    var mode by remember { mutableStateOf(PlazaCreativeMode.MOOD_COMPASS) }
    var catalogTracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var openedCrate by remember { mutableStateOf<VinylCrateItem?>(null) }

    LaunchedEffect(pureOfflineMode) {
        if (!pureOfflineMode) {
            scope.launch {
                runCatching { catalogService.loadPortalSnapshot("tx", forceRefresh = false) }
                    .onSuccess { snap ->
                        if (snap.daily30Tracks.isNotEmpty()) {
                            catalogTracks = snap.daily30Tracks
                        }
                    }
            }
        }
    }

    val combinedPool = remember(catalogTracks, libraryPool) {
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in catalogTracks + libraryPool) {
                if (seen.add(t.stableKey)) add(t)
            }
        }
    }

    val crateItems = remember(favorites, cachedTracks, localTracks, history, playlists) {
        buildList {
            add(
                VinylCrateItem(
                    id = "plaza-fav",
                    title = "我喜欢",
                    subtitle = "${favorites.size} 首红心珍藏",
                    badge = "FAVORITES",
                    artworkUrl = favorites.firstOrNull()?.artworkUrl,
                    tracks = favorites,
                    gradientStart = Color(0xFFF472B6),
                    gradientEnd = Color(0xFFDB2777)
                )
            )
            add(
                VinylCrateItem(
                    id = "plaza-offline",
                    title = "离线黑胶库",
                    subtitle = "${cachedTracks.size} 首本机缓存",
                    badge = "OFFLINE",
                    artworkUrl = cachedTracks.firstOrNull()?.track?.artworkUrl,
                    tracks = cachedTracks.map { it.track },
                    gradientStart = Color(0xFF34D399),
                    gradientEnd = Color(0xFF059669)
                )
            )
            add(
                VinylCrateItem(
                    id = "plaza-local",
                    title = "本地典藏",
                    subtitle = "${localTracks.size} 首无损本地音频",
                    badge = "LOCAL",
                    artworkUrl = localTracks.firstOrNull()?.artworkUrl,
                    tracks = localTracks,
                    gradientStart = Color(0xFF60A5FA),
                    gradientEnd = Color(0xFF2563EB)
                )
            )
            playlists.forEachIndexed { idx, pl ->
                val palettes = listOf(
                    Color(0xFFA78BFA) to Color(0xFF7C3AED),
                    Color(0xFFFBBF24) to Color(0xFFD97706),
                    Color(0xFF2DD4BF) to Color(0xFF0D9488)
                )
                val (s, e) = palettes[idx % palettes.size]
                add(
                    VinylCrateItem(
                        id = "plaza-pl:${pl.id}",
                        title = pl.name,
                        subtitle = "${pl.tracks.size} 首自建歌单",
                        badge = "PLAYLIST",
                        artworkUrl = pl.tracks.firstOrNull()?.artworkUrl,
                        tracks = pl.tracks,
                        gradientStart = s,
                        gradientEnd = e
                    )
                )
            }
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "CREATIVE PLAZA",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = "广场",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                IconButton(
                    onClick = onOpenCommandPalette,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(Icons.Default.Terminal, contentDescription = "快捷指令", tint = colors.accentPrimary)
                }
            }
        }

        // 4 Creative Visual Mode Switcher Capsules
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                PlazaCreativeMode.entries.forEach { itemMode ->
                    val selected = mode == itemMode
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (selected) colors.accentInk else colors.surfacePill)
                            .border(
                                width = 0.75.dp,
                                color = if (selected) Color.Transparent else colors.borderHairline,
                                shape = CircleShape
                            )
                            .clickable { mode = itemMode }
                            .padding(horizontal = 13.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp)
                    ) {
                        Icon(
                            imageVector = itemMode.icon,
                            contentDescription = null,
                            tint = if (selected) colors.accentInkForeground else colors.textSecondary,
                            modifier = Modifier.size(15.dp)
                        )
                        Text(
                            text = itemMode.title,
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = if (selected) colors.accentInkForeground else colors.textPrimary
                        )
                    }
                }
            }
        }

        // Creative Stage Content
        when (mode) {
            PlazaCreativeMode.MOOD_COMPASS -> {
                item {
                    MoodCompassRadarView(
                        trackPool = combinedPool,
                        onPlayTrack = onPlayTracks
                    )
                }
            }

            PlazaCreativeMode.UNIVERSE -> {
                item {
                    MusicUniverseCanvas(
                        tracks = combinedPool,
                        onPlayTrack = onPlayTracks
                    )
                }
            }

            PlazaCreativeMode.VINYL_CRATE -> {
                item {
                    VinylCrateStackView(
                        items = crateItems,
                        onPlayItem = { item ->
                            if (item.tracks.isNotEmpty()) onPlayTracks(item.tracks, 0)
                        },
                        onOpenItem = { item -> openedCrate = item }
                    )
                }
            }

            PlazaCreativeMode.FILMSTRIP -> {
                item {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(420.dp)
                    ) {
                        SoundFilmstripTimelineView(
                            entries = history,
                            currentTrackKey = currentTrackKey,
                            bottomPadding = 16.dp,
                            onPlayTrack = onPlayTracks
                        )
                    }
                }
            }
        }

        // Podcast / Radio / Shader / Credits Quick Strip
        item {
            Text(
                text = "电台 · 播客与视听实验",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textSecondary
            )
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                PlazaQuickActionCard(
                    title = "播客 RSS 与全球电台",
                    subtitle = "订阅播客单集 · 全球广播",
                    icon = Icons.Default.Podcasts,
                    tint = Color(0xFF0EA5E9),
                    onClick = onOpenPodcastRadio,
                    modifier = Modifier.weight(1f)
                )
                PlazaQuickActionCard(
                    title = "无限续播电台",
                    subtitle = "相似声学特征漫游",
                    icon = Icons.Default.Radio,
                    tint = Color(0xFF10B981),
                    onClick = onOpenAutoQueueRadio,
                    modifier = Modifier.weight(1f)
                )
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                PlazaQuickActionCard(
                    title = "听歌识曲",
                    subtitle = "麦克风声纹 · AudD 云识曲",
                    icon = Icons.Default.Mic,
                    tint = Color(0xFFF43F5E),
                    onClick = onOpenSongRecognition,
                    modifier = Modifier.weight(1f)
                )
                PlazaQuickActionCard(
                    title = "年度音乐故事",
                    subtitle = "Wrapped 听歌报告与海报",
                    icon = Icons.Default.LocalFireDepartment,
                    tint = Color(0xFFF59E0B),
                    onClick = onOpenWrappedStory,
                    modifier = Modifier.weight(1f)
                )
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                PlazaQuickActionCard(
                    title = "120Hz AGSL 舞台",
                    subtitle = "实时流体声波着色器",
                    icon = Icons.Default.Bolt,
                    tint = Color(0xFF6366F1),
                    onClick = onOpenAgslShader,
                    modifier = Modifier.weight(1f)
                )
                PlazaQuickActionCard(
                    title = "制作人员与热评 MV",
                    subtitle = "词曲编制作 · 社区热评",
                    icon = Icons.Default.AutoAwesome,
                    tint = Color(0xFFEC4899),
                    onClick = onOpenTrackCredits,
                    modifier = Modifier.weight(1f)
                )
            }
        }

        if (combinedPool.isNotEmpty()) {
            item {
                Text(
                    text = "精选推荐曲单（${combinedPool.take(12).size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textSecondary
                )
            }
            itemsIndexed(combinedPool.take(12), key = { idx, t -> "plaza-tr:${t.stableKey}:$idx" }) { idx, track ->
                TrackRowCard(
                    track = track,
                    isFavorite = track.stableKey in favoriteKeys,
                    isPlaying = currentTrackKey == track.stableKey,
                    onPlay = { onPlayTracks(combinedPool, idx) },
                    onToggleFav = { onToggleFavorite(track) }
                )
            }
        }
    }

    openedCrate?.let { item ->
        DiscoverTrackListDialog(
            title = item.title,
            tracks = item.tracks,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onOpenArtist = {},
            onDismiss = { openedCrate = null }
        )
    }
}

@Composable
private fun PlazaQuickActionCard(
    title: String,
    subtitle: String,
    icon: ImageVector,
    tint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, tint.copy(alpha = 0.30f), shape)
            .clickable(onClick = onClick)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(tint.copy(alpha = if (colors.isDark) 0.24f else 0.14f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        }
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Text(
            text = subtitle,
            style = MaterialTheme.typography.labelSmall,
            color = colors.textSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}
