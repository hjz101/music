package com.hjz101.music.smartplay

import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.dsp.DspPillChip
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.roundToInt

// ==================== 1. Smart DJ Crossfade Sheet ====================

@Composable
fun SmartDjCrossfadeSheet(
    config: SmartDjCrossfadeConfig,
    currentBpm: TrackBpmAnalysis?,
    nextBpm: TrackBpmAnalysis?,
    previewPlan: SmartDjCrossfadePlan?,
    onConfigChange: (SmartDjCrossfadeConfig) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "Smart DJ 节拍混音切歌",
        subtitle = "实时 BPM 检测 · 小节对齐交叉淡入淡出 · 谐波节奏同步",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.GraphicEq, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text("启用 Smart DJ 智能混音", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = config.enabled,
                    onCheckedChange = { onConfigChange(config.copy(enabled = it)) }
                )
            }

            // BPM readout cards
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                BpmBadgeCard(
                    title = "当前曲目",
                    bpm = currentBpm?.bpm?.takeIf { it > 0 },
                    confidence = currentBpm?.confidence ?: 0.0,
                    modifier = Modifier.weight(1f)
                )
                BpmBadgeCard(
                    title = "下一首",
                    bpm = nextBpm?.bpm?.takeIf { it > 0 },
                    confidence = nextBpm?.confidence ?: 0.0,
                    modifier = Modifier.weight(1f)
                )
            }

            // Crossfade curve visual preview
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(92.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(12.dp)
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val outPath = Path().apply {
                        moveTo(0f, size.height * 0.15f)
                        cubicTo(
                            size.width * 0.45f, size.height * 0.15f,
                            size.width * 0.55f, size.height * 0.88f,
                            size.width, size.height * 0.90f
                        )
                    }
                    val inPath = Path().apply {
                        moveTo(0f, size.height * 0.90f)
                        cubicTo(
                            size.width * 0.45f, size.height * 0.88f,
                            size.width * 0.55f, size.height * 0.15f,
                            size.width, size.height * 0.15f
                        )
                    }
                    drawPath(outPath, color = colors.accentPrimary, style = Stroke(width = 4f, cap = StrokeCap.Round))
                    drawPath(inPath, color = colors.accentSecondary, style = Stroke(width = 4f, cap = StrokeCap.Round))
                    drawLine(
                        color = colors.borderHairline,
                        start = Offset(size.width * 0.5f, 0f),
                        end = Offset(size.width * 0.5f, size.height),
                        strokeWidth = 1.5f
                    )
                }
            }

            if (previewPlan != null) {
                Text(
                    previewPlan.summary,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.accentPrimary
                )
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("按 4/4 小节节拍对齐", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = config.barAligned,
                    onCheckedChange = { onConfigChange(config.copy(barAligned = it)) }
                )
            }

            Text("混音小节数 (Bars)", style = MaterialTheme.typography.titleSmall, color = colors.textPrimary)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(1, 2, 4).forEach { bars ->
                    DspPillChip(
                        label = "$bars 小节",
                        selected = config.crossfadeBars == bars,
                        onClick = { onConfigChange(config.copy(crossfadeBars = bars)) }
                    )
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("允许自动微调速度对齐 BPM", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = config.tempoSyncEnabled,
                    onCheckedChange = { onConfigChange(config.copy(tempoSyncEnabled = it)) }
                )
            }
        }
    }
}

@Composable
private fun BpmBadgeCard(
    title: String,
    bpm: Double?,
    confidence: Double,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(colors.surfacePill)
            .padding(12.dp)
    ) {
        Text(title, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
        Text(
            text = if (bpm != null) "${bpm.roundToInt()} BPM" else "-- BPM",
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary
        )
        Text(
            text = if (bpm != null) "置信度 ${(confidence * 100).roundToInt()}%" else "待分析",
            style = MaterialTheme.typography.labelSmall,
            color = colors.accentPrimary
        )
    }
}

// ==================== 2. Auto-Queue Radio Sheet ====================

@Composable
fun AutoQueueRadioSheet(
    store: AutoQueueRadioStore,
    previewCandidates: List<AutoQueueCandidateScore>,
    onEnqueueNow: () -> Unit,
    onDismiss: () -> Unit
) {
    val prefs by store.prefs.collectAsState()
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "无限漫游自动续排电台",
        subtitle = "基于声学情绪、BPM 节拍与歌手亲和度智能续播",
        onDismiss = onDismiss
    ) {
        Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.AutoAwesome, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text("播放队列将尽时自动续排", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = prefs.enabled,
                    onCheckedChange = { e -> store.update { it.copy(enabled = e) } }
                )
            }

            // Mode selector cards
            AutoQueueRadioMode.entries.forEach { mode ->
                val selected = prefs.mode == mode
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (selected) colors.accentPrimary.copy(alpha = 0.16f) else colors.surfacePill)
                        .border(
                            width = 1.dp,
                            color = if (selected) colors.accentPrimary else colors.borderHairline,
                            shape = RoundedCornerShape(14.dp)
                        )
                        .clickable { store.update { it.copy(mode = mode) } }
                        .padding(12.dp)
                ) {
                    Text(mode.displayName, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                    Text(mode.subtitle, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("每次续排 ${prefs.batchSize} 首", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.width(104.dp))
                Slider(
                    value = prefs.batchSize.toFloat(),
                    onValueChange = { v -> store.update { it.copy(batchSize = v.roundToInt()) } },
                    valueRange = 1f..20f,
                    steps = 18,
                    modifier = Modifier.weight(1f)
                )
            }

            Button(onClick = onEnqueueNow, modifier = Modifier.fillMaxWidth()) {
                Text("立即生成并加入下一批相似曲目")
            }

            if (!prefs.lastReasonSummary.isNullOrBlank()) {
                Text(prefs.lastReasonSummary!!, style = MaterialTheme.typography.labelMedium, color = colors.accentSecondary)
            }

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(previewCandidates, key = { it.track.stableKey }) { cand ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.surfacePill)
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(cand.track.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("${cand.track.artist} · ${cand.reason}", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        Text("${(cand.score * 100).roundToInt()}%", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, color = colors.accentPrimary)
                    }
                }
            }
        }
    }
}

// ==================== 3. Audiobook & Podcast Pro Chapters & Per-Show Sheet ====================

@Composable
fun AudiobookPodcastProSheet(
    service: AudiobookPodcastProService,
    currentTrack: Track,
    currentPositionSec: Double,
    chapters: List<AudioChapter>,
    smartSpeedAnalysis: SmartSpeedAnalysis? = null,
    onJumpToChapter: (AudioChapter) -> Unit,
    onApplySpeed: (Float) -> Unit,
    onDismiss: () -> Unit
) {
    val showKey = ShowPlaybackProfile.showKeyFor(currentTrack)
    val profiles by service.showProfiles.collectAsState()
    val profile = profiles[showKey] ?: service.getShowProfileForTrack(currentTrack)
    val activeChapterIdx = ChapterMarkerParser.currentChapterIndex(currentPositionSec, chapters)
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "有声书与播客专业控制",
        subtitle = "${currentTrack.album ?: currentTrack.artist} · 独立倍速 / 跳过片头片尾 / 章节跳转",
        onDismiss = onDismiss
    ) {
        Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            // Per-show speed presets (0.75x .. 3.0x)
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Podcasts, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text(
                    String.format("节目专属倍速：%.2fx", profile.playbackRate),
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
            }
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                ShowPlaybackProfile.SPEED_PRESETS.forEach { spd ->
                    DspPillChip(
                        label = "${spd}x",
                        selected = kotlin.math.abs(profile.playbackRate - spd) < 0.02f,
                        onClick = {
                            service.updateShowProfile(showKey, currentTrack.album ?: currentTrack.artist) {
                                it.copy(playbackRate = spd)
                            }
                            onApplySpeed(spd)
                        }
                    )
                }
            }

            // Skip Intro / Skip Outro steppers
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                SkipStepperBox(
                    label = "跳过片头",
                    seconds = profile.skipIntroSec,
                    onChange = { next ->
                        service.updateShowProfile(showKey) { it.copy(skipIntroSec = next) }
                    },
                    modifier = Modifier.weight(1f)
                )
                SkipStepperBox(
                    label = "跳过片尾",
                    seconds = profile.skipOutroSec,
                    onChange = { next ->
                        service.updateShowProfile(showKey) { it.copy(skipOutroSec = next) }
                    },
                    modifier = Modifier.weight(1f)
                )
            }

            // Smart Speed silence compression
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Smart Speed 智能静音压缩", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                    val savedText = smartSpeedAnalysis?.let {
                        "预计本集可节省 ${it.estimatedTimeSavedSec.roundToInt()} 秒停顿"
                    } ?: "自动加速人声停顿与空白，不改变讲话语调"
                    Text(savedText, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                }
                Switch(
                    checked = profile.smartSpeedEnabled,
                    onCheckedChange = { enabled ->
                        service.updateShowProfile(showKey) { it.copy(smartSpeedEnabled = enabled) }
                    }
                )
            }

            // Chapters list
            Text("章节目录（${chapters.size}）", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
            if (chapters.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfacePill)
                        .padding(16.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Text("当前单集未检测到章节标记", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                }
            } else {
                LazyColumn(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    itemsIndexed(chapters, key = { _, ch -> ch.id }) { idx, ch ->
                        val active = idx == activeChapterIdx
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(if (active) colors.accentPrimary.copy(alpha = 0.16f) else colors.surfacePill)
                                .clickable { onJumpToChapter(ch) }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                ch.formattedStart,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.Bold,
                                color = if (active) colors.accentPrimary else colors.textTertiary,
                                modifier = Modifier.width(56.dp)
                            )
                            Text(
                                ch.title,
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                                color = if (active) colors.accentPrimary else colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SkipStepperBox(
    label: String,
    seconds: Int,
    onChange: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(colors.surfacePill)
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text("$label：${seconds}s", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            OutlinedButton(onClick = { onChange((seconds - 15).coerceAtLeast(0)) }, modifier = Modifier.weight(1f)) {
                Text("-15s")
            }
            OutlinedButton(onClick = { onChange((seconds + 15).coerceAtMost(ShowPlaybackProfile.MAX_SKIP_SEC)) }, modifier = Modifier.weight(1f)) {
                Text("+15s")
            }
        }
    }
}
