package com.hjz101.music.scrobble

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
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.History
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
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
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
fun ScrobbleSettingsSheet(
    service: ScrobbleService,
    onNotify: (String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val uiState by service.state.collectAsState()

    var lbTokenDraft by remember { mutableStateOf("") }
    var lfmApiKeyDraft by remember { mutableStateOf("") }
    var lfmApiSecretDraft by remember { mutableStateOf("") }
    var lfmSessionKeyDraft by remember { mutableStateOf("") }
    var showMobileLogin by remember { mutableStateOf(false) }
    var lfmUsername by remember { mutableStateOf("") }
    var lfmPassword by remember { mutableStateOf("") }
    var isAuthenticating by remember { mutableStateOf(false) }

    val timeFormatter = remember {
        DateTimeFormatter.ofPattern("MM-dd HH:mm").withZone(ZoneId.systemDefault())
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
                            text = "听歌打卡（Scrobble）",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "单曲播放满 50% 或 4 分钟自动上报，密钥仅加密保存在本机",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                uiState.lastStatusMessage?.let { msg ->
                    Text(msg, style = MaterialTheme.typography.bodySmall, color = colors.accentSecondary)
                }
                uiState.lastError?.let { err ->
                    Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }

                // ---- ListenBrainz Card ----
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
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "ListenBrainz（推荐 · 免复杂授权）",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = if (uiState.hasListenBrainzToken) "已配置加密 Token" else "在 listenbrainz.org/settings 复制 User Token",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                        Switch(
                            checked = uiState.listenBrainzEnabled,
                            onCheckedChange = { enabled ->
                                scope.launch { service.setListenBrainzEnabled(enabled) }
                            },
                            enabled = uiState.hasListenBrainzToken
                        )
                    }

                    OutlinedTextField(
                        value = lbTokenDraft,
                        onValueChange = { lbTokenDraft = it },
                        label = {
                            Text(
                                if (uiState.hasListenBrainzToken) "输入新 Token 覆盖（留空保存可清除）"
                                else "粘贴 ListenBrainz User Token"
                            )
                        },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )

                    Button(
                        onClick = {
                            val draft = lbTokenDraft
                            lbTokenDraft = ""
                            scope.launch {
                                service.saveListenBrainzToken(draft)
                                onNotify(
                                    if (draft.isBlank()) "已清除 ListenBrainz Token"
                                    else "已保存 ListenBrainz Token"
                                )
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(if (lbTokenDraft.isBlank() && uiState.hasListenBrainzToken) "清除 ListenBrainz Token" else "保存 ListenBrainz Token")
                    }
                }

                // ---- Last.fm Card ----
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
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "Last.fm",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = if (uiState.hasLastFmCredentials) "已配置加密 API 凭证" else "支持直接填 Session Key 或账号密码换取",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                        Switch(
                            checked = uiState.lastFmEnabled,
                            onCheckedChange = { enabled ->
                                scope.launch { service.setLastFmEnabled(enabled) }
                            },
                            enabled = uiState.hasLastFmCredentials
                        )
                    }

                    OutlinedTextField(
                        value = lfmApiKeyDraft,
                        onValueChange = { lfmApiKeyDraft = it },
                        label = { Text("API Key") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = lfmApiSecretDraft,
                        onValueChange = { lfmApiSecretDraft = it },
                        label = { Text("Shared Secret") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = lfmSessionKeyDraft,
                        onValueChange = { lfmSessionKeyDraft = it },
                        label = { Text("Session Key (sk)") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )

                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = {
                                val k = lfmApiKeyDraft
                                val s = lfmApiSecretDraft
                                val sk = lfmSessionKeyDraft
                                lfmApiKeyDraft = ""
                                lfmApiSecretDraft = ""
                                lfmSessionKeyDraft = ""
                                scope.launch {
                                    service.saveLastFmCredentials(k, s, sk)
                                    onNotify(
                                        if (k.isBlank() || s.isBlank() || sk.isBlank()) "已清除 Last.fm 凭证"
                                        else "已保存 Last.fm 凭证"
                                    )
                                }
                            },
                            modifier = Modifier.weight(1f)
                        ) {
                            Text("保存凭证")
                        }
                        TextButton(onClick = { showMobileLogin = !showMobileLogin }) {
                            Text(if (showMobileLogin) "收起登录" else "密码换取 sk")
                        }
                    }

                    if (showMobileLogin) {
                        HorizontalDivider(color = colors.borderHairline)
                        OutlinedTextField(
                            value = lfmUsername,
                            onValueChange = { lfmUsername = it },
                            label = { Text("Last.fm 用户名") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedTextField(
                            value = lfmPassword,
                            onValueChange = { lfmPassword = it },
                            label = { Text("Last.fm 密码（仅用于换取 Session Key，不落盘）") },
                            visualTransformation = PasswordVisualTransformation(),
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        OutlinedButton(
                            onClick = {
                                scope.launch {
                                    isAuthenticating = true
                                    runCatching {
                                        service.authenticateLastFmMobileSession(
                                            apiKey = lfmApiKeyDraft,
                                            apiSecret = lfmApiSecretDraft,
                                            username = lfmUsername,
                                            password = lfmPassword
                                        )
                                    }.onSuccess { session ->
                                        lfmPassword = ""
                                        lfmApiKeyDraft = ""
                                        lfmApiSecretDraft = ""
                                        showMobileLogin = false
                                        onNotify("Last.fm 登录成功：${session.username}")
                                    }.onFailure { err ->
                                        onNotify(err.message ?: "Last.fm 登录失败")
                                    }
                                    isAuthenticating = false
                                }
                            },
                            enabled = !isAuthenticating && lfmApiKeyDraft.isNotBlank() && lfmApiSecretDraft.isNotBlank() && lfmUsername.isNotBlank() && lfmPassword.isNotBlank(),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            if (isAuthenticating) {
                                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                Spacer(Modifier.width(8.dp))
                            }
                            Text("通过 auth.getMobileSession 登录")
                        }
                    }
                }

                // ---- Offline Pending Queue ----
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
                        Text(
                            text = "离线打卡队列（${uiState.pendingEntries.size} 条待传）",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        if (uiState.pendingEntries.isNotEmpty()) {
                            IconButton(onClick = { scope.launch { service.clearPendingQueue() } }) {
                                Icon(Icons.Default.DeleteSweep, contentDescription = "清空队列", tint = colors.textSecondary)
                            }
                        }
                    }

                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = {
                                scope.launch {
                                    val sent = service.flushPendingQueue()
                                    onNotify(if (sent > 0) "已补传 $sent 条离线打卡记录" else "暂无可补传记录")
                                }
                            },
                            enabled = uiState.pendingEntries.isNotEmpty() && !uiState.isSyncing,
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            if (uiState.isSyncing) {
                                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                            } else {
                                Icon(Icons.Default.CloudUpload, contentDescription = null, modifier = Modifier.size(18.dp))
                            }
                            Spacer(Modifier.width(6.dp))
                            Text("立即补传离线队列")
                        }
                    }

                    uiState.pendingEntries.take(5).forEach { entry ->
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = "${entry.title} · ${entry.artist}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = "重试 ${entry.attempts} 次 · ${timeFormatter.format(Instant.ofEpochSecond(entry.listenedAtEpoch))}",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textTertiary
                                )
                            }
                        }
                    }
                }

                // ---- Recent History ----
                if (uiState.historyEntries.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(colors.surfaceGlass)
                            .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.History, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = "最近打卡记录（${uiState.historyEntries.size}）",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary,
                                modifier = Modifier.weight(1f)
                            )
                            TextButton(onClick = { scope.launch { service.clearHistory() } }) {
                                Text("清空")
                            }
                        }
                        uiState.historyEntries.take(8).forEach { item ->
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = "${item.title} - ${item.artist}",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    Text(
                                        text = "${item.services.joinToString(" / ")} · ${timeFormatter.format(Instant.ofEpochSecond(item.listenedAtEpoch))}",
                                        style = MaterialTheme.typography.labelSmall,
                                        color = colors.textSecondary
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
