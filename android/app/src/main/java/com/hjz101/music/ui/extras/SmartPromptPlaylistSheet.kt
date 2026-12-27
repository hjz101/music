package com.hjz101.music.ui.extras

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.curation.TrackTagStore
import com.hjz101.music.model.Track
import com.hjz101.music.storage.LibraryStore
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

/**
 * Natural-language smart playlist generator sheet aligned with iOS `SmartPromptPlaylistSheet`.
 * Parses Chinese/English mood, energy, tempo, scene, time-of-day, artist, and count prompts,
 * curates from local library + favorites + history + tags (+ optional catalog search),
 * and supports one-tap play or saving as a persistent [com.hjz101.music.model.UserPlaylist].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SmartPromptPlaylistSheet(
    libraryStore: LibraryStore,
    pluginRepository: PluginRepository,
    catalogService: CatalogService? = null,
    trackTagStore: TrackTagStore? = null,
    allowRemoteSearch: Boolean = true,
    onPlayTracks: (tracks: List<Track>, startIndex: Int) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    val localTracks by libraryStore.localTracks.collectAsState()
    val playlists by libraryStore.playlists.collectAsState()
    val history by libraryStore.history.collectAsState()
    val favorites by pluginRepository.favorites.collectAsState()
    val tagsByTrack = if (trackTagStore != null) {
        trackTagStore.tagsByTrack.collectAsState().value
    } else {
        emptyMap()
    }

    var promptText by remember { mutableStateOf("") }
    var useOnlineCatalog by remember(allowRemoteSearch, catalogService) {
        mutableStateOf(allowRemoteSearch && catalogService != null)
    }
    var isGenerating by remember { mutableStateOf(false) }
    var generationResult by remember { mutableStateOf<SmartPromptGenerationResult?>(null) }
    var savedPlaylistName by remember { mutableStateOf<String?>(null) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    val livePlanPreview = remember(promptText) {
        if (promptText.isBlank()) null else SmartPromptPlaylistEngine.parsePrompt(promptText)
    }

    fun triggerGenerate(inputPrompt: String = promptText) {
        val clean = inputPrompt.trim()
        if (clean.isEmpty() || isGenerating) return
        scope.launch {
            isGenerating = true
            errorMessage = null
            savedPlaylistName = null
            try {
                val libraryPool = buildList {
                    addAll(localTracks)
                    playlists.forEach { addAll(it.tracks) }
                }
                val result = SmartPromptPlaylistEngine.generateWithCatalog(
                    prompt = clean,
                    libraryTracks = libraryPool,
                    favorites = favorites,
                    history = history,
                    tagsByTrack = tagsByTrack,
                    catalogService = if (useOnlineCatalog) catalogService else null,
                    allowRemoteSearch = useOnlineCatalog
                )
                generationResult = result
                if (result.tracks.isEmpty()) {
                    errorMessage = "当前曲库与搜索未匹配到曲目，请尝试更换关键词或开启在线检索"
                }
            } catch (t: Throwable) {
                errorMessage = t.message?.takeIf { it.isNotBlank() } ?: "生成失败，请稍后重试"
            } finally {
                isGenerating = false
            }
        }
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
                    Icon(
                        imageVector = Icons.Default.AutoAwesome,
                        contentDescription = null,
                        tint = colors.accentPrimary
                    )
                    Column {
                        Text(
                            text = "自然语言智能歌单",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "描述场景、心情、时段或曲目数量，如「深夜 舒缓 华语 25首」",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            OutlinedTextField(
                value = promptText,
                onValueChange = { promptText = it },
                modifier = Modifier.fillMaxWidth(),
                placeholder = { Text("例如：深夜 舒缓 华语 25首 / workout energetic 15") },
                minLines = 2,
                maxLines = 3,
                shape = RoundedCornerShape(16.dp),
                trailingIcon = {
                    if (promptText.isNotEmpty()) {
                        IconButton(onClick = { promptText = "" }) {
                            Icon(Icons.Default.Clear, contentDescription = "清空")
                        }
                    }
                }
            )

            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = PaddingValues(vertical = 2.dp)
            ) {
                items(SmartPromptPlaylistEngine.presetPrompts) { preset ->
                    FilterChip(
                        selected = promptText.trim() == preset,
                        onClick = {
                            promptText = preset
                            triggerGenerate(preset)
                        },
                        label = {
                            Text(
                                text = preset,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    )
                }
            }

            if (livePlanPreview != null) {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    item {
                        IntentBadgePill(
                            text = "目标 ${livePlanPreview.targetCount} 首",
                            highlight = true
                        )
                    }
                    items(livePlanPreview.moodTags) { tag ->
                        IntentBadgePill(text = tag, highlight = false)
                    }
                    livePlanPreview.tempo?.let { tempo ->
                        item { IntentBadgePill(text = tempo.displayName, highlight = false) }
                    }
                }
            }

            if (catalogService != null && allowRemoteSearch) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "结合多平台在线曲库补全",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "优先匹配本地收藏、播放历史与标签，关闭则纯本地生成",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textTertiary
                        )
                    }
                    Switch(
                        checked = useOnlineCatalog,
                        onCheckedChange = { useOnlineCatalog = it }
                    )
                }
            }

            Button(
                onClick = { triggerGenerate() },
                enabled = promptText.trim().isNotEmpty() && !isGenerating,
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp)
            ) {
                if (isGenerating) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                        color = MaterialTheme.colorScheme.onPrimary
                    )
                    Spacer(Modifier.width(8.dp))
                    Text("正在解析意图并策展曲目…")
                } else {
                    Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("一键生成专属歌单")
                }
            }

            errorMessage?.let { msg ->
                Surface(
                    color = MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.45f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text(
                        text = msg,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }

            savedPlaylistName?.let { name ->
                Surface(
                    color = colors.accentSecondary.copy(alpha = 0.16f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.CheckCircle,
                            contentDescription = null,
                            tint = colors.accentSecondary,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = "已保存为本地歌单「$name」",
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                    }
                }
            }

            val result = generationResult
            if (result != null && result.tracks.isNotEmpty()) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "${result.plan.suggestedName}（${result.tracks.size} 首）",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Button(
                        onClick = { onPlayTracks(result.tracks, 0) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp)
                    ) {
                        Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("立即播放")
                    }
                    OutlinedButton(
                        onClick = {
                            scope.launch {
                                val created = libraryStore.createPlaylist(result.plan.suggestedName)
                                for (track in result.tracks.asReversed()) {
                                    libraryStore.addTrackToPlaylist(created.id, track)
                                }
                                savedPlaylistName = created.name
                            }
                        },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp)
                    ) {
                        Icon(
                            Icons.AutoMirrored.Filled.PlaylistAdd,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(Modifier.width(4.dp))
                        Text("存为歌单")
                    }
                }

                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(260.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    itemsIndexed(result.scored, key = { idx, item -> "${idx}_${item.track.stableKey}" }) { index, item ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.surfaceGlass)
                                .border(0.75.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                .clickable { onPlayTracks(result.tracks, index) }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            ArtworkBox(url = item.track.artworkUrl, sizeDp = 42, cornerRadiusDp = 10)
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = item.track.title,
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = item.track.artist,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                if (item.matchedReasons.isNotEmpty()) {
                                    Text(
                                        text = item.matchedReasons.joinToString(" · "),
                                        style = MaterialTheme.typography.labelSmall,
                                        color = colors.accentPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                }
                            }
                            Box(
                                modifier = Modifier
                                    .size(28.dp)
                                    .clip(CircleShape)
                                    .background(colors.accentPrimary.copy(alpha = 0.15f)),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(
                                    imageVector = Icons.Default.PlayArrow,
                                    contentDescription = "播放",
                                    tint = colors.accentPrimary,
                                    modifier = Modifier.size(16.dp)
                                )
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

@Composable
private fun IntentBadgePill(text: String, highlight: Boolean) {
    val colors = LocalXinranColors.current
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(
                if (highlight) colors.accentPrimary.copy(alpha = 0.18f) else colors.surfacePill
            )
            .border(
                width = 0.75.dp,
                color = if (highlight) colors.accentPrimary.copy(alpha = 0.45f) else colors.borderHairline,
                shape = CircleShape
            )
            .padding(horizontal = 10.dp, vertical = 4.dp)
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.SemiBold,
            color = if (highlight) colors.accentPrimary else colors.textSecondary
        )
    }
}
