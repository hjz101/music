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
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.PlayMode
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.components.LocalHazeState
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource

@Composable
fun NowPlayingSheet(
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
    val colors = LocalXinranColors.current
    val playerHazeState = remember { HazeState() }

    var isDragging by remember(track.stableKey) { mutableStateOf(false) }
    var dragPositionMs by remember(track.stableKey) { mutableFloatStateOf(0f) }
    var lyricsExpanded by remember { mutableStateOf(false) }
    val lyricListState = rememberLazyListState()

    val doc = state.lyrics
    val activeIdx = doc?.activeLineIndex(state.positionMs / 1000.0)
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
        CompositionLocalProvider(LocalHazeState provides playerHazeState) {
            Box(Modifier.fillMaxSize()) {
                PastelMeshBackground(
                    modifier = Modifier
                        .fillMaxSize()
                        .hazeSource(playerHazeState)
                ) {}

                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .statusBarsPadding()
                        .navigationBarsPadding()
                        .padding(horizontal = 24.dp, vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    // Top bar
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = onDismiss) {
                            Icon(
                                Icons.Default.KeyboardArrowDown,
                                contentDescription = "收起播放器",
                                tint = colors.textPrimary
                            )
                        }
                        Spacer(Modifier.weight(1f))
                        state.activeQuality?.let { quality ->
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(50))
                                    .background(colors.accentPrimary.copy(alpha = 0.14f))
                                    .padding(horizontal = 10.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    text = quality.displayName,
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.accentPrimary
                                )
                            }
                        }
                        Spacer(Modifier.weight(1f))
                        IconButton(onClick = { lyricsExpanded = !lyricsExpanded }) {
                            Icon(
                                Icons.Default.Lyrics,
                                contentDescription = "切换歌词视图",
                                tint = if (lyricsExpanded) colors.accentPrimary else colors.textSecondary
                            )
                        }
                    }

                    if (!lyricsExpanded) {
                        Spacer(Modifier.height(14.dp))
                        ArtworkBox(
                            url = track.artworkUrl,
                            sizeDp = 248,
                            cornerRadiusDp = 28
                        )
                        Spacer(Modifier.height(22.dp))
                    } else {
                        Spacer(Modifier.height(8.dp))
                    }

                    // Track title & favorite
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
                                text = track.artist,
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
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

                    Spacer(Modifier.height(12.dp))

                    // Synced bilingual lyrics pane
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
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .clickable {
                                            if (doc.isSynced) onSeek((line.timeSec * 1000).toLong())
                                        }
                                        .padding(vertical = 4.dp, horizontal = 8.dp)
                                ) {
                                    Text(
                                        text = line.text,
                                        textAlign = TextAlign.Center,
                                        style = if (isActive) {
                                            MaterialTheme.typography.titleMedium
                                        } else {
                                            MaterialTheme.typography.bodyMedium
                                        },
                                        fontWeight = if (isActive) FontWeight.Bold else FontWeight.Normal,
                                        color = if (isActive) colors.accentPrimary else colors.textSecondary
                                    )
                                    if (!line.translation.isNullOrBlank()) {
                                        Text(
                                            text = line.translation,
                                            textAlign = TextAlign.Center,
                                            style = MaterialTheme.typography.bodySmall,
                                            color = colors.textTertiary
                                        )
                                    }
                                }
                            }
                        }
                    } else {
                        Box(
                            modifier = Modifier.weight(1f),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = "暂无歌词",
                                style = MaterialTheme.typography.bodyMedium,
                                color = colors.textTertiary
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
                            thumbColor = colors.accentPrimary,
                            activeTrackColor = colors.accentPrimary
                        )
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Text(
                            text = formatDurationMs(sliderValue.toLong()),
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                        Text(
                            text = formatDurationMs(state.durationMs),
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }

                    Spacer(Modifier.height(14.dp))

                    // Unified Liquid Glass transport capsule matching iOS NowPlayingView
                    LiquidGlassCapsule(
                        modifier = Modifier.fillMaxWidth()
                    ) {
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
                                Icon(
                                    Icons.Default.SkipPrevious,
                                    contentDescription = "上一首",
                                    tint = colors.textPrimary,
                                    modifier = Modifier.size(32.dp)
                                )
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
                                Icon(
                                    Icons.Default.SkipNext,
                                    contentDescription = "下一首",
                                    tint = colors.textPrimary,
                                    modifier = Modifier.size(32.dp)
                                )
                            }
                            IconButton(onClick = { lyricsExpanded = !lyricsExpanded }) {
                                Icon(
                                    Icons.Default.Lyrics,
                                    contentDescription = "歌词",
                                    tint = if (lyricsExpanded) colors.accentPrimary else colors.textSecondary
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(6.dp))
                }
            }
        }
    }
}

private fun formatDurationMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return "%d:%02d".format(totalSec / 60, totalSec % 60)
}
