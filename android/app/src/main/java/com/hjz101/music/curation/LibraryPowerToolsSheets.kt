package com.hjz101.music.curation

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.io.File

// ==================== 1. Library Deduplicator Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryDeduplicatorSheet(
    tracks: List<Track>,
    downloadedQualityByKey: Map<String, AudioQuality> = emptyMap(),
    onRemoveDuplicates: (removableKeys: Set<String>) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val clusters = remember(tracks, downloadedQualityByKey) {
        LibraryDeduplicator.findDuplicateClusters(tracks, downloadedQualityByKey)
    }
    val removableAll = remember(clusters) { clusters.flatMap { it.removableKeys }.toSet() }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column {
                    Text("曲库智能去重", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                    Text(
                        if (clusters.isEmpty()) "未发现重复曲目" else "发现 ${clusters.size} 组重复，建议移除 ${removableAll.size} 首低音质版本",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                }
                IconButton(onClick = onDismiss) { Icon(Icons.Default.Close, contentDescription = "关闭") }
            }

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(300.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                if (clusters.isEmpty()) {
                    item {
                        Text(
                            "你的曲库非常整洁，没有检测到同名重复曲目。",
                            style = MaterialTheme.typography.bodyMedium,
                            color = colors.textTertiary,
                            modifier = Modifier.padding(vertical = 20.dp)
                        )
                    }
                } else {
                    items(clusters, key = { it.id }) { cluster ->
                        Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()) {
                            Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(
                                    "${cluster.canonicalTitle} · ${cluster.canonicalArtist}",
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(cluster.matchReason, style = MaterialTheme.typography.labelSmall, color = colors.textTertiary)
                                cluster.candidates.forEach { cand ->
                                    val isKeep = cand.stableKey == cluster.recommendedKeepKey
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Text(
                                            text = "${cand.qualityTier.displayName} · ${cand.track.platformCode ?: cand.track.sourceId}",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = if (isKeep) colors.accentSecondary else colors.textSecondary
                                        )
                                        Text(
                                            text = if (isKeep) "保留最佳" else "建议移除",
                                            style = MaterialTheme.typography.labelSmall,
                                            fontWeight = FontWeight.SemiBold,
                                            color = if (isKeep) colors.accentSecondary else MaterialTheme.colorScheme.error
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Button(
                enabled = removableAll.isNotEmpty(),
                onClick = { onRemoveDuplicates(removableAll) },
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp)
            ) {
                Icon(Icons.Default.DeleteSweep, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text("一键清理 ${removableAll.size} 首重复低音质曲目")
            }
        }
    }
}

// ==================== 2. Smart Rule Playlists & Tags Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SmartRulePlaylistsSheet(
    engine: SmartRulePlaylistEngine,
    tagStore: TrackTagStore,
    contexts: List<SmartRuleTrackContext>,
    onPlayTracks: (String, List<Track>) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val rules by engine.playlists.collectAsState()
    var newRuleName by remember { mutableStateOf("") }
    var selectedField by remember { mutableStateOf(SmartRuleField.ARTIST) }
    var ruleValue by remember { mutableStateOf("") }
    var matchMode by remember { mutableStateOf(SmartRuleMatchMode.ALL) }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("智能规则歌单与标签", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary)

            // Quick rule builder
            Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("新建智能规则", fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                    OutlinedTextField(
                        value = newRuleName,
                        onValueChange = { newRuleName = it },
                        label = { Text("歌单名称") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(SmartRuleField.entries) { field ->
                            FilterChip(
                                selected = selectedField == field,
                                onClick = { selectedField = field },
                                label = { Text(field.displayName) }
                            )
                        }
                    }
                    OutlinedTextField(
                        value = ruleValue,
                        onValueChange = { ruleValue = it },
                        label = { Text(selectedField.placeholder) },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            SmartRuleMatchMode.entries.forEach { mode ->
                                FilterChip(
                                    selected = matchMode == mode,
                                    onClick = { matchMode = mode },
                                    label = { Text(mode.shortLabel) }
                                )
                            }
                        }
                        Button(
                            enabled = newRuleName.isNotBlank() && ruleValue.isNotBlank(),
                            onClick = {
                                val op = when (selectedField) {
                                    SmartRuleField.MIN_PLAYS, SmartRuleField.DURATION -> SmartRuleOperator.GREATER_THAN_OR_EQUAL
                                    SmartRuleField.ADDED_DAYS -> SmartRuleOperator.LESS_THAN_OR_EQUAL
                                    SmartRuleField.IS_FAVORITE -> SmartRuleOperator.IS_TRUE
                                    else -> SmartRuleOperator.CONTAINS
                                }
                                val rule = SmartRulePlaylist(
                                    name = newRuleName.trim(),
                                    matchMode = matchMode,
                                    conditions = listOf(
                                        SmartPlaylistCondition(field = selectedField, op = op, value = ruleValue.trim())
                                    )
                                )
                                scope.launch {
                                    engine.saveRule(rule)
                                    newRuleName = ""
                                    ruleValue = ""
                                }
                            }
                        ) {
                            Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("保存规则")
                        }
                    }
                }
            }

            LazyColumn(
                modifier = Modifier.fillMaxWidth().height(230.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(rules, key = { it.id }) { rule ->
                    val matched = remember(rule, contexts) { SmartRulePlaylistEngine.evaluate(rule, contexts) }
                    Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(rule.name, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                Text(
                                    "${matched.size} 首匹配 · ${rule.conditions.joinToString(" / ") { it.summaryText }}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            TextButton(
                                enabled = matched.isNotEmpty(),
                                onClick = { onPlayTracks(rule.name, matched) }
                            ) {
                                Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                                Text("播放")
                            }
                        }
                    }
                }
            }
            val knownTags = remember(tagStore.tagsByTrack.collectAsState().value) { tagStore.allKnownTags() }
            if (knownTags.isNotEmpty()) {
                Text(
                    "已使用标签：${knownTags.joinToString(" ")}",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textTertiary,
                    modifier = Modifier.padding(bottom = 12.dp)
                )
            }
        }
    }
}

// ==================== 3. Storage Health Cleaner Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StorageHealthCleanerSheet(
    scanner: StorageHealthScanner,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var report by remember { mutableStateOf<StorageHealthReport?>(null) }
    var isBusy by remember { mutableStateOf(true) }
    var lastMessage by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(scanner) {
        isBusy = true
        report = scanner.scan()
        isBusy = false
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("存储健康与缓存清理", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary)

            if (lastMessage != null) {
                Text(lastMessage.orEmpty(), style = MaterialTheme.typography.bodySmall, color = colors.accentSecondary)
            }

            if (isBusy || report == null) {
                Box(Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            } else {
                val r = report!!
                Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()) {
                    Row(modifier = Modifier.padding(14.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                        Column {
                            Text("总占用空间", style = MaterialTheme.typography.labelSmall, color = colors.textTertiary)
                            Text(StorageHealthScanner.formatBytes(r.totalBytes), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        }
                        Column(horizontalAlignment = Alignment.End) {
                            Text("可安全释放", style = MaterialTheme.typography.labelSmall, color = colors.textTertiary)
                            Text(StorageHealthScanner.formatBytes(r.reclaimableBytes), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold, color = colors.accentPrimary)
                        }
                    }
                }

                LazyColumn(
                    modifier = Modifier.fillMaxWidth().height(250.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    items(r.buckets, key = { it.kind.name }) { stat ->
                        Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth()) {
                            Row(modifier = Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(stat.kind.displayName, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                    Text(
                                        "${StorageHealthScanner.formatBytes(stat.bytes)} · ${stat.fileCount} 个文件",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                if (stat.isReclaimable && stat.bytes > 0L) {
                                    TextButton(onClick = {
                                        scope.launch {
                                            isBusy = true
                                            val res = scanner.cleanBucket(stat.kind)
                                            lastMessage = "已清理 ${stat.kind.displayName}，释放 ${StorageHealthScanner.formatBytes(res.freedBytes)}"
                                            report = scanner.scan()
                                            isBusy = false
                                        }
                                    }) { Text("清理") }
                                } else {
                                    Text(
                                        if (stat.isReclaimable) "已干净" else "受保护",
                                        style = MaterialTheme.typography.labelSmall,
                                        color = colors.textTertiary
                                    )
                                }
                            }
                        }
                    }
                }

                Button(
                    enabled = r.reclaimableBytes > 0L && !isBusy,
                    onClick = {
                        scope.launch {
                            isBusy = true
                            val bulk = scanner.cleanAllReclaimable()
                            report = bulk.report
                            lastMessage = "一键清理完成：共释放 ${StorageHealthScanner.formatBytes(bulk.freedBytes)}（${bulk.removedFileCount} 个文件）"
                            isBusy = false
                        }
                    },
                    modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp)
                ) {
                    Icon(Icons.Default.CleaningServices, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("一键释放全部可清理缓存")
                }
            }
        }
    }
}

// ==================== 4. Car / DAP ZIP Bundle Export Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CarDapBundleExportSheet(
    playlistName: String,
    items: List<BundleTrackItem>,
    outputDir: File,
    onExported: (OfflineBundleExportResult) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var includeLyrics by remember { mutableStateOf(true) }
    var isExporting by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<OfflineBundleExportResult?>(null) }
    var errorMsg by remember { mutableStateOf<String?>(null) }
    val readyCount = remember(items) { items.count { it.audioFile?.exists() == true } }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("车载 / DAP 离线打包导出", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary)
            Text(
                "歌单「$playlistName」共 ${items.size} 首，其中 $readyCount 首已有本地/离线音频，可打包为含 M3U8 列表与 LRC 歌词的 ZIP。",
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary
            )

            Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier.padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Text("附带同名 .lrc 同步歌词文件", color = colors.textPrimary)
                    Switch(checked = includeLyrics, onCheckedChange = { includeLyrics = it })
                }
            }

            result?.let { res ->
                Surface(color = colors.accentSecondary.copy(alpha = 0.14f), shape = RoundedCornerShape(14.dp), modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("导出成功：${res.zipFile.name}", fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        Text(
                            "音频 ${res.exportedAudioCount} 首 · 歌词 ${res.exportedLyricCount} 份 · 总计 ${StorageHealthScanner.formatBytes(res.totalBytes)}",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
            }

            if (errorMsg != null) {
                Text(errorMsg.orEmpty(), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }

            Button(
                enabled = readyCount > 0 && !isExporting,
                onClick = {
                    scope.launch {
                        isExporting = true
                        errorMsg = null
                        runCatching {
                            OfflineBundleExporter.exportBundle(
                                playlistName = playlistName,
                                items = items,
                                outputDir = outputDir,
                                includeLyrics = includeLyrics
                            )
                        }.onSuccess {
                            result = it
                            onExported(it)
                        }.onFailure { err ->
                            errorMsg = err.message ?: "导出失败"
                        }
                        isExporting = false
                    }
                },
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp)
            ) {
                if (isExporting) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(6.dp))
                } else {
                    Icon(Icons.Default.Archive, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                }
                Text("导出车载 / DAP ZIP 包")
            }
        }
    }
}

// ==================== 5. Track Credits, Comments & MV Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TrackCreditsCommentsMvSheet(
    track: Track,
    rawLyric: String? = null,
    service: TrackMetadataAndSocialService,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var selectedTab by remember { mutableIntStateOf(0) }
    val credits = remember(track, rawLyric) {
        TrackMetadataAndSocialService.extractCreditsFromLyrics(track, rawLyric.orEmpty())
    }
    var commentPage by remember { mutableStateOf<TrackCommentPage?>(null) }
    var mvList by remember { mutableStateOf<List<MusicVideoCandidate>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }

    LaunchedEffect(track.stableKey, selectedTab) {
        if (selectedTab == 1 && commentPage == null) {
            isLoading = true
            commentPage = runCatching { service.fetchComments(track) }.getOrNull()
            isLoading = false
        } else if (selectedTab == 2 && mvList.isEmpty()) {
            isLoading = true
            mvList = runCatching { service.searchMusicVideos(track) }.getOrDefault(emptyList())
            isLoading = false
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(track.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(track.artist, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
            Spacer(Modifier.height(8.dp))

            TabRow(selectedTabIndex = selectedTab) {
                Tab(selected = selectedTab == 0, onClick = { selectedTab = 0 }, text = { Text("制作人员") })
                Tab(selected = selectedTab == 1, onClick = { selectedTab = 1 }, text = { Text("热评") })
                Tab(selected = selectedTab == 2, onClick = { selectedTab = 2 }, text = { Text("相关 MV") })
            }

            Spacer(Modifier.height(10.dp))

            if (isLoading) {
                Box(Modifier.fillMaxWidth().height(220.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            } else {
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().height(280.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    when (selectedTab) {
                        0 -> {
                            if (credits.isEmpty) {
                                item { Text("当前曲目歌词未包含制作人员名单。", color = colors.textTertiary) }
                            } else {
                                items(credits.entries, key = { it.id }) { entry ->
                                    Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
                                        Row(modifier = Modifier.padding(12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                                            Text(entry.roleLabel, fontWeight = FontWeight.SemiBold, color = colors.textSecondary)
                                            Text(entry.names.joinToString(" / "), color = colors.textPrimary)
                                        }
                                    }
                                }
                            }
                        }
                        1 -> {
                            val allComments = (commentPage?.hotComments.orEmpty() + commentPage?.recentComments.orEmpty())
                            if (allComments.isEmpty()) {
                                item { Text("暂无公开热评数据。", color = colors.textTertiary) }
                            } else {
                                items(allComments, key = { it.id }) { c ->
                                    Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
                                        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                                Text(c.author, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                                Text("♥ ${c.likedCount}", style = MaterialTheme.typography.labelSmall, color = colors.accentPrimary)
                                            }
                                            Text(c.content, style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                                        }
                                    }
                                }
                            }
                        }
                        2 -> {
                            if (mvList.isEmpty()) {
                                item { Text("未匹配到相关官方 MV。", color = colors.textTertiary) }
                            } else {
                                items(mvList, key = { it.id }) { mv ->
                                    Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
                                        Column(modifier = Modifier.padding(12.dp)) {
                                            Text(mv.title, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                                            Text("${mv.artist} · 播放 ${mv.playCount ?: 0}", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(12.dp))
        }
    }
}

// ==================== 6. Local Library Auto Pipeline Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LocalLibraryAutoPipelineSheet(
    tracks: List<Track>,
    tagStore: TrackTagStore? = null,
    onApplyReport: (LocalAutoPipelineReport) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var progress by remember { mutableStateOf<LocalPipelineProgress?>(null) }
    var report by remember { mutableStateOf<LocalAutoPipelineReport?>(null) }
    var isRunning by remember { mutableStateOf(false) }

    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = colors.backgroundBase) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text("本地曲库 6 阶段自动整理", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = colors.textPrimary)
            Text(
                "依次执行：扫描 → 名称清洗 → 智能打标 → 重复检测 → 智能分组 → 汇总报告（安全预览不破坏原文件）。",
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary
            )

            progress?.let { p ->
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("${p.stage.stepNumber}/6 ${p.stage.displayName} · ${p.message}", style = MaterialTheme.typography.labelMedium, color = colors.accentPrimary)
                    LinearProgressIndicator(progress = { p.fraction }, modifier = Modifier.fillMaxWidth())
                }
            }

            report?.let { r ->
                Surface(color = colors.surfaceGlass, shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("整理报告（耗时 ${r.elapsedMs}ms）", fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        HorizontalDivider(color = colors.borderHairline)
                        Text("• 扫描曲目：${r.totalScanned} 首", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Text("• 建议清洗规范：${r.changedMetadataCount} 首", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Text("• 自动生成标签：${r.autoTagsByTrackKey.size} 首", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Text("• 检测到重复组：${r.duplicateClusters.size} 组（可去重 ${r.removableDuplicateCount} 首）", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                        Text("• 智能分组：${r.smartGroups.size} 个", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                OutlinedButton(
                    enabled = !isRunning && tracks.isNotEmpty(),
                    onClick = {
                        scope.launch {
                            isRunning = true
                            report = LocalLibraryAutoPipeline.run(
                                tracks = tracks,
                                tagStore = tagStore,
                                applyAutoTags = false,
                                onProgress = { progress = it }
                            )
                            isRunning = false
                        }
                    },
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("开始 6 阶段分析")
                }
                if (report != null) {
                    Button(
                        onClick = { onApplyReport(report!!) },
                        modifier = Modifier.weight(1f)
                    ) {
                        Text("应用整理结果")
                    }
                }
            }
        }
    }
}
