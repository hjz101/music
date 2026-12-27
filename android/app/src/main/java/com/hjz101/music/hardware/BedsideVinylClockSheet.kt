package com.hjz101.music.hardware

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import kotlinx.coroutines.delay
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter

/**
 * Full-screen AMOLED-friendly bedside vinyl clock with vertical swipe brightness dimming,
 * live rotating vinyl disc, large minimal digital clock, active lyric line, and tap-to-toggle controls.
 */
@Composable
fun BedsideVinylClockSheet(
    currentTrack: Track?,
    isPlaying: Boolean,
    activeLyricLine: String? = null,
    onTogglePlayPause: () -> Unit,
    onNext: () -> Unit,
    onPrevious: () -> Unit,
    onDismiss: () -> Unit
) {
    var brightnessAlpha by remember { mutableFloatStateOf(0.85f) }
    var showControls by remember { mutableStateOf(true) }
    var now by remember { mutableStateOf(LocalDateTime.now()) }

    LaunchedEffect(Unit) {
        while (true) {
            now = LocalDateTime.now()
            delay(1000L)
        }
    }

    val timeFmt = remember { DateTimeFormatter.ofPattern("HH:mm") }
    val dateFmt = remember { DateTimeFormatter.ofPattern("M月d日 EEEE") }

    val transition = rememberInfiniteTransition(label = "vinylSpin")
    val spinAngle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 12_000, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "spinAngle"
    )

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .pointerInput(Unit) {
                    detectTapGestures(onTap = { showControls = !showControls })
                }
                .pointerInput(Unit) {
                    detectVerticalDragGestures { _, dragAmount ->
                        brightnessAlpha = (brightnessAlpha - dragAmount / 900f).coerceIn(0.15f, 1.0f)
                    }
                }
        ) {
            val contentTint = Color.White.copy(alpha = brightnessAlpha)
            val mutedTint = Color(0xFF9AA3C2).copy(alpha = brightnessAlpha * 0.85f)

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 28.dp, vertical = 48.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center
            ) {
                Text(
                    text = now.format(timeFmt),
                    fontSize = 84.sp,
                    fontWeight = FontWeight.ExtraLight,
                    letterSpacing = 4.sp,
                    color = contentTint
                )
                Text(
                    text = now.format(dateFmt),
                    style = MaterialTheme.typography.titleMedium,
                    color = mutedTint
                )

                Spacer(Modifier.height(34.dp))

                Canvas(modifier = Modifier.size(190.dp)) {
                    val center = Offset(size.width / 2f, size.height / 2f)
                    val radius = size.minDimension / 2f
                    rotate(degrees = if (isPlaying) spinAngle else 0f, pivot = center) {
                        drawCircle(
                            color = Color(0xFF141720).copy(alpha = brightnessAlpha),
                            radius = radius,
                            center = center
                        )
                        for (ring in 1..5) {
                            drawCircle(
                                color = Color.White.copy(alpha = 0.08f * brightnessAlpha),
                                radius = radius * (0.38f + ring * 0.11f),
                                center = center,
                                style = Stroke(width = 1.2f)
                            )
                        }
                        drawCircle(
                            color = Color(0xFF818CF8).copy(alpha = 0.85f * brightnessAlpha),
                            radius = radius * 0.28f,
                            center = center
                        )
                        drawCircle(
                            color = Color.Black,
                            radius = radius * 0.08f,
                            center = center
                        )
                        drawLine(
                            color = Color.White.copy(alpha = 0.35f * brightnessAlpha),
                            start = Offset(center.x, center.y - radius * 0.34f),
                            end = Offset(center.x, center.y - radius * 0.90f),
                            strokeWidth = 2f
                        )
                    }
                }

                Spacer(Modifier.height(26.dp))

                Text(
                    text = currentTrack?.title ?: "静谧夜色 · 未在播放",
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Medium,
                    color = contentTint,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                currentTrack?.artist?.takeIf { it.isNotBlank() }?.let {
                    Spacer(Modifier.height(4.dp))
                    Text(it, style = MaterialTheme.typography.bodyMedium, color = mutedTint, maxLines = 1)
                }

                activeLyricLine?.takeIf { it.isNotBlank() }?.let { line ->
                    Spacer(Modifier.height(16.dp))
                    Text(
                        text = line,
                        style = MaterialTheme.typography.bodyLarge,
                        color = Color(0xFFA5B4FC).copy(alpha = brightnessAlpha),
                        textAlign = TextAlign.Center,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                }

                if (showControls) {
                    Spacer(Modifier.height(28.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(22.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = onPrevious) {
                            Icon(Icons.Default.SkipPrevious, "上一首", tint = contentTint, modifier = Modifier.size(32.dp))
                        }
                        IconButton(onClick = onTogglePlayPause) {
                            Icon(
                                if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                                "播放/暂停",
                                tint = contentTint,
                                modifier = Modifier.size(40.dp)
                            )
                        }
                        IconButton(onClick = onNext) {
                            Icon(Icons.Default.SkipNext, "下一首", tint = contentTint, modifier = Modifier.size(32.dp))
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = "上下滑动调节亮度 (${(brightnessAlpha * 100).toInt()}%) · 轻触隐藏控制",
                        style = MaterialTheme.typography.labelSmall,
                        color = mutedTint
                    )
                }
            }

            if (showControls) {
                IconButton(
                    onClick = onDismiss,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 36.dp, end = 16.dp)
                ) {
                    Icon(Icons.Default.Close, "退出床头时钟", tint = contentTint)
                }
            }
        }
    }
}
