package com.hjz101.music.audiocraft

import android.content.Intent
import android.net.Uri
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
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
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
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToLong
import kotlin.math.sin

@Composable
fun ClipExportSheet(
    track: Track,
    sourceFile: File? = null,
    sourceUri: Uri? = null,
    totalDurationMs: Long = ((track.durationSec ?: 180.0) * 1000.0).roundToLong().coerceAtLeast(15_000L),
    onPreviewFromMs: (Long) -> Unit = {},
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    val safeTotalMs = totalDurationMs.coerceAtLeast(10_000L)
    var startMs by remember(safeTotalMs) { mutableLongStateOf(0L) }
    var clipLengthMs by remember(safeTotalMs) { mutableLongStateOf(30_000L.coerceAtMost(safeTotalMs)) }
    var fadeInMs by remember { mutableLongStateOf(500L) }
    var fadeOutMs by remember { mutableLongStateOf(800L) }
    var selectedPreset by remember { mutableStateOf<ClipPreset?>(ClipPreset.CLIP_30S) }

    var waveformPeaks by remember {
        mutableStateOf(
            FloatArray(72) { idx ->
                val p = idx / 72.0
                (0.22f + 0.62f * abs(sin(p * PI * 6.5)).toFloat()).coerceIn(0.1f, 0.95f)
            }
        )
    }

    var isExporting by remember { mutableStateOf(false) }
    var exportProgress by remember { mutableFloatStateOf(0f) }
    var exportResult by remember { mutableStateOf<ClipExportResult?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    val endMs = (startMs + clipLengthMs).coerceAtMost(safeTotalMs)

    LaunchedEffect(sourceFile) {
        if (sourceFile != null && sourceFile.exists()) {
            waveformPeaks = AudioClipExporter.extractWaveformPeaks(sourceFile, barCount = 72)
        }
    }

    DspBottomSheetShell(
        title = "音频剪辑与铃声导出",
        subtitle = "波形区间精准裁剪 · 平滑淡入淡出 · 16-bit 无损 WAV 输出",
        heightFraction = 0.88f,
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Track Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(RoundedCornerShape(12.dp))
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
                Spacer(Modifier.width(12.dp))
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
                        text = "${track.artist} · 总长 ${formatClipTime(safeTotalMs)}",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            // Quick Presets Row (15s / 30s / Chorus / 40s)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                ClipPreset.entries.forEach { preset ->
                    DspPillChip(
                        label = preset.displayName,
                        selected = selectedPreset == preset,
                        onClick = {
                            selectedPreset = preset
                            val (s, e) = AudioClipExporter.presetRange(preset, safeTotalMs)
                            startMs = s
                            clipLengthMs = (e - s).coerceAtLeast(3_000L)
                        }
                    )
                }
            }

            // Waveform Range Visualizer
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "裁剪波形区间",
                        style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "${formatClipTime(startMs)} – ${formatClipTime(endMs)} (${(endMs - startMs) / 1000}s)",
                        style = MaterialTheme.typography.labelMedium,
                        fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary
                    )
                }

                WaveformRangeCanvas(
                    peaks = waveformPeaks,
                    startFraction = (startMs.toFloat() / safeTotalMs.toFloat()).coerceIn(0f, 1f),
                    endFraction = (endMs.toFloat() / safeTotalMs.toFloat()).coerceIn(0f, 1f),
                    accentColor = colors.accentPrimary,
                    inactiveColor = colors.textTertiary.copy(alpha = 0.35f),
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(84.dp)
                )

                // Start slider
                val maxStartMs = (safeTotalMs - 3_000L).coerceAtLeast(1_000L)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("起点", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(48.dp))
                    Slider(
                        value = startMs.toFloat().coerceIn(0f, maxStartMs.toFloat()),
                        onValueChange = { v ->
                            selectedPreset = null
                            startMs = v.roundToLong().coerceIn(0L, maxStartMs)
                        },
                        valueRange = 0f..maxStartMs.toFloat(),
                        enabled = !isExporting,
                        modifier = Modifier.weight(1f)
                    )
                    Text(formatClipTime(startMs), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }

                // Clip length slider
                val maxClipLen = (safeTotalMs - startMs).coerceIn(3_000L, 60_000L)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("时长", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(48.dp))
                    Slider(
                        value = clipLengthMs.toFloat().coerceIn(3_000f, maxClipLen.toFloat()),
                        onValueChange = { v ->
                            selectedPreset = null
                            clipLengthMs = v.roundToLong().coerceIn(3_000L, maxClipLen)
                        },
                        valueRange = 3_000f..maxClipLen.toFloat(),
                        enabled = !isExporting,
                        modifier = Modifier.weight(1f)
                    )
                    Text("${(endMs - startMs) / 1000}s", style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }

                // Fade-in & Fade-out sliders
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("淡入", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(48.dp))
                    Slider(
                        value = fadeInMs.toFloat(),
                        onValueChange = { fadeInMs = it.roundToLong() },
                        valueRange = 0f..3_000f,
                        enabled = !isExporting,
                        modifier = Modifier.weight(1f)
                    )
                    Text(String.format(Locale.US, "%.1fs", fadeInMs / 1000.0), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }

                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("淡出", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(48.dp))
                    Slider(
                        value = fadeOutMs.toFloat(),
                        onValueChange = { fadeOutMs = it.roundToLong() },
                        valueRange = 0f..3_000f,
                        enabled = !isExporting,
                        modifier = Modifier.weight(1f)
                    )
                    Text(String.format(Locale.US, "%.1fs", fadeOutMs / 1000.0), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textSecondary)
                }

                OutlinedButton(
                    onClick = { onPreviewFromMs(startMs) },
                    enabled = !isExporting,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("从 ${formatClipTime(startMs)} 处试听起点")
                }
            }

            // Export Button
            Button(
                onClick = {
                    scope.launch {
                        isExporting = true
                        exportProgress = 0f
                        errorMessage = null
                        statusMessage = null
                        val request = ClipExportRequest(
                            startMs = startMs,
                            endMs = endMs,
                            fadeInMs = fadeInMs,
                            fadeOutMs = fadeOutMs,
                            outputBaseName = "${track.artist}_${track.title}"
                        )
                        val exportsDir = AudioClipExporter.defaultExportsDir(context)
                        val res = runCatching {
                            when {
                                sourceFile != null && sourceFile.exists() -> {
                                    AudioClipExporter.exportClipFromFile(
                                        sourceFile = sourceFile,
                                        outputDir = exportsDir,
                                        request = request,
                                        onProgress = { exportProgress = it }
                                    )
                                }
                                sourceUri != null -> {
                                    AudioClipExporter.exportClipFromUri(
                                        context = context,
                                        sourceUri = sourceUri,
                                        outputDir = exportsDir,
                                        request = request,
                                        onProgress = { exportProgress = it }
                                    )
                                }
                                else -> error("当前曲目尚未缓存在本地，请先下载或完整播放后再裁剪导出。")
                            }
                        }
                        res.onSuccess { exported ->
                            exportResult = exported
                            statusMessage = "已导出：${exported.outputFile.name}（${exported.actualDurationMs / 1000}秒 · ${exported.fileSizeBytes / 1024} KB）"
                        }.onFailure { err ->
                            errorMessage = err.message ?: "导出失败"
                        }
                        isExporting = false
                    }
                },
                enabled = !isExporting,
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Default.ContentCut, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(if (isExporting) "正在渲染导出 ${(exportProgress * 100).toInt()}%…" else "导出 16-bit WAV 音频片段")
            }

            if (isExporting) {
                LinearProgressIndicator(
                    progress = { exportProgress.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth()
                )
            }

            if (!errorMessage.isNullOrBlank()) {
                Text(
                    text = errorMessage!!,
                    style = MaterialTheme.typography.bodySmall,
                    color = Color(0xFFF43F5E)
                )
            }

            val done = exportResult
            if (done != null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.accentSecondary.copy(alpha = 0.12f))
                        .border(0.8.dp, colors.accentSecondary.copy(alpha = 0.38f), RoundedCornerShape(16.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    if (!statusMessage.isNullOrBlank()) {
                        Text(
                            text = statusMessage!!,
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.accentSecondary
                        )
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Button(
                            onClick = {
                                scope.launch {
                                    val (_, intent) = AudioClipExporter.publishToMediaStoreAndBuildShareIntent(
                                        context = context,
                                        clipFile = done.outputFile,
                                        displayTitle = "${track.title} (片段)",
                                        asRingtone = false
                                    )
                                    if (intent != null) {
                                        runCatching {
                                            context.startActivity(Intent.createChooser(intent, "分享音频片段"))
                                        }
                                    } else {
                                        statusMessage = "已保存至应用导出目录：${done.outputFile.name}"
                                    }
                                }
                            },
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.Share, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("分享片段")
                        }
                        OutlinedButton(
                            onClick = {
                                scope.launch {
                                    val (uri, _) = AudioClipExporter.publishToMediaStoreAndBuildShareIntent(
                                        context = context,
                                        clipFile = done.outputFile,
                                        displayTitle = "${track.title} 铃声",
                                        asRingtone = true
                                    )
                                    statusMessage = if (uri != null) {
                                        "已存入系统铃声目录（Ringtones/Xinran），可在系统声音设置中选用。"
                                    } else {
                                        "已保存至：${done.outputFile.absolutePath}"
                                    }
                                }
                            },
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.NotificationsActive, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("存为铃声")
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun WaveformRangeCanvas(
    peaks: FloatArray,
    startFraction: Float,
    endFraction: Float,
    accentColor: Color,
    inactiveColor: Color,
    modifier: Modifier = Modifier
) {
    Canvas(modifier = modifier) {
        if (peaks.isEmpty()) return@Canvas
        val barSpacing = size.width / peaks.size.toFloat()
        val barWidth = (barSpacing * 0.62f).coerceAtLeast(2f)
        val centerY = size.height / 2f

        val startX = size.width * startFraction
        val endX = size.width * endFraction

        // Highlighted selection backdrop
        drawRoundRect(
            color = accentColor.copy(alpha = 0.16f),
            topLeft = Offset(startX, 0f),
            size = Size((endX - startX).coerceAtLeast(2f), size.height),
            cornerRadius = CornerRadius(8f, 8f)
        )

        for (i in peaks.indices) {
            val frac = (i + 0.5f) / peaks.size.toFloat()
            val x = i * barSpacing + (barSpacing - barWidth) * 0.5f
            val h = (peaks[i] * size.height * 0.84f).coerceAtLeast(4f)
            val active = frac in startFraction..endFraction
            drawRoundRect(
                color = if (active) accentColor else inactiveColor,
                topLeft = Offset(x, centerY - h / 2f),
                size = Size(barWidth, h),
                cornerRadius = CornerRadius(barWidth / 2f, barWidth / 2f)
            )
        }

        // Start & End boundary markers
        drawLine(accentColor, Offset(startX, 0f), Offset(startX, size.height), strokeWidth = 3f)
        drawLine(accentColor, Offset(endX, 0f), Offset(endX, size.height), strokeWidth = 3f)
    }
}

private fun formatClipTime(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
}
