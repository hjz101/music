package com.hjz101.music.ui.settings

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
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
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.CloudDone
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.LaptopMac
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlin.math.roundToInt

/**
 * Plan D Liquid Glass pastel card surface modifier.
 * Strictly avoids live per-card Haze blur inside scrolling Settings lists for 120Hz scroll fluidity:
 * combines a translucent pastel gradient wash, frosted surface base, and a crisp 1dp hairline rim.
 */
fun Modifier.planDCardSurface(
    cornerRadius: Dp = 26.dp,
    tint: Color = Color.Transparent
): Modifier = composed {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(cornerRadius)
    val baseFill = if (colors.isDark) {
        Color(0xC2171E34)
    } else {
        Color(0xD6FFFFFF)
    }
    val topTintAlpha = if (colors.isDark) 0.18f else 0.13f
    val midTintAlpha = if (colors.isDark) 0.06f else 0.04f
    val borderColor = if (tint != Color.Transparent) {
        tint.copy(alpha = if (colors.isDark) 0.30f else 0.22f)
    } else {
        colors.borderHairline
    }

    this
        .clip(shape)
        .background(baseFill)
        .background(
            Brush.linearGradient(
                colors = listOf(
                    tint.copy(alpha = topTintAlpha),
                    tint.copy(alpha = midTintAlpha),
                    Color.Transparent
                )
            )
        )
        .border(width = 1.dp, color = borderColor, shape = shape)
}

/**
 * Compact frosted status pill (2–8 chars ideal) matching iOS SettingsCompactPill.
 */
@Composable
fun SettingsCompactPill(
    text: String,
    tint: Color,
    modifier: Modifier = Modifier,
    isActive: Boolean = true,
    monospacedDigit: Boolean = false
) {
    val colors = LocalXinranColors.current
    val fg = if (isActive) tint else colors.textSecondary
    val bg = if (isActive) {
        tint.copy(alpha = if (colors.isDark) 0.24f else 0.14f)
    } else {
        if (colors.isDark) Color.White.copy(alpha = 0.08f) else Color.Black.copy(alpha = 0.05f)
    }
    val stroke = if (isActive) {
        tint.copy(alpha = if (colors.isDark) 0.36f else 0.24f)
    } else {
        colors.borderHairline.copy(alpha = 0.6f)
    }

    Box(
        modifier = modifier
            .clip(CircleShape)
            .background(bg)
            .border(0.75.dp, stroke, CircleShape)
            .padding(horizontal = 9.dp, vertical = 4.dp)
    ) {
        Text(
            text = text,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = if (monospacedDigit) FontFamily.Monospace else FontFamily.Default,
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

/**
 * Rounded pastel gradient icon emblem matching iOS SettingsIconEmblem.
 */
@Composable
fun SettingsIconEmblem(
    icon: ImageVector,
    tint: Color,
    modifier: Modifier = Modifier,
    size: Dp = 44.dp,
    cornerRadius: Dp = 14.dp
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(
                Brush.linearGradient(
                    listOf(
                        tint.copy(alpha = if (colors.isDark) 0.30f else 0.20f),
                        tint.copy(alpha = if (colors.isDark) 0.14f else 0.10f)
                    )
                )
            )
            .border(
                width = 0.8.dp,
                color = tint.copy(alpha = if (colors.isDark) 0.36f else 0.24f),
                shape = shape
            ),
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint,
            modifier = Modifier.size(size * 0.48f)
        )
    }
}

/**
 * Plan D full-width Hero Visual Card (26dp rounded pastel card):
 * 44dp icon emblem, bold title + compact pill, right pure-Compose mini visual widget + optional chevron.
 */
@Composable
fun SettingsHeroVisualCard(
    icon: ImageVector,
    tint: Color,
    title: String,
    pillText: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    pillActive: Boolean = true,
    showsChevron: Boolean = true,
    trailingVisual: @Composable () -> Unit
) {
    val colors = LocalXinranColors.current
    Row(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 96.dp)
            .planDCardSurface(cornerRadius = 26.dp, tint = tint)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 15.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        SettingsIconEmblem(icon = icon, tint = tint, size = 44.dp, cornerRadius = 14.dp)
        Spacer(Modifier.width(14.dp))
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(7.dp)
        ) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            SettingsCompactPill(
                text = pillText,
                tint = tint,
                isActive = pillActive
            )
        }
        Spacer(Modifier.width(8.dp))
        trailingVisual()
        if (showsChevron) {
            Spacer(Modifier.width(4.dp))
            Icon(
                imageVector = Icons.Default.ChevronRight,
                contentDescription = null,
                tint = colors.textTertiary,
                modifier = Modifier.size(18.dp)
            )
        }
    }
}

/**
 * Plan D 2-column Bento Square/Tall Tile matching iOS SettingsBentoSquareCard.
 */
@Composable
fun SettingsBentoSquareCard(
    icon: ImageVector,
    tint: Color,
    title: String,
    pillText: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    pillActive: Boolean = true,
    monospacedPill: Boolean = false,
    minHeight: Dp = 122.dp,
    trailingIcon: ImageVector? = Icons.Default.ChevronRight
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .defaultMinSize(minHeight = minHeight)
            .planDCardSurface(cornerRadius = 26.dp, tint = tint)
            .clickable(onClick = onClick)
            .padding(16.dp),
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            SettingsIconEmblem(icon = icon, tint = tint, size = 40.dp, cornerRadius = 13.dp)
            if (trailingIcon != null) {
                Icon(
                    imageVector = trailingIcon,
                    contentDescription = null,
                    tint = colors.textTertiary,
                    modifier = Modifier
                        .padding(top = 4.dp)
                        .size(16.dp)
                )
            }
        }
        Spacer(Modifier.height(14.dp))
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            SettingsCompactPill(
                text = pillText,
                tint = tint,
                isActive = pillActive,
                monospacedDigit = monospacedPill
            )
        }
    }
}

/**
 * Plan D 2-column Bento Toggle Tile with top icon + Material3 Switch and bottom title + status pill.
 */
@Composable
fun SettingsBentoToggleTile(
    icon: ImageVector,
    tint: Color,
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    activeLabel: String = "已开启",
    inactiveLabel: String = "已关闭",
    minHeight: Dp = 114.dp
) {
    val colors = LocalXinranColors.current
    val activeTint = if (checked) tint else colors.textTertiary
    Column(
        modifier = modifier
            .defaultMinSize(minHeight = minHeight)
            .planDCardSurface(cornerRadius = 26.dp, tint = if (checked) tint else Color.Transparent)
            .clickable { onCheckedChange(!checked) }
            .padding(15.dp),
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            SettingsIconEmblem(icon = icon, tint = activeTint, size = 38.dp, cornerRadius = 12.dp)
            Switch(
                checked = checked,
                onCheckedChange = onCheckedChange,
                colors = SwitchDefaults.colors(
                    checkedThumbColor = Color.White,
                    checkedTrackColor = tint
                )
            )
        }
        Spacer(Modifier.height(10.dp))
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            SettingsCompactPill(
                text = if (checked) activeLabel else inactiveLabel,
                tint = tint,
                isActive = checked
            )
        }
    }
}

/**
 * Plan D full-width Tag Pill Strip Card for stratified labs/hubs (e.g. Acoustic Lab, Multi-Device Hub).
 */
@Composable
fun SettingsTagPillStripCard(
    icon: ImageVector,
    tint: Color,
    title: String,
    tags: List<String>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    badgeText: String? = null
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = 98.dp)
            .planDCardSurface(cornerRadius = 26.dp, tint = tint)
            .clickable(onClick = onClick)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            SettingsIconEmblem(icon = icon, tint = tint, size = 42.dp, cornerRadius = 13.dp)
            Spacer(Modifier.width(12.dp))
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )
            if (!badgeText.isNullOrBlank()) {
                SettingsCompactPill(text = badgeText, tint = tint, isActive = true)
                Spacer(Modifier.width(6.dp))
            }
            Icon(
                imageVector = Icons.Default.ChevronRight,
                contentDescription = null,
                tint = colors.textTertiary,
                modifier = Modifier.size(18.dp)
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            tags.take(4).forEach { tag ->
                SettingsCompactPill(text = tag, tint = tint, isActive = true)
            }
        }
    }
}

/**
 * Clean grouped list container in Plan D style for compact secondary rows.
 */
@Composable
fun SettingsGroupedSection(
    modifier: Modifier = Modifier,
    tint: Color = Color.Transparent,
    content: @Composable ColumnScope.() -> Unit
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .planDCardSurface(cornerRadius = 26.dp, tint = tint)
    ) {
        content()
    }
}

/**
 * Single grouped list row inside a [SettingsGroupedSection].
 */
@Composable
fun SettingsGroupedRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String? = null,
    pillText: String? = null,
    onClick: () -> Unit,
    showDivider: Boolean = true
) {
    val colors = LocalXinranColors.current
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            SettingsIconEmblem(icon = icon, tint = tint, size = 36.dp, cornerRadius = 11.dp)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
            if (!pillText.isNullOrBlank()) {
                Spacer(Modifier.width(8.dp))
                SettingsCompactPill(text = pillText, tint = tint, isActive = true)
            }
            Spacer(Modifier.width(4.dp))
            Icon(
                imageVector = Icons.Default.ChevronRight,
                contentDescription = null,
                tint = colors.textTertiary,
                modifier = Modifier.size(18.dp)
            )
        }
        if (showDivider) {
            HorizontalDivider(
                modifier = Modifier.padding(start = 64.dp, end = 16.dp),
                color = colors.borderHairline.copy(alpha = 0.55f)
            )
        }
    }
}

/**
 * Compact collapsible drawer keeping secondary settings organized without clutter.
 */
@Composable
fun CollapsibleSettingsDrawer(
    icon: ImageVector,
    tint: Color,
    title: String,
    pillText: String,
    initiallyExpanded: Boolean = false,
    content: @Composable ColumnScope.() -> Unit
) {
    val colors = LocalXinranColors.current
    var expanded by remember { mutableStateOf(initiallyExpanded) }
    val arrowRot by animateFloatAsState(if (expanded) 180f else 0f, label = "drawer_arrow")

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .planDCardSurface(cornerRadius = 26.dp, tint = if (expanded) tint else Color.Transparent)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable { expanded = !expanded }
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            SettingsIconEmblem(icon = icon, tint = tint, size = 36.dp, cornerRadius = 11.dp)
            Spacer(Modifier.width(12.dp))
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary,
                modifier = Modifier.weight(1f)
            )
            SettingsCompactPill(text = pillText, tint = tint, isActive = expanded)
            Spacer(Modifier.width(6.dp))
            Icon(
                imageVector = Icons.Default.ExpandMore,
                contentDescription = null,
                tint = colors.textTertiary,
                modifier = Modifier
                    .size(20.dp)
                    .rotate(arrowRot)
            )
        }
        AnimatedVisibility(
            visible = expanded,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut()
        ) {
            Column(modifier = Modifier.fillMaxWidth()) {
                HorizontalDivider(
                    modifier = Modifier.padding(horizontal = 16.dp),
                    color = colors.borderHairline.copy(alpha = 0.55f)
                )
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                    content = content
                )
            }
        }
    }
}

// ==================== 5 Pure-Compose Plan D Mini Visual Widgets ====================

/**
 * 1. Smooth cubic Bezier glowing EQ wave + faint dashed coordinate grid.
 */
@Composable
fun AudioEQWaveWidget(
    gainsDb: List<Double>,
    isActive: Boolean,
    modifier: Modifier = Modifier,
    accentPrimary: Color = LocalXinranColors.current.accentPrimary,
    accentSecondary: Color = LocalXinranColors.current.accentSecondary
) {
    val colors = LocalXinranColors.current
    Canvas(modifier = modifier.size(width = 82.dp, height = 46.dp)) {
        val w = size.width
        val h = size.height
        val gridDash = PathEffect.dashPathEffect(floatArrayOf(4f, 4f))
        val gridColor = colors.borderHairline.copy(alpha = 0.7f)

        listOf(0.25f, 0.5f, 0.75f).forEach { r ->
            drawLine(gridColor, Offset(0f, h * r), Offset(w, h * r), strokeWidth = 0.8.dp.toPx(), pathEffect = gridDash)
            drawLine(gridColor, Offset(w * r, 2f), Offset(w * r, h - 2f), strokeWidth = 0.8.dp.toPx(), pathEffect = gridDash)
        }

        val base = if (gainsDb.isEmpty() || gainsDb.all { kotlin.math.abs(it) < 0.05 }) {
            if (isActive) listOf(1.6, 3.4, 0.8, 2.5, 3.8, 1.4) else listOf(0.0, 0.6, -0.4, 0.5, -0.3, 0.0)
        } else {
            gainsDb
        }
        val count = base.size.coerceAtLeast(2)
        val stepX = w / (count - 1).toFloat()
        val padY = 6.dp.toPx()
        val usableH = (h - padY * 2f).coerceAtLeast(1f)
        val pts = base.mapIndexed { idx, db ->
            val clamped = db.coerceIn(-12.0, 12.0)
            val ratio = ((clamped + 12.0) / 24.0).toFloat()
            Offset(idx * stepX, padY + usableH * (1f - ratio))
        }

        val linePath = Path().apply {
            moveTo(pts.first().x, pts.first().y)
            for (i in 1 until pts.size) {
                val prev = pts[i - 1]
                val cur = pts[i]
                val midX = (prev.x + cur.x) * 0.5f
                cubicTo(midX, prev.y, midX, cur.y, cur.x, cur.y)
            }
        }
        val fillPath = Path().apply {
            addPath(linePath)
            lineTo(pts.last().x, h)
            lineTo(pts.first().x, h)
            close()
        }
        val waveTint = if (isActive) accentPrimary else colors.textTertiary
        drawPath(
            path = fillPath,
            brush = Brush.verticalGradient(
                listOf(waveTint.copy(alpha = if (isActive) 0.30f else 0.14f), Color.Transparent)
            )
        )
        drawPath(
            path = linePath,
            brush = if (isActive) {
                Brush.horizontalGradient(listOf(accentPrimary, accentSecondary))
            } else {
                Brush.horizontalGradient(listOf(colors.textTertiary.copy(alpha = 0.6f), colors.textTertiary.copy(alpha = 0.6f)))
            },
            style = Stroke(width = 2.3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round)
        )
    }
}

/**
 * 2. Cloud & platform stack glyph + 3 glowing online status dots.
 */
@Composable
fun SourcesPlatformStackWidget(
    onlineCount: Int,
    modifier: Modifier = Modifier,
    mintColor: Color = LocalXinranColors.current.accentSecondary
) {
    val colors = LocalXinranColors.current
    val litDots = onlineCount.coerceIn(0, 3)
    Column(
        modifier = modifier.size(width = 72.dp, height = 46.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            imageVector = if (onlineCount > 0) Icons.Default.CloudDone else Icons.Default.Cloud,
            contentDescription = null,
            tint = if (onlineCount > 0) mintColor else colors.textTertiary,
            modifier = Modifier.size(22.dp)
        )
        Spacer(Modifier.height(6.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            repeat(3) { idx ->
                val isLit = idx < litDots
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(if (isLit) mintColor else colors.textTertiary.copy(alpha = 0.32f))
                )
            }
        }
    }
}

/**
 * 3. Three overlapping rimmed pastel theme swatches.
 */
@Composable
fun AppearancePaletteSwatchWidget(
    primary: Color,
    secondary: Color,
    tertiary: Color,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val rimColor = if (colors.isDark) Color(0xFF1C2236) else Color.White
    Box(
        modifier = modifier.size(width = 76.dp, height = 46.dp),
        contentAlignment = Alignment.CenterEnd
    ) {
        listOf(
            primary to (-34).dp,
            secondary to (-17).dp,
            tertiary to 0.dp
        ).forEach { (col, xOffset) ->
            Box(
                modifier = Modifier
                    .offset(x = xOffset)
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(
                        Brush.linearGradient(listOf(col, col.copy(alpha = 0.72f)))
                    )
                    .border(2.2.dp, rimColor, CircleShape)
            )
        }
    }
}

/**
 * 4. Crisp circular storage usage ring + monospaced `XX%` percentage label.
 */
@Composable
fun LibraryStorageRingWidget(
    usageRatio: Float,
    modifier: Modifier = Modifier,
    roseColor: Color = Color(0xFFF43F5E)
) {
    val colors = LocalXinranColors.current
    val clamped = if (usageRatio.isFinite()) usageRatio.coerceIn(0f, 1f) else 0f
    val displaySweep = (if (clamped > 0f) clamped.coerceAtLeast(0.06f) else 0.04f) * 360f
    val percent = (clamped * 100f).roundToInt()

    Box(
        modifier = modifier.size(width = 64.dp, height = 46.dp),
        contentAlignment = Alignment.CenterEnd
    ) {
        Box(
            modifier = Modifier.size(46.dp),
            contentAlignment = Alignment.Center
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val strokeW = 4.5.dp.toPx()
                val pad = strokeW / 2f
                val arcSize = Size(size.width - strokeW, size.height - strokeW)
                drawArc(
                    color = roseColor.copy(alpha = 0.16f),
                    startAngle = 0f,
                    sweepAngle = 360f,
                    useCenter = false,
                    topLeft = Offset(pad, pad),
                    size = arcSize,
                    style = Stroke(width = strokeW, cap = StrokeCap.Round)
                )
                drawArc(
                    brush = Brush.sweepGradient(listOf(roseColor, Color(0xFFFB7185), roseColor)),
                    startAngle = -90f,
                    sweepAngle = displaySweep,
                    useCenter = false,
                    topLeft = Offset(pad, pad),
                    size = arcSize,
                    style = Stroke(width = strokeW, cap = StrokeCap.Round)
                )
            }
            Text(
                text = "$percent%",
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
        }
    }
}

/**
 * 5. Multi-device hardware pulse cluster (Laptop + Phone + Headphones with ambient pulse halo).
 */
@Composable
fun HardwarePulseGridWidget(
    modifier: Modifier = Modifier,
    accentPrimary: Color = LocalXinranColors.current.accentPrimary,
    accentLavender: Color = Color(0xFFA78BFA)
) {
    Box(
        modifier = modifier.size(width = 72.dp, height = 46.dp),
        contentAlignment = Alignment.CenterEnd
    ) {
        Box(
            modifier = Modifier
                .size(46.dp)
                .clip(CircleShape)
                .background(accentPrimary.copy(alpha = 0.12f))
        )
        Row(
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.padding(end = 4.dp)
        ) {
            Icon(
                imageVector = Icons.Default.LaptopMac,
                contentDescription = null,
                tint = accentPrimary,
                modifier = Modifier.size(22.dp)
            )
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(2.dp)
            ) {
                Icon(
                    imageVector = Icons.Default.Headphones,
                    contentDescription = null,
                    tint = accentLavender,
                    modifier = Modifier.size(13.dp)
                )
                Icon(
                    imageVector = Icons.Default.PhoneAndroid,
                    contentDescription = null,
                    tint = accentPrimary.copy(alpha = 0.85f),
                    modifier = Modifier.size(16.dp)
                )
            }
        }
    }
}

/**
 * Helper to render a balanced 2-column Bento row inside LazyColumn without nested scrollable grids.
 */
@Composable
fun SettingsBentoRow(
    modifier: Modifier = Modifier,
    left: @Composable (Modifier) -> Unit,
    right: @Composable (Modifier) -> Unit
) {
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        left(Modifier.weight(1f))
        right(Modifier.weight(1f))
    }
}
