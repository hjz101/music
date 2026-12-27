package com.hjz101.music.ui.visuals

import androidx.compose.animation.core.Animatable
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
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.OrbitVisualStyle
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

private data class TapBurstState(
    val id: Int,
    val origin: Offset
)

/**
 * 360-degree surround audio rhythm stage drawn strictly AROUND the album artwork (never below it).
 * Supports 5 surround visualizers ([OrbitVisualStyle]), optional animated motion-artwork frame,
 * and interactive cover tap ripple + sparkle particle burst without navigating away to lyrics.
 */
@Composable
fun Orbit360ArtworkStage(
    artworkUrl: String?,
    style: OrbitVisualStyle,
    isPlaying: Boolean,
    primaryColor: Color,
    secondaryColor: Color,
    modifier: Modifier = Modifier,
    artworkSize: Dp = 216.dp,
    stageSize: Dp = 316.dp,
    audioEnergy: Float? = null,
    spectrumBands: FloatArray? = null,
    motionArtworkFrame: Boolean = false,
    onCoverTapFeedback: (() -> Unit)? = null
) {
    val scope = rememberCoroutineScope()
    var phase by remember { mutableFloatStateOf(0f) }
    var vinylDegrees by remember { mutableFloatStateOf(0f) }
    var smoothedEnergy by remember { mutableFloatStateOf(0.22f) }

    // Interactive cover tap burst (does NOT jump to lyrics)
    var burstCounter by remember { mutableIntStateOf(0) }
    var activeBurst by remember { mutableStateOf<TapBurstState?>(null) }
    val burstProgress = remember { Animatable(1f) }
    val tapBounceScale = remember { Animatable(1f) }

    LaunchedEffect(isPlaying, style) {
        var lastNs = 0L
        while (isPlaying) {
            withFrameNanos { ns ->
                if (lastNs == 0L) {
                    lastNs = ns
                    return@withFrameNanos
                }
                val dt = ((ns - lastNs) / 1_000_000_000f).coerceIn(0f, 0.08f)
                lastNs = ns
                phase = (phase + dt * 2.1f) % (2f * PI.toFloat() * 100f)
                vinylDegrees = (vinylDegrees + dt * 28f) % 360f
                val targetEnergy = audioEnergy?.coerceIn(0f, 1f)
                    ?: (0.35f + 0.45f * abs(sin(phase * 1.15f)) + 0.18f * abs(cos(phase * 2.4f))).coerceIn(0.15f, 1f)
                smoothedEnergy += (targetEnergy - smoothedEnergy) * 0.25f
            }
        }
        if (!isPlaying) {
            smoothedEnergy = 0.12f
        }
    }

    val motionTransition = rememberInfiniteTransition(label = "motion_artwork")
    val motionPan by motionTransition.animateFloat(
        initialValue = -1f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 7600, easing = LinearEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "motion_pan"
    )
    val playScale by animateFloatAsState(
        targetValue = if (isPlaying) 1.0f else 0.92f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "play_scale"
    )

    val useCircularArtwork = style == OrbitVisualStyle.VINYL_GLOW ||
        style == OrbitVisualStyle.PARTICLE_RING ||
        style == OrbitVisualStyle.AURORA_ORBIT
    val coverShape = if (useCircularArtwork) CircleShape else RoundedCornerShape(28.dp)

    Box(
        modifier = modifier.size(stageSize),
        contentAlignment = Alignment.Center
    ) {
        // 360-degree surround visualizer layer drawn strictly around the cover perimeter
        Canvas(modifier = Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2f, size.height / 2f)
            val coverRadius = artworkSize.toPx() / 2f
            val outerLimit = size.minDimension / 2f - 4.dp.toPx()

            when (style) {
                OrbitVisualStyle.HALO_PULSE -> drawHaloPulseOrbit(
                    center = center,
                    innerR = coverRadius,
                    outerR = outerLimit,
                    phase = phase,
                    energy = smoothedEnergy,
                    primary = primaryColor,
                    secondary = secondaryColor
                )
                OrbitVisualStyle.PARTICLE_RING -> drawParticleRingOrbit(
                    center = center,
                    innerR = coverRadius,
                    outerR = outerLimit,
                    phase = phase,
                    energy = smoothedEnergy,
                    primary = primaryColor,
                    secondary = secondaryColor
                )
                OrbitVisualStyle.VINYL_GLOW -> drawVinylGlowOrbit(
                    center = center,
                    innerR = coverRadius,
                    outerR = outerLimit,
                    vinylDeg = vinylDegrees,
                    energy = smoothedEnergy,
                    primary = primaryColor,
                    secondary = secondaryColor
                )
                OrbitVisualStyle.AURORA_ORBIT -> drawAuroraOrbit(
                    center = center,
                    innerR = coverRadius,
                    outerR = outerLimit,
                    phase = phase,
                    energy = smoothedEnergy,
                    primary = primaryColor,
                    secondary = secondaryColor
                )
                OrbitVisualStyle.WAVE_CROWN -> drawWaveCrownOrbit(
                    center = center,
                    innerR = coverRadius,
                    outerR = outerLimit,
                    phase = phase,
                    energy = smoothedEnergy,
                    bands = spectrumBands,
                    primary = primaryColor,
                    secondary = secondaryColor
                )
            }
        }

        // Album artwork core with interactive tap ripple + optional motion-artwork ken-burns frame
        Box(
            modifier = Modifier
                .size(artworkSize)
                .graphicsLayer {
                    val combinedScale = playScale * tapBounceScale.value
                    scaleX = combinedScale
                    scaleY = combinedScale
                    if (style == OrbitVisualStyle.VINYL_GLOW) {
                        rotationZ = vinylDegrees
                    }
                }
                .shadow(
                    elevation = if (isPlaying) 22.dp else 10.dp,
                    shape = coverShape,
                    ambientColor = primaryColor.copy(alpha = 0.45f),
                    spotColor = primaryColor.copy(alpha = 0.55f)
                )
                .clip(coverShape)
                .background(
                    Brush.linearGradient(
                        listOf(primaryColor.copy(alpha = 0.35f), secondaryColor.copy(alpha = 0.28f))
                    )
                )
                .border(
                    width = 1.2.dp,
                    color = Color.White.copy(alpha = 0.28f),
                    shape = coverShape
                )
                .pointerInput(Unit) {
                    detectTapGestures { tapOffset ->
                        burstCounter += 1
                        activeBurst = TapBurstState(id = burstCounter, origin = tapOffset)
                        onCoverTapFeedback?.invoke()
                        scope.launch {
                            burstProgress.snapTo(0f)
                            burstProgress.animateTo(1f, tween(durationMillis = 620, easing = LinearEasing))
                        }
                        scope.launch {
                            tapBounceScale.snapTo(0.95f)
                            tapBounceScale.animateTo(1f, spring(dampingRatio = 0.45f, stiffness = Spring.StiffnessMedium))
                        }
                    }
                },
            contentAlignment = Alignment.Center
        ) {
            if (!artworkUrl.isNullOrBlank()) {
                AsyncImage(
                    model = artworkUrl,
                    contentDescription = "专辑封面",
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            if (motionArtworkFrame && isPlaying) {
                                scaleX = 1.12f + 0.04f * sin(phase * 0.4f)
                                scaleY = 1.12f + 0.04f * sin(phase * 0.4f)
                                translationX = motionPan * 10f
                                translationY = cos(phase * 0.35f) * 6f
                            }
                        }
                )
            } else {
                Icon(
                    imageVector = Icons.Default.MusicNote,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.85f),
                    modifier = Modifier.size(64.dp)
                )
            }

            // Optional motion-artwork specular sweep sheen
            if (motionArtworkFrame && isPlaying) {
                Canvas(modifier = Modifier.fillMaxSize()) {
                    val sweepX = ((motionPan + 1f) * 0.5f) * size.width * 1.4f - size.width * 0.2f
                    drawRect(
                        brush = Brush.linearGradient(
                            colors = listOf(Color.Transparent, Color.White.copy(alpha = 0.16f), Color.Transparent),
                            start = Offset(sweepX - 90f, 0f),
                            end = Offset(sweepX + 90f, size.height)
                        )
                    )
                }
            }

            // Center spindle hole when in VINYL_GLOW mode
            if (style == OrbitVisualStyle.VINYL_GLOW) {
                Box(
                    modifier = Modifier
                        .size(22.dp)
                        .clip(CircleShape)
                        .background(Color(0xFF10131C))
                        .border(2.dp, Color.White.copy(alpha = 0.42f), CircleShape)
                )
            }
        }

        // Foreground interactive tap ripple + sparkle burst overlay
        val burst = activeBurst
        val progress = burstProgress.value
        if (burst != null && progress < 0.99f) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val coverOffsetX = (size.width - artworkSize.toPx()) / 2f
                val coverOffsetY = (size.height - artworkSize.toPx()) / 2f
                val origin = Offset(coverOffsetX + burst.origin.x, coverOffsetY + burst.origin.y)
                val alpha = (1f - progress).coerceIn(0f, 1f)

                // Expanding shockwave ripple
                drawCircle(
                    color = primaryColor.copy(alpha = alpha * 0.65f),
                    radius = (16.dp.toPx() + progress * artworkSize.toPx() * 0.65f),
                    center = origin,
                    style = Stroke(width = (3.5f * alpha).coerceAtLeast(1f).dp.toPx())
                )
                drawCircle(
                    color = Color.White.copy(alpha = alpha * 0.55f),
                    radius = (8.dp.toPx() + progress * artworkSize.toPx() * 0.48f),
                    center = origin,
                    style = Stroke(width = 1.6.dp.toPx())
                )

                // 12 radial sparkle particles
                val sparkles = 12
                for (i in 0 until sparkles) {
                    val angle = (i.toFloat() / sparkles) * (2f * PI.toFloat()) + burst.id * 0.41f
                    val dist = (14.dp.toPx() + progress * (54.dp.toPx() + (i % 3) * 18.dp.toPx()))
                    val px = origin.x + cos(angle) * dist
                    val py = origin.y + sin(angle) * dist
                    val dotR = (4.2f - progress * 3.0f).coerceAtLeast(1f).dp.toPx()
                    drawCircle(
                        color = if (i % 2 == 0) Color.White.copy(alpha = alpha) else secondaryColor.copy(alpha = alpha),
                        radius = dotR,
                        center = Offset(px, py)
                    )
                }
            }
        }
    }
}

private fun DrawScope.drawHaloPulseOrbit(
    center: Offset,
    innerR: Float,
    outerR: Float,
    phase: Float,
    energy: Float,
    primary: Color,
    secondary: Color
) {
    val span = (outerR - innerR).coerceAtLeast(12f)
    // Soft radiant aura behind the artwork
    drawCircle(
        brush = Brush.radialGradient(
            colors = listOf(
                primary.copy(alpha = (0.34f + energy * 0.28f).coerceIn(0.15f, 0.7f)),
                secondary.copy(alpha = 0.16f + energy * 0.14f),
                Color.Transparent
            ),
            center = center,
            radius = outerR
        ),
        radius = outerR,
        center = center
    )
    // 3 concentric breathing pulse rings
    for (ring in 0 until 3) {
        val wave = ((phase * 0.22f + ring * 0.33f) % 1f)
        val r = innerR + span * (0.15f + wave * 0.85f)
        val alpha = (1f - wave) * (0.28f + energy * 0.55f)
        drawCircle(
            color = if (ring % 2 == 0) primary.copy(alpha = alpha) else secondary.copy(alpha = alpha),
            radius = r,
            center = center,
            style = Stroke(width = (2.8f - wave * 1.6f).coerceAtLeast(0.8f).dp.toPx())
        )
    }
}

private fun DrawScope.drawParticleRingOrbit(
    center: Offset,
    innerR: Float,
    outerR: Float,
    phase: Float,
    energy: Float,
    primary: Color,
    secondary: Color
) {
    val baseOrbit = innerR + (outerR - innerR) * 0.45f
    drawCircle(
        color = primary.copy(alpha = 0.22f + energy * 0.2f),
        radius = baseOrbit,
        center = center,
        style = Stroke(width = 1.2.dp.toPx())
    )
    val count = 36
    for (i in 0 until count) {
        val baseAngle = (i.toFloat() / count) * (2f * PI.toFloat())
        val speed = if (i % 2 == 0) 0.42f else -0.28f
        val angle = baseAngle + phase * speed
        val radialJitter = sin(phase * 1.9f + i * 0.85f) * (outerR - innerR) * (0.18f + energy * 0.28f)
        val r = (baseOrbit + radialJitter).coerceIn(innerR + 6f, outerR - 4f)
        val pos = Offset(center.x + cos(angle) * r, center.y + sin(angle) * r)
        val dotSize = ((2.2f + (i % 3) * 1.1f) * (0.85f + energy * 0.65f)).dp.toPx()
        val col = when (i % 3) {
            0 -> primary
            1 -> secondary
            else -> Color.White
        }
        drawCircle(color = col.copy(alpha = (0.48f + energy * 0.45f).coerceIn(0.3f, 0.96f)), radius = dotSize, center = pos)
    }
}

private fun DrawScope.drawVinylGlowOrbit(
    center: Offset,
    innerR: Float,
    outerR: Float,
    vinylDeg: Float,
    energy: Float,
    primary: Color,
    secondary: Color
) {
    // Ambient neon rim under vinyl
    drawCircle(
        brush = Brush.radialGradient(
            listOf(primary.copy(alpha = 0.25f + energy * 0.28f), Color.Transparent),
            center = center,
            radius = outerR
        ),
        radius = outerR,
        center = center
    )
    val discR = outerR - 4.dp.toPx()
    drawCircle(
        brush = Brush.radialGradient(
            listOf(Color(0xFF1E222D), Color(0xFF0B0D13), Color(0xFF191D28)),
            center = center,
            radius = discR
        ),
        radius = discR,
        center = center
    )
    // Micro grooves between inner artwork edge and disc edge
    val grooveSteps = 6
    val step = (discR - innerR) / (grooveSteps + 1)
    for (g in 1..grooveSteps) {
        drawCircle(
            color = Color.White.copy(alpha = 0.08f + (if (g == grooveSteps) energy * 0.16f else 0f)),
            radius = innerR + g * step,
            center = center,
            style = Stroke(width = 1.dp.toPx())
        )
    }
    // Rotating specular light sweeps
    val sweepArcR = (innerR + discR) * 0.5f
    drawArc(
        color = secondary.copy(alpha = 0.25f + energy * 0.25f),
        startAngle = vinylDeg - 35f,
        sweepAngle = 54f,
        useCenter = false,
        topLeft = Offset(center.x - sweepArcR, center.y - sweepArcR),
        size = androidx.compose.ui.geometry.Size(sweepArcR * 2f, sweepArcR * 2f),
        style = Stroke(width = (discR - innerR) * 0.42f, cap = StrokeCap.Round)
    )
}

private fun DrawScope.drawAuroraOrbit(
    center: Offset,
    innerR: Float,
    outerR: Float,
    phase: Float,
    energy: Float,
    primary: Color,
    secondary: Color
) {
    val midR = innerR + (outerR - innerR) * 0.44f
    val maxAmp = (outerR - innerR) * (0.28f + energy * 0.34f)
    val layers = listOf(
        Triple(primary, 3f, 0f),
        Triple(secondary, 4f, 1.9f),
        Triple(Color(0xFFA5F3FC), 5f, 3.6f)
    )
    layers.forEachIndexed { idx, (col, lobes, shift) ->
        val path = Path()
        val segments = 72
        for (i in 0..segments) {
            val angle = (i.toFloat() / segments) * (2f * PI.toFloat())
            val wave = sin(angle * lobes + phase * (1.1f + idx * 0.3f) + shift) * maxAmp * (1f - idx * 0.18f)
            val r = (midR + wave).coerceIn(innerR + 4f, outerR - 2f)
            val x = center.x + cos(angle) * r
            val y = center.y + sin(angle) * r
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        path.close()
        drawPath(
            path = path,
            color = col.copy(alpha = (0.42f + energy * 0.42f).coerceIn(0.25f, 0.9f)),
            style = Stroke(width = (3.4f - idx * 0.7f).dp.toPx(), cap = StrokeCap.Round)
        )
    }
}

private fun DrawScope.drawWaveCrownOrbit(
    center: Offset,
    innerR: Float,
    outerR: Float,
    phase: Float,
    energy: Float,
    bands: FloatArray?,
    primary: Color,
    secondary: Color
) {
    val rays = 64
    val baseR = innerR + 6.dp.toPx()
    val maxLen = (outerR - baseR).coerceAtLeast(8f)
    for (i in 0 until rays) {
        val angle = (i.toFloat() / rays) * (2f * PI.toFloat()) - (PI.toFloat() / 2f)
        val symNorm = abs(((i % (rays / 2)).toFloat() / (rays / 2f)) - 0.5f) * 2f
        val bandVal = if (bands != null && bands.isNotEmpty()) {
            val idx = ((1f - symNorm) * (bands.size - 1)).toInt().coerceIn(0, bands.lastIndex)
            bands[idx].coerceIn(0f, 1f)
        } else {
            (0.25f + 0.55f * abs(sin(phase * 1.6f + i * 0.34f)) * (0.4f + energy * 0.8f)).coerceIn(0.12f, 1f)
        }
        val rayLen = maxLen * (0.14f + bandVal * 0.86f)
        val start = Offset(center.x + cos(angle) * baseR, center.y + sin(angle) * baseR)
        val end = Offset(center.x + cos(angle) * (baseR + rayLen), center.y + sin(angle) * (baseR + rayLen))
        val col = if (i % 2 == 0) primary else secondary
        drawLine(
            color = col.copy(alpha = (0.45f + bandVal * 0.52f).coerceIn(0.3f, 0.98f)),
            start = start,
            end = end,
            strokeWidth = 2.4.dp.toPx(),
            cap = StrokeCap.Round
        )
    }
}

/**
 * Compact pill selector strip for choosing among the 5 360-degree Orbit visual styles.
 */
@Composable
fun OrbitStylePickerRow(
    selected: OrbitVisualStyle,
    accentColor: Color,
    onSelect: (OrbitVisualStyle) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = modifier.horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        OrbitVisualStyle.entries.forEach { style ->
            val isSelected = style == selected
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (isSelected) accentColor else colors.surfacePill)
                    .border(
                        width = 0.8.dp,
                        color = if (isSelected) Color.Transparent else colors.borderHairline,
                        shape = CircleShape
                    )
                    .clickable { onSelect(style) }
                    .padding(horizontal = 14.dp, vertical = 8.dp)
            ) {
                Text(
                    text = style.displayName,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = if (isSelected) Color.White else colors.textPrimary
                )
            }
        }
    }
}
