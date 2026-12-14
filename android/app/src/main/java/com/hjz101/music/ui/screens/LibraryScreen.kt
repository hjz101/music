package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.QueueMusic
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.theme.LocalXinranColors

@Composable
fun LibraryScreen(
    favorites: List<Track>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit
) {
    val colors = LocalXinranColors.current

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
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
                    text = "曲库",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
            }
            if (favorites.isNotEmpty()) {
                Button(
                    onClick = { onPlayTracks(favorites, 0) },
                    shape = RoundedCornerShape(50),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.accentInk,
                        contentColor = colors.accentInkForeground
                    ),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)
                ) {
                    Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                    Text("全部播放", style = MaterialTheme.typography.labelLarge)
                }
            }
        }

        // Quick collection tiles matching iOS LibraryView categories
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
                modifier = Modifier.weight(1f)
            )
            LibraryQuickTile(
                title = "听歌日记",
                subtitle = "阶段二接入",
                icon = Icons.Default.History,
                gradient = listOf(Color(0xFF818CF8), Color(0xFF6366F1)),
                modifier = Modifier.weight(1f)
            )
            LibraryQuickTile(
                title = "黑胶箱",
                subtitle = "阶段四解锁",
                icon = Icons.Default.Album,
                gradient = listOf(Color(0xFF34D399), Color(0xFF0D9488)),
                modifier = Modifier.weight(1f)
            )
        }

        Spacer(Modifier.height(14.dp))

        if (favorites.isEmpty()) {
            EmptyStateCard(
                title = "曲库还是空的",
                subtitle = "先到「设置」导入 .js 音源插件，再去「搜索」收藏喜欢的歌曲",
                modifier = Modifier.padding(bottom = bottomPadding)
            )
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(
                    start = 16.dp,
                    end = 16.dp,
                    top = 4.dp,
                    bottom = bottomPadding
                ),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp)
                    ) {
                        Icon(
                            Icons.Default.QueueMusic,
                            contentDescription = null,
                            tint = colors.textSecondary,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(Modifier.size(6.dp))
                        Text(
                            text = "我喜欢的音乐（${favorites.size}）",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textSecondary
                        )
                    }
                }
                itemsIndexed(favorites, key = { idx, t -> "fav:${t.stableKey}:$idx" }) { idx, track ->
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
    }
}

@Composable
private fun LibraryQuickTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    gradient: List<Color>,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, colors.borderHairline, shape)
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
