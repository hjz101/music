package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.FormatListNumbered
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.creative.MoodCompassRadarView
import com.hjz101.music.ui.creative.MusicUniverseCanvas
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

enum class DiscoverMode(val title: String, val icon: ImageVector) {
    UNIVERSE("音乐星图", Icons.Default.AutoAwesome),
    MOOD_COMPASS("心境罗盘", Icons.Default.Explore),
    CLASSIC("经典榜单", Icons.Default.FormatListNumbered)
}

@Composable
fun DiscoverScreen(
    catalogService: CatalogService,
    libraryPool: List<Track>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onJumpToSearch: () -> Unit,
    onJumpToSources: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var mode by remember { mutableStateOf(DiscoverMode.MOOD_COMPASS) }
    var catalogTracks by remember { mutableStateOf<List<Track>>(emptyList()) }

    fun refreshCatalog(force: Boolean = false) {
        scope.launch {
            val snap = catalogService.loadPortalSnapshot("tx", forceRefresh = force)
            if (snap.daily30Tracks.isNotEmpty()) {
                catalogTracks = snap.daily30Tracks
            }
        }
    }

    LaunchedEffect(Unit) { refreshCatalog(false) }

    val combinedPool = remember(catalogTracks, libraryPool) {
        val seen = LinkedHashSet<String>()
        buildList {
            for (t in catalogTracks + libraryPool) {
                if (seen.add(t.stableKey)) add(t)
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
            top = 14.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "DISCOVER",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = "发现",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                IconButton(
                    onClick = { refreshCatalog(true) },
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(Icons.Default.Refresh, contentDescription = "刷新推荐", tint = colors.textPrimary)
                }
                Spacer(Modifier.size(8.dp))
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                        .clickable(onClick = onJumpToSearch),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Default.Search, contentDescription = "搜歌", tint = colors.textPrimary)
                }
            }
        }

        // Mode switcher pills (音乐星图 / 心境罗盘 / 经典榜单)
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                DiscoverMode.entries.forEach { itemMode ->
                    val selected = mode == itemMode
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .clip(CircleShape)
                            .background(if (selected) colors.accentInk else colors.surfacePill)
                            .border(
                                width = 0.75.dp,
                                color = if (selected) Color.Transparent else colors.borderHairline,
                                shape = CircleShape
                            )
                            .clickable { mode = itemMode }
                            .padding(horizontal = 10.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            imageVector = itemMode.icon,
                            contentDescription = null,
                            tint = if (selected) colors.accentInkForeground else colors.textSecondary,
                            modifier = Modifier.size(16.dp)
                        )
                        Spacer(Modifier.size(4.dp))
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

        when (mode) {
            DiscoverMode.UNIVERSE -> {
                item {
                    MusicUniverseCanvas(
                        tracks = combinedPool,
                        onPlayTrack = onPlayTracks
                    )
                }
            }

            DiscoverMode.MOOD_COMPASS -> {
                item {
                    MoodCompassRadarView(
                        trackPool = combinedPool,
                        onPlayTrack = onPlayTracks
                    )
                }
            }

            DiscoverMode.CLASSIC -> {
                if (combinedPool.isEmpty()) {
                    item {
                        EmptyStateCard(
                            title = "暂无榜单曲目",
                            subtitle = "请先在「设置」导入音源插件或到「曲库」扫描本地音乐",
                            modifier = Modifier.height(260.dp)
                        )
                    }
                } else {
                    itemsIndexed(combinedPool, key = { idx, t -> "disc:${t.stableKey}:$idx" }) { idx, track ->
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
        }
    }
}
