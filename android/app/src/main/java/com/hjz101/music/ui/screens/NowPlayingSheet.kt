package com.hjz101.music.ui.screens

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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.SelfImprovement
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricPronunciationEngine
import com.hjz101.music.model.EqPreset
import com.hjz101.music.model.LyricAlignment
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.ui.components.KaraokeLyricText
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LocalHazeState
import com.hjz101.music.ui.components.PlayerVisualStage
import com.hjz101.music.ui.components.VisualStageMode
import com.hjz101.music.ui.components.rememberSmoothPositionSec
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import com.hjz101.music.ui.theme.rememberArtworkPalette
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import kotlinx.coroutines.launch

@Composable
fun NowPlayingSheet(
    state: PlaybackUiState,
    isFavorite: Boolean,
    isCached: Boolean,
    lyricOverrideStore: LyricOverrideStore,
    bookmarkStore: LongAudioBookmarkStore,
    metadataOverrideStore: LocalMetadataOverrideStore,
    onDismiss: () -> Unit,
    onTogglePlay: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onSeek: (Long) -> Unit,
    onCycleMode: () -> Unit,
    onToggleFav: () -> Unit,
    onSelectQueueIndex: (Int) -> Unit,
    onRemoveQueueIndex: (Int) -> Unit,
    onToggleEq: (Boolean) -> Unit,
    onSelectEqPreset: (EqPreset) -> Unit,
    onEqBandChange: (Int, Int) -> Unit,
    onSetSleepTimer: (Int?) -> Unit,
    onDownloadCurrent: () -> Unit,
    onEnterLyricsPiP: () -> Unit,
    onOpenArtistDetail: (String) -> Unit,
    onRefreshLyrics: () -> Unit,
    onNotify: (String) -> Unit
) {
    val rawTrack = state.currentTrack ?: return
    val metadataMap by metadataOverrideStore.overrides.collectAsState()
    val track = remember(rawTrack, metadataMap) { metadataOverrideStore.applyOverride(rawTrack) }

    val colors = LocalXinranColors.current
    val playerHazeState = remember { HazeState() }
    val artworkPalette = rememberArtworkPalette(track.artworkUrl)
    val dynamicAccent = artworkPalette?.vibrant ?: colors.accentPrimary
    val dynamicSecondary = artworkPalette?.muted ?: colors.accentSecondary
    val scope = rememberCoroutineScope()

    val lyricOverrides by lyricOverrideStore.overrides.collectAsState()
    val currentLyricOverride = lyricOverrides[track.stableKey]
    val doc = remember(state.lyrics, currentLyricOverride) {
        lyricOverrideStore.resolveDocument(track.stableKey, state.lyrics)
    }

    var isDragging by remember(track.stableKey) { mutableStateOf(false) }
    var dragPositionMs by remember(track.stableKey) { mutableFloatStateOf(0f) }
    var lyricsExpanded by remember { mutableStateOf(false) }
    var stageMode by remember { mutableStateOf(VisualStageMode.COVER) }
    var karaokeEnabled by remember { mutableStateOf(true) }
    var showPronunciation by remember { mutableStateOf(true) }
    var showQueue by remember { mutableStateOf(false) }
    var showEq by remember { mutableStateOf(false) }
    var showSleepTimer by remember { mutableStateOf(false) }
    var showDrivingMode by remember { mutableStateOf(false) }
    var showLyricPoster by remember { mutableStateOf(false) }
    var showPomodoro by remember { mutableStateOf(false) }
    var showBookmarks by remember { mutableStateOf(false) }
    var showInspector by remember { mutableStateOf(false) }
    var showCustomLrcEditor by remember { mutableStateOf(false) }
    var customLrcInput by remember(track.stableKey) { mutableStateOf(currentLyricOverride?.customLrc.orEmpty()) }
    val lyricListState = rememberLazyListState()

    val smoothPositionSec = rememberSmoothPositionSec(state.positionMs, state.isPlaying && !isDragging)
    val activeIdx = doc?.activeLineIndex(smoothPositionSec)
    LaunchedEffect(activeIdx, lyricsExpanded) {
        if (activeIdx != null && activeIdx >= 0) {
            lyricListState.animateScrollToItem((activeIdx - 2).coerceAtLeast(0))
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false
        )
    ) {
        val dialogView = LocalView.current
        DisposableEffect(dialogView, lyricsExpanded, showDrivingMode) {
            val keepAwake = lyricsExpanded || showDrivingMode
            dialogView.keepScreenOn = keepAwake
            onDispose { dialogView.keepScreenOn = false }
        }
        CompositionLocalProvider(LocalHazeState provides playerHazeState) {
            Box(Modifier.fillMaxSize()) {
                PastelMeshBackground(
                    modifier = Modifier
                        .fillMaxSize()
                        .hazeSource(playerHazeState)
                ) {
                    if (artworkPalette != null) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(
                                    Brush.verticalGradient(
                                        listOf(
                                            artworkPalette.vibrant.copy(alpha = if (colors.isDark) 0.30f else 0.16f),
                                            artworkPalette.muted.copy(alpha = if (colors.isDark) 0.18f else 0.10f),
                                            Color.Transparent
                                        )
                                    )
                                )
                        )
                    }
                }

                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .statusBarsPadding()
                        .navigationBarsPadding()
                        .padding(horizontal = 24.dp, vertical = 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    // Top bar
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Default.KeyboardArrowDown, contentDescription = "收起播放器", tint = colors.textPrimary)
                        }
                        Spacer(Modifier.weight(1f))
                        state.activeQuality?.let { quality ->
                            val qualityLabel = buildString {
                                append(quality.displayName)
                                if (!state.qualityDetail.isNullOrBlank()) {
                                    append(" · ")
                                    append(state.qualityDetail)
                                } else if (state.qualityVerified) {
                                    append(" ✓")
                                }
                            }
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(50))
                                    .background(dynamicAccent.copy(alpha = 0.16f))
                                    .padding(horizontal = 10.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    text = qualityLabel,
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = dynamicAccent
                                )
                            }
                        }
                        Spacer(Modifier.weight(1f))
                        IconButton(onClick = onEnterLyricsPiP) {
                            Icon(Icons.Default.PictureInPictureAlt, contentDescription = "悬浮小窗歌词", tint = colors.textSecondary)
                        }
                        IconButton(onClick = { showDrivingMode = true }) {
                            Icon(Icons.Default.DirectionsCar, contentDescription = "驾驶模式", tint = colors.textSecondary)
                        }
                    }

                    if (!lyricsExpanded) {
                        Spacer(Modifier.height(4.dp))
                        PlayerVisualStage(
                            mode = stageMode,
                            artworkUrl = track.artworkUrl,
                            isPlaying = state.isPlaying,
                            positionMs = state.positionMs,
                            accentColor = dynamicAccent,
                            secondaryColor = dynamicSecondary,
                            modifier = Modifier.clickable {
                                val all = VisualStageMode.entries
                                stageMode = all[(all.indexOf(stageMode) + 1) % all.size]
                            }
                        )
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier.padding(top = 6.dp, bottom = 10.dp)
                        ) {
                            VisualStageMode.entries.forEach { mode ->
                                val selected = stageMode == mode
                                Text(
                                    text = mode.label,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = if (selected) colors.accentInkForeground else colors.textSecondary,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(if (selected) colors.accentInk else colors.surfacePill)
                                        .clickable { stageMode = mode }
                                        .padding(horizontal = 10.dp, vertical = 4.dp)
                                )
                            }
                        }
                    } else {
                        Spacer(Modifier.height(6.dp))
                    }

                    // Track title, artist jump & quick actions
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = track.title,
                                style = MaterialTheme.typography.headlineSmall,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = "${track.artist} ›",
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.clickable { onOpenArtistDetail(track.artist) }
                            )
                        }
                        IconButton(onClick = { showInspector = true }) {
                            Icon(Icons.Default.Edit, contentDescription = "编辑标签", tint = colors.textSecondary)
                        }
                        IconButton(onClick = onDownloadCurrent) {
                            Icon(
                                Icons.Default.Download,
                                contentDescription = "离线缓存",
                                tint = if (isCached) Color(0xFF10B981) else colors.textSecondary
                            )
                        }
                        IconButton(onClick = onToggleFav) {
                            Icon(
                                imageVector = if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                                contentDescription = "收藏",
                                tint = if (isFavorite) Color(0xFFEC4899) else colors.textSecondary
                            )
                        }
                    }

                    // Lyric offset, karaoke, re-match & pronunciation micro-bar when lyrics expanded
                    if (lyricsExpanded) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 6.dp, bottom = 4.dp),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            val offsetSec = currentLyricOverride?.offsetSec ?: 0.0
                            Text(
                                text = "-0.5s",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable { scope.launch { lyricOverrideStore.setOffset(track.stableKey, offsetSec - 0.5) } }
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                            Text(
                                text = "%+.1fs".format(offsetSec),
                                style = MaterialTheme.typography.labelSmall,
                                color = dynamicAccent,
                                fontWeight = FontWeight.Bold
                            )
                            Text(
                                text = "+0.5s",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable { scope.launch { lyricOverrideStore.setOffset(track.stableKey, offsetSec + 0.5) } }
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                            Spacer(Modifier.weight(1f))
                            Text(
                                text = when {
                                    !karaokeEnabled -> "逐字关"
                                    doc?.hasWordTiming == true -> "逐字·精"
                                    else -> "逐字开"
                                },
                                style = MaterialTheme.typography.labelSmall,
                                color = if (karaokeEnabled) dynamicAccent else colors.textSecondary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable { karaokeEnabled = !karaokeEnabled }
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                            Text(
                                text = if (showPronunciation) "注音" else "无注音",
                                style = MaterialTheme.typography.labelSmall,
                                color = if (showPronunciation) dynamicAccent else colors.textSecondary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable { showPronunciation = !showPronunciation }
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                            Text(
                                text = "重搜",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable(onClick = onRefreshLyrics)
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                            Text(
                                text = "编辑",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.surfacePill)
                                    .clickable { showCustomLrcEditor = true }
                                    .padding(horizontal = 8.dp, vertical = 5.dp)
                            )
                        }
                    }

                    Spacer(Modifier.height(6.dp))

                    // Synced bilingual + karaoke word-by-word + pronunciation lyrics pane
                    if (doc != null && doc.lines.isNotEmpty()) {
                        LazyColumn(
                            state = lyricListState,
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxWidth(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            itemsIndexed(doc.lines, key = { idx, _ -> "lrc:$idx" }) { idx, line ->
                                val isActive = idx == activeIdx
                                val romaji = remember(line.text, showPronunciation) {
                                    if (showPronunciation) LyricPronunciationEngine.romanize(line.text) else null
                                }
                                val itemAlignment = when (line.alignment) {
                                    LyricAlignment.START -> Alignment.Start
                                    LyricAlignment.END -> Alignment.End
                                    LyricAlignment.CENTER -> Alignment.CenterHorizontally
                                }
                                val itemTextAlign = when (line.alignment) {
                                    LyricAlignment.START -> TextAlign.Start
                                    LyricAlignment.END -> TextAlign.End
                                    LyricAlignment.CENTER -> TextAlign.Center
                                }
                                Column(
                                    horizontalAlignment = itemAlignment,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .clickable {
                                            if (doc.isSynced) onSeek((line.timeSec * 1000).toLong())
                                        }
                                        .padding(vertical = 4.dp, horizontal = 8.dp)
                                ) {
                                    if (isActive && karaokeEnabled && doc.isSynced) {
                                        KaraokeLyricText(
                                            line = line,
                                            nextLineTimeSec = doc.lines.getOrNull(idx + 1)?.timeSec,
                                            positionSec = smoothPositionSec,
                                            activeColor = dynamicAccent,
                                            inactiveColor = colors.textSecondary.copy(alpha = 0.55f),
                                            style = MaterialTheme.typography.titleMedium,
                                            textAlign = itemTextAlign
                                        )
                                    } else {
                                        Text(
                                            text = line.text,
                                            textAlign = itemTextAlign,
                                            style = if (isActive) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyMedium,
                                            fontWeight = if (isActive) FontWeight.Bold else FontWeight.Normal,
                                            color = if (isActive) dynamicAccent else colors.textSecondary
                                        )
                                    }
                                    if (!romaji.isNullOrBlank()) {
                                        Text(
                                            text = romaji,
                                            textAlign = itemTextAlign,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = dynamicAccent.copy(alpha = if (isActive) 0.85f else 0.5f)
                                        )
                                    }
                                    if (!line.translation.isNullOrBlank()) {
                                        Text(
                                            text = line.translation,
                                            textAlign = itemTextAlign,
                                            style = MaterialTheme.typography.bodySmall,
                                            color = colors.textTertiary
                                        )
                                    }
                                }
                            }
                        }
                    } else {
                        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                            Text(
                                text = "暂无歌词（点击「展开歌词」可自定义导入 LRC）",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textTertiary
                            )
                        }
                    }

                    // Secondary Liquid Glass tool row
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceEvenly,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = { showEq = true }) {
                            Icon(
                                Icons.Default.Equalizer,
                                contentDescription = "均衡器",
                                tint = if (state.eqEnabled) dynamicAccent else colors.textSecondary
                            )
                        }
                        IconButton(onClick = { showSleepTimer = true }) {
                            Icon(
                                Icons.Default.Timer,
                                contentDescription = "定时关闭",
                                tint = if (state.sleepTimerRemainingSec != null) dynamicAccent else colors.textSecondary
                            )
                        }
                        IconButton(onClick = { showPomodoro = true }) {
                            Icon(Icons.Default.SelfImprovement, contentDescription = "番茄专注", tint = colors.textSecondary)
                        }
                        IconButton(onClick = { showBookmarks = true }) {
                            Icon(Icons.Default.Bookmark, contentDescription = "断点书签", tint = colors.textSecondary)
                        }
                        IconButton(
                            onClick = { if (doc != null && doc.lines.isNotEmpty()) showLyricPoster = true },
                            enabled = doc != null && doc.lines.isNotEmpty()
                        ) {
                            Icon(Icons.Default.Share, contentDescription = "歌词海报", tint = colors.textSecondary)
                        }
                        IconButton(onClick = { lyricsExpanded = !lyricsExpanded }) {
                            Icon(
                                Icons.Default.Lyrics,
                                contentDescription = "展开歌词",
                                tint = if (lyricsExpanded) dynamicAccent else colors.textSecondary
                            )
                        }
                    }

                    // Progress scrubber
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
                        valueRange = 0f..dur.toFloat(),
                        colors = SliderDefaults.colors(
                            thumbColor = dynamicAccent,
                            activeTrackColor = dynamicAccent
                        )
                    )
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(formatDurationMs(sliderValue.toLong()), style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                        Text(formatDurationMs(state.durationMs), style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                    }

                    Spacer(Modifier.height(8.dp))

                    // Unified Liquid Glass transport capsule
                    LiquidGlassCapsule(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 10.dp),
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
                                Icon(icon, contentDescription = "播放模式", tint = colors.textSecondary)
                            }
                            IconButton(onClick = onPrev) {
                                Icon(Icons.Default.SkipPrevious, contentDescription = "上一首", tint = colors.textPrimary, modifier = Modifier.size(32.dp))
                            }
                            Box(
                                modifier = Modifier
                                    .size(58.dp)
                                    .clip(CircleShape)
                                    .background(colors.accentInk)
                                    .clickable(onClick = onTogglePlay),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(
                                    imageVector = if (state.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                                    contentDescription = "播放/暂停",
                                    tint = colors.accentInkForeground,
                                    modifier = Modifier.size(32.dp)
                                )
                            }
                            IconButton(onClick = onNext) {
                                Icon(Icons.Default.SkipNext, contentDescription = "下一首", tint = colors.textPrimary, modifier = Modifier.size(32.dp))
                            }
                            IconButton(onClick = { showQueue = true }) {
                                Icon(Icons.AutoMirrored.Filled.QueueMusic, contentDescription = "队列", tint = colors.textSecondary)
                            }
                        }
                    }

                    Spacer(Modifier.height(6.dp))
                }
            }
        }
    }

    if (showQueue) {
        QueueSheetDialog(
            queue = state.queue,
            currentIndex = state.currentIndex,
            onSelectIndex = { idx ->
                onSelectQueueIndex(idx)
                showQueue = false
            },
            onRemoveIndex = onRemoveQueueIndex,
            onDismiss = { showQueue = false }
        )
    }
    if (showEq) {
        EqualizerSheetDialog(
            state = state,
            onToggleEq = onToggleEq,
            onSelectPreset = onSelectEqPreset,
            onBandChange = onEqBandChange,
            onDismiss = { showEq = false }
        )
    }
    if (showSleepTimer) {
        SleepTimerSheetDialog(
            remainingSec = state.sleepTimerRemainingSec,
            onSelectMinutes = onSetSleepTimer,
            onDismiss = { showSleepTimer = false }
        )
    }
    if (showDrivingMode) {
        DrivingModeDialog(
            state = state,
            onTogglePlay = onTogglePlay,
            onPrev = onPrev,
            onNext = onNext,
            onDismiss = { showDrivingMode = false }
        )
    }
    if (showLyricPoster && doc != null) {
        LyricSharePosterDialog(
            track = track,
            lines = doc.lines,
            onDismiss = { showLyricPoster = false }
        )
    }
    if (showPomodoro) {
        FocusPomodoroDialog(
            isMusicPlaying = state.isPlaying,
            onToggleMusic = onTogglePlay,
            onDismiss = { showPomodoro = false }
        )
    }
    if (showBookmarks) {
        BookmarksSheetDialog(
            currentTrack = track,
            currentPositionMs = state.positionMs,
            bookmarkStore = bookmarkStore,
            onJumpToMs = onSeek,
            onDismiss = { showBookmarks = false }
        )
    }
    if (showInspector) {
        TrackInspectorDialog(
            track = rawTrack,
            overrideStore = metadataOverrideStore,
            onSaved = onNotify,
            onDismiss = { showInspector = false }
        )
    }
    if (showCustomLrcEditor) {
        AlertDialog(
            onDismissRequest = { showCustomLrcEditor = false },
            title = { Text("自定义 LRC 歌词覆盖") },
            text = {
                OutlinedTextField(
                    value = customLrcInput,
                    onValueChange = { customLrcInput = it },
                    minLines = 5,
                    maxLines = 9,
                    placeholder = { Text("[00:12.00]粘贴自定义 LRC 歌词...") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showCustomLrcEditor = false
                        scope.launch {
                            lyricOverrideStore.setCustomLrc(track.stableKey, customLrcInput)
                            onNotify("已更新当前曲目歌词")
                        }
                    }
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { showCustomLrcEditor = false }) { Text("取消") }
            }
        )
    }
}

private fun formatDurationMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return "%d:%02d".format(totalSec / 60, totalSec % 60)
}
