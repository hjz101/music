package com.hjz101.music.audiocraft

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.material.icons.filled.AudioFile
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale

@Composable
fun LosslessSpectrogramSheet(
    track: Track?,
    audioFile: File? = null,
    audioUri: Uri? = null,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    var selectedUri by remember(audioUri) { mutableStateOf(audioUri) }
    var selectedFile by remember(audioFile) { mutableStateOf(audioFile) }
    var isAnalyzing by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<SpectrogramAnalysisResult?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    fun triggerAnalysis(file: File?, uri: Uri?) {
        scope.launch {
            isAnalyzing = true
            errorMessage = null
            result = null
            val analyzed = runCatching {
                when {
                    file != null && file.exists() -> LosslessSpectrogramAnalyzer.analyzeFile(file)
                    uri != null -> {
                        val ext = uri.lastPathSegment?.substringAfterLast('.', "audio") ?: "audio"
                        LosslessSpectrogramAnalyzer.analyzeUri(context, uri, fileExtension = ext)
                    }
                    else -> null
                }
            }
            analyzed.onSuccess { res ->
                if (res != null) {
                    result = res
                } else {
                    errorMessage = "频谱鉴定需要读取完整本地或缓存音频文件。请先下载本曲，或点击下方按钮选择本地音频文件。"
                }
            }.onFailure { err ->
                errorMessage = "频谱分析失败：${err.message ?: "无法解码该音频"}"
            }
            isAnalyzing = false
        }
    }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument()
    ) { picked ->
        if (picked != null) {
            selectedFile = null
            selectedUri = picked
            triggerAnalysis(null, picked)
        }
    }

    LaunchedEffect(audioFile, audioUri) {
        if (audioFile != null || audioUri != null) {
            triggerAnalysis(audioFile, audioUri)
        }
    }

    DspBottomSheetShell(
        title = "真假无损频谱鉴定",
        subtitle = "纯 Kotlin Radix-2 STFT + Hann 窗 · Inferno 时频声谱热力图",
        heightFraction = 0.88f,
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Track Header Card
            if (track != null) {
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
                            text = track.artist,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }

            // Action Buttons
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Button(
                    onClick = { filePicker.launch(arrayOf("audio/*")) },
                    enabled = !isAnalyzing,
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Default.AudioFile, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("选择本地音频鉴定")
                }
                if (selectedFile != null || selectedUri != null) {
                    OutlinedButton(
                        onClick = { triggerAnalysis(selectedFile, selectedUri) },
                        enabled = !isAnalyzing
                    ) {
                        Icon(Icons.Default.Refresh, contentDescription = "重新分析", modifier = Modifier.size(18.dp))
                    }
                }
            }

            // State Content
            when {
                isAnalyzing -> {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfacePill)
                            .padding(28.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        CircularProgressIndicator(color = colors.accentPrimary)
                        Text(
                            text = "正在执行 64 帧 Radix-2 STFT 频谱分析…",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }

                result != null -> {
                    val res = result!!
                    val accent = verdictAccentColor(res.verdict, colors.accentSecondary, colors.accentPrimary, colors.textSecondary)

                    // Verdict Card
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(accent.copy(alpha = 0.12f))
                            .border(0.9.dp, accent.copy(alpha = 0.42f), RoundedCornerShape(18.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                text = res.verdict.displayTitle,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = accent,
                                modifier = Modifier.weight(1f)
                            )
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(accent.copy(alpha = 0.2f))
                                    .padding(horizontal = 8.dp, vertical = 4.dp)
                            ) {
                                Text(
                                    text = String.format(Locale.US, "%.1f kHz", res.sampleRateHz / 1000.0),
                                    style = MaterialTheme.typography.labelSmall,
                                    fontFamily = FontFamily.Monospace,
                                    fontWeight = FontWeight.Bold,
                                    color = accent
                                )
                            }
                        }
                        Text(
                            text = res.verdict.summary,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            SpectrogramMetricChip(
                                label = "高频截止",
                                value = if (res.estimatedCutoffHz > 0) {
                                    String.format(Locale.US, "%.1f kHz", res.estimatedCutoffHz / 1000.0)
                                } else "--",
                                modifier = Modifier.weight(1f)
                            )
                            SpectrogramMetricChip(
                                label = "16-20k 均值",
                                value = String.format(Locale.US, "%.0f dB", res.energyAbove16kDb),
                                modifier = Modifier.weight(1f)
                            )
                            SpectrogramMetricChip(
                                label = "容器格式",
                                value = res.fileExtension.uppercase(Locale.US),
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }

                    // Inferno Heatmap with kHz Y-axis & dB colorbar
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfacePill)
                            .border(0.8.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                text = String.format(Locale.US, "时频声谱图 (0 – %.1f kHz)", res.nyquistHz / 1000.0),
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = "虚线：16k / 20kHz",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textTertiary
                            )
                        }

                        SpectrogramInfernoChart(
                            result = res,
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(230.dp)
                        )

                        // Time X-Axis
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 36.dp, end = 34.dp),
                            horizontalArrangement = Arrangement.SpaceBetween
                        ) {
                            Text("0:00", style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textTertiary)
                            Text(formatSecLabel(res.durationSec * 0.5), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textTertiary)
                            Text(formatSecLabel(res.durationSec), style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace, color = colors.textTertiary)
                        }
                    }
                }

                errorMessage != null -> {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfacePill)
                            .padding(22.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            Icons.Default.GraphicEq,
                            contentDescription = null,
                            tint = Color(0xFFF43F5E),
                            modifier = Modifier.size(34.dp)
                        )
                        Text(
                            text = errorMessage!!,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }

                else -> {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfacePill)
                            .padding(22.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            Icons.Default.GraphicEq,
                            contentDescription = null,
                            tint = colors.accentPrimary,
                            modifier = Modifier.size(34.dp)
                        )
                        Text(
                            text = "点击上方「选择本地音频鉴定」即可实时绘制 STFT 时频热力图并检测 16kHz / 19kHz / 20kHz / Hi-Res 高频截断。",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun SpectrogramMetricChip(
    label: String,
    value: String,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(12.dp))
            .background(colors.surfaceGlass)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        Text(label, style = MaterialTheme.typography.labelSmall, color = colors.textTertiary, maxLines = 1)
        Text(
            value,
            style = MaterialTheme.typography.labelLarge,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary,
            maxLines = 1
        )
    }
}

@Composable
private fun SpectrogramInfernoChart(
    result: SpectrogramAnalysisResult,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val nyquistKhz = (result.nyquistHz / 1000.0).toFloat()
    val axisTicks = remember(nyquistKhz) {
        val top = nyquistKhz
        listOf(top, top * 0.75f, top * 0.5f, top * 0.25f, 0f)
    }

    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically
    ) {
        // Y-axis kHz labels
        Column(
            modifier = Modifier
                .width(34.dp)
                .fillMaxSize()
                .padding(end = 4.dp),
            verticalArrangement = Arrangement.SpaceBetween,
            horizontalAlignment = Alignment.End
        ) {
            axisTicks.forEach { khz ->
                Text(
                    text = String.format(Locale.US, "%.0fk", khz),
                    fontSize = 9.sp,
                    fontFamily = FontFamily.Monospace,
                    color = colors.textTertiary
                )
            }
        }

        // Inferno Spectrogram Heatmap Canvas
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxSize()
                .clip(RoundedCornerShape(12.dp))
                .border(0.8.dp, colors.borderHairline, RoundedCornerShape(12.dp))
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                drawRect(Color(0xFF080614))
                val cols = result.columns
                val rows = cols.firstOrNull()?.size ?: 0
                if (cols.isEmpty() || rows == 0) return@Canvas

                val cellW = size.width / cols.size.toFloat()
                val cellH = size.height / rows.toFloat()

                for (cIdx in cols.indices) {
                    val col = cols[cIdx]
                    val x = cIdx * cellW
                    for (rIdx in 0 until rows) {
                        val (r, g, b) = LosslessSpectrogramAnalyzer.infernoColorRgb(col[rIdx])
                        val y = size.height - (rIdx + 1) * cellH
                        drawRect(
                            color = Color(r, g, b),
                            topLeft = Offset(x, y),
                            size = Size(cellW + 0.8f, cellH + 0.8f)
                        )
                    }
                }

                val dashEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 6f), 0f)
                val refLines = listOf(
                    16_000.0 to Color(0xFFFACC15),
                    20_000.0 to Color(0xFF22D3EE)
                )
                for ((hz, lineColor) in refLines) {
                    if (hz < result.nyquistHz) {
                        val y = size.height * (1f - (hz / result.nyquistHz).toFloat())
                        drawLine(
                            color = lineColor.copy(alpha = 0.88f),
                            start = Offset(0f, y),
                            end = Offset(size.width, y),
                            strokeWidth = 2f,
                            pathEffect = dashEffect
                        )
                    }
                }

                // Detected cutoff solid marker line
                if (result.estimatedCutoffHz > 0.0 && result.estimatedCutoffHz < result.nyquistHz) {
                    val cutY = size.height * (1f - (result.estimatedCutoffHz / result.nyquistHz).toFloat())
                    drawLine(
                        color = Color(0xFF34D399),
                        start = Offset(0f, cutY),
                        end = Offset(size.width, cutY),
                        strokeWidth = 2.5f
                    )
                }
            }
        }

        // Right dB Colorbar Legend
        Spacer(Modifier.width(6.dp))
        Column(
            modifier = Modifier
                .width(28.dp)
                .fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Text("0dB", fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = colors.textTertiary)
            Box(
                modifier = Modifier
                    .width(8.dp)
                    .weight(1f)
                    .padding(vertical = 3.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color(0xFFFFFC9E),
                                Color(0xFFF98E09),
                                Color(0xFFBB3754),
                                Color(0xFF57106E),
                                Color(0xFF080614)
                            )
                        )
                    )
            )
            Text("-96", fontSize = 8.sp, fontFamily = FontFamily.Monospace, color = colors.textTertiary)
        }
    }
}

private fun verdictAccentColor(
    verdict: LosslessAuthenticityVerdict,
    mint: Color,
    indigo: Color,
    neutral: Color
): Color = when (verdict) {
    LosslessAuthenticityVerdict.HI_RES_AUTHENTIC,
    LosslessAuthenticityVerdict.CD_LOSSLESS_AUTHENTIC -> mint
    LosslessAuthenticityVerdict.SUSPECTED_320K_TRANSCODE -> Color(0xFFF59E0B)
    LosslessAuthenticityVerdict.SUSPECTED_LOW_BITRATE_TRANSCODE -> Color(0xFFF43F5E)
    LosslessAuthenticityVerdict.LOSSY_SOURCE -> indigo
    LosslessAuthenticityVerdict.INCONCLUSIVE -> neutral
}

private fun formatSecLabel(seconds: Double): String {
    if (!seconds.isFinite() || seconds < 0) return "0:00"
    val total = seconds.toInt()
    return String.format(Locale.US, "%d:%02d", total / 60, total % 60)
}
