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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.FormatListNumbered
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.LocalXinranColors

enum class DiscoverMode(val title: String, val subtitle: String, val icon: ImageVector) {
    UNIVERSE("音乐星图", "2.5D 自由拖拽星图画布", Icons.Default.AutoAwesome),
    MOOD_COMPASS("心境罗盘", "2D 情绪象限雷达漫游", Icons.Default.Explore),
    CLASSIC("经典榜单", "六大平台官方榜单与推荐", Icons.Default.FormatListNumbered)
}

@Composable
fun DiscoverScreen(
    bottomPadding: Dp,
    onJumpToSearch: () -> Unit,
    onJumpToSources: () -> Unit
) {
    val colors = LocalXinranColors.current
    var mode by remember { mutableStateOf(DiscoverMode.UNIVERSE) }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 18.dp,
            end = 18.dp,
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

        // Mode switcher pills matching iOS DiscoverViewMode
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
                            .background(
                                if (selected) colors.accentInk else colors.surfacePill
                            )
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

        // Active mode hero preview card
        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 26.dp,
                strong = true,
                enableAgsl = true
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(
                            Brush.linearGradient(
                                listOf(
                                    colors.accentPrimary.copy(alpha = 0.14f),
                                    colors.accentSecondary.copy(alpha = 0.10f)
                                )
                            )
                        )
                        .padding(22.dp)
                ) {
                    Icon(
                        imageVector = mode.icon,
                        contentDescription = null,
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(30.dp)
                    )
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = mode.title,
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = when (mode) {
                            DiscoverMode.UNIVERSE -> "2.5D 音乐星图画布将在接入六大平台官方曲库（阶段二）后点亮真实封面与自由拖拽交互。"
                            DiscoverMode.MOOD_COMPASS -> "心境漫游罗盘将用 Compose Canvas 还原明朗 / 深夜 / 舒缓 / 律动四象限与触感游标。"
                            DiscoverMode.CLASSIC -> "经典榜单将直连酷狗、QQ、网易云、酷我、咪咕、汽水公开榜单，并自动支持插件回退。"
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.textSecondary
                    )
                }
            }
        }

        item {
            LiquidGlassCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onJumpToSources),
                cornerRadius = 22.dp
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(18.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "前往音源中心",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = "浏览六大平台入口与已安装音源插件状态",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    Text(
                        text = "进入 →",
                        style = MaterialTheme.typography.labelLarge,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }
        }
    }
}
