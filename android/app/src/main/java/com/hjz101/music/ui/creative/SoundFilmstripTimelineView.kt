package com.hjz101.music.ui.creative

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.EmptyStateCard
import com.hjz101.music.ui.theme.LocalXinranColors
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * #5 声音胶片时间轴（听歌日记流）
 * 1:1 Compose port of iOS SoundFilmstripTimelineView:
 * Left frosted timestamp rail (今天 HH:mm · 深夜/清晨/午后/傍晚), glowing vertical stem,
 * and alternating tilted (-3.0° / +2.8°) frosted filmstrip cards with sprocket perforations.
 */
@Composable
fun SoundFilmstripTimelineView(
    entries: List<PlayHistoryEntry>,
    currentTrackKey: String?,
    bottomPadding: Dp = 120.dp,
    onPlayTrack: (List<Track>, Int) -> Unit,
    modifier: Modifier = Modifier
) {
    if (entries.isEmpty()) {
        EmptyStateCard(
            title = "听歌日记还是空白胶片",
            subtitle = "播放几首喜欢的歌后，这里会自动冲印出你的声音时间轴",
            modifier = modifier
        )
        return
    }

    val tracks = entries.map { it.track }
    LazyColumn(
        modifier = modifier,
        contentPadding = PaddingValues(
            start = 14.dp,
            end = 16.dp,
            top = 8.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(16.dp)
    ) {
        itemsIndexed(entries, key = { idx, e -> "film:${e.track.stableKey}:$idx" }) { idx, entry ->
            FilmstripTimelineRow(
                entry = entry,
                index = idx,
                isPlaying = currentTrackKey == entry.track.stableKey,
                onClick = { onPlayTrack(tracks, idx) }
            )
        }
    }
}

@Composable
private fun FilmstripTimelineRow(
    entry: PlayHistoryEntry,
    index: Int,
    isPlaying: Boolean,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    val tiltDeg = if (index % 2 == 0) -2.8f else 2.6f
    val (dayLabel, timeLabel, periodLabel) = formatFilmstripTimestamp(entry.lastPlayedAtMs)

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        // Left frosted timestamp rail + timeline node
        Column(
            modifier = Modifier.width(68.dp),
            horizontalAlignment = Alignment.End
        ) {
            Text(
                text = dayLabel,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Bold,
                color = if (isPlaying) colors.accentPrimary else colors.textPrimary
            )
            Text(
                text = timeLabel,
                style = MaterialTheme.typography.labelSmall,
                color = colors.textSecondary
            )
            Text(
                text = periodLabel,
                style = MaterialTheme.typography.labelSmall,
                color = colors.accentPrimary.copy(alpha = 0.85f)
            )
        }

        Spacer(Modifier.width(10.dp))

        // Vertical timeline stem + glowing node
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.width(16.dp)
        ) {
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .height(26.dp)
                    .background(colors.accentPrimary.copy(alpha = 0.25f))
            )
            Box(
                modifier = Modifier
                    .size(if (isPlaying) 12.dp else 9.dp)
                    .clip(CircleShape)
                    .background(if (isPlaying) colors.accentPrimary else colors.accentSecondary)
                    .border(2.dp, Color.White.copy(alpha = 0.9f), CircleShape)
            )
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .height(26.dp)
                    .background(colors.accentPrimary.copy(alpha = 0.25f))
            )
        }

        Spacer(Modifier.width(10.dp))

        // Alternating tilted frosted filmstrip card with sprocket holes
        val cardShape = RoundedCornerShape(18.dp)
        Column(
            modifier = Modifier
                .weight(1f)
                .graphicsLayer { rotationZ = tiltDeg }
                .shadow(elevation = if (isPlaying) 12.dp else 6.dp, shape = cardShape)
                .clip(cardShape)
                .background(
                    Brush.linearGradient(
                        listOf(
                            colors.surfaceGlassStrong,
                            colors.accentPrimary.copy(alpha = if (colors.isDark) 0.16f else 0.08f)
                        )
                    )
                )
                .border(
                    width = if (isPlaying) 1.2.dp else 0.8.dp,
                    color = if (isPlaying) colors.accentPrimary else colors.borderSpecular,
                    shape = cardShape
                )
                .clickable(onClick = onClick)
                .padding(horizontal = 10.dp, vertical = 8.dp)
        ) {
            // Top sprocket perforations
            SprocketRow()

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                ArtworkBox(url = entry.track.artworkUrl, sizeDp = 50, cornerRadiusDp = 12)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = entry.track.title,
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = entry.track.artist,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.accentPrimary.copy(alpha = 0.14f))
                        .padding(horizontal = 8.dp, vertical = 3.dp)
                ) {
                    Text(
                        text = "${entry.playCount}次",
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.accentPrimary
                    )
                }
            }

            // Bottom sprocket perforations
            SprocketRow()
        }
    }
}

@Composable
private fun SprocketRow() {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        repeat(8) {
            Box(
                modifier = Modifier
                    .width(10.dp)
                    .height(4.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(colors.borderHairline.copy(alpha = 0.55f))
            )
        }
    }
}

private fun formatFilmstripTimestamp(timestampMs: Long): Triple<String, String, String> {
    val cal = Calendar.getInstance().apply { timeInMillis = timestampMs }
    val now = Calendar.getInstance()
    val sameYear = cal.get(Calendar.YEAR) == now.get(Calendar.YEAR)
    val dayDiff = now.get(Calendar.DAY_OF_YEAR) - cal.get(Calendar.DAY_OF_YEAR)
    val dayLabel = when {
        sameYear && dayDiff == 0 -> "今天"
        sameYear && dayDiff == 1 -> "昨天"
        else -> SimpleDateFormat("MM/dd", Locale.CHINA).format(Date(timestampMs))
    }
    val timeLabel = SimpleDateFormat("HH:mm", Locale.CHINA).format(Date(timestampMs))
    val hour = cal.get(Calendar.HOUR_OF_DAY)
    val period = when (hour) {
        in 0..4 -> "深夜"
        in 5..8 -> "清晨"
        in 9..11 -> "上午"
        in 12..16 -> "午后"
        in 17..19 -> "傍晚"
        else -> "夜晚"
    }
    return Triple(dayLabel, timeLabel, period)
}
