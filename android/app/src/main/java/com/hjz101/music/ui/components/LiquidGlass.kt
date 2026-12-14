package com.hjz101.music.ui.components

import android.graphics.RuntimeShader
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect

val LocalHazeState = compositionLocalOf<HazeState?> { null }

/**
 * AGSL shader (Android 13+ / API 33+) that renders a Liquid Glass Fresnel specular sheen,
 * curved top-edge highlight band, and subtle chromatic rim refraction over a blurred backdrop.
 */
private const val LIQUID_GLASS_AGSL = """
    uniform float2 uResolution;
    uniform float uIsDark;

    half4 main(float2 fragCoord) {
        float2 uv = fragCoord / max(uResolution, float2(1.0, 1.0));
        float distLeft = uv.x;
        float distRight = 1.0 - uv.x;
        float distTop = uv.y;
        float distBottom = 1.0 - uv.y;
        float minEdge = min(min(distLeft, distRight), min(distTop, distBottom));

        // Fresnel edge lift strongest near perimeter
        float fresnel = smoothstep(0.22, 0.0, minEdge);

        // Top specular liquid reflection arc
        float topSheen = smoothstep(0.42, 0.0, distTop) * (0.55 + 0.45 * sin(uv.x * 3.14159));

        // Subtle chromatic dispersion along the rim
        float3 tintLight = float3(0.96, 0.98, 1.0);
        float3 dispersion = float3(
            0.05 * smoothstep(0.14, 0.0, distLeft),
            0.03 * smoothstep(0.14, 0.0, distTop),
            0.06 * smoothstep(0.14, 0.0, distRight)
        );

        float strength = mix(0.28, 0.16, uIsDark);
        float alpha = clamp((topSheen * 0.55 + fresnel * 0.45) * strength, 0.0, 0.36);
        float3 rgb = clamp(tintLight + dispersion, 0.0, 1.0);
        return half4(rgb * alpha, alpha);
    }
"""

object LiquidGlassCapabilities {
    val supportsRealTimeBlur: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S

    val supportsAgslRefraction: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    val tierSummary: String
        get() = when {
            supportsAgslRefraction -> "Android ${Build.VERSION.RELEASE} · Haze 实时模糊 + AGSL 液态玻璃着色器已启用"
            supportsRealTimeBlur -> "Android ${Build.VERSION.RELEASE} · Haze 实时背景模糊已启用（AGSL 需 Android 13+）"
            else -> "Android ${Build.VERSION.RELEASE} · 轻量柔光磨砂降级模式"
        }
}

/**
 * Unified Liquid Glass modifier combining:
 * 1. Haze real-time backdrop blur (Android 12+ hardware RenderEffect, tint fallback below)
 * 2. Custom AGSL RuntimeShader Fresnel sheen & subtle rim dispersion (Android 13+)
 * 3. Specular top-to-bottom glass hairline border
 */
fun Modifier.liquidGlass(
    shape: Shape,
    hazeState: HazeState? = null,
    blurRadius: Dp = 22.dp,
    strong: Boolean = false,
    enableAgsl: Boolean = true,
    elevation: Dp = 10.dp
): Modifier = composed {
    val colors = LocalXinranColors.current
    val resolvedHaze = hazeState ?: LocalHazeState.current

    val glassFill = if (strong) colors.surfaceGlassStrong else colors.surfaceGlass
    val borderBrush = remember(colors.isDark) {
        Brush.verticalGradient(
            colors = listOf(
                colors.borderSpecular,
                colors.borderHairline,
                colors.borderSpecular.copy(alpha = if (colors.isDark) 0.18f else 0.42f)
            )
        )
    }

    val base = this
        .shadow(
            elevation = elevation,
            shape = shape,
            ambientColor = Color.Black.copy(alpha = if (colors.isDark) 0.35f else 0.08f),
            spotColor = Color.Black.copy(alpha = if (colors.isDark) 0.45f else 0.10f)
        )
        .clip(shape)

    val blurred = if (resolvedHaze != null) {
        base.hazeEffect(
            state = resolvedHaze,
            style = HazeStyle(
                backgroundColor = colors.backgroundBase,
                tint = HazeTint(glassFill.copy(alpha = if (strong) 0.62f else 0.46f)),
                blurRadius = blurRadius,
                noiseFactor = 0.04f
            )
        )
    } else {
        base.background(glassFill)
    }

    val withSpecular = if (enableAgsl && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        blurred.drawWithCache {
            val shader = RuntimeShader(LIQUID_GLASS_AGSL).apply {
                setFloatUniform("uResolution", size.width, size.height)
                setFloatUniform("uIsDark", if (colors.isDark) 1f else 0f)
            }
            val brush = ShaderBrush(shader)
            onDrawWithContent {
                drawContent()
                drawRect(brush = brush)
            }
        }
    } else {
        blurred.background(
            Brush.verticalGradient(
                listOf(
                    Color.White.copy(alpha = if (colors.isDark) 0.09f else 0.24f),
                    Color.Transparent
                )
            )
        )
    }

    withSpecular.border(width = 0.85.dp, brush = borderBrush, shape = shape)
}

@Composable
fun LiquidGlassCard(
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 22.dp,
    strong: Boolean = false,
    enableAgsl: Boolean = false,
    content: @Composable BoxScope.() -> Unit
) {
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier.liquidGlass(
            shape = shape,
            strong = strong,
            enableAgsl = enableAgsl,
            elevation = if (strong) 12.dp else 4.dp
        ),
        content = content
    )
}

@Composable
fun LiquidGlassCapsule(
    modifier: Modifier = Modifier,
    strong: Boolean = true,
    content: @Composable BoxScope.() -> Unit
) {
    Box(
        modifier = modifier.liquidGlass(
            shape = CircleShape,
            strong = strong,
            enableAgsl = true,
            blurRadius = 26.dp,
            elevation = 14.dp
        ),
        content = content
    )
}

@Composable
fun ArtworkBox(
    url: String?,
    sizeDp: Int,
    cornerRadiusDp: Int = (sizeDp / 5).coerceIn(10, 24),
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = modifier
            .size(sizeDp.dp)
            .clip(RoundedCornerShape(cornerRadiusDp.dp))
            .background(
                Brush.linearGradient(
                    listOf(
                        colors.accentPrimary.copy(alpha = 0.22f),
                        colors.accentSecondary.copy(alpha = 0.18f)
                    )
                )
            ),
        contentAlignment = Alignment.Center
    ) {
        if (!url.isNullOrBlank()) {
            AsyncImage(
                model = url,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize()
            )
        } else {
            Icon(
                Icons.Default.MusicNote,
                contentDescription = null,
                tint = colors.accentPrimary,
                modifier = Modifier.size((sizeDp / 2.2f).dp)
            )
        }
    }
}

@Composable
fun TrackRowCard(
    track: Track,
    isFavorite: Boolean,
    isPlaying: Boolean,
    onPlay: () -> Unit,
    onToggleFav: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(18.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(
                if (isPlaying) {
                    colors.accentPrimary.copy(alpha = if (colors.isDark) 0.24f else 0.14f)
                } else {
                    colors.surfacePill
                }
            )
            .border(
                width = 0.75.dp,
                color = if (isPlaying) colors.accentPrimary.copy(alpha = 0.45f) else colors.borderHairline,
                shape = shape
            )
            .clickable(onClick = onPlay)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        ArtworkBox(track.artworkUrl, sizeDp = 46)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                text = track.title,
                style = MaterialTheme.typography.bodyLarge,
                fontWeight = if (isPlaying) FontWeight.Bold else FontWeight.SemiBold,
                color = if (isPlaying) colors.accentPrimary else colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = buildString {
                    append(track.artist)
                    if (!track.album.isNullOrBlank()) {
                        append(" · ")
                        append(track.album)
                    }
                },
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        IconButton(onClick = onToggleFav) {
            Icon(
                imageVector = if (isFavorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                contentDescription = "收藏",
                tint = if (isFavorite) Color(0xFFEC4899) else colors.textTertiary
            )
        }
    }
}

@Composable
fun EmptyStateCard(
    title: String,
    subtitle: String,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.Center
    ) {
        LiquidGlassCard(
            modifier = Modifier
                .padding(horizontal = 28.dp)
                .fillMaxWidth(),
            cornerRadius = 24.dp
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp, vertical = 28.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )
            }
        }
    }
}
