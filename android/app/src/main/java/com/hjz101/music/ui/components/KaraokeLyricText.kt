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
import kotlin.math.PI
import kotlin.math.sin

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
                // Cap drift at 0.30s so a stalled buffer never runs far ahead of ExoPlayer
                smoothSec = anchorSec + elapsedSec.coerceIn(0.0, 0.30)
            }
        }
    }

    return smoothSec
}

/**
 * Computes eased reveal progress for a single karaoke syllable/word:
 * - Regular syllables use C2 smoothstep easing.
 * - Long-held syllables (> 0.75s) use a 3-phase curve (fast attack ~0.28s,
 *   gentle sustain drift, smooth release ~0.16s) so held notes never look frozen halfway.
 */
internal fun computeSyllableRevealProgress(
    positionSec: Double,
    startSec: Double,
    endSec: Double
): Double {
    val dur = (endSec - startSec).coerceAtLeast(0.04)
    val raw = ((positionSec - startSec) / dur).coerceIn(0.0, 1.0)
    if (raw <= 0.0) return 0.0
    if (raw >= 1.0) return 1.0

    val attackSec = 0.28
    val releaseSec = 0.16
    if (dur <= 0.75 || dur <= attackSec + releaseSec) {
        return smootherStep(raw)
    }

    val elapsed = (positionSec - startSec).coerceAtLeast(0.0)
    val attack = smootherStep((elapsed / attackSec).coerceIn(0.0, 1.0))
    val releaseStart = endSec - releaseSec
    val release = smootherStep(((positionSec - releaseStart) / releaseSec).coerceIn(0.0, 1.0))
    return (0.78 * attack + 0.12 * raw + 0.10 * release).coerceIn(0.0, 1.0)
}

private fun smootherStep(t: Double): Double {
    val x = t.coerceIn(0.0, 1.0)
    return x * x * x * (x * (x * 6.0 - 15.0) + 10.0)
}

/**
 * Renders an active lyric line with smooth word-by-word / character-by-character karaoke fill,
 * long-tone non-linear reveal, and subtle peak glow emphasis.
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

    val baseGlow = remember(activeColor) {
        Shadow(
            color = activeColor.copy(alpha = 0.34f),
            offset = Offset(0f, 0f),
            blurRadius = 10f
        )
    }
    val longToneGlow = remember(activeColor) {
        Shadow(
            color = activeColor.copy(alpha = 0.62f),
            offset = Offset(0f, 0f),
            blurRadius = 18f
        )
    }

    val annotated = buildAnnotatedString {
        for (word in words) {
            val dur = (word.endSec - word.startSec).coerceAtLeast(0.04)
            val isLongTone = dur > 0.75
            val raw = ((positionSec - word.startSec) / dur).coerceIn(0.0, 1.0)
            val wordProgress = computeSyllableRevealProgress(positionSec, word.startSec, word.endSec)

            // Bell-shaped glow boost while sustaining a long syllable
            val peakBoost = if (isLongTone && raw in 0.05..0.95) {
                sin(raw * PI).toFloat().coerceIn(0f, 1f)
            } else {
                0f
            }
            val activeShadow = if (peakBoost > 0.35f) longToneGlow else baseGlow

            when {
                wordProgress >= 1.0 -> {
                    withStyle(
                        SpanStyle(
                            color = activeColor,
                            fontWeight = FontWeight.Bold,
                            shadow = activeShadow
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
                    val chars = word.text
                    val count = chars.length
                    if (count <= 1) {
                        val color = lerp(inactiveColor, activeColor, wordProgress.toFloat())
                        withStyle(
                            SpanStyle(
                                color = color,
                                fontWeight = FontWeight.Bold,
                                shadow = if (wordProgress > 0.30) activeShadow else null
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
                                    shadow = if (charProg > 0.40) activeShadow else null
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
