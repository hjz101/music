package com.hjz101.music.remote

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

// ==================== 1. OpenList & SMB2 Setup / Browser Sheet ====================

@Composable
fun OpenListAndSmbBrowserSheet(
    openListStore: OpenListConfigStore,
    smbStore: SmbShareConfigStore,
    smbProxy: SmbLocalStreamProxy,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val openListConfigs by openListStore.configs.collectAsState()
    val smbConfigs by smbStore.shares.collectAsState()

    var selectedTab by remember { mutableIntStateOf(0) } // 0: OpenList, 1: SMB2
    var showAddForm by remember { mutableStateOf(false) }

    // Form fields
    var name by remember { mutableStateOf("") }
    var url by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var basePath by remember { mutableStateOf("/") }

    // Browser state
    var activeOpenList by remember { mutableStateOf<OpenListConfig?>(null) }
    var activeSmb by remember { mutableStateOf<SmbShareConfig?>(null) }
    var currentPath by remember { mutableStateOf("/") }
    var openListEntries by remember { mutableStateOf<List<OpenListEntry>>(emptyList()) }
    var smbEntries by remember { mutableStateOf<List<Smb2DirectoryEntry>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }

    fun loadOpenList(cfg: OpenListConfig, path: String) {
        scope.launch {
            isLoading = true
            runCatching { OpenListProvider(cfg).browse(path) }
                .onSuccess {
                    activeOpenList = cfg
                    activeSmb = null
                    currentPath = path
                    openListEntries = it
                }
                .onFailure { onNotify(it.message ?: "OpenList 加载失败") }
            isLoading = false
        }
    }

    fun loadSmb(cfg: SmbShareConfig, path: String) {
        scope.launch {
            isLoading = true
            val client = SmbLanClient(
                endpoint = Smb2Endpoint.parse(cfg.smbUrl, cfg.basePath),
                username = cfg.username,
                password = cfg.password
            )
            runCatching {
                client.connect()
                client.listDirectory(path)
            }.onSuccess { list ->
                activeSmb = cfg
                activeOpenList = null
                currentPath = path
                smbEntries = list.sortedWith(compareByDescending<Smb2DirectoryEntry> { it.isDirectory }.thenBy { it.name.lowercase() })
            }.onFailure {
                onNotify(it.message ?: "SMB2 连接失败")
            }
            client.disconnect()
            isLoading = false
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
            Column(Modifier.padding(18.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (activeOpenList != null || activeSmb != null) {
                        IconButton(onClick = {
                            activeOpenList = null
                            activeSmb = null
                            openListEntries = emptyList()
                            smbEntries = emptyList()
                        }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = colors.textPrimary)
                        }
                    }
                    Text(
                        text = activeOpenList?.name ?: activeSmb?.name ?: "OpenList / SMB2 局域网曲库",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                if (activeOpenList == null && activeSmb == null) {
                    TabRow(selectedTabIndex = selectedTab) {
                        Tab(
                            selected = selectedTab == 0,
                            onClick = { selectedTab = 0; showAddForm = false },
                            text = { Text("OpenList / AList") },
                            icon = { Icon(Icons.Default.Cloud, null, Modifier.size(16.dp)) }
                        )
                        Tab(
                            selected = selectedTab == 1,
                            onClick = { selectedTab = 1; showAddForm = false },
                            text = { Text("SMB2 / NAS") },
                            icon = { Icon(Icons.Default.Storage, null, Modifier.size(16.dp)) }
                        )
                    }
                    Spacer(Modifier.height(12.dp))

                    if (showAddForm) {
                        Column(
                            modifier = Modifier
                                .heightIn(max = 420.dp)
                                .verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            OutlinedTextField(
                                value = name,
                                onValueChange = { name = it },
                                label = { Text("显示名称") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = url,
                                onValueChange = { url = it },
                                label = { Text(if (selectedTab == 0) "服务地址 (https://alist.example.com)" else "SMB 地址 (smb://192.168.1.10/music)") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = username,
                                onValueChange = { username = it },
                                label = { Text("用户名（可选 / Guest 留空）") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = password,
                                onValueChange = { password = it },
                                label = { Text("密码") },
                                visualTransformation = PasswordVisualTransformation(),
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            OutlinedTextField(
                                value = basePath,
                                onValueChange = { basePath = it },
                                label = { Text("根目录路径") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedButton(
                                    onClick = { showAddForm = false },
                                    modifier = Modifier.weight(1f)
                                ) { Text("取消") }
                                Button(
                                    onClick = {
                                        scope.launch {
                                            runCatching {
                                                if (selectedTab == 0) {
                                                    openListStore.upsert(
                                                        OpenListConfig(
                                                            name = name,
                                                            baseUrl = url,
                                                            username = username,
                                                            password = password,
                                                            basePath = basePath
                                                        )
                                                    )
                                                } else {
                                                    smbStore.upsert(
                                                        SmbShareConfig(
                                                            name = name,
                                                            smbUrl = url,
                                                            username = username,
                                                            password = password,
                                                            basePath = basePath
                                                        )
                                                    )
                                                }
                                            }.onSuccess {
                                                showAddForm = false
                                                name = ""; url = ""; username = ""; password = ""; basePath = "/"
                                                onNotify("已保存远程源")
                                            }.onFailure {
                                                onNotify(it.message ?: "配置无效")
                                            }
                                        }
                                    },
                                    modifier = Modifier.weight(1f)
                                ) { Text("保存") }
                            }
                        }
                    } else {
                        OutlinedButton(
                            onClick = { showAddForm = true },
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Icon(Icons.Default.Add, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(if (selectedTab == 0) "添加 OpenList / AList v3 网盘" else "添加局域网 SMB2/3 共享")
                        }
                        Spacer(Modifier.height(10.dp))

                        LazyColumn(
                            modifier = Modifier.heightIn(max = 360.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            if (selectedTab == 0) {
                                items(openListConfigs, key = { it.id }) { cfg ->
                                    RemoteSourceRowCard(
                                        title = cfg.name,
                                        subtitle = "${cfg.baseUrl}${cfg.basePath}",
                                        onClick = { loadOpenList(cfg, cfg.basePath) },
                                        onDelete = { scope.launch { openListStore.remove(cfg.id) } }
                                    )
                                }
                            } else {
                                items(smbConfigs, key = { it.id }) { cfg ->
                                    RemoteSourceRowCard(
                                        title = cfg.name,
                                        subtitle = cfg.smbUrl,
                                        onClick = { loadSmb(cfg, cfg.basePath.trimStart('/')) },
                                        onDelete = { scope.launch { smbStore.remove(cfg.id) } }
                                    )
                                }
                            }
                        }
                    }
                } else {
                    Text(
                        text = "当前路径：$currentPath",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.textSecondary
                    )
                    Spacer(Modifier.height(8.dp))
                    if (isLoading) {
                        Row(Modifier.fillMaxWidth().padding(24.dp), horizontalArrangement = Arrangement.Center) {
                            CircularProgressIndicator()
                        }
                    } else {
                        LazyColumn(
                            modifier = Modifier.heightIn(max = 400.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            val ol = activeOpenList
                            if (ol != null) {
                                val tracks = openListEntries.mapNotNull { it.track }
                                items(openListEntries, key = { it.id }) { entry ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(colors.surfaceGlass)
                                            .clickable {
                                                if (entry.isDirectory) {
                                                    loadOpenList(ol, entry.path)
                                                } else if (entry.track != null) {
                                                    val idx = tracks.indexOfFirst { it.id == entry.track.id }.coerceAtLeast(0)
                                                    onPlayTracks(tracks, idx)
                                                }
                                            }
                                            .padding(12.dp),
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Icon(
                                            if (entry.isDirectory) Icons.Default.Folder else Icons.Default.MusicNote,
                                            contentDescription = null,
                                            tint = if (entry.isDirectory) colors.accentPrimary else colors.accentSecondary
                                        )
                                        Spacer(Modifier.width(10.dp))
                                        Text(
                                            text = entry.name,
                                            color = colors.textPrimary,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                            }
                            val smb = activeSmb
                            if (smb != null) {
                                val trackPairs = smbEntries.mapNotNull { e ->
                                    if (e.isDirectory) return@mapNotNull null
                                    val fullRel = if (currentPath.isBlank() || currentPath == "/") e.name else "${currentPath.trimEnd('/')}/${e.name}"
                                    smbProxy.makeTrack(smb, fullRel, e)?.let { e to it }
                                }
                                val allSmbTracks = trackPairs.map { it.second }
                                items(smbEntries, key = { "${currentPath}/${it.name}" }) { entry ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(colors.surfaceGlass)
                                            .clickable {
                                                val nextRel = if (currentPath.isBlank() || currentPath == "/") entry.name
                                                else "${currentPath.trimEnd('/')}/${entry.name}"
                                                if (entry.isDirectory) {
                                                    loadSmb(smb, nextRel)
                                                } else {
                                                    val idx = trackPairs.indexOfFirst { it.first.name == entry.name }
                                                    if (idx >= 0) onPlayTracks(allSmbTracks, idx)
                                                }
                                            }
                                            .padding(12.dp),
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Icon(
                                            if (entry.isDirectory) Icons.Default.Folder else Icons.Default.MusicNote,
                                            contentDescription = null,
                                            tint = if (entry.isDirectory) colors.accentPrimary else colors.accentSecondary
                                        )
                                        Spacer(Modifier.width(10.dp))
                                        Text(
                                            text = entry.name,
                                            color = colors.textPrimary,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis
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
}

@Composable
private fun RemoteSourceRowCard(
    title: String,
    subtitle: String,
    onClick: () -> Unit,
    onDelete: () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(colors.surfaceGlass)
            .border(1.dp, colors.borderHairline, RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = onDelete) {
            Icon(Icons.Default.Delete, contentDescription = "删除", tint = colors.textTertiary)
        }
    }
}

// ==================== 2. Cellular Transcode & Offline Sync Queue Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RemoteTranscodeAndSyncSheet(
    policyStore: RemoteTranscodePolicyStore,
    queueStore: RemoteOfflineSyncQueueStore,
    onFlushQueue: suspend () -> RemoteOfflineSyncFlushSummary,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val policy by policyStore.policy.collectAsState()
    val events by queueStore.events.collectAsState()
    var flushing by remember { mutableStateOf(false) }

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
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "远程转码策略与离线同步队列",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary)
                    }
                }

                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("启用服务端实时转码", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                        Text("适用于 Subsonic / Jellyfin / Plex 蜂窝省流量", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    Switch(
                        checked = policy.enabled,
                        onCheckedChange = { policyStore.updatePolicy(policy.copy(enabled = it)) }
                    )
                }

                Text("蜂窝网络编码格式", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    RemoteAudioCodec.entries.forEach { codec ->
                        FilterChip(
                            selected = policy.cellularCodec == codec,
                            onClick = { policyStore.updatePolicy(policy.copy(cellularCodec = codec)) },
                            label = { Text(codec.shortLabel) }
                        )
                    }
                }

                Text("蜂窝最大码率（kbps）", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    RemoteTranscodePolicy.AVAILABLE_BITRATES_KBPS.forEach { kbps ->
                        FilterChip(
                            selected = policy.cellularBitrateKbps == kbps,
                            onClick = { policyStore.updatePolicy(policy.copy(cellularBitrateKbps = kbps)) },
                            label = { Text("${kbps}k") }
                        )
                    }
                }

                Text("Wi-Fi 编码格式", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    RemoteAudioCodec.entries.forEach { codec ->
                        FilterChip(
                            selected = policy.wifiCodec == codec,
                            onClick = { policyStore.updatePolicy(policy.copy(wifiCodec = codec)) },
                            label = { Text(codec.shortLabel) }
                        )
                    }
                }

                Spacer(Modifier.height(4.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "待同步离线队列（${events.size}）",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(
                        enabled = !flushing && events.isNotEmpty(),
                        onClick = {
                            scope.launch {
                                flushing = true
                                runCatching { onFlushQueue() }
                                    .onSuccess { s -> onNotify("同步完成：成功 ${s.succeeded}，失败 ${s.failed}，剩余 ${s.remaining}") }
                                    .onFailure { onNotify("同步失败：${it.message}") }
                                flushing = false
                            }
                        }
                    ) {
                        Icon(Icons.Default.Refresh, "立即同步", tint = colors.accentPrimary)
                    }
                }

                if (events.isEmpty()) {
                    Text("队列为空，所有播放记录与收藏均已同步。", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                } else {
                    events.take(10).forEach { ev ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.surfaceGlass)
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(ev.trackTitle ?: ev.trackId, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(
                                    "${ev.serverType.displayName} · ${ev.displayAction} · 重试 ${ev.retryCount}/${ev.maxRetries}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary
                                )
                            }
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(
                            onClick = { scope.launch { queueStore.resetRetries(); onNotify("已重置重试次数") } },
                            modifier = Modifier.weight(1f)
                        ) { Text("重试失败项") }
                        OutlinedButton(
                            onClick = { scope.launch { queueStore.clearAll(); onNotify("已清空离线同步队列") } },
                            modifier = Modifier.weight(1f)
                        ) { Text("清空队列") }
                    }
                }
            }
        }
    }
}

// ==================== 3. Per-Source Proxy & Mirror Routing Sheet ====================

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun NetworkProxyRoutingSheet(
    store: NetworkProxyRoutingStore,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val rules by store.rules.collectAsState()

    var showAdd by remember { mutableStateOf(false) }
    var ruleName by remember { mutableStateOf("") }
    var scope by remember { mutableStateOf(NetworkRouteScope.CUSTOM_HOST) }
    var hostPattern by remember { mutableStateOf("") }
    var proxyKind by remember { mutableStateOf(NetworkProxyKind.MIRROR_DOMAIN) }
    var proxyHost by remember { mutableStateOf("127.0.0.1") }
    var proxyPort by remember { mutableStateOf("7890") }
    var mirrorBaseUrl by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }

    var testUrl by remember { mutableStateOf("https://raw.githubusercontent.com/user/repo/main/plugin.js") }
    val testDecision = remember(testUrl, rules) { store.resolve(testUrl) }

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
                    Text(
                        "分源代理与镜像路由",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary)
                    }
                }

                if (showAdd) {
                    OutlinedTextField(
                        value = ruleName,
                        onValueChange = { ruleName = it },
                        label = { Text("规则名称") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Text("作用域", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NetworkRouteScope.entries.forEach { s ->
                            FilterChip(selected = scope == s, onClick = { scope = s }, label = { Text(s.displayName) })
                        }
                    }
                    OutlinedTextField(
                        value = hostPattern,
                        onValueChange = { hostPattern = it },
                        label = { Text("域名通配符（如 *.github.com, api.listenbrainz.org）") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Text("路由模式", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        NetworkProxyKind.entries.forEach { k ->
                            FilterChip(selected = proxyKind == k, onClick = { proxyKind = k }, label = { Text(k.displayName) })
                        }
                    }
                    if (proxyKind == NetworkProxyKind.MIRROR_DOMAIN) {
                        OutlinedTextField(
                            value = mirrorBaseUrl,
                            onValueChange = { mirrorBaseUrl = it },
                            label = { Text("镜像基础地址（支持 {url} 模板）") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                    } else if (proxyKind == NetworkProxyKind.HTTP || proxyKind == NetworkProxyKind.SOCKS5) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = proxyHost,
                                onValueChange = { proxyHost = it },
                                label = { Text("代理主机") },
                                singleLine = true,
                                modifier = Modifier.weight(2f)
                            )
                            OutlinedTextField(
                                value = proxyPort,
                                onValueChange = { proxyPort = it },
                                label = { Text("端口") },
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = username,
                                onValueChange = { username = it },
                                label = { Text("用户名（可选）") },
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                            OutlinedTextField(
                                value = password,
                                onValueChange = { password = it },
                                label = { Text("密码（可选）") },
                                visualTransformation = PasswordVisualTransformation(),
                                singleLine = true,
                                modifier = Modifier.weight(1f)
                            )
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { showAdd = false }, modifier = Modifier.weight(1f)) { Text("取消") }
                        Button(
                            onClick = {
                                val rule = NetworkRoutingRule(
                                    name = ruleName.trim().ifBlank { "${scope.displayName} 规则" },
                                    scope = scope,
                                    hostPattern = hostPattern.trim(),
                                    proxyKind = proxyKind,
                                    proxyHost = proxyHost.trim(),
                                    proxyPort = proxyPort.toIntOrNull() ?: 7890,
                                    mirrorBaseUrl = mirrorBaseUrl.trim(),
                                    username = username.trim(),
                                    password = password
                                )
                                runCatching { store.addRule(rule) }
                                    .onSuccess {
                                        showAdd = false
                                        ruleName = ""; hostPattern = ""; mirrorBaseUrl = ""
                                        onNotify("已添加路由规则")
                                    }
                                    .onFailure { onNotify(it.message ?: "规则校验失败") }
                            },
                            modifier = Modifier.weight(1f)
                        ) { Text("保存规则") }
                    }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(onClick = { showAdd = true }, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Default.Add, null, Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("新增规则")
                        }
                        OutlinedButton(
                            onClick = {
                                NetworkProxyRoutingStore.quickPresets.forEach { preset ->
                                    if (rules.none { it.name == preset.name }) {
                                        runCatching { store.addRule(preset) }
                                    }
                                }
                                onNotify("已载入常用预设模板")
                            },
                            modifier = Modifier.weight(1f)
                        ) { Text("导入预设") }
                    }

                    rules.forEach { rule ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.surfaceGlass)
                                .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(rule.name, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                Text(
                                    "${rule.scope.displayName} · ${rule.redactedSummary()}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            Switch(checked = rule.enabled, onCheckedChange = { store.toggleRule(rule.id, it) })
                            IconButton(onClick = { store.deleteRule(rule.id) }) {
                                Icon(Icons.Default.Delete, "删除", tint = colors.textTertiary)
                            }
                        }
                    }

                    Spacer(Modifier.height(4.dp))
                    Text("实时路由诊断测试", style = MaterialTheme.typography.labelLarge, color = colors.textPrimary)
                    OutlinedTextField(
                        value = testUrl,
                        onValueChange = { testUrl = it },
                        label = { Text("输入测试 URL") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Text(
                        text = testDecision.redactedDescription(),
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.accentPrimary
                    )
                }
            }
        }
    }
}
