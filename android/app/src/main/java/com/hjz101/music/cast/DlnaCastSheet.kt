package com.hjz101.music.cast

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Radar
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

@Composable
fun DlnaCastSheet(
    service: DlnaCastService,
    currentTrack: Track?,
    currentPositionSec: Double = 0.0,
    resolveStreamUrlForTrack: suspend (Track) -> String?,
    onNotify: (String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val uiState by service.state.collectAsState()

    var manualInput by remember { mutableStateOf("") }
    var volumeSlider by remember(uiState.remoteVolume) { mutableFloatStateOf(uiState.remoteVolume.toFloat()) }
    var seekSeconds by remember(currentPositionSec) { mutableFloatStateOf(currentPositionSec.toFloat().coerceAtLeast(0f)) }

    LaunchedEffect(Unit) {
        if (uiState.devices.isEmpty()) {
            service.scanLan()
        }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier
                    .padding(18.dp)
                    .heightIn(max = 660.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "DLNA / UPnP 局域网投屏",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "支持小爱音箱、Sonos、功放、电视等 UPnP MediaRenderer 设备",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                uiState.statusMessage?.let { msg ->
                    Text(msg, style = MaterialTheme.typography.bodySmall, color = colors.accentSecondary)
                }
                uiState.lastError?.let { err ->
                    Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }

                // ---- Active Renderer Controls ----
                uiState.activeDevice?.let { active ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Cast, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = "正在投屏：${active.name}",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary
                                )
                                uiState.castingTrackTitle?.let { t ->
                                    Text(t, style = MaterialTheme.typography.labelSmall, color = colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Button(
                                onClick = { scope.launch { service.play() } },
                                enabled = !uiState.isBusy,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.PlayArrow, contentDescription = "播放", modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("播放")
                            }
                            OutlinedButton(
                                onClick = { scope.launch { service.pause() } },
                                enabled = !uiState.isBusy,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.Pause, contentDescription = "暂停", modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("暂停")
                            }
                            OutlinedButton(
                                onClick = { scope.launch { service.stop() } },
                                enabled = !uiState.isBusy,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.Stop, contentDescription = "停止", modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("停止")
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            OutlinedButton(
                                onClick = {
                                    seekSeconds = (seekSeconds - 10f).coerceAtLeast(0f)
                                    scope.launch { service.seek(seekSeconds.toDouble()) }
                                },
                                enabled = !uiState.isBusy,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.Replay10, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("-10s")
                            }
                            Text(
                                text = DlnaProtocol.formatUpnpRelTime(seekSeconds.toDouble()),
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.textSecondary
                            )
                            OutlinedButton(
                                onClick = {
                                    seekSeconds += 10f
                                    scope.launch { service.seek(seekSeconds.toDouble()) }
                                },
                                enabled = !uiState.isBusy,
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.Forward10, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("+10s")
                            }
                        }

                        if (active.renderingControlUrl != null) {
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = "设备音量：${volumeSlider.roundToInt()}%",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textSecondary
                                )
                                Slider(
                                    value = volumeSlider,
                                    onValueChange = { volumeSlider = it },
                                    onValueChangeFinished = {
                                        scope.launch { service.setVolume(volumeSlider.roundToInt()) }
                                    },
                                    valueRange = 0f..100f
                                )
                            }
                        }
                    }
                }

                // ---- Discovery & Manual Add ----
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.surfaceGlass)
                        .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Button(
                        onClick = { scope.launch { service.scanLan() } },
                        enabled = !uiState.isScanning,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        if (uiState.isScanning) {
                            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(Icons.Default.Radar, contentDescription = null, modifier = Modifier.size(18.dp))
                        }
                        Spacer(Modifier.width(6.dp))
                        Text(if (uiState.isScanning) "正在扫描局域网…" else "自动扫描局域网 DLNA 设备")
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        OutlinedTextField(
                            value = manualInput,
                            onValueChange = { manualInput = it },
                            label = { Text("手动输入设备 IP 或 XML 地址") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedButton(
                            onClick = {
                                val target = manualInput
                                scope.launch {
                                    service.addManualDevice(target)
                                        .onSuccess {
                                            manualInput = ""
                                            onNotify("已添加设备「${it.name}」")
                                        }.onFailure { err ->
                                            onNotify(err.message ?: "探测失败")
                                        }
                                }
                            },
                            enabled = manualInput.isNotBlank() && !uiState.isScanning
                        ) {
                            Text("添加")
                        }
                    }
                }

                // ---- Available Renderers List ----
                Text(
                    text = "可用设备（${uiState.devices.size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary
                )

                if (uiState.devices.isEmpty()) {
                    Text(
                        text = "尚未发现局域网投屏设备，请确认与设备处于同一 Wi-Fi 并重试扫描或手动输入 IP。",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                } else {
                    uiState.devices.forEach { device ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(colors.surfaceGlass)
                                .border(1.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = device.name,
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = device.locationUrl,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            IconButton(onClick = { scope.launch { service.removeDevice(device.id) } }) {
                                Icon(Icons.Default.Delete, contentDescription = "移除", tint = colors.textSecondary)
                            }
                            Button(
                                onClick = {
                                    val track = currentTrack ?: return@Button
                                    scope.launch {
                                        val url = resolveStreamUrlForTrack(track)
                                        if (url.isNullOrBlank()) {
                                            onNotify("无法解析当前曲目的投屏音频地址")
                                            return@launch
                                        }
                                        service.castTrack(track, url, device)
                                            .onSuccess { onNotify("已投屏到「${device.name}」") }
                                            .onFailure { err -> onNotify(err.message ?: "投屏失败") }
                                    }
                                },
                                enabled = currentTrack != null && !uiState.isBusy
                            ) {
                                Text("投屏")
                            }
                        }
                    }
                }
            }
        }
    }
}
