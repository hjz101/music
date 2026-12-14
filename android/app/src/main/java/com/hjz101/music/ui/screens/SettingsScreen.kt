package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.ui.components.LiquidGlassCapabilities
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.LocalXinranColors
import java.io.File

@Composable
fun SettingsScreen(
    plugins: List<InstalledPlugin>,
    appearanceMode: AppearanceMode,
    shakeToSkipEnabled: Boolean,
    pluginConfigDir: File,
    bottomPadding: Dp,
    onAppearanceChange: (AppearanceMode) -> Unit,
    onToggleShakeToSkip: (Boolean) -> Unit,
    onOpenRemoteLibrary: () -> Unit,
    onOpenWiFiTransfer: () -> Unit,
    onOpenLibraryMaintenance: () -> Unit,
    onOpenLosslessTranscode: () -> Unit,
    onPickJsPluginFile: () -> Unit,
    onImportPluginUrl: (String) -> Unit,
    onDeletePlugin: (String) -> Unit,
    onNotify: (String) -> Unit
) {
    val colors = LocalXinranColors.current
    var showUrlDialog by remember { mutableStateOf(false) }
    var urlInput by remember { mutableStateOf("") }
    var editingPlugin by remember { mutableStateOf<InstalledPlugin?>(null) }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 14.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Column(Modifier.padding(horizontal = 4.dp)) {
                Text(
                    text = "SETTINGS",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.accentPrimary,
                    fontWeight = FontWeight.Bold
                )
                Text(
                    text = "设置与扩展能力",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
            }
        }

        // Appearance & Liquid Glass engine card
        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 22.dp,
                strong = false
            ) {
                Column(Modifier.padding(16.dp)) {
                    Text(
                        text = "外观与液态玻璃材质",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = LiquidGlassCapabilities.tierSummary,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                    Spacer(Modifier.height(12.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        AppearanceMode.entries.forEach { mode ->
                            val selected = appearanceMode == mode
                            Row(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(if (selected) colors.accentInk else colors.surfacePill)
                                    .border(
                                        0.75.dp,
                                        if (selected) Color.Transparent else colors.borderHairline,
                                        CircleShape
                                    )
                                    .clickable { onAppearanceChange(mode) }
                                    .padding(vertical = 10.dp),
                                horizontalArrangement = Arrangement.Center
                            ) {
                                Text(
                                    text = mode.label,
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (selected) colors.accentInkForeground else colors.textPrimary
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(12.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "摇一摇切歌",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = "轻晃手机立即切到下一首（防误触冷却 1.8 秒）",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary
                            )
                        }
                        Switch(
                            checked = shakeToSkipEnabled,
                            onCheckedChange = onToggleShakeToSkip
                        )
                    }
                }
            }
        }

        // Cloud, LAN Transfer, Backup & Lossless Tools
        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 22.dp
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text(
                        text = "云端曲库、传歌与工具箱",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(
                            onClick = onOpenRemoteLibrary,
                            modifier = Modifier.weight(1f),
                            shape = CircleShape
                        ) { Text("WebDAV / NAS", color = colors.textPrimary, maxLines = 1) }
                        OutlinedButton(
                            onClick = onOpenWiFiTransfer,
                            modifier = Modifier.weight(1f),
                            shape = CircleShape
                        ) { Text("Wi-Fi 传歌", color = colors.textPrimary, maxLines = 1) }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(
                            onClick = onOpenLibraryMaintenance,
                            modifier = Modifier.weight(1f),
                            shape = CircleShape
                        ) { Text("M3U / 备份维护", color = colors.textPrimary, maxLines = 1) }
                        OutlinedButton(
                            onClick = onOpenLosslessTranscode,
                            modifier = Modifier.weight(1f),
                            shape = CircleShape
                        ) { Text("无损 WAV 转码", color = colors.textPrimary, maxLines = 1) }
                    }
                }
            }
        }

        // Plugin import actions
        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 22.dp
            ) {
                Column(Modifier.padding(16.dp)) {
                    Text(
                        text = "外部音源插件（QuickJS 共享运行时）",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "支持 MusicFree / LX / QT 单个 .js，或 MusicFree plugins.json 订阅链接一键批量导入",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(
                            onClick = onPickJsPluginFile,
                            modifier = Modifier.weight(1f),
                            shape = CircleShape,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = colors.accentInk,
                                contentColor = colors.accentInkForeground
                            )
                        ) {
                            Text("导入本地 .js")
                        }
                        OutlinedButton(
                            onClick = { showUrlDialog = true },
                            modifier = Modifier.weight(1f),
                            shape = CircleShape
                        ) {
                            Text("URL / 订阅导入", color = colors.textPrimary)
                        }
                    }
                }
            }
        }

        item {
            Text(
                text = "已安装插件（${plugins.size}）",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                color = colors.textSecondary,
                modifier = Modifier.padding(horizontal = 4.dp)
            )
        }

        if (plugins.isEmpty()) {
            item {
                LiquidGlassCard(modifier = Modifier.fillMaxWidth(), cornerRadius = 20.dp) {
                    Text(
                        text = "暂未安装任何音源插件，点击上方按钮即可导入。",
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.textSecondary,
                        modifier = Modifier.padding(18.dp)
                    )
                }
            }
        } else {
            items(plugins, key = { it.id }) { plugin ->
                val shape = RoundedCornerShape(18.dp)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, shape)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = plugin.name,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                        Spacer(Modifier.height(2.dp))
                        val cleanVer = plugin.version.trim().trimStart('v', 'V').ifBlank { "1.0.0" }
                        Text(
                            text = "${plugin.protocol.name} · v$cleanVer",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = { editingPlugin = plugin }) {
                        Icon(Icons.Default.Tune, contentDescription = "配置插件", tint = colors.accentPrimary)
                    }
                    IconButton(onClick = { onDeletePlugin(plugin.id) }) {
                        Icon(Icons.Default.Delete, contentDescription = "删除插件", tint = colors.textSecondary)
                    }
                }
            }
        }
    }

    if (showUrlDialog) {
        AlertDialog(
            onDismissRequest = { showUrlDialog = false },
            title = { Text("URL 导入音源插件") },
            text = {
                OutlinedTextField(
                    value = urlInput,
                    onValueChange = { urlInput = it },
                    singleLine = true,
                    placeholder = { Text("https://example.com/plugin.js") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val trimmed = urlInput.trim()
                        showUrlDialog = false
                        urlInput = ""
                        if (trimmed.isNotEmpty()) {
                            onImportPluginUrl(trimmed)
                        }
                    }
                ) { Text("导入") }
            },
            dismissButton = {
                TextButton(onClick = { showUrlDialog = false }) { Text("取消") }
            }
        )
    }

    editingPlugin?.let { plugin ->
        PluginConfigDialog(
            plugin = plugin,
            configDir = pluginConfigDir,
            onSaved = onNotify,
            onDismiss = { editingPlugin = null }
        )
    }
}
