package com.hjz101.music.ui.extras

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.RssFeed
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Plugin Subscription Hub Sheet aligned with iOS `PluginSubscriptionHubSheet`.
 * Manages multiple JS plugin subscription URLs with SSRF validation, add/edit/delete,
 * auto-update toggles, last-synced timestamps, plugin counts, and Refresh Single / Refresh All.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PluginSubscriptionHubSheet(
    store: PluginSubscriptionHubStore,
    pluginRepository: PluginRepository,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val hubState by store.state.collectAsState()

    var newName by remember { mutableStateOf("") }
    var newUrl by remember { mutableStateOf("") }
    var busyEntryId by remember { mutableStateOf<String?>(null) }
    var isRefreshingAll by remember { mutableStateOf(false) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var editingEntry by remember { mutableStateOf<PluginSubscriptionEntry?>(null) }

    val urlValidation = remember(newUrl) {
        if (newUrl.isBlank()) null else PluginSubscriptionHubStore.validateSubscriptionUrl(newUrl)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Icon(Icons.Default.RssFeed, contentDescription = null, tint = colors.accentPrimary)
                    Column {
                        Text(
                            text = "JS 音源订阅中心",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "管理多个 plugins.json / .js 订阅源并一键批量同步",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            // Add subscription section
            Surface(
                color = colors.surfaceGlass,
                shape = RoundedCornerShape(16.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .border(0.75.dp, colors.borderHairline, RoundedCornerShape(16.dp))
            ) {
                Column(
                    modifier = Modifier.padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    OutlinedTextField(
                        value = newName,
                        onValueChange = { newName = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("订阅名称（可选）") },
                        placeholder = { Text("如：主力音源库") },
                        shape = RoundedCornerShape(12.dp)
                    )
                    OutlinedTextField(
                        value = newUrl,
                        onValueChange = { newUrl = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("订阅清单 URL（https://...）") },
                        placeholder = { Text("https://example.com/plugins.json") },
                        isError = urlValidation is SubscriptionUrlValidation.Invalid,
                        supportingText = if (urlValidation is SubscriptionUrlValidation.Invalid) {
                            { Text(urlValidation.reason) }
                        } else {
                            null
                        },
                        shape = RoundedCornerShape(12.dp)
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Button(
                            onClick = {
                                scope.launch {
                                    errorMessage = null
                                    statusMessage = null
                                    val addRes = store.addSubscription(url = newUrl, name = newName)
                                    val added = addRes.getOrElse { err ->
                                        errorMessage = err.message ?: "添加失败"
                                        return@launch
                                    }
                                    newName = ""
                                    newUrl = ""
                                    busyEntryId = added.id
                                    val syncRes = store.refreshSingle(added.id, pluginRepository)
                                    busyEntryId = null
                                    if (syncRes.success) {
                                        statusMessage = "已保存并同步 ${syncRes.syncedCount} 个新音源插件"
                                    } else {
                                        errorMessage = syncRes.errorMessage
                                    }
                                }
                            },
                            enabled = urlValidation is SubscriptionUrlValidation.Valid && busyEntryId == null && !isRefreshingAll,
                            modifier = Modifier.weight(1f),
                            shape = RoundedCornerShape(12.dp)
                        ) {
                            Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("添加并拉取")
                        }

                        if (hubState.entries.isNotEmpty()) {
                            OutlinedButton(
                                onClick = {
                                    scope.launch {
                                        isRefreshingAll = true
                                        errorMessage = null
                                        statusMessage = null
                                        val results = store.refreshAll(pluginRepository)
                                        isRefreshingAll = false
                                        val ok = results.count { it.success }
                                        val totalSynced = results.sumOf { it.syncedCount }
                                        statusMessage = "全部刷新完成：$ok/${results.size} 个订阅成功（新增 $totalSynced 个插件）"
                                    }
                                },
                                enabled = !isRefreshingAll && busyEntryId == null,
                                shape = RoundedCornerShape(12.dp)
                            ) {
                                if (isRefreshingAll) {
                                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                                } else {
                                    Icon(Icons.Default.Sync, contentDescription = null, modifier = Modifier.size(18.dp))
                                }
                                Spacer(Modifier.width(4.dp))
                                Text("全部刷新")
                            }
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "启动时自动检查订阅更新",
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.Medium,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "仅刷新开启「自动更新」的订阅源，保留现有启停配置",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textTertiary
                    )
                }
                Switch(
                    checked = hubState.autoUpdateOnLaunch,
                    onCheckedChange = { checked ->
                        scope.launch { store.setAutoUpdateOnLaunch(checked) }
                    }
                )
            }

            statusMessage?.let { msg ->
                Surface(
                    color = colors.accentSecondary.copy(alpha = 0.16f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        text = msg,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textPrimary,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }

            errorMessage?.let { msg ->
                Surface(
                    color = MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.45f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        text = LogRedactor.redact(msg),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }

            Text(
                text = "已保存订阅（${hubState.entries.size}）",
                style = MaterialTheme.typography.labelLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textSecondary
            )

            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(250.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                if (hubState.entries.isEmpty()) {
                    item {
                        Text(
                            text = "尚未添加任何音源订阅地址，可在上方粘贴 MusicFree / 洛雪兼容的订阅链接。",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textTertiary,
                            modifier = Modifier.padding(vertical = 18.dp)
                        )
                    }
                } else {
                    items(hubState.entries, key = { it.id }) { entry ->
                        SubscriptionEntryCard(
                            entry = entry,
                            isBusy = busyEntryId == entry.id || isRefreshingAll,
                            onRefresh = {
                                scope.launch {
                                    busyEntryId = entry.id
                                    errorMessage = null
                                    statusMessage = null
                                    val res = store.refreshSingle(entry.id, pluginRepository)
                                    busyEntryId = null
                                    if (res.success) {
                                        statusMessage = "「${entry.name.ifBlank { "订阅源" }}」刷新成功（新增 ${res.syncedCount} 个插件）"
                                    } else {
                                        errorMessage = res.errorMessage
                                    }
                                }
                            },
                            onToggleAutoUpdate = { enabled ->
                                scope.launch { store.updateSubscription(entry.id, autoUpdate = enabled) }
                            },
                            onEdit = { editingEntry = entry },
                            onDelete = {
                                scope.launch { store.deleteSubscription(entry.id) }
                            }
                        )
                    }
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }

    editingEntry?.let { entry ->
        EditSubscriptionDialog(
            entry = entry,
            onDismiss = { editingEntry = null },
            onSave = { updatedName, updatedUrl, updatedAuto ->
                scope.launch {
                    val res = store.updateSubscription(
                        id = entry.id,
                        name = updatedName,
                        url = updatedUrl,
                        autoUpdate = updatedAuto
                    )
                    res.onSuccess {
                        editingEntry = null
                        statusMessage = "已更新订阅配置"
                    }.onFailure { err ->
                        errorMessage = err.message
                    }
                }
            }
        )
    }
}

@Composable
private fun SubscriptionEntryCard(
    entry: PluginSubscriptionEntry,
    isBusy: Boolean,
    onRefresh: () -> Unit,
    onToggleAutoUpdate: (Boolean) -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit
) {
    val colors = LocalXinranColors.current
    val timeText = remember(entry.lastSyncedAtMs) {
        entry.lastSyncedAtMs?.let { ts ->
            SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(ts))
        } ?: "尚未同步"
    }

    Surface(
        color = colors.surfaceGlass,
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier
            .fillMaxWidth()
            .border(0.75.dp, colors.borderHairline, RoundedCornerShape(16.dp))
    ) {
        Column(
            modifier = Modifier.padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text(
                            text = entry.name.ifBlank { entry.url },
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false)
                        )
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.accentPrimary.copy(alpha = 0.16f))
                                .padding(horizontal = 7.dp, vertical = 2.dp)
                        ) {
                            Text(
                                text = "${entry.pluginCount} 插件",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.accentPrimary,
                                fontWeight = FontWeight.SemiBold
                            )
                        }
                    }
                    Text(
                        text = LogRedactor.redact(entry.url),
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        text = "上次同步：$timeText" + if (entry.lastError != null) " · 异常：${entry.lastError}" else "",
                        style = MaterialTheme.typography.labelSmall,
                        color = if (entry.lastError != null) MaterialTheme.colorScheme.error else colors.textTertiary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }

                IconButton(onClick = onRefresh, enabled = !isBusy) {
                    if (isBusy) {
                        CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    } else {
                        Icon(Icons.Default.Refresh, contentDescription = "刷新", tint = colors.accentPrimary)
                    }
                }
                IconButton(onClick = onEdit, enabled = !isBusy) {
                    Icon(Icons.Default.Edit, contentDescription = "编辑", tint = colors.textSecondary)
                }
                IconButton(onClick = onDelete, enabled = !isBusy) {
                    Icon(Icons.Default.Delete, contentDescription = "删除", tint = MaterialTheme.colorScheme.error)
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = "允许自动更新",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary
                )
                Switch(
                    checked = entry.autoUpdate,
                    onCheckedChange = onToggleAutoUpdate
                )
            }
        }
    }
}

@Composable
private fun EditSubscriptionDialog(
    entry: PluginSubscriptionEntry,
    onDismiss: () -> Unit,
    onSave: (name: String, url: String, autoUpdate: Boolean) -> Unit
) {
    var name by remember(entry.id) { mutableStateOf(entry.name) }
    var url by remember(entry.id) { mutableStateOf(entry.url) }
    var autoUpdate by remember(entry.id) { mutableStateOf(entry.autoUpdate) }
    val validation = remember(url) { PluginSubscriptionHubStore.validateSubscriptionUrl(url) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("编辑订阅源") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    singleLine = true,
                    label = { Text("名称") }
                )
                OutlinedTextField(
                    value = url,
                    onValueChange = { url = it },
                    singleLine = true,
                    label = { Text("订阅 URL") },
                    isError = validation is SubscriptionUrlValidation.Invalid,
                    supportingText = if (validation is SubscriptionUrlValidation.Invalid) {
                        { Text(validation.reason) }
                    } else {
                        null
                    }
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("自动更新")
                    Switch(checked = autoUpdate, onCheckedChange = { autoUpdate = it })
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = validation is SubscriptionUrlValidation.Valid,
                onClick = { onSave(name, url, autoUpdate) }
            ) {
                Text("保存")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}
