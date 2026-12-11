package com.hjz101.music.ui

import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MusicAppScreen(
    repository: PluginRepository,
    playerController: MusicPlayerController,
    onPickJsPluginFile: () -> Unit,
    statusBanner: String?,
    onClearBanner: () -> Unit
) {
    val playback by playerController.state.collectAsState()
    val favorites by repository.favorites.collectAsState()
    val favoriteKeys = remember(favorites) { favorites.map { it.stableKey }.toSet() }
    val plugins by repository.plugins.collectAsState()
    val scope = rememberCoroutineScope()

    var selectedTab by remember { mutableIntStateOf(0) }
    var showNowPlaying by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var searchResults by remember { mutableStateOf<List<Track>>(emptyList()) }
    var isSearching by remember { mutableStateOf(false) }
    var showUrlImportDialog by remember { mutableStateOf(false) }
    var pluginUrlInput by remember { mutableStateOf("") }
    var localNotice by remember { mutableStateOf<String?>(null) }

    val effectiveNotice = statusBanner ?: localNotice ?: playback.errorMessage

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Text(
                        when (selectedTab) {
                            0 -> "曲库"
                            1 -> "搜歌"
                            else -> "源管理"
                        },
                        fontWeight = FontWeight.Bold
                    )
                },
                actions = {
                    if (selectedTab == 2) {
                        IconButton(onClick = { showUrlImportDialog = true }) {
                            Icon(Icons.Default.Add, contentDescription = "URL 导入插件")
                        }
                    }
                }
            )
        },
        bottomBar = {
            Column {
                if (playback.currentTrack != null) {
                    MiniPlayerBar(
                        state = playback,
                        onOpen = { showNowPlaying = true },
                        onTogglePlay = { playerController.togglePlayPause() },
                        onNext = { playerController.next() }
                    )
                }
                NavigationBar {
                    NavigationBarItem(
                        selected = selectedTab == 0,
                        onClick = { selectedTab = 0 },
                        icon = { Icon(Icons.Default.LibraryMusic, contentDescription = null) },
                        label = { Text("曲库") }
                    )
                    NavigationBarItem(
                        selected = selectedTab == 1,
                        onClick = { selectedTab = 1 },
                        icon = { Icon(Icons.Default.Search, contentDescription = null) },
                        label = { Text("搜索") }
                    )
                    NavigationBarItem(
                        selected = selectedTab == 2,
                        onClick = { selectedTab = 2 },
                        icon = { Icon(Icons.Default.Settings, contentDescription = null) },
                        label = { Text("源管理") }
                    )
                }
            }
        }
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
        ) {
            if (!effectiveNotice.isNullOrBlank()) {
                Card(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 6.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            effectiveNotice,
                            modifier = Modifier.weight(1f),
                            style = MaterialTheme.typography.bodySmall
                        )
                        TextButton(onClick = {
                            localNotice = null
                            onClearBanner()
                        }) {
                            Text("关闭")
                        }
                    }
                }
            }

            when (selectedTab) {
                0 -> {
                    if (favorites.isEmpty()) {
                        EmptyHint("暂无收藏歌曲", "先在「源管理」导入插件，再前往「搜索」找歌")
                    } else {
                        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            itemsIndexed(favorites, key = { idx, t -> "fav:${t.stableKey}:$idx" }) { idx, track ->
                                TrackItemCard(
                                    track = track,
                                    isFavorite = true,
                                    isPlaying = playback.currentTrack?.stableKey == track.stableKey,
                                    onPlay = { playerController.playTracks(favorites, idx) },
                                    onToggleFav = { scope.launch { repository.toggleFavorite(track) } }
                                )
                            }
                        }
                    }
                }

                1 -> {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        OutlinedTextField(
                            value = searchQuery,
                            onValueChange = { searchQuery = it },
                            modifier = Modifier.weight(1f),
                            singleLine = true,
                            placeholder = { Text("搜索歌曲、歌手或专辑") }
                        )
                        Spacer(Modifier.width(8.dp))
                        Button(
                            enabled = !isSearching && searchQuery.isNotBlank(),
                            onClick = {
                                scope.launch {
                                    isSearching = true
                                    localNotice = null
                                    searchResults = repository.searchAll(searchQuery.trim())
                                    if (searchResults.isEmpty()) {
                                        localNotice = if (plugins.isEmpty()) "请先在「源管理」导入目录插件" else "未找到相关歌曲"
                                    }
                                    isSearching = false
                                }
                            }
                        ) {
                            Text("搜索")
                        }
                    }
                    if (isSearching) {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator()
                        }
                    } else {
                        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            itemsIndexed(searchResults, key = { idx, t -> "search:${t.stableKey}:$idx" }) { idx, track ->
                                TrackItemCard(
                                    track = track,
                                    isFavorite = track.stableKey in favoriteKeys,
                                    isPlaying = playback.currentTrack?.stableKey == track.stableKey,
                                    onPlay = { playerController.playTracks(searchResults, idx) },
                                    onToggleFav = { scope.launch { repository.toggleFavorite(track) } }
                                )
                            }
                        }
                    }
                }

                2 -> {
                    Column(modifier = Modifier.fillMaxSize().padding(16.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Button(onClick = onPickJsPluginFile, modifier = Modifier.weight(1f)) {
                                Text("导入本地 .js 插件")
                            }
                            OutlinedButton(onClick = { showUrlImportDialog = true }, modifier = Modifier.weight(1f)) {
                                Text("通过 URL 导入")
                            }
                        }
                        Spacer(Modifier.height(16.dp))
                        Text(
                            "已安装音源（${plugins.size}）· 共用 shared/js-shims QuickJS 引擎",
                            style = MaterialTheme.typography.titleSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Spacer(Modifier.height(8.dp))
                        if (plugins.isEmpty()) {
                            EmptyHint("暂未安装音源插件", "支持 MusicFree / LX / QT 标准 .js 插件")
                        } else {
                            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                itemsIndexed(plugins, key = { _, p -> p.id }) { _, plugin ->
                                    Card(modifier = Modifier.fillMaxWidth()) {
                                        Row(
                                            modifier = Modifier.padding(14.dp),
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            Column(Modifier.weight(1f)) {
                                                Text(plugin.name, fontWeight = FontWeight.SemiBold)
                                                Text(
                                                    "${plugin.protocol.name} · v${plugin.version}",
                                                    style = MaterialTheme.typography.bodySmall,
                                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                                )
                                            }
                                            IconButton(onClick = { scope.launch { repository.deletePlugin(plugin.id) } }) {
                                                Icon(Icons.Default.Delete, contentDescription = "删除插件")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (showUrlImportDialog) {
        AlertDialog(
            onDismissRequest = { showUrlImportDialog = false },
            title = { Text("URL 导入音源插件") },
            text = {
                OutlinedTextField(
                    value = pluginUrlInput,
                    onValueChange = { pluginUrlInput = it },
                    singleLine = true,
                    placeholder = { Text("https://example.com/plugin.js") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val url = pluginUrlInput.trim()
                        showUrlImportDialog = false
                        pluginUrlInput = ""
                        if (url.isNotEmpty()) {
                            scope.launch {
                                runCatching { repository.importPluginFromUrl(url) }
                                    .onSuccess { localNotice = "已导入音源：${it.name}" }
                                    .onFailure { localNotice = "导入失败：${LogRedactor.redact(it.message ?: "未知错误")}" }
                            }
                        }
                    }
                ) { Text("导入") }
            },
            dismissButton = {
                TextButton(onClick = { showUrlImportDialog = false }) { Text("取消") }
            }
        )
    }

    if (showNowPlaying && playback.currentTrack != null) {
        NowPlayingDialog(
            state = playback,
            isFavorite = playback.currentTrack?.stableKey in favoriteKeys,
            onDismiss = { showNowPlaying = false },
            onTogglePlay = { playerController.togglePlayPause() },
            onPrev = { playerController.previous() },
            onNext = { playerController.next() },
            onSeek = { playerController.seekTo(it) },
            onCycleMode = { playerController.cyclePlayMode() },
            onToggleFav = { playback.currentTrack?.let { t -> scope.launch { repository.toggleFavorite(t) } } }
        )
    }
}

@Composable
private fun TrackItemCard(
    track: Track,
    isFavorite: Boolean,
    isPlaying: Boolean,
    onPlay: () -> Unit,
    onToggleFav: () -> Unit
) {
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onPlay),
        colors = CardDefaults.cardColors(
            containerColor = if (isPlaying) {
                MaterialTheme.colorScheme.primaryContainer
            } else {
                MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.45f)
            }
        )
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            ArtworkBox(track.artworkUrl, sizeDp = 46)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(track.title, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    track.artist,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = onToggleFav) {
                Icon(
                    imageVector = if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                    contentDescription = "收藏",
                    tint = if (isFavorite) Color(0xFFE91E63) else MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun MiniPlayerBar(
    state: PlaybackUiState,
    onOpen: () -> Unit,
    onTogglePlay: () -> Unit,
    onNext: () -> Unit
) {
    val track = state.currentTrack ?: return
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp)
            .clip(RoundedCornerShape(18.dp))
            .clickable(onClick = onOpen),
        tonalElevation = 6.dp,
        shadowElevation = 4.dp
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            ArtworkBox(track.artworkUrl, sizeDp = 42)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text(track.title, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    track.artist,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = onTogglePlay) {
                Icon(if (state.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow, contentDescription = "播放/暂停")
            }
            IconButton(onClick = onNext) {
                Icon(Icons.Default.SkipNext, contentDescription = "下一首")
            }
        }
    }
}

@Composable
private fun NowPlayingDialog(
    state: PlaybackUiState,
    isFavorite: Boolean,
    onDismiss: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Long) -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit
) {
    val track = state.currentTrack ?: return
    var isDragging by remember(track.stableKey) { mutableStateOf(false) }
    var dragPositionMs by remember(track.stableKey) { mutableFloatStateOf(0f) }
    val lyricListState = rememberLazyListState()

    val doc = state.lyrics
    val activeIdx = doc?.activeLineIndex(state.positionMs / 1000.0)
    LaunchedEffect(activeIdx) {
        if (activeIdx != null && activeIdx >= 0) {
            lyricListState.animateScrollToItem((activeIdx - 2).coerceAtLeast(0))
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(
                            MaterialTheme.colorScheme.surface,
                            MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.35f)
                        )
                    )
                )
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 24.dp, vertical = 20.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.KeyboardArrowDown, contentDescription = "关闭")
                    }
                    Spacer(Modifier.weight(1f))
                    state.activeQuality?.let {
                        Text(it.displayName, style = MaterialTheme.typography.labelMedium)
                    }
                    Spacer(Modifier.weight(1f))
                    IconButton(onClick = onToggleFav) {
                        Icon(
                            if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                            contentDescription = "收藏",
                            tint = if (isFavorite) Color(0xFFE91E63) else MaterialTheme.colorScheme.onSurface
                        )
                    }
                }

                Spacer(Modifier.height(16.dp))
                ArtworkBox(track.artworkUrl, sizeDp = 220)
                Spacer(Modifier.height(20.dp))
                Text(track.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, maxLines = 1)
                Text(track.artist, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)

                Spacer(Modifier.height(14.dp))
                if (doc != null && doc.lines.isNotEmpty()) {
                    LazyColumn(
                        state = lyricListState,
                        modifier = Modifier.weight(1f).fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        itemsIndexed(doc.lines, key = { idx, _ -> "lrc:$idx" }) { idx, line ->
                            val isActive = idx == activeIdx
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                modifier = Modifier.clickable {
                                    if (doc.isSynced) onSeek((line.timeSec * 1000).toLong())
                                }
                            ) {
                                Text(
                                    text = line.text,
                                    style = if (isActive) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyMedium,
                                    fontWeight = if (isActive) FontWeight.Bold else FontWeight.Normal,
                                    color = if (isActive) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                                )
                                if (!line.translation.isNullOrBlank()) {
                                    Text(
                                        text = line.translation,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                        Text("暂无歌词", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }

                val dur = state.durationMs.coerceAtLeast(1L)
                val sliderValue = if (isDragging) {
                    dragPositionMs.coerceIn(0f, dur.toFloat())
                } else {
                    state.positionMs.coerceIn(0L, dur).toFloat()
                }
                Slider(
                    value = sliderValue,
                    onValueChange = {
                        isDragging = true
                        dragPositionMs = it
                    },
                    onValueChangeFinished = {
                        isDragging = false
                        onSeek(dragPositionMs.toLong())
                    },
                    valueRange = 0f..dur.toFloat()
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(formatMs(sliderValue.toLong()), style = MaterialTheme.typography.labelSmall)
                    Text(formatMs(state.durationMs), style = MaterialTheme.typography.labelSmall)
                }

                Spacer(Modifier.height(12.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    IconButton(onClick = onCycleMode) {
                        val icon = when (state.playMode) {
                            PlayMode.SEQUENTIAL -> Icons.AutoMirrored.Filled.FormatListBulleted
                            PlayMode.LOOP_ALL -> Icons.Default.Repeat
                            PlayMode.LOOP_ONE -> Icons.Default.RepeatOne
                            PlayMode.SHUFFLE -> Icons.Default.Shuffle
                        }
                        Icon(icon, contentDescription = "播放模式")
                    }
                    IconButton(onClick = onPrev) {
                        Icon(Icons.Default.SkipPrevious, contentDescription = "上一首", modifier = Modifier.size(34.dp))
                    }
                    Surface(
                        shape = CircleShape,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(64.dp).clickable(onClick = onTogglePlay)
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            Icon(
                                if (state.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                                contentDescription = "播放/暂停",
                                tint = MaterialTheme.colorScheme.onPrimary,
                                modifier = Modifier.size(34.dp)
                            )
                        }
                    }
                    IconButton(onClick = onNext) {
                        Icon(Icons.Default.SkipNext, contentDescription = "下一首", modifier = Modifier.size(34.dp))
                    }
                    Spacer(Modifier.size(48.dp))
                }
            }
        }
    }
}

@Composable
private fun ArtworkBox(url: String?, sizeDp: Int) {
    Box(
        modifier = Modifier
            .size(sizeDp.dp)
            .clip(RoundedCornerShape((sizeDp / 6).coerceIn(10, 24).dp))
            .background(MaterialTheme.colorScheme.surfaceVariant),
        contentAlignment = Alignment.Center
    ) {
        if (!url.isNullOrBlank()) {
            AsyncImage(
                model = url,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize()
            )
        } else {
            Icon(
                Icons.Default.MusicNote,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size((sizeDp / 2).dp)
            )
        }
    }
}

@Composable
private fun EmptyHint(title: String, subtitle: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(6.dp))
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

private fun formatMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return "%d:%02d".format(totalSec / 60, totalSec % 60)
}
