package com.hjz101.music.ui.screens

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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Router
import androidx.compose.material.icons.filled.RssFeed
import androidx.compose.material.icons.filled.SettingsEthernet
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.hjz101.music.account.OfficialPlatform
import com.hjz101.music.account.PlatformAccountSession
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.model.InstalledPlugin
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.ui.components.LiquidGlassCard
import com.hjz101.music.ui.theme.LocalXinranColors
import java.io.File

private data class PlatformHubTile(
    val code: String,
    val title: String,
    val subtitle: String,
    val startColor: Color,
    val endColor: Color
)

private val PlatformTiles = listOf(
    PlatformHubTile("tx", "QQ 音乐", "流行热歌 · 品质榜单", Color(0xFF34D399), Color(0xFF10B981)),
    PlatformHubTile("wy", "网易云音乐", "独立原创 · 私人雷达", Color(0xFFFB7185), Color(0xFFE11D48)),
    PlatformHubTile("kg", "酷狗音乐", "飙升新歌 · 全民热播", Color(0xFF60A5FA), Color(0xFF2563EB)),
    PlatformHubTile("kw", "酷我音乐", "无损金曲 · 车载精选", Color(0xFFFBBF24), Color(0xFFD97706)),
    PlatformHubTile("mg", "咪咕音乐", "母带现场 · 经典曲库", Color(0xFFF472B6), Color(0xFFDB2777)),
    PlatformHubTile("qs", "汽水音乐", "氛围电台 · 抖韵热歌", Color(0xFF2DD4BF), Color(0xFF0D9488))
)

@Composable
fun SourcesHubScreen(
    plugins: List<InstalledPlugin>,
    accountSessions: Map<String, PlatformAccountSession>,
    remoteServerCount: Int,
    openListSmbCount: Int,
    pluginConfigDir: File,
    catalogService: CatalogService,
    favoriteKeys: Set<String>,
    currentTrackKey: String?,
    bottomPadding: Dp,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onToggleFavorite: (Track) -> Unit,
    onOpenPlatformAccounts: () -> Unit,
    onOpenPlaylistImport: () -> Unit,
    onPickJsPluginFile: () -> Unit,
    onImportPluginUrl: (String) -> Unit,
    onDeletePlugin: (String) -> Unit,
    onOpenPluginStudio: () -> Unit,
    onOpenRemoteLibrary: () -> Unit,
    onOpenOpenListSmb: () -> Unit,
    onOpenProxyRouting: () -> Unit,
    onOpenRemoteTranscodeSync: () -> Unit,
    onOpenWiFiTransfer: () -> Unit,
    onOpenCommandPalette: () -> Unit,
    onNotify: (String) -> Unit,
    subscriptionCount: Int = 0,
    onOpenPluginSubscriptionHub: () -> Unit = {}
) {
    val colors = LocalXinranColors.current
    var activeTile by remember { mutableStateOf<PlatformHubTile?>(null) }
    var showUrlImportDialog by remember { mutableStateOf(false) }
    var urlInput by remember { mutableStateOf("") }
    var editingPlugin by remember { mutableStateOf<InstalledPlugin?>(null) }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding(),
        contentPadding = PaddingValues(
            start = 16.dp,
            end = 16.dp,
            top = 12.dp,
            bottom = bottomPadding
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Header
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "SOURCES HUB",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.accentPrimary,
                        fontWeight = FontWeight.Bold
                    )
                    Text(
                        text = "音源",
                        style = MaterialTheme.typography.headlineMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                }
                IconButton(
                    onClick = onOpenCommandPalette,
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, CircleShape)
                ) {
                    Icon(Icons.Default.Terminal, contentDescription = "快捷指令", tint = colors.accentPrimary)
                }
            }
        }

        // 1. Official 6-Platform Accounts Hub + Multi-Platform Playlist Importer
        item {
            LiquidGlassCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 22.dp,
                strong = false
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onOpenPlatformAccounts),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(
                            modifier = Modifier
                                .size(40.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(Color(0xFFF43F5E).copy(alpha = if (colors.isDark) 0.24f else 0.14f)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(Icons.Default.AccountCircle, contentDescription = null, tint = Color(0xFFF43F5E))
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "6 大官方音乐平台账号",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = if (accountSessions.isNotEmpty()) {
                                    "已登录 ${accountSessions.size}/6 个平台 · 优先官方直链播放"
                                } else {
                                    "支持酷狗 / QQ / 网易云 / 酷我 / 咪咕 / 汽水扫码或 Web 登录"
                                },
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                        Text(
                            text = "管理 >",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.accentPrimary
                        )
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        OfficialPlatform.entries.forEach { plat ->
                            val logged = accountSessions.containsKey(plat.code)
                            Box(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(CircleShape)
                                    .background(
                                        if (logged) Color(0xFF10B981).copy(alpha = if (colors.isDark) 0.25f else 0.16f)
                                        else colors.surfacePill
                                    )
                                    .border(
                                        0.75.dp,
                                        if (logged) Color(0xFF10B981).copy(alpha = 0.45f) else colors.borderHairline,
                                        CircleShape
                                    )
                                    .clickable(onClick = onOpenPlatformAccounts)
                                    .padding(vertical = 5.dp),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    text = plat.shortMark,
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = if (logged) Color(0xFF10B981) else colors.textSecondary
                                )
                            }
                        }
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.accentPrimary.copy(alpha = if (colors.isDark) 0.18f else 0.10f))
                            .clickable(onClick = onOpenPlaylistImport)
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.PlaylistAdd,
                            contentDescription = null,
                            tint = colors.accentPrimary,
                            modifier = Modifier.size(18.dp)
                        )
                        Text(
                            text = "多平台链接 / 账号歌单导入",
                            style = MaterialTheme.typography.labelLarge,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.accentPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        Text(
                            text = "立即导入",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.accentPrimary
                        )
                    }
                }
            }
        }

        // 2. Plugin Studio JS IDE Launch Card
        item {
            val shape = RoundedCornerShape(22.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(Brush.horizontalGradient(listOf(Color(0xFF6366F1), Color(0xFF8B5CF6))))
                    .border(1.dp, Color.White.copy(alpha = 0.30f), shape)
                    .clickable(onClick = onOpenPluginStudio)
                    .padding(16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Box(
                    modifier = Modifier
                        .size(42.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(Color.White.copy(alpha = 0.22f)),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Default.Code, contentDescription = null, tint = Color.White)
                }
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "Plugin Studio · JS 音源工坊 IDE",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = Color.White
                    )
                    Text(
                        text = "内置模板、在线沙盒验证与一键安装（LX / MusicFree / QT）",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color.White.copy(alpha = 0.88f)
                    )
                }
            }
        }

        // 3. Remote Servers (WebDAV / Subsonic / Jellyfin / Emby + OpenList & SMB2) + Network Proxy & Transcode
        item {
            Text(
                text = "私有云盘 · NAS 与网络路由",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textSecondary
            )
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                SourcesActionTile(
                    title = "WebDAV / Subsonic",
                    subtitle = if (remoteServerCount > 0) "已挂载 $remoteServerCount 台" else "Jellyfin / Emby",
                    icon = Icons.Default.Cloud,
                    tint = Color(0xFF10B981),
                    onClick = onOpenRemoteLibrary,
                    modifier = Modifier.weight(1f)
                )
                SourcesActionTile(
                    title = "OpenList & SMB2",
                    subtitle = if (openListSmbCount > 0) "已配置 $openListSmbCount 项" else "局域网 NAS 直连",
                    icon = Icons.Default.Dns,
                    tint = Color(0xFF0EA5E9),
                    onClick = onOpenOpenListSmb,
                    modifier = Modifier.weight(1f)
                )
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                SourcesActionTile(
                    title = "代理与镜像路由",
                    subtitle = "按音源分流 / 加速",
                    icon = Icons.Default.Router,
                    tint = Color(0xFF8B5CF6),
                    onClick = onOpenProxyRouting,
                    modifier = Modifier.weight(1f)
                )
                SourcesActionTile(
                    title = "蜂窝转码与同步队列",
                    subtitle = "省流转码 / 离线队列",
                    icon = Icons.Default.SettingsEthernet,
                    tint = Color(0xFFF59E0B),
                    onClick = onOpenRemoteTranscodeSync,
                    modifier = Modifier.weight(1f)
                )
            }
        }

        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfacePill)
                    .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                    .clickable(onClick = onOpenWiFiTransfer)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Icon(Icons.Default.Wifi, contentDescription = null, tint = Color(0xFF0EA5E9))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "局域网 Wi-Fi 传歌",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = "电脑浏览器直接拖拽上传无损音频到本地曲库",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary
                    )
                }
                Text("打开", style = MaterialTheme.typography.labelMedium, color = colors.accentPrimary, fontWeight = FontWeight.Bold)
            }
        }

        // 4. Installed JS Plugins + Plugin Subscription Hub Section
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(colors.surfacePill)
                    .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                    .clickable(onClick = onOpenPluginSubscriptionHub)
                    .padding(14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Icon(Icons.Default.RssFeed, contentDescription = null, tint = Color(0xFF6366F1))
                Column(Modifier.weight(1f)) {
                    Text(
                        text = "插件订阅中心（Subscription Hub）",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary
                    )
                    Text(
                        text = if (subscriptionCount > 0) {
                            "已管理 $subscriptionCount 个远程订阅源 · 支持一键全部刷新"
                        } else {
                            "统一管理多个 JS 音源订阅链接，自动校验更新"
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textSecondary
                    )
                }
                Text("管理", style = MaterialTheme.typography.labelMedium, color = colors.accentPrimary, fontWeight = FontWeight.Bold)
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text(
                    text = "已安装 JS 音源插件（${plugins.size}）",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.Bold,
                    color = colors.textSecondary,
                    modifier = Modifier.weight(1f)
                )
                OutlinedButton(
                    onClick = onPickJsPluginFile,
                    shape = CircleShape,
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                ) {
                    Icon(Icons.Default.Download, contentDescription = null, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("本地文件", style = MaterialTheme.typography.labelSmall)
                }
                Button(
                    onClick = { showUrlImportDialog = true },
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = colors.accentInk,
                        contentColor = colors.accentInkForeground
                    ),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)
                ) {
                    Icon(Icons.Default.Link, contentDescription = null, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("URL 订阅", style = MaterialTheme.typography.labelSmall)
                }
            }
        }

        if (plugins.isEmpty()) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .clickable { showUrlImportDialog = true }
                        .padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Icon(Icons.Default.Extension, contentDescription = null, tint = colors.accentPrimary)
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "尚未导入第三方 JS 音源插件",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "支持导入 .js 单插件或 plugins.json 订阅，兼容 LX / MusicFree / QT",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                }
            }
        } else {
            items(plugins, key = { "plug:${it.id}" }) { plugin ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.surfacePill)
                        .border(0.75.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            Text(
                                text = plugin.name,
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = plugin.protocol.name,
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.accentPrimary,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.accentPrimary.copy(alpha = if (colors.isDark) 0.22f else 0.12f))
                                    .padding(horizontal = 7.dp, vertical = 2.dp)
                            )
                        }
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = buildString {
                                append(if (plugin.isEnabled) "已启用" else "已停用")
                                if (plugin.supportedPlatforms.isNotEmpty()) {
                                    append(" · 平台: ")
                                    append(plugin.supportedPlatforms.joinToString("/"))
                                }
                                if (!plugin.version.isNullOrBlank()) {
                                    append(" · v${plugin.version}")
                                }
                            },
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    IconButton(onClick = { editingPlugin = plugin }) {
                        Icon(Icons.Default.Tune, contentDescription = "配置插件", tint = colors.textSecondary)
                    }
                    IconButton(onClick = { onDeletePlugin(plugin.id) }) {
                        Icon(Icons.Default.Delete, contentDescription = "删除插件", tint = Color(0xFFEF4444))
                    }
                }
            }
        }

        // 5. 6-Platform Catalog Portals (2-column grid rows)
        item {
            Text(
                text = "平台曲库直达入口",
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.Bold,
                color = colors.textSecondary
            )
        }

        items(PlatformTiles.chunked(2), key = { row -> row.joinToString("-") { it.code } }) { rowTiles ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                rowTiles.forEach { tile ->
                    val matchedPlugins = plugins.count { plugin ->
                        plugin.supportedPlatforms.any { PlatformCode.normalize(it) == tile.code }
                    }
                    val isLoggedIn = accountSessions.containsKey(tile.code)
                    val shape = RoundedCornerShape(22.dp)
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(118.dp)
                            .clip(shape)
                            .background(Brush.linearGradient(listOf(tile.startColor, tile.endColor)))
                            .border(1.dp, Color.White.copy(alpha = 0.35f), shape)
                            .clickable { activeTile = tile }
                            .padding(14.dp)
                    ) {
                        Column(
                            modifier = Modifier.fillMaxSize(),
                            verticalArrangement = Arrangement.SpaceBetween
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    text = tile.code.uppercase(),
                                    style = MaterialTheme.typography.labelSmall,
                                    fontWeight = FontWeight.ExtraBold,
                                    color = Color.White.copy(alpha = 0.85f)
                                )
                                Box(
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(Color.White.copy(alpha = 0.22f))
                                        .padding(horizontal = 8.dp, vertical = 2.dp)
                                ) {
                                    Text(
                                        text = when {
                                            isLoggedIn -> "账号已登"
                                            matchedPlugins > 0 -> "$matchedPlugins 插件"
                                            else -> "官方曲库"
                                        },
                                        style = MaterialTheme.typography.labelSmall,
                                        color = Color.White
                                    )
                                }
                            }
                            Column {
                                Text(
                                    text = tile.title,
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.Bold,
                                    color = Color.White
                                )
                                Text(
                                    text = tile.subtitle,
                                    style = MaterialTheme.typography.labelSmall,
                                    color = Color.White.copy(alpha = 0.88f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    activeTile?.let { tile ->
        PlatformPortalDialog(
            platformCode = tile.code,
            platformTitle = tile.title,
            accentStart = tile.startColor,
            accentEnd = tile.endColor,
            catalogService = catalogService,
            favoriteKeys = favoriteKeys,
            currentTrackKey = currentTrackKey,
            onPlayTracks = onPlayTracks,
            onToggleFavorite = onToggleFavorite,
            onDismiss = { activeTile = null }
        )
    }

    if (showUrlImportDialog) {
        AlertDialog(
            onDismissRequest = { showUrlImportDialog = false },
            title = { Text("从 URL 或订阅导入插件") },
            text = {
                OutlinedTextField(
                    value = urlInput,
                    onValueChange = { urlInput = it },
                    singleLine = true,
                    placeholder = { Text("https://.../plugin.js 或 plugins.json") }
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val cleaned = urlInput.trim()
                        if (cleaned.isNotEmpty()) {
                            onImportPluginUrl(cleaned)
                        }
                        urlInput = ""
                        showUrlImportDialog = false
                    }
                ) { Text("导入") }
            },
            dismissButton = {
                TextButton(onClick = { showUrlImportDialog = false }) { Text("取消") }
            }
        )
    }

    editingPlugin?.let { plugin ->
        PluginConfigDialog(
            plugin = plugin,
            configDir = pluginConfigDir,
            onSaved = { msg -> onNotify(msg) },
            onDismiss = { editingPlugin = null }
        )
    }
}

@Composable
private fun SourcesActionTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    tint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = LocalXinranColors.current
    val shape = RoundedCornerShape(20.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.surfacePill)
            .border(0.75.dp, tint.copy(alpha = 0.28f), shape)
            .clickable(onClick = onClick)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(tint.copy(alpha = if (colors.isDark) 0.24f else 0.14f)),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        }
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Bold,
            color = colors.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Text(
            text = subtitle,
            style = MaterialTheme.typography.labelSmall,
            color = colors.textSecondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}
