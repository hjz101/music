package com.hjz101.music.ui.creative

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.ArtworkBox
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.abs

data class VinylCrateItem(
    val id: String,
    val title: String,
    val subtitle: String,
    val badge: String,
    val artworkUrl: String?,
    val tracks: List<Track>,
    val gradientStart: Color,
    val gradientEnd: Color
)

/**
 * #1 黑胶唱片箱（3D 翻碟 / Crate Digging）
 * 1:1 Compose port of iOS VinylCrateStackView with 3D perspective depth,
 * peeking vinyl disc slide-out, vertical swipe gestures, and haptic ticks.
 */
@Composable
fun VinylCrateStackView(
    items: List<VinylCrateItem>,
    onPlayItem: (VinylCrateItem) -> Unit,
    onOpenItem: (VinylCrateItem) -> Unit,
    modifier: Modifier = Modifier
) {
    if (items.isEmpty()) return
    val colors = LocalXinranColors.current
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current.density

    var activeIndex by remember(items.size) { mutableIntStateOf(0) }
    var dragAccumulatedY by remember { mutableFloatStateOf(0f) }

    val safeIndex = activeIndex.coerceIn(0, items.lastIndex)
    val current = items[safeIndex]

    fun stepIndex(delta: Int) {
        val next = (safeIndex + delta).coerceIn(0, items.lastIndex)
        if (next != safeIndex) {
            activeIndex = next
            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        }
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 18.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // 3D Stacked Crate Area
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(340.dp)
                .pointerInput(items.size, safeIndex) {
                    detectVerticalDragGestures(
                        onDragEnd = {
                            if (dragAccumulatedY < -55f) {
                                stepIndex(1)
                            } else if (dragAccumulatedY > 55f) {
                                stepIndex(-1)
                            }
                            dragAccumulatedY = 0f
                        },
                        onDragCancel = { dragAccumulatedY = 0f },
                        onVerticalDrag = { _, dragAmount ->
                            dragAccumulatedY += dragAmount
                        }
                    )
                },
            contentAlignment = Alignment.BottomCenter
        ) {
            val visibleRange = (safeIndex..minOf(items.lastIndex, safeIndex + 4)).reversed()
            for (idx in visibleRange) {
                val depth = idx - safeIndex
                val item = items[idx]
                val isFront = depth == 0

                val targetOffsetY by animateDpAsState(
                    targetValue = (-depth * 26).dp + if (isFront) (dragAccumulatedY * 0.12f).coerceIn(-18f, 18f).dp else 0.dp,
                    animationSpec = spring(dampingRatio = 0.78f, stiffness = Spring.StiffnessMediumLow),
                    label = "crateOffsetY"
                )
                val targetScale by animateFloatAsState(
                    targetValue = (1f - depth * 0.065f).coerceAtLeast(0.72f),
                    animationSpec = spring(dampingRatio = 0.8f, stiffness = Spring.StiffnessMediumLow),
                    label = "crateScale"
                )
                val targetRotationX by animateFloatAsState(
                    targetValue = if (isFront) (dragAccumulatedY * 0.04f).coerceIn(-8f, 8f) else -6f - depth * 2.5f,
                    animationSpec = spring(dampingRatio = 0.8f, stiffness = Spring.StiffnessMediumLow),
                    label = "crateRotX"
                )
                val targetAlpha by animateFloatAsState(
                    targetValue = (1f - depth * 0.18f).coerceAtLeast(0.25f),
                    label = "crateAlpha"
                )

                VinylCrateSleeveCard(
                    item = item,
                    isFront = isFront,
                    onClick = {
                        if (isFront) onOpenItem(item) else {
                            activeIndex = idx
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        }
                    },
                    modifier = Modifier
                        .zIndex((10 - depth).toFloat())
                        .offset(y = targetOffsetY)
                        .graphicsLayer {
                            scaleX = targetScale
                            scaleY = targetScale
                            rotationX = targetRotationX
                            alpha = targetAlpha
                            cameraDistance = 14f * density
                        }
                )
            }
        }

        Spacer(Modifier.height(14.dp))

        // Index indicator & quick controls
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(
                    onClick = { stepIndex(-1) },
                    enabled = safeIndex > 0
                ) {
                    Icon(Icons.Default.KeyboardArrowUp, contentDescription = "上一张", tint = colors.textPrimary)
                }
                Text(
                    text = "${safeIndex + 1} / ${items.size} · 上下滑动翻碟",
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.textSecondary
                )
                IconButton(
                    onClick = { stepIndex(1) },
                    enabled = safeIndex < items.lastIndex
                ) {
                    Icon(Icons.Default.KeyboardArrowDown, contentDescription = "下一张", tint = colors.textPrimary)
                }
            }
        }

        Spacer(Modifier.height(6.dp))

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Button(
                onClick = { onPlayItem(current) },
                enabled = current.tracks.isNotEmpty(),
                modifier = Modifier.weight(1f),
                shape = CircleShape,
                colors = ButtonDefaults.buttonColors(
                    containerColor = colors.accentInk,
                    contentColor = colors.accentInkForeground
                ),
                contentPadding = PaddingValues(vertical = 13.dp)
            ) {
                Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(4.dp))
                Text("立即播放", fontWeight = FontWeight.Bold)
            }
            OutlinedButton(
                onClick = { onOpenItem(current) },
                modifier = Modifier.weight(1f),
                shape = CircleShape,
                contentPadding = PaddingValues(vertical = 13.dp)
            ) {
                Icon(Icons.AutoMirrored.Filled.QueueMusic, contentDescription = null, tint = colors.textPrimary, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(4.dp))
                Text("打开列表", color = colors.textPrimary, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun VinylCrateSleeveCard(
    item: VinylCrateItem,
    isFront: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val vinylPeekOffset by animateDpAsState(
        targetValue = if (isFront) 44.dp else 0.dp,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = Spring.StiffnessMediumLow),
        label = "vinylPeek"
    )
    val sleeveShape = RoundedCornerShape(24.dp)

    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(end = 36.dp)
            .height(230.dp),
        contentAlignment = Alignment.CenterStart
    ) {
        // Peeking glossy vinyl disc behind the front sleeve
        Box(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .offset(x = vinylPeekOffset)
                .size(196.dp)
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val r = size.minDimension / 2f
                val center = Offset(size.width / 2f, size.height / 2f)
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(Color(0xFF2B2E3B), Color(0xFF101219), Color(0xFF1B1F2B)),
                        center = center,
                        radius = r
                    ),
                    radius = r,
                    center = center
                )
                // Grooves
                for (step in 1..6) {
                    drawCircle(
                        color = Color.White.copy(alpha = 0.08f),
                        radius = r * (0.38f + step * 0.09f),
                        center = center,
                        style = Stroke(width = 1.1f)
                    )
                }
                // Center label
                drawCircle(
                    brush = Brush.linearGradient(listOf(item.gradientStart, item.gradientEnd)),
                    radius = r * 0.30f,
                    center = center
                )
                drawCircle(
                    color = Color(0xFF0E1017),
                    radius = r * 0.07f,
                    center = center
                )
            }
        }

        // Album sleeve card
        Box(
            modifier = Modifier
                .fillMaxSize()
                .shadow(elevation = if (isFront) 18.dp else 8.dp, shape = sleeveShape)
                .clip(sleeveShape)
                .background(Brush.linearGradient(listOf(item.gradientStart, item.gradientEnd)))
                .border(1.dp, Color.White.copy(alpha = 0.42f), sleeveShape)
                .clickable(onClick = onClick)
                .padding(18.dp)
        ) {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.SpaceBetween
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.Top
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.24f))
                            .padding(horizontal = 10.dp, vertical = 4.dp)
                    ) {
                        Text(
                            text = item.badge,
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = Color.White
                        )
                    }
                    ArtworkBox(url = item.artworkUrl, sizeDp = 76, cornerRadiusDp = 16)
                }

                Column {
                    Text(
                        text = item.title,
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.ExtraBold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = item.subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = Color.White.copy(alpha = 0.88f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
}
