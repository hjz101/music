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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors

private data class PlatformHubTile(
    val code: String,
    val title: String,
    val subtitle: String,
    val startColor: Color,
    val endColor: Color
)

private val PlatformTiles = listOf(
    PlatformHubTile("tx", "QQ 音乐", "流行热歌 · 品质榜单", Color(0xFF34D399), Color(0xFF10B981)),
    PlatformHubTile("wy", "网易云音乐", "独立原创 · 私人雷达", Color(0xFFFB7185), Color(0xFFE11D48)),
    PlatformHubTile("kg", "酷狗音乐", "飙升新歌 · 全民热播", Color(0xFF60A5FA), Color(0xFF2563EB)),
    PlatformHubTile("kw", "酷我音乐", "无损金曲 · 车载精选", Color(0xFFFBBF24), Color(0xFFD97706)),
    PlatformHubTile("mg", "咪咕音乐", "母带现场 · 经典曲库", Color(0xFFF472B6), Color(0xFFDB2777)),
    PlatformHubTile("qs", "汽水音乐", "氛围电台 · 抖韵热歌", Color(0xFF2DD4BF), Color(0xFF0D9488))
)

@Composable
fun SourcesHubScreen(
    plugins: List<InstalledPlugin>,
    catalogService: CatalogService,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenSettings: () -> Unit
) {
    val colors = LocalXinranColors.current
    var activeTile by remember { mutableStateOf<PlatformHubTile?>(null) }

    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 14.dp,
            bottom = bottomPadding
        ),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item(span = { GridItemSpan(2) }) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "SOURCES HUB",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = "音源",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                        .clickable(onClick = onOpenSettings)
                        .padding(horizontal = 14.dp, vertical = 8.dp)
                ) {
                    Text(
                        text = "管理插件（${plugins.size}）",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textPrimary
                    )
                }
            }
        }

        items(PlatformTiles, key = { it.code }) { tile ->
            val matchedPlugins = plugins.count { plugin ->
                plugin.supportedPlatforms.any { PlatformCode.normalize(it) == tile.code }
            }
            val shape = RoundedCornerShape(24.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(132.dp)
                    .clip(shape)
                    .background(Brush.linearGradient(listOf(tile.startColor, tile.endColor)))
                    .border(1.dp, Color.White.copy(alpha = 0.35f), shape)
                    .clickable { activeTile = tile }
                    .padding(16.dp)
            ) {
                Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.SpaceBetween
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = tile.code.uppercase(),
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.ExtraBold,
                            color = Color.White.copy(alpha = 0.85f)
                        )
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(Color.White.copy(alpha = 0.22f))
                                .padding(horizontal = 8.dp, vertical = 3.dp)
                        ) {
                            Text(
                                text = if (matchedPlugins > 0) "$matchedPlugins 个插件" else "点击进入",
                                style = MaterialTheme.typography.labelSmall,
                                color = Color.White
                            )
                        }
                    }

                    Column {
                        Text(
                            text = tile.title,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = Color.White
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = tile.subtitle,
                            style = MaterialTheme.typography.labelSmall,
                            color = Color.White.copy(alpha = 0.88f)
                        )
                    }
                }
            }
        }
    }

    activeTile?.let { tile ->
        PlatformPortalDialog(
            platformCode = tile.code,
            platformTitle = tile.title,
            accentStart = tile.startColor,
            accentEnd = tile.endColor,
            catalogService = catalogService,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onDismiss = { activeTile = null }
        )
    }
}
