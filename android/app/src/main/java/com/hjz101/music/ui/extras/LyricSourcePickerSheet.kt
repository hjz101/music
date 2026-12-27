package com.hjz101.music.ui.extras

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Restore
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.lyrics.AmllLyricProvider
import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.lyrics.LyricMatcher
import com.hjz101.music.lyrics.LyricOverrideStore
import com.hjz101.music.lyrics.LyricTimelineEditorCodec
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.Track
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import com.hjz101.music.storage.PluginRepository
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

enum class LyricSyncBadge(val label: String) {
    WORD_TIMED("逐字"),
    LINE_SYNCED("逐行"),
    PLAIN_TEXT("纯文本")
}

enum class LyricSourceKind(val label: String) {
    AMLL("AMLL"),
    OFFICIAL("官方"),
    LRCLIB("LRCLIB"),
    PLUGIN("插件")
}

data class LyricSourceCandidate(
    val id: String,
    val sourceName: String,
    val sourceKind: LyricSourceKind,
    val matchedTitle: String,
    val matchedArtist: String,
    val document: LyricDocument,
    val rawLrcPayload: String,
    val matchScore: Int,
    val syncBadge: LyricSyncBadge,
    val hasTranslation: Boolean,
    val previewLines: List<String>
)

/**
 * Multi-source lyric candidate search & serialization engine spanning:
 * - Official platforms ([CatalogService])
 * - AMLL TTML ([AmllLyricProvider])
 * - LRCLIB (`https://lrclib.net/api/search`)
 * - Installed JS plugins ([PluginRepository])
 */
object LyricSourceSearchEngine {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }
    private const val LRCLIB_SEARCH_URL = "https://lrclib.net/api/search"
    private const val PER_SOURCE_TIMEOUT_MS = 8_000L

    fun classifySyncBadge(doc: LyricDocument): LyricSyncBadge = when {
        doc.isSynced && doc.hasWordTiming -> LyricSyncBadge.WORD_TIMED
        doc.isSynced -> LyricSyncBadge.LINE_SYNCED
        else -> LyricSyncBadge.PLAIN_TEXT
    }

    /**
     * Serializes a [LyricDocument] into LRC / Enhanced LRC (preserving word timing `<mm:ss.xx>`
     * and same-timestamp bilingual translations) so [LyricOverrideStore] & [LrcParser] round-trip faithfully.
     */
    fun serializeDocumentToLrc(
        doc: LyricDocument,
        title: String? = null,
        artist: String? = null
    ): String {
        if (!doc.isSynced) {
            return doc.lines.mapNotNull { it.text.trim().takeIf(String::isNotEmpty) }.joinToString("\n")
        }
        val rows = mutableListOf<String>()
        title?.trim()?.takeIf { it.isNotEmpty() }?.let { rows.add("[ti:${it.replace("[", "(").replace("]", ")")}]") }
        artist?.trim()?.takeIf { it.isNotEmpty() }?.let { rows.add("[ar:${it.replace("[", "(").replace("]", ")")}]") }

        for (line in doc.lines.sortedBy { it.timeSec }) {
            val cleanText = line.text.replace('\n', ' ').trim()
            if (cleanText.isEmpty()) continue
            val stamp = LyricTimelineEditorCodec.formatLrcTimestamp(line.timeSec)
            if (line.words.isNotEmpty()) {
                val wordBody = buildString {
                    for (w in line.words) {
                        val wStamp = formatEnhancedWordTag(w.startSec)
                        append(wStamp).append(w.text)
                    }
                }
                rows.add(stamp + wordBody)
            } else {
                rows.add(stamp + cleanText)
            }
            val trans = line.translation?.replace('\n', ' ')?.trim()
            if (!trans.isNullOrEmpty()) {
                rows.add(stamp + trans)
            }
        }
        return rows.joinToString("\n")
    }

    private fun formatEnhancedWordTag(seconds: Double): String {
        val clamped = if (seconds.isFinite()) max(0.0, seconds) else 0.0
        val totalCs = (clamped * 100.0).roundToInt()
        val cs = totalCs % 100
        val totalSec = totalCs / 100
        val secs = totalSec % 60
        val mins = totalSec / 60
        return String.format(Locale.US, "<%02d:%02d.%02d>", mins, secs, cs)
    }

    fun parseLrclibSearchResponse(body: String, target: Track): List<LyricSourceCandidate> {
        val array = runCatching { json.parseToJsonElement(body) as? JsonArray }.getOrNull() ?: return emptyList()
        val out = mutableListOf<LyricSourceCandidate>()
        for ((index, element) in array.take(10).withIndex()) {
            val obj = element as? JsonObject ?: continue
            val title = obj["trackName"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            val artist = obj["artistName"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            val album = obj["albumName"]?.jsonPrimitive?.contentOrNull?.trim()
            val duration = obj["duration"]?.jsonPrimitive?.doubleOrNull
            val synced = obj["syncedLyrics"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            val plain = obj["plainLyrics"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            val rawPayload = synced.ifBlank { plain }
            if (rawPayload.isBlank()) continue

            val doc = LrcParser.parse(rawPayload)
            if (doc.lines.isEmpty()) continue

            val candidateTrack = Track(
                id = obj["id"]?.jsonPrimitive?.contentOrNull ?: "lrclib_$index",
                sourceId = "lrclib",
                platformCode = null,
                title = title.ifBlank { target.title },
                artist = artist.ifBlank { target.artist },
                album = album,
                durationSec = duration
            )
            val rawScore = LyricMatcher.scoreCandidateTrack(target, candidateTrack)
            val normalizedScore = rawScore.roundToInt().coerceIn(20, 100)
            out.add(
                buildCandidate(
                    id = "lrclib_${candidateTrack.id}_$index",
                    sourceName = "LRCLIB 公共词库",
                    sourceKind = LyricSourceKind.LRCLIB,
                    matchedTitle = candidateTrack.title,
                    matchedArtist = candidateTrack.artist,
                    doc = doc,
                    matchScore = normalizedScore,
                    explicitRawLrc = rawPayload
                )
            )
        }
        return out
    }

    suspend fun searchAllSources(
        track: Track,
        catalogService: CatalogService? = null,
        pluginRepository: PluginRepository? = null,
        amllProvider: AmllLyricProvider = AmllLyricProvider(),
        httpClient: HttpBridgeClient = OkHttpBridgeClient(),
        customQuery: String? = null
    ): List<LyricSourceCandidate> = withContext(Dispatchers.IO) {
        val query = customQuery?.trim()?.takeIf { it.isNotEmpty() } ?: LyricMatcher.buildSearchQuery(track)

        coroutineScope {
            val amllDeferred = async {
                withTimeoutOrNull(PER_SOURCE_TIMEOUT_MS) {
                    try {
                        val doc = amllProvider.fetchLyricDocument(track)
                        if (doc != null && doc.lines.isNotEmpty()) {
                            listOf(
                                buildCandidate(
                                    id = "amll_${track.stableKey}",
                                    sourceName = "AMLL TTML 逐字库",
                                    sourceKind = LyricSourceKind.AMLL,
                                    matchedTitle = track.title,
                                    matchedArtist = track.artist,
                                    doc = doc,
                                    matchScore = 98
                                )
                            )
                        } else {
                            emptyList()
                        }
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        emptyList()
                    }
                }.orEmpty()
            }

            val officialDeferred = async {
                if (catalogService == null) return@async emptyList()
                withTimeoutOrNull(PER_SOURCE_TIMEOUT_MS) {
                    val out = mutableListOf<LyricSourceCandidate>()
                    try {
                        val direct = catalogService.fetchLyrics(track)
                        if (direct != null && direct.lines.isNotEmpty()) {
                            out.add(
                                buildCandidate(
                                    id = "official_direct_${track.stableKey}",
                                    sourceName = "官方平台直连",
                                    sourceKind = LyricSourceKind.OFFICIAL,
                                    matchedTitle = track.title,
                                    matchedArtist = track.artist,
                                    doc = direct,
                                    matchScore = 95
                                )
                            )
                        }
                        if (query.isNotBlank()) {
                            val hits = catalogService.searchAll(query).take(3)
                            for (hit in hits) {
                                if (hit.stableKey == track.stableKey) continue
                                val hitDoc = runCatching { catalogService.fetchLyrics(hit) }.getOrNull()
                                if (hitDoc != null && hitDoc.lines.isNotEmpty()) {
                                    val score = LyricMatcher.scoreCandidateTrack(track, hit).roundToInt().coerceIn(30, 96)
                                    out.add(
                                        buildCandidate(
                                            id = "official_hit_${hit.stableKey}",
                                            sourceName = "官方平台 (${hit.platformCode ?: hit.sourceId})",
                                            sourceKind = LyricSourceKind.OFFICIAL,
                                            matchedTitle = hit.title,
                                            matchedArtist = hit.artist,
                                            doc = hitDoc,
                                            matchScore = score
                                        )
                                    )
                                }
                            }
                        }
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        // Ignore partial source failure
                    }
                    out
                }.orEmpty()
            }

            val lrclibDeferred = async {
                if (query.isBlank()) return@async emptyList()
                withTimeoutOrNull(PER_SOURCE_TIMEOUT_MS) {
                    try {
                        val encoded = URLEncoder.encode(query, StandardCharsets.UTF_8.name())
                        val resp = httpClient.send(
                            BridgeHttpRequest(
                                url = "$LRCLIB_SEARCH_URL?q=$encoded",
                                method = "GET",
                                headers = mapOf(
                                    "User-Agent" to "XinranMusic/1.0 (Android)",
                                    "Accept" to "application/json"
                                ),
                                timeoutMs = PER_SOURCE_TIMEOUT_MS
                            )
                        )
                        if (resp.statusCode in 200..299) {
                            parseLrclibSearchResponse(resp.body, track)
                        } else {
                            emptyList()
                        }
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        emptyList()
                    }
                }.orEmpty()
            }

            val pluginDeferred = async {
                if (pluginRepository == null) return@async emptyList()
                withTimeoutOrNull(PER_SOURCE_TIMEOUT_MS) {
                    val out = mutableListOf<LyricSourceCandidate>()
                    try {
                        val pluginDoc = pluginRepository.fetchLyrics(track, preferBestMatch = true)
                        if (pluginDoc != null && pluginDoc.lines.isNotEmpty()) {
                            out.add(
                                buildCandidate(
                                    id = "plugin_best_${track.stableKey}",
                                    sourceName = "JS 音源插件聚合",
                                    sourceKind = LyricSourceKind.PLUGIN,
                                    matchedTitle = track.title,
                                    matchedArtist = track.artist,
                                    doc = pluginDoc,
                                    matchScore = 88
                                )
                            )
                        }
                    } catch (c: CancellationException) {
                        throw c
                    } catch (_: Throwable) {
                        // Ignore partial plugin failure
                    }
                    out
                }.orEmpty()
            }

            val merged = amllDeferred.await() + officialDeferred.await() + lrclibDeferred.await() + pluginDeferred.await()
            deduplicateAndRank(merged)
        }
    }

    private fun buildCandidate(
        id: String,
        sourceName: String,
        sourceKind: LyricSourceKind,
        matchedTitle: String,
        matchedArtist: String,
        doc: LyricDocument,
        matchScore: Int,
        explicitRawLrc: String? = null
    ): LyricSourceCandidate {
        val badge = classifySyncBadge(doc)
        val hasTrans = doc.lines.any { !it.translation.isNullOrBlank() }
        val preview = doc.lines
            .map { it.text.trim() }
            .filter { it.isNotEmpty() }
            .take(3)
        val lrcPayload = explicitRawLrc?.takeIf { !doc.hasWordTiming && !hasTrans }
            ?: serializeDocumentToLrc(doc, title = matchedTitle, artist = matchedArtist)
        return LyricSourceCandidate(
            id = id,
            sourceName = sourceName,
            sourceKind = sourceKind,
            matchedTitle = matchedTitle,
            matchedArtist = matchedArtist,
            document = doc,
            rawLrcPayload = lrcPayload,
            matchScore = matchScore,
            syncBadge = badge,
            hasTranslation = hasTrans,
            previewLines = preview
        )
    }

    private fun deduplicateAndRank(candidates: List<LyricSourceCandidate>): List<LyricSourceCandidate> {
        val seen = HashSet<String>()
        val unique = mutableListOf<LyricSourceCandidate>()
        val sorted = candidates.sortedWith(
            compareByDescending<LyricSourceCandidate> {
                val badgeBonus = when (it.syncBadge) {
                    LyricSyncBadge.WORD_TIMED -> 40
                    LyricSyncBadge.LINE_SYNCED -> 20
                    LyricSyncBadge.PLAIN_TEXT -> 0
                }
                val transBonus = if (it.hasTranslation) 8 else 0
                it.matchScore + badgeBonus + transBonus
            }.thenByDescending { it.document.lines.size }
        )
        for (c in sorted) {
            val fp = "${c.sourceKind.name}|${c.syncBadge.name}|${c.previewLines.joinToString("|").take(80)}"
            if (seen.add(fp)) {
                unique.add(c)
            }
        }
        return unique
    }
}

/**
 * Manual Lyric Source Picker sheet aligned with iOS `LyricSourcePickerSheet`.
 * Searches Official platforms, AMLL TTML, LRCLIB, and JS plugins concurrently, displays
 * sync badges (逐字 / 逐行 / 纯文本) & line previews, and writes selection directly into
 * [LyricOverrideStore] while refreshing active playback lyrics.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LyricSourcePickerSheet(
    track: Track,
    lyricOverrideStore: LyricOverrideStore,
    catalogService: CatalogService? = null,
    pluginRepository: PluginRepository? = null,
    playerController: MusicPlayerController? = null,
    onApplied: (LyricDocument) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val overrides by lyricOverrideStore.overrides.collectAsState()
    val hasCustomOverride = !overrides[track.stableKey]?.customLrc.isNullOrBlank()

    var queryText by remember(track.stableKey) { mutableStateOf(LyricMatcher.buildSearchQuery(track)) }
    var selectedFilter by remember { mutableStateOf<LyricSourceKind?>(null) }
    var candidates by remember(track.stableKey) { mutableStateOf<List<LyricSourceCandidate>>(emptyList()) }
    var isLoading by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    fun runSearch(query: String = queryText) {
        scope.launch {
            isLoading = true
            errorMessage = null
            try {
                candidates = LyricSourceSearchEngine.searchAllSources(
                    track = track,
                    catalogService = catalogService,
                    pluginRepository = pluginRepository,
                    customQuery = query
                )
            } catch (c: CancellationException) {
                throw c
            } catch (t: Throwable) {
                errorMessage = LogRedactor.redact(t.message ?: "搜索词源失败")
            } finally {
                isLoading = false
            }
        }
    }

    LaunchedEffect(track.stableKey) {
        runSearch(queryText)
    }

    val visibleCandidates = remember(candidates, selectedFilter) {
        if (selectedFilter == null) candidates else candidates.filter { it.sourceKind == selectedFilter }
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
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Default.Lyrics, contentDescription = null, tint = colors.accentPrimary)
                    Column {
                        Text(
                            text = "手动切换词源",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "${track.title} · ${track.artist}",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
                if (hasCustomOverride) {
                    TextButton(
                        onClick = {
                            scope.launch {
                                lyricOverrideStore.setCustomLrc(track.stableKey, null)
                                playerController?.refreshLyrics()
                                onDismiss()
                            }
                        }
                    ) {
                        Icon(Icons.Default.Restore, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("还原默认", color = MaterialTheme.colorScheme.error)
                    }
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                OutlinedTextField(
                    value = queryText,
                    onValueChange = { queryText = it },
                    modifier = Modifier.weight(1f),
                    singleLine = true,
                    placeholder = { Text("输入歌名 / 歌手微调搜索") },
                    shape = RoundedCornerShape(14.dp)
                )
                IconButton(
                    onClick = { runSearch() },
                    enabled = !isLoading
                ) {
                    if (isLoading) {
                        CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                    } else {
                        Icon(Icons.Default.Search, contentDescription = "搜索", tint = colors.accentPrimary)
                    }
                }
            }

            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                item {
                    FilterChip(
                        selected = selectedFilter == null,
                        onClick = { selectedFilter = null },
                        label = { Text("全部 (${candidates.size})") }
                    )
                }
                items(LyricSourceKind.entries) { kind ->
                    val count = candidates.count { it.sourceKind == kind }
                    FilterChip(
                        selected = selectedFilter == kind,
                        onClick = { selectedFilter = if (selectedFilter == kind) null else kind },
                        label = { Text("${kind.label} ($count)") }
                    )
                }
            }

            errorMessage?.let { msg ->
                Text(
                    text = msg,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error
                )
            }

            if (isLoading && candidates.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        CircularProgressIndicator()
                        Spacer(Modifier.height(10.dp))
                        Text(
                            "正在并发检索 官方 / AMLL / LRCLIB / 插件词源…",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                }
            } else if (visibleCandidates.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(180.dp),
                    contentAlignment = Alignment.Center
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Text(
                            text = "未匹配到可用词源候选",
                            style = MaterialTheme.typography.titleMedium,
                            color = colors.textPrimary
                        )
                        TextButton(onClick = { runSearch() }) {
                            Icon(Icons.Default.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("重新搜索")
                        }
                    }
                }
            } else {
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(340.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    items(visibleCandidates, key = { it.id }) { candidate ->
                        LyricCandidateCard(
                            candidate = candidate,
                            onApply = {
                                scope.launch {
                                    lyricOverrideStore.setCustomLrc(track.stableKey, candidate.rawLrcPayload)
                                    playerController?.refreshLyrics()
                                    onApplied(candidate.document)
                                    onDismiss()
                                }
                            }
                        )
                    }
                }
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

@Composable
private fun LyricCandidateCard(
    candidate: LyricSourceCandidate,
    onApply: () -> Unit
) {
    val colors = LocalXinranColors.current
    val badgeColor = when (candidate.syncBadge) {
        LyricSyncBadge.WORD_TIMED -> colors.accentPrimary
        LyricSyncBadge.LINE_SYNCED -> colors.accentSecondary
        LyricSyncBadge.PLAIN_TEXT -> colors.textTertiary
    }

    Surface(
        color = colors.surfaceGlass,
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier
            .fillMaxWidth()
            .border(0.75.dp, colors.borderHairline, RoundedCornerShape(16.dp))
            .clickable(onClick = onApply)
    ) {
        Column(
            modifier = Modifier.padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(
                    text = candidate.sourceName,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false)
                )
                SyncPill(text = candidate.syncBadge.label, tint = badgeColor)
                if (candidate.hasTranslation) {
                    SyncPill(text = "双语", tint = Color(0xFF10B981))
                }
                Spacer(Modifier.weight(1f))
                Text(
                    text = "匹配 ${candidate.matchScore}%",
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textSecondary
                )
            }

            Text(
                text = "${candidate.matchedTitle} · ${candidate.matchedArtist} (${candidate.document.lines.size} 行)",
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )

            if (candidate.previewLines.isNotEmpty()) {
                Text(
                    text = candidate.previewLines.joinToString("\n"),
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textTertiary,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

@Composable
private fun SyncPill(text: String, tint: Color) {
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(tint.copy(alpha = 0.16f))
            .padding(horizontal = 8.dp, vertical = 2.dp)
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.Bold,
            color = tint
        )
    }
}
