package com.hjz101.music.audiophile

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
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.HighQuality
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.dsp.DspPillChip
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.roundToInt

// ==================== 1. Hi-Res & DSD Decoder Inspector Sheet ====================

@Composable
fun HiResAndDsdInspectorSheet(
    options: DsdDecodeOptions,
    inspectedAudio: HiResAudioInspection?,
    cachedWavCount: Int = 0,
    onOptionsChange: (DsdDecodeOptions) -> Unit,
    onInspectLocalFile: () -> Unit = {},
    onClearDsdCache: () -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "Hi-Res 与 DSD64/128 软解实验室",
        subtitle = "64 阶 Blackman-Harris FIR 查找表 · DSF/DFF/APE/WavPack/Ogg 解析",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // DSD Target Sample Rate
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.HighQuality, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text("DSD 软解目标 PCM 采样率", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)
            }
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                DsdTargetSampleRate.entries.forEach { rate ->
                    DspPillChip(
                        label = rate.displayName,
                        selected = options.targetSampleRate == rate,
                        onClick = { onOptionsChange(options.copy(targetSampleRate = rate)) }
                    )
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(String.format("DSD +%.1f dB 补偿增益", options.gainBoostDb), style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.width(142.dp))
                Slider(
                    value = options.gainBoostDb.toFloat(),
                    onValueChange = { v -> onOptionsChange(options.copy(gainBoostDb = v.toDouble()).clamped()) },
                    valueRange = 0f..6f,
                    modifier = Modifier.weight(1f)
                )
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("软限幅防削波 (Tanh Soft Limiter)", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = options.softLimiterEnabled,
                    onCheckedChange = { onOptionsChange(options.copy(softLimiterEnabled = it)) }
                )
            }

            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                Button(onClick = onInspectLocalFile, modifier = Modifier.weight(1f)) {
                    Text("检测本地母带文件")
                }
                OutlinedButton(onClick = onClearDsdCache) {
                    Text("清空缓存 ($cachedWavCount)")
                }
            }

            // Inspected Audio Technical Card
            if (inspectedAudio != null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.accentPrimary.copy(alpha = 0.12f))
                        .border(0.8.dp, colors.accentPrimary.copy(alpha = 0.4f), RoundedCornerShape(16.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text(
                        "${inspectedAudio.formatName} · ${inspectedAudio.decodingTier.badge}",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary
                    )
                    val srText = String.format("%.1f kHz", inspectedAudio.sampleRateHz / 1000.0)
                    val bitText = inspectedAudio.bitsPerSample?.let { "$it-bit" } ?: "VBR"
                    val durText = inspectedAudio.durationSec?.let { String.format("%.1fs", it) } ?: "--"
                    Text(
                        "$srText · ${inspectedAudio.channels}ch · $bitText · 时长 $durText",
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.textPrimary
                    )
                    if (!inspectedAudio.title.isNullOrBlank()) {
                        Text(
                            "${inspectedAudio.title} - ${inspectedAudio.artist.orEmpty()}",
                            style = MaterialTheme.typography.labelMedium,
                            color = colors.textSecondary
                        )
                    }
                    if (inspectedAudio.extraSummary.isNotBlank()) {
                        Text(inspectedAudio.extraSummary, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                    }
                }
            }

            // Format Capability Matrix
            Text("Android 无损与发烧格式支持矩阵", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
            HiResFormatInspector.formatCatalog.forEach { entry ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.surfacePill)
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(entry.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                        Text(entry.tier.badge, style = MaterialTheme.typography.labelSmall, color = colors.accentPrimary)
                    }
                    Text(entry.specSummary, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

// ==================== 2. 4-Track AI Stems Mixer Sheet ====================

@Composable
fun StemsMixerLabSheet(
    mixer: FourTrackStemMixer,
    backendMode: StemsBackendMode,
    separationProgress: Float,
    isSeparating: Boolean,
    demucsServerUrl: String,
    demucsStatusText: String? = null,
    onBackendChange: (StemsBackendMode) -> Unit,
    onServerUrlChange: (String) -> Unit = {},
    onTestServerHealth: () -> Unit = {},
    onStartSeparate: () -> Unit,
    onDismiss: () -> Unit
) {
    val uiState by mixer.uiState.collectAsState()
    val colors = LocalXinranColors.current
    var urlInput by remember(demucsServerUrl) { mutableStateOf(demucsServerUrl) }

    DspBottomSheetShell(
        title = "AI 4 轨分轨混音台 (Stems Lab)",
        subtitle = "人声 / 鼓点 / 贝斯 / 伴奏 实时同步 Solo · Mute · 增益推子",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Backend selector
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                StemsBackendMode.entries.forEach { mode ->
                    DspPillChip(
                        label = if (mode == StemsBackendMode.INSTANT_ON_DEVICE_DSP) "端侧即时 DSP" else "自托管 Demucs",
                        selected = backendMode == mode,
                        onClick = { onBackendChange(mode) }
                    )
                }
            }

            if (backendMode == StemsBackendMode.SELF_HOSTED_DEMUCS) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        value = urlInput,
                        onValueChange = {
                            urlInput = it
                            onServerUrlChange(it)
                        },
                        label = { Text("Demucs 服务地址") },
                        singleLine = true,
                        modifier = Modifier.weight(1f)
                    )
                    OutlinedButton(onClick = onTestServerHealth) {
                        Text("测试")
                    }
                }
                if (!demucsStatusText.isNullOrBlank()) {
                    Text(demucsStatusText, style = MaterialTheme.typography.labelSmall, color = colors.accentSecondary)
                }
            }

            // Separate action & progress
            Button(
                onClick = onStartSeparate,
                enabled = !isSeparating,
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Default.GraphicEq, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(if (isSeparating) "分轨处理中 ${(separationProgress * 100).roundToInt()}%..." else "分离当前音频为 4 轨")
            }
            if (isSeparating) {
                LinearProgressIndicator(
                    progress = { separationProgress.coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                )
            }

            // 5 Studio Presets
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                StemsMixerPreset.entries.forEach { preset ->
                    DspPillChip(
                        label = preset.displayName,
                        selected = uiState.mixerState == preset.state,
                        onClick = { mixer.applyPreset(preset) }
                    )
                }
            }

            // Transport bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                IconButton(onClick = { if (uiState.isPlaying) mixer.pause() else mixer.play() }) {
                    Icon(
                        if (uiState.isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                        contentDescription = if (uiState.isPlaying) "暂停" else "播放",
                        tint = colors.accentPrimary
                    )
                }
                val dur = uiState.durationMs.coerceAtLeast(1L)
                Slider(
                    value = (uiState.positionMs.toFloat() / dur).coerceIn(0f, 1f),
                    onValueChange = { frac -> mixer.seekToMs((frac * dur).toLong()) },
                    modifier = Modifier.weight(1f)
                )
                Text(
                    "${uiState.positionMs / 1000}s / ${uiState.durationMs / 1000}s",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary
                )
            }

            // 4 Stem Console Strips
            StemTrackKind.entries.forEach { kind ->
                val ch = uiState.mixerState.channel(kind)
                val meter = uiState.stemMeters[kind] ?: 0f
                val stemColor = Color(kind.accentHex)
                val effGain = uiState.mixerState.effectiveGain(kind)

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfacePill)
                        .border(0.8.dp, if (ch.isSoloed) stemColor else colors.borderHairline, RoundedCornerShape(16.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(
                            modifier = Modifier
                                .size(10.dp)
                                .clip(RoundedCornerShape(5.dp))
                                .background(stemColor)
                        )
                        Text(
                            kind.displayName,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f)
                        )
                        Text(
                            "${(effGain * 100).roundToInt()}%",
                            style = MaterialTheme.typography.labelMedium,
                            color = colors.textSecondary
                        )
                        ConsoleToggleButton(
                            label = "S",
                            active = ch.isSoloed,
                            activeColor = Color(0xFFF59E0B),
                            onClick = { mixer.updateMixerState { it.toggleSolo(kind) } }
                        )
                        ConsoleToggleButton(
                            label = "M",
                            active = ch.isMuted,
                            activeColor = Color(0xFFEF4444),
                            onClick = { mixer.updateMixerState { it.toggleMute(kind) } }
                        )
                    }
                    LinearProgressIndicator(
                        progress = { meter.coerceIn(0f, 1f) },
                        color = stemColor,
                        modifier = Modifier.fillMaxWidth().height(5.dp).clip(RoundedCornerShape(3.dp))
                    )
                    Slider(
                        value = ch.gain,
                        onValueChange = { v -> mixer.updateMixerState { it.withGain(kind, v) } },
                        valueRange = 0f..1.5f
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun ConsoleToggleButton(
    label: String,
    active: Boolean,
    activeColor: Color,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = Modifier
            .size(30.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(if (active) activeColor else colors.backgroundBase.copy(alpha = 0.5f))
            .border(0.8.dp, if (active) activeColor else colors.borderHairline, RoundedCornerShape(8.dp))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Text(
            label,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.Bold,
            color = if (active) Color.White else colors.textSecondary
        )
    }
}
