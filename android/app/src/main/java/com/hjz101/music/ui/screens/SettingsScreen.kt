package com.hjz101.music.ui.screens

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.MusicApplication
import com.hjz101.music.ui.settings.AppearanceCategoryScreen
import com.hjz101.music.ui.settings.AudioCategoryScreen
import com.hjz101.music.ui.settings.HardwareToolsCategoryScreen
import com.hjz101.music.ui.settings.LibraryBackupCategoryScreen
import com.hjz101.music.ui.settings.SettingsCategory
import com.hjz101.music.ui.settings.SettingsNavigationActions
import com.hjz101.music.ui.settings.SettingsOverviewState
import com.hjz101.music.ui.settings.SettingsPlanDHomeHub
import com.hjz101.music.ui.settings.SourcesCategoryScreen
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.CustomThemeConfig
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import java.util.Locale

data class SettingsExtraShortcuts(
    val onOpenFloatingLyrics: () -> Unit = {},
    val onOpenLyricTimelineEditor: () -> Unit = {},
    val onOpenOpenListSmb: () -> Unit = {},
    val onOpenProxyRouting: () -> Unit = {},
    val onOpenRemoteTranscodeSync: () -> Unit = {},
    val onOpenBeatHaptics: () -> Unit = {},
    val onOpenNfcUrlAutomation: () -> Unit = {},
    val onOpenCustomGestures: () -> Unit = {},
    val onOpenDeduplicator: () -> Unit = {},
    val onOpenCarDapExport: () -> Unit = {},
    val onOpenLocalAutoPipeline: () -> Unit = {},
    val onOpenTrackCredits: () -> Unit = {},
    val onOpenPitchAbRepeat: () -> Unit = {},
    val onOpenPlaylistImport: () -> Unit = {}
)

@Composable
fun SettingsScreen(
    app: MusicApplication,
    appearanceMode: AppearanceMode,
    shakeToSkipEnabled: Boolean,
    actions: SettingsNavigationActions,
    extraShortcuts: SettingsExtraShortcuts = SettingsExtraShortcuts(),
    bottomPadding: Dp = 120.dp,
    onCloseSettings: (() -> Unit)? = null
) {
    val colors = LocalXinranColors.current
    var activeCategory by remember { mutableStateOf<SettingsCategory?>(null) }

    val playbackHeader by remember(app) {
        app.playerController.state
            .map { it.currentTrack?.stableKey to it.preferredQuality }
            .distinctUntilChanged()
    }.collectAsState(
        initial = app.playerController.state.value.let { it.currentTrack?.stableKey to it.preferredQuality }
    )
    val currentTrackKey = playbackHeader.first
    val preferredQuality = playbackHeader.second

    val dspConfig by app.xinranAudioProcessor.config.collectAsState()
    val plugins by app.repository.plugins.collectAsState()
    val remoteSources by app.remoteLibraryManager.sources.collectAsState()
    val openListConfigs by app.openListStore.configs.collectAsState()
    val smbShares by app.smbConfigStore.shares.collectAsState()
    val accountSessions by app.accountStore.sessions.collectAsState()
    val customTheme by app.customThemeStore.themeConfig.collectAsState()
    val experience by app.customThemeStore.experience.collectAsState()
    val alarmConfig by app.musicAlarmAndSleepService.alarm.collectAsState()
    val handoffState by app.lanHandoffService.state.collectAsState()
    val webRemoteState by app.lanWebRemoteServer.state.collectAsState()
    val scrobbleState by app.scrobbleService.state.collectAsState()
    val syncRoomState by app.syncRoomService.state.collectAsState()
    val dlnaState by app.dlnaCastService.state.collectAsState()

    var cacheBytes by remember { mutableLongStateOf(0L) }
    LaunchedEffect(currentTrackKey) {
        cacheBytes = withContext(Dispatchers.IO) {
            app.streamCacheManager.currentUsageBytes()
        }
    }
    val storageRatio = remember(cacheBytes) {
        val capBytes = 2L * 1024L * 1024L * 1024L
        (cacheBytes.toFloat() / capBytes.toFloat()).coerceIn(0.04f, 1f)
    }
    val storagePill = remember(cacheBytes) {
        if (cacheBytes <= 0L) {
            "空间健康"
        } else {
            val mb = cacheBytes / (1024.0 * 1024.0)
            if (mb >= 1024.0) String.format(Locale.US, "%.1f GB", mb / 1024.0)
            else String.format(Locale.US, "%.0f MB", mb)
        }
    }

    val eqGains = remember(dspConfig) {
        val raw = dspConfig.bands.map { it.gainDb }
        if (raw.size >= 6) raw.take(6) else listOf(0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    }
    val eqSummaryPill = remember(dspConfig, preferredQuality) {
        val eqTag = if (dspConfig.eqEnabled) "10段 · ${dspConfig.eqPreset.displayName}" else "10段 · 直通"
        "$eqTag · ${preferredQuality.displayName}"
    }

    val multiDeviceBadge = remember(
        handoffState.isRunning,
        webRemoteState.isRunning,
        syncRoomState.isActive,
        dlnaState.activeDevice
    ) {
        when {
            syncRoomState.isActive -> "一起听 #${syncRoomState.roomCode}"
            dlnaState.activeDevice != null -> "DLNA 投屏中"
            handoffState.isRunning && webRemoteState.isRunning -> "接力+遥控运行中"
            handoffState.isRunning -> "局域网接力开启"
            webRemoteState.isRunning -> "网页遥控开启"
            else -> null
        }
    }

    val scrobbleSummaryPill = remember(scrobbleState) {
        when {
            scrobbleState.listenBrainzEnabled && scrobbleState.lastFmEnabled -> "LB + Last.fm"
            scrobbleState.listenBrainzEnabled -> "ListenBrainz 开启"
            scrobbleState.lastFmEnabled -> "Last.fm 开启"
            else -> "未开启"
        }
    }

    val primaryColor = remember(customTheme, colors.accentPrimary) {
        if (customTheme.isEnabled) {
            CustomThemeConfig.parseHexColor(customTheme.primaryHex, colors.accentPrimary)
        } else {
            colors.accentPrimary
        }
    }
    val secondaryColor = remember(customTheme, colors.accentSecondary) {
        if (customTheme.isEnabled) {
            CustomThemeConfig.parseHexColor(customTheme.secondaryHex, colors.accentSecondary)
        } else {
            colors.accentSecondary
        }
    }

    val overviewState = SettingsOverviewState(
        eqGainsDb = eqGains,
        eqActive = dspConfig.eqEnabled,
        eqSummaryPill = eqSummaryPill,
        preferredQuality = preferredQuality,
        allowMultiAppAudio = experience.allowMultiAppAudio,
        cacheWhileListening = experience.cacheWhileListening,
        gaplessPlayback = true,
        enabledPluginCount = plugins.count { it.isEnabled },
        remoteSourceCount = remoteSources.size + openListConfigs.size + smbShares.size,
        loggedInPlatformCount = accountSessions.size,
        appearanceMode = appearanceMode,
        activeThemeName = if (customTheme.isEnabled) customTheme.name else "晴空极光",
        themePrimaryColor = primaryColor,
        themeSecondaryColor = secondaryColor,
        nowPlayingArchitecture = customTheme.layoutArchitecture,
        agslShaderPreset = experience.agslShaderPreset,
        storageUsageRatio = storageRatio,
        storageSummaryPill = storagePill,
        scrobblePill = scrobbleSummaryPill,
        activeAlarmCount = if (alarmConfig.enabled) 1 else 0,
        shakeToSkipEnabled = shakeToSkipEnabled,
        pureOfflineMode = experience.pureOfflineMode,
        multiDeviceBadge = multiDeviceBadge
    )

    val wiredActions = remember(actions) {
        actions.copy(
            onBack = { activeCategory = null },
            onOpenCategory = { cat -> activeCategory = cat }
        )
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // Optional overlay top bar when presented from Tab 3 gear button (only on Home Hub level)
        if (onCloseSettings != null && activeCategory == null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                IconButton(
                    onClick = onCloseSettings,
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                        contentDescription = "返回我的",
                        tint = colors.textPrimary
                    )
                }
                Spacer(Modifier.width(10.dp))
                Text(
                    text = "控制与设置 · Plan D",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary,
                    modifier = Modifier.weight(1f)
                )
                IconButton(
                    onClick = actions.onOpenQuickCommandPalette,
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.Default.Terminal,
                        contentDescription = "快捷指令",
                        tint = colors.accentPrimary,
                        modifier = Modifier.size(18.dp)
                    )
                }
                Spacer(Modifier.width(6.dp))
                IconButton(
                    onClick = onCloseSettings,
                    modifier = Modifier
                        .size(38.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(
                        imageVector = Icons.Default.Close,
                        contentDescription = "关闭设置",
                        tint = colors.textSecondary,
                        modifier = Modifier.size(18.dp)
                    )
                }
            }

            // Quick-access zero-Haze horizontal strip for specialized lab tools
            SettingsExtraToolsStrip(extraShortcuts = extraShortcuts)
        }

        Box(modifier = Modifier.weight(1f)) {
            AnimatedContent(
                targetState = activeCategory,
                transitionSpec = {
                    if (targetState != null) {
                        (slideInHorizontally { it / 4 } + fadeIn()) togetherWith
                            (slideOutHorizontally { -it / 6 } + fadeOut())
                    } else {
                        (slideInHorizontally { -it / 4 } + fadeIn()) togetherWith
                            (slideOutHorizontally { it / 6 } + fadeOut())
                    }
                },
                label = "settings_plan_d_transition"
            ) { category ->
                when (category) {
                    null -> SettingsPlanDHomeHub(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )

                    SettingsCategory.AUDIO -> AudioCategoryScreen(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )

                    SettingsCategory.SOURCES -> SourcesCategoryScreen(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )

                    SettingsCategory.APPEARANCE -> AppearanceCategoryScreen(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )

                    SettingsCategory.LIBRARY_BACKUP -> LibraryBackupCategoryScreen(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )

                    SettingsCategory.HARDWARE_TOOLS -> HardwareToolsCategoryScreen(
                        state = overviewState,
                        actions = wiredActions,
                        bottomPadding = bottomPadding
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsExtraToolsStrip(
    extraShortcuts: SettingsExtraShortcuts
) {
    val colors = LocalXinranColors.current
    val items = remember(extraShortcuts) {
        listOf(
            "桌面悬浮歌词" to extraShortcuts.onOpenFloatingLyrics,
            "歌词时间轴编辑" to extraShortcuts.onOpenLyricTimelineEditor,
            "升降调 / A-B 复读" to extraShortcuts.onOpenPitchAbRepeat,
            "OpenList / SMB2" to extraShortcuts.onOpenOpenListSmb,
            "代理镜像路由" to extraShortcuts.onOpenProxyRouting,
            "远端转码同步" to extraShortcuts.onOpenRemoteTranscodeSync,
            "多平台导歌单" to extraShortcuts.onOpenPlaylistImport,
            "节拍触感引擎" to extraShortcuts.onOpenBeatHaptics,
            "NFC 黑胶 / URL" to extraShortcuts.onOpenNfcUrlAutomation,
            "自定义手势" to extraShortcuts.onOpenCustomGestures,
            "曲库去重" to extraShortcuts.onOpenDeduplicator,
            "车载/DAP 导出" to extraShortcuts.onOpenCarDapExport,
            "自动整理流水线" to extraShortcuts.onOpenLocalAutoPipeline,
            "制作人员与热评" to extraShortcuts.onOpenTrackCredits
        )
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        items.forEach { (label, onClick) ->
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.surfacePill)
                    .border(0.75.dp, colors.borderHairline, CircleShape)
                    .clickable(onClick = onClick)
                    .padding(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Text(
                    text = label,
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = colors.textPrimary
                )
            }
        }
    }
}
