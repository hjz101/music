package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.FormatListBulleted
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.AccessAlarm
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.CastConnected
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Forum
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.HighQuality
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.NightlightRound
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.SelfImprovement
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.Spa
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Style
import androidx.compose.material.icons.filled.SurroundSound
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.hjz101.music.MusicApplication
import com.hjz101.music.account.OfficialPlatform
import com.hjz101.music.curation.TrackMetadataAndSocialService
import com.hjz101.music.dsp.AudioTelemetry
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.playback.PlaybackUiState
import com.hjz101.music.smartplay.AutoQueueCandidateScore
import com.hjz101.music.smartplay.TrackMoodHeuristic
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.NowPlayingArchitecture
import com.hjz101.music.ui.visuals.OrbitStylePickerRow
import java.util.Locale

internal enum class NowPlayingToolDestination {
    PARAMETRIC_EQ,
    CONVOLVER_HEAD_TRACKING,
    PITCH_AB_REPEAT,
    STEMS_MIXER,
    HIRES_DSD_INSPECTOR,
    LOSSLESS_SPECTROGRAM,
    CLIP_EXPORT,
    KARAOKE_SING_ALONG,
    SYSTEM_EQ,
    SMART_DJ_CROSSFADE,
    AUTO_QUEUE_RADIO,
    AUDIOBOOK_PODCAST,
    BOOKMARKS,
    BEAT_HAPTICS,
    AMBIENT_MIXER,
    BEDSIDE_CLOCK,
    ALARM_AND_SLEEP,
    DLNA_CAST,
    SYNC_ROOM,
    SONG_RECOGNITION,
    LAN_HANDOFF,
    LAN_WEB_REMOTE,
    CREDITS_COMMENTS_MV,
    ARTIST_ALL_TRACKS,
    TRACK_INSPECTOR,
    CUSTOM_GESTURES,
    VISUALS_SWITCHER,
    THEME_STUDIO,
    DRIVING_MODE,
    POMODORO
}

/**
 * Page 0 (`推荐`) of the 3-page NowPlaying HorizontalPager.
 * Shows Track Info & Quality telemetry, quick Credits/Timeline/Comments/MV cards,
 * clickable Artist entry (`ArtistAllTracksDialog`), and related tracks from `AutoQueueRadioEngine`.
 */
@Composable
internal fun NowPlayingRecommendPage(
    track: Track,
    state: PlaybackUiState,
    rawLyricText: String?,
    telemetry: AudioTelemetry,
    bpmText: String?,
    recommendations: List<AutoQueueCandidateScore>,
    accentColor: Color,
    secondaryColor: Color,
    onOpenArtist: (String) -> Unit,
    onOpenCreditsCommentsMv: () -> Unit,
    onOpenSourceSwitcher: () -> Unit,
    onOpenAutoQueueSettings: () -> Unit,
    onPlayRecommended: (List<Track>, Int) -> Unit,
    onAddNext: (Track) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val creditsSummary = remember(track.stableKey, rawLyricText) {
        if (rawLyricText.isNullOrBlank()) null
        else TrackMetadataAndSocialService.extractCreditsFromLyrics(track, rawLyricText)
    }
    val moodProfile = remember(track.stableKey) { TrackMoodHeuristic.estimate(track) }
    val qualityBadgeText = remember(state.activeQuality, state.preferredQuality, state.qualityDetail, state.qualityVerified) {
        val q = state.activeQuality ?: state.preferredQuality
        buildString {
            append(q.displayName)
            if (!state.qualityDetail.isNullOrBlank()) {
                append(" · ")
                append(state.qualityDetail)
            } else if (state.qualityVerified) {
                append(" ✓")
            }
        }
    }
    val channelBadge = state.playbackChannelLabel.ifBlank {
        state.activeResolverName ?: "智能通道"
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        // 1. Track Info & Audio Quality Card
        item(key = "rec_track_info") {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 22.dp,
                strong = false
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        ArtworkBox(
                            url = track.artworkUrl,
                            sizeDp = 64,
                            cornerRadiusDp = 14
                        )
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = track.title,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Spacer(Modifier.height(4.dp))
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(50))
                                    .background(accentColor.copy(alpha = 0.14f))
                                    .clickable { onOpenArtist(track.artist) }
                                    .padding(horizontal = 10.dp, vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    Icons.Default.Person,
                                    contentDescription = null,
                                    tint = accentColor,
                                    modifier = Modifier.size(14.dp)
                                )
                                Spacer(Modifier.width(4.dp))
                                Text(
                                    text = "${track.artist} · 全部作品 ›",
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = accentColor,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                            if (!track.album.isNullOrBlank()) {
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    text = "专辑：${track.album}",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }

                    // Audio Quality + Playback Channel + Acoustic Telemetry tags
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        InfoMetricChip(
                            label = qualityBadgeText,
                            accent = accentColor,
                            onClick = onOpenSourceSwitcher
                        )
                        InfoMetricChip(
                            label = channelBadge,
                            accent = secondaryColor,
                            onClick = onOpenSourceSwitcher
                        )
                        InfoMetricChip(
                            label = moodProfile.quadrant.displayName,
                            accent = colors.textSecondary
                        )
                        if (!bpmText.isNullOrBlank()) {
                            InfoMetricChip(
                                label = bpmText,
                                accent = accentColor
                            )
                        }
                        if (telemetry.momentaryLufs > -65f) {
                            InfoMetricChip(
                                label = String.format(Locale.US, "%.1f LUFS", telemetry.momentaryLufs),
                                accent = secondaryColor
                            )
                        }
                    }
                }
            }
        }

        // 2. Quick Social & Metadata Cards (Credits / Artist Timeline / Comments / MV)
        item(key = "rec_social_grid") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = "曲目档案与互动",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    val creditsPreview = creditsSummary?.entries?.take(2)?.joinToString(" · ") {
                        "${it.roleLabel}:${it.names.firstOrNull().orEmpty()}"
                    }?.takeIf { it.isNotBlank() } ?: "作词 / 作曲 / 编曲与发行"
                    QuickSocialCard(
                        icon = Icons.Default.Info,
                        title = "制作人员",
                        subtitle = creditsPreview,
                        accent = accentColor,
                        onClick = onOpenCreditsCommentsMv,
                        modifier = Modifier.weight(1f)
                    )
                    QuickSocialCard(
                        icon = Icons.Default.Album,
                        title = "歌手时间线",
                        subtitle = "浏览 ${track.artist} 全部曲目",
                        accent = secondaryColor,
                        onClick = { onOpenArtist(track.artist) },
                        modifier = Modifier.weight(1f)
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    QuickSocialCard(
                        icon = Icons.Default.Forum,
                        title = "热评与乐评",
                        subtitle = "查看听众共鸣与故事",
                        accent = Color(0xFFEC4899),
                        onClick = onOpenCreditsCommentsMv,
                        modifier = Modifier.weight(1f)
                    )
                    QuickSocialCard(
                        icon = Icons.Default.Movie,
                        title = "MV 与现场",
                        subtitle = "检索官方音乐视频",
                        accent = Color(0xFFF59E0B),
                        onClick = onOpenCreditsCommentsMv,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        }

        // 3. Related Songs Section (AutoQueueRadioEngine)
        item(key = "rec_related_header") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "相似歌曲推荐",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "基于声学情绪、节拍与歌手关联即时生成",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary
                    )
                }
                TextButton(onClick = onOpenAutoQueueSettings) {
                    Icon(
                        Icons.Default.Radio,
                        contentDescription = null,
                        tint = accentColor,
                        modifier = Modifier.size(16.dp)
                    )
                    Spacer(Modifier.width(4.dp))
                    Text("无限电台", color = accentColor, style = MaterialTheme.typography.labelMedium)
                }
            }
        }

        if (recommendations.isEmpty()) {
            item(key = "rec_empty") {
                LiquidGlassCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 18.dp
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(18.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Icon(
                            Icons.Default.MusicNote,
                            contentDescription = null,
                            tint = colors.textTertiary,
                            modifier = Modifier.size(28.dp)
                        )
                        Text(
                            text = "曲库中暂无更多待推荐曲目",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Medium,
                            color = colors.textSecondary
                        )
                        Text(
                            text = "点击上方「歌手时间线」可在线探索更多同歌手歌曲",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textTertiary
                        )
                    }
                }
            }
        } else {
            val recommendedTracks = recommendations.map { it.track }
            itemsIndexed(
                items = recommendations,
                key = { idx, item -> "rec:${item.track.stableKey}:$idx" }
            ) { idx, candidate ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfaceGlass)
                        .border(0.7.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                        .clickable { onPlayRecommended(recommendedTracks, idx) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    ArtworkBox(
                        url = candidate.track.artworkUrl,
                        sizeDp = 46,
                        cornerRadiusDp = 10
                    )
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = candidate.track.title,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Spacer(Modifier.height(2.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(
                                text = candidate.track.artist,
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false)
                            )
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = candidate.reason,
                                style = MaterialTheme.typography.labelSmall,
                                color = accentColor,
                                maxLines = 1,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(50))
                                    .background(accentColor.copy(alpha = 0.12f))
                                    .padding(horizontal = 7.dp, vertical = 2.dp)
                            )
                        }
                    }
                    IconButton(onClick = { onAddNext(candidate.track) }) {
                        Icon(
                            Icons.AutoMirrored.Filled.PlaylistAdd,
                            contentDescription = "下一首播放",
                            tint = colors.textSecondary
                        )
                    }
                }
            }
        }

        item(key = "rec_bottom_pad") {
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun InfoMetricChip(
    label: String,
    accent: Color,
    onClick: (() -> Unit)? = null
) {
    val base = Modifier
        .clip(RoundedCornerShape(50))
        .background(accent.copy(alpha = 0.13f))
        .border(0.7.dp, accent.copy(alpha = 0.28f), RoundedCornerShape(50))
    val finalMod = if (onClick != null) base.clickable(onClick = onClick) else base
    Text(
        text = label,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        color = accent,
        maxLines = 1,
        modifier = finalMod.padding(horizontal = 10.dp, vertical = 5.dp)
    )
}

@Composable
private fun QuickSocialCard(
    icon: ImageVector,
    title: String,
    subtitle: String,
    accent: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(18.dp))
            .background(colors.surfaceGlass)
            .border(0.8.dp, colors.borderHairline, RoundedCornerShape(18.dp))
            .clickable(onClick = onClick)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(CircleShape)
                .background(accent.copy(alpha = 0.16f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = accent, modifier = Modifier.size(18.dp))
        }
        Text(
            text = title,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary,
            maxLines = 1
        )
        Text(
            text = subtitle,
            style = MaterialTheme.typography.labelSmall,
            color = colors.textSecondary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )
    }
}

// ==================== Playback Channel & Source / Quality / Speed Switcher ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlaybackSourceAndQualitySheet(
    app: MusicApplication?,
    track: Track,
    state: PlaybackUiState,
    accentColor: Color,
    onOpenPitchAndAb: () -> Unit,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val plugins: List<InstalledPlugin> = if (app != null) {
        val list by app.repository.plugins.collectAsState()
        list.filter { it.isEnabled }
    } else {
        emptyList()
    }
    val platformCode = remember(track.platformCode) { PlatformCode.normalize(track.platformCode) }
    val officialPlatform = remember(platformCode) { OfficialPlatform.fromCode(platformCode) }
    val hasOfficialLogin = remember(app, platformCode) {
        if (app == null || platformCode == null) false
        else !app.accountStore.cookieHeader(platformCode).isNullOrBlank()
    }
    val speedPresets = remember { listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.backgroundBase
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding(),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "播放通道与音质切换",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        val curChannel = state.playbackChannelLabel.ifBlank { "自动调度通道" }
                        Text(
                            text = "当前通道：$curChannel${state.qualityDetail?.let { " · $it" }.orEmpty()}",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
            }

            // Section 1: Playback Source Override
            item {
                Text(
                    text = "音源通道",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
            }

            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SourceOptionRow(
                        title = "自动选择（推荐）",
                        subtitle = "优先命中本地缓存 / 已登录官方直链，失败自动降级 JS 音源",
                        selected = state.preferredSourceOverride == null,
                        accentColor = accentColor,
                        onClick = {
                            app?.playerController?.switchPlaybackSourceAndReplay(null)
                            onNotify("已切换为自动选择通道并重连播放")
                            onDismiss()
                        }
                    )

                    if (officialPlatform != null) {
                        val statusHint = if (hasOfficialLogin) {
                            "已登录 ${officialPlatform.displayName}，直连官方音频流"
                        } else {
                            "未登录 ${officialPlatform.displayName}（请在设置 → 平台账号登录）"
                        }
                        SourceOptionRow(
                            title = "官方直链（${officialPlatform.displayName}）",
                            subtitle = statusHint,
                            selected = state.preferredSourceOverride == "official",
                            enabled = hasOfficialLogin,
                            accentColor = accentColor,
                            onClick = {
                                if (hasOfficialLogin) {
                                    app?.playerController?.switchPlaybackSourceAndReplay("official")
                                    onNotify("已切换至官方直链（${officialPlatform.displayName}）")
                                    onDismiss()
                                } else {
                                    onNotify("请先在「设置 → 平台账号」登录 ${officialPlatform.displayName}")
                                }
                            }
                        )
                    }

                    plugins.forEach { plugin ->
                        SourceOptionRow(
                            title = "JS 音源 · ${plugin.name}",
                            subtitle = "${plugin.protocol.name} v${plugin.version}" +
                                if (plugin.supportedPlatforms.isNotEmpty()) {
                                    " · 支持 ${plugin.supportedPlatforms.joinToString("/")}"
                                } else "",
                            selected = state.preferredSourceOverride == plugin.id,
                            accentColor = accentColor,
                            onClick = {
                                app?.playerController?.switchPlaybackSourceAndReplay(plugin.id)
                                onNotify("已切换音源至「${plugin.name}」并续播")
                                onDismiss()
                            }
                        )
                    }
                }
            }

            item { HorizontalDivider(color = colors.borderHairline) }

            // Section 2: Audio Quality Selector
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "音质偏好",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        AudioQuality.entries.forEach { q ->
                            val selected = state.preferredQuality == q
                            Column(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(if (selected) accentColor.copy(alpha = 0.20f) else colors.surfacePill)
                                    .border(
                                        width = if (selected) 1.2.dp else 0.7.dp,
                                        color = if (selected) accentColor else colors.borderHairline,
                                        shape = RoundedCornerShape(14.dp)
                                    )
                                    .clickable {
                                        app?.playerController?.setPreferredQuality(q)
                                        app?.playerController?.switchPlaybackSourceAndReplay(state.preferredSourceOverride)
                                        onNotify("已切换音质至 ${q.displayName}")
                                        onDismiss()
                                    }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                horizontalAlignment = Alignment.CenterHorizontally
                            ) {
                                Text(
                                    text = q.displayName,
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                    color = if (selected) accentColor else colors.textPrimary
                                )
                                Text(
                                    text = q.code.uppercase(),
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textTertiary
                                )
                            }
                        }
                    }
                }
            }

            item { HorizontalDivider(color = colors.borderHairline) }

            // Section 3: Playback Speed & Pitch Shortcut
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "倍速与变调快捷控制",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(
                            onClick = {
                                onDismiss()
                                onOpenPitchAndAb()
                            }
                        ) {
                            Icon(Icons.Default.Tune, contentDescription = null, tint = accentColor, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("升降调 / A-B 复读", color = accentColor)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        speedPresets.forEach { rate ->
                            val selected = kotlin.math.abs(state.playbackRate - rate) < 0.03f
                            Text(
                                text = String.format(Locale.US, "%.2gx", rate),
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                color = if (selected) colors.accentInkForeground else colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (selected) accentColor else colors.surfacePill)
                                    .clickable {
                                        app?.playerController?.setPlaybackSpeedAndPitch(rate, state.pitchSemitones)
                                        onNotify("播放倍速：${String.format(Locale.US, "%.2gx", rate)}")
                                    }
                                    .padding(horizontal = 14.dp, vertical = 8.dp)
                            )
                        }
                    }
                    if (kotlin.math.abs(state.pitchSemitones) >= 0.05f) {
                        Text(
                            text = "当前变调：${String.format(Locale.US, "%+.1f", state.pitchSemitones)} 半音",
                            style = MaterialTheme.typography.labelSmall,
                            color = accentColor
                        )
                    }
                }
            }

            item { Spacer(Modifier.height(12.dp)) }
        }
    }
}

@Composable
private fun SourceOptionRow(
    title: String,
    subtitle: String,
    selected: Boolean,
    accentColor: Color,
    enabled: Boolean = true,
    onClick: () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(
                when {
                    selected -> accentColor.copy(alpha = 0.16f)
                    enabled -> colors.surfacePill
                    else -> colors.surfacePill.copy(alpha = 0.5f)
                }
            )
            .border(
                width = if (selected) 1.2.dp else 0.7.dp,
                color = if (selected) accentColor else colors.borderHairline,
                shape = RoundedCornerShape(16.dp)
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                text = title,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
                color = if (enabled) colors.textPrimary else colors.textTertiary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = subtitle,
                style = MaterialTheme.typography.labelSmall,
                color = colors.textSecondary,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
        }
        Spacer(Modifier.width(10.dp))
        if (selected) {
            Icon(Icons.Default.CheckCircle, contentDescription = "已选中", tint = accentColor)
        }
    }
}

// ==================== Half-Screen -> Full-Screen Expandable Queue Sheet ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ExpandableQueueModalSheet(
    app: MusicApplication?,
    queue: List<Track>,
    currentIndex: Int,
    playMode: PlayMode,
    accentColor: Color,
    onCycleMode: () -> Unit,
    onSelectIndex: (Int) -> Unit,
    onPlayNext: (Track) -> Unit,
    onRemoveIndex: (Int) -> Unit,
    onClearOthers: () -> Unit,
    onOpenAutoQueueSettings: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    // Starts at half-screen (PartiallyExpanded) and smoothly drags up to full-screen (Expanded)
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
    val autoRadioPrefs = app?.autoQueueRadioStore?.prefs?.collectAsState()?.value

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .navigationBarsPadding()
                .padding(horizontal = 18.dp)
        ) {
            // Header row
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "播放队列（${queue.size}）",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "上拉可展开全屏队列",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textTertiary
                    )
                }
                IconButton(onClick = onCycleMode) {
                    val icon = when (playMode) {
                        PlayMode.SEQUENTIAL -> Icons.AutoMirrored.Filled.FormatListBulleted
                        PlayMode.LOOP_ALL -> Icons.Default.Repeat
                        PlayMode.LOOP_ONE -> Icons.Default.RepeatOne
                        PlayMode.SHUFFLE -> Icons.Default.Shuffle
                    }
                    Icon(icon, contentDescription = "切换播放模式", tint = accentColor)
                }
                if (queue.size > 1) {
                    IconButton(onClick = onClearOthers) {
                        Icon(Icons.Default.DeleteSweep, contentDescription = "清空其它队列", tint = colors.textSecondary)
                    }
                }
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                }
            }

            // Auto-Queue Radio quick toggle banner
            if (app != null && autoRadioPrefs != null) {
                Spacer(Modifier.height(6.dp))
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(
                            if (autoRadioPrefs.enabled) accentColor.copy(alpha = 0.14f)
                            else colors.surfacePill
                        )
                        .clickable { onOpenAutoQueueSettings() }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(
                        Icons.Default.Radio,
                        contentDescription = null,
                        tint = if (autoRadioPrefs.enabled) accentColor else colors.textSecondary,
                        modifier = Modifier.size(18.dp)
                    )
                    Spacer(Modifier.width(8.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "无限相似续播电台 · ${autoRadioPrefs.mode.displayName}",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = autoRadioPrefs.lastReasonSummary ?: "播完当前队列后自动推荐续播",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Switch(
                        checked = autoRadioPrefs.enabled,
                        onCheckedChange = { enabled ->
                            app.autoQueueRadioStore.update { it.copy(enabled = enabled) }
                        }
                    )
                }
            }

            Spacer(Modifier.height(10.dp))

            LazyColumn(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = PaddingValues(bottom = 18.dp)
            ) {
                itemsIndexed(queue, key = { idx, t -> "q:${t.stableKey}:$idx" }) { idx, item ->
                    val active = idx == currentIndex
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(
                                if (active) accentColor.copy(alpha = 0.16f)
                                else colors.surfacePill
                            )
                            .border(
                                width = if (active) 1.dp else 0.5.dp,
                                color = if (active) accentColor.copy(alpha = 0.45f) else Color.Transparent,
                                shape = RoundedCornerShape(14.dp)
                            )
                            .clickable { onSelectIndex(idx) }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = if (active) "▶" else "${idx + 1}",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.Bold,
                            color = if (active) accentColor else colors.textTertiary,
                            modifier = Modifier.width(26.dp)
                        )
                        ArtworkBox(url = item.artworkUrl, sizeDp = 40, cornerRadiusDp = 8)
                        Spacer(Modifier.width(10.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = item.title,
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                                color = if (active) accentColor else colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = item.artist,
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (!active) {
                            IconButton(onClick = { onPlayNext(item) }) {
                                Icon(
                                    Icons.AutoMirrored.Filled.PlaylistAdd,
                                    contentDescription = "下一首播放",
                                    tint = colors.textSecondary,
                                    modifier = Modifier.size(20.dp)
                                )
                            }
                        }
                        IconButton(onClick = { onRemoveIndex(idx) }) {
                            Icon(
                                Icons.Default.Close,
                                contentDescription = "移出队列",
                                tint = colors.textTertiary,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                    }
                }
            }
        }
    }
}

// ==================== One-Tap Architecture / Shader / Orbit Visuals Switcher ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NowPlayingVisualsSwitcherSheet(
    store: CustomThemeStore,
    accentColor: Color,
    onOpenFullArchitecturePicker: () -> Unit,
    onOpenFullShaderSettings: () -> Unit,
    onOpenThemeStudio: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val theme by store.themeConfig.collectAsState()
    val exp by store.experience.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.backgroundBase
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding(),
            contentPadding = PaddingValues(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "播放页形态与视觉引擎",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
            }

            // 1. 4 NowPlaying Architectures
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "四大播放页架构皮肤",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(onClick = { onDismiss(); onOpenFullArchitecturePicker() }) {
                            Text("预览详情", color = accentColor)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        NowPlayingArchitecture.entries.forEach { arch ->
                            val selected = theme.layoutArchitecture == arch
                            Column(
                                modifier = Modifier
                                    .width(148.dp)
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(if (selected) accentColor.copy(alpha = 0.18f) else colors.surfacePill)
                                    .border(
                                        width = if (selected) 1.4.dp else 0.7.dp,
                                        color = if (selected) accentColor else colors.borderHairline,
                                        shape = RoundedCornerShape(16.dp)
                                    )
                                    .clickable { store.selectArchitecture(arch) }
                                    .padding(12.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        text = arch.displayName,
                                        style = MaterialTheme.typography.labelLarge,
                                        fontWeight = FontWeight.Bold,
                                        color = if (selected) accentColor else colors.textPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f)
                                    )
                                    if (selected) {
                                        Icon(Icons.Default.Check, contentDescription = null, tint = accentColor, modifier = Modifier.size(16.dp))
                                    }
                                }
                                Text(
                                    text = arch.subtitle,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textSecondary,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }

            // 2. 360° Orbit Visualizers
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "360° 环绕封面律动光效",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    OrbitStylePickerRow(
                        selected = exp.orbitVisualStyle,
                        accentColor = accentColor,
                        onSelect = { style ->
                            store.updateExperience(exp.copy(orbitVisualStyle = style))
                        }
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.surfacePill)
                            .padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("封面流光动效画框", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = colors.textPrimary)
                            Text("为专辑封面叠加动态虹彩流光边框", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                        }
                        Switch(
                            checked = exp.motionArtworkEnabled,
                            onCheckedChange = { store.updateExperience(exp.copy(motionArtworkEnabled = it)) }
                        )
                    }
                }
            }

            // 3. 120Hz AGSL Audio Shaders
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            text = "120Hz AGSL 动态背景着色器",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        TextButton(onClick = { onDismiss(); onOpenFullShaderSettings() }) {
                            Text("参数精调", color = accentColor)
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        AgslShaderPreset.entries.forEach { preset ->
                            val selected = exp.agslShaderPreset == preset
                            Text(
                                text = preset.displayName,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                color = if (selected) colors.accentInkForeground else colors.textPrimary,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(if (selected) accentColor else colors.surfacePill)
                                    .clickable { store.updateExperience(exp.copy(agslShaderPreset = preset)) }
                                    .padding(horizontal = 14.dp, vertical = 8.dp)
                            )
                        }
                    }
                }
            }

            // 4. Custom Theme Studio link
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(accentColor.copy(alpha = 0.14f))
                        .clickable {
                            onDismiss()
                            onOpenThemeStudio()
                        }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Default.Palette, contentDescription = null, tint = accentColor)
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text("主题配色工坊与跨端主题码", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold, color = colors.textPrimary)
                        Text("自定义主辅色、玻璃强度、壁纸与 XINRAN-THEME 分享码", style = MaterialTheme.typography.labelSmall, color = colors.textSecondary)
                    }
                }
            }

            item { Spacer(Modifier.height(10.dp)) }
        }
    }
}

// ==================== Comprehensive Player More / Tools Menu ====================

private data class ToolGridItem(
    val destination: NowPlayingToolDestination,
    val title: String,
    val subtitle: String,
    val icon: ImageVector,
    val accent: Color
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NowPlayingMoreToolsSheet(
    accentColor: Color,
    secondaryColor: Color,
    onSelectTool: (NowPlayingToolDestination) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)

    val sections = remember(accentColor, secondaryColor) {
        listOf(
            "声学与发烧 DSP" to listOf(
                ToolGridItem(NowPlayingToolDestination.PARAMETRIC_EQ, "参数 EQ 与交叉馈送", "10段参数均衡 / AutoEQ", Icons.Default.Equalizer, accentColor),
                ToolGridItem(NowPlayingToolDestination.CONVOLVER_HEAD_TRACKING, "卷积混响与头追", "IR 空间声场 / 陀螺仪", Icons.Default.SurroundSound, Color(0xFF06B6D4)),
                ToolGridItem(NowPlayingToolDestination.PITCH_AB_REPEAT, "升降调与 A-B 复读", "半音微调 / 练歌循环", Icons.Default.Speed, Color(0xFF8B5CF6)),
                ToolGridItem(NowPlayingToolDestination.STEMS_MIXER, "AI 四轨分轨混音", "人声 / 鼓点 / 贝斯 / 伴奏", Icons.Default.Layers, Color(0xFFEC4899)),
                ToolGridItem(NowPlayingToolDestination.HIRES_DSD_INSPECTOR, "Hi-Res / DSD 解析", "DSD64-256 / 码率检测", Icons.Default.HighQuality, Color(0xFFF59E0B)),
                ToolGridItem(NowPlayingToolDestination.LOSSLESS_SPECTROGRAM, "无损频谱验真", "FFT 声谱热图 / 真假无损", Icons.Default.GraphicEq, Color(0xFF10B981)),
                ToolGridItem(NowPlayingToolDestination.CLIP_EXPORT, "高潮片段剪辑", "铃声制作 / 淡入淡出导出", Icons.Default.ContentCut, Color(0xFFF97316)),
                ToolGridItem(NowPlayingToolDestination.KARAOKE_SING_ALONG, "K 歌实时跟唱", "耳返混响 / 音高轨录制", Icons.Default.Mic, Color(0xFFF43F5E)),
                ToolGridItem(NowPlayingToolDestination.SYSTEM_EQ, "系统原生均衡器", "快捷 5 段硬件 EQ", Icons.Default.GraphicEq, secondaryColor)
            ),
            "智能播放与听书" to listOf(
                ToolGridItem(NowPlayingToolDestination.SMART_DJ_CROSSFADE, "智能 DJ 节拍混音", "BPM 对拍 / 渐入渐出", Icons.Default.Headphones, accentColor),
                ToolGridItem(NowPlayingToolDestination.AUTO_QUEUE_RADIO, "无限相似电台", "声学情绪自动续播", Icons.Default.Radio, Color(0xFF10B981)),
                ToolGridItem(NowPlayingToolDestination.AUDIOBOOK_PODCAST, "有声书与播客模式", "章节跳转 / 专属倍速", Icons.Default.Podcasts, Color(0xFF3B82F6)),
                ToolGridItem(NowPlayingToolDestination.BOOKMARKS, "长音频断点书签", "记录灵感与时间点", Icons.Default.Bookmark, Color(0xFFF97316))
            ),
            "硬件、投屏、助眠与接力" to listOf(
                ToolGridItem(NowPlayingToolDestination.DLNA_CAST, "DLNA 局域网投屏", "音箱 / 电视投屏与遥控", Icons.Default.Cast, Color(0xFFF59E0B)),
                ToolGridItem(NowPlayingToolDestination.SYNC_ROOM, "一起听同步房间", "实时同步进度与弹幕", Icons.Default.Group, Color(0xFFEC4899)),
                ToolGridItem(NowPlayingToolDestination.SONG_RECOGNITION, "听歌识曲", "麦克风声纹 / AudD 识曲", Icons.Default.Mic, Color(0xFF6366F1)),
                ToolGridItem(NowPlayingToolDestination.BEAT_HAPTICS, "节拍触觉反馈", "随低频律动细腻震动", Icons.Default.Vibration, Color(0xFFEC4899)),
                ToolGridItem(NowPlayingToolDestination.AMBIENT_MIXER, "五层白噪音混音", "雨声 / 篝火 / 咖啡馆", Icons.Default.Spa, Color(0xFF14B8A6)),
                ToolGridItem(NowPlayingToolDestination.BEDSIDE_CLOCK, "床头黑胶时钟", "极暗护眼旋转唱盘", Icons.Default.NightlightRound, Color(0xFFF59E0B)),
                ToolGridItem(NowPlayingToolDestination.ALARM_AND_SLEEP, "睡眠定时与音乐闹钟", "音量渐弱 / 晨起唤醒", Icons.Default.AccessAlarm, Color(0xFF6366F1)),
                ToolGridItem(NowPlayingToolDestination.LAN_HANDOFF, "局域网设备接力", "跨设备无缝续播", Icons.Default.CastConnected, Color(0xFF0EA5E9)),
                ToolGridItem(NowPlayingToolDestination.LAN_WEB_REMOTE, "局域网网页遥控", "浏览器远程切歌控音", Icons.Default.Wifi, secondaryColor)
            ),
            "曲目、手势与模式" to listOf(
                ToolGridItem(NowPlayingToolDestination.CREDITS_COMMENTS_MV, "制作人员 / 乐评 / MV", "深度曲目档案与热评", Icons.Default.Forum, Color(0xFFEC4899)),
                ToolGridItem(NowPlayingToolDestination.ARTIST_ALL_TRACKS, "歌手全部作品", "检索同歌手所有歌曲", Icons.Default.Person, accentColor),
                ToolGridItem(NowPlayingToolDestination.TRACK_INSPECTOR, "编辑曲目标签", "覆写歌名 / 歌手 / 封面", Icons.Default.Edit, Color(0xFF64748B)),
                ToolGridItem(NowPlayingToolDestination.CUSTOM_GESTURES, "自定义播放页手势", "封面双击 / 边缘轻扫", Icons.Default.TouchApp, Color(0xFF8B5CF6)),
                ToolGridItem(NowPlayingToolDestination.VISUALS_SWITCHER, "形态皮肤与着色器", "4大形态 / 360°光环", Icons.Default.Style, Color(0xFF06B6D4)),
                ToolGridItem(NowPlayingToolDestination.THEME_STUDIO, "主题配色工坊", "自定义配色与主题码", Icons.Default.Palette, Color(0xFFF43F5E)),
                ToolGridItem(NowPlayingToolDestination.DRIVING_MODE, "车载驾驶模式", "超大按键防误触", Icons.Default.DirectionsCar, Color(0xFF10B981)),
                ToolGridItem(NowPlayingToolDestination.POMODORO, "番茄专注计时", "沉浸工作与学习伴奏", Icons.Default.SelfImprovement, Color(0xFFF59E0B))
            )
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.backgroundBase
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.88f)
                .navigationBarsPadding(),
            contentPadding = PaddingValues(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "播放器百宝箱",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
            }

            sections.forEach { (sectionTitle, tools) ->
                item(key = "sec:$sectionTitle") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            text = sectionTitle,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textSecondary
                        )
                        tools.chunked(2).forEach { pair ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                pair.forEach { tool ->
                                    Row(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(16.dp))
                                            .background(colors.surfaceGlass)
                                            .border(0.7.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                                            .clickable {
                                                onDismiss()
                                                onSelectTool(tool.destination)
                                            }
                                            .padding(horizontal = 12.dp, vertical = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(34.dp)
                                                .clip(RoundedCornerShape(10.dp))
                                                .background(tool.accent.copy(alpha = 0.16f)),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(
                                                tool.icon,
                                                contentDescription = null,
                                                tint = tool.accent,
                                                modifier = Modifier.size(18.dp)
                                            )
                                        }
                                        Spacer(Modifier.width(10.dp))
                                        Column(Modifier.weight(1f)) {
                                            Text(
                                                text = tool.title,
                                                style = MaterialTheme.typography.labelLarge,
                                                fontWeight = FontWeight.SemiBold,
                                                color = colors.textPrimary,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                            Text(
                                                text = tool.subtitle,
                                                style = MaterialTheme.typography.labelSmall,
                                                color = colors.textTertiary,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis
                                            )
                                        }
                                    }
                                }
                                if (pair.size == 1) {
                                    Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                    }
                }
            }

            item { Spacer(Modifier.height(14.dp)) }
        }
    }
}
