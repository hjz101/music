package com.hjz101.music.ui.theme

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.FontDownload
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.drawscope.Stroke
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

private val SwatchHexPalette = listOf(
    "#6C7BFF", "#34D399", "#F43F5E", "#FB923C",
    "#06B6D4", "#8B5CF6", "#EC4899", "#F59E0B",
    "#38BDF8", "#10B981", "#EAB308", "#A855F7"
)

private val LyricActiveSwatches = listOf(
    "#FFFFFF", "#F8FAFC", "#818CF8", "#34D399",
    "#F472B6", "#FBBF24", "#38BDF8", "#FB7185"
)

private val LyricInactiveSwatches = listOf(
    "#94A3B8", "#CBD5E1", "#64748B", "#A5B4FC",
    "#6EE7B7", "#FDBA74", "#9CA3AF"
)

/**
 * Full-screen Skin & Theme Studio sheet with presets, live preview, hex color pickers,
 * glass/blur sliders, and cross-platform `XINRAN-THEME:` share code export/import.
 */
@Composable
fun CustomThemeStudioSheet(
    store: CustomThemeStore,
    onDismiss: () -> Unit,
    onNotify: (String) -> Unit = {}
) {
    val colors = LocalXinranColors.current
    val theme by store.themeConfig.collectAsState()
    val context = LocalContext.current
    val clipboard = remember(context) {
        context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
    }

    var showImportDialog by remember { mutableStateOf(false) }
    var importInput by remember { mutableStateOf("") }
    var statusText by remember { mutableStateOf<String?>(null) }

    val primaryColor = remember(theme.primaryHex) {
        CustomThemeConfig.parseHexColor(theme.primaryHex, colors.accentPrimary)
    }
    val secondaryColor = remember(theme.secondaryHex) {
        CustomThemeConfig.parseHexColor(theme.secondaryHex, colors.accentSecondary)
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
                SheetTopBar(
                    title = "皮肤与主题工坊",
                    subtitle = "自定义光晕配色与 XINRAN-THEME 分享码",
                    onDismiss = onDismiss
                )

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    // Live theme preview card
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(142.dp)
                                .clip(RoundedCornerShape(26.dp))
                                .background(
                                    Brush.linearGradient(
                                        listOf(
                                            primaryColor.copy(alpha = 0.82f),
                                            secondaryColor.copy(alpha = 0.72f)
                                        )
                                    )
                                )
                                .border(1.dp, Color.White.copy(alpha = 0.32f), RoundedCornerShape(26.dp)),
                            contentAlignment = Alignment.Center
                        ) {
                            Column(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(18.dp))
                                    .background(Color.Black.copy(alpha = (0.28f + theme.glassTintStrength.toFloat() * 0.45f).coerceIn(0.2f, 0.7f)))
                                    .border(0.8.dp, Color.White.copy(alpha = 0.25f), RoundedCornerShape(18.dp))
                                    .padding(horizontal = 20.dp, vertical = 12.dp),
                                horizontalAlignment = Alignment.CenterHorizontally
                            ) {
                                Text(
                                    text = theme.name.ifBlank { "我的专属主题" },
                                    style = MaterialTheme.typography.titleMedium,
                                    fontWeight = FontWeight.Bold,
                                    color = Color.White
                                )
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    text = "${theme.primaryHex} · ${theme.secondaryHex} · ${theme.layoutArchitecture.displayName}",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = Color.White.copy(alpha = 0.86f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }

                    // Enable toggle + name
                    item {
                        ThemeStudioSectionCard(tint = primaryColor) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = "启用自定义主题光晕",
                                        style = MaterialTheme.typography.titleSmall,
                                        fontWeight = FontWeight.Bold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        text = "覆盖默认氛围光晕并同步至播放页架构",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = theme.isEnabled,
                                    onCheckedChange = { store.updateTheme(theme.copy(isEnabled = it)) }
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            OutlinedTextField(
                                value = theme.name,
                                onValueChange = { store.updateTheme(theme.copy(name = it.take(32))) },
                                label = { Text("主题名称") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                    }

                    // Built-in presets carousel
                    item {
                        ThemeStudioSectionCard(tint = secondaryColor) {
                            Text(
                                text = "精选主题预设",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                BuiltInThemePresets.all.forEach { preset ->
                                    val selected = theme.isEnabled &&
                                        theme.primaryHex.equals(preset.primaryHex, ignoreCase = true) &&
                                        theme.secondaryHex.equals(preset.secondaryHex, ignoreCase = true)
                                    val pCol = CustomThemeConfig.parseHexColor(preset.primaryHex)
                                    val sCol = CustomThemeConfig.parseHexColor(preset.secondaryHex)
                                    Column(
                                        modifier = Modifier
                                            .width(126.dp)
                                            .clip(RoundedCornerShape(18.dp))
                                            .background(
                                                if (selected) pCol.copy(alpha = 0.22f)
                                                else colors.surfacePill
                                            )
                                            .border(
                                                width = if (selected) 1.5.dp else 0.8.dp,
                                                color = if (selected) pCol else colors.borderHairline,
                                                shape = RoundedCornerShape(18.dp)
                                            )
                                            .clickable {
                                                store.applyPreset(preset)
                                                statusText = "已应用「${preset.name}」预设"
                                            }
                                            .padding(12.dp)
                                    ) {
                                        Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                                            Box(
                                                Modifier
                                                    .size(22.dp)
                                                    .clip(CircleShape)
                                                    .background(pCol)
                                                    .border(1.5.dp, Color.White, CircleShape)
                                            )
                                            Box(
                                                Modifier
                                                    .size(22.dp)
                                                    .clip(CircleShape)
                                                    .background(sCol)
                                                    .border(1.5.dp, Color.White, CircleShape)
                                            )
                                        }
                                        Spacer(Modifier.height(8.dp))
                                        Text(
                                            text = preset.name,
                                            style = MaterialTheme.typography.labelLarge,
                                            fontWeight = FontWeight.Bold,
                                            color = colors.textPrimary,
                                            maxLines = 1
                                        )
                                        Text(
                                            text = preset.subtitle,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = colors.textSecondary,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // Primary & Secondary swatch pickers + sliders
                    item {
                        ThemeStudioSectionCard(tint = primaryColor) {
                            Text(
                                text = "主光晕色（Primary · ${theme.primaryHex}）",
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Spacer(Modifier.height(8.dp))
                            HexSwatchRow(
                                hexList = SwatchHexPalette,
                                selectedHex = theme.primaryHex,
                                onSelect = { hex ->
                                    store.updateTheme(theme.copy(isEnabled = true, primaryHex = hex))
                                }
                            )

                            Spacer(Modifier.height(14.dp))
                            Text(
                                text = "副光晕色（Secondary · ${theme.secondaryHex}）",
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Spacer(Modifier.height(8.dp))
                            HexSwatchRow(
                                hexList = SwatchHexPalette,
                                selectedHex = theme.secondaryHex,
                                onSelect = { hex ->
                                    store.updateTheme(theme.copy(isEnabled = true, secondaryHex = hex))
                                }
                            )

                            Spacer(Modifier.height(14.dp))
                            LabeledSlider(
                                label = "背景模糊半径",
                                valueLabel = "${theme.backgroundBlurRadius.toInt()} dp",
                                value = theme.backgroundBlurRadius.toFloat(),
                                range = 0f..60f,
                                accent = primaryColor,
                                onValueChange = {
                                    store.updateTheme(theme.copy(backgroundBlurRadius = it.toDouble()))
                                }
                            )
                            LabeledSlider(
                                label = "背景壁纸不透明度",
                                valueLabel = "${(theme.backgroundImageOpacity * 100).toInt()}%",
                                value = theme.backgroundImageOpacity.toFloat(),
                                range = 0.05f..0.85f,
                                accent = primaryColor,
                                onValueChange = {
                                    store.updateTheme(theme.copy(backgroundImageOpacity = it.toDouble()))
                                }
                            )
                            LabeledSlider(
                                label = "玻璃色晕浓度",
                                valueLabel = "${(theme.glassTintStrength * 100).toInt()}%",
                                value = theme.glassTintStrength.toFloat(),
                                range = 0f..0.60f,
                                accent = secondaryColor,
                                onValueChange = {
                                    store.updateTheme(theme.copy(glassTintStrength = it.toDouble()))
                                }
                            )
                        }
                    }

                    // XINRAN-THEME share code import / export
                    item {
                        ThemeStudioSectionCard(tint = colors.accentPrimary) {
                            Text(
                                text = "主题码分享与导入（兼容 iOS）",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = "使用 XINRAN-THEME: 编码一键与好友或 iOS 端同步配色与播放页形态",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary
                            )
                            Spacer(Modifier.height(12.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                Button(
                                    onClick = {
                                        val code = store.exportShareCode()
                                        clipboard?.setPrimaryClip(ClipData.newPlainText("XINRAN-THEME", code))
                                        statusText = "已复制 XINRAN-THEME 主题分享码到剪贴板"
                                        onNotify(statusText!!)
                                    },
                                    modifier = Modifier.weight(1f),
                                    colors = ButtonDefaults.buttonColors(containerColor = primaryColor)
                                ) {
                                    Icon(Icons.Default.ContentCopy, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text("复制主题码")
                                }
                                OutlinedButton(
                                    onClick = {
                                        importInput = clipboard?.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                                        showImportDialog = true
                                    },
                                    modifier = Modifier.weight(1f)
                                ) {
                                    Icon(Icons.Default.Download, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text("导入主题码")
                                }
                            }
                            Spacer(Modifier.height(8.dp))
                            TextButton(
                                onClick = {
                                    store.reset()
                                    statusText = "已恢复默认晴空玻璃主题"
                                    onNotify(statusText!!)
                                }
                            ) {
                                Icon(Icons.Default.RestartAlt, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("恢复默认主题")
                            }
                            if (!statusText.isNullOrBlank()) {
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    text = statusText!!,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = colors.accentSecondary,
                                    fontWeight = FontWeight.SemiBold
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (showImportDialog) {
        AlertDialog(
            onDismissRequest = { showImportDialog = false },
            title = { Text("导入 XINRAN-THEME 主题码") },
            text = {
                OutlinedTextField(
                    value = importInput,
                    onValueChange = { importInput = it },
                    placeholder = { Text("XINRAN-THEME:eyJ...") },
                    minLines = 3,
                    maxLines = 5,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val imported = store.importShareCode(importInput)
                        if (imported != null) {
                            statusText = "成功导入主题「${imported.name}」"
                            onNotify(statusText!!)
                            showImportDialog = false
                        } else {
                            statusText = "主题码格式无效，请确认以 XINRAN-THEME: 开头"
                            onNotify(statusText!!)
                        }
                    }
                ) {
                    Text("确认导入")
                }
            },
            dismissButton = {
                TextButton(onClick = { showImportDialog = false }) {
                    Text("取消")
                }
            }
        )
    }
}

/**
 * Global Font & Lyric Color / Typography Editor Sheet.
 */
@Composable
fun GlobalFontAndLyricStyleSheet(
    store: CustomThemeStore,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val lyricStyle by store.lyricStyle.collectAsState()
    val experience by store.experience.collectAsState()

    val activeColor = remember(lyricStyle.activeColorHex) {
        CustomThemeConfig.parseHexColor(lyricStyle.activeColorHex, Color.White)
    }
    val inactiveColor = remember(lyricStyle.inactiveColorHex) {
        CustomThemeConfig.parseHexColor(lyricStyle.inactiveColorHex, Color(0xFF94A3B8))
    }
    val strokeColor = remember(lyricStyle.strokeColorHex) {
        CustomThemeConfig.parseHexColor(lyricStyle.strokeColorHex, Color(0xFF111827))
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
                SheetTopBar(
                    title = "全局字体与歌词样式",
                    subtitle = "独立配置界面字族、歌词字号、高亮色与发光描边",
                    onDismiss = onDismiss
                )

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    // Live Lyric Stage Preview
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(26.dp))
                                .background(
                                    Brush.verticalGradient(
                                        listOf(Color(0xFF141A32), Color(0xFF1E1B3A), Color(0xFF0E1324))
                                    )
                                )
                                .border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(26.dp))
                                .padding(horizontal = 20.dp, vertical = 22.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                Text(
                                    text = "风吹过晚霞与旧唱片",
                                    fontFamily = lyricStyle.fontFamily.toComposeFontFamily(),
                                    fontSize = (lyricStyle.fontSizeSp * 0.78f).sp,
                                    color = inactiveColor,
                                    textAlign = TextAlign.Center
                                )
                                Box(contentAlignment = Alignment.Center) {
                                    if (lyricStyle.strokeEnabled) {
                                        Text(
                                            text = "今夜旋律在玻璃光影中流淌",
                                            style = TextStyle(
                                                fontFamily = lyricStyle.fontFamily.toComposeFontFamily(),
                                                fontSize = lyricStyle.fontSizeSp.sp,
                                                fontWeight = FontWeight.Bold,
                                                color = strokeColor,
                                                drawStyle = Stroke(width = 4.5f),
                                                textAlign = TextAlign.Center
                                            )
                                        )
                                    }
                                    Text(
                                        text = "今夜旋律在玻璃光影中流淌",
                                        style = TextStyle(
                                            fontFamily = lyricStyle.fontFamily.toComposeFontFamily(),
                                            fontSize = lyricStyle.fontSizeSp.sp,
                                            fontWeight = FontWeight.Bold,
                                            color = activeColor,
                                            shadow = if (lyricStyle.glowEnabled && lyricStyle.glowRadiusDp > 0.5f) {
                                                Shadow(
                                                    color = activeColor.copy(alpha = 0.75f),
                                                    offset = Offset.Zero,
                                                    blurRadius = lyricStyle.glowRadiusDp * 2.2f
                                                )
                                            } else null,
                                            textAlign = TextAlign.Center
                                        )
                                    )
                                }
                                Text(
                                    text = "Every note shines through liquid glass",
                                    fontFamily = lyricStyle.fontFamily.toComposeFontFamily(),
                                    fontSize = (lyricStyle.fontSizeSp * 0.68f).sp,
                                    color = inactiveColor.copy(alpha = 0.82f),
                                    textAlign = TextAlign.Center
                                )
                            }
                        }
                    }

                    // Global Font Picker
                    item {
                        ThemeStudioSectionCard(tint = colors.accentPrimary) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.FontDownload, contentDescription = null, tint = colors.accentPrimary)
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = "应用全局字体",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            FontFamilyOptionList(
                                selected = experience.globalFontFamily,
                                accent = colors.accentPrimary,
                                onSelect = {
                                    store.updateExperience(experience.copy(globalFontFamily = it))
                                }
                            )
                        }
                    }

                    // Lyric Font & Size
                    item {
                        ThemeStudioSectionCard(tint = colors.accentSecondary) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.TextFields, contentDescription = null, tint = colors.accentSecondary)
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = "歌词字体与字号",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            FontFamilyOptionList(
                                selected = lyricStyle.fontFamily,
                                accent = colors.accentSecondary,
                                onSelect = {
                                    store.updateLyricStyle(lyricStyle.copy(fontFamily = it))
                                }
                            )
                            Spacer(Modifier.height(12.dp))
                            LabeledSlider(
                                label = "当前歌词字号",
                                valueLabel = "${lyricStyle.fontSizeSp.toInt()} sp",
                                value = lyricStyle.fontSizeSp,
                                range = 16f..32f,
                                accent = colors.accentSecondary,
                                onValueChange = {
                                    store.updateLyricStyle(lyricStyle.copy(fontSizeSp = it))
                                }
                            )
                        }
                    }

                    // Lyric Colors, Stroke & Glow
                    item {
                        ThemeStudioSectionCard(tint = colors.accentPrimary) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Default.Palette, contentDescription = null, tint = colors.accentPrimary)
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = "歌词高亮色、描边与辉光",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            Text(
                                text = "当前句颜色（${lyricStyle.activeColorHex}）",
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.textSecondary
                            )
                            Spacer(Modifier.height(6.dp))
                            HexSwatchRow(
                                hexList = LyricActiveSwatches,
                                selectedHex = lyricStyle.activeColorHex,
                                onSelect = {
                                    store.updateLyricStyle(lyricStyle.copy(activeColorHex = it))
                                }
                            )

                            Spacer(Modifier.height(12.dp))
                            Text(
                                text = "未唱句颜色（${lyricStyle.inactiveColorHex}）",
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.textSecondary
                            )
                            Spacer(Modifier.height(6.dp))
                            HexSwatchRow(
                                hexList = LyricInactiveSwatches,
                                selectedHex = lyricStyle.inactiveColorHex,
                                onSelect = {
                                    store.updateLyricStyle(lyricStyle.copy(inactiveColorHex = it))
                                }
                            )

                            Spacer(Modifier.height(12.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = "歌词高对比描边",
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        text = "浅色专辑封面下依然清晰锐利",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = lyricStyle.strokeEnabled,
                                    onCheckedChange = {
                                        store.updateLyricStyle(lyricStyle.copy(strokeEnabled = it))
                                    }
                                )
                            }

                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = "当前句霓虹柔光",
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        text = "柔和氛围辉光包裹当前演唱行",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = lyricStyle.glowEnabled,
                                    onCheckedChange = {
                                        store.updateLyricStyle(lyricStyle.copy(glowEnabled = it))
                                    }
                                )
                            }

                            if (lyricStyle.glowEnabled) {
                                LabeledSlider(
                                    label = "辉光扩散半径",
                                    valueLabel = "${lyricStyle.glowRadiusDp.toInt()} dp",
                                    value = lyricStyle.glowRadiusDp,
                                    range = 2f..22f,
                                    accent = colors.accentPrimary,
                                    onValueChange = {
                                        store.updateLyricStyle(lyricStyle.copy(glowRadiusDp = it))
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SheetTopBar(
    title: String,
    subtitle: String,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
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
}

@Composable
private fun ThemeStudioSectionCard(
    tint: Color,
    content: @Composable () -> Unit
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(24.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(
                Brush.linearGradient(
                    listOf(
                        tint.copy(alpha = if (colors.isDark) 0.14f else 0.10f),
                        colors.surfaceGlassStrong
                    )
                )
            )
            .border(1.dp, colors.borderHairline, shape)
            .padding(16.dp)
    ) {
        content()
    }
}

@Composable
private fun HexSwatchRow(
    hexList: List<String>,
    selectedHex: String,
    onSelect: (String) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        hexList.forEach { hex ->
            val swatch = CustomThemeConfig.parseHexColor(hex)
            val isSelected = selectedHex.equals(hex, ignoreCase = true)
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(CircleShape)
                    .background(swatch)
                    .border(
                        width = if (isSelected) 2.5.dp else 1.dp,
                        color = if (isSelected) Color.White else Color.Black.copy(alpha = 0.18f),
                        shape = CircleShape
                    )
                    .clickable { onSelect(hex) },
                contentAlignment = Alignment.Center
            ) {
                if (isSelected) {
                    Icon(
                        imageVector = Icons.Default.Check,
                        contentDescription = null,
                        tint = if (hex.equals("#FFFFFF", true) || hex.equals("#F8FAFC", true)) {
                            Color.Black
                        } else {
                            Color.White
                        },
                        modifier = Modifier.size(16.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun LabeledSlider(
    label: String,
    valueLabel: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    accent: Color,
    onValueChange: (Float) -> Unit
) {
    val colors = LocalXinranColors.current
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(label, style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
            Text(
                valueLabel,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = accent
            )
        }
        Slider(
            value = value.coerceIn(range.start, range.endInclusive),
            onValueChange = onValueChange,
            valueRange = range,
            colors = SliderDefaults.colors(
                thumbColor = accent,
                activeTrackColor = accent
            )
        )
    }
}

@Composable
private fun FontFamilyOptionList(
    selected: AppFontFamilyOption,
    accent: Color,
    onSelect: (AppFontFamilyOption) -> Unit
) {
    val colors = LocalXinranColors.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        AppFontFamilyOption.entries.forEach { option ->
            val isSelected = option == selected
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(if (isSelected) accent.copy(alpha = 0.16f) else colors.surfacePill)
                    .border(
                        width = if (isSelected) 1.2.dp else 0.7.dp,
                        color = if (isSelected) accent else colors.borderHairline,
                        shape = RoundedCornerShape(14.dp)
                    )
                    .clickable { onSelect(option) }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = option.displayName,
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.Bold,
                        color = if (isSelected) accent else colors.textPrimary
                    )
                    Text(
                        text = option.previewSample,
                        fontFamily = option.toComposeFontFamily(),
                        fontSize = 13.sp,
                        color = colors.textSecondary
                    )
                }
                if (isSelected) {
                    Icon(
                        imageVector = Icons.Default.Check,
                        contentDescription = null,
                        tint = accent,
                        modifier = Modifier.size(18.dp)
                    )
                }
            }
        }
    }
}
