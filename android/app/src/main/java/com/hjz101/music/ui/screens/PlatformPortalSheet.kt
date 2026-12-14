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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.PlatformPortalSnapshot
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import kotlinx.coroutines.launch

@Composable
fun PlatformPortalDialog(
    platformCode: String,
    platformTitle: String,
    accentStart: Color,
    accentEnd: Color,
    catalogService: CatalogService,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var snapshot by remember { mutableStateOf<PlatformPortalSnapshot?>(null) }
    var isLoading by remember { mutableStateOf(true) }
    var loadingItemId by remember { mutableStateOf<String?>(null) }

    fun load(force: Boolean = false) {
        scope.launch {
            isLoading = true
            snapshot = catalogService.loadPortalSnapshot(platformCode, forceRefresh = force)
            isLoading = false
        }
    }

    LaunchedEffect(platformCode) { load(false) }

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
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = platformTitle,
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = { load(true) }) {
                        Icon(Icons.Default.Refresh, contentDescription = "刷新", tint = colors.textPrimary)
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                when {
                    isLoading -> {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = accentStart)
                        }
                    }

                    snapshot == null || snapshot!!.isEmpty -> {
                        EmptyStateCard(
                            title = "暂无可展示曲目",
                            subtitle = "请先在「设置」中导入对应平台的 MusicFree / LX / QT / CR3 插件"
                        )
                    }

                    else -> {
                        val snap = snapshot!!
                        LazyColumn(
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(14.dp)
                        ) {
                            // Daily 30 Banner
                            if (snap.daily30Tracks.isNotEmpty()) {
                                item {
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(24.dp))
                                            .background(Brush.linearGradient(listOf(accentStart, accentEnd)))
                                            .padding(20.dp)
                                    ) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            Column(Modifier.weight(1f)) {
                                                Text(
                                                    text = "DAILY 30",
                                                    style = MaterialTheme.typography.labelSmall,
                                                    fontWeight = FontWeight.Bold,
                                                    color = Color.White.copy(alpha = 0.85f)
                                                )
                                                Text(
                                                    text = "每日 30 首推荐",
                                                    style = MaterialTheme.typography.titleLarge,
                                                    fontWeight = FontWeight.ExtraBold,
                                                    color = Color.White
                                                )
                                                Text(
                                                    text = "已为你精选 ${snap.daily30Tracks.size} 首今日曲目",
                                                    style = MaterialTheme.typography.bodySmall,
                                                    color = Color.White.copy(alpha = 0.9f)
                                                )
                                            }
                                            Button(
                                                onClick = { onPlayTracks(snap.daily30Tracks, 0) },
                                                shape = CircleShape,
                                                colors = ButtonDefaults.buttonColors(
                                                    containerColor = Color.White,
                                                    contentColor = accentEnd
                                                )
                                            ) {
                                                Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                                                Text("连播", fontWeight = FontWeight.Bold)
                                            }
                                        }
                                    }
                                }
                            }

                            // Dual Featured Chart Cards
                            if (snap.featuredCharts.isNotEmpty()) {
                                item {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                                    ) {
                                        snap.featuredCharts.take(2).forEach { chart ->
                                            LiquidGlassCard(
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .clickable {
                                                        if (chart.allTracks.isNotEmpty()) {
                                                            onPlayTracks(chart.allTracks, 0)
                                                        }
                                                    },
                                                cornerRadius = 20.dp
                                            ) {
                                                Column(Modifier.padding(14.dp)) {
                                                    Text(
                                                        text = chart.summary.title,
                                                        style = MaterialTheme.typography.titleSmall,
                                                        fontWeight = FontWeight.Bold,
                                                        color = colors.textPrimary,
                                                        maxLines = 1
                                                    )
                                                    Spacer(Modifier.height(6.dp))
                                                    chart.previewTracks.forEachIndexed { idx, t ->
                                                        Text(
                                                            text = "${idx + 1}. ${t.title}",
                                                            style = MaterialTheme.typography.labelSmall,
                                                            color = colors.textSecondary,
                                                            maxLines = 1,
                                                            overflow = TextOverflow.Ellipsis
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Recommended Playlists Row (from MusicFree getRecommendSheetsByTag / getMusicSheetInfo)
                            if (snap.recommendPlaylists.isNotEmpty()) {
                                item {
                                    Text(
                                        text = "推荐歌单",
                                        style = MaterialTheme.typography.titleMedium,
                                        fontWeight = FontWeight.Bold,
                                        color = colors.textPrimary
                                    )
                                }
                                item {
                                    LazyRow(
                                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                                    ) {
                                        items(snap.recommendPlaylists, key = { "sheet:${it.pluginId}:${it.id}" }) { sheet ->
                                            val isBusy = loadingItemId == sheet.id
                                            LiquidGlassCard(
                                                modifier = Modifier
                                                    .width(156.dp)
                                                    .clickable(enabled = !isBusy) {
                                                        scope.launch {
                                                            loadingItemId = sheet.id
                                                            val tracks = if (sheet.pluginId != null) {
                                                                catalogService.loadPlaylistTracks(sheet)
                                                            } else {
                                                                snap.daily30Tracks
                                                            }
                                                            loadingItemId = null
                                                            if (tracks.isNotEmpty()) {
                                                                onPlayTracks(tracks, 0)
                                                            }
                                                        }
                                                    },
                                                cornerRadius = 18.dp
                                            ) {
                                                Column(Modifier.padding(12.dp)) {
                                                    Text(
                                                        text = sheet.title,
                                                        style = MaterialTheme.typography.titleSmall,
                                                        fontWeight = FontWeight.Bold,
                                                        color = colors.textPrimary,
                                                        maxLines = 2,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    Spacer(Modifier.height(4.dp))
                                                    Text(
                                                        text = if (isBusy) "加载歌单曲目中…" else (sheet.creator ?: "点击连播"),
                                                        style = MaterialTheme.typography.labelSmall,
                                                        color = colors.textSecondary,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Additional Top Lists (if plugin returned >2 charts)
                            if (snap.topLists.size > 2) {
                                item {
                                    Text(
                                        text = "更多榜单（${snap.topLists.size}）",
                                        style = MaterialTheme.typography.titleMedium,
                                        fontWeight = FontWeight.Bold,
                                        color = colors.textPrimary
                                    )
                                }
                                item {
                                    LazyRow(
                                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                                    ) {
                                        items(snap.topLists.drop(2).take(12), key = { "chart:${it.pluginId}:${it.id}" }) { chart ->
                                            val isBusy = loadingItemId == chart.id
                                            LiquidGlassCard(
                                                modifier = Modifier
                                                    .width(148.dp)
                                                    .clickable(enabled = !isBusy) {
                                                        scope.launch {
                                                            loadingItemId = chart.id
                                                            val tracks = catalogService.loadTopListTracks(chart)
                                                            loadingItemId = null
                                                            if (tracks.isNotEmpty()) {
                                                                onPlayTracks(tracks, 0)
                                                            }
                                                        }
                                                    },
                                                cornerRadius = 16.dp
                                            ) {
                                                Column(Modifier.padding(12.dp)) {
                                                    Text(
                                                        text = chart.title,
                                                        style = MaterialTheme.typography.titleSmall,
                                                        fontWeight = FontWeight.Bold,
                                                        color = colors.textPrimary,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    Spacer(Modifier.height(4.dp))
                                                    Text(
                                                        text = if (isBusy) "加载榜单中…" else chart.description,
                                                        style = MaterialTheme.typography.labelSmall,
                                                        color = colors.textSecondary,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            item {
                                Text(
                                    text = "今天，听点新鲜的（${snap.freshTracks.size}）",
                                    style = MaterialTheme.typography.titleMedium,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary
                                )
                            }

                            itemsIndexed(snap.freshTracks, key = { idx, t -> "portal:${t.stableKey}:$idx" }) { idx, track ->
                                TrackRowCard(
                                    track = track,
                                    isFavorite = track.stableKey in favoriteKeys,
                                    isPlaying = currentTrackKey == track.stableKey,
                                    onPlay = { onPlayTracks(snap.freshTracks, idx) },
                                    onToggleFav = { onToggleFavorite(track) }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
