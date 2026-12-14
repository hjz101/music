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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.CachedTrackEntry
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.creative.VinylCrateItem
import com.hjz101.music.ui.creative.VinylCrateStackView
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground

@Composable
fun LibraryScreen(
    libraryStore: LibraryStore,
    favorites: List<Track>,
    playlists: List<UserPlaylist>,
    history: List<PlayHistoryEntry>,
    cachedTracks: List<CachedTrackEntry>,
    localTracks: List<Track>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onCreatePlaylist: (String) -> Unit,
    onScanLocalMusic: () -> Unit
) {
    val colors = LocalXinranColors.current
    var useCrateMode by remember { mutableStateOf(true) }
    var showCreatePlaylistDialog by remember { mutableStateOf(false) }
    var newPlaylistName by remember { mutableStateOf("") }
    var openedCollection by remember { mutableStateOf<VinylCrateItem?>(null) }
    var showListeningDiary by remember { mutableStateOf(false) }

    val crateItems = remember(favorites, cachedTracks, localTracks, history, playlists) {
        buildList {
            add(
                VinylCrateItem(
                    id = "favorites",
                    title = "我喜欢",
                    subtitle = "${favorites.size} 首收藏曲目",
                    badge = "FAVORITES",
                    artworkUrl = favorites.firstOrNull()?.artworkUrl,
                    tracks = favorites,
                    gradientStart = Color(0xFFF472B6),
                    gradientEnd = Color(0xFFDB2777)
                )
            )
            add(
                VinylCrateItem(
                    id = "diary",
                    title = "听歌日记",
                    subtitle = "${history.size} 首声音胶片记录",
                    badge = "FILMSTRIP",
                    artworkUrl = history.firstOrNull()?.track?.artworkUrl,
                    tracks = history.map { it.track },
                    gradientStart = Color(0xFF818CF8),
                    gradientEnd = Color(0xFF4F46E5)
                )
            )
            add(
                VinylCrateItem(
                    id = "offline",
                    title = "离线歌曲",
                    subtitle = "${cachedTracks.size} 首已缓存至本机",
                    badge = "OFFLINE",
                    artworkUrl = cachedTracks.firstOrNull()?.track?.artworkUrl,
                    tracks = cachedTracks.map { it.track },
                    gradientStart = Color(0xFF34D399),
                    gradientEnd = Color(0xFF059669)
                )
            )
            add(
                VinylCrateItem(
                    id = "local",
                    title = "本地音乐",
                    subtitle = "${localTracks.size} 首本机扫描音频",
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
                        id = "pl:${pl.id}",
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
        contentPadding = PaddingValues(bottom = bottomPadding),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "欣然",
                        style = MaterialTheme.typography.labelLarge,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = if (useCrateMode) "黑胶唱片箱" else "曲库",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                IconButton(
                    onClick = { useCrateMode = !useCrateMode },
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = if (useCrateMode) Icons.Default.GridView else Icons.Default.Album,
                        contentDescription = "切换黑胶箱/经典曲库",
                        tint = colors.accentPrimary
                    )
                }
                Spacer(Modifier.width(8.dp))
                IconButton(
                    onClick = { showCreatePlaylistDialog = true },
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.accentInk)
                ) {
                    Icon(Icons.Default.Add, contentDescription = "新建歌单", tint = colors.accentInkForeground)
                }
            }
        }

        if (useCrateMode) {
            item {
                VinylCrateStackView(
                    items = crateItems,
                    onPlayItem = { item ->
                        if (item.tracks.isNotEmpty()) onPlayTracks(item.tracks, 0)
                    },
                    onOpenItem = { item ->
                        if (item.id == "diary") {
                            showListeningDiary = true
                        } else {
                            openedCollection = item
                        }
                    }
                )
            }
        } else {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    LibraryQuickTile(
                        title = "我喜欢",
                        subtitle = "${favorites.size} 首",
                        icon = Icons.Default.Favorite,
                        gradient = listOf(Color(0xFFF472B6), Color(0xFFEC4899)),
                        onClick = { openedCollection = crateItems.firstOrNull { it.id == "favorites" } },
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "听歌日记",
                        subtitle = "${history.size} 条",
                        icon = Icons.Default.History,
                        gradient = listOf(Color(0xFF818CF8), Color(0xFF6366F1)),
                        onClick = { showListeningDiary = true },
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "离线歌曲",
                        subtitle = "${cachedTracks.size} 首",
                        icon = Icons.Default.CloudDone,
                        gradient = listOf(Color(0xFF34D399), Color(0xFF0D9488)),
                        onClick = { openedCollection = crateItems.firstOrNull { it.id == "offline" } },
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }

        // Local audio scan quick strip
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 18.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfacePill)
                    .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                    .clickable(onClick = onScanLocalMusic)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Default.FolderOpen, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text("扫描本机音频", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                    Text("已发现 ${localTracks.size} 首本地歌曲 · 点击刷新", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                }
                Text("扫描", style = MaterialTheme.typography.labelLarge, color = colors.accentPrimary, fontWeight = FontWeight.Bold)
            }
        }

        if (favorites.isNotEmpty()) {
            item {
                Text(
                    text = "最近收藏（${favorites.size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textSecondary,
                    modifier = Modifier.padding(horizontal = 20.dp)
                )
            }
            itemsIndexed(favorites.take(10), key = { idx, t -> "fav:${t.stableKey}:$idx" }) { idx, track ->
                TrackRowCard(
                    track = track,
                    isFavorite = true,
                    isPlaying = currentTrackKey == track.stableKey,
                    onPlay = { onPlayTracks(favorites, idx) },
                    onToggleFav = { onToggleFavorite(track) },
                    modifier = Modifier.padding(horizontal = 16.dp)
                )
            }
        }
    }

    if (showCreatePlaylistDialog) {
        AlertDialog(
            onDismissRequest = { showCreatePlaylistDialog = false },
            title = { Text("新建自建歌单") },
            text = {
                OutlinedTextField(
                    value = newPlaylistName,
                    onValueChange = { newPlaylistName = it },
                    singleLine = true,
                    placeholder = { Text("例如：深夜慢摇 / 通勤精选") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        if (newPlaylistName.isNotBlank()) {
                            onCreatePlaylist(newPlaylistName.trim())
                        }
                        newPlaylistName = ""
                        showCreatePlaylistDialog = false
                    }
                ) { Text("创建") }
            },
            dismissButton = {
                TextButton(onClick = { showCreatePlaylistDialog = false }) { Text("取消") }
            }
        )
    }

    if (showListeningDiary) {
        ListeningStatsDialog(
            libraryStore = libraryStore,
            history = history,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onDismiss = { showListeningDiary = false }
        )
    }

    openedCollection?.let { col ->
        CollectionDetailDialog(
            item = col,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onDismiss = { openedCollection = null }
        )
    }
}

@Composable
private fun CollectionDetailDialog(
    item: VinylCrateItem,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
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
                        .padding(horizontal = 18.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(item.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        Text(item.subtitle, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    if (item.tracks.isNotEmpty()) {
                        Button(
                            onClick = { onPlayTracks(item.tracks, 0) },
                            shape = CircleShape,
                            colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                        ) {
                            Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                            Text("播放")
                        }
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }
                if (item.tracks.isEmpty()) {
                    EmptyStateCard(title = "列表暂无歌曲", subtitle = "收藏、播放或扫描本地音频后会自动出现在这里")
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(16.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        itemsIndexed(item.tracks, key = { idx, t -> "col:${t.stableKey}:$idx" }) { idx, track ->
                            TrackRowCard(
                                track = track,
                                isFavorite = track.stableKey in favoriteKeys,
                                isPlaying = currentTrackKey == track.stableKey,
                                onPlay = { onPlayTracks(item.tracks, idx) },
                                onToggleFav = { onToggleFavorite(track) }
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LibraryQuickTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    gradient: List<Color>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, colors.borderHairline, shape)
            .clickable(onClick = onClick)
            .padding(12.dp)
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier
                .size(30.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(Brush.linearGradient(gradient))
                .padding(6.dp)
        )
        Spacer(Modifier.height(10.dp))
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary
        )
        Text(
            text = subtitle,
            style = MaterialTheme.typography.labelSmall,
            color = colors.textSecondary
        )
    }
}
