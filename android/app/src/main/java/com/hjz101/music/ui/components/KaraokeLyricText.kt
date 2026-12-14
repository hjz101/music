package com.hjz101.music.ui.components

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.LyricLine

/**
 * Produces a smooth 60 FPS playback position in seconds, anchored to [positionMs]
 * whenever playback ticks or seeks, and smoothly advancing between ticks while [isPlaying].
 */
@Composable
fun rememberSmoothPositionSec(positionMs: Long, isPlaying: Boolean): Double {
    var smoothSec by remember { mutableDoubleStateOf(positionMs / 1000.0) }

    LaunchedEffect(positionMs, isPlaying) {
        val anchorSec = positionMs / 1000.0
        smoothSec = anchorSec
        if (!isPlaying) return@LaunchedEffect

        var startFrameNanos = -1L
        while (true) {
            withFrameNanos { frameNanos ->
                if (startFrameNanos < 0L) startFrameNanos = frameNanos
                val elapsedSec = (frameNanos - startFrameNanos) / 1_000_000_000.0
                // Cap drift at 0.35s so a stalled buffer never runs far ahead of ExoPlayer
                smoothSec = anchorSec + elapsedSec.coerceIn(0.0, 0.35)
            }
        }
    }

    return smoothSec
}

/**
 * Renders an active lyric line with smooth word-by-word / character-by-character karaoke fill.
 * Uses exact YRC/QRC/Enhanced-LRC timestamps when available, or natural estimated syllable timing.
 */
@Composable
fun KaraokeLyricText(
    line: LyricLine,
    nextLineTimeSec: Double?,
    positionSec: Double,
    activeColor: Color,
    inactiveColor: Color,
    style: TextStyle,
    modifier: Modifier = Modifier,
    textAlign: TextAlign = TextAlign.Center,
    maxLines: Int = Int.MAX_VALUE,
    overflow: TextOverflow = TextOverflow.Clip
) {
    val words = remember(line, nextLineTimeSec) {
        LrcParser.buildKaraokeWords(line, nextLineTimeSec)
    }

    if (words.isEmpty()) {
        Text(
            text = line.text,
            style = style,
            fontWeight = FontWeight.Bold,
            color = activeColor,
            textAlign = textAlign,
            maxLines = maxLines,
            overflow = overflow,
            modifier = modifier
        )
        return
    }

    val glowShadow = remember(activeColor) {
        Shadow(
            color = activeColor.copy(alpha = 0.35f),
            offset = Offset(0f, 0f),
            blurRadius = 10f
        )
    }

    val annotated = buildAnnotatedString {
        for (word in words) {
            val dur = (word.endSec - word.startSec).coerceAtLeast(0.04)
            val wordProgress = ((positionSec - word.startSec) / dur).coerceIn(0.0, 1.0)

            when {
                wordProgress >= 1.0 -> {
                    withStyle(
                        SpanStyle(
                            color = activeColor,
                            fontWeight = FontWeight.Bold,
                            shadow = glowShadow
                        )
                    ) {
                        append(word.text)
                    }
                }
                wordProgress <= 0.0 -> {
                    withStyle(
                        SpanStyle(
                            color = inactiveColor,
                            fontWeight = FontWeight.SemiBold
                        )
                    ) {
                        append(word.text)
                    }
                }
                else -> {
                    // Sub-character smooth sweep across multi-character words
                    val chars = word.text
                    val count = chars.length
                    if (count <= 1) {
                        val color = lerp(inactiveColor, activeColor, wordProgress.toFloat())
                        withStyle(
                            SpanStyle(
                                color = color,
                                fontWeight = FontWeight.Bold,
                                shadow = if (wordProgress > 0.35) glowShadow else null
                            )
                        ) {
                            append(chars)
                        }
                    } else {
                        for (i in 0 until count) {
                            val charStart = i.toDouble() / count
                            val charEnd = (i + 1).toDouble() / count
                            val charProg = ((wordProgress - charStart) / (charEnd - charStart)).coerceIn(0.0, 1.0)
                            val color = lerp(inactiveColor, activeColor, charProg.toFloat())
                            withStyle(
                                SpanStyle(
                                    color = color,
                                    fontWeight = if (charProg > 0.25) FontWeight.Bold else FontWeight.SemiBold,
                                    shadow = if (charProg > 0.45) glowShadow else null
                                )
                            ) {
                                append(chars[i])
                            }
                        }
                    }
                }
            }
        }
    }

    Text(
        text = annotated,
        style = style,
        textAlign = textAlign,
        maxLines = maxLines,
        overflow = overflow,
        modifier = modifier
    )
}
