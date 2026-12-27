package com.hjz101.music.ui.theme

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.charset.StandardCharsets
import java.util.Base64

/**
 * Four NowPlaying song-page architectures aligned with iOS NowPlayingArchitectureLayout.
 */
@Serializable
enum class NowPlayingArchitecture(
    val iosWireName: String,
    val displayName: String,
    val subtitle: String
) {
    APPLE_MUSIC_FLUID(
        iosWireName = "appleMusicFluid",
        displayName = "Apple Music 流体全屏",
        subtitle = "大字左对齐 · 实时双行词 · 粗胶囊滑块"
    ),
    CLASSIC_VINYL_DECK(
        iosWireName = "classicVinylDeck",
        displayName = "经典黑胶唱机",
        subtitle = "金属唱盘 · 可摆动唱臂 · 转速频闪"
    ),
    RETRO_TTPLAYER(
        iosWireName = "retroTTPlayer",
        displayName = "千千静听 · 复古迷你",
        subtitle = "LED 点阵跑马灯 · LCD 码率 · 实时迷你频谱"
    ),
    EDITORIAL_MAGAZINE(
        iosWireName = "editorialMagazine",
        displayName = "极简杂志大封面",
        subtitle = "62% 满幅海报封面 · 杂志衬线大标题"
    );

    companion object {
        fun fromWireName(raw: String?): NowPlayingArchitecture {
            val cleaned = raw?.trim().orEmpty()
            if (cleaned.isEmpty()) return APPLE_MUSIC_FLUID
            entries.firstOrNull {
                it.iosWireName.equals(cleaned, ignoreCase = true) ||
                    it.name.equals(cleaned, ignoreCase = true)
            }?.let { return it }
            // iOS default "xinranClassic" maps cleanly to our fluid modern layout on Android.
            return APPLE_MUSIC_FLUID
        }
    }
}

/**
 * Five 360-degree surround rhythm visualizers rendered around the album artwork.
 */
@Serializable
enum class OrbitVisualStyle(
    val displayName: String,
    val subtitle: String
) {
    HALO_PULSE("脉动光环", "低频呼吸光晕与扩散律动波纹"),
    PARTICLE_RING("星尘粒子环", "随中高频旋转跃动的星环粒子"),
    VINYL_GLOW("黑胶微纹光盘", "经典唱盘微纹与动态高光扫描"),
    AURORA_ORBIT("极光轨道波", "三层有机谐波极光丝带环绕"),
    WAVE_CROWN("放射频谱皇冠", "64 射线 360° 对称频谱绽放")
}

/**
 * Four 120Hz AGSL RuntimeShader (API 33+) / Canvas fallback presets matching iOS MetalAudioVisualizerStageView.
 */
@Serializable
enum class AgslShaderPreset(
    val iosWireName: String,
    val displayName: String,
    val subtitle: String
) {
    OFF("off", "关闭着色器", "使用静态柔光网格背景"),
    FLUID_AURORA("fluidAurora", "液态极光丝绸", "双阶域扭曲 FBM 极光丝带"),
    BLACK_HOLE_NEBULA("blackHoleNebula", "声波黑洞星云", "引力透镜吸积盘与低频冲击波"),
    SPECTRUM_TERRAIN("spectrumTerrain", "3D 频谱山脉", "8 频段玻璃山脊与透视合成波网格"),
    BOKEH_RAIN("bokehRain", "电影雨夜散景", "三层变形散景光斑与高频光雨丝");

    val isActive: Boolean get() = this != OFF

    companion object {
        fun fromWireName(raw: String?): AgslShaderPreset {
            val cleaned = raw?.trim().orEmpty()
            return entries.firstOrNull {
                it.iosWireName.equals(cleaned, ignoreCase = true) ||
                    it.name.equals(cleaned, ignoreCase = true)
            } ?: OFF
        }
    }
}

/**
 * Global & lyric font family choices backed by standard Compose/Android typefaces (zero extra assets).
 */
@Serializable
enum class AppFontFamilyOption(
    val displayName: String,
    val previewSample: String
) {
    SYSTEM("系统默认", "清晰自然 · 欣然音乐"),
    SANS_SERIF("现代无衬线", "利落几何 · Clean Sans"),
    SERIF("人文衬线", "杂志诗歌 · Editorial Serif"),
    MONOSPACE("等宽数字", "精准刻度 · 24bit / 96kHz"),
    CURSIVE("手写艺体", "轻盈流转 · Melody Script");

    fun toComposeFontFamily(): FontFamily = when (this) {
        SYSTEM -> FontFamily.Default
        SANS_SERIF -> FontFamily.SansSerif
        SERIF -> FontFamily.Serif
        MONOSPACE -> FontFamily.Monospace
        CURSIVE -> FontFamily.Cursive
    }
}

/**
 * Customizable lyric typography, colors, outline stroke, and luminous glow.
 */
@Serializable
data class LyricStyleConfig(
    val fontFamily: AppFontFamilyOption = AppFontFamilyOption.SYSTEM,
    val fontSizeSp: Float = 22f,
    val activeColorHex: String = "#FFFFFF",
    val inactiveColorHex: String = "#94A3B8",
    val strokeEnabled: Boolean = false,
    val strokeColorHex: String = "#111827",
    val glowEnabled: Boolean = true,
    val glowRadiusDp: Float = 10f
) {
    fun normalized(): LyricStyleConfig = copy(
        fontSizeSp = fontSizeSp.coerceIn(15f, 34f),
        activeColorHex = CustomThemeConfig.normalizedHex(activeColorHex, "#FFFFFF"),
        inactiveColorHex = CustomThemeConfig.normalizedHex(inactiveColorHex, "#94A3B8"),
        strokeColorHex = CustomThemeConfig.normalizedHex(strokeColorHex, "#111827"),
        glowRadiusDp = glowRadiusDp.coerceIn(0f, 24f)
    )
}

/**
 * App-wide experience toggles aligned with iOS AppExperienceModesStore.
 */
@Serializable
data class AppExperienceConfig(
    val pureOfflineMode: Boolean = false,
    val allowMultiAppAudio: Boolean = false,
    val cacheWhileListening: Boolean = true,
    val autoFollowSystemTheme: Boolean = true,
    val globalFontFamily: AppFontFamilyOption = AppFontFamilyOption.SYSTEM,
    val orbitVisualStyle: OrbitVisualStyle = OrbitVisualStyle.HALO_PULSE,
    val motionArtworkEnabled: Boolean = false,
    val agslShaderPreset: AgslShaderPreset = AgslShaderPreset.FLUID_AURORA,
    val agslIntensity: Float = 0.85f,
    val agslHighRefreshRate: Boolean = true,
    val recentCommandIds: List<String> = emptyList()
) {
    fun normalized(): AppExperienceConfig = copy(
        agslIntensity = agslIntensity.coerceIn(0.25f, 1.5f),
        recentCommandIds = recentCommandIds.distinct().take(8)
    )
}

/**
 * Wire DTO matching iOS `CustomThemeConfig` JSON keys 1:1 so `XINRAN-THEME:` share codes
 * round-trip seamlessly between iOS and Android.
 */
@Serializable
private data class CustomThemeShareWireDto(
    val isEnabled: Boolean = true,
    val name: String = "我的专属主题",
    val primaryHex: String = "#6C7BFF",
    val secondaryHex: String = "#34D399",
    val backgroundBlurRadius: Double = 28.0,
    val backgroundImageOpacity: Double = 0.35,
    val glassTintStrength: Double = 0.24,
    val layoutArchitecture: String = NowPlayingArchitecture.APPLE_MUSIC_FLUID.iosWireName
)

/**
 * User custom theme configuration with `XINRAN-THEME:` base64 JSON share-code codec
 * compatible with iOS `CustomThemeConfig.swift`.
 */
@Serializable
data class CustomThemeConfig(
    val isEnabled: Boolean = false,
    val name: String = "我的专属主题",
    val primaryHex: String = "#6C7BFF",
    val secondaryHex: String = "#34D399",
    val backgroundBlurRadius: Double = 28.0,
    val backgroundImageOpacity: Double = 0.35,
    val glassTintStrength: Double = 0.24,
    val layoutArchitecture: NowPlayingArchitecture = NowPlayingArchitecture.APPLE_MUSIC_FLUID
) {
    fun normalized(defaultName: String = "我的专属主题"): CustomThemeConfig {
        val cleanName = name.trim().take(32).ifEmpty { defaultName }
        return copy(
            name = cleanName,
            primaryHex = normalizedHex(primaryHex, "#6C7BFF"),
            secondaryHex = normalizedHex(secondaryHex, "#34D399"),
            backgroundBlurRadius = backgroundBlurRadius.coerceIn(0.0, 60.0),
            backgroundImageOpacity = backgroundImageOpacity.coerceIn(0.05, 0.85),
            glassTintStrength = glassTintStrength.coerceIn(0.0, 0.60)
        )
    }

    /**
     * Encodes this theme into a cross-platform `XINRAN-THEME:<base64-json>` share code.
     */
    fun encodeShareCode(): String {
        val clean = normalized().copy(isEnabled = true)
        val wire = CustomThemeShareWireDto(
            isEnabled = true,
            name = clean.name,
            primaryHex = clean.primaryHex,
            secondaryHex = clean.secondaryHex,
            backgroundBlurRadius = clean.backgroundBlurRadius,
            backgroundImageOpacity = clean.backgroundImageOpacity,
            glassTintStrength = clean.glassTintStrength,
            layoutArchitecture = clean.layoutArchitecture.iosWireName
        )
        val jsonBytes = codecJson.encodeToString(wire).toByteArray(StandardCharsets.UTF_8)
        val encoded = Base64.getEncoder().encodeToString(jsonBytes)
        return SHARE_PREFIX + encoded
    }

    companion object {
        const val SHARE_PREFIX: String = "XINRAN-THEME:"

        private val codecJson = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }

        /**
         * Decodes an iOS or Android `XINRAN-THEME:` share code.
         * Returns `null` if the prefix is missing, Base64 is invalid, or JSON cannot be parsed.
         */
        fun decodeShareCode(raw: String): CustomThemeConfig? {
            val trimmed = raw.trim()
            if (!trimmed.startsWith(SHARE_PREFIX)) return null
            val base64Payload = trimmed.removePrefix(SHARE_PREFIX).trim()
            if (base64Payload.isEmpty()) return null
            val bytes = runCatching { Base64.getDecoder().decode(base64Payload) }.getOrNull()
                ?: return null
            val jsonText = bytes.toString(StandardCharsets.UTF_8)
            val wire = runCatching { codecJson.decodeFromString<CustomThemeShareWireDto>(jsonText) }
                .getOrNull() ?: return null
            return CustomThemeConfig(
                isEnabled = true,
                name = wire.name.trim().take(32).ifEmpty { "导入主题" },
                primaryHex = normalizedHex(wire.primaryHex, "#6C7BFF"),
                secondaryHex = normalizedHex(wire.secondaryHex, "#34D399"),
                backgroundBlurRadius = wire.backgroundBlurRadius.coerceIn(0.0, 60.0),
                backgroundImageOpacity = wire.backgroundImageOpacity.coerceIn(0.05, 0.85),
                glassTintStrength = wire.glassTintStrength.coerceIn(0.0, 0.60),
                layoutArchitecture = NowPlayingArchitecture.fromWireName(wire.layoutArchitecture)
            )
        }

        fun normalizedHex(raw: String, fallback: String): String {
            val cleaned = raw.trim().removePrefix("#").uppercase()
            if (cleaned.length != 6 || !cleaned.all { it in '0'..'9' || it in 'A'..'F' }) {
                return fallback
            }
            return "#$cleaned"
        }

        fun parseHexColor(hex: String, fallback: Color = Color(0xFF6C7BFF)): Color {
            val norm = normalizedHex(hex, "").removePrefix("#")
            if (norm.length != 6) return fallback
            val rgb = norm.toLongOrNull(16) ?: return fallback
            return Color(0xFF000000L or rgb)
        }
    }
}

/**
 * Curated built-in theme presets for one-tap switching inside CustomThemeStudioSheet.
 */
data class ThemePreset(
    val id: String,
    val name: String,
    val subtitle: String,
    val primaryHex: String,
    val secondaryHex: String,
    val architecture: NowPlayingArchitecture = NowPlayingArchitecture.APPLE_MUSIC_FLUID
)

object BuiltInThemePresets {
    val all: List<ThemePreset> = listOf(
        ThemePreset(
            id = "aurora_indigo",
            name = "晴空极光",
            subtitle = "靛蓝 × 薄荷清透玻璃",
            primaryHex = "#6C7BFF",
            secondaryHex = "#34D399",
            architecture = NowPlayingArchitecture.APPLE_MUSIC_FLUID
        ),
        ThemePreset(
            id = "sakura_mist",
            name = "樱雾流光",
            subtitle = "绯樱玫瑰 × 珊瑚暖光",
            primaryHex = "#F43F5E",
            secondaryHex = "#FB923C",
            architecture = NowPlayingArchitecture.EDITORIAL_MAGAZINE
        ),
        ThemePreset(
            id = "emerald_vinyl",
            name = "翡翠黑胶",
            subtitle = "松石翠绿 × 琥珀金韵",
            primaryHex = "#10B981",
            secondaryHex = "#F59E0B",
            architecture = NowPlayingArchitecture.CLASSIC_VINYL_DECK
        ),
        ThemePreset(
            id = "cyber_ttplayer",
            name = "千千霓虹",
            subtitle = "荧光青绿 × 赛博品红",
            primaryHex = "#06B6D4",
            secondaryHex = "#EC4899",
            architecture = NowPlayingArchitecture.RETRO_TTPLAYER
        ),
        ThemePreset(
            id = "obsidian_gold",
            name = "黑曜流金",
            subtitle = "暖耀琥珀 × 紫罗兰微光",
            primaryHex = "#D97706",
            secondaryHex = "#8B5CF6",
            architecture = NowPlayingArchitecture.CLASSIC_VINYL_DECK
        ),
        ThemePreset(
            id = "glacial_sky",
            name = "冰川晨雾",
            subtitle = "冰蓝天际 × 薰衣草霜",
            primaryHex = "#38BDF8",
            secondaryHex = "#A78BFA",
            architecture = NowPlayingArchitecture.APPLE_MUSIC_FLUID
        )
    )
}

@Serializable
private data class PersistedThemeBundle(
    val theme: CustomThemeConfig = CustomThemeConfig(),
    val lyricStyle: LyricStyleConfig = LyricStyleConfig(),
    val experience: AppExperienceConfig = AppExperienceConfig()
)

/**
 * Persistent file-backed store (under `filesDir/custom_theme/`) managing CustomThemeConfig,
 * LyricStyleConfig, AppExperienceConfig, and optional wallpaper bytes.
 */
class CustomThemeStore(
    storageDir: File
) {
    private val json = Json {
        ignoreUnknownKeys = true
        prettyPrint = true
        encodeDefaults = true
    }

    private val themeDir = File(storageDir, "custom_theme").apply { mkdirs() }
    private val bundleFile = File(themeDir, "custom_theme_state.json")
    private val wallpaperFile = File(themeDir, "wallpaper.jpg")

    private val _themeConfig: MutableStateFlow<CustomThemeConfig>
    val themeConfig: StateFlow<CustomThemeConfig>

    private val _lyricStyle: MutableStateFlow<LyricStyleConfig>
    val lyricStyle: StateFlow<LyricStyleConfig>

    private val _experience: MutableStateFlow<AppExperienceConfig>
    val experience: StateFlow<AppExperienceConfig>

    private val _hasWallpaper: MutableStateFlow<Boolean>
    val hasWallpaper: StateFlow<Boolean>

    init {
        val loaded = loadFromDisk()
        _themeConfig = MutableStateFlow(loaded.theme.normalized())
        themeConfig = _themeConfig.asStateFlow()

        _lyricStyle = MutableStateFlow(loaded.lyricStyle.normalized())
        lyricStyle = _lyricStyle.asStateFlow()

        _experience = MutableStateFlow(loaded.experience.normalized())
        experience = _experience.asStateFlow()

        _hasWallpaper = MutableStateFlow(wallpaperFile.exists() && wallpaperFile.length() > 0L)
        hasWallpaper = _hasWallpaper.asStateFlow()
    }

    val wallpaperPath: String?
        get() = wallpaperFile.takeIf { _hasWallpaper.value && it.exists() }?.absolutePath

    @Synchronized
    fun updateTheme(next: CustomThemeConfig) {
        _themeConfig.value = next.normalized()
        persistToDisk()
    }

    @Synchronized
    fun selectArchitecture(architecture: NowPlayingArchitecture) {
        _themeConfig.value = _themeConfig.value.copy(layoutArchitecture = architecture)
        persistToDisk()
    }

    @Synchronized
    fun applyPreset(preset: ThemePreset) {
        _themeConfig.value = _themeConfig.value.copy(
            isEnabled = true,
            name = preset.name,
            primaryHex = preset.primaryHex,
            secondaryHex = preset.secondaryHex,
            layoutArchitecture = preset.architecture
        ).normalized()
        persistToDisk()
    }

    @Synchronized
    fun updateLyricStyle(next: LyricStyleConfig) {
        _lyricStyle.value = next.normalized()
        persistToDisk()
    }

    @Synchronized
    fun updateExperience(next: AppExperienceConfig) {
        _experience.value = next.normalized()
        persistToDisk()
    }

    @Synchronized
    fun recordRecentCommand(commandId: String) {
        val current = _experience.value
        val updated = (listOf(commandId) + current.recentCommandIds.filterNot { it == commandId }).take(8)
        _experience.value = current.copy(recentCommandIds = updated)
        persistToDisk()
    }

    @Synchronized
    fun clearRecentCommands() {
        _experience.value = _experience.value.copy(recentCommandIds = emptyList())
        persistToDisk()
    }

    fun exportShareCode(): String = _themeConfig.value.encodeShareCode()

    @Synchronized
    fun importShareCode(raw: String): CustomThemeConfig? {
        val decoded = CustomThemeConfig.decodeShareCode(raw) ?: return null
        _themeConfig.value = decoded
        persistToDisk()
        return decoded
    }

    @Synchronized
    fun saveWallpaperBytes(bytes: ByteArray) {
        themeDir.mkdirs()
        val tmp = File(themeDir, "wallpaper.jpg.tmp")
        tmp.writeBytes(bytes)
        if (!tmp.renameTo(wallpaperFile)) {
            tmp.copyTo(wallpaperFile, overwrite = true)
            tmp.delete()
        }
        _hasWallpaper.value = wallpaperFile.exists() && wallpaperFile.length() > 0L
    }

    @Synchronized
    fun removeWallpaper() {
        if (wallpaperFile.exists()) {
            wallpaperFile.delete()
        }
        _hasWallpaper.value = false
    }

    @Synchronized
    fun reset() {
        removeWallpaper()
        _themeConfig.value = CustomThemeConfig()
        _lyricStyle.value = LyricStyleConfig()
        _experience.value = AppExperienceConfig()
        persistToDisk()
    }

    private fun loadFromDisk(): PersistedThemeBundle {
        if (!bundleFile.exists()) return PersistedThemeBundle()
        return runCatching {
            json.decodeFromString<PersistedThemeBundle>(bundleFile.readText(StandardCharsets.UTF_8))
        }.getOrDefault(PersistedThemeBundle())
    }

    private fun persistToDisk() {
        runCatching {
            themeDir.mkdirs()
            val payload = json.encodeToString(
                PersistedThemeBundle(
                    theme = _themeConfig.value,
                    lyricStyle = _lyricStyle.value,
                    experience = _experience.value
                )
            )
            val tmp = File(themeDir, "custom_theme_state.json.tmp")
            tmp.writeText(payload, StandardCharsets.UTF_8)
            if (!tmp.renameTo(bundleFile)) {
                tmp.copyTo(bundleFile, overwrite = true)
                tmp.delete()
            }
        }
    }
}
