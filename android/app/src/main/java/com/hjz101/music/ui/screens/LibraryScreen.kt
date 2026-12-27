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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FilterNone
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Terminal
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.account.PlatformAccountSession
import com.hjz101.music.model.CachedTrackEntry
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.creative.VinylCrateItem
import com.hjz101.music.ui.library.ListeningHeatmapCard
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
    accountSessions: Map<String, PlatformAccountSession>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onCreatePlaylist: (String) -> Unit,
    onScanLocalMusic: () -> Unit,
    onOpenSettings: () -> Unit,
    onOpenCommandPalette: () -> Unit,
    onOpenPlatformAccounts: () -> Unit,
    onOpenRecapPoster: () -> Unit,
    onOpenPlaylistFolders: () -> Unit,
    onOpenSmartPlaylists: () -> Unit,
    onOpenPlaylistImport: () -> Unit,
    onOpenDeduplicator: () -> Unit,
    onOpenStorageHealth: () -> Unit,
    onOpenAutoPipeline: () -> Unit,
    onOpenCarDapExport: () -> Unit,
    onOpenMaintenance: () -> Unit,
    onOpenArtist: (String) -> Unit,
    onOpenSmartPromptPlaylist: () -> Unit = {},
    onOpenWrappedStory: () -> Unit = {},
    onOpenLocalScraperAndCue: () -> Unit = {}
) {
    val colors = LocalXinranColors.current
    var showCreatePlaylistDialog by remember { mutableStateOf(false) }
    var newPlaylistName by remember { mutableStateOf("") }
    var openedCollection by remember { mutableStateOf<VinylCrateItem?>(null) }
    var showListeningDiary by remember { mutableStateOf(false) }

    val primaryAccount = remember(accountSessions) { accountSessions.values.firstOrNull() }

    val favoritesItem = remember(favorites) {
        VinylCrateItem(
            id = "favorites",
            title = "我喜欢",
            subtitle = "${favorites.size} 首红心收藏",
            badge = "FAVORITES",
            artworkUrl = favorites.firstOrNull()?.artworkUrl,
            tracks = favorites,
            gradientStart = Color(0xFFF472B6),
            gradientEnd = Color(0xFFDB2777)
        )
    }
    val offlineItem = remember(cachedTracks) {
        VinylCrateItem(
            id = "offline",
            title = "离线下载",
            subtitle = "${cachedTracks.size} 首已缓存至本机",
            badge = "OFFLINE",
            artworkUrl = cachedTracks.firstOrNull()?.track?.artworkUrl,
            tracks = cachedTracks.map { it.track },
            gradientStart = Color(0xFF34D399),
            gradientEnd = Color(0xFF059669)
        )
    }
    val localItem = remember(localTracks) {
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
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = bottomPadding),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // 1. Top Profile Header (Account Avatar + Nickname + Command Palette + Settings Plan D Gear)
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(22.dp))
                        .clickable(onClick = onOpenPlatformAccounts)
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .clip(CircleShape)
                            .background(
                                Brush.linearGradient(listOf(colors.accentPrimary, colors.accentSecondary))
                            )
                            .border(1.dp, Color.White.copy(alpha = 0.45f), CircleShape),
                        contentAlignment = Alignment.Center
                    ) {
                        if (primaryAccount?.avatarUrl != null) {
                            ArtworkBox(url = primaryAccount.avatarUrl, sizeDp = 48, cornerRadiusDp = 24)
                        } else if (primaryAccount != null) {
                            Text(
                                text = primaryAccount.nickname.take(1).uppercase(),
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = Color.White
                            )
                        } else {
                            Icon(
                                imageVector = Icons.Default.Person,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(24.dp)
                            )
                        }
                    }
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = primaryAccount?.nickname ?: "欣然听客",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = if (accountSessions.isNotEmpty()) {
                                "已连接 ${accountSessions.size} 个官方音乐账号 · 轻点管理"
                            } else {
                                "本地曲库 · 轻点登录 6 大官方音乐账号"
                            },
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }

                IconButton(
                    onClick = onOpenCommandPalette,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.Default.Terminal,
                        contentDescription = "快捷指令面板",
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(19.dp)
                    )
                }

                IconButton(
                    onClick = onOpenSettings,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.accentInk)
                ) {
                    Icon(
                        imageVector = Icons.Default.Settings,
                        contentDescription = "打开设置中心",
                        tint = colors.accentInkForeground,
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
        }

        // 2. 365-Day Listening Heatmap Card + Recap Poster Entry
        item {
            ListeningHeatmapCard(
                history = history,
                accentColor = colors.accentSecondary,
                onOpenRecapPoster = onOpenRecapPoster
            )
        }

        // 3. Quick Power Grid (6 core library tiles: 我喜欢 / 最近播放 / 本地音乐 / 离线下载 / 歌单文件夹 / 智能规则歌单)
        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    LibraryQuickTile(
                        title = "我喜欢",
                        subtitle = "${favorites.size} 首",
                        icon = Icons.Default.Favorite,
                        gradient = listOf(Color(0xFFF472B6), Color(0xFFEC4899)),
                        onClick = { openedCollection = favoritesItem },
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "最近播放",
                        subtitle = "${history.size} 条",
                        icon = Icons.Default.History,
                        gradient = listOf(Color(0xFF818CF8), Color(0xFF6366F1)),
                        onClick = { showListeningDiary = true },
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "本地音乐",
                        subtitle = "${localTracks.size} 首",
                        icon = Icons.Default.FolderOpen,
                        gradient = listOf(Color(0xFF60A5FA), Color(0xFF2563EB)),
                        onClick = { openedCollection = localItem },
                        modifier = Modifier.weight(1f)
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    LibraryQuickTile(
                        title = "离线下载",
                        subtitle = "${cachedTracks.size} 首",
                        icon = Icons.Default.CloudDone,
                        gradient = listOf(Color(0xFF34D399), Color(0xFF0D9488)),
                        onClick = { openedCollection = offlineItem },
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "歌单文件夹",
                        subtitle = "整夹随机",
                        icon = Icons.Default.Folder,
                        gradient = listOf(Color(0xFFFBBF24), Color(0xFFD97706)),
                        onClick = onOpenPlaylistFolders,
                        modifier = Modifier.weight(1f)
                    )
                    LibraryQuickTile(
                        title = "智能规则歌单",
                        subtitle = "动态筛选",
                        icon = Icons.Default.AutoAwesome,
                        gradient = listOf(Color(0xFFA78BFA), Color(0xFF7C3AED)),
                        onClick = onOpenSmartPlaylists,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }

        // 4. Library Power Tools Quick Pills Strip
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LibraryToolPill("AI 提示词歌单", Icons.Default.AutoAwesome, Color(0xFF7C3AED), onOpenSmartPromptPlaylist)
                LibraryToolPill("年度音乐故事", Icons.Default.LocalFireDepartment, Color(0xFFF59E0B), onOpenWrappedStory)
                LibraryToolPill("CUE 分轨与刮削", Icons.Default.Description, Color(0xFF0EA5E9), onOpenLocalScraperAndCue)
                LibraryToolPill("扫描本机音频", Icons.Default.FolderOpen, Color(0xFF2563EB), onScanLocalMusic)
                LibraryToolPill("曲库去重", Icons.Default.FilterNone, Color(0xFFEC4899), onOpenDeduplicator)
                LibraryToolPill("存储体检", Icons.Default.CleaningServices, Color(0xFFF59E0B), onOpenStorageHealth)
                LibraryToolPill("自动整理流水线", Icons.Default.AutoFixHigh, Color(0xFF6366F1), onOpenAutoPipeline)
                LibraryToolPill("车载/DAP 离线包", Icons.Default.DirectionsCar, Color(0xFF10B981), onOpenCarDapExport)
                LibraryToolPill("曲库维护", Icons.Default.Build, Color(0xFF8B5CF6), onOpenMaintenance)
            }
        }

        // 5. User Playlists + Import Multi-Platform Playlist + Create Playlist
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text(
                    text = "我的歌单（${playlists.size}）",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    modifier = Modifier.weight(1f)
                )
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                        .clickable(onClick = onOpenPlaylistImport)
                        .padding(horizontal = 11.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Filled.PlaylistAdd,
                        contentDescription = null,
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(16.dp)
                    )
                    Text(
                        text = "多平台导入",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.accentPrimary
                    )
                }
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.accentInk)
                        .clickable { showCreatePlaylistDialog = true }
                        .padding(horizontal = 11.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Icon(
                        imageVector = Icons.Default.Add,
                        contentDescription = null,
                        tint = colors.accentInkForeground,
                        modifier = Modifier.size(15.dp)
                    )
                    Text(
                        text = "新建",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.accentInkForeground
                    )
                }
            }
        }

        if (playlists.isEmpty()) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .clickable(onClick = onOpenPlaylistImport)
                        .padding(horizontal = 16.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Icon(Icons.Default.LibraryMusic, contentDescription = null, tint = colors.accentPrimary)
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "还没有自建歌单",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "支持一键导入网易云 / QQ / 酷狗 / 酷我 / 咪咕 / 汽水歌单",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                }
            }
        } else {
            itemsIndexed(playlists, key = { _, pl -> "upl:${pl.id}" }) { idx, pl ->
                val palettes = listOf(
                    Color(0xFFA78BFA) to Color(0xFF7C3AED),
                    Color(0xFFFBBF24) to Color(0xFFD97706),
                    Color(0xFF2DD4BF) to Color(0xFF0D9488)
                )
                val (s, e) = palettes[idx % palettes.size]
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .clickable {
                            openedCollection = VinylCrateItem(
                                id = "pl:${pl.id}",
                                title = pl.name,
                                subtitle = "${pl.tracks.size} 首自建歌单",
                                badge = "PLAYLIST",
                                artworkUrl = pl.tracks.firstOrNull()?.artworkUrl,
                                tracks = pl.tracks,
                                gradientStart = s,
                                gradientEnd = e
                            )
                        }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    ArtworkBox(url = pl.tracks.firstOrNull()?.artworkUrl, sizeDp = 46, cornerRadiusDp = 12)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = pl.name,
                            style = MaterialTheme.typography.bodyLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "${pl.tracks.size} 首曲目",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                    if (pl.tracks.isNotEmpty()) {
                        IconButton(onClick = { onPlayTracks(pl.tracks, 0) }) {
                            Icon(
                                imageVector = Icons.Default.PlayArrow,
                                contentDescription = "播放歌单",
                                tint = colors.accentPrimary
                            )
                        }
                    }
                }
            }
        }

        if (favorites.isNotEmpty()) {
            item {
                Text(
                    text = "最近收藏（${favorites.size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textSecondary
                )
            }
            itemsIndexed(favorites.take(10), key = { idx, t -> "fav:${t.stableKey}:$idx" }) { idx, track ->
                TrackRowCard(
                    track = track,
                    isFavorite = true,
                    isPlaying = currentTrackKey == track.stableKey,
                    onPlay = { onPlayTracks(favorites, idx) },
                    onToggleFav = { onToggleFavorite(track) }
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
            onOpenArtist = { artist ->
                openedCollection = null
                onOpenArtist(artist)
            },
            onDismiss = { openedCollection = null }
        )
    }
}

@Composable
private fun LibraryToolPill(
    label: String,
    icon: ImageVector,
    tint: Color,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(colors.surfacePill)
            .border(0.75.dp, tint.copy(alpha = 0.28f), CircleShape)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(15.dp))
        Text(
            text = label,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            color = colors.textPrimary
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
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                TrackRowCard(
                                    track = track,
                                    isFavorite = track.stableKey in favoriteKeys,
                                    isPlaying = currentTrackKey == track.stableKey,
                                    onPlay = { onPlayTracks(item.tracks, idx) },
                                    onToggleFav = { onToggleFavorite(track) }
                                )
                                if (track.artist.isNotBlank()) {
                                    Text(
                                        text = "查看歌手「${track.artist}」全部曲目 →",
                                        style = MaterialTheme.typography.labelSmall,
                                        color = colors.accentPrimary,
                                        modifier = Modifier
                                            .padding(start = 12.dp)
                                            .clickable { onOpenArtist(track.artist.trim()) }
                                    )
                                }
                            }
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
