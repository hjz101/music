package com.hjz101.music.ui.theme

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily

enum class AppearanceMode(val key: String, val label: String) {
    SYSTEM("system", "跟随系统"),
    LIGHT("light", "雾白浅色"),
    DARK("dark", "暗夜极光");

    companion object {
        fun fromKey(key: String?): AppearanceMode =
            entries.firstOrNull { it.key == key } ?: SYSTEM
    }
}

@Immutable
data class XinranColors(
    val isDark: Boolean,
    val backgroundBase: Color,
    val surfaceGlass: Color,
    val surfaceGlassStrong: Color,
    val surfacePill: Color,
    val borderHairline: Color,
    val borderSpecular: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    val accentPrimary: Color,
    val accentSecondary: Color,
    val accentInk: Color,
    val accentInkForeground: Color,
    val meshOrbA: Color,
    val meshOrbB: Color,
    val meshOrbC: Color
)

private val LightXinranColors = XinranColors(
    isDark = false,
    backgroundBase = Color(0xFFF4F6FC),
    surfaceGlass = Color(0xB8FFFFFF),
    surfaceGlassStrong = Color(0xD9FFFFFF),
    surfacePill = Color(0x99FFFFFF),
    borderHairline = Color(0x241B233D),
    borderSpecular = Color(0xE6FFFFFF),
    textPrimary = Color(0xFF15192B),
    textSecondary = Color(0xFF565D74),
    textTertiary = Color(0xFF8A91A8),
    accentPrimary = Color(0xFF6366F1),
    accentSecondary = Color(0xFF28B8A8),
    accentInk = Color(0xFF1D2238),
    accentInkForeground = Color(0xFFFFFFFF),
    meshOrbA = Color(0x55A7B4FF),
    meshOrbB = Color(0x4D9AECE0),
    meshOrbC = Color(0x4DFFBEE0)
)

private val DarkXinranColors = XinranColors(
    isDark = true,
    backgroundBase = Color(0xFF0C101E),
    surfaceGlass = Color(0x661A2138),
    surfaceGlassStrong = Color(0x991C243D),
    surfacePill = Color(0x59212A46),
    borderHairline = Color(0x2BFFFFFF),
    borderSpecular = Color(0x59FFFFFF),
    textPrimary = Color(0xFFF4F6FF),
    textSecondary = Color(0xFFB0B8D0),
    textTertiary = Color(0xFF7B839E),
    accentPrimary = Color(0xFF818CF8),
    accentSecondary = Color(0xFF34D399),
    accentInk = Color(0xFFEEF1FF),
    accentInkForeground = Color(0xFF111629),
    meshOrbA = Color(0x444F46E5),
    meshOrbB = Color(0x380D9488),
    meshOrbC = Color(0x389333EA)
)

val LocalXinranColors = staticCompositionLocalOf { LightXinranColors }

private val XinranLightColorScheme = lightColorScheme(
    primary = Color(0xFF6366F1),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE4E6FF),
    onPrimaryContainer = Color(0xFF1D2238),
    secondary = Color(0xFF28B8A8),
    onSecondary = Color.White,
    background = Color(0xFFF4F6FC),
    onBackground = Color(0xFF15192B),
    surface = Color(0xFFF8F9FE),
    onSurface = Color(0xFF15192B),
    surfaceVariant = Color(0xFFE9ECF7),
    onSurfaceVariant = Color(0xFF565D74)
)

private val XinranDarkColorScheme = darkColorScheme(
    primary = Color(0xFF818CF8),
    onPrimary = Color(0xFF111629),
    primaryContainer = Color(0xFF2B315C),
    onPrimaryContainer = Color(0xFFEEF1FF),
    secondary = Color(0xFF34D399),
    onSecondary = Color(0xFF06291E),
    background = Color(0xFF0C101E),
    onBackground = Color(0xFFF4F6FF),
    surface = Color(0xFF141A2E),
    onSurface = Color(0xFFF4F6FF),
    surfaceVariant = Color(0xFF1F2742),
    onSurfaceVariant = Color(0xFFB0B8D0)
)

@Composable
fun XinranTheme(
    appearanceMode: AppearanceMode = AppearanceMode.SYSTEM,
    customTheme: CustomThemeConfig? = null,
    fontFamilyOption: AppFontFamilyOption = AppFontFamilyOption.SYSTEM,
    content: @Composable () -> Unit
) {
    val isDark = when (appearanceMode) {
        AppearanceMode.SYSTEM -> isSystemInDarkTheme()
        AppearanceMode.LIGHT -> false
        AppearanceMode.DARK -> true
    }
    val baseColors = if (isDark) DarkXinranColors else LightXinranColors
    val baseMaterialScheme = if (isDark) XinranDarkColorScheme else XinranLightColorScheme

    val activeCustom = customTheme?.takeIf { it.isEnabled }
    val colors = if (activeCustom != null) {
        val primaryAccent = CustomThemeConfig.parseHexColor(activeCustom.primaryHex, baseColors.accentPrimary)
        val secondaryAccent = CustomThemeConfig.parseHexColor(activeCustom.secondaryHex, baseColors.accentSecondary)
        baseColors.copy(
            accentPrimary = primaryAccent,
            accentSecondary = secondaryAccent,
            meshOrbA = primaryAccent.copy(alpha = if (isDark) 0.28f else 0.34f),
            meshOrbB = secondaryAccent.copy(alpha = if (isDark) 0.24f else 0.30f)
        )
    } else {
        baseColors
    }

    val materialScheme = if (activeCustom != null) {
        val primaryAccent = colors.accentPrimary
        val secondaryAccent = colors.accentSecondary
        baseMaterialScheme.copy(
            primary = primaryAccent,
            secondary = secondaryAccent,
            primaryContainer = primaryAccent.copy(alpha = if (isDark) 0.26f else 0.16f)
        )
    } else {
        baseMaterialScheme
    }

    val typography = remember(fontFamilyOption) {
        val family = fontFamilyOption.toComposeFontFamily()
        if (family == FontFamily.Default) {
            Typography()
        } else {
            val base = Typography()
            Typography(
                displayLarge = base.displayLarge.copy(fontFamily = family),
                displayMedium = base.displayMedium.copy(fontFamily = family),
                displaySmall = base.displaySmall.copy(fontFamily = family),
                headlineLarge = base.headlineLarge.copy(fontFamily = family),
                headlineMedium = base.headlineMedium.copy(fontFamily = family),
                headlineSmall = base.headlineSmall.copy(fontFamily = family),
                titleLarge = base.titleLarge.copy(fontFamily = family),
                titleMedium = base.titleMedium.copy(fontFamily = family),
                titleSmall = base.titleSmall.copy(fontFamily = family),
                bodyLarge = base.bodyLarge.copy(fontFamily = family),
                bodyMedium = base.bodyMedium.copy(fontFamily = family),
                bodySmall = base.bodySmall.copy(fontFamily = family),
                labelLarge = base.labelLarge.copy(fontFamily = family),
                labelMedium = base.labelMedium.copy(fontFamily = family),
                labelSmall = base.labelSmall.copy(fontFamily = family)
            )
        }
    }

    CompositionLocalProvider(LocalXinranColors provides colors) {
        MaterialTheme(
            colorScheme = materialScheme,
            typography = typography,
            content = content
        )
    }
}

/**
 * Airy Frosted Glass ambient pastel mesh background matching iOS PastelMeshBackground.
 */
@Composable
fun PastelMeshBackground(
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit
) {
    val colors = LocalXinranColors.current
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(colors.backgroundBase)
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            drawRect(
                brush = Brush.radialGradient(
                    colors = listOf(colors.meshOrbA, Color.Transparent),
                    center = Offset(w * 0.16f, h * 0.12f),
                    radius = w * 0.85f
                )
            )
            drawRect(
                brush = Brush.radialGradient(
                    colors = listOf(colors.meshOrbB, Color.Transparent),
                    center = Offset(w * 0.88f, h * 0.34f),
                    radius = w * 0.78f
                )
            )
            drawRect(
                brush = Brush.radialGradient(
                    colors = listOf(colors.meshOrbC, Color.Transparent),
                    center = Offset(w * 0.45f, h * 0.86f),
                    radius = w * 0.92f
                )
            )
        }
        content()
    }
}
