package com.hjz101.music.ui.screens

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.audio.LocalAudioTranscoder
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.Track
import com.hjz101.music.remote.RemoteEntry
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteSourceConfig
import com.hjz101.music.remote.RemoteSourceKind
import com.hjz101.music.storage.LibraryMaintenanceService
import com.hjz101.music.storage.LocalMetadataOverrideStore
import com.hjz101.music.storage.M3UPlaylistCodec
import com.hjz101.music.transfer.WiFiTransferServer
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.TrackRowCard
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

// ==================== WebDAV / OpenSubsonic Remote Library Dialog ====================

@Composable
fun RemoteLibraryDialog(
    remoteManager: RemoteLibraryManager,
    maintenanceService: LibraryMaintenanceService,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val sources by remoteManager.sources.collectAsState()
    val scope = rememberCoroutineScope()

    var showAddForm by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var kind by remember { mutableStateOf(RemoteSourceKind.WEBDAV) }
    var baseUrl by remember { mutableStateOf("") }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var rootPath by remember { mutableStateOf("/") }

    var activeSource by remember { mutableStateOf<RemoteSourceConfig?>(null) }
    var currentPath by remember { mutableStateOf("/") }
    var entries by remember { mutableStateOf<List<RemoteEntry>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }

    fun loadDir(source: RemoteSourceConfig, path: String) {
        scope.launch {
            isLoading = true
            runCatching { remoteManager.browse(source, path) }
                .onSuccess {
                    activeSource = source
                    currentPath = path
                    entries = it
                }
                .onFailure { onNotify("远程连接失败：${it.message}") }
            isLoading = false
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (activeSource != null) {
                        IconButton(onClick = { activeSource = null; entries = emptyList() }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = colors.textPrimary)
                        }
                    }
                    Text(
                        text = activeSource?.name ?: "WebDAV / OpenSubsonic 远程曲库",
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

                Spacer(Modifier.height(10.dp))

                if (activeSource != null) {
                    val src = activeSource!!
                    if (src.kind == RemoteSourceKind.WEBDAV) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            OutlinedButton(
                                onClick = {
                                    scope.launch {
                                        runCatching {
                                            val payload = maintenanceService.exportBackupJson()
                                            remoteManager.uploadBackupToWebDav(src, payload)
                                        }.onSuccess { onNotify("已上传曲库备份到 WebDAV") }
                                            .onFailure { onNotify("上传备份失败：${it.message}") }
                                    }
                                },
                                modifier = Modifier.weight(1f),
                                shape = CircleShape
                            ) {
                                Icon(Icons.Default.CloudUpload, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("云端备份", maxLines = 1)
                            }
                            OutlinedButton(
                                onClick = {
                                    scope.launch {
                                        runCatching {
                                            val raw = remoteManager.downloadBackupFromWebDav(src)
                                            maintenanceService.importBackupJson(raw)
                                        }.onSuccess { onNotify("已从 WebDAV 恢复曲库备份") }
                                            .onFailure { onNotify("恢复备份失败：${it.message}") }
                                    }
                                },
                                modifier = Modifier.weight(1f),
                                shape = CircleShape
                            ) {
                                Icon(Icons.Default.CloudDownload, contentDescription = null, modifier = Modifier.size(16.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("云端恢复", maxLines = 1)
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                    }

                    if (isLoading) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 24.dp),
                            horizontalArrangement = Arrangement.Center
                        ) {
                            CircularProgressIndicator(color = colors.accentPrimary)
                        }
                    } else if (entries.isEmpty()) {
                        Text(
                            text = "该目录下没有发现可播放音频文件。",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary,
                            modifier = Modifier.padding(vertical = 16.dp)
                        )
                    } else {
                        val playableTracks = remember(entries) { entries.mapNotNull { it.track } }
                        LazyColumn(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 360.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            items(entries) { item ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(colors.surfacePill)
                                        .clickable {
                                            if (item.isDirectory) {
                                                loadDir(src, item.path)
                                            } else if (item.track != null) {
                                                val idx = playableTracks.indexOf(item.track).coerceAtLeast(0)
                                                onPlayTracks(playableTracks, idx)
                                            }
                                        }
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(
                                        imageVector = if (item.isDirectory) Icons.Default.Folder else Icons.Default.MusicNote,
                                        contentDescription = null,
                                        tint = colors.accentPrimary
                                    )
                                    Spacer(Modifier.width(10.dp))
                                    Text(
                                        text = item.name,
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = colors.textPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f)
                                    )
                                }
                            }
                        }
                    }
                } else if (showAddForm) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            RemoteSourceKind.entries.forEach { k ->
                                val selected = kind == k
                                Text(
                                    text = if (k == RemoteSourceKind.WEBDAV) "WebDAV" else "OpenSubsonic",
                                    color = if (selected) colors.accentInkForeground else colors.textPrimary,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(if (selected) colors.accentInk else colors.surfacePill)
                                        .clickable { kind = k }
                                        .padding(horizontal = 14.dp, vertical = 8.dp)
                                )
                            }
                        }
                        OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("名称（如 家庭 NAS）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        OutlinedTextField(value = baseUrl, onValueChange = { baseUrl = it }, label = { Text("服务地址（https://...）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        OutlinedTextField(value = username, onValueChange = { username = it }, label = { Text("用户名") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        OutlinedTextField(value = password, onValueChange = { password = it }, label = { Text("密码") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        if (kind == RemoteSourceKind.WEBDAV) {
                            OutlinedTextField(value = rootPath, onValueChange = { rootPath = it }, label = { Text("音乐目录路径（如 /Music）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(onClick = { showAddForm = false }, modifier = Modifier.weight(1f), shape = CircleShape) {
                                Text("取消")
                            }
                            Button(
                                onClick = {
                                    if (baseUrl.isBlank()) return@Button
                                    val cfg = RemoteSourceConfig(
                                        name = name.trim().ifBlank { kind.name },
                                        kind = kind,
                                        baseUrl = baseUrl.trim(),
                                        username = username.trim(),
                                        password = password,
                                        rootPath = rootPath.trim().ifBlank { "/" }
                                    )
                                    scope.launch {
                                        remoteManager.addSource(cfg)
                                        showAddForm = false
                                        name = ""; baseUrl = ""; username = ""; password = ""; rootPath = "/"
                                        onNotify("已添加远程曲库：${cfg.name}")
                                    }
                                },
                                modifier = Modifier.weight(1f),
                                shape = CircleShape,
                                colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                            ) { Text("保存") }
                        }
                    }
                } else {
                    Button(
                        onClick = { showAddForm = true },
                        modifier = Modifier.fillMaxWidth(),
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                    ) { Text("+ 添加 WebDAV / OpenSubsonic 源") }

                    Spacer(Modifier.height(12.dp))
                    if (sources.isEmpty()) {
                        Text(
                            text = "支持直连群晖 / 飞牛 / Alist WebDAV 或 Navidrome OpenSubsonic 播放无损音频，并同步云端曲库备份。",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    } else {
                        LazyColumn(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 300.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            items(sources, key = { it.id }) { src ->
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(16.dp))
                                        .background(colors.surfacePill)
                                        .clickable { loadDir(src, src.rootPath) }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Column(Modifier.weight(1f)) {
                                        Text(src.name, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                                        Text("${src.kind.name} · ${src.baseUrl}", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    IconButton(onClick = { scope.launch { remoteManager.removeSource(src.id) } }) {
                                        Icon(Icons.Default.Delete, contentDescription = "删除", tint = colors.textSecondary)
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

// ==================== Wi-Fi Transfer Dialog ====================

@Composable
fun WiFiTransferDialog(
    server: WiFiTransferServer,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val state by server.state.collectAsState()

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(20.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Default.Wifi, contentDescription = null, tint = colors.accentPrimary)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = "局域网 Wi-Fi 传歌",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                Spacer(Modifier.height(10.dp))
                Text(
                    text = if (state.isRunning) {
                        "在电脑或平板浏览器打开下方地址，拖拽音频即可直传至「欣然」曲库："
                    } else {
                        "开启服务后，可在同一局域网下的任意浏览器向本机无线传歌。"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )

                if (state.serverUrl != null) {
                    Spacer(Modifier.height(10.dp))
                    Text(
                        text = state.serverUrl!!,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfacePill)
                            .padding(14.dp)
                    )
                }

                if (state.lastError != null) {
                    Spacer(Modifier.height(6.dp))
                    Text(state.lastError!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }

                Spacer(Modifier.height(14.dp))
                Button(
                    onClick = { if (state.isRunning) server.stop() else server.start() },
                    modifier = Modifier.fillMaxWidth(),
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                ) {
                    Text(if (state.isRunning) "停止 Wi-Fi 传歌服务" else "启动 Wi-Fi 传歌服务")
                }

                if (state.receivedFiles.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    Text("本次已接收（${state.receivedFiles.size}）", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                    Spacer(Modifier.height(6.dp))
                    state.receivedFiles.take(6).forEach { file ->
                        Text("• $file", style = MaterialTheme.typography.bodySmall, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}

// ==================== Library Maintenance, M3U & Backup Dialog ====================

@Composable
fun LibraryMaintenanceDialog(
    maintenanceService: LibraryMaintenanceService,
    favorites: List<Track>,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var pasteText by remember { mutableStateOf("") }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = "歌单导入导出与曲库维护",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = {
                            val m3u = M3UPlaylistCodec.export("欣然收藏", favorites)
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_SUBJECT, "欣然歌单导出.m3u8")
                                putExtra(Intent.EXTRA_TEXT, m3u)
                            }
                            context.startActivity(Intent.createChooser(share, "导出 M3U8 歌单"))
                        },
                        modifier = Modifier.weight(1f),
                        shape = CircleShape
                    ) { Text("导出 M3U8") }

                    OutlinedButton(
                        onClick = {
                            val backup = maintenanceService.exportBackupJson()
                            val share = Intent(Intent.ACTION_SEND).apply {
                                type = "application/json"
                                putExtra(Intent.EXTRA_SUBJECT, "xinran-backup.json")
                                putExtra(Intent.EXTRA_TEXT, backup)
                            }
                            context.startActivity(Intent.createChooser(share, "导出全量 JSON 备份"))
                        },
                        modifier = Modifier.weight(1f),
                        shape = CircleShape
                    ) { Text("导出备份 JSON") }
                }

                Spacer(Modifier.height(10.dp))
                OutlinedButton(
                    onClick = {
                        scope.launch {
                            val report = maintenanceService.runCleanup()
                            onNotify("曲库维护完成：清理重复 ${report.removedDuplicateTracks} 项，失效缓存 ${report.cleanedOrphanCacheFiles} 项")
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = CircleShape
                ) { Text("一键去重与失效缓存清理") }

                Spacer(Modifier.height(12.dp))
                OutlinedTextField(
                    value = pasteText,
                    onValueChange = { pasteText = it },
                    label = { Text("粘贴 M3U/M3U8 或全量备份 JSON 文本") },
                    minLines = 3,
                    maxLines = 5,
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = {
                            val raw = pasteText.trim()
                            if (raw.isEmpty()) return@Button
                            scope.launch {
                                runCatching {
                                    if (raw.startsWith("{")) {
                                        val snap = maintenanceService.importBackupJson(raw)
                                        onNotify("已恢复备份：收藏 ${snap.favorites.size} 首，歌单 ${snap.playlists.size} 个")
                                    } else {
                                        val pl = maintenanceService.importM3uText(raw)
                                        onNotify("已导入 M3U 歌单「${pl.name}」")
                                    }
                                    pasteText = ""
                                }.onFailure { onNotify("导入失败：${it.message}") }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                    ) { Text("自动识别并导入") }
                }
            }
        }
    }
}

// ==================== Artist / Album Entity Detail Dialog ====================

@Composable
fun EntityDetailDialog(
    entityType: String,
    entityName: String,
    tracks: List<Track>,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    ArtworkBox(url = tracks.firstOrNull()?.artworkUrl, sizeDp = 52, cornerRadiusDp = 14)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(entityType, style = MaterialTheme.typography.labelSmall, color = colors.accentPrimary, fontWeight = FontWeight.Bold)
                        Text(entityName, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("共 ${tracks.size} 首相关作品", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
                Spacer(Modifier.height(12.dp))
                if (tracks.isNotEmpty()) {
                    Button(
                        onClick = { onPlayTracks(tracks, 0) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                    ) {
                        Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("播放全部（${tracks.size}）")
                    }
                    Spacer(Modifier.height(10.dp))
                }
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 360.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    itemsIndexed(tracks, key = { idx, t -> "${t.stableKey}_$idx" }) { idx, track ->
                        TrackRowCard(
                            track = track,
                            isFavorite = track.stableKey in favoriteKeys,
                            isPlaying = track.stableKey == currentTrackKey,
                            onPlay = { onPlayTracks(tracks, idx) },
                            onToggleFav = { onToggleFavorite(track) }
                        )
                    }
                }
            }
        }
    }
}

// ==================== Track Metadata Inspector Dialog ====================

@Composable
fun TrackInspectorDialog(
    track: Track,
    overrideStore: LocalMetadataOverrideStore,
    onSaved: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val resolved = remember(track) { overrideStore.applyOverride(track) }
    var title by remember(resolved) { mutableStateOf(resolved.title) }
    var artist by remember(resolved) { mutableStateOf(resolved.artist) }
    var album by remember(resolved) { mutableStateOf(resolved.album.orEmpty()) }
    val scope = rememberCoroutineScope()

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("歌曲信息与标签编辑", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
                Text("来源：${track.platformCode ?: "unknown"} · ${track.sourceId}", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                OutlinedTextField(value = title, onValueChange = { title = it }, label = { Text("曲名") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = artist, onValueChange = { artist = it }, label = { Text("歌手") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = album, onValueChange = { album = it }, label = { Text("专辑") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Button(
                    onClick = {
                        scope.launch {
                            overrideStore.saveOverride(track.stableKey, title, artist, album)
                            onSaved("已保存《$title》标签覆盖")
                            onDismiss()
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                ) { Text("保存修改") }
            }
        }
    }
}

// ==================== Lossless WAV Transcode Dialog ====================

@Composable
fun LosslessTranscodeDialog(
    localTracks: List<Track>,
    outputDir: File,
    onTranscoded: (Track) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isWorking by remember { mutableStateOf(false) }
    var progress by remember { mutableFloatStateOf(0f) }
    var statusText by remember { mutableStateOf("选择一首本地音频转换为无损 16-bit PCM WAV") }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("本地无损转码（WAV）", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary, modifier = Modifier.weight(1f))
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
                Text(statusText, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                if (isWorking) {
                    Spacer(Modifier.height(10.dp))
                    LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                }
                Spacer(Modifier.height(12.dp))
                if (localTracks.isEmpty()) {
                    Text("当前还没有本机音频，请先在「曲库」扫描本机音乐或使用 Wi-Fi 传歌。", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                } else {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 300.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(localTracks, key = { it.stableKey }) { track ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.surfacePill)
                                    .clickable(enabled = !isWorking) {
                                        scope.launch {
                                            isWorking = true
                                            progress = 0f
                                            statusText = "正在转码《${track.title}》..."
                                            val safeName = track.title.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                                            val outFile = File(outputDir, "${safeName}_lossless.wav")
                                            runCatching {
                                                LocalAudioTranscoder.transcodeToWav(
                                                    context = context,
                                                    sourceUri = Uri.parse(track.id),
                                                    outputFile = outFile,
                                                    onProgress = { p -> progress = p }
                                                )
                                            }.onSuccess { res ->
                                                statusText = "转码完成：${res.outputFile.name} (${res.sampleRate}Hz / ${res.channelCount}ch)"
                                                onTranscoded(
                                                    Track(
                                                        id = Uri.fromFile(res.outputFile).toString(),
                                                        sourceId = "local",
                                                        platformCode = "local",
                                                        title = "${track.title} (WAV)",
                                                        artist = track.artist,
                                                        album = "无损转码"
                                                    )
                                                )
                                            }.onFailure { err ->
                                                statusText = "转码失败：${err.message}"
                                            }
                                            isWorking = false
                                        }
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(track.title, fontWeight = FontWeight.SemiBold, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(track.artist, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                                }
                                Text("转 WAV", style = MaterialTheme.typography.labelMedium, color = colors.accentPrimary, fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }
        }
    }
}

// ==================== Plugin Advanced Config Dialog ====================

@Composable
fun PluginConfigDialog(
    plugin: InstalledPlugin,
    configDir: File,
    onSaved: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val json = remember { Json { ignoreUnknownKeys = true; prettyPrint = true } }
    val configFile = remember(plugin.id) { File(configDir, "plugin_cfg_${plugin.id}.json") }
    val initialMap = remember(plugin.id) {
        runCatching {
            if (configFile.exists()) json.decodeFromString<Map<String, String>>(configFile.readText())
            else emptyMap()
        }.getOrDefault(emptyMap())
    }
    var apiBase by remember { mutableStateOf(initialMap["apiBase"].orEmpty()) }
    var apiKey by remember { mutableStateOf(initialMap["apiKey"].orEmpty()) }
    var userAgent by remember { mutableStateOf(initialMap["userAgent"].orEmpty()) }
    var customHeader by remember { mutableStateOf(initialMap["customHeader"].orEmpty()) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("插件高级配置", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        Text("${plugin.name} · ${plugin.protocol.name} v${plugin.version}", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
                OutlinedTextField(value = apiBase, onValueChange = { apiBase = it }, label = { Text("自定义节点 / API Base（可选）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = apiKey, onValueChange = { apiKey = it }, label = { Text("API Key / Token（可选）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = userAgent, onValueChange = { userAgent = it }, label = { Text("自定义 User-Agent（可选）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(value = customHeader, onValueChange = { customHeader = it }, label = { Text("附加请求头 Key:Value（可选）") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Button(
                    onClick = {
                        val map = buildMap {
                            if (apiBase.isNotBlank()) put("apiBase", apiBase.trim())
                            if (apiKey.isNotBlank()) put("apiKey", apiKey.trim())
                            if (userAgent.isNotBlank()) put("userAgent", userAgent.trim())
                            if (customHeader.isNotBlank()) put("customHeader", customHeader.trim())
                        }
                        configDir.mkdirs()
                        configFile.writeText(json.encodeToString(map))
                        onSaved("已保存插件「${plugin.name}」配置")
                        onDismiss()
                    },
                    modifier = Modifier.fillMaxWidth(),
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accentInk, contentColor = colors.accentInkForeground)
                ) { Text("保存配置") }
            }
        }
    }
}
