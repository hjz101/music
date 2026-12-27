package com.hjz101.music.ui.library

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
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground

/**
 * Artist profile header + searchable All-Tracks dialog with Play All, Shuffle,
 * and Favorite Artist / per-track favorite actions.
 */
@Composable
fun ArtistAllTracksDialog(
    artistName: String,
    tracks: List<Track>,
    favoriteTrackKeys: Set<String>,
    currentTrackKey: String?,
    isArtistFavorited: Boolean = false,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleTrackFavorite: (Track) -> Unit,
    onToggleArtistFavorite: (() -> Unit)? = null,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var searchQuery by remember { mutableStateOf("") }

    val distinctAlbums = remember(tracks) {
        tracks.mapNotNull { it.album?.trim()?.takeIf(String::isNotEmpty) }.distinct().size
    }
    val totalMinutes = remember(tracks) {
        (tracks.sumOf { it.durationSec ?: 0.0 } / 60.0).toInt()
    }
    val heroArtwork = remember(tracks) {
        tracks.firstOrNull { !it.artworkUrl.isNullOrBlank() }?.artworkUrl
    }
    val filteredTracks = remember(tracks, searchQuery) {
        val q = searchQuery.trim().lowercase()
        if (q.isEmpty()) tracks
        else tracks.filter {
            it.title.lowercase().contains(q) || (it.album?.lowercase()?.contains(q) == true)
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        PastelMeshBackground(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                // Top close bar
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "歌手全部曲目",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                            .border(0.8.dp, colors.borderHairline, CircleShape)
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                // Artist Hero Profile Header
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp)
                        .clip(RoundedCornerShape(26.dp))
                        .background(
                            Brush.linearGradient(
                                listOf(
                                    colors.accentPrimary.copy(alpha = if (colors.isDark) 0.24f else 0.14f),
                                    colors.surfaceGlassStrong
                                )
                            )
                        )
                        .border(1.dp, colors.borderHairline, RoundedCornerShape(26.dp))
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(72.dp)
                                .clip(CircleShape)
                                .background(
                                    Brush.linearGradient(
                                        listOf(colors.accentPrimary.copy(alpha = 0.35f), colors.accentSecondary.copy(alpha = 0.30f))
                                    )
                                )
                                .border(2.dp, Color.White.copy(alpha = 0.4f), CircleShape),
                            contentAlignment = Alignment.Center
                        ) {
                            if (!heroArtwork.isNullOrBlank()) {
                                AsyncImage(
                                    model = heroArtwork,
                                    contentDescription = artistName,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize()
                                )
                            } else {
                                Icon(Icons.Default.Person, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(36.dp))
                            }
                        }
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = artistName.ifBlank { "未知歌手" },
                                style = MaterialTheme.typography.headlineSmall,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = buildString {
                                    append("${tracks.size} 首歌曲")
                                    if (distinctAlbums > 0) append(" · $distinctAlbums 张专辑")
                                    if (totalMinutes > 0) append(" · 约 $totalMinutes 分钟")
                                },
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary
                            )
                        }
                        if (onToggleArtistFavorite != null) {
                            IconButton(
                                onClick = onToggleArtistFavorite,
                                modifier = Modifier
                                    .size(40.dp)
                                    .clip(CircleShape)
                                    .background(
                                        if (isArtistFavorited) Color(0xFFEC4899).copy(alpha = 0.18f)
                                        else colors.surfacePill
                                    )
                            ) {
                                Icon(
                                    imageVector = if (isArtistFavorited) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                                    contentDescription = "收藏歌手",
                                    tint = if (isArtistFavorited) Color(0xFFEC4899) else colors.textSecondary
                                )
                            }
                        }
                    }

                    // Action pills: Play All + Shuffle
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Button(
                            onClick = {
                                if (filteredTracks.isNotEmpty()) {
                                    onPlayTracks(filteredTracks, 0)
                                }
                            },
                            enabled = filteredTracks.isNotEmpty(),
                            colors = ButtonDefaults.buttonColors(containerColor = colors.accentPrimary),
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("播放全部")
                        }
                        OutlinedButton(
                            onClick = {
                                if (filteredTracks.isNotEmpty()) {
                                    onPlayTracks(filteredTracks.shuffled(), 0)
                                }
                            },
                            enabled = filteredTracks.isNotEmpty(),
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("随机播放")
                        }
                    }
                }

                if (tracks.size > 6) {
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        placeholder = { Text("在 $artistName 的歌曲中筛选...") },
                        leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                        trailingIcon = {
                            if (searchQuery.isNotEmpty()) {
                                IconButton(onClick = { searchQuery = "" }) {
                                    Icon(Icons.Default.Close, contentDescription = "清空")
                                }
                            }
                        },
                        singleLine = true,
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                    )
                }

                Spacer(Modifier.height(10.dp))

                if (filteredTracks.isEmpty()) {
                    EmptyStateCard(
                        title = "暂无匹配曲目",
                        subtitle = if (searchQuery.isNotBlank()) "换个关键词试试" else "当前曲库暂无该歌手歌曲"
                    )
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, bottom = 28.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        itemsIndexed(filteredTracks, key = { idx, t -> "${t.stableKey}:$idx" }) { index, track ->
                            TrackRowCard(
                                track = track,
                                isFavorite = track.stableKey in favoriteTrackKeys,
                                isPlaying = track.stableKey == currentTrackKey,
                                onPlay = { onPlayTracks(filteredTracks, index) },
                                onToggleFav = { onToggleTrackFavorite(track) }
                            )
                        }
                    }
                }
            }
        }
    }
}
