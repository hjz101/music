package com.hjz101.music.ui.extras

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DashboardCustomize
import androidx.compose.material.icons.filled.Explore
import androidx.compose.material.icons.filled.Hub
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Fine-grained UI Layout Customization Sheet with live miniature preview,
 * aligned with iOS `UILayoutCustomizationSheet`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UiLayoutCustomizationSheet(
    store: UiLayoutCustomizationStore,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val prefs by store.preferences.collectAsState()

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Icon(Icons.Default.DashboardCustomize, contentDescription = null, tint = colors.accentPrimary)
                    Column {
                        Text(
                            text = "界面与首页布局定制",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "实时预览封面圆角、迷你播放器形态、密度与发现页模块",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            // Live miniature preview
            LayoutLivePreviewCard(prefs = prefs)

            // Quick presets
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                OutlinedButton(
                    onClick = { scope.launch { store.applyMinimalistPreset() } },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp)
                ) {
                    Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("一键精简模式")
                }
                OutlinedButton(
                    onClick = { scope.launch { store.resetDefaults() } },
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp)
                ) {
                    Icon(Icons.Default.RestartAlt, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("恢复默认")
                }
            }

            // Default startup tab (0..3)
            SectionCard(title = "默认启动页面") {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    UiLayoutPreferences.TAB_LABELS.forEachIndexed { idx, label ->
                        FilterChip(
                            selected = prefs.defaultStartupTab == idx,
                            onClick = { scope.launch { store.setDefaultStartupTab(idx) } },
                            label = { Text(label) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }
            }

            // Density & Mini-player style
            SectionCard(title = "排布密度与迷你播放器") {
                Text("列表与卡片密度", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    LayoutDensity.entries.forEach { density ->
                        FilterChip(
                            selected = prefs.density == density,
                            onClick = { scope.launch { store.setDensity(density) } },
                            label = { Text(density.displayName) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }

                Spacer(Modifier.height(4.dp))
                Text("迷你播放器形态", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    MiniPlayerStyle.entries.forEach { style ->
                        FilterChip(
                            selected = prefs.miniPlayerStyle == style,
                            onClick = { scope.launch { store.setMiniPlayerStyle(style) } },
                            label = { Text(style.displayName) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }

                Spacer(Modifier.height(4.dp))
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "封面圆角半径",
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "${prefs.artworkCornerRadiusDp} dp",
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary
                    )
                }
                Slider(
                    value = prefs.artworkCornerRadiusDp.toFloat(),
                    onValueChange = { v ->
                        scope.launch { store.setArtworkCornerRadiusDp(v.roundToInt()) }
                    },
                    valueRange = UiLayoutPreferences.MIN_ARTWORK_CORNER_DP.toFloat()..UiLayoutPreferences.MAX_ARTWORK_CORNER_DP.toFloat(),
                    steps = 19
                )

                ToggleRow(
                    title = "显示底部导航文字标签",
                    subtitle = "关闭后仅保留极简图标",
                    checked = prefs.showTabBarLabels,
                    onCheckedChange = { checked -> scope.launch { store.setShowTabBarLabels(checked) } }
                )
            }

            // Discover sections visibility
            SectionCard(title = "发现页模块显隐") {
                val sections = prefs.discoverSections
                ToggleRow(
                    title = "精选双榜单卡片（飙升榜 / 新歌榜）",
                    checked = sections.showHeroCharts,
                    onCheckedChange = { checked ->
                        scope.launch { store.setDiscoverSections { it.copy(showHeroCharts = checked) } }
                    }
                )
                HorizontalDivider(color = colors.borderHairline)
                ToggleRow(
                    title = "快捷分类胶囊栏",
                    checked = sections.showQuickCapsules,
                    onCheckedChange = { checked ->
                        scope.launch { store.setDiscoverSections { it.copy(showQuickCapsules = checked) } }
                    }
                )
                HorizontalDivider(color = colors.borderHairline)
                ToggleRow(
                    title = "每日 30 首与私人漫游",
                    checked = sections.showDaily30AndFm,
                    onCheckedChange = { checked ->
                        scope.launch { store.setDiscoverSections { it.copy(showDaily30AndFm = checked) } }
                    }
                )
                HorizontalDivider(color = colors.borderHairline)
                ToggleRow(
                    title = "今天，听点新鲜的",
                    checked = sections.showFreshToday,
                    onCheckedChange = { checked ->
                        scope.launch { store.setDiscoverSections { it.copy(showFreshToday = checked) } }
                    }
                )
                HorizontalDivider(color = colors.borderHairline)
                ToggleRow(
                    title = "发现歌单精选",
                    checked = sections.showPlaylists,
                    onCheckedChange = { checked ->
                        scope.launch { store.setDiscoverSections { it.copy(showPlaylists = checked) } }
                    }
                )
            }

            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun LayoutLivePreviewCard(prefs: UiLayoutPreferences) {
    val colors = LocalXinranColors.current
    val spacing = if (prefs.density == LayoutDensity.COMPACT) 5.dp else 9.dp
    val corner = (prefs.artworkCornerRadiusDp / 2).coerceIn(6, 16).dp
    val tabIcons = listOf(Icons.Default.Explore, Icons.Default.Tune, Icons.Default.Hub, Icons.Default.LibraryMusic)

    Surface(
        color = colors.surfaceGlass,
        shape = RoundedCornerShape(20.dp),
        modifier = Modifier
            .fillMaxWidth()
            .border(0.85.dp, colors.borderHairline, RoundedCornerShape(20.dp))
    ) {
        Column(
            modifier = Modifier.padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(spacing)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "实时布局预览",
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.accentPrimary
                )
                Text(
                    text = "${prefs.density.displayName} · ${prefs.artworkCornerRadiusDp}dp",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textTertiary
                )
            }

            // Mock discover artwork tiles
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(spacing)
            ) {
                if (prefs.discoverSections.showHeroCharts) {
                    PreviewModuleTile("双榜单", corner, Modifier.weight(1f))
                }
                if (prefs.discoverSections.showDaily30AndFm) {
                    PreviewModuleTile("每日30首", corner, Modifier.weight(1f))
                }
                if (prefs.discoverSections.showPlaylists) {
                    PreviewModuleTile("发现歌单", corner, Modifier.weight(1f))
                }
            }

            if (prefs.discoverSections.showQuickCapsules) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf("华语", "欧美", "轻音乐").forEach { tag ->
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.surfacePill)
                                .padding(horizontal = 8.dp, vertical = 3.dp)
                        ) {
                            Text(tag, fontSize = 10.sp, color = colors.textSecondary)
                        }
                    }
                }
            }

            // Mini-player live preview
            val isCapsule = prefs.miniPlayerStyle == MiniPlayerStyle.FLOATING_CAPSULE
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = if (isCapsule) 10.dp else 0.dp)
                    .clip(if (isCapsule) CircleShape else RoundedCornerShape(8.dp))
                    .background(colors.accentPrimary.copy(alpha = 0.16f))
                    .border(
                        0.75.dp,
                        colors.accentPrimary.copy(alpha = 0.35f),
                        if (isCapsule) CircleShape else RoundedCornerShape(8.dp)
                    )
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(22.dp)
                        .clip(RoundedCornerShape((prefs.artworkCornerRadiusDp / 3).coerceIn(4, 11).dp))
                        .background(colors.accentPrimary),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Default.MusicNote,
                        contentDescription = null,
                        tint = colors.accentInkForeground,
                        modifier = Modifier.size(13.dp)
                    )
                }
                Spacer(Modifier.width(8.dp))
                Text(
                    text = if (isCapsule) "悬浮胶囊播放器" else "底部贴边播放器",
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary,
                    modifier = Modifier.weight(1f)
                )
                Icon(Icons.Default.PlayArrow, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(16.dp))
            }

            // Bottom tab bar preview
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(colors.surfacePill)
                    .padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.CenterVertically
            ) {
                UiLayoutPreferences.TAB_LABELS.forEachIndexed { idx, label ->
                    val active = idx == prefs.defaultStartupTab
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(
                            imageVector = tabIcons[idx],
                            contentDescription = null,
                            tint = if (active) colors.accentPrimary else colors.textTertiary,
                            modifier = Modifier.size(16.dp)
                        )
                        if (prefs.showTabBarLabels) {
                            Text(
                                text = label,
                                fontSize = 9.sp,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                                color = if (active) colors.accentPrimary else colors.textTertiary
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PreviewModuleTile(
    label: String,
    corner: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = modifier
            .height(42.dp)
            .clip(RoundedCornerShape(corner))
            .background(
                Brush.linearGradient(
                    listOf(
                        colors.accentPrimary.copy(alpha = 0.24f),
                        colors.accentSecondary.copy(alpha = 0.20f)
                    )
                )
            ),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = label,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            color = colors.textPrimary
        )
    }
}

@Composable
private fun SectionCard(
    title: String,
    content: @Composable () -> Unit
) {
    val colors = LocalXinranColors.current
    Surface(
        color = colors.surfaceGlass,
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier
            .fillMaxWidth()
            .border(0.75.dp, colors.borderHairline, RoundedCornerShape(16.dp))
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
            content()
        }
    }
}

@Composable
private fun ToggleRow(
    title: String,
    subtitle: String? = null,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.textPrimary
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textTertiary
                )
            }
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}
