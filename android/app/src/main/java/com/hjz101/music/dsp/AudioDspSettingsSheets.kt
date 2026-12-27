package com.hjz101.music.dsp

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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.SpatialAudioOff
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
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
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

// ==================== Shared Liquid Glass Sheet Container ====================

@Composable
internal fun DspBottomSheetShell(
    title: String,
    subtitle: String? = null,
    heightFraction: Float = 0.84f,
    onDismiss: () -> Unit,
    content: @Composable () -> Unit
) {
    val colors = LocalXinranColors.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.45f))
                .clickable(onClick = onDismiss),
            contentAlignment = Alignment.BottomCenter
        ) {
            LiquidGlassCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .fillMaxSize(heightFraction)
                    .clickable(enabled = false) {},
                cornerRadius = 28.dp,
                strong = true,
                enableAgsl = true
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .navigationBarsPadding()
                        .padding(horizontal = 18.dp, vertical = 14.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = title,
                                style = MaterialTheme.typography.titleLarge,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            if (!subtitle.isNullOrBlank()) {
                                Text(
                                    text = subtitle,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                        IconButton(onClick = onDismiss) {
                            Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                        content()
                    }
                }
            }
        }
    }
}

@Composable
internal fun DspPillChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) colors.accentPrimary else colors.surfacePill)
            .border(
                width = 0.8.dp,
                color = if (selected) colors.accentPrimary else colors.borderHairline,
                shape = RoundedCornerShape(16.dp)
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp)
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            color = if (selected) Color.White else colors.textPrimary
        )
    }
}

// ==================== 1. Interactive 10-Band Parametric EQ + Crossfeed/Balance/Mono ====================

@Composable
fun ParametricEqAndSpatialSheet(
    processor: XinranAudioProcessor,
    onDismiss: () -> Unit
) {
    val config by processor.config.collectAsState()
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "专业 10 段参量均衡与声场",
        subtitle = "RBJ Biquad 滤波 · Bauer/bs2b 交叉馈送 · 声道平衡",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Master EQ switch + Preamp
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Default.GraphicEq, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text(
                    "启用 10 段参量 EQ",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary,
                    modifier = Modifier.weight(1f)
                )
                Switch(
                    checked = config.eqEnabled,
                    onCheckedChange = { enabled ->
                        processor.updateConfig { it.copy(eqEnabled = enabled) }
                    }
                )
            }

            // Live EQ Frequency Response Curve Canvas
            val curvePoints = remember(config.bands, config.autoEqProfile, config.eqEnabled) {
                val steps = 64
                val logMin = ln(20.0)
                val logMax = ln(20_000.0)
                List(steps) { idx ->
                    val freq = kotlin.math.exp(logMin + (logMax - logMin) * idx / (steps - 1))
                    processor.compositeEqMagnitudeDb(freq).toFloat().coerceIn(-15f, 15f)
                }
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(110.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                    .padding(10.dp)
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val midY = size.height * 0.5f
                    drawLine(
                        color = colors.borderHairline,
                        start = Offset(0f, midY),
                        end = Offset(size.width, midY),
                        strokeWidth = 1.5f
                    )
                    val path = Path()
                    curvePoints.forEachIndexed { idx, db ->
                        val x = size.width * idx / (curvePoints.size - 1).coerceAtLeast(1)
                        val y = midY - (db / 15f) * (size.height * 0.44f)
                        if (idx == 0) path.moveTo(x, y) else path.lineTo(x, y)
                    }
                    drawPath(
                        path = path,
                        color = colors.accentPrimary,
                        style = Stroke(width = 3.5f, cap = StrokeCap.Round)
                    )
                }
            }

            // Presets row
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                ParametricEqPreset.entries.filter { it != ParametricEqPreset.CUSTOM }.forEach { preset ->
                    DspPillChip(
                        label = preset.displayName,
                        selected = config.eqPreset == preset,
                        onClick = {
                            processor.updateConfig {
                                it.copy(
                                    eqEnabled = true,
                                    eqPreset = preset,
                                    bands = ParametricEqPreset.defaultBands(preset)
                                )
                            }
                        }
                    )
                }
            }

            // 10-band gain sliders
            config.bands.forEachIndexed { idx, band ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = ParametricEqPreset.ISO_10_LABELS.getOrElse(idx) { "${band.frequencyHz.toInt()}" },
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.textSecondary,
                        modifier = Modifier.width(36.dp)
                    )
                    Slider(
                        value = band.gainDb.toFloat(),
                        onValueChange = { newGain ->
                            processor.updateConfig { cur ->
                                val nextBands = cur.bands.toMutableList()
                                if (idx in nextBands.indices) {
                                    nextBands[idx] = nextBands[idx].copy(gainDb = newGain.toDouble()).clamped()
                                }
                                cur.copy(eqEnabled = true, eqPreset = ParametricEqPreset.CUSTOM, bands = nextBands)
                            }
                        },
                        valueRange = -12f..12f,
                        modifier = Modifier.weight(1f)
                    )
                    Text(
                        text = String.format("%+.1fdB", band.gainDb),
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textPrimary,
                        modifier = Modifier.width(52.dp)
                    )
                }
            }

            // AutoEQ Headphone Compensation
            Text(
                "耳机 Harman AutoEQ 补偿",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                color = colors.textPrimary
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                HeadphoneAutoEqProfile.entries.forEach { hp ->
                    DspPillChip(
                        label = hp.displayName,
                        selected = config.autoEqProfile == hp,
                        onClick = { processor.updateConfig { it.copy(autoEqProfile = hp) } }
                    )
                }
            }

            // Bauer / bs2b Crossfeed 4 presets
            Text(
                "Bauer / bs2b 耳机交叉馈送 (Crossfeed)",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                color = colors.textPrimary
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                CrossfeedPreset.entries.forEach { cf ->
                    DspPillChip(
                        label = cf.displayName,
                        selected = config.crossfeedPreset == cf,
                        onClick = { processor.updateConfig { it.copy(crossfeedPreset = cf) } }
                    )
                }
            }

            // Preamp & Channel Balance
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("前级增益", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.width(72.dp))
                Slider(
                    value = config.preampDb,
                    onValueChange = { v -> processor.updateConfig { it.copy(preampDb = v) } },
                    valueRange = -12f..12f,
                    modifier = Modifier.weight(1f)
                )
                Text(String.format("%+.1fdB", config.preampDb), style = MaterialTheme.typography.labelSmall, color = colors.textSecondary, modifier = Modifier.width(52.dp))
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("左右平衡", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.width(72.dp))
                Slider(
                    value = config.channelBalance,
                    onValueChange = { v -> processor.updateConfig { it.copy(channelBalance = v) } },
                    valueRange = -1f..1f,
                    modifier = Modifier.weight(1f)
                )
                val balLabel = when {
                    config.channelBalance < -0.05f -> "L ${(-config.channelBalance * 100).roundToInt()}%"
                    config.channelBalance > 0.05f -> "R ${(config.channelBalance * 100).roundToInt()}%"
                    else -> "居中"
                }
                Text(balLabel, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary, modifier = Modifier.width(52.dp))
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("单声道混音 (Mono Downmix)", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = config.monoDownmix,
                    onCheckedChange = { m -> processor.updateConfig { it.copy(monoDownmix = m) } }
                )
            }
            Spacer(Modifier.height(12.dp))
        }
    }
}

// ==================== 2. Batch LUFS / ReplayGain Scanner Sheet ====================

@Composable
fun BatchLufsScannerSheet(
    store: ReplayGainStore,
    scanProgress: BatchScanProgress,
    onStartBatchScan: () -> Unit,
    onClearMeasurements: () -> Unit,
    onDismiss: () -> Unit
) {
    val settings by store.settings.collectAsState()
    val measurements by store.trackMeasurements.collectAsState()
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "EBU R128 响度均衡与批量扫描",
        subtitle = "ITU-R BS.1770 K-加权集成响度 · 专辑/单曲 ReplayGain",
        onDismiss = onDismiss
    ) {
        Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ReplayGainMode.entries.forEach { mode ->
                    DspPillChip(
                        label = mode.displayName,
                        selected = settings.mode == mode,
                        onClick = { store.updateSettings { it.copy(mode = mode) } }
                    )
                }
            }

            Text("目标响度 (Target LUFS)", style = MaterialTheme.typography.titleSmall, color = colors.textPrimary)
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                LoudnessSettings.SUPPORTED_PRESETS.forEach { target ->
                    DspPillChip(
                        label = "${target.toInt()} LUFS",
                        selected = kotlin.math.abs(settings.targetLufs - target) < 0.25,
                        onClick = { store.updateSettings { it.copy(targetLufs = target) } }
                    )
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("削波峰值保护 (Prevent Clipping)", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = settings.preventClipping,
                    onCheckedChange = { v -> store.updateSettings { it.copy(preventClipping = v) } }
                )
            }

            if (scanProgress.isRunning) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        "正在扫描 (${scanProgress.completedCount}/${scanProgress.totalCount})：${scanProgress.currentTitle}",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.accentPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    LinearProgressIndicator(
                        progress = { scanProgress.fraction },
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp))
                    )
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(
                    onClick = onStartBatchScan,
                    enabled = !scanProgress.isRunning,
                    modifier = Modifier.weight(1f)
                ) {
                    Text(if (scanProgress.isRunning) "扫描中..." else "开始批量扫描本地曲库")
                }
                OutlinedButton(onClick = onClearMeasurements) {
                    Text("清空记录")
                }
            }

            Text(
                "已分析曲目（${measurements.size}）",
                style = MaterialTheme.typography.titleSmall,
                color = colors.textSecondary
            )

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(measurements.entries.toList(), key = { it.key }) { (key, m) ->
                    val gainDb = m.computeGainDb(settings.targetLufs, settings.preventClipping)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfacePill)
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(key, style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(
                                String.format("%.1f LUFS · 峰值 %.1f dBTP", m.integratedLufs, m.truePeakDbtp),
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                        Text(
                            String.format("%+.1f dB", gainDb),
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.accentPrimary
                        )
                    }
                }
            }
        }
    }
}

// ==================== 3. Per-Device Audio Profiles Sheet ====================

@Composable
fun DeviceAudioProfilesSheet(
    store: DeviceAudioProfileStore,
    activeRoute: AudioOutputRoute,
    currentConfig: DspConfig,
    onApplyProfile: (DeviceAudioProfile) -> Unit,
    onDismiss: () -> Unit
) {
    val profiles by store.profiles.collectAsState()
    val autoSwitch by store.autoSwitchEnabled.collectAsState()
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "按音频输出设备独立配置",
        subtitle = "蓝牙 A2DP / 有线耳机 / USB DAC / 本机扬声器自动记忆与切换",
        onDismiss = onDismiss
    ) {
        Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.accentPrimary.copy(alpha = 0.14f))
                    .padding(14.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Default.Headphones, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text("当前输出路由", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                    Text(
                        "${activeRoute.deviceName} (${activeRoute.routeType.displayName})",
                        style = MaterialTheme.typography.bodyLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("切换设备时自动恢复对应 DSP 方案", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(checked = autoSwitch, onCheckedChange = { store.setAutoSwitchEnabled(it) })
            }

            Button(
                onClick = { store.saveProfile(activeRoute, currentConfig) },
                modifier = Modifier.fillMaxWidth()
            ) {
                Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("将当前 DSP 参数保存至「${activeRoute.deviceName}」")
            }

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(profiles, key = { it.routeKey }) { profile ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfacePill)
                            .clickable { onApplyProfile(profile) }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(profile.displayName, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                            Text(
                                "${profile.routeType.displayName} · EQ ${profile.dspConfig.eqPreset.displayName} · ${profile.dspConfig.crossfeedPreset.displayName}",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                        IconButton(onClick = { store.deleteProfile(profile.routeKey) }) {
                            Icon(Icons.Default.Delete, contentDescription = "删除", tint = colors.textTertiary)
                        }
                    }
                }
            }
        }
    }
}

// ==================== 4. Pitch Shift & A-B Repeat Sheet ====================

@Composable
fun PitchAndAbRepeatSheet(
    store: PlaybackPrecisionStore,
    currentTrackKey: String,
    currentPositionMs: Long,
    trackDurationMs: Long,
    onApplyPitch: (PitchShiftConfig) -> Unit,
    onSeekToMs: (Long) -> Unit,
    onDismiss: () -> Unit
) {
    val pitch by store.pitchShift.collectAsState()
    val abPhase by store.abPhase.collectAsState()
    val silence by store.silenceTrim.collectAsState()
    val bookmarksMap by store.bookmarksByTrack.collectAsState()
    val bookmarks = bookmarksMap[currentTrackKey].orEmpty()
    val colors = LocalXinranColors.current

    DspBottomSheetShell(
        title = "升降调 · A-B 复读与副歌书签",
        subtitle = "独立 ±12 半音变调 · 精确微调循环 · 静音修剪",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // Pitch shift
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Tune, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                Text("变调 (${pitch.formattedLabel()})", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                OutlinedButton(onClick = {
                    store.resetPitchShift()
                    onApplyPitch(PitchShiftConfig())
                }) {
                    Text("归零")
                }
            }
            Slider(
                value = pitch.semitones.toFloat(),
                onValueChange = { v ->
                    val s = v.roundToInt()
                    store.setPitchShift(s, pitch.cents)
                    onApplyPitch(PitchShiftConfig(s, pitch.cents))
                },
                valueRange = -12f..12f,
                steps = 23
            )

            // A-B Repeat
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Repeat, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(8.dp))
                val statusText = when (val p = abPhase) {
                    is AbRepeatPhase.Idle -> "A-B 复读：未开启"
                    is AbRepeatPhase.MarkASet -> "已设起点 A：${formatMs(p.startMs)}"
                    is AbRepeatPhase.Looping -> "循环中：${formatMs(p.startMs)} → ${formatMs(p.endMs)}（第 ${p.completedLoops + 1} 次）"
                }
                Text(statusText, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                Button(onClick = { store.markA(currentPositionMs) }, modifier = Modifier.weight(1f)) { Text("设起点 A") }
                Button(onClick = { store.markB(currentPositionMs) }, modifier = Modifier.weight(1f)) { Text("设终点 B") }
                OutlinedButton(onClick = { store.resetAb() }) { Text("清除") }
            }
            if (abPhase is AbRepeatPhase.Looping) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(onClick = { store.nudgeA(-500L, trackDurationMs) }, modifier = Modifier.weight(1f)) { Text("A -0.5s") }
                    OutlinedButton(onClick = { store.nudgeA(500L, trackDurationMs) }, modifier = Modifier.weight(1f)) { Text("A +0.5s") }
                    OutlinedButton(onClick = { store.nudgeB(-500L, trackDurationMs) }, modifier = Modifier.weight(1f)) { Text("B -0.5s") }
                    OutlinedButton(onClick = { store.nudgeB(500L, trackDurationMs) }, modifier = Modifier.weight(1f)) { Text("B +0.5s") }
                }
            }

            // Chorus bookmarks
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("副歌 / 高潮书签 (${bookmarks.size})", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                OutlinedButton(onClick = {
                    store.addChorusBookmark(currentTrackKey, "副歌 @ ${formatMs(currentPositionMs)}", currentPositionMs)
                }) {
                    Text("标记当前点")
                }
            }
            bookmarks.forEach { bm ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.surfacePill)
                        .clickable { onSeekToMs(bm.startMs) }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(bm.label, style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    Text(formatMs(bm.startMs), style = MaterialTheme.typography.labelMedium, color = colors.accentPrimary)
                    IconButton(onClick = { store.removeChorusBookmark(currentTrackKey, bm.id) }) {
                        Icon(Icons.Default.Delete, contentDescription = "移除", tint = colors.textTertiary, modifier = Modifier.size(18.dp))
                    }
                }
            }

            // Silence trim
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("静音修剪门限 (Silence Trimmer)", style = MaterialTheme.typography.bodyMedium, color = colors.textPrimary, modifier = Modifier.weight(1f))
                Switch(
                    checked = silence.enabled,
                    onCheckedChange = { e -> store.updateSilenceTrim { it.copy(enabled = e) } }
                )
            }
            if (silence.enabled) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("阈值 ${silence.thresholdDb.toInt()} dB", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(84.dp))
                    Slider(
                        value = silence.thresholdDb,
                        onValueChange = { v -> store.updateSilenceTrim { it.copy(thresholdDb = v) } },
                        valueRange = -65f..-25f,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

// ==================== 5. Convolver & Spatial Head-Tracking Sheet ====================

@Composable
fun ConvolverAndHeadTrackingSheet(
    processor: XinranAudioProcessor,
    headTrackingService: HeadTrackingSpatialService,
    onPickCustomWavIr: () -> Unit = {},
    onDismiss: () -> Unit
) {
    val config by processor.config.collectAsState()
    val htState by headTrackingService.state.collectAsState()
    val colors = LocalXinranColors.current

    val irEnvelope = remember(config.convolverPreset) {
        if (config.convolverPreset == BuiltInIrPreset.OFF) List(40) { 0f }
        else BuiltInIrSynthesizer.synthesize(config.convolverPreset, 48_000).envelopePreview(40)
    }

    DspBottomSheetShell(
        title = "卷积混响与双耳头部追踪",
        subtitle = "分区 FFT IR 脉冲卷积 · Android Spatializer · ITD/ILD 实时定位",
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("声学空间脉冲响应 (IR Convolver)", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                (listOf(BuiltInIrPreset.OFF) + BuiltInIrPreset.builtInSpaces).forEach { preset ->
                    DspPillChip(
                        label = preset.displayName,
                        selected = config.convolverPreset == preset,
                        onClick = { processor.updateConfig { it.copy(convolverPreset = preset) } }
                    )
                }
                DspPillChip(
                    label = "导入 WAV IR",
                    selected = config.convolverPreset == BuiltInIrPreset.CUSTOM_WAV,
                    onClick = onPickCustomWavIr
                )
            }

            // IR Decay Envelope Preview
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(72.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(colors.surfacePill)
                    .padding(horizontal = 10.dp, vertical = 8.dp)
            ) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val barW = size.width / irEnvelope.size.coerceAtLeast(1)
                    irEnvelope.forEachIndexed { idx, amp ->
                        val h = (size.height * amp).coerceAtLeast(2f)
                        val x = idx * barW + barW * 0.5f
                        drawLine(
                            color = colors.accentSecondary,
                            start = Offset(x, size.height),
                            end = Offset(x, size.height - h),
                            strokeWidth = (barW * 0.65f).coerceAtLeast(2f),
                            cap = StrokeCap.Round
                        )
                    }
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("干湿比 ${(config.convolverWetMix * 100).roundToInt()}%", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(88.dp))
                Slider(
                    value = config.convolverWetMix,
                    onValueChange = { v -> processor.updateConfig { it.copy(convolverWetMix = v) } },
                    valueRange = 0f..0.85f,
                    modifier = Modifier.weight(1f)
                )
            }

            // Spatializer & Head Tracking Section
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(colors.surfacePill)
                    .padding(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Default.SpatialAudioOff, contentDescription = null, tint = colors.accentPrimary)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text("双耳头部追踪声场", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                    Text(htState.spatializer.immersiveLevelLabel, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                }
                Switch(
                    checked = htState.isTrackingActive,
                    onCheckedChange = { enable ->
                        if (enable) headTrackingService.startTracking() else headTrackingService.stopTracking()
                    }
                )
            }

            // Live Head Orientation Radar
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Canvas(modifier = Modifier.size(92.dp)) {
                    val center = Offset(size.width / 2f, size.height / 2f)
                    val r = size.minDimension * 0.44f
                    drawCircle(color = colors.borderHairline, radius = r, center = center, style = Stroke(width = 2f))
                    val rad = (htState.liveYawDeg - 90f) * PI / 180.0
                    val tip = Offset(center.x + (cos(rad) * r).toFloat(), center.y + (sin(rad) * r).toFloat())
                    drawLine(color = colors.accentPrimary, start = center, end = tip, strokeWidth = 5f, cap = StrokeCap.Round)
                    drawCircle(color = colors.accentSecondary, radius = 6f, center = tip)
                }
                Column(modifier = Modifier.weight(1f).padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(htState.statusMessage, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    Text(
                        String.format("偏航 Yaw: %+.1f° · 俯仰 Pitch: %+.1f°", htState.liveYawDeg, htState.livePitchDeg),
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.textPrimary
                    )
                    Button(
                        onClick = { headTrackingService.recenter() },
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accentPrimary)
                    ) {
                        Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("重新居中校准")
                    }
                }
            }

            // Manual Yaw Preview Slider
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("手动偏航测试", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary, modifier = Modifier.width(88.dp))
                Slider(
                    value = htState.liveYawDeg,
                    onValueChange = { yaw -> headTrackingService.setManualPose(yaw, htState.livePitchDeg) },
                    valueRange = -90f..90f,
                    modifier = Modifier.weight(1f)
                )
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

private fun formatMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val m = totalSec / 60L
    val s = totalSec % 60L
    return String.format("%02d:%02d", m, s)
}
