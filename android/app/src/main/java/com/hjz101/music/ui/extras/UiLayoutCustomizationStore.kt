package com.hjz101.music.ui.extras

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
enum class LayoutDensity(val displayName: String, val itemSpacingDp: Int) {
    COMPACT("紧凑密度", 6),
    COMFORTABLE("舒适宽松", 12)
}

@Serializable
enum class MiniPlayerStyle(val displayName: String) {
    FLOATING_CAPSULE("液态悬浮胶囊"),
    DOCKED_BAR("底部贴边栏")
}

@Serializable
data class DiscoverSectionVisibility(
    val showHeroCharts: Boolean = true,
    val showQuickCapsules: Boolean = true,
    val showDaily30AndFm: Boolean = true,
    val showFreshToday: Boolean = true,
    val showPlaylists: Boolean = true
)

@Serializable
data class UiLayoutPreferences(
    val defaultStartupTab: Int = 0,
    val density: LayoutDensity = LayoutDensity.COMFORTABLE,
    val miniPlayerStyle: MiniPlayerStyle = MiniPlayerStyle.FLOATING_CAPSULE,
    val artworkCornerRadiusDp: Int = DEFAULT_ARTWORK_CORNER_DP,
    val discoverSections: DiscoverSectionVisibility = DiscoverSectionVisibility(),
    val showTabBarLabels: Boolean = true
) {
    fun sanitized(): UiLayoutPreferences = copy(
        defaultStartupTab = defaultStartupTab.coerceIn(MIN_TAB_INDEX, MAX_TAB_INDEX),
        artworkCornerRadiusDp = artworkCornerRadiusDp.coerceIn(MIN_ARTWORK_CORNER_DP, MAX_ARTWORK_CORNER_DP)
    )

    companion object {
        const val MIN_TAB_INDEX = 0
        const val MAX_TAB_INDEX = 3
        const val MIN_ARTWORK_CORNER_DP = 12
        const val MAX_ARTWORK_CORNER_DP = 32
        const val DEFAULT_ARTWORK_CORNER_DP = 20

        val TAB_LABELS: List<String> = listOf("发现", "广场", "音源", "我的")

        val DEFAULT = UiLayoutPreferences()

        val MINIMALIST = UiLayoutPreferences(
            defaultStartupTab = 0,
            density = LayoutDensity.COMPACT,
            miniPlayerStyle = MiniPlayerStyle.FLOATING_CAPSULE,
            artworkCornerRadiusDp = 16,
            discoverSections = DiscoverSectionVisibility(
                showHeroCharts = true,
                showQuickCapsules = false,
                showDaily30AndFm = true,
                showFreshToday = true,
                showPlaylists = false
            ),
            showTabBarLabels = false
        )
    }
}

/**
 * Persistent fine-grained UI layout customization store aligned with iOS `UILayoutCustomizationStore`.
 * Clamps startup tab (`0..3`) and artwork corner radius (`12..32dp`) on both read and write.
 */
class UiLayoutCustomizationStore(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val file = File(storageDir, "ui_layout_preferences.json")
    private val mutex = Mutex()

    private val _preferences = MutableStateFlow(UiLayoutPreferences.DEFAULT)
    val preferences: StateFlow<UiLayoutPreferences> = _preferences.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val decoded = json.decodeFromString<UiLayoutPreferences>(file.readText(Charsets.UTF_8))
                _preferences.value = decoded.sanitized()
            }
        }
    }

    suspend fun update(transform: (UiLayoutPreferences) -> UiLayoutPreferences) = mutex.withLock {
        val next = transform(_preferences.value).sanitized()
        _preferences.value = next
        persist(next)
    }

    suspend fun setDefaultStartupTab(tabIndex: Int) = update {
        it.copy(defaultStartupTab = tabIndex)
    }

    suspend fun setDensity(density: LayoutDensity) = update {
        it.copy(density = density)
    }

    suspend fun setMiniPlayerStyle(style: MiniPlayerStyle) = update {
        it.copy(miniPlayerStyle = style)
    }

    suspend fun setArtworkCornerRadiusDp(radiusDp: Int) = update {
        it.copy(artworkCornerRadiusDp = radiusDp)
    }

    suspend fun setDiscoverSections(transform: (DiscoverSectionVisibility) -> DiscoverSectionVisibility) = update {
        it.copy(discoverSections = transform(it.discoverSections))
    }

    suspend fun setShowTabBarLabels(show: Boolean) = update {
        it.copy(showTabBarLabels = show)
    }

    suspend fun applyMinimalistPreset() = update { UiLayoutPreferences.MINIMALIST }

    suspend fun resetDefaults() = update { UiLayoutPreferences.DEFAULT }

    private suspend fun persist(prefs: UiLayoutPreferences) = withContext(Dispatchers.IO) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(prefs), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }
}
