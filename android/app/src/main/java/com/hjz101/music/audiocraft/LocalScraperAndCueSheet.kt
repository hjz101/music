package com.hjz101.music.audiocraft

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.dsp.DspPillChip
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

@Composable
fun LocalScraperAndCueSheet(
    service: LocalScraperAndCueService,
    localTracks: List<Track>,
    initialTab: Int = 0, // 0 = CUE Splitter, 1 = Batch Metadata Scraper
    onPlayCueSegment: (linkedAudioTrack: Track, cueEntry: CueTrackEntry) -> Unit = { _, _ -> },
    onOverridesApplied: (updatedTracks: List<Track>) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var selectedTab by remember(initialTab) { mutableIntStateOf(initialTab.coerceIn(0, 1)) }

    DspBottomSheetShell(
        title = "CUE 分轨与本地刮削中心",
        subtitle = "支持 UTF-8 / GB18030 分轨解析与官方曲库批量元数据刮削",
        heightFraction = 0.88f,
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Two-Tab Switcher
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                DspPillChip(
                    label = "CUE 整轨分轨",
                    selected = selectedTab == 0,
                    onClick = { selectedTab = 0 }
                )
                DspPillChip(
                    label = "本地批量刮削",
                    selected = selectedTab == 1,
                    onClick = { selectedTab = 1 }
                )
            }

            if (selectedTab == 0) {
                CueSheetSplitterTab(
                    localTracks = localTracks,
                    onPlayCueSegment = onPlayCueSegment
                )
            } else {
                BatchLocalScraperTab(
                    service = service,
                    localTracks = localTracks,
                    onOverridesApplied = onOverridesApplied
                )
            }
        }
    }
}

@Composable
private fun CueSheetSplitterTab(
    localTracks: List<Track>,
    onPlayCueSegment: (Track, CueTrackEntry) -> Unit
) {
    val context = LocalContext.current
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    var cueFileName by remember { mutableStateOf<String?>(null) }
    var cueDocument by remember { mutableStateOf<CueSheetDocument?>(null) }
    var linkedTrack by remember { mutableStateOf<Track?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    val cuePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val parsedResult = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: error("无法读取所选 .cue 文件")
                    val text = CueSheetParser.decodeBytes(bytes)
                    CueSheetParser.parse(text)
                }
            }
            parsedResult.onSuccess { doc ->
                if (doc.tracks.isEmpty()) {
                    errorMessage = "未在文件中解析到有效音轨（INDEX 01）。"
                    cueDocument = null
                } else {
                    errorMessage = null
                    cueDocument = doc
                    cueFileName = uri.lastPathSegment?.substringAfterLast('/') ?: "album.cue"
                    // Auto-link matching local audio track by referenced FILE stem
                    val stem = doc.referencedAudioFile
                        ?.substringAfterLast('/')
                        ?.substringAfterLast('\\')
                        ?.substringBeforeLast('.')
                        ?.lowercase(Locale.US)
                    linkedTrack = if (!stem.isNullOrBlank()) {
                        localTracks.firstOrNull { t ->
                            t.title.lowercase(Locale.US).contains(stem) ||
                                t.id.lowercase(Locale.US).contains(stem)
                        } ?: localTracks.firstOrNull()
                    } else {
                        localTracks.firstOrNull()
                    }
                }
            }.onFailure { err ->
                errorMessage = "解析 .cue 失败：${err.message ?: "格式异常"}"
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Button(
            onClick = { cuePicker.launch(arrayOf("*/*")) },
            modifier = Modifier.fillMaxWidth()
        ) {
            Icon(Icons.Default.Description, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(cueFileName?.let { "已加载：$it（重新选择）" } ?: "选择本地 .cue 分轨文件")
        }

        Text(
            text = "自动识别 UTF-8 / GB18030 中文编码，精准解析 75fps (mm:ss:ff) 帧时间并关联整轨 FLAC/WAV。",
            style = MaterialTheme.typography.bodySmall,
            color = colors.textSecondary
        )

        if (!errorMessage.isNullOrBlank()) {
            Text(
                text = errorMessage!!,
                style = MaterialTheme.typography.bodySmall,
                color = androidx.compose.ui.graphics.Color(0xFFF43F5E)
            )
        }

        val doc = cueDocument
        if (doc != null) {
            // Album summary card
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.accentPrimary.copy(alpha = 0.12f))
                    .border(0.8.dp, colors.accentPrimary.copy(alpha = 0.35f), RoundedCornerShape(16.dp))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Text(
                    text = doc.albumTitle ?: "未命名整轨专辑",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                val metaParts = listOfNotNull(
                    doc.albumPerformer,
                    doc.genre,
                    doc.year,
                    "共 ${doc.tracks.size} 轨"
                )
                Text(
                    text = metaParts.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )
                if (!doc.referencedAudioFile.isNullOrBlank()) {
                    Text(
                        text = "关联母带：${doc.referencedAudioFile}",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textTertiary
                    )
                }
            }

            // Linked local audio track picker
            if (localTracks.isNotEmpty()) {
                Text(
                    text = "关联本地整轨音频",
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary
                )
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    localTracks.take(15).forEach { track ->
                        DspPillChip(
                            label = track.title.take(18),
                            selected = linkedTrack?.stableKey == track.stableKey,
                            onClick = { linkedTrack = track }
                        )
                    }
                }
            }

            // Split virtual tracks list
            doc.tracks.forEach { entry ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfacePill)
                        .border(0.7.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                        .clickable(enabled = linkedTrack != null) {
                            linkedTrack?.let { onPlayCueSegment(it, entry) }
                        }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = String.format(Locale.US, "%02d", entry.trackNumber),
                        style = MaterialTheme.typography.labelLarge,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary,
                        modifier = Modifier.width(28.dp)
                    )
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = entry.title,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        val timeRange = buildString {
                            append(formatCueMs(entry.startMs))
                            entry.endMs?.let {
                                append(" – ")
                                append(formatCueMs(it))
                            }
                        }
                        Text(
                            text = "${entry.performer} · $timeRange",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    entry.durationMs?.let { dur ->
                        Text(
                            text = formatCueMs(dur),
                            style = MaterialTheme.typography.labelSmall,
                            fontFamily = FontFamily.Monospace,
                            color = colors.textTertiary,
                            modifier = Modifier.padding(end = 6.dp)
                        )
                    }
                    Icon(
                        Icons.Default.PlayCircle,
                        contentDescription = "播放分轨",
                        tint = if (linkedTrack != null) colors.accentPrimary else colors.textTertiary,
                        modifier = Modifier.size(22.dp)
                    )
                }
            }
        }
        Spacer(Modifier.height(10.dp))
    }
}

@Composable
private fun BatchLocalScraperTab(
    service: LocalScraperAndCueService,
    localTracks: List<Track>,
    onOverridesApplied: (List<Track>) -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val progress by service.progress.collectAsState()
    var onlyMissing by remember { mutableStateOf(true) }
    var isApplying by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.dp))
                .background(colors.surfacePill)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    text = "仅刮削缺失信息曲目",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary
                )
                Text(
                    text = "无损写入本地覆盖层，不破坏原始母带文件",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary
                )
            }
            Switch(
                checked = onlyMissing,
                onCheckedChange = { onlyMissing = it }
            )
        }

        Button(
            onClick = {
                scope.launch {
                    service.batchScrape(localTracks, onlyMissingMetadata = onlyMissing)
                }
            },
            enabled = !progress.isRunning && !isApplying && localTracks.isNotEmpty(),
            modifier = Modifier.fillMaxWidth()
        ) {
            Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                if (progress.isRunning) {
                    "正在刮削 (${progress.processedCount}/${progress.totalCount})…"
                } else {
                    "开始批量联网刮削（本地 ${localTracks.size} 首）"
                }
            )
        }

        if (progress.isRunning && progress.totalCount > 0) {
            LinearProgressIndicator(
                progress = { (progress.processedCount.toFloat() / progress.totalCount.toFloat()).coerceIn(0f, 1f) },
                modifier = Modifier.fillMaxWidth()
            )
            if (progress.currentTrackTitle.isNotBlank()) {
                Text(
                    text = "正在匹配：${progress.currentTrackTitle}",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }

        if (!progress.statusMessage.isNullOrBlank()) {
            Text(
                text = progress.statusMessage!!,
                style = MaterialTheme.typography.bodySmall,
                color = colors.accentPrimary,
                fontWeight = FontWeight.Medium
            )
        }

        if (progress.matches.isNotEmpty()) {
            OutlinedButton(
                onClick = {
                    scope.launch {
                        isApplying = true
                        val updated = service.applyMatchesToOverrideStore(progress.matches)
                        onOverridesApplied(updated)
                        isApplying = false
                    }
                },
                enabled = !isApplying && !progress.isRunning,
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Default.CheckCircle, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(if (isApplying) "正在写入覆盖层…" else "一键写入全部 ${progress.matches.size} 首元数据")
            }

            progress.matches.forEach { hit ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfacePill)
                        .border(0.7.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                        .padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(
                        modifier = Modifier
                            .size(44.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.accentPrimary.copy(alpha = 0.14f)),
                        contentAlignment = Alignment.Center
                    ) {
                        if (!hit.matchedArtworkUrl.isNullOrBlank()) {
                            AsyncImage(
                                model = hit.matchedArtworkUrl,
                                contentDescription = hit.matchedTitle,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize()
                            )
                        } else {
                            Icon(Icons.Default.MusicNote, contentDescription = null, tint = colors.accentPrimary)
                        }
                    }
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = hit.matchedTitle,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        val subtitle = listOfNotNull(hit.matchedArtist, hit.matchedAlbum).joinToString(" · ")
                        Text(
                            text = subtitle,
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "原：${hit.localTrack.title} · 匹配度 ${hit.confidenceScore.toInt()}%",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textTertiary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
        Spacer(Modifier.height(10.dp))
    }
}

private fun formatCueMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
}
