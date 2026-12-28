package com.hjz101.music.sync

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.library.PlaylistFolder
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

// ==================== 1. Encrypted Backup Sheet ====================

@Composable
fun EncryptedBackupSheet(
    onExportEncrypted: (password: String, mode: BackupKdfMode) -> String,
    onExportPlain: () -> String,
    onImportFromPath: (filePath: String, password: String?) -> String,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var password by remember { mutableStateOf("") }
    var kdfMode by remember { mutableStateOf(BackupKdfMode.PBKDF2_HMAC_SHA256) }
    var importPath by remember { mutableStateOf("") }
    var lastStatus by remember { mutableStateOf<String?>(null) }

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
                    Text("AES-256-GCM 加密备份", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                Text("支持导出收藏、歌单、播放历史、歌词偏移与设置。v1 模式可直接与 iOS / macOS 互通解密。", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    BackupKdfMode.entries.forEach { mode ->
                        FilterChip(
                            selected = kdfMode == mode,
                            onClick = { kdfMode = mode },
                            label = { Text(mode.displayName) }
                        )
                    }
                }

                OutlinedTextField(
                    value = password,
                    onValueChange = { password = it },
                    label = { Text("备份加密 / 解密口令") },
                    visualTransformation = PasswordVisualTransformation(),
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = {
                            runCatching { onExportEncrypted(password, kdfMode) }
                                .onSuccess { msg -> lastStatus = msg; onNotify(msg) }
                                .onFailure { onNotify(it.message ?: "加密导出失败") }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("加密导出") }
                    OutlinedButton(
                        onClick = {
                            runCatching { onExportPlain() }
                                .onSuccess { msg -> lastStatus = msg; onNotify(msg) }
                                .onFailure { onNotify(it.message ?: "导出失败") }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("明文 JSON") }
                }

                OutlinedTextField(
                    value = importPath,
                    onValueChange = { importPath = it },
                    label = { Text("备份文件路径（.xinranbackup 或 .json）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedButton(
                    onClick = {
                        runCatching { onImportFromPath(importPath.trim(), password.takeIf { it.isNotBlank() }) }
                            .onSuccess { msg -> lastStatus = msg; onNotify(msg) }
                            .onFailure { onNotify(it.message ?: "导入失败") }
                    },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("从路径解密并恢复") }

                lastStatus?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = colors.accentPrimary) }
            }
        }
    }
}

// ==================== 2. CRDT Cloud Sync & Playback Handoff Sheet ====================

@Composable
fun IncrementalCloudSyncSheet(
    store: IncrementalCloudSyncStore,
    currentTrack: Track?,
    currentPositionSec: Double,
    isPlaying: Boolean,
    onResumeRemotePlayback: (LivePlaybackHandoffState) -> Unit,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit,
    localFavoritesProvider: (() -> List<Track>?)? = null,
    localPlaylistsProvider: (() -> List<UserPlaylist>?)? = null,
    localFoldersProvider: (() -> List<PlaylistFolder>?)? = null,
    onApplyCollections: (suspend (AppliedSyncCollections) -> Unit)? = null
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val config by store.config.collectAsState()
    val syncState by store.state.collectAsState()
    val remotePlayback by store.lastRemotePlayback.collectAsState()
    var busy by remember { mutableStateOf(false) }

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
                    Text("CRDT 云端增量同步与进度接力", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SyncTransportMode.entries.forEach { mode ->
                        FilterChip(
                            selected = config.transportMode == mode,
                            onClick = { store.updateConfig(config.copy(transportMode = mode)) },
                            label = { Text(mode.displayName) }
                        )
                    }
                }

                if (config.transportMode == SyncTransportMode.CUSTOM_SERVER) {
                    OutlinedTextField(
                        value = config.serverBaseUrl,
                        onValueChange = { store.updateConfig(config.copy(serverBaseUrl = it)) },
                        label = { Text("Cloudflare Worker / 自建同步地址") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = config.bearerToken,
                        onValueChange = { store.updateConfig(config.copy(bearerToken = it)) },
                        label = { Text("Bearer Token") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                } else {
                    OutlinedTextField(
                        value = config.webDavBaseUrl,
                        onValueChange = { store.updateConfig(config.copy(webDavBaseUrl = it)) },
                        label = { Text("WebDAV 服务器地址") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = config.webDavUsername,
                            onValueChange = { store.updateConfig(config.copy(webDavUsername = it)) },
                            label = { Text("用户名") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedTextField(
                            value = config.webDavPassword,
                            onValueChange = { store.updateConfig(config.copy(webDavPassword = it)) },
                            label = { Text("密码") },
                            visualTransformation = PasswordVisualTransformation(),
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                    }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("启用端到端加密（iOS/Android 互通）", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    Switch(
                        checked = config.e2eeEnabled,
                        onCheckedChange = { store.updateConfig(config.copy(e2eeEnabled = it)) }
                    )
                }
                if (config.e2eeEnabled) {
                    OutlinedTextField(
                        value = config.e2eePassphrase,
                        onValueChange = { store.updateConfig(config.copy(e2eePassphrase = it)) },
                        label = { Text("端到端同步口令") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                }

                Text(
                    "本地 CRDT 状态：收藏 ${syncState.activeFavoritesCount}（墓碑 ${syncState.deletedFavoritesCount}）· 歌单 ${syncState.activePlaylistsCount} · 设置 ${syncState.activeSettingsCount}",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        enabled = !busy,
                        onClick = {
                            scope.launch {
                                busy = true
                                runCatching {
                                    store.syncNow(
                                        localFavoritesProvider = localFavoritesProvider,
                                        localPlaylistsProvider = localPlaylistsProvider,
                                        localFoldersProvider = localFoldersProvider,
                                        onApplyCollections = onApplyCollections
                                    )
                                }
                                    .onSuccess { res ->
                                        onNotify("同步成功：新增收藏 ${res.addedFavorites}，移除 ${res.removedFavorites}，更新歌单 ${res.updatedPlaylists}")
                                    }
                                    .onFailure { onNotify(it.message ?: "同步失败") }
                                busy = false
                            }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("立即双向同步") }

                    OutlinedButton(
                        enabled = !busy && currentTrack != null,
                        onClick = {
                            val track = currentTrack ?: return@OutlinedButton
                            scope.launch {
                                busy = true
                                runCatching { store.pushLivePlayback(track, currentPositionSec, isPlaying) }
                                    .onSuccess { onNotify("已推送当前播放进度到云端") }
                                    .onFailure { onNotify(it.message ?: "推送失败") }
                                busy = false
                            }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("推送进度") }
                }

                OutlinedButton(
                    enabled = !busy,
                    onClick = {
                        scope.launch {
                            busy = true
                            runCatching { store.pullLivePlayback() }
                                .onSuccess { pb ->
                                    if (pb == null) onNotify("云端暂无其他设备的播放进度")
                                    else onNotify("发现「${pb.deviceName}」正在播放 ${pb.track.title} (${pb.formattedPosition})")
                                }
                                .onFailure { onNotify(it.message ?: "拉取失败") }
                            busy = false
                        }
                    },
                    modifier = Modifier.fillMaxWidth()
                ) { Text("拉取云端播放进度") }

                remotePlayback?.let { pb ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text("可接力设备：${pb.deviceName}", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        Text("${pb.track.title} - ${pb.track.artist} (${pb.formattedPosition})", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Button(onClick = { onResumeRemotePlayback(pb) }) { Text("从此处继续播放") }
                    }
                }
            }
        }
    }
}

// ==================== 3. LAN Device Handoff Sheet ====================

@Composable
fun LanDeviceHandoffSheet(
    service: LanDeviceHandoffService,
    currentTrack: Track?,
    currentPositionSec: Double,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val state by service.state.collectAsState()
    var manualEndpoint by remember { mutableStateOf("") }
    var targetPairCode by remember { mutableStateOf("") }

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
                    Text("局域网设备接力 (iOS/Mac/Android)", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(if (state.isRunning) "接收服务运行中：${state.localHost}:${state.boundPort}" else "接收服务未启动", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        Text("Bonjour / NSD 服务类型：_xinran-handoff._tcp.", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    Switch(
                        checked = state.isRunning,
                        onCheckedChange = { if (it) service.start() else service.stop() }
                    )
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("配对码校验（${state.pairCode}）", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = { service.regeneratePairCode() }) {
                        Icon(Icons.Default.Refresh, "刷新配对码", tint = colors.accentPrimary)
                    }
                    Switch(checked = state.requirePairCode, onCheckedChange = { service.setRequirePairCode(it) })
                }

                if (state.peers.isNotEmpty()) {
                    Text("已发现同局域网设备", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                    state.peers.forEach { peer ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.surfaceGlass)
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text("${peer.name} (${peer.role.displayName})", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                Text("${peer.host}:${peer.port}", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                            }
                            Button(
                                enabled = currentTrack != null,
                                onClick = {
                                    val tr = currentTrack ?: return@Button
                                    scope.launch {
                                        runCatching {
                                            service.sendCommand(peer.host, peer.port, HandoffCommand.HandoffPlay(tr, currentPositionSec, true), targetPairCode.takeIf { it.isNotBlank() })
                                        }.onSuccess { onNotify("已接力到 ${peer.name}：${it.message}") }
                                            .onFailure { onNotify("接力失败：${it.message}") }
                                    }
                                }
                            ) { Text("接力") }
                        }
                    }
                }

                OutlinedTextField(
                    value = manualEndpoint,
                    onValueChange = { manualEndpoint = it },
                    label = { Text("手动目标地址（如 192.168.1.20:8197）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = targetPairCode,
                    onValueChange = { targetPairCode = it },
                    label = { Text("目标设备配对码（可选）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = {
                            val ep = LanDeviceHandoffProtocol.parseManualEndpoint(manualEndpoint)
                            if (ep == null) {
                                onNotify("请输入合法的局域网 IP:Port")
                                return@OutlinedButton
                            }
                            scope.launch {
                                runCatching { service.sendCommand(ep.first, ep.second, HandoffCommand.Ping, targetPairCode.takeIf { it.isNotBlank() }) }
                                    .onSuccess { onNotify("连接成功：${it.device?.name ?: ep.first}") }
                                    .onFailure { onNotify("探测失败：${it.message}") }
                            }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("Ping 测试") }
                    Button(
                        enabled = currentTrack != null,
                        onClick = {
                            val ep = LanDeviceHandoffProtocol.parseManualEndpoint(manualEndpoint)
                            val tr = currentTrack
                            if (ep == null || tr == null) {
                                onNotify("请先播放曲目并输入合法局域网地址")
                                return@Button
                            }
                            scope.launch {
                                runCatching {
                                    service.sendCommand(ep.first, ep.second, HandoffCommand.HandoffPlay(tr, currentPositionSec, true), targetPairCode.takeIf { it.isNotBlank() })
                                }.onSuccess { onNotify("已发送接力：${it.message}") }
                                    .onFailure { onNotify("发送失败：${it.message}") }
                            }
                        },
                        modifier = Modifier.weight(1f)
                    ) { Text("发送到目标") }
                }

                state.lastEvent?.let { Text("最近事件：$it", style = MaterialTheme.typography.bodySmall, color = colors.accentPrimary) }
            }
        }
    }
}

// ==================== 4. LAN Web Remote & Big-Screen Lyrics Sheet ====================

@Composable
fun LanWebRemoteSheet(
    server: LanWebRemoteServer,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val state by server.state.collectAsState()

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier.padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("局域网网页遥控与大屏歌词", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary) }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(if (state.isRunning) "服务运行中" else "服务已停止", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        Text("同局域网浏览器可遥控切歌或全屏显示滚动歌词", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    Switch(checked = state.isRunning, onCheckedChange = { if (it) server.start() else server.stop() })
                }

                if (state.isRunning) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text("网页遥控器：${state.serverUrl}", fontWeight = FontWeight.Medium, color = colors.accentPrimary)
                        Text("大屏同步歌词：${state.lyricsUrl}", fontWeight = FontWeight.Medium, color = colors.accentSecondary)
                        Text("已处理请求：${state.handledRequests}${state.lastCommand?.let { " · 最近指令：$it" }.orEmpty()}", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("要求 4 位 PIN 鉴权（${state.pinCode}）", color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = { server.regeneratePin() }) {
                        Icon(Icons.Default.Refresh, "重新生成 PIN", tint = colors.accentPrimary)
                    }
                    Switch(checked = state.requirePin, onCheckedChange = { server.setRequirePin(it) })
                }

                state.lastError?.let {
                    Spacer(Modifier.height(2.dp))
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
            }
        }
    }
}
