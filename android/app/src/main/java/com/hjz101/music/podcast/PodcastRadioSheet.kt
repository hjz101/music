package com.hjz101.music.podcast

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

@Composable
fun PodcastRadioSheet(
    service: PodcastRadioService,
    onPlayTracks: (tracks: List<Track>, startIndex: Int) -> Unit,
    onNotify: (String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val uiState by service.state.collectAsState()

    var selectedTab by remember { mutableIntStateOf(0) }
    var rssUrlInput by remember { mutableStateOf("") }
    var radioQueryInput by remember { mutableStateOf("") }
    var showAddCustomStation by remember { mutableStateOf(false) }
    var customStationName by remember { mutableStateOf("") }
    var customStationSubtitle by remember { mutableStateOf("") }
    var customStationUrl by remember { mutableStateOf("") }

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
                    .heightIn(max = 680.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "播客 RSS 与全球网络电台",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "订阅播客单集、浏览内置华语/国际电台或检索 Radio Browser",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                TabRow(selectedTabIndex = selectedTab) {
                    Tab(selected = selectedTab == 0, onClick = { selectedTab = 0 }, text = { Text("播客订阅") })
                    Tab(selected = selectedTab == 1, onClick = { selectedTab = 1 }, text = { Text("节目单集") })
                    Tab(selected = selectedTab == 2, onClick = { selectedTab = 2 }, text = { Text("网络电台") })
                }

                uiState.statusMessage?.let { msg ->
                    Text(msg, style = MaterialTheme.typography.bodySmall, color = colors.accentSecondary)
                }
                uiState.lastError?.let { err ->
                    Text(err, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }

                Column(
                    modifier = Modifier
                        .weight(1f, fill = false)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    when (selectedTab) {
                        0 -> {
                            // ---- Tab 0: Podcast Subscriptions ----
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                OutlinedTextField(
                                    value = rssUrlInput,
                                    onValueChange = { rssUrlInput = it },
                                    label = { Text("粘贴播客 RSS 链接（https://...）") },
                                    singleLine = true,
                                    modifier = Modifier.weight(1f)
                                )
                                Button(
                                    onClick = {
                                        val url = rssUrlInput
                                        scope.launch {
                                            service.subscribeFeed(url).onSuccess { parsed ->
                                                rssUrlInput = ""
                                                selectedTab = 1
                                                onNotify("已订阅「${parsed.feed.title}」")
                                            }.onFailure { err ->
                                                onNotify(err.message ?: "订阅失败")
                                            }
                                        }
                                    },
                                    enabled = rssUrlInput.isNotBlank() && !uiState.isLoadingFeed
                                ) {
                                    if (uiState.isLoadingFeed) {
                                        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                    } else {
                                        Text("订阅")
                                    }
                                }
                            }

                            if (uiState.feeds.isEmpty()) {
                                Text(
                                    text = "尚未订阅播客。输入任意标准 RSS 2.0 / iTunes 播客源即可拉取并播放节目。",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary
                                )
                            } else {
                                uiState.feeds.forEach { feed ->
                                    val epCount = uiState.episodesByFeed[feed.feedUrl]?.size ?: 0
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(16.dp))
                                            .background(colors.surfaceGlass)
                                            .border(1.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                                            .clickable {
                                                service.selectFeed(feed.feedUrl)
                                                selectedTab = 1
                                            }
                                            .padding(12.dp),
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Icon(Icons.Default.Podcasts, contentDescription = null, tint = colors.accentPrimary)
                                        Spacer(Modifier.width(10.dp))
                                        Column(Modifier.weight(1f)) {
                                            Text(
                                                text = feed.title,
                                                style = MaterialTheme.typography.bodyMedium,
                                                fontWeight = FontWeight.SemiBold,
                                                color = colors.textPrimary,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                            Text(
                                                text = "${feed.author} · $epCount 期单集",
                                                style = MaterialTheme.typography.labelSmall,
                                                color = colors.textSecondary,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                        IconButton(
                                            onClick = { scope.launch { service.refreshFeed(feed.feedUrl) } },
                                            enabled = !uiState.isLoadingFeed
                                        ) {
                                            Icon(Icons.Default.Refresh, contentDescription = "刷新", tint = colors.textSecondary)
                                        }
                                        IconButton(onClick = { scope.launch { service.removeFeed(feed.feedUrl) } }) {
                                            Icon(Icons.Default.Delete, contentDescription = "取消订阅", tint = colors.textSecondary)
                                        }
                                    }
                                }
                            }
                        }

                        1 -> {
                            // ---- Tab 1: Episodes ----
                            val activeFeed = uiState.selectedFeed
                            if (activeFeed == null) {
                                Text(
                                    text = "请先在「播客订阅」中选择或添加一个播客频道。",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary
                                )
                            } else {
                                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            text = activeFeed.title,
                                            style = MaterialTheme.typography.titleSmall,
                                            fontWeight = FontWeight.Bold,
                                            color = colors.textPrimary
                                        )
                                        Text(
                                            text = activeFeed.author,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = colors.textSecondary
                                        )
                                    }
                                    OutlinedButton(
                                        onClick = { scope.launch { service.refreshFeed(activeFeed.feedUrl) } },
                                        enabled = !uiState.isLoadingFeed
                                    ) {
                                        Text("刷新节目")
                                    }
                                }

                                val episodes = uiState.selectedEpisodes
                                if (episodes.isEmpty()) {
                                    Text("暂无可播放音频单集", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                                } else {
                                    val tracks = remember(episodes) { episodes.map { it.toTrack() } }
                                    episodes.forEachIndexed { idx, ep ->
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(14.dp))
                                                .background(colors.surfaceGlass)
                                                .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                                .clickable {
                                                    onPlayTracks(tracks, idx)
                                                    onNotify("开始播放：${ep.title}")
                                                }
                                                .padding(12.dp),
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                                Text(
                                                    text = ep.title,
                                                    style = MaterialTheme.typography.bodyMedium,
                                                    fontWeight = FontWeight.Medium,
                                                    color = colors.textPrimary,
                                                    maxLines = 2,
                                                    overflow = TextOverflow.Ellipsis
                                                )
                                                val meta = buildList {
                                                    ep.durationSec?.let { d -> add("${(d / 60).toInt().coerceAtLeast(1)} 分钟") }
                                                    ep.publishedDate?.let { add(it.take(22)) }
                                                }.joinToString(" · ")
                                                if (meta.isNotEmpty()) {
                                                    Text(meta, style = MaterialTheme.typography.labelSmall, color = colors.textTertiary)
                                                }
                                            }
                                            IconButton(onClick = { onPlayTracks(tracks, idx) }) {
                                                Icon(Icons.Default.PlayArrow, contentDescription = "播放", tint = colors.accentPrimary)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        else -> {
                            // ---- Tab 2: Global Internet Radio Browser ----
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                OutlinedTextField(
                                    value = radioQueryInput,
                                    onValueChange = { radioQueryInput = it },
                                    label = { Text("检索全球电台（Radio Browser）") },
                                    singleLine = true,
                                    modifier = Modifier.weight(1f)
                                )
                                Button(
                                    onClick = { scope.launch { service.searchRadioBrowser(query = radioQueryInput) } },
                                    enabled = !uiState.isSearchingRadio
                                ) {
                                    if (uiState.isSearchingRadio) {
                                        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                                    } else {
                                        Icon(Icons.Default.Search, contentDescription = "搜索", modifier = Modifier.size(18.dp))
                                    }
                                }
                            }

                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp)
                            ) {
                                listOf(
                                    "Jazz" to "jazz",
                                    "Lo-Fi" to "lofi",
                                    "Classical" to "classical",
                                    "Pop" to "pop",
                                    "Ambient" to "ambient",
                                    "Chinese" to "chinese"
                                ).forEach { (label, tag) ->
                                    FilterChip(
                                        selected = false,
                                        onClick = { scope.launch { service.searchRadioBrowser(tag = tag) } },
                                        label = { Text(label) }
                                    )
                                }
                                FilterChip(
                                    selected = showAddCustomStation,
                                    onClick = { showAddCustomStation = !showAddCustomStation },
                                    leadingIcon = { Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(16.dp)) },
                                    label = { Text("自定义流") }
                                )
                            }

                            if (showAddCustomStation) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(16.dp))
                                        .background(colors.surfaceGlass)
                                        .border(1.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                                        .padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    OutlinedTextField(
                                        value = customStationName,
                                        onValueChange = { customStationName = it },
                                        label = { Text("电台名称") },
                                        singleLine = true,
                                        modifier = Modifier.fillMaxWidth()
                                    )
                                    OutlinedTextField(
                                        value = customStationSubtitle,
                                        onValueChange = { customStationSubtitle = it },
                                        label = { Text("风格简介（可选）") },
                                        singleLine = true,
                                        modifier = Modifier.fillMaxWidth()
                                    )
                                    OutlinedTextField(
                                        value = customStationUrl,
                                        onValueChange = { customStationUrl = it },
                                        label = { Text("直播流地址（M3U8 / MP3 / AAC）") },
                                        singleLine = true,
                                        modifier = Modifier.fillMaxWidth()
                                    )
                                    Button(
                                        onClick = {
                                            scope.launch {
                                                service.addCustomStation(customStationName, customStationSubtitle, customStationUrl)
                                                    .onSuccess {
                                                        customStationName = ""
                                                        customStationSubtitle = ""
                                                        customStationUrl = ""
                                                        showAddCustomStation = false
                                                        onNotify("已添加电台「${it.name}」")
                                                    }.onFailure { err ->
                                                        onNotify(err.message ?: "添加失败")
                                                    }
                                            }
                                        },
                                        enabled = customStationUrl.isNotBlank(),
                                        modifier = Modifier.fillMaxWidth()
                                    ) {
                                        Text("保存自定义电台")
                                    }
                                }
                            }

                            if (uiState.radioSearchResults.isNotEmpty()) {
                                Text(
                                    text = "全球检索结果（${uiState.radioSearchResults.size}）",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary
                                )
                                uiState.radioSearchResults.forEach { station ->
                                    RadioStationRow(
                                        station = station,
                                        onPlay = {
                                            onPlayTracks(listOf(station.toTrack()), 0)
                                            onNotify("正在收听：${station.name}")
                                        },
                                        onDelete = null
                                    )
                                }
                            }

                            Text(
                                text = "精选内置与自定义电台（${uiState.allLocalStations.size}）",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            uiState.allLocalStations.forEach { station ->
                                RadioStationRow(
                                    station = station,
                                    onPlay = {
                                        onPlayTracks(listOf(station.toTrack()), 0)
                                        onNotify("正在收听：${station.name}")
                                    },
                                    onDelete = if (station.isCustom) {
                                        { scope.launch { service.removeCustomStation(station.id) } }
                                    } else null
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RadioStationRow(
    station: RadioStation,
    onPlay: () -> Unit,
    onDelete: (() -> Unit)?
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.surfaceGlass)
            .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
            .clickable(onClick = onPlay)
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(Icons.Default.Radio, contentDescription = null, tint = colors.accentSecondary)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = station.name,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
                color = colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                text = station.subtitle,
                style = MaterialTheme.typography.labelSmall,
                color = colors.textSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        if (onDelete != null) {
            IconButton(onClick = onDelete) {
                Icon(Icons.Default.Delete, contentDescription = "删除", tint = colors.textSecondary)
            }
        }
        IconButton(onClick = onPlay) {
            Icon(Icons.Default.PlayArrow, contentDescription = "播放", tint = colors.accentPrimary)
        }
    }
}
