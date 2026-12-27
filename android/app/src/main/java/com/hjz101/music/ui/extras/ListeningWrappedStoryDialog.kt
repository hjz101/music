package com.hjz101.music.ui.extras

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.library.ListeningHeatmapBuilder
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

enum class WrappedPeriod(val displayName: String, val daysWindow: Int?) {
    LAST_7_DAYS("近 7 天", 7),
    LAST_30_DAYS("近 30 天", 30),
    YEAR_365("近 365 天", 365),
    ALL_TIME("全部", null)
}

@Immutable
data class WrappedArtistRank(
    val artist: String,
    val playCount: Int,
    val listenSec: Long,
    val loyaltyPercent: Double
)

@Immutable
data class WrappedStoryStats(
    val periodLabel: String,
    val totalPlays: Int,
    val totalListenSec: Long,
    val totalMinutes: Int,
    val equivalentMovies: Double,
    val uniqueTrackCount: Int,
    val favoritesCount: Int,
    val playlistsCount: Int,
    val topArtist: WrappedArtistRank?,
    val topArtists: List<WrappedArtistRank>,
    val topFiveSongs: List<PlayHistoryEntry>,
    val hourlyPlays: List<Int>,
    val peakHour: Int,
    val peakHourLabel: String,
    val personaTitle: String,
    val personaSubtitle: String,
    val personaBadges: List<String>,
    val activeDays365: Int,
    val currentStreakDays: Int,
    val longestStreakDays: Int,
    val shareSummaryText: String
)

/**
 * Pure JVM-testable stats engine for the 5-page Annual Listening Wrapped Story,
 * aligned with iOS `ListeningWrappedBuilder`.
 */
object WrappedStoryStatsBuilder {
    fun compute(
        history: List<PlayHistoryEntry>,
        favorites: List<Track> = emptyList(),
        playlists: List<UserPlaylist> = emptyList(),
        period: WrappedPeriod = WrappedPeriod.ALL_TIME,
        nowMs: Long = System.currentTimeMillis(),
        zoneId: ZoneId = ZoneId.systemDefault()
    ): WrappedStoryStats {
        val cutoffMs = period.daysWindow?.let { nowMs - it * 24L * 3600_000L }
        val filtered = if (cutoffMs != null) {
            history.filter { it.lastPlayedAtMs >= cutoffMs }
        } else {
            history
        }

        val totalPlays = filtered.sumOf { it.playCount.coerceAtLeast(0) }
        val totalListenSec = filtered.sumOf { it.totalListenSec.coerceAtLeast(0L) }
        val totalMinutes = max(0, (totalListenSec / 60.0).roundToInt())
        val equivalentMovies = ((totalMinutes / 110.0) * 10.0).roundToInt() / 10.0
        val uniqueTrackCount = filtered.map { it.track.stableKey }.distinct().size

        // Artist ranking & loyalty percentage
        val artistPlays = LinkedHashMap<String, Int>()
        val artistSecs = LinkedHashMap<String, Long>()
        for (entry in filtered) {
            val artist = entry.track.artist.trim().ifBlank { "未知歌手" }
            val plays = entry.playCount.coerceAtLeast(0)
            artistPlays[artist] = (artistPlays[artist] ?: 0) + plays
            artistSecs[artist] = (artistSecs[artist] ?: 0L) + entry.totalListenSec.coerceAtLeast(0L)
        }
        val topArtists = artistPlays.entries
            .sortedWith(
                compareByDescending<Map.Entry<String, Int>> { it.value }
                    .thenByDescending { artistSecs[it.key] ?: 0L }
                    .thenBy { it.key }
            )
            .take(5)
            .map { (artist, plays) ->
                val loyalty = if (totalPlays > 0) {
                    ((plays.toDouble() / totalPlays.toDouble()) * 1000.0).roundToInt() / 10.0
                } else {
                    0.0
                }
                WrappedArtistRank(
                    artist = artist,
                    playCount = plays,
                    listenSec = artistSecs[artist] ?: 0L,
                    loyaltyPercent = loyalty.coerceIn(0.0, 100.0)
                )
            }
        val topArtist = topArtists.firstOrNull()

        // Top 5 songs
        val topFiveSongs = filtered
            .sortedWith(
                compareByDescending<PlayHistoryEntry> { it.playCount }
                    .thenByDescending { it.totalListenSec }
                    .thenByDescending { it.lastPlayedAtMs }
            )
            .take(5)

        // 24-hour distribution & peak hour
        val hourly = IntArray(24)
        for (entry in filtered) {
            val hour = Instant.ofEpochMilli(entry.lastPlayedAtMs).atZone(zoneId).hour
            if (hour in 0..23) {
                hourly[hour] += entry.playCount.coerceAtLeast(1)
            }
        }
        val peakHour = if (hourly.any { it > 0 }) {
            hourly.indices.maxByOrNull { hourly[it] } ?: 21
        } else {
            21
        }
        val peakHourLabel = formatHourPeriod(peakHour)

        val (personaTitle, personaSubtitle, personaBadges) = buildPersona(
            totalPlays = totalPlays,
            uniqueTracks = uniqueTrackCount,
            totalMinutes = totalMinutes,
            topTrack = topFiveSongs.firstOrNull(),
            topArtist = topArtist,
            peakHour = peakHour,
            peakHourLabel = peakHourLabel,
            favoritesCount = favorites.size
        )

        // 365-day calendar streak from existing heatmap builder
        val heatmap = ListeningHeatmapBuilder.build365DayHeatmap(history = history, nowMs = nowMs)

        val shareSummaryText = buildString {
            appendLine("🎧 欣然音乐 · ${period.displayName}听歌故事")
            appendLine("累计陪伴 $totalMinutes 分钟 · $totalPlays 次播放 · $uniqueTrackCount 首曲目")
            topArtist?.let {
                appendLine("本命歌手：${it.artist}（忠诚度 ${String.format(Locale.US, "%.1f", it.loyaltyPercent)}%）")
            }
            topFiveSongs.firstOrNull()?.let {
                appendLine("单曲之王：${it.track.title} - ${it.track.artist}（${it.playCount} 次）")
            }
            appendLine("音乐人格：$personaTitle · 峰值时段 $peakHourLabel")
            append("365 天活跃 ${heatmap.activeDays} 天 · 最长连续打卡 ${heatmap.longestStreakDays} 天")
        }

        return WrappedStoryStats(
            periodLabel = period.displayName,
            totalPlays = totalPlays,
            totalListenSec = totalListenSec,
            totalMinutes = totalMinutes,
            equivalentMovies = equivalentMovies,
            uniqueTrackCount = uniqueTrackCount,
            favoritesCount = favorites.size,
            playlistsCount = playlists.size,
            topArtist = topArtist,
            topArtists = topArtists,
            topFiveSongs = topFiveSongs,
            hourlyPlays = hourly.toList(),
            peakHour = peakHour,
            peakHourLabel = peakHourLabel,
            personaTitle = personaTitle,
            personaSubtitle = personaSubtitle,
            personaBadges = personaBadges,
            activeDays365 = heatmap.activeDays,
            currentStreakDays = heatmap.currentStreakDays,
            longestStreakDays = heatmap.longestStreakDays,
            shareSummaryText = shareSummaryText
        )
    }

    private fun formatHourPeriod(hour: Int): String = when (hour) {
        in 0..4 -> "凌晨深夜（$hour:00）"
        in 5..8 -> "清晨微光（$hour:00）"
        in 9..11 -> "上午专注（$hour:00）"
        in 12..14 -> "午后漫游（$hour:00）"
        in 15..18 -> "黄昏通勤（$hour:00）"
        in 19..21 -> "晚间黄金（$hour:00）"
        else -> "深夜独享（$hour:00）"
    }

    private fun buildPersona(
        totalPlays: Int,
        uniqueTracks: Int,
        totalMinutes: Int,
        topTrack: PlayHistoryEntry?,
        topArtist: WrappedArtistRank?,
        peakHour: Int,
        peakHourLabel: String,
        favoritesCount: Int
    ): Triple<String, String, List<String>> {
        val badges = mutableListOf<String>()
        when {
            peakHour >= 22 || peakHour <= 4 -> badges.add("深夜听觉动物")
            peakHour in 5..9 -> badges.add("早起元气派")
            else -> badges.add("白昼陪伴者")
        }
        when {
            topArtist != null && topArtist.loyaltyPercent >= 40.0 -> badges.add("本命铁粉")
            uniqueTracks >= 30 -> badges.add("曲库探索家")
            else -> badges.add("专情循环派")
        }
        when {
            totalMinutes >= 600 -> badges.add("沉浸 10h+")
            favoritesCount >= 20 -> badges.add("私藏鉴赏家")
            else -> badges.add("轻度漫游者")
        }

        if (peakHour >= 22 || peakHour <= 4) {
            return Triple(
                "深夜微光巡航者",
                "你的听歌峰值落在 $peakHourLabel，戴上耳机就是独属自己的宇宙。",
                badges.take(3)
            )
        }
        if (topTrack != null && totalPlays >= 5 && topTrack.playCount.toDouble() / totalPlays >= 0.30) {
            return Triple(
                "深情单曲循环家",
                "遇到心头好绝不松手，一首歌足以撑起一整段记忆。",
                badges.take(3)
            )
        }
        if (topArtist != null && topArtist.loyaltyPercent >= 45.0) {
            return Triple(
                "忠实灵魂共振者",
                "对 ${topArtist.artist} 的偏爱高达 ${String.format(Locale.US, "%.1f", topArtist.loyaltyPercent)}%，每一段旋律都直击心底。",
                badges.take(3)
            )
        }
        return Triple(
            "全天候旋律漫游者",
            "在 $peakHourLabel 最常与音乐相遇，$uniqueTracks 首不同曲目勾勒出你的声景日常。",
            badges.take(3)
        )
    }
}

/**
 * 5-Page Interactive Annual Listening Wrapped Story Dialog aligned with iOS `ListeningWrappedStoryView`.
 * Features a [HorizontalPager] with top story progress segments, left/right tap navigation,
 * period switching, and a shareable annual card.
 */
@Composable
fun ListeningWrappedStoryDialog(
    history: List<PlayHistoryEntry>,
    favorites: List<Track> = emptyList(),
    playlists: List<UserPlaylist> = emptyList(),
    initialPeriod: WrappedPeriod = WrappedPeriod.YEAR_365,
    onPlayTrack: ((Track) -> Unit)? = null,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var selectedPeriod by remember { mutableStateOf(initialPeriod) }

    val stats = remember(history, favorites, playlists, selectedPeriod) {
        WrappedStoryStatsBuilder.compute(
            history = history,
            favorites = favorites,
            playlists = playlists,
            period = selectedPeriod
        )
    }

    val totalPages = 5
    val pagerState = rememberPagerState(initialPage = 0, pageCount = { totalPages })

    val backdrops = remember {
        listOf(
            listOf(Color(0xFF242E6B), Color(0xFF0F1229)),
            listOf(Color(0xFF5F1F47), Color(0xFF140D1F)),
            listOf(Color(0xFF17514D), Color(0xFF0C1A24)),
            listOf(Color(0xFF3E266B), Color(0xFF110F26)),
            listOf(Color(0xFF1C3B63), Color(0xFF0B1324))
        )
    }

    fun shareStorySummary() {
        val shareIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "欣然音乐 · ${stats.periodLabel}听歌故事")
            putExtra(Intent.EXTRA_TEXT, stats.shareSummaryText)
        }
        runCatching {
            context.startActivity(Intent.createChooser(shareIntent, "分享我的音乐故事"))
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        val pageColors = backdrops[pagerState.currentPage % backdrops.size]
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Brush.linearGradient(pageColors))
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.SpaceBetween
            ) {
                // Top progress segments + period pills + close button
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        for (idx in 0 until totalPages) {
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .height(3.5.dp)
                                    .clip(CircleShape)
                                    .background(
                                        if (idx <= pagerState.currentPage) Color.White else Color.White.opacity(0.28f)
                                    )
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            WrappedPeriod.entries.forEach { period ->
                                val selected = period == selectedPeriod
                                Box(
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(
                                            if (selected) Color.White else Color.White.opacity(0.14f)
                                        )
                                        .clickable { selectedPeriod = period }
                                        .padding(horizontal = 10.dp, vertical = 5.dp)
                                ) {
                                    Text(
                                        text = period.displayName,
                                        fontSize = 11.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = if (selected) Color(0xFF111629) else Color.White
                                    )
                                }
                            }
                        }
                        IconButton(onClick = onDismiss) {
                            Icon(
                                imageVector = Icons.Default.Close,
                                contentDescription = "关闭",
                                tint = Color.White
                            )
                        }
                    }
                }

                // Story pager with tap left/right zones
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .pointerInput(totalPages) {
                            detectTapGestures { offset ->
                                val width = size.width.toFloat().coerceAtLeast(1f)
                                when {
                                    offset.x < width * 0.30f && pagerState.currentPage > 0 -> {
                                        scope.launch { pagerState.animateScrollToPage(pagerState.currentPage - 1) }
                                    }
                                    offset.x > width * 0.70f && pagerState.currentPage < totalPages - 1 -> {
                                        scope.launch { pagerState.animateScrollToPage(pagerState.currentPage + 1) }
                                    }
                                }
                            }
                        }
                ) {
                    if (stats.totalPlays == 0) {
                        EmptyWrappedPlaceholder()
                    } else {
                        HorizontalPager(
                            state = pagerState,
                            modifier = Modifier.fillMaxSize()
                        ) { page ->
                            when (page) {
                                0 -> PageTotalTimeAndTracks(stats)
                                1 -> PageTopArtistLoyalty(stats)
                                2 -> PageTopFiveSongs(stats, onPlayTrack)
                                3 -> PagePersonaAndPeakHour(stats)
                                else -> PageStreakAndShareCard(stats, onShare = ::shareStorySummary)
                            }
                        }
                    }
                }

                // Bottom navigation bar
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TextButton(
                        enabled = pagerState.currentPage > 0,
                        onClick = {
                            scope.launch { pagerState.animateScrollToPage(max(0, pagerState.currentPage - 1)) }
                        }
                    ) {
                        Icon(
                            Icons.AutoMirrored.Filled.KeyboardArrowLeft,
                            contentDescription = null,
                            tint = Color.White.opacity(if (pagerState.currentPage > 0) 0.92f else 0.30f)
                        )
                        Text(
                            "上一页",
                            color = Color.White.opacity(if (pagerState.currentPage > 0) 0.92f else 0.30f)
                        )
                    }

                    Text(
                        text = "${pagerState.currentPage + 1} / $totalPages",
                        style = MaterialTheme.typography.labelMedium,
                        color = Color.White.opacity(0.72f)
                    )

                    if (pagerState.currentPage < totalPages - 1) {
                        TextButton(
                            onClick = {
                                scope.launch { pagerState.animateScrollToPage(pagerState.currentPage + 1) }
                            }
                        ) {
                            Text("下一页", color = Color.White)
                            Icon(
                                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                contentDescription = null,
                                tint = Color.White
                            )
                        }
                    } else {
                        TextButton(onClick = ::shareStorySummary) {
                            Icon(
                                Icons.Default.Share,
                                contentDescription = null,
                                tint = Color(0xFF7DD3FC),
                                modifier = Modifier.size(16.dp)
                            )
                            Spacer(Modifier.width(4.dp))
                            Text("分享卡片", color = Color(0xFF7DD3FC), fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun EmptyWrappedPlaceholder() {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            imageVector = Icons.Default.MusicNote,
            contentDescription = null,
            tint = Color.White.opacity(0.75f),
            modifier = Modifier.size(56.dp)
        )
        Spacer(Modifier.height(14.dp))
        Text(
            text = "该周期暂无听歌记录",
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            color = Color.White
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "多听几首歌，欣然会自动为你编织专属年度音乐故事",
            style = MaterialTheme.typography.bodyMedium,
            color = Color.White.opacity(0.75f),
            textAlign = TextAlign.Center
        )
    }
}

@Composable
private fun PageTotalTimeAndTracks(stats: WrappedStoryStats) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = "欣然 · ${stats.periodLabel}音乐故事",
            style = MaterialTheme.typography.labelLarge,
            letterSpacing = 2.sp,
            color = Color.White.opacity(0.76f)
        )
        Spacer(Modifier.height(16.dp))
        Text(
            text = "${stats.totalMinutes}",
            fontSize = 72.sp,
            fontWeight = FontWeight.Black,
            color = Color.White
        )
        Text(
            text = "分钟的旋律陪伴",
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            color = Color.White.opacity(0.92f)
        )
        Spacer(Modifier.height(16.dp))
        Text(
            text = "累计播放 ${stats.totalPlays} 次 · 跨越 ${stats.uniqueTrackCount} 首不同曲目\n约等于沉浸观看了 ${String.format(Locale.US, "%.1f", stats.equivalentMovies)} 部电影",
            style = MaterialTheme.typography.bodyMedium,
            color = Color.White.opacity(0.80f),
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(24.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            WrappedMetricChip("收藏曲目", "${stats.favoritesCount} 首")
            WrappedMetricChip("自建歌单", "${stats.playlistsCount} 个")
        }
    }
}

@Composable
private fun PageTopArtistLoyalty(stats: WrappedStoryStats) {
    val top = stats.topArtist
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = "陪伴你最久的本命歌手",
            style = MaterialTheme.typography.labelLarge,
            letterSpacing = 1.5.sp,
            color = Color.White.opacity(0.76f)
        )
        Spacer(Modifier.height(20.dp))
        if (top != null) {
            Box(
                modifier = Modifier
                    .size(136.dp)
                    .clip(CircleShape)
                    .background(Color.White.opacity(0.16f))
                    .border(2.dp, Color.White.opacity(0.42f), CircleShape),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = top.artist.take(1).uppercase(),
                    fontSize = 54.sp,
                    fontWeight = FontWeight.Black,
                    color = Color.White
                )
            }
            Spacer(Modifier.height(18.dp))
            Text(
                text = top.artist,
                style = MaterialTheme.typography.headlineMedium,
                fontWeight = FontWeight.ExtraBold,
                color = Color.White,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = "播放 ${top.playCount} 次 · 约 ${max(1, (top.listenSec / 60).toInt())} 分钟",
                style = MaterialTheme.typography.bodyMedium,
                color = Color.White.opacity(0.82f)
            )
            Spacer(Modifier.height(18.dp))
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.White.opacity(0.12f))
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween
                ) {
                    Text("歌手忠诚度", color = Color.White.opacity(0.82f), style = MaterialTheme.typography.labelMedium)
                    Text(
                        "${String.format(Locale.US, "%.1f", top.loyaltyPercent)}%",
                        color = Color(0xFFFDE047),
                        fontWeight = FontWeight.Bold,
                        style = MaterialTheme.typography.labelLarge
                    )
                }
                LinearProgressIndicator(
                    progress = { (top.loyaltyPercent / 100.0).toFloat().coerceIn(0f, 1f) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(8.dp)
                        .clip(CircleShape),
                    color = Color(0xFFFDE047),
                    trackColor = Color.White.opacity(0.20f)
                )
            }
        }
    }
}

@Composable
private fun PageTopFiveSongs(
    stats: WrappedStoryStats,
    onPlayTrack: ((Track) -> Unit)?
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 22.dp),
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = "${stats.periodLabel} · Top 5 荣耀榜",
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            color = Color.White,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth()
        )
        Spacer(Modifier.height(16.dp))
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            stats.topFiveSongs.forEachIndexed { idx, entry ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color.White.opacity(if (idx == 0) 0.18f else 0.11f))
                        .clickable(enabled = onPlayTrack != null) { onPlayTrack?.invoke(entry.track) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Text(
                        text = "#${idx + 1}",
                        fontWeight = FontWeight.Black,
                        color = if (idx == 0) Color(0xFFFDE047) else Color.White.opacity(0.72f),
                        modifier = Modifier.width(28.dp)
                    )
                    ArtworkBox(url = entry.track.artworkUrl, sizeDp = 42, cornerRadiusDp = 10)
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = entry.track.title,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = entry.track.artist,
                            style = MaterialTheme.typography.bodySmall,
                            color = Color.White.opacity(0.74f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Text(
                        text = "${entry.playCount} 次",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.Bold,
                        color = Color.White.opacity(0.90f)
                    )
                }
            }
        }
    }
}

@Composable
private fun PagePersonaAndPeakHour(stats: WrappedStoryStats) {
    val maxHourly = remember(stats.hourlyPlays) { max(1, stats.hourlyPlays.maxOrNull() ?: 1) }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Text(
            text = "你的专属音乐人格",
            style = MaterialTheme.typography.labelLarge,
            letterSpacing = 1.5.sp,
            color = Color.White.opacity(0.76f)
        )
        Spacer(Modifier.height(10.dp))
        Text(
            text = stats.personaTitle,
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Black,
            color = Color.White,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = stats.personaSubtitle,
            style = MaterialTheme.typography.bodyMedium,
            color = Color.White.opacity(0.84f),
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(14.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            stats.personaBadges.forEach { badge ->
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.White.opacity(0.18f))
                        .padding(horizontal = 12.dp, vertical = 6.dp)
                ) {
                    Text(
                        text = "# $badge",
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = Color.White
                    )
                }
            }
        }
        Spacer(Modifier.height(26.dp))
        Text(
            text = "24 小时声景作息 · 峰值 ${stats.peakHourLabel}",
            style = MaterialTheme.typography.labelMedium,
            color = Color.White.opacity(0.82f)
        )
        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(110.dp)
                .padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
            verticalAlignment = Alignment.Bottom
        ) {
            stats.hourlyPlays.forEachIndexed { hour, count ->
                val fraction = (count.toFloat() / maxHourly.toFloat()).coerceIn(0.06f, 1f)
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight(fraction)
                        .clip(RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp))
                        .background(
                            if (hour == stats.peakHour) Color(0xFF38BDF8) else Color.White.opacity(0.42f)
                        )
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            listOf("0:00", "06:00", "12:00", "18:00", "23:00").forEach { label ->
                Text(label, fontSize = 10.sp, color = Color.White.opacity(0.68f))
            }
        }
    }
}

@Composable
private fun PageStreakAndShareCard(
    stats: WrappedStoryStats,
    onShare: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            imageVector = Icons.Default.LocalFireDepartment,
            contentDescription = null,
            tint = Color(0xFFFB923C),
            modifier = Modifier.size(44.dp)
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "365 天听歌打卡与纪念卡",
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.Bold,
            color = Color.White
        )
        Spacer(Modifier.height(16.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            WrappedMetricChip("活跃天数", "${stats.activeDays365} 天", Modifier.weight(1f))
            WrappedMetricChip("当前连击", "${stats.currentStreakDays} 天", Modifier.weight(1f))
            WrappedMetricChip("最长连续", "${stats.longestStreakDays} 天", Modifier.weight(1f))
        }
        Spacer(Modifier.height(18.dp))
        // Styled Share Card Preview
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(
                    Brush.linearGradient(
                        listOf(Color.White.opacity(0.18f), Color.White.opacity(0.08f))
                    )
                )
                .border(1.dp, Color.White.opacity(0.28f), RoundedCornerShape(22.dp))
                .padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(
                text = "XINRAN WRAPPED · ${stats.periodLabel}",
                style = MaterialTheme.typography.labelSmall,
                letterSpacing = 1.5.sp,
                color = Color(0xFF7DD3FC)
            )
            Text(
                text = stats.personaTitle,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Black,
                color = Color.White
            )
            Text(
                text = "${stats.totalMinutes} 分钟 · ${stats.totalPlays} 次播放 · 本命 ${stats.topArtist?.artist ?: "多元探索"}",
                style = MaterialTheme.typography.bodySmall,
                color = Color.White.opacity(0.86f)
            )
            stats.topFiveSongs.firstOrNull()?.let { top ->
                Text(
                    text = "年度单曲：${top.track.title} · ${top.track.artist}",
                    style = MaterialTheme.typography.bodySmall,
                    color = Color(0xFFFDE047),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
        Spacer(Modifier.height(18.dp))
        Button(
            onClick = onShare,
            colors = ButtonDefaults.buttonColors(
                containerColor = Color.White,
                contentColor = Color(0xFF111629)
            ),
            shape = CircleShape,
            modifier = Modifier.fillMaxWidth()
        ) {
            Icon(Icons.Default.Share, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text("分享我的年度音乐报告", fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun WrappedMetricChip(
    label: String,
    value: String,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(16.dp))
            .background(Color.White.opacity(0.12f))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(text = value, fontWeight = FontWeight.Bold, color = Color.White, style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.height(2.dp))
        Text(text = label, color = Color.White.opacity(0.72f), style = MaterialTheme.typography.labelSmall)
    }
}

private fun Color.opacity(alpha: Float): Color = copy(alpha = alpha)
