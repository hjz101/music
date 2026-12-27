package com.hjz101.music.lyrics

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.Save
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * Sheet 1: Phonetic Annotation Settings (Japanese Romaji/Kana, Korean Revised Romanization, Cantonese Jyutping).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LyricPhoneticSettingsSheet(
    store: LyricPhoneticStore,
    sampleLine: String = "君の名は / 사랑해요 / 唔該晒",
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val config by store.config.collectAsState()
    val previewAnnotation = remember(sampleLine, config.mode) {
        LyricPhoneticAnnotator.annotate(sampleLine, config.mode)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "外语 / 粤语歌词注音",
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                TextButton(onClick = { scope.launch { store.resetDefaults() } }) {
                    Text("恢复默认")
                }
            }

            // Live preview box
            Surface(
                color = colors.surfaceGlass,
                shape = RoundedCornerShape(16.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("实时预览", style = MaterialTheme.typography.labelSmall, color = colors.textTertiary)
                    if (previewAnnotation != null) {
                        Text(
                            text = previewAnnotation,
                            fontSize = (13f * config.fontScale).sp,
                            color = colors.accentPrimary.copy(alpha = config.opacity)
                        )
                    }
                    Text(
                        text = sampleLine,
                        style = MaterialTheme.typography.bodyLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textPrimary
                    )
                }
            }

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(230.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(LyricPhoneticMode.entries) { mode ->
                    val selected = config.mode == mode
                    Surface(
                        color = if (selected) colors.accentPrimary.copy(alpha = 0.14f) else colors.surfaceGlass,
                        shape = RoundedCornerShape(14.dp),
                        onClick = { scope.launch { store.update(mode = mode) } },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Row(
                            modifier = Modifier.padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(mode.displayName, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                Text(mode.subtitle, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                            }
                            if (selected) {
                                Text(
                                    mode.shortLabel,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = colors.accentPrimary,
                                    fontWeight = FontWeight.Bold
                                )
                            }
                        }
                    }
                }
            }

            Column {
                Text(
                    "注音字号缩放：${String.format(Locale.US, "%.2fx", config.fontScale)}",
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.textSecondary
                )
                Slider(
                    value = config.fontScale,
                    onValueChange = { scope.launch { store.update(fontScale = it) } },
                    valueRange = 0.7f..1.4f
                )
                Text(
                    "注音不透明度：${(config.opacity * 100).toInt()}%",
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.textSecondary
                )
                Slider(
                    value = config.opacity,
                    onValueChange = { scope.launch { store.update(opacity = it) } },
                    valueRange = 0.35f..1.0f
                )
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/**
 * Sheet 2: Lyric Timeline Editor & Sync Offset Adjustment + LRC / SRT Export.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LyricTimelineEditorSheet(
    document: LyricDocument,
    trackTitle: String,
    trackArtist: String,
    initialOffsetSec: Double = 0.0,
    onSaveLrc: (lrcContent: String, offsetSec: Double) -> Unit,
    onExportSrt: (srtContent: String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var lines by remember(document) { mutableStateOf(LyricTimelineEditorCodec.editableLines(document)) }
    var offsetSec by remember(initialOffsetSec) { mutableStateOf(initialOffsetSec) }
    var editingLineId by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        "歌词时间轴编辑器",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        "$trackTitle · $trackArtist（${lines.size} 行）",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭")
                }
            }

            // Global sync offset & batch shift bar
            Surface(
                color = colors.surfaceGlass,
                shape = RoundedCornerShape(16.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        "全局音画同步偏移：${String.format(Locale.US, "%+.2fs", offsetSec)}",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textPrimary
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OutlinedButton(onClick = { offsetSec = (offsetSec - 0.5).coerceIn(-30.0, 30.0) }) { Text("-0.5s") }
                        OutlinedButton(onClick = { offsetSec = (offsetSec - 0.1).coerceIn(-30.0, 30.0) }) { Text("-0.1s") }
                        OutlinedButton(onClick = { offsetSec = 0.0 }) { Text("归零") }
                        OutlinedButton(onClick = { offsetSec = (offsetSec + 0.1).coerceIn(-30.0, 30.0) }) { Text("+0.1s") }
                        OutlinedButton(onClick = { offsetSec = (offsetSec + 0.5).coerceIn(-30.0, 30.0) }) { Text("+0.5s") }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            selected = false,
                            onClick = { lines = LyricTimelineEditorCodec.shiftAll(lines, -0.5) },
                            label = { Text("全部行提前 0.5s") }
                        )
                        FilterChip(
                            selected = false,
                            onClick = { lines = LyricTimelineEditorCodec.shiftAll(lines, +0.5) },
                            label = { Text("全部行延后 0.5s") }
                        )
                        FilterChip(
                            selected = false,
                            onClick = {
                                val nextTime = (lines.lastOrNull()?.timeSec ?: 0.0) + 3.0
                                lines = LyricTimelineEditorCodec.insertLine(lines, nextTime, "新歌词行")
                            },
                            label = {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(14.dp))
                                    Text("新增行")
                                }
                            }
                        )
                    }
                }
            }

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(280.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(lines, key = { it.id }) { item ->
                    val isEditing = editingLineId == item.id
                    Surface(
                        color = colors.surfaceGlass,
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    text = LyricTimelineEditorCodec.formatLrcTimestamp(item.timeSec),
                                    style = MaterialTheme.typography.labelMedium,
                                    color = colors.accentPrimary,
                                    fontWeight = FontWeight.Bold
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    text = item.text,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f)
                                )
                                TextButton(onClick = {
                                    lines = LyricTimelineEditorCodec.adjustLineTimestamp(lines, item.id, -0.2)
                                }) { Text("-0.2s") }
                                TextButton(onClick = {
                                    lines = LyricTimelineEditorCodec.adjustLineTimestamp(lines, item.id, +0.2)
                                }) { Text("+0.2s") }
                                IconButton(
                                    onClick = { editingLineId = if (isEditing) null else item.id },
                                    modifier = Modifier.size(28.dp)
                                ) {
                                    Icon(Icons.Default.Save, contentDescription = "编辑", modifier = Modifier.size(16.dp))
                                }
                                IconButton(
                                    onClick = { lines = LyricTimelineEditorCodec.deleteLine(lines, item.id) },
                                    modifier = Modifier.size(28.dp)
                                ) {
                                    Icon(Icons.Default.Delete, contentDescription = "删除", modifier = Modifier.size(16.dp))
                                }
                            }
                            if (isEditing) {
                                OutlinedTextField(
                                    value = item.text,
                                    onValueChange = { updated ->
                                        lines = LyricTimelineEditorCodec.updateLineText(lines, item.id, updated, item.translation)
                                    },
                                    label = { Text("主歌词") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth()
                                )
                                OutlinedTextField(
                                    value = item.translation.orEmpty(),
                                    onValueChange = { updated ->
                                        lines = LyricTimelineEditorCodec.updateLineText(lines, item.id, item.text, updated)
                                    },
                                    label = { Text("翻译（可选）") },
                                    singleLine = true,
                                    modifier = Modifier.fillMaxWidth()
                                )
                            }
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                OutlinedButton(
                    onClick = {
                        val srt = LyricTimelineEditorCodec.serializeSrt(lines)
                        onExportSrt(srt)
                    },
                    modifier = Modifier.weight(1f)
                ) {
                    Text("导出 SRT")
                }
                Button(
                    onClick = {
                        val lrc = LyricTimelineEditorCodec.serializeLrc(
                            lines = lines,
                            title = trackTitle,
                            artist = trackArtist,
                            includeTranslationsInline = false
                        )
                        onSaveLrc(lrc, offsetSec)
                    },
                    modifier = Modifier.weight(1f)
                ) {
                    Text("保存 LRC 与偏移")
                }
            }
        }
    }
}

/**
 * Sheet 3: Speech-to-Lyrics Live Transcriber & Timed LRC Export.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SpeechToLyricsSheet(
    service: SpeechToLyricsService,
    trackTitle: String,
    trackArtist: String,
    playbackPositionProvider: () -> Double,
    onApplyLrc: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val isListening by service.isListening.collectAsState()
    val partial by service.partialTranscript.collectAsState()
    val words by service.words.collectAsState()
    val errorMsg by service.errorMessage.collectAsState()
    val previewLines = remember(words) { SpeechToLyricsFormatter.groupLines(words) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                "语音听写打轴歌词",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
            Text(
                "使用系统离线/在线语音识别同步跟唱或人声片段，自动生成带 [mm:ss.xx] 时间戳的 LRC。",
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary
            )

            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Button(
                    onClick = {
                        if (isListening) {
                            service.stopListening()
                        } else {
                            service.startListening(playbackPositionProvider = playbackPositionProvider)
                        }
                    },
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(
                        if (isListening) Icons.Default.MicOff else Icons.Default.Mic,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(if (isListening) "停止听写" else "开始听写打轴")
                }
                OutlinedButton(onClick = { service.clear() }) {
                    Text("清空")
                }
            }

            if (partial.isNotBlank()) {
                Surface(
                    color = colors.accentPrimary.copy(alpha = 0.12f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        text = "实时识别：$partial",
                        modifier = Modifier.padding(10.dp),
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.textPrimary
                    )
                }
            }

            if (errorMsg != null) {
                Text(errorMsg.orEmpty(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(220.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                if (previewLines.isEmpty()) {
                    item {
                        Text(
                            "暂无识别记录，点击上方按钮开始录制或播歌听写。",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textTertiary,
                            modifier = Modifier.padding(vertical = 12.dp)
                        )
                    }
                } else {
                    items(previewLines) { line ->
                        Surface(
                            color = colors.surfaceGlass,
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Row(modifier = Modifier.padding(10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    SpeechToLyricsFormatter.formatTimestamp(line.timestampSec),
                                    style = MaterialTheme.typography.labelMedium,
                                    color = colors.accentPrimary,
                                    fontWeight = FontWeight.Bold
                                )
                                Text(line.text, style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary)
                            }
                        }
                    }
                }
            }

            Button(
                enabled = previewLines.isNotEmpty(),
                onClick = {
                    val lrc = service.exportLrc(title = trackTitle, artist = trackArtist)
                    onApplyLrc(lrc)
                },
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp)
            ) {
                Text("生成并应用 LRC 歌词")
            }
        }
    }
}

/**
 * Sheet 4: Floating Desktop Lyrics Overlay Controls.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FloatingLyricsControlsSheet(
    controller: FloatingLyricsOverlayController,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val config by controller.config.collectAsState()
    val hasPermission = remember(config.enabled) { controller.hasOverlayPermission() }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                "桌面悬浮歌词",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )

            // Live pill preview
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(
                        Color(0xFF101424).copy(alpha = config.opacity.coerceIn(0.3f, 1f)),
                        RoundedCornerShape(18.dp)
                    )
                    .padding(vertical = 12.dp, horizontal = 16.dp),
                contentAlignment = Alignment.Center
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        text = "月光洒落在液态玻璃之上",
                        color = Color.White,
                        fontSize = config.fontSizeSp.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                    if (config.showTranslation) {
                        Text(
                            text = "Moonlight spills across liquid glass",
                            color = Color.White.copy(alpha = 0.78f),
                            fontSize = (config.fontSizeSp * 0.78f).coerceAtLeast(11f).sp
                        )
                    }
                }
            }

            if (!hasPermission) {
                Surface(
                    color = MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.5f),
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            "需要开启「在其他应用上层显示」悬浮窗权限",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(onClick = {
                            runCatching { context.startActivity(controller.createOverlayPermissionIntent()) }
                        }) {
                            Icon(Icons.AutoMirrored.Filled.OpenInNew, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("去授权")
                        }
                    }
                }
            }

            Surface(
                color = colors.surfaceGlass,
                shape = RoundedCornerShape(16.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(modifier = Modifier.padding(14.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("开启桌面悬浮歌词", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                            Text("后台播放时在其他应用顶部显示实时歌词", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        }
                        Switch(
                            checked = config.enabled,
                            onCheckedChange = { wantEnable ->
                                scope.launch {
                                    val ok = controller.setEnabled(wantEnable)
                                    if (!ok && wantEnable) {
                                        runCatching { context.startActivity(controller.createOverlayPermissionIntent()) }
                                    }
                                }
                            }
                        )
                    }
                    HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp), color = colors.borderHairline)
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.Default.Lock, contentDescription = null, modifier = Modifier.size(18.dp), tint = colors.textSecondary)
                        Spacer(Modifier.width(8.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text("锁定位置（防误触穿透）", fontWeight = FontWeight.Medium, color = colors.textPrimary)
                            Text("锁定后触摸事件直接穿透到底层应用", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        }
                        Switch(
                            checked = config.locked,
                            onCheckedChange = { scope.launch { controller.setLocked(it) } }
                        )
                    }
                    HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp), color = colors.borderHairline)
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text("显示双语翻译", fontWeight = FontWeight.Medium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                        Switch(
                            checked = config.showTranslation,
                            onCheckedChange = { scope.launch { controller.setShowTranslation(it) } }
                        )
                    }
                }
            }

            Column(modifier = Modifier.padding(bottom = 14.dp)) {
                Text(
                    "背景不透明度：${(config.opacity * 100).toInt()}%",
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.textSecondary
                )
                Slider(
                    value = config.opacity,
                    onValueChange = { scope.launch { controller.setOpacity(it) } },
                    valueRange = 0.30f..1.0f
                )
                Text(
                    "歌词字号：${config.fontSizeSp.toInt()} sp",
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.textSecondary
                )
                Slider(
                    value = config.fontSizeSp,
                    onValueChange = { scope.launch { controller.setFontSizeSp(it) } },
                    valueRange = 13f..28f
                )
            }
        }
    }
}
