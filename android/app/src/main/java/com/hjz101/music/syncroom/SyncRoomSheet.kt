package com.hjz101.music.syncroom

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Casino
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import kotlin.math.abs

@Composable
fun SyncRoomSheet(
    service: SyncRoomService,
    currentTrack: Track?,
    currentPositionSec: Double,
    isPlaying: Boolean,
    onNotify: (String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val uiState by service.state.collectAsState()

    var nicknameDraft by remember(uiState.localDisplayName) { mutableStateOf(uiState.localDisplayName) }
    var roomCodeInput by remember { mutableStateOf(SyncRoomProtocol.generateRoomCode()) }
    var hostEndpointInput by remember { mutableStateOf("") }
    var relayUrlInput by remember { mutableStateOf("") }
    var showRelayOption by remember { mutableStateOf(false) }
    var chatDraft by remember { mutableStateOf("") }
    var isJoining by remember { mutableStateOf(false) }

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
                            text = if (uiState.isActive) "一起听 · #${uiState.roomCode}" else "一起听 · Sync Room",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "局域网实时同步曲目、播放状态、>1.2s 进度漂移校准与弹幕互动",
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

                if (uiState.isActive) {
                    // ---- Active Room Status Card ----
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
                            Icon(Icons.Default.Group, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = when (uiState.mode) {
                                    SyncRoomMode.HOSTING_LAN -> "房主模式 · ${uiState.members.size} 人在线"
                                    SyncRoomMode.JOINED_LAN -> "听众模式 · ${uiState.members.size} 人在线"
                                    SyncRoomMode.WEBSOCKET_RELAY -> "异地中继模式"
                                    SyncRoomMode.IDLE -> ""
                                },
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary,
                                modifier = Modifier.weight(1f)
                            )
                            OutlinedButton(
                                onClick = {
                                    service.leaveRoom()
                                    onNotify("已退出一起听房间")
                                },
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)
                            ) {
                                Text("退出")
                            }
                        }

                        uiState.hostAddressUrl?.let { addr ->
                            Text(
                                text = "房间地址：$addr · 6 位口令：${uiState.roomCode}",
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.accentPrimary
                            )
                        }

                        if (uiState.members.isNotEmpty()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                uiState.members.forEach { member ->
                                    AssistChip(
                                        onClick = {},
                                        label = {
                                            Text(if (member.isHost) "${member.name} (房主)" else member.name)
                                        }
                                    )
                                }
                            }
                        }

                        uiState.playback.track?.let { synced ->
                            val driftHint = uiState.lastDriftSeconds?.let { d ->
                                " · 偏差 ${"%.1f".format(abs(d))}s"
                            }.orEmpty()
                            Text(
                                text = "房间当前：${synced.title} - ${synced.artist} (${if (uiState.playback.isPlaying) "播放中" else "已暂停"}$driftHint)",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }

                        Button(
                            onClick = {
                                scope.launch {
                                    service.broadcastPlaybackState(currentTrack, isPlaying, currentPositionSec)
                                    onNotify("已同步当前曲目与播放进度")
                                }
                            },
                            enabled = currentTrack != null,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Icon(Icons.Default.Sync, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("立即同步当前曲目与进度给房间")
                        }
                    }

                    // ---- Live Emoji Reactions & Chat ----
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(
                            text = "实时互动与弹幕",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            listOf("🔥", "❤️", "🎵", "👏", "🥹").forEach { emoji ->
                                OutlinedButton(
                                    onClick = { scope.launch { service.sendChatMessage(emoji, isReaction = true) } },
                                    modifier = Modifier.weight(1f)
                                ) {
                                    Text(emoji)
                                }
                            }
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            OutlinedTextField(
                                value = chatDraft,
                                onValueChange = { chatDraft = it },
                                label = { Text("发一句听歌感受…") },
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                            IconButton(
                                onClick = {
                                    val msg = chatDraft
                                    chatDraft = ""
                                    scope.launch { service.sendChatMessage(msg, isReaction = false) }
                                },
                                enabled = chatDraft.isNotBlank()
                            ) {
                                Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "发送", tint = colors.accentPrimary)
                            }
                        }

                        uiState.chatMessages.asReversed().take(12).forEach { msg ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                Text(
                                    text = msg.senderName,
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.accentPrimary
                                )
                                Text(
                                    text = msg.text,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textPrimary,
                                    modifier = Modifier.weight(1f)
                                )
                            }
                        }
                    }
                } else {
                    // ---- Idle: Host or Join Room ----
                    OutlinedTextField(
                        value = nicknameDraft,
                        onValueChange = {
                            nicknameDraft = it
                            service.updateDisplayName(it)
                        },
                        label = { Text("我的昵称") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        OutlinedTextField(
                            value = roomCodeInput,
                            onValueChange = { roomCodeInput = it.uppercase().take(8) },
                            label = { Text("6 位房间口令") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        IconButton(onClick = { roomCodeInput = SyncRoomProtocol.generateRoomCode() }) {
                            Icon(Icons.Default.Casino, contentDescription = "随机口令", tint = colors.accentPrimary)
                        }
                    }

                    Button(
                        onClick = {
                            service.updateDisplayName(nicknameDraft)
                            service.startHostRoom(
                                roomCodeInput = roomCodeInput,
                                initialTrack = currentTrack,
                                initialPlaying = isPlaying,
                                initialPositionSec = currentPositionSec
                            ).onSuccess { url ->
                                onNotify("已开启一起听房间：$url")
                            }.onFailure { err ->
                                onNotify(err.message ?: "创建房间失败")
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Icon(Icons.Default.Podcasts, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("创建局域网房间（Host）")
                    }

                    // ---- Join LAN Host ----
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(
                            text = "加入局域网好友房间（Guest）",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                        OutlinedTextField(
                            value = hostEndpointInput,
                            onValueChange = { hostEndpointInput = it },
                            label = { Text("房主地址（如 192.168.1.25:8199）") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedButton(
                            onClick = {
                                service.updateDisplayName(nicknameDraft)
                                scope.launch {
                                    isJoining = true
                                    service.joinLanRoom(hostEndpointInput, roomCodeInput)
                                        .onSuccess { onNotify("已加入房间 #${it.roomCode}") }
                                        .onFailure { onNotify(it.message ?: "加入失败") }
                                    isJoining = false
                                }
                            },
                            enabled = hostEndpointInput.isNotBlank() && !isJoining,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(if (isJoining) "正在加入…" else "加入局域网房间")
                        }
                    }

                    // ---- Optional WebSocket Relay ----
                    TextButton(onClick = { showRelayOption = !showRelayOption }) {
                        Text(if (showRelayOption) "收起异地 WebSocket 中继" else "异地自定义 WebSocket 中继（可选）")
                    }
                    if (showRelayOption) {
                        OutlinedTextField(
                            value = relayUrlInput,
                            onValueChange = { relayUrlInput = it },
                            label = { Text("中继地址（wss://relay.example.com/ws）") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedButton(
                            onClick = {
                                service.updateDisplayName(nicknameDraft)
                                service.connectWebSocketRelay(relayUrlInput, roomCodeInput)
                                    .onSuccess { onNotify("正在连接中继房间") }
                                    .onFailure { onNotify(it.message ?: "中继地址无效") }
                            },
                            enabled = relayUrlInput.isNotBlank(),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text("通过中继连接房间 #$roomCodeInput")
                        }
                    }
                }
            }
        }
    }
}
