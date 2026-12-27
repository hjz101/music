package com.hjz101.music.ui.visuals

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoStories
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Style
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.hjz101.music.model.PlayMode
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.NowPlayingArchitecture
import com.hjz101.music.ui.theme.OrbitVisualStyle
import com.hjz101.music.ui.theme.PastelMeshBackground
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

/**
 * State contract passed into any NowPlaying architecture skin renderer.
 */
@Immutable
data class NowPlayingSkinState(
    val track: Track?,
    val isPlaying: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val isFavorite: Boolean,
    val playMode: PlayMode,
    val qualityBadge: String = "FLAC 24bit",
    val primaryLyricLine: String = "轻点进入沉浸歌词",
    val secondaryLyricLine: String? = null,
    val accentPrimary: Color = Color(0xFF6C7BFF),
    val accentSecondary: Color = Color(0xFF34D399),
    val orbitStyle: OrbitVisualStyle = OrbitVisualStyle.HALO_PULSE,
    val agslPreset: AgslShaderPreset = AgslShaderPreset.OFF,
    val audioEnergy: Float? = null,
    val spectrumBands: FloatArray? = null,
    val motionArtworkFrame: Boolean = false
)

/**
 * Callback actions contract passed into any NowPlaying architecture skin renderer.
 */
data class NowPlayingSkinActions(
    val onDismiss: () -> Unit = {},
    val onTogglePlayPause: () -> Unit = {},
    val onPrevious: () -> Unit = {},
    val onNext: () -> Unit = {},
    val onSeekMs: (Long) -> Unit = {},
    val onToggleFavorite: () -> Unit = {},
    val onCyclePlayMode: () -> Unit = {},
    val onOpenQueue: () -> Unit = {},
    val onOpenLyrics: () -> Unit = {},
    val onOpenEqualizer: () -> Unit = {},
    val onOpenMoreTools: () -> Unit = {},
    val onOpenArchitecturePicker: () -> Unit = {},
    val onTapArtist: (String) -> Unit = {}
)

/**
 * Top-level router dispatching the active [NowPlayingArchitecture] renderer.
 */
@Composable
fun NowPlayingArchitectureRouter(
    architecture: NowPlayingArchitecture,
    state: NowPlayingSkinState,
    actions: NowPlayingSkinActions,
    modifier: Modifier = Modifier
) {
    when (architecture) {
        NowPlayingArchitecture.APPLE_MUSIC_FLUID ->
            AppleMusicFluidSkin(state = state, actions = actions, modifier = modifier)
        NowPlayingArchitecture.CLASSIC_VINYL_DECK ->
            ClassicVinylDeckSkin(state = state, actions = actions, modifier = modifier)
        NowPlayingArchitecture.RETRO_TTPLAYER ->
            RetroTTPlayerSkin(state = state, actions = actions, modifier = modifier)
        NowPlayingArchitecture.EDITORIAL_MAGAZINE ->
            EditorialMagazineSkin(state = state, actions = actions, modifier = modifier)
    }
}

// ==================== 1. Apple Music Fluid Full-Screen Skin ====================

@Composable
fun AppleMusicFluidSkin(
    state: NowPlayingSkinState,
    actions: NowPlayingSkinActions,
    modifier: Modifier = Modifier
) {
    val coverScale by animateFloatAsState(
        targetValue = if (state.isPlaying) 1.0f else 0.88f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "apple_cover_scale"
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(
                        state.accentPrimary.copy(alpha = 0.72f),
                        Color(0xFF15192B),
                        state.accentSecondary.copy(alpha = 0.36f),
                        Color(0xFF0A0D18)
                    )
                )
            )
    ) {
        if (state.agslPreset.isActive) {
            AgslAudioShaderStage(
                preset = state.agslPreset,
                isPlaying = state.isPlaying,
                primaryColor = state.accentPrimary,
                secondaryColor = state.accentSecondary,
                spectrumBands = state.spectrumBands
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 24.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            SkinHeaderBar(
                badge = state.qualityBadge,
                onDismiss = actions.onDismiss,
                onOpenArchitecturePicker = actions.onOpenArchitecturePicker
            )

            Spacer(Modifier.weight(0.6f))

            Box(modifier = Modifier.graphicsLayer { scaleX = coverScale; scaleY = coverScale }) {
                Orbit360ArtworkStage(
                    artworkUrl = state.track?.artworkUrl,
                    style = state.orbitStyle,
                    isPlaying = state.isPlaying,
                    primaryColor = state.accentPrimary,
                    secondaryColor = state.accentSecondary,
                    artworkSize = 228.dp,
                    stageSize = 310.dp,
                    audioEnergy = state.audioEnergy,
                    spectrumBands = state.spectrumBands,
                    motionArtworkFrame = state.motionArtworkFrame
                )
            }

            Spacer(Modifier.weight(0.5f))

            // Bold left-aligned title & artist + favorite/more pills
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = state.track?.title?.ifBlank { "未播放" } ?: "未播放",
                        fontSize = 23.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        text = buildString {
                            val t = state.track
                            append(t?.artist?.ifBlank { "选择歌曲开始聆听" } ?: "选择歌曲开始聆听")
                            if (!t?.album.isNullOrBlank()) {
                                append(" — ")
                                append(t.album)
                            }
                        },
                        fontSize = 15.sp,
                        color = Color.White.copy(alpha = 0.74f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.clickable {
                            state.track?.artist?.takeIf { it.isNotBlank() }?.let(actions.onTapArtist)
                        }
                    )
                }
                IconButton(onClick = actions.onToggleFavorite) {
                    Icon(
                        imageVector = if (state.isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (state.isFavorite) Color(0xFFFF4D8D) else Color.White.copy(alpha = 0.85f)
                    )
                }
                IconButton(onClick = actions.onOpenMoreTools) {
                    Icon(Icons.Default.MoreHoriz, contentDescription = "更多", tint = Color.White.copy(alpha = 0.85f))
                }
            }

            Spacer(Modifier.height(10.dp))

            // Live 2-line synced lyric capsule (tap opens full lyrics)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.White.copy(alpha = 0.10f))
                    .clickable(onClick = actions.onOpenLyrics)
                    .padding(horizontal = 14.dp, vertical = 10.dp)
            ) {
                Text(
                    text = state.primaryLyricLine,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (!state.secondaryLyricLine.isNullOrBlank()) {
                    Text(
                        text = state.secondaryLyricLine,
                        style = MaterialTheme.typography.bodySmall,
                        color = Color.White.copy(alpha = 0.65f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            Spacer(Modifier.height(12.dp))

            SkinProgressSlider(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                accentColor = Color.White,
                onSeekMs = actions.onSeekMs
            )

            Spacer(Modifier.height(8.dp))

            SkinTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                accentColor = Color.White,
                playButtonBg = Color.White,
                playButtonFg = Color(0xFF111629),
                onTogglePlayPause = actions.onTogglePlayPause,
                onPrevious = actions.onPrevious,
                onNext = actions.onNext,
                onCyclePlayMode = actions.onCyclePlayMode,
                onOpenQueue = actions.onOpenQueue
            )

            Spacer(Modifier.height(10.dp))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceEvenly
            ) {
                IconButton(onClick = actions.onOpenLyrics) {
                    Icon(Icons.Default.Lyrics, contentDescription = "歌词", tint = Color.White.copy(alpha = 0.82f))
                }
                IconButton(onClick = actions.onOpenEqualizer) {
                    Icon(Icons.Default.Equalizer, contentDescription = "均衡器", tint = Color.White.copy(alpha = 0.82f))
                }
                IconButton(onClick = actions.onOpenArchitecturePicker) {
                    Icon(Icons.Default.Style, contentDescription = "切换形态", tint = Color.White.copy(alpha = 0.82f))
                }
            }
        }
    }
}

// ==================== 2. Classic Vinyl Deck Skin ====================

@Composable
fun ClassicVinylDeckSkin(
    state: NowPlayingSkinState,
    actions: NowPlayingSkinActions,
    modifier: Modifier = Modifier
) {
    val infinite = rememberInfiniteTransition(label = "vinyl_deck")
    val spinDeg by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 12000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "platter_spin"
    )
    val tonearmAngle by animateFloatAsState(
        targetValue = if (state.isPlaying) 24f else 2f,
        animationSpec = spring(dampingRatio = 0.75f, stiffness = Spring.StiffnessLow),
        label = "tonearm_angle"
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFF1C1917), Color(0xFF11100F), Color(0xFF231D18))
                )
            )
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 22.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            SkinHeaderBar(
                badge = "33⅓ RPM · ${state.qualityBadge}",
                onDismiss = actions.onDismiss,
                onOpenArchitecturePicker = actions.onOpenArchitecturePicker
            )

            Spacer(Modifier.weight(0.5f))

            // Brushed aluminum turntable platter + animated tonearm
            Box(
                modifier = Modifier
                    .size(306.dp)
                    .clip(RoundedCornerShape(32.dp))
                    .background(
                        Brush.linearGradient(
                            listOf(Color(0xFF2B2724), Color(0xFF1A1715), Color(0xFF332D27))
                        )
                    )
                    .border(1.2.dp, Color(0x44F5D0A9), RoundedCornerShape(32.dp)),
                contentAlignment = Alignment.Center
            ) {
                // Strobe dots + rotating vinyl platter
                Box(
                    modifier = Modifier
                        .size(252.dp)
                        .rotate(if (state.isPlaying) spinDeg else 0f),
                    contentAlignment = Alignment.Center
                ) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val r = size.minDimension / 2f
                        val c = Offset(size.width / 2f, size.height / 2f)
                        drawCircle(color = Color(0xFF8C7B6B).copy(alpha = 0.35f), radius = r, center = c)
                        drawCircle(
                            brush = Brush.radialGradient(
                                listOf(Color(0xFF23252C), Color(0xFF0A0B0E), Color(0xFF1A1D24))
                            ),
                            radius = r - 6.dp.toPx(),
                            center = c
                        )
                        for (g in 1..8) {
                            drawCircle(
                                color = Color.White.copy(alpha = 0.055f),
                                radius = r * (0.44f + g * 0.062f),
                                center = c,
                                style = Stroke(width = 1f)
                            )
                        }
                        // Strobe rim dots
                        for (d in 0 until 24) {
                            val a = (d / 24f) * (2f * PI.toFloat())
                            val dotR = r - 3.dp.toPx()
                            drawCircle(
                                color = Color(0xFFF5D0A9).copy(alpha = 0.45f),
                                radius = 1.6.dp.toPx(),
                                center = Offset(c.x + kotlin.math.cos(a) * dotR, c.y + sin(a) * dotR)
                            )
                        }
                    }

                    // Center album label
                    Box(
                        modifier = Modifier
                            .size(104.dp)
                            .clip(CircleShape)
                            .border(2.dp, Color(0x66F5D0A9), CircleShape)
                            .background(state.accentPrimary.copy(alpha = 0.35f)),
                        contentAlignment = Alignment.Center
                    ) {
                        val artUrl = state.track?.artworkUrl
                        if (!artUrl.isNullOrBlank()) {
                            AsyncImage(
                                model = artUrl,
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize()
                            )
                        } else {
                            Icon(Icons.Default.Album, contentDescription = null, tint = Color(0xFFF5D0A9), modifier = Modifier.size(40.dp))
                        }
                        Box(
                            modifier = Modifier
                                .size(14.dp)
                                .clip(CircleShape)
                                .background(Color(0xFFD6C3A5))
                        )
                    }
                }

                // Pivoted metallic tonearm on top-right
                Canvas(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 18.dp, end = 22.dp)
                        .size(width = 66.dp, height = 160.dp)
                ) {
                    val pivot = Offset(size.width * 0.65f, 16.dp.toPx())
                    val rad = Math.toRadians(tonearmAngle.toDouble())
                    val armLen = size.height * 0.72f
                    val tip = Offset(
                        x = pivot.x - (sin(rad) * armLen).toFloat(),
                        y = pivot.y + (kotlin.math.cos(rad) * armLen).toFloat()
                    )
                    drawLine(
                        color = Color(0xFFD4C4B0),
                        start = pivot,
                        end = tip,
                        strokeWidth = 4.dp.toPx(),
                        cap = StrokeCap.Round
                    )
                    drawCircle(color = Color(0xFFE7DAC9), radius = 11.dp.toPx(), center = pivot)
                    drawCircle(color = Color(0xFF3E3731), radius = 5.dp.toPx(), center = pivot)
                    drawCircle(color = Color(0xFFF59E0B), radius = 5.dp.toPx(), center = tip)
                }
            }

            Spacer(Modifier.weight(0.5f))

            Text(
                text = state.track?.title?.ifBlank { "未播放" } ?: "未播放",
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                color = Color(0xFFFAF5EE),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = state.track?.artist?.ifBlank { "放置唱片开始播放" } ?: "放置唱片开始播放",
                fontSize = 14.sp,
                color = Color(0xFFD6C3A5),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable {
                    state.track?.artist?.takeIf { it.isNotBlank() }?.let(actions.onTapArtist)
                }
            )

            Spacer(Modifier.height(14.dp))

            SkinProgressSlider(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                accentColor = Color(0xFFF59E0B),
                onSeekMs = actions.onSeekMs
            )

            Spacer(Modifier.height(10.dp))

            SkinTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                accentColor = Color(0xFFF5D0A9),
                playButtonBg = Color(0xFFF59E0B),
                playButtonFg = Color(0xFF1A140F),
                onTogglePlayPause = actions.onTogglePlayPause,
                onPrevious = actions.onPrevious,
                onNext = actions.onNext,
                onCyclePlayMode = actions.onCyclePlayMode,
                onOpenQueue = actions.onOpenQueue
            )

            Spacer(Modifier.height(8.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceEvenly
            ) {
                IconButton(onClick = actions.onToggleFavorite) {
                    Icon(
                        if (state.isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (state.isFavorite) Color(0xFFFB7185) else Color(0xFFD6C3A5)
                    )
                }
                IconButton(onClick = actions.onOpenLyrics) {
                    Icon(Icons.Default.Lyrics, contentDescription = "歌词", tint = Color(0xFFD6C3A5))
                }
                IconButton(onClick = actions.onOpenEqualizer) {
                    Icon(Icons.Default.Equalizer, contentDescription = "均衡器", tint = Color(0xFFD6C3A5))
                }
            }
        }
    }
}

// ==================== 3. Retro TTPlayer (千千静听 · 复古迷你) Skin ====================

@Composable
fun RetroTTPlayerSkin(
    state: NowPlayingSkinState,
    actions: NowPlayingSkinActions,
    modifier: Modifier = Modifier
) {
    val ledGreen = Color(0xFF39FF88)
    val ledAmber = Color(0xFFFFC145)
    val infinite = rememberInfiniteTransition(label = "ttplayer_led")
    val barPhase by infinite.animateFloat(
        initialValue = 0f,
        targetValue = (2f * PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1500, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "tt_spectrum"
    )

    Box(
        modifier = modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    listOf(Color(0xFF171C24), Color(0xFF0E1218), Color(0xFF1B212B))
                )
            )
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            SkinHeaderBar(
                badge = "TTPLAYER · RETRO DECK",
                onDismiss = actions.onDismiss,
                onOpenArchitecturePicker = actions.onOpenArchitecturePicker
            )

            // Main LCD / LED Dot-Matrix Deck Panel
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(Color(0xFF09120D))
                    .border(2.dp, Color(0xFF3A4452), RoundedCornerShape(18.dp))
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = formatClock(state.positionMs),
                        fontFamily = FontFamily.Monospace,
                        fontSize = 28.sp,
                        fontWeight = FontWeight.Bold,
                        color = ledGreen
                    )
                    Column(horizontalAlignment = Alignment.End) {
                        Text(
                            text = state.qualityBadge.uppercase(),
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                            color = ledAmber
                        )
                        Text(
                            text = if (state.isPlaying) "STEREO · 48kHz · PLAY" else "STEREO · PAUSED",
                            fontFamily = FontFamily.Monospace,
                            fontSize = 10.sp,
                            color = ledGreen.copy(alpha = 0.72f)
                        )
                    }
                }

                // LED Marquee track strip
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .background(Color(0xFF0D1E15))
                        .border(0.8.dp, ledGreen.copy(alpha = 0.3f), RoundedCornerShape(8.dp))
                        .padding(horizontal = 10.dp, vertical = 8.dp)
                ) {
                    Text(
                        text = "♪ ${state.track?.title ?: "未播放"} - ${state.track?.artist ?: "千千静听模式"}",
                        fontFamily = FontFamily.Monospace,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = ledGreen,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }

                // Classic 20-column segmented LED spectrum analyzer
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(92.dp)
                ) {
                    val cols = 20
                    val gap = 4.dp.toPx()
                    val colW = (size.width - gap * (cols - 1)) / cols
                    val bands = state.spectrumBands
                    for (c in 0 until cols) {
                        val level = if (state.isPlaying) {
                            if (bands != null && bands.isNotEmpty()) {
                                bands[(c * bands.size / cols).coerceIn(0, bands.lastIndex)].coerceIn(0.08f, 1f)
                            } else {
                                (0.2f + 0.72f * abs(sin(barPhase + c * 0.42f))).coerceIn(0.1f, 1f)
                            }
                        } else {
                            0.12f
                        }
                        val segments = 10
                        val activeSegs = (level * segments).toInt().coerceIn(1, segments)
                        val segH = (size.height - (segments - 1) * 3f) / segments
                        for (s in 0 until segments) {
                            val y = size.height - (s + 1) * segH - s * 3f
                            val lit = s < activeSegs
                            val color = when {
                                !lit -> Color(0xFF142A1E)
                                s >= 8 -> Color(0xFFFF4D4D)
                                s >= 6 -> ledAmber
                                else -> ledGreen
                            }
                            drawRoundRect(
                                color = color,
                                topLeft = Offset(c * (colW + gap), y),
                                size = Size(colW, segH),
                                cornerRadius = CornerRadius(2f, 2f)
                            )
                        }
                    }
                }
            }

            // Mini album cover + lyric readout card
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xFF222935))
                    .border(1.dp, Color(0xFF3E4858), RoundedCornerShape(16.dp))
                    .clickable(onClick = actions.onOpenLyrics)
                    .padding(12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    modifier = Modifier
                        .size(64.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(Color(0xFF121720)),
                    contentAlignment = Alignment.Center
                ) {
                    val miniArtUrl = state.track?.artworkUrl
                    if (!miniArtUrl.isNullOrBlank()) {
                        AsyncImage(
                            model = miniArtUrl,
                            contentDescription = null,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize()
                        )
                    } else {
                        Icon(Icons.Default.GraphicEq, contentDescription = null, tint = ledGreen)
                    }
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = state.primaryLyricLine,
                        fontFamily = FontFamily.Monospace,
                        fontSize = 13.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (!state.secondaryLyricLine.isNullOrBlank()) {
                        Text(
                            text = state.secondaryLyricLine,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            color = Color(0xFF9CA3AF),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }

            Spacer(Modifier.weight(1f))

            SkinProgressSlider(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                accentColor = ledGreen,
                onSeekMs = actions.onSeekMs
            )

            // Brushed steel console transport panel
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(20.dp))
                    .background(Color(0xFF232A36))
                    .border(1.dp, Color(0xFF475569), RoundedCornerShape(20.dp))
                    .padding(vertical = 10.dp, horizontal = 8.dp)
            ) {
                SkinTransportRow(
                    isPlaying = state.isPlaying,
                    playMode = state.playMode,
                    accentColor = ledGreen,
                    playButtonBg = ledGreen,
                    playButtonFg = Color(0xFF06160D),
                    onTogglePlayPause = actions.onTogglePlayPause,
                    onPrevious = actions.onPrevious,
                    onNext = actions.onNext,
                    onCyclePlayMode = actions.onCyclePlayMode,
                    onOpenQueue = actions.onOpenQueue
                )
            }
        }
    }
}

// ==================== 4. Editorial Magazine Poster Skin ====================

@Composable
fun EditorialMagazineSkin(
    state: NowPlayingSkinState,
    actions: NowPlayingSkinActions,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color(0xFF0E1016))
    ) {
        // 62% Full-bleed poster artwork hero
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.64f)
                .background(
                    Brush.linearGradient(
                        listOf(state.accentPrimary.copy(alpha = 0.6f), state.accentSecondary.copy(alpha = 0.45f))
                    )
                )
        ) {
            val posterArtUrl = state.track?.artworkUrl
            if (!posterArtUrl.isNullOrBlank()) {
                AsyncImage(
                    model = posterArtUrl,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize()
                )
            } else {
                Icon(
                    Icons.Default.AutoStories,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.35f),
                    modifier = Modifier
                        .align(Alignment.Center)
                        .size(96.dp)
                )
            }
            // Editorial gradient scrim into dark paper bottom
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color.Black.copy(alpha = 0.38f),
                            0.45f to Color.Transparent,
                            0.85f to Color(0xCC0E1016),
                            1.0f to Color(0xFF0E1016)
                        )
                    )
            )
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = 24.dp, vertical = 12.dp)
        ) {
            SkinHeaderBar(
                badge = "XINRAN EDITION · ${state.qualityBadge}",
                onDismiss = actions.onDismiss,
                onOpenArchitecturePicker = actions.onOpenArchitecturePicker
            )

            Spacer(Modifier.weight(1f))

            Text(
                text = "NOW FEATURING",
                fontSize = 11.sp,
                letterSpacing = 2.4.sp,
                fontWeight = FontWeight.Bold,
                color = state.accentSecondary
            )
            Spacer(Modifier.height(6.dp))
            Text(
                text = state.track?.title?.ifBlank { "Untitled Track" } ?: "Untitled Track",
                fontFamily = FontFamily.Serif,
                fontSize = 30.sp,
                lineHeight = 36.sp,
                fontWeight = FontWeight.Bold,
                color = Color(0xFFF8FAFC),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(4.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    text = state.track?.artist?.ifBlank { "Unknown Artist" } ?: "Unknown Artist",
                    fontFamily = FontFamily.Serif,
                    fontSize = 16.sp,
                    color = Color.White.copy(alpha = 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .weight(1f)
                        .clickable {
                            state.track?.artist?.takeIf { it.isNotBlank() }?.let(actions.onTapArtist)
                        }
                )
                IconButton(onClick = actions.onToggleFavorite) {
                    Icon(
                        if (state.isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                        contentDescription = "收藏",
                        tint = if (state.isFavorite) Color(0xFFFB7185) else Color.White.copy(alpha = 0.85f)
                    )
                }
                IconButton(onClick = actions.onOpenLyrics) {
                    Icon(Icons.Default.Lyrics, contentDescription = "歌词", tint = Color.White.copy(alpha = 0.85f))
                }
            }

            Spacer(Modifier.height(6.dp))
            Text(
                text = state.primaryLyricLine,
                fontFamily = FontFamily.Serif,
                fontSize = 14.sp,
                color = Color.White.copy(alpha = 0.68f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.clickable(onClick = actions.onOpenLyrics)
            )

            Spacer(Modifier.height(14.dp))

            SkinProgressSlider(
                positionMs = state.positionMs,
                durationMs = state.durationMs,
                accentColor = state.accentSecondary,
                onSeekMs = actions.onSeekMs
            )

            Spacer(Modifier.height(8.dp))

            SkinTransportRow(
                isPlaying = state.isPlaying,
                playMode = state.playMode,
                accentColor = Color.White,
                playButtonBg = Color.White,
                playButtonFg = Color(0xFF0E1016),
                onTogglePlayPause = actions.onTogglePlayPause,
                onPrevious = actions.onPrevious,
                onNext = actions.onNext,
                onCyclePlayMode = actions.onCyclePlayMode,
                onOpenQueue = actions.onOpenQueue
            )
            Spacer(Modifier.height(8.dp))
        }
    }
}

// ==================== Shared Skin Building Blocks ====================

@Composable
private fun SkinHeaderBar(
    badge: String,
    onDismiss: () -> Unit,
    onOpenArchitecturePicker: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        IconButton(
            onClick = onDismiss,
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.14f))
        ) {
            Icon(Icons.Default.KeyboardArrowDown, contentDescription = "收起", tint = Color.White)
        }
        Spacer(Modifier.weight(1f))
        Box(
            modifier = Modifier
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.14f))
                .clickable(onClick = onOpenArchitecturePicker)
                .padding(horizontal = 12.dp, vertical = 6.dp)
        ) {
            Text(
                text = badge,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Bold,
                color = Color.White
            )
        }
        Spacer(Modifier.weight(1f))
        IconButton(
            onClick = onOpenArchitecturePicker,
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.14f))
        ) {
            Icon(Icons.Default.Style, contentDescription = "切换播放页皮肤", tint = Color.White, modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
private fun SkinProgressSlider(
    positionMs: Long,
    durationMs: Long,
    accentColor: Color,
    onSeekMs: (Long) -> Unit
) {
    val safeDuration = durationMs.coerceAtLeast(1L)
    val fraction = (positionMs.toFloat() / safeDuration.toFloat()).coerceIn(0f, 1f)
    Column(modifier = Modifier.fillMaxWidth()) {
        Slider(
            value = fraction,
            onValueChange = { onSeekMs((it * safeDuration).toLong()) },
            colors = SliderDefaults.colors(
                thumbColor = accentColor,
                activeTrackColor = accentColor,
                inactiveTrackColor = Color.White.copy(alpha = 0.24f)
            )
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(
                text = formatClock(positionMs),
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                color = Color.White.copy(alpha = 0.72f)
            )
            Text(
                text = formatClock(durationMs),
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                color = Color.White.copy(alpha = 0.72f)
            )
        }
    }
}

@Composable
private fun SkinTransportRow(
    isPlaying: Boolean,
    playMode: PlayMode,
    accentColor: Color,
    playButtonBg: Color,
    playButtonFg: Color,
    onTogglePlayPause: () -> Unit,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    onCyclePlayMode: () -> Unit,
    onOpenQueue: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        IconButton(onClick = onCyclePlayMode) {
            val icon = when (playMode) {
                PlayMode.SHUFFLE -> Icons.Default.Shuffle
                PlayMode.LOOP_ONE -> Icons.Default.RepeatOne
                else -> Icons.Default.Repeat
            }
            Icon(icon, contentDescription = "播放模式", tint = accentColor.copy(alpha = 0.85f))
        }
        IconButton(onClick = onPrevious) {
            Icon(Icons.Default.SkipPrevious, contentDescription = "上一首", tint = accentColor, modifier = Modifier.size(34.dp))
        }
        Box(
            modifier = Modifier
                .size(64.dp)
                .shadow(12.dp, CircleShape)
                .clip(CircleShape)
                .background(playButtonBg)
                .clickable(onClick = onTogglePlayPause),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                imageVector = if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                contentDescription = if (isPlaying) "暂停" else "播放",
                tint = playButtonFg,
                modifier = Modifier.size(34.dp)
            )
        }
        IconButton(onClick = onNext) {
            Icon(Icons.Default.SkipNext, contentDescription = "下一首", tint = accentColor, modifier = Modifier.size(34.dp))
        }
        IconButton(onClick = onOpenQueue) {
            Icon(Icons.AutoMirrored.Filled.QueueMusic, contentDescription = "队列", tint = accentColor.copy(alpha = 0.85f))
        }
    }
}

private fun formatClock(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val min = totalSec / 60L
    val sec = totalSec % 60L
    return "%02d:%02d".format(min, sec)
}

// ==================== Architecture Picker Sheet ====================

/**
 * Interactive picker sheet letting the user preview and switch between all 4 NowPlaying architectures.
 */
@Composable
fun NowPlayingArchitecturePickerSheet(
    store: CustomThemeStore,
    accentPrimary: Color,
    accentSecondary: Color,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val theme by store.themeConfig.collectAsState()

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        PastelMeshBackground(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "播放页架构皮肤",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "4 套独立交互骨架，随主题分享码一并同步",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    NowPlayingArchitecture.entries.forEach { arch ->
                        item(key = arch.name) {
                            val selected = theme.layoutArchitecture == arch
                            val previewColors = when (arch) {
                                NowPlayingArchitecture.APPLE_MUSIC_FLUID -> listOf(accentPrimary, accentSecondary)
                                NowPlayingArchitecture.CLASSIC_VINYL_DECK -> listOf(Color(0xFF2B241E), Color(0xFFF59E0B))
                                NowPlayingArchitecture.RETRO_TTPLAYER -> listOf(Color(0xFF0B1F14), Color(0xFF39FF88))
                                NowPlayingArchitecture.EDITORIAL_MAGAZINE -> listOf(Color(0xFF1F2436), Color(0xFFF43F5E))
                            }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(24.dp))
                                    .background(
                                        if (selected) accentPrimary.copy(alpha = if (colors.isDark) 0.24f else 0.14f)
                                        else colors.surfaceGlassStrong
                                    )
                                    .border(
                                        width = if (selected) 1.6.dp else 1.dp,
                                        color = if (selected) accentPrimary else colors.borderHairline,
                                        shape = RoundedCornerShape(24.dp)
                                    )
                                    .clickable { store.selectArchitecture(arch) }
                                    .padding(16.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                // Mini wireframe preview thumbnail
                                Box(
                                    modifier = Modifier
                                        .size(width = 62.dp, height = 84.dp)
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(Brush.verticalGradient(previewColors))
                                        .border(1.dp, Color.White.copy(alpha = 0.25f), RoundedCornerShape(14.dp)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    val icon = when (arch) {
                                        NowPlayingArchitecture.APPLE_MUSIC_FLUID -> Icons.Default.MusicNote
                                        NowPlayingArchitecture.CLASSIC_VINYL_DECK -> Icons.Default.Album
                                        NowPlayingArchitecture.RETRO_TTPLAYER -> Icons.Default.GraphicEq
                                        NowPlayingArchitecture.EDITORIAL_MAGAZINE -> Icons.Default.AutoStories
                                    }
                                    Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(26.dp))
                                }
                                Spacer(Modifier.width(14.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = arch.displayName,
                                        style = MaterialTheme.typography.titleMedium,
                                        fontWeight = FontWeight.Bold,
                                        color = if (selected) accentPrimary else colors.textPrimary
                                    )
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        text = arch.subtitle,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                if (selected) {
                                    Box(
                                        modifier = Modifier
                                            .size(28.dp)
                                            .clip(CircleShape)
                                            .background(accentPrimary),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Default.Check, contentDescription = null, tint = Color.White, modifier = Modifier.size(16.dp))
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
