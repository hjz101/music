package com.hjz101.music.hardware

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors

// ==================== 1. Beat Haptics Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun BeatHapticsSheet(
    engine: BeatHapticsEngine,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val cfg by engine.config.collectAsState()

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("节拍触觉反馈 (Beat Haptics)", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("启用低频节拍同步振动", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    Switch(checked = cfg.enabled, onCheckedChange = { engine.updateConfig(cfg.copy(enabled = it)) })
                }
                Text("触感风格", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    BeatHapticStyle.entries.forEach { st ->
                        FilterChip(
                            selected = cfg.style == st,
                            onClick = { engine.updateConfig(cfg.copy(style = st)) },
                            label = { Text(st.displayName) }
                        )
                    }
                }
                Text("振动强度：${(cfg.intensity * 100).toInt()}%", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                Slider(value = cfg.intensity, onValueChange = { engine.updateConfig(cfg.copy(intensity = it)) }, valueRange = 0.1f..1.0f)

                Text("触发灵敏度阈值：${(cfg.energyThreshold * 100).toInt()}%", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                Slider(value = cfg.energyThreshold, onValueChange = { engine.updateConfig(cfg.copy(energyThreshold = it)) }, valueRange = 0.25f..0.90f)

                Button(onClick = { engine.previewPulse() }, modifier = Modifier.fillMaxWidth()) {
                    Text("试振一次")
                }
            }
        }
    }
}

// ==================== 2. Ambient Sound Mixer Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AmbientSoundMixerSheet(
    mixer: AmbientSoundMixer,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val state by mixer.state.collectAsState()

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier
                    .padding(18.dp)
                    .heightIn(max = 600.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("五层白噪音混音器", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(if (state.isPlaying) "混音器播放中（可与音乐叠播）" else "已暂停", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    Switch(checked = state.isPlaying, onCheckedChange = { if (it) mixer.start() else mixer.stop() })
                }

                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    AmbientSoundMixer.PRESETS.forEach { preset ->
                        OutlinedButton(onClick = { mixer.applyPreset(preset) }) { Text(preset.name) }
                    }
                }

                Text("总音量：${(state.masterVolume * 100).toInt()}%", style = MaterialTheme.typography.labelLarge, color = colors.accentPrimary)
                Slider(value = state.masterVolume, onValueChange = { mixer.setMasterVolume(it) })

                AmbientLayer.entries.forEach { layer ->
                    val vol = state.layerVolumes[layer] ?: 0f
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfaceGlass)
                            .padding(horizontal = 12.dp, vertical = 8.dp)
                    ) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(layer.displayName, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                            Text("${(vol * 100).toInt()}%", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        }
                        Text(layer.subtitle, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Slider(value = vol, onValueChange = { mixer.setLayerVolume(layer, it) })
                    }
                }
            }
        }
    }
}

// ==================== 3. Music Alarm & Sleep Enhancement Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun MusicAlarmAndSleepSheet(
    service: MusicAlarmAndSleepService,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val alarm by service.alarm.collectAsState()
    val sleep by service.sleep.collectAsState()

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier
                    .padding(18.dp)
                    .heightIn(max = 620.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("渐入音乐闹钟与增强睡眠定时", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                // Gradual fade-in alarm section
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("音乐闹钟：${alarm.formattedTime()}", fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        Text("渐入 ${alarm.fadeInSeconds} 秒 · 目标音量 ${(alarm.targetVolume * 100).toInt()}%", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    Switch(checked = alarm.enabled, onCheckedChange = { service.updateAlarm(alarm.copy(enabled = it)) })
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { service.updateAlarm(alarm.copy(hour = (alarm.hour + 1) % 24)) }, modifier = Modifier.weight(1f)) { Text("小时 +1") }
                    OutlinedButton(onClick = { service.updateAlarm(alarm.copy(minute = (alarm.minute + 5) % 60)) }, modifier = Modifier.weight(1f)) { Text("分钟 +5") }
                }

                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    (1..7).forEach { day ->
                        val selected = day in alarm.repeatDays
                        FilterChip(
                            selected = selected,
                            onClick = {
                                val nextDays = if (selected) alarm.repeatDays - day else alarm.repeatDays + day
                                service.updateAlarm(alarm.copy(repeatDays = nextDays))
                            },
                            label = { Text("周${MusicAlarmAndSleepService.dayLabel(day)}") }
                        )
                    }
                }

                Text("渐入时长：${alarm.fadeInSeconds} 秒", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                Slider(
                    value = alarm.fadeInSeconds.toFloat(),
                    onValueChange = { service.updateAlarm(alarm.copy(fadeInSeconds = it.toInt())) },
                    valueRange = 10f..180f
                )

                Spacer(Modifier.height(6.dp))
                Text("睡眠定时增强（支持按曲目倒数与摇一摇延时）", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold, color = colors.textPrimary)

                val sleepStatus = when (sleep.mode) {
                    SleepTimerMode.OFF -> "当前未开启睡眠定时"
                    SleepTimerMode.MINUTES -> "倒计时剩余：${sleep.remainingSeconds / 60} 分 ${sleep.remainingSeconds % 60} 秒"
                    SleepTimerMode.TRACK_COUNTDOWN -> "曲目倒数：播放完剩余 ${sleep.remainingTracks} 首后停止"
                }
                Text(sleepStatus, style = MaterialTheme.typography.bodySmall, color = colors.accentPrimary)

                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(15, 30, 45, 60).forEach { mins ->
                        OutlinedButton(onClick = { service.startMinuteTimer(mins); onNotify("已设定 $mins 分钟睡眠定时") }) { Text("${mins}分") }
                    }
                    listOf(1, 3, 5).forEach { cnt ->
                        OutlinedButton(onClick = { service.startTrackCountdown(cnt); onNotify("已设定播完 $cnt 首后停止") }) { Text("播完${cnt}首") }
                    }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("摇一摇自动延长 ${sleep.shakeExtendMinutes} 分钟", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    Switch(checked = sleep.shakeToExtendEnabled, onCheckedChange = { service.setShakeToExtend(it) })
                }

                if (sleep.mode != SleepTimerMode.OFF) {
                    OutlinedButton(onClick = { service.cancelSleepTimer(); onNotify("已关闭睡眠定时") }, modifier = Modifier.fillMaxWidth()) {
                        Text("取消睡眠定时")
                    }
                }
            }
        }
    }
}

// ==================== 4. NFC Vinyl & URL Scheme Automation Sheet ====================

@Composable
fun NfcVinylAndUrlSchemeSheet(
    currentTrack: Track?,
    onExecuteRoute: (XinranUrlRoute) -> Unit,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var testSchemeUrl by remember {
        mutableStateOf(
            currentTrack?.let { NfcVinylLinkCodec.encodeUriString(NfcVinylLinkCodec.payloadForTrack(it)) }
                ?: "xinran://search?q=%E6%99%B4%E5%A4%A9&platform=tx"
        )
    }
    val parsedRoute = remember(testSchemeUrl) { XinranUrlSchemeRouter.parse(testSchemeUrl) }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier
                    .padding(18.dp)
                    .heightIn(max = 580.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("NFC 黑胶实体卡与 URL Scheme 自动化", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                if (currentTrack != null) {
                    val uri = remember(currentTrack) {
                        NfcVinylLinkCodec.encodeUriString(NfcVinylLinkCodec.payloadForTrack(currentTrack))
                    }
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text("当前曲目 NFC / 二维码载荷", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        Text(uri, style = MaterialTheme.typography.bodySmall, color = colors.accentPrimary)
                    }
                }

                OutlinedTextField(
                    value = testSchemeUrl,
                    onValueChange = { testSchemeUrl = it },
                    label = { Text("测试 xinran:// 链接") },
                    modifier = Modifier.fillMaxWidth()
                )
                Text(
                    text = parsedRoute?.summaryDescription() ?: "无法解析该链接（支持 play / search / playlist / import-plugin / theme / handoff / nfc）",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (parsedRoute != null) colors.accentSecondary else MaterialTheme.colorScheme.error
                )
                Button(
                    enabled = parsedRoute != null,
                    onClick = {
                        parsedRoute?.let {
                            onExecuteRoute(it)
                            onNotify("已触发路由：${it.summaryDescription()}")
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("立即执行 URL 路由") }
            }
        }
    }
}

// ==================== 5. Custom Player Gestures Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CustomPlayerGesturesSheet(
    store: CustomPlayerGesturesStore,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val cfg by store.config.collectAsState()

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier
                    .padding(18.dp)
                    .heightIn(max = 620.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("自定义播放页手势映射", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                PlayerGestureTrigger.entries.forEach { trigger ->
                    val currentAction = cfg.actionFor(trigger)
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfaceGlass)
                            .padding(10.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text("${trigger.displayName} · ${trigger.subtitle}", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            PlayerGestureAction.entries.forEach { action ->
                                FilterChip(
                                    selected = currentAction == action,
                                    onClick = { store.setAction(trigger, action) },
                                    label = { Text(action.displayName) }
                                )
                            }
                        }
                    }
                }

                OutlinedButton(onClick = { store.resetDefaults() }, modifier = Modifier.fillMaxWidth()) {
                    Text("恢复默认手势")
                }
            }
        }
    }
}
