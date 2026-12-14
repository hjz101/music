package com.hjz101.music.ui.components

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

enum class VisualStageMode(val label: String) {
    COVER("专辑封面"),
    VINYL("黑胶唱盘"),
    SPECTRUM("律动频谱"),
    AURORA("极光波形")
}

@Composable
fun PlayerVisualStage(
    mode: VisualStageMode,
    artworkUrl: String?,
    isPlaying: Boolean,
    positionMs: Long,
    accentColor: Color,
    secondaryColor: Color,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val infinite = rememberInfiniteTransition(label = "visual_stage")
    val phase by infinite.animateFloat(
        initialValue = 0f,
        targetValue = (2f * PI).toFloat(),
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 2200, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "spectrum_phase"
    )
    val vinylAngle by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 16000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "vinyl_spin"
    )

    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(250.dp),
        contentAlignment = Alignment.Center
    ) {
        when (mode) {
            VisualStageMode.COVER -> {
                ArtworkBox(url = artworkUrl, sizeDp = 240, cornerRadiusDp = 28)
            }

            VisualStageMode.VINYL -> {
                val rotation = if (isPlaying) vinylAngle else ((positionMs / 45L) % 360L).toFloat()
                Box(
                    modifier = Modifier
                        .size(236.dp)
                        .rotate(rotation),
                    contentAlignment = Alignment.Center
                ) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val r = size.minDimension / 2f
                        drawCircle(
                            brush = Brush.radialGradient(
                                listOf(Color(0xFF1F222A), Color(0xFF0E1015), Color(0xFF1C2029))
                            ),
                            radius = r
                        )
                        // Vinyl micro-grooves
                        for (ring in 1..6) {
                            drawCircle(
                                color = Color.White.copy(alpha = 0.06f),
                                radius = r * (0.48f + ring * 0.08f),
                                style = Stroke(width = 1.2f)
                            )
                        }
                        // Specular sweep
                        drawArc(
                            color = Color.White.copy(alpha = 0.14f),
                            startAngle = -35f,
                            sweepAngle = 55f,
                            useCenter = false,
                            style = Stroke(width = 18f, cap = StrokeCap.Round)
                        )
                    }
                    ArtworkBox(url = artworkUrl, sizeDp = 104, cornerRadiusDp = 52)
                    Box(
                        modifier = Modifier
                            .size(16.dp)
                            .clip(CircleShape)
                            .background(colors.backgroundBase)
                            .border(2.dp, Color.White.copy(alpha = 0.4f), CircleShape)
                    )
                }
            }

            VisualStageMode.SPECTRUM -> {
                val barCount = 28
                val timeSeed = (positionMs / 120L).toFloat() * 0.25f
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp)
                ) {
                    val gap = 6.dp.toPx()
                    val barW = ((size.width - gap * (barCount - 1)) / barCount).coerceAtLeast(3f)
                    val midY = size.height * 0.56f
                    val maxBarH = size.height * 0.44f
                    val gradient = Brush.verticalGradient(
                        listOf(accentColor, secondaryColor, accentColor.copy(alpha = 0.35f))
                    )
                    for (i in 0 until barCount) {
                        val norm = i.toFloat() / barCount
                        val envelope = sin(norm * PI).toFloat().coerceIn(0.2f, 1f)
                        val wave = if (isPlaying) {
                            val h1 = abs(sin(phase + i * 0.48f + timeSeed))
                            val h2 = abs(cos(phase * 1.4f - i * 0.31f))
                            (0.18f + (h1 * 0.55f + h2 * 0.27f) * envelope).coerceIn(0.12f, 1f)
                        } else {
                            0.14f + 0.08f * envelope
                        }
                        val barH = maxBarH * wave
                        val x = i * (barW + gap)
                        // Upper bar
                        drawRoundRect(
                            brush = gradient,
                            topLeft = Offset(x, midY - barH),
                            size = Size(barW, barH),
                            cornerRadius = CornerRadius(barW / 2f, barW / 2f)
                        )
                        // Soft reflection
                        drawRoundRect(
                            color = accentColor.copy(alpha = 0.22f),
                            topLeft = Offset(x, midY + 4f),
                            size = Size(barW, barH * 0.42f),
                            cornerRadius = CornerRadius(barW / 2f, barW / 2f)
                        )
                    }
                }
            }

            VisualStageMode.AURORA -> {
                val timeSeed = (positionMs / 90L).toFloat() * 0.2f
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp)
                ) {
                    val midY = size.height * 0.5f
                    val layers = listOf(
                        Triple(accentColor.copy(alpha = 0.85f), 1.0f, 0f),
                        Triple(secondaryColor.copy(alpha = 0.65f), 0.72f, 1.3f),
                        Triple(Color.White.copy(alpha = 0.45f), 0.48f, 2.5f)
                    )
                    layers.forEach { (strokeColor, ampScale, offsetPhase) ->
                        val path = Path()
                        val steps = 48
                        for (s in 0..steps) {
                            val t = s.toFloat() / steps
                            val x = t * size.width
                            val env = sin(t * PI).toFloat()
                            val amp = if (isPlaying) {
                                size.height * 0.34f * ampScale * env
                            } else {
                                size.height * 0.06f * ampScale * env
                            }
                            val y = midY + sin(t * 10f + phase + offsetPhase + timeSeed) * amp
                            if (s == 0) path.moveTo(x, y) else path.lineTo(x, y)
                        }
                        drawPath(
                            path = path,
                            color = strokeColor,
                            style = Stroke(width = 4.dp.toPx(), cap = StrokeCap.Round)
                        )
                    }
                }
            }
        }
    }
}
