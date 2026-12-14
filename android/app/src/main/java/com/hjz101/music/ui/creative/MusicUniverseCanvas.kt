package com.hjz101.music.ui.creative

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * 2.5D 自由拖拽与缩放音乐星图画布（对应 iOS DiscoverView .universe 模式）。
 */
@Composable
fun MusicUniverseCanvas(
    tracks: List<Track>,
    onPlayTrack: (List<Track>, Int) -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    var panX by remember { mutableFloatStateOf(0f) }
    var panY by remember { mutableFloatStateOf(0f) }
    var scale by remember { mutableFloatStateOf(1f) }

    val displayTracks = remember(tracks) { tracks.take(12) }

    LiquidGlassCard(
        modifier = modifier
            .fillMaxWidth()
            .height(410.dp),
        cornerRadius = 28.dp,
        strong = false
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(0.72f, 1.55f)
                        panX = (panX + pan.x).coerceIn(-360f, 360f)
                        panY = (panY + pan.y).coerceIn(-280f, 280f)
                    }
                }
        ) {
            // Starfield & constellation connectors
            Canvas(
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        translationX = panX
                        translationY = panY
                        scaleX = scale
                        scaleY = scale
                    }
            ) {
                val cx = size.width / 2f
                val cy = size.height / 2f
                val pts = List(displayTracks.size) { idx ->
                    val ring = if (idx < 4) 115f else 225f
                    val angle = idx * (2f * PI.toFloat() / maxOf(1, if (idx < 4) 4 else 8)) + (if (idx >= 4) 0.4f else 0f)
                    Offset(cx + cos(angle) * ring, cy + sin(angle) * ring * 0.78f)
                }
                for (i in 0 until pts.size - 1) {
                    drawLine(
                        color = colors.accentPrimary.copy(alpha = 0.24f),
                        start = pts[i],
                        end = pts[i + 1],
                        strokeWidth = 2f
                    )
                }
            }

            if (displayTracks.isEmpty()) {
                Column(
                    modifier = Modifier.align(Alignment.Center),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Text(
                        text = "音乐星图待点亮",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "导入音源或扫描本地音乐后，这里会生成可自由拖拽的星图卡片",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                }
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer {
                            translationX = panX
                            translationY = panY
                            scaleX = scale
                            scaleY = scale
                        },
                    contentAlignment = Alignment.Center
                ) {
                    displayTracks.forEachIndexed { idx, track ->
                        val ringDp = if (idx < 4) 95f else 185f
                        val countInRing = if (idx < 4) minOf(4, displayTracks.size) else maxOf(1, displayTracks.size - 4)
                        val idxInRing = if (idx < 4) idx else idx - 4
                        val angle = idxInRing * (2f * PI.toFloat() / countInRing) + (if (idx >= 4) 0.35f else 0.1f)
                        val ox = (cos(angle) * ringDp * 2.4f).roundToInt()
                        val oy = (sin(angle) * ringDp * 1.9f).roundToInt()
                        val tilt = if (idx % 2 == 0) -3.5f else 3.5f

                        Row(
                            modifier = Modifier
                                .offset { IntOffset(ox, oy) }
                                .graphicsLayer { rotationZ = tilt }
                                .width(148.dp)
                                .shadow(8.dp, RoundedCornerShape(18.dp))
                                .clip(RoundedCornerShape(18.dp))
                                .background(colors.surfaceGlassStrong)
                                .border(0.85.dp, colors.borderSpecular, RoundedCornerShape(18.dp))
                                .clickable { onPlayTrack(displayTracks, idx) }
                                .padding(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            ArtworkBox(url = track.artworkUrl, sizeDp = 40, cornerRadiusDp = 11)
                            Spacer(Modifier.width(8.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    text = track.title,
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.textPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = track.artist,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.textSecondary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }

            // Recenter floating pill
            IconButton(
                onClick = {
                    panX = 0f
                    panY = 0f
                    scale = 1f
                },
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(12.dp)
                    .clip(CircleShape)
                    .background(colors.surfaceGlassStrong)
                    .border(0.75.dp, colors.borderHairline, CircleShape)
            ) {
                Icon(Icons.Default.MyLocation, contentDescription = "回到星图中心", tint = colors.accentPrimary)
            }

            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(12.dp)
                    .clip(CircleShape)
                    .background(colors.surfacePill)
                    .padding(horizontal = 10.dp, vertical = 4.dp)
            ) {
                Text(
                    text = "双指缩放 · 自由拖拽探索",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.textSecondary
                )
            }
        }
    }
}
