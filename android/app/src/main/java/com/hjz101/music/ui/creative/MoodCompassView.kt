package com.hjz101.music.ui.creative

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Casino
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCapsule
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.random.Random

/**
 * #2 心境漫游罗盘（2D 情绪象限雷达）
 * 1:1 Compose port of iOS MoodCompassRadarView: concentric frosted rings, dashed axes
 * (明朗 / 深夜 / 舒缓 / 律动), dynamic quadrant ambient wash, draggable glass puck with
 * quadrant-crossing haptics, and 6 tethered floating song bubbles.
 */
@Composable
fun MoodCompassRadarView(
    trackPool: List<Track>,
    onPlayTrack: (List<Track>, Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current

    // Normalized coordinates in [-1f, 1f]
    var puckX by remember { mutableFloatStateOf(0.25f) }
    var puckY by remember { mutableFloatStateOf(-0.22f) }
    var lastQuadrant by remember { mutableStateOf(moodQuadrantName(0.25f, -0.22f)) }

    val quadrantLabel = moodQuadrantName(puckX, puckY)
    val quadrantColor = moodQuadrantColor(puckX, puckY)

    // Deterministically pick 6 tracks weighted by current compass coordinates
    val activeTracks = remember(trackPool, (puckX * 4).roundToInt(), (puckY * 4).roundToInt()) {
        if (trackPool.isEmpty()) {
            emptyList()
        } else {
            val seed = ((puckX * 100).roundToInt() * 31) xor ((puckY * 100).roundToInt() * 17)
            val scored = trackPool.sortedBy { t ->
                val h = (t.stableKey.hashCode() xor seed).toUInt()
                h
            }
            scored.take(6)
        }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // Quadrant title + random jump pill
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Column {
                Text(
                    text = "当前心境 · $quadrantLabel",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Text(
                    text = "拖动中央光晕游标，实时漫游对应情绪曲目",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )
            }
            IconButton(
                onClick = {
                    val angle = Random.nextFloat() * (2f * PI.toFloat())
                    val dist = 0.25f + Random.nextFloat() * 0.55f
                    puckX = (cos(angle) * dist).coerceIn(-0.85f, 0.85f)
                    puckY = (sin(angle) * dist).coerceIn(-0.85f, 0.85f)
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                },
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.surfacePill)
                    .border(0.75.dp, colors.borderHairline, CircleShape)
            ) {
                Icon(Icons.Default.Casino, contentDescription = "随机心境", tint = quadrantColor)
            }
        }

        Spacer(Modifier.height(12.dp))

        // Interactive Radar Dish
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxWidth()
                .height(350.dp),
            contentAlignment = Alignment.Center
        ) {
            val radarDiameterPx = with(density) { minOf(maxWidth, maxHeight).toPx() * 0.94f }
            val radiusPx = radarDiameterPx / 2f
            val centerPx = Offset(radiusPx, radiusPx)
            val puckOffsetPx = Offset(centerPx.x + puckX * radiusPx * 0.78f, centerPx.y + puckY * radiusPx * 0.78f)

            val bubbleOffsets = remember(activeTracks.size, radiusPx) {
                List(activeTracks.size) { idx ->
                    val angle = -PI / 2.0 + idx * (2.0 * PI / maxOf(1, activeTracks.size)) + 0.25
                    val r = radiusPx * (if (idx % 2 == 0) 0.72f else 0.56f)
                    Offset(
                        x = centerPx.x + (cos(angle) * r).toFloat(),
                        y = centerPx.y + (sin(angle) * r).toFloat()
                    )
                }
            }

            Box(
                modifier = Modifier
                    .size(with(density) { radarDiameterPx.toDp() })
                    .pointerInput(radiusPx) {
                        detectDragGestures { change, dragAmount ->
                            change.consume()
                            val nx = puckX + dragAmount.x / (radiusPx * 0.78f)
                            val ny = puckY + dragAmount.y / (radiusPx * 0.78f)
                            val mag = hypot(nx, ny)
                            if (mag > 0.92f) {
                                puckX = nx / mag * 0.92f
                                puckY = ny / mag * 0.92f
                            } else {
                                puckX = nx
                                puckY = ny
                            }
                            val newQ = moodQuadrantName(puckX, puckY)
                            if (newQ != lastQuadrant) {
                                lastQuadrant = newQ
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            }
                        }
                    }
            ) {
                // Radar rings, dashed axes, dynamic ambient wash & glowing tether lines
                Canvas(modifier = Modifier.fillMaxSize()) {
                    // Ambient wash
                    drawCircle(
                        brush = Brush.radialGradient(
                            colors = listOf(quadrantColor.copy(alpha = 0.30f), Color.Transparent),
                            center = puckOffsetPx,
                            radius = radiusPx * 0.95f
                        ),
                        radius = radiusPx,
                        center = centerPx
                    )

                    // Concentric frosted rings
                    listOf(1.0f, 0.72f, 0.44f).forEach { factor ->
                        drawCircle(
                            color = colors.borderHairline.copy(alpha = if (factor == 1f) 0.65f else 0.4f),
                            radius = radiusPx * factor,
                            center = centerPx,
                            style = Stroke(width = if (factor == 1f) 2f else 1.2f)
                        )
                    }

                    // Dashed crosshair axes
                    val dash = PathEffect.dashPathEffect(floatArrayOf(10f, 10f), 0f)
                    drawLine(
                        color = colors.borderHairline,
                        start = Offset(centerPx.x, 12f),
                        end = Offset(centerPx.x, size.height - 12f),
                        strokeWidth = 1.5f,
                        pathEffect = dash
                    )
                    drawLine(
                        color = colors.borderHairline,
                        start = Offset(12f, centerPx.y),
                        end = Offset(size.width - 12f, centerPx.y),
                        strokeWidth = 1.5f,
                        pathEffect = dash
                    )

                    // Tether lines from glass puck to song bubbles
                    bubbleOffsets.forEach { bOff ->
                        drawLine(
                            brush = Brush.linearGradient(
                                colors = listOf(quadrantColor.copy(alpha = 0.75f), quadrantColor.copy(alpha = 0.18f)),
                                start = puckOffsetPx,
                                end = bOff
                            ),
                            start = puckOffsetPx,
                            end = bOff,
                            strokeWidth = 2.4f
                        )
                    }
                }

                // Axis Labels (明朗 / 深夜 / 舒缓 / 律动)
                AxisTag("明朗", Modifier.align(Alignment.TopCenter).padding(top = 6.dp))
                AxisTag("深夜", Modifier.align(Alignment.BottomCenter).padding(bottom = 6.dp))
                AxisTag("舒缓", Modifier.align(Alignment.CenterStart).padding(start = 6.dp))
                AxisTag("律动", Modifier.align(Alignment.CenterEnd).padding(end = 6.dp))

                // Floating song bubbles
                activeTracks.forEachIndexed { idx, track ->
                    val off = bubbleOffsets[idx]
                    val bubbleSizePx = with(density) { 54.dp.toPx() }
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier
                            .offset {
                                IntOffset(
                                    (off.x - bubbleSizePx / 2f).roundToInt(),
                                    (off.y - bubbleSizePx / 2f).roundToInt()
                                )
                            }
                            .clickable { onPlayTrack(activeTracks, idx) }
                    ) {
                        Box(
                            modifier = Modifier
                                .size(54.dp)
                                .shadow(8.dp, CircleShape)
                                .clip(CircleShape)
                                .border(1.5.dp, Color.White.copy(alpha = 0.85f), CircleShape)
                        ) {
                            ArtworkBox(url = track.artworkUrl, sizeDp = 54, cornerRadiusDp = 27)
                        }
                        Text(
                            text = track.title,
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier
                                .padding(top = 2.dp)
                                .width(72.dp)
                        )
                    }
                }

                // Draggable iridescent glass puck
                val puckSizePx = with(density) { 46.dp.toPx() }
                LiquidGlassCapsule(
                    modifier = Modifier
                        .offset {
                            IntOffset(
                                (puckOffsetPx.x - puckSizePx / 2f).roundToInt(),
                                (puckOffsetPx.y - puckSizePx / 2f).roundToInt()
                            )
                        }
                        .size(46.dp)
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(
                                Brush.radialGradient(
                                    listOf(quadrantColor.copy(alpha = 0.72f), Color.Transparent)
                                )
                            ),
                        contentAlignment = Alignment.Center
                    ) {
                        Box(
                            modifier = Modifier
                                .size(14.dp)
                                .clip(CircleShape)
                                .background(Color.White)
                        )
                    }
                }
            }
        }

        Spacer(Modifier.height(10.dp))

        Button(
            onClick = { if (activeTracks.isNotEmpty()) onPlayTrack(activeTracks, 0) },
            enabled = activeTracks.isNotEmpty(),
            shape = CircleShape,
            colors = ButtonDefaults.buttonColors(
                containerColor = colors.accentInk,
                contentColor = colors.accentInkForeground
            ),
            contentPadding = PaddingValues(horizontal = 28.dp, vertical = 12.dp)
        ) {
            Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(4.dp))
            Text("连播「$quadrantLabel」心境", fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun AxisTag(text: String, modifier: Modifier = Modifier) {
    val colors = LocalXinranColors.current
    Box(
        modifier = modifier
            .clip(CircleShape)
            .background(colors.surfacePill)
            .border(0.6.dp, colors.borderHairline, CircleShape)
            .padding(horizontal = 10.dp, vertical = 3.dp)
    ) {
        Text(
            text = text,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.SemiBold,
            color = colors.textSecondary
        )
    }
}

private fun moodQuadrantName(x: Float, y: Float): String = when {
    y < 0f && x >= 0f -> "明朗 · 律动"
    y < 0f && x < 0f -> "明朗 · 舒缓"
    y >= 0f && x >= 0f -> "深夜 · 律动"
    else -> "深夜 · 舒缓"
}

private fun moodQuadrantColor(x: Float, y: Float): Color = when {
    y < 0f && x >= 0f -> Color(0xFFF59E0B)
    y < 0f && x < 0f -> Color(0xFF10B981)
    y >= 0f && x >= 0f -> Color(0xFFEC4899)
    else -> Color(0xFF6366F1)
}
