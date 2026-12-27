package com.hjz101.music.audiocraft

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.dsp.DspPillChip
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import java.util.Locale

@Composable
fun KaraokeSingAlongSheet(
    engine: KaraokeSingAlongEngine,
    track: Track?,
    lyrics: LyricDocument?,
    currentPositionMs: Long,
    isBackingPlaying: Boolean,
    onToggleBackingPlayPause: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val state by engine.uiState.collectAsState()
    var pendingRecordAction by remember { mutableStateOf<Boolean?>(null) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        engine.refreshPermissionState()
        val action = pendingRecordAction
        pendingRecordAction = null
        if (granted && action != null) {
            engine.startSession(track?.title ?: "KTV翻唱", recordToFile = action)
        }
    }

    LaunchedEffect(Unit) {
        engine.refreshPermissionState()
        engine.setVocalAttenuationEnabled(true)
    }

    DisposableEffect(Unit) {
        onDispose {
            engine.stopSession()
            engine.stopPreviewPlayback()
            engine.setVocalAttenuationEnabled(false)
        }
    }

    fun requestOrStart(recordToFile: Boolean) {
        if (engine.refreshPermissionState()) {
            engine.startSession(track?.title ?: "KTV翻唱", recordToFile = recordToFile)
        } else {
            pendingRecordAction = recordToFile
            permissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    val animatedMicLevel by animateFloatAsState(
        targetValue = state.micLevel,
        label = "ktv_mic_level"
    )

    DspBottomSheetShell(
        title = "K 歌跟唱与人声录制",
        subtitle = "实时去人声伴奏 · 人声混响与增益 DSP · WAV 录制试听",
        heightFraction = 0.90f,
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Track & Accompaniment Status Header
            if (track != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfacePill)
                        .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                        .padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(
                        modifier = Modifier
                            .size(44.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.accentPrimary.copy(alpha = 0.16f)),
                        contentAlignment = Alignment.Center
                    ) {
                        if (!track.artworkUrl.isNullOrBlank()) {
                            AsyncImage(
                                model = track.artworkUrl,
                                contentDescription = track.title,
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
                            text = track.title,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = track.artist,
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .background(
                                if (state.vocalAttenuationEnabled) colors.accentSecondary.copy(alpha = 0.2f)
                                else colors.accentPrimary.copy(alpha = 0.18f)
                            )
                            .padding(horizontal = 8.dp, vertical = 4.dp)
                    ) {
                        Text(
                            text = if (state.vocalAttenuationEnabled) "伴奏模式" else "原唱模式",
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = if (state.vocalAttenuationEnabled) colors.accentSecondary else colors.accentPrimary
                        )
                    }
                }
            }

            // Live Scrolling Synced Lyrics Panel
            KaraokeLyricsBox(
                lyrics = lyrics,
                currentPositionMs = currentPositionMs
            )

            // Real-time RMS Mic Level Meter & Pitch Telemetry
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            Icons.Default.Mic,
                            contentDescription = null,
                            tint = if (state.isRecording) Color(0xFFF43F5E)
                            else if (state.isMonitoring) colors.accentSecondary
                            else colors.textSecondary,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = when {
                                state.isRecording -> "正在录制人声 ${formatKaraokeMs(state.recordingElapsedMs)}"
                                state.isMonitoring -> "麦克风实时监听中"
                                else -> "麦克风待机"
                            },
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                    }
                    Text(
                        text = state.latestPitch?.let {
                            "${it.noteName} · ${it.frequencyHz.toInt()}Hz"
                        } ?: String.format(Locale.US, "%.0f dB", state.micDb),
                        style = MaterialTheme.typography.labelSmall,
                        fontFamily = FontFamily.Monospace,
                        color = colors.accentPrimary
                    )
                }

                // Segmented VU Meter Bar
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(14.dp)
                        .clip(RoundedCornerShape(7.dp))
                ) {
                    drawRect(Color.Black.copy(alpha = 0.22f))
                    val activeW = size.width * animatedMicLevel.coerceIn(0f, 1f)
                    if (activeW > 1f) {
                        drawRoundRect(
                            brush = Brush.horizontalGradient(
                                listOf(Color(0xFF34D399), Color(0xFFFACC15), Color(0xFFF43F5E))
                            ),
                            topLeft = Offset.Zero,
                            size = Size(activeW, size.height),
                            cornerRadius = CornerRadius(7f, 7f)
                        )
                    }
                }

                if (state.pitchStabilityScore > 0) {
                    Text(
                        text = "音准稳定度：${state.pitchStabilityScore} 分",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary
                    )
                }
            }

            // Vocal Attenuation Toggle & Mic DSP Controls
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "伴奏人声衰减 (Xinran DSP)",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "自动压低中频原唱人声，退出时无损恢复原均衡器",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                    Switch(
                        checked = state.vocalAttenuationEnabled,
                        onCheckedChange = { engine.setVocalAttenuationEnabled(it) }
                    )
                }

                // Reverb Presets
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    KaraokeReverbPreset.entries.forEach { preset ->
                        DspPillChip(
                            label = preset.displayName,
                            selected = state.reverbPreset == preset,
                            onClick = { engine.setReverbPreset(preset) }
                        )
                    }
                }

                // Mic Gain Slider
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("人声增益", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(64.dp))
                    Slider(
                        value = state.micGain,
                        onValueChange = { engine.setMicGain(it) },
                        valueRange = 0.25f..3.0f,
                        modifier = Modifier.weight(1f)
                    )
                    Text(String.format(Locale.US, "%.1fx", state.micGain), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }

                // Reverb Wet Mix Slider
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("混响湿度", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(64.dp))
                    Slider(
                        value = state.reverbWetMix,
                        onValueChange = { engine.setReverbWetMix(it) },
                        valueRange = 0f..0.75f,
                        enabled = state.reverbPreset != KaraokeReverbPreset.DRY,
                        modifier = Modifier.weight(1f)
                    )
                    Text("${(state.reverbWetMix * 100).toInt()}%", style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }
            }

            if (!state.errorMessage.isNullOrBlank()) {
                Text(
                    text = state.errorMessage!!,
                    style = MaterialTheme.typography.bodySmall,
                    color = Color(0xFFF43F5E)
                )
            }

            // Primary Transport & Record Controls
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                OutlinedButton(
                    onClick = onToggleBackingPlayPause,
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(
                        if (isBackingPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(if (isBackingPlaying) "暂停伴奏" else "播放伴奏")
                }

                Button(
                    onClick = {
                        if (state.isRecording || state.isMonitoring) {
                            engine.stopSession()
                        } else {
                            requestOrStart(recordToFile = true)
                        }
                    },
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (state.isRecording) Color(0xFFF43F5E) else colors.accentPrimary
                    ),
                    modifier = Modifier.weight(1.2f)
                ) {
                    Icon(
                        if (state.isRecording) Icons.Default.Stop else Icons.Default.FiberManualRecord,
                        contentDescription = null,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(if (state.isRecording) "停止并保存" else "开麦录唱")
                }
            }

            // Latest Recording Preview & History
            val lastRec = state.lastRecording ?: state.recordings.firstOrNull()
            if (lastRec != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.accentPrimary.copy(alpha = 0.12f))
                        .border(0.8.dp, colors.accentPrimary.copy(alpha = 0.35f), RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "最新录唱：${lastRec.title}",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = if (state.isPlayingPreview) {
                                "回放中 ${formatKaraokeMs(state.previewPositionMs)} / ${formatKaraokeMs(state.previewDurationMs)}"
                            } else {
                                "时长 ${formatKaraokeMs(lastRec.durationMs)} · WAV 无损人声"
                            },
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = { engine.togglePreviewPlayback(lastRec.file) }) {
                        Icon(
                            if (state.isPlayingPreview) Icons.Default.Stop else Icons.Default.PlayArrow,
                            contentDescription = "试听录音",
                            tint = colors.accentPrimary
                        )
                    }
                    IconButton(onClick = { engine.deleteRecording(lastRec) }) {
                        Icon(
                            Icons.Default.Delete,
                            contentDescription = "删除录音",
                            tint = colors.textTertiary
                        )
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun KaraokeLyricsBox(
    lyrics: LyricDocument?,
    currentPositionMs: Long
) {
    val colors = LocalXinranColors.current
    val lines = lyrics?.lines.orEmpty()
    val activeIdx = remember(lyrics, currentPositionMs) {
        lyrics?.activeLineIndex(currentPositionMs / 1000.0) ?: 0
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(colors.surfacePill)
            .border(0.8.dp, colors.borderHairline, RoundedCornerShape(18.dp))
            .padding(horizontal = 16.dp, vertical = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        if (lines.isEmpty()) {
            Text(
                text = "暂无同步歌词，可直接跟着伴奏自由演唱",
                style = MaterialTheme.typography.bodyMedium,
                color = colors.textSecondary,
                textAlign = TextAlign.Center
            )
        } else {
            val prev = lines.getOrNull(activeIdx - 1)
            val current = lines.getOrNull(activeIdx)
            val next = lines.getOrNull(activeIdx + 1)
            if (prev != null) {
                Text(
                    text = prev.text,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textTertiary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center
                )
            }
            if (current != null) {
                Text(
                    text = current.text,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.accentPrimary,
                    textAlign = TextAlign.Center
                )
                if (!current.translation.isNullOrBlank()) {
                    Text(
                        text = current.translation,
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary,
                        textAlign = TextAlign.Center
                    )
                }
            }
            if (next != null) {
                Text(
                    text = next.text,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.Center
                )
            }
        }
    }
}

private fun formatKaraokeMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
}
