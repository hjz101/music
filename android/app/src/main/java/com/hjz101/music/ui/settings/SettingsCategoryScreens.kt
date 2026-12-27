package com.hjz101.music.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.AirplanemodeActive
import androidx.compose.material.icons.filled.Alarm
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Backup
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.CloudSync
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.DashboardCustomize
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.HighQuality
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Nightlight
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Security
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material.icons.filled.Style
import androidx.compose.material.icons.filled.SurroundSound
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.Transform
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.AppearanceMode
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.NowPlayingArchitecture

/**
 * Unified callback actions object so Wave 2 can wire every Phase 1–4 sheet and tool cleanly
 * into the 5 Plan D Settings Category screens without modifying their layouts.
 */
data class SettingsNavigationActions(
    // Top-level navigation
    val onBack: () -> Unit = {},
    val onOpenQuickCommandPalette: () -> Unit = {},
    val onOpenCategory: (SettingsCategory) -> Unit = {},

    // Category 1: Audio & Acoustic Lab
    val onOpenParametricEq: () -> Unit = {},
    val onCyclePreferredQuality: () -> Unit = {},
    val onToggleMultiAppAudio: (Boolean) -> Unit = {},
    val onToggleCacheWhileListening: (Boolean) -> Unit = {},
    val onToggleGaplessPlayback: (Boolean) -> Unit = {},
    val onOpenLufsScanner: () -> Unit = {},
    val onOpenDeviceAudioProfiles: () -> Unit = {},
    val onOpenPitchAbRepeat: () -> Unit = {},
    val onOpenConvolverSpatial: () -> Unit = {},
    val onOpenSmartDjCrossfade: () -> Unit = {},
    val onOpenDsdHiResLab: () -> Unit = {},
    val onOpenAiStemsMixer: () -> Unit = {},
    val onOpenAudiobookPodcastPro: () -> Unit = {},
    val onOpenLosslessTranscode: () -> Unit = {},
    val onOpenLosslessSpectrogram: () -> Unit = {},
    val onOpenKaraokeSingAlong: () -> Unit = {},
    val onOpenClipExport: () -> Unit = {},

    // Category 2: Sources & Cloud Storage
    val onOpenPlatformAccounts: () -> Unit = {},
    val onOpenPluginSubscriptionHub: () -> Unit = {},
    val onOpenPluginStudio: () -> Unit = {},
    val onImportPluginFile: () -> Unit = {},
    val onImportPluginUrl: () -> Unit = {},
    val onOpenRemoteLibrary: () -> Unit = {},
    val onOpenPodcastRadio: () -> Unit = {},
    val onOpenWiFiTransfer: () -> Unit = {},

    // Category 3: Appearance & Lyrics
    val onAppearanceModeChange: (AppearanceMode) -> Unit = {},
    val onOpenCustomThemeStudio: () -> Unit = {},
    val onOpenNowPlayingArchitecture: () -> Unit = {},
    val onOpenAgslShaderStage: () -> Unit = {},
    val onOpenFontAndLyricStyle: () -> Unit = {},
    val onOpenUiLayoutCustomization: () -> Unit = {},
    val onOpenLyricSourcePicker: () -> Unit = {},
    val onOpenLyricPhonetics: () -> Unit = {},
    val onOpenSpeechToLyrics: () -> Unit = {},
    val onOpenCreativeVisualHub: () -> Unit = {},

    // Category 4: Library & Backup
    val onOpenStorageCleaner: () -> Unit = {},
    val onOpenIncrementalCloudSync: () -> Unit = {},
    val onOpenEncryptedBackup: () -> Unit = {},
    val onOpenLibraryMaintenance: () -> Unit = {},
    val onOpenPlaylistFolders: () -> Unit = {},
    val onOpenSmartPlaylists: () -> Unit = {},
    val onOpenSmartPromptPlaylist: () -> Unit = {},
    val onOpenListeningHeatmap: () -> Unit = {},
    val onOpenWrappedStory: () -> Unit = {},
    val onOpenLocalScraperAndCue: () -> Unit = {},
    val onOpenScrobble: () -> Unit = {},

    // Category 5: Hardware & Lab Tools
    val onOpenSleepTimer: () -> Unit = {},
    val onOpenBedsideVinylClock: () -> Unit = {},
    val onOpenLanHandoff: () -> Unit = {},
    val onOpenWebRemote: () -> Unit = {},
    val onOpenDlnaCast: () -> Unit = {},
    val onOpenSyncRoom: () -> Unit = {},
    val onOpenSongRecognition: () -> Unit = {},
    val onOpenAmbientMixer: () -> Unit = {},
    val onOpenMusicAlarm: () -> Unit = {},
    val onOpenAutoQueueRadio: () -> Unit = {},
    val onToggleShakeToSkip: (Boolean) -> Unit = {},
    val onTogglePureOfflineMode: (Boolean) -> Unit = {}
)

enum class SettingsCategory(val title: String) {
    AUDIO("音频与声学"),
    SOURCES("音源与网盘"),
    APPEARANCE("外观与歌词"),
    LIBRARY_BACKUP("曲库与备份"),
    HARDWARE_TOOLS("硬件与实验室")
}

/**
 * Snapshot of live status badges rendered across Plan D Hero & Category cards.
 */
@Immutable
data class SettingsOverviewState(
    val eqGainsDb: List<Double> = listOf(1.5, 3.0, 0.8, 2.2, 3.4, 1.2),
    val eqActive: Boolean = false,
    val eqSummaryPill: String = "10段 · 直通",
    val preferredQuality: AudioQuality = AudioQuality.FLAC,
    val allowMultiAppAudio: Boolean = false,
    val cacheWhileListening: Boolean = true,
    val gaplessPlayback: Boolean = true,
    val enabledPluginCount: Int = 0,
    val remoteSourceCount: Int = 0,
    val loggedInPlatformCount: Int = 0,
    val appearanceMode: AppearanceMode = AppearanceMode.SYSTEM,
    val activeThemeName: String = "晴空极光",
    val themePrimaryColor: Color = Color(0xFF6366F1),
    val themeSecondaryColor: Color = Color(0xFF28B8A8),
    val nowPlayingArchitecture: NowPlayingArchitecture = NowPlayingArchitecture.APPLE_MUSIC_FLUID,
    val agslShaderPreset: AgslShaderPreset = AgslShaderPreset.FLUID_AURORA,
    val storageUsageRatio: Float = 0.24f,
    val storageSummaryPill: String = "空间健康",
    val scrobblePill: String = "未开启",
    val activeAlarmCount: Int = 0,
    val shakeToSkipEnabled: Boolean = false,
    val pureOfflineMode: Boolean = false,
    val multiDeviceBadge: String? = null
)

private val IndigoTint = Color(0xFF6366F1)
private val LavenderTint = Color(0xFF8B5CF6)
private val MintTint = Color(0xFF10B981)
private val RoseTint = Color(0xFFF43F5E)
private val AmberTint = Color(0xFFF59E0B)
private val SkyTint = Color(0xFF0EA5E9)

/**
 * Top-level Plan D Settings Home Hub displaying the 5 visual Hero Cards + Quick Command Palette bar.
 */
@Composable
fun SettingsPlanDHomeHub(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    val colors = LocalXinranColors.current
    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 12.dp, bottom = bottomPadding),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Column(Modifier.padding(horizontal = 4.dp)) {
                Text(
                    text = "SETTINGS",
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.accentPrimary,
                    fontWeight = FontWeight.Bold
                )
                Text(
                    text = "设置与扩展能力",
                    style = MaterialTheme.typography.headlineMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
            }
        }

        // Quick Command Palette search bar entry
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .planDCardSurface(cornerRadius = 20.dp, tint = colors.accentPrimary)
                    .clickable(onClick = actions.onOpenQuickCommandPalette)
                    .padding(horizontal = 16.dp, vertical = 13.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Default.Search, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(10.dp))
                Text(
                    text = "搜索 30+ 快捷指令（PEQ / SMB / 黑胶 / 离线）",
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.textSecondary,
                    modifier = Modifier.weight(1f)
                )
                SettingsCompactPill(text = "⌘K", tint = colors.accentPrimary, monospacedDigit = true)
            }
        }

        // 1. Audio & Acoustic
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Equalizer,
                tint = IndigoTint,
                title = "音频与声学",
                pillText = state.eqSummaryPill,
                pillActive = state.eqActive,
                onClick = { actions.onOpenCategory(SettingsCategory.AUDIO) }
            ) {
                AudioEQWaveWidget(
                    gainsDb = state.eqGainsDb,
                    isActive = state.eqActive,
                    accentPrimary = IndigoTint,
                    accentSecondary = MintTint
                )
            }
        }

        // 2. Sources & Cloud Storage
        item {
            val onlineTotal = state.enabledPluginCount + state.remoteSourceCount
            SettingsHeroVisualCard(
                icon = Icons.Default.Cloud,
                tint = MintTint,
                title = "音源与网盘",
                pillText = if (onlineTotal > 0) "$onlineTotal 个在线源" else "未配置音源",
                pillActive = onlineTotal > 0,
                onClick = { actions.onOpenCategory(SettingsCategory.SOURCES) }
            ) {
                SourcesPlatformStackWidget(onlineCount = onlineTotal, mintColor = MintTint)
            }
        }

        // 3. Appearance & Lyrics
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Palette,
                tint = LavenderTint,
                title = "外观与歌词",
                pillText = state.activeThemeName,
                pillActive = true,
                onClick = { actions.onOpenCategory(SettingsCategory.APPEARANCE) }
            ) {
                AppearancePaletteSwatchWidget(
                    primary = state.themePrimaryColor,
                    secondary = state.themeSecondaryColor,
                    tertiary = RoseTint
                )
            }
        }

        // 4. Library & Backup
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Storage,
                tint = RoseTint,
                title = "曲库与备份",
                pillText = state.storageSummaryPill,
                pillActive = true,
                onClick = { actions.onOpenCategory(SettingsCategory.LIBRARY_BACKUP) }
            ) {
                LibraryStorageRingWidget(usageRatio = state.storageUsageRatio, roseColor = RoseTint)
            }
        }

        // 5. Hardware & Lab Tools
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Devices,
                tint = SkyTint,
                title = "硬件与实验室",
                pillText = state.multiDeviceBadge ?: "接力 · 遥控 · 助眠",
                pillActive = state.multiDeviceBadge != null,
                onClick = { actions.onOpenCategory(SettingsCategory.HARDWARE_TOOLS) }
            ) {
                HardwarePulseGridWidget(accentPrimary = IndigoTint, accentLavender = LavenderTint)
            }
        }
    }
}

// ==================== Category 1: Audio & Acoustic ====================

@Composable
fun AudioCategoryScreen(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    CategoryScaffold(title = "音频与声学", onBack = actions.onBack, bottomPadding = bottomPadding) {
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Equalizer,
                tint = IndigoTint,
                title = "均衡器与 AutoEQ",
                pillText = state.eqSummaryPill,
                pillActive = state.eqActive,
                onClick = actions.onOpenParametricEq
            ) {
                AudioEQWaveWidget(gainsDb = state.eqGainsDb, isActive = state.eqActive, accentPrimary = IndigoTint, accentSecondary = MintTint)
            }
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.HighQuality,
                        tint = LavenderTint,
                        title = "默认在线音质",
                        pillText = state.preferredQuality.displayName,
                        onClick = actions.onCyclePreferredQuality,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoToggleTile(
                        icon = Icons.Default.SurroundSound,
                        tint = IndigoTint,
                        title = "多应用混音",
                        checked = state.allowMultiAppAudio,
                        onCheckedChange = actions.onToggleMultiAppAudio,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoToggleTile(
                        icon = Icons.Default.Download,
                        tint = MintTint,
                        title = "边听边存",
                        checked = state.cacheWhileListening,
                        onCheckedChange = actions.onToggleCacheWhileListening,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoToggleTile(
                        icon = Icons.Default.GraphicEq,
                        tint = SkyTint,
                        title = "无缝播放",
                        checked = state.gaplessPlayback,
                        onCheckedChange = actions.onToggleGaplessPlayback,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsTagPillStripCard(
                icon = Icons.Default.Tune,
                tint = IndigoTint,
                title = "发烧声学实验室",
                tags = listOf("PEQ", "IR 卷积", "DSD", "4 轨分轨"),
                badgeText = "8 项引擎",
                onClick = actions.onOpenConvolverSpatial
            )
        }

        item {
            SettingsGroupedSection(tint = IndigoTint) {
                SettingsGroupedRow(
                    icon = Icons.Default.GraphicEq,
                    tint = IndigoTint,
                    title = "批量响度扫描（LUFS / ReplayGain）",
                    subtitle = "EBU R128 响度归一化与前级防削波",
                    onClick = actions.onOpenLufsScanner
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Headphones,
                    tint = LavenderTint,
                    title = "外设独立 EQ 配置（蓝牙 / USB DAC）",
                    subtitle = "按耳机与音频输出路由自动切换曲线",
                    onClick = actions.onOpenDeviceAudioProfiles
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Speed,
                    tint = MintTint,
                    title = "智能 DJ 节拍混音与升降调 / A-B 复读",
                    subtitle = "BPM 检测、小节对齐过渡与 ±12 半音移调",
                    onClick = actions.onOpenSmartDjCrossfade
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Album,
                    tint = AmberTint,
                    title = "Hi-Res / DSD64·128 软解检验",
                    subtitle = "纯 Kotlin DSF/DFF 解码与无损格式转码",
                    onClick = actions.onOpenDsdHiResLab
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Layers,
                    tint = RoseTint,
                    title = "4 轨 AI 音轨分离混音台（Stems）",
                    subtitle = "人声 / 鼓组 / 贝斯 / 伴奏实时混音",
                    onClick = actions.onOpenAiStemsMixer
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Podcasts,
                    tint = SkyTint,
                    title = "播客与有声书专业模式",
                    subtitle = "章节跳转、跳过片头片尾与静音压缩",
                    onClick = actions.onOpenAudiobookPodcastPro
                )
                SettingsGroupedRow(
                    icon = Icons.Default.GraphicEq,
                    tint = MintTint,
                    title = "无损频谱验真（FFT Spectrogram）",
                    subtitle = "检测真无损频响截止频率、伪无损升频与声谱热图",
                    onClick = actions.onOpenLosslessSpectrogram
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Mic,
                    tint = RoseTint,
                    title = "K 歌实时耳返与音高跟唱",
                    subtitle = "人声实时混响监听、音高曲线与伴奏跟唱录制",
                    onClick = actions.onOpenKaraokeSingAlong
                )
                SettingsGroupedRow(
                    icon = Icons.Default.ContentCut,
                    tint = AmberTint,
                    title = "高潮片段剪辑与铃声导出",
                    subtitle = "可视化选段、淡入淡出与本地音频/铃声一键导出",
                    onClick = actions.onOpenClipExport
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Transform,
                    tint = LavenderTint,
                    title = "本地无损音频转码",
                    subtitle = "批量转换 FLAC / WAV / M4A",
                    onClick = actions.onOpenLosslessTranscode,
                    showDivider = false
                )
            }
        }
    }
}

// ==================== Category 2: Sources & Cloud Storage ====================

@Composable
fun SourcesCategoryScreen(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    CategoryScaffold(title = "音源与网盘", onBack = actions.onBack, bottomPadding = bottomPadding) {
        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.AccountCircle,
                        tint = RoseTint,
                        title = "音乐平台账号",
                        pillText = if (state.loggedInPlatformCount > 0) "${state.loggedInPlatformCount} 个已登录" else "管理登录",
                        pillActive = state.loggedInPlatformCount > 0,
                        onClick = actions.onOpenPlatformAccounts,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Extension,
                        tint = IndigoTint,
                        title = "插件订阅中心",
                        pillText = "${state.enabledPluginCount} 个启用",
                        pillActive = state.enabledPluginCount > 0,
                        onClick = actions.onOpenPluginSubscriptionHub,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Cloud,
                tint = MintTint,
                title = "网盘与 NAS 远程曲库",
                pillText = if (state.remoteSourceCount > 0) "${state.remoteSourceCount} 个挂载" else "WebDAV / SMB / Subsonic",
                pillActive = state.remoteSourceCount > 0,
                onClick = actions.onOpenRemoteLibrary
            ) {
                SourcesPlatformStackWidget(onlineCount = state.remoteSourceCount, mintColor = MintTint)
            }
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Code,
                        tint = LavenderTint,
                        title = "插件工坊与调试",
                        pillText = "LX / MusicFree",
                        onClick = actions.onOpenPluginStudio,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Wifi,
                        tint = SkyTint,
                        title = "Wi-Fi 传歌",
                        pillText = "局域网直传",
                        onClick = actions.onOpenWiFiTransfer,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsGroupedSection(tint = MintTint) {
                SettingsGroupedRow(
                    icon = Icons.Default.Download,
                    tint = IndigoTint,
                    title = "从本地文件导入 .js 音源插件",
                    subtitle = "支持 LX Music / MusicFree / QT 格式",
                    onClick = actions.onImportPluginFile
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Cloud,
                    tint = MintTint,
                    title = "从 URL 订阅导入插件",
                    subtitle = "输入单个 .js 脚本或 plugins.json 订阅源",
                    onClick = actions.onImportPluginUrl
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Podcasts,
                    tint = AmberTint,
                    title = "播客与网络电台（RSS / 直播流）",
                    subtitle = "订阅播客单集与全球无损网络电台",
                    onClick = actions.onOpenPodcastRadio,
                    showDivider = false
                )
            }
        }
    }
}

// ==================== Category 3: Appearance & Lyrics ====================

@Composable
fun AppearanceCategoryScreen(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    val colors = LocalXinranColors.current
    CategoryScaffold(title = "外观与歌词", onBack = actions.onBack, bottomPadding = bottomPadding) {
        // Top 2-column stage tiles (Architecture + AGSL 120Hz Shader)
        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Style,
                        tint = LavenderTint,
                        title = "播放页形态",
                        pillText = state.nowPlayingArchitecture.displayName,
                        onClick = actions.onOpenNowPlayingArchitecture,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.AutoAwesome,
                        tint = IndigoTint,
                        title = "AGSL 120Hz 舞台",
                        pillText = if (state.agslShaderPreset.isActive) state.agslShaderPreset.displayName else "未开启",
                        pillActive = state.agslShaderPreset.isActive,
                        onClick = actions.onOpenAgslShaderStage,
                        modifier = m
                    )
                }
            )
        }

        // Custom Theme Hero Card
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.Palette,
                tint = state.themePrimaryColor,
                title = "外观与自定义主题",
                pillText = state.activeThemeName,
                onClick = actions.onOpenCustomThemeStudio
            ) {
                AppearancePaletteSwatchWidget(
                    primary = state.themePrimaryColor,
                    secondary = state.themeSecondaryColor,
                    tertiary = RoseTint
                )
            }
        }

        // Light/Dark/System segmented selector card
        item {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .planDCardSurface(cornerRadius = 26.dp, tint = IndigoTint)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Text(
                    text = "日夜外观模式",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    AppearanceMode.entries.forEach { mode ->
                        val selected = state.appearanceMode == mode
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(CircleShape)
                                .background(if (selected) IndigoTint else colors.surfacePill)
                                .border(0.8.dp, if (selected) Color.Transparent else colors.borderHairline, CircleShape)
                                .clickable { actions.onAppearanceModeChange(mode) }
                                .padding(vertical = 10.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                text = mode.label,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = if (selected) Color.White else colors.textPrimary
                            )
                        }
                    }
                }
            }
        }

        // Typography & Lyrics Bento Grid
        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.TextFields,
                        tint = SkyTint,
                        title = "全局字体与歌词色",
                        pillText = "字号 · 描边 · 辉光",
                        onClick = actions.onOpenFontAndLyricStyle,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Translate,
                        tint = MintTint,
                        title = "外语歌词注音",
                        pillText = "日 / 韩 / 粤拼",
                        onClick = actions.onOpenLyricPhonetics,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Lyrics,
                        tint = RoseTint,
                        title = "AI 听音识词",
                        pillText = "自动生成 LRC",
                        onClick = actions.onOpenSpeechToLyrics,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.AutoAwesome,
                        tint = AmberTint,
                        title = "创意视觉工坊",
                        pillText = "宇宙 · 罗盘 · 胶片",
                        onClick = actions.onOpenCreativeVisualHub,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsGroupedSection(tint = LavenderTint) {
                SettingsGroupedRow(
                    icon = Icons.Default.DashboardCustomize,
                    tint = IndigoTint,
                    title = "界面布局与组件定制",
                    subtitle = "启动页、迷你播放器样式、封面圆角与发现页模块开关",
                    onClick = actions.onOpenUiLayoutCustomization
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Lyrics,
                    tint = MintTint,
                    title = "手动切换歌词源（AMLL / 多源）",
                    subtitle = "按歌名微调搜索逐字 / 逐行歌词并一键覆盖",
                    onClick = actions.onOpenLyricSourcePicker,
                    showDivider = false
                )
            }
        }
    }
}

// ==================== Category 4: Library & Backup ====================

@Composable
fun LibraryBackupCategoryScreen(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    CategoryScaffold(title = "曲库与备份", onBack = actions.onBack, bottomPadding = bottomPadding) {
        item {
            SettingsHeroVisualCard(
                icon = Icons.Default.CleaningServices,
                tint = RoseTint,
                title = "存储健康与缓存体检",
                pillText = state.storageSummaryPill,
                onClick = actions.onOpenStorageCleaner
            ) {
                LibraryStorageRingWidget(usageRatio = state.storageUsageRatio, roseColor = RoseTint)
            }
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.CloudSync,
                        tint = IndigoTint,
                        title = "增量云同步",
                        pillText = "多端实时合并",
                        onClick = actions.onOpenIncrementalCloudSync,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Security,
                        tint = MintTint,
                        title = "加密快照备份",
                        pillText = "AES-GCM 256",
                        onClick = actions.onOpenEncryptedBackup,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Folder,
                        tint = AmberTint,
                        title = "歌单文件夹",
                        pillText = "整夹随机播放",
                        onClick = actions.onOpenPlaylistFolders,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.History,
                        tint = LavenderTint,
                        title = "365 天听歌热力图",
                        pillText = "统计与海报",
                        onClick = actions.onOpenListeningHeatmap,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsGroupedSection(tint = RoseTint) {
                SettingsGroupedRow(
                    icon = Icons.Default.AutoAwesome,
                    tint = IndigoTint,
                    title = "智能规则歌单",
                    subtitle = "按年份、流派、播放次数动态筛选曲库",
                    onClick = actions.onOpenSmartPlaylists
                )
                SettingsGroupedRow(
                    icon = Icons.Default.AutoAwesome,
                    tint = LavenderTint,
                    title = "AI 提示词场景歌单生成器",
                    subtitle = "输入自然语言心情或场景，一键策展并保存歌单",
                    onClick = actions.onOpenSmartPromptPlaylist
                )
                SettingsGroupedRow(
                    icon = Icons.Default.LocalFireDepartment,
                    tint = AmberTint,
                    title = "年度音乐故事（Wrapped）",
                    subtitle = "沉浸式听歌年度总结、常听歌手忠诚度与海报分享",
                    onClick = actions.onOpenWrappedStory
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Description,
                    tint = MintTint,
                    title = "CUE 分轨与本地元数据刮削",
                    subtitle = "UTF-8/GB18030 分轨定位与批量封面/歌手刮削",
                    onClick = actions.onOpenLocalScraperAndCue
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Backup,
                    tint = SkyTint,
                    title = "曲库自动整理与重复曲目去重",
                    subtitle = "本地标签修复、封面补全与导入导出",
                    onClick = actions.onOpenLibraryMaintenance
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Radio,
                    tint = RoseTint,
                    title = "听歌记录上报（ListenBrainz / Last.fm）",
                    pillText = state.scrobblePill,
                    onClick = actions.onOpenScrobble,
                    showDivider = false
                )
            }
        }
    }
}

// ==================== Category 5: Hardware & Lab Tools ====================

@Composable
fun HardwareToolsCategoryScreen(
    state: SettingsOverviewState,
    actions: SettingsNavigationActions,
    bottomPadding: Dp = 120.dp
) {
    CategoryScaffold(title = "硬件与实验室", onBack = actions.onBack, bottomPadding = bottomPadding) {
        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Bedtime,
                        tint = LavenderTint,
                        title = "助眠定时关闭",
                        pillText = "渐弱淡出",
                        onClick = actions.onOpenSleepTimer,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Nightlight,
                        tint = AmberTint,
                        title = "床头黑胶钟",
                        pillText = "StandBy",
                        onClick = actions.onOpenBedsideVinylClock,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsTagPillStripCard(
                icon = Icons.Default.Devices,
                tint = IndigoTint,
                title = "多端互联与遥控",
                tags = listOf("Mac 接力", "网页遥控", "一起听"),
                badgeText = state.multiDeviceBadge,
                onClick = actions.onOpenLanHandoff
            )
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.SurroundSound,
                        tint = MintTint,
                        title = "环境白噪音",
                        pillText = "5 层混音",
                        onClick = actions.onOpenAmbientMixer,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoSquareCard(
                        icon = Icons.Default.Alarm,
                        tint = AmberTint,
                        title = "渐强音乐闹钟",
                        pillText = if (state.activeAlarmCount > 0) "${state.activeAlarmCount} 个已开" else "渐强唤醒",
                        pillActive = state.activeAlarmCount > 0,
                        onClick = actions.onOpenMusicAlarm,
                        modifier = m
                    )
                }
            )
        }

        item {
            SettingsBentoRow(
                left = { m ->
                    SettingsBentoToggleTile(
                        icon = Icons.Default.TouchApp,
                        tint = RoseTint,
                        title = "摇一摇切歌",
                        checked = state.shakeToSkipEnabled,
                        onCheckedChange = actions.onToggleShakeToSkip,
                        modifier = m
                    )
                },
                right = { m ->
                    SettingsBentoToggleTile(
                        icon = Icons.Default.AirplanemodeActive,
                        tint = MintTint,
                        title = "纯离线模式",
                        checked = state.pureOfflineMode,
                        onCheckedChange = actions.onTogglePureOfflineMode,
                        modifier = m
                    )
                }
            )
        }

        item {
            CollapsibleSettingsDrawer(
                icon = Icons.Default.Devices,
                tint = SkyTint,
                title = "多端快捷入口、投屏与识曲",
                pillText = "6 项"
            ) {
                SettingsGroupedRow(
                    icon = Icons.Default.Cast,
                    tint = AmberTint,
                    title = "DLNA / UPnP 局域网投屏",
                    subtitle = "SSDP 发现智能音箱/电视并投送无损音频流与遥控",
                    onClick = actions.onOpenDlnaCast
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Mic,
                    tint = RoseTint,
                    title = "听歌识曲（麦克风 / 离线声纹）",
                    subtitle = "本地声纹指纹库与 AudD 云端听歌识曲",
                    onClick = actions.onOpenSongRecognition
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Devices,
                    tint = IndigoTint,
                    title = "Mac / 局域网设备接力（Handoff）",
                    subtitle = "mDNS 发现同局域网设备并一键接续播放",
                    onClick = actions.onOpenLanHandoff
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Wifi,
                    tint = SkyTint,
                    title = "局域网网页遥控器",
                    subtitle = "电脑或平板浏览器零安装远程控制播放",
                    onClick = actions.onOpenWebRemote
                )
                SettingsGroupedRow(
                    icon = Icons.Default.Radio,
                    tint = RoseTint,
                    title = "多人一起听同步房间",
                    subtitle = "实时同步播放进度与弹幕切歌",
                    onClick = actions.onOpenSyncRoom
                )
                SettingsGroupedRow(
                    icon = Icons.Default.AutoAwesome,
                    tint = MintTint,
                    title = "相似曲风无限续播电台",
                    subtitle = "队列播放完毕后自动漫游相似歌曲",
                    onClick = actions.onOpenAutoQueueRadio,
                    showDivider = false
                )
            }
        }
    }
}

@Composable
private fun CategoryScaffold(
    title: String,
    onBack: () -> Unit,
    bottomPadding: Dp,
    content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit
) {
    val colors = LocalXinranColors.current
    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(
                onClick = onBack,
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .background(colors.surfacePill)
                    .border(0.8.dp, colors.borderHairline, CircleShape)
            ) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = colors.textPrimary)
            }
            Spacer(Modifier.width(12.dp))
            Text(
                text = title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
        }
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 6.dp, bottom = bottomPadding),
            verticalArrangement = Arrangement.spacedBy(15.dp),
            content = content
        )
    }
}
