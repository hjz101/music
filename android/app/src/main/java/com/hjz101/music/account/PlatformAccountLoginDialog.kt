package com.hjz101.music.account

import android.annotation.SuppressLint
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Login
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.Key
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch
import java.net.URI

/**
 * Validates that a WebView navigation URL stays on HTTPS and within expected platform / OAuth login domains.
 */
fun isAllowedPlatformLoginUrl(url: String?, platform: OfficialPlatform): Boolean {
    val raw = url?.trim().orEmpty()
    if (raw.isEmpty()) return false
    val uri = runCatching { URI(raw) }.getOrNull() ?: return false
    if (!uri.scheme.equals("https", ignoreCase = true)) return false
    val host = uri.host?.lowercase()?.trimEnd('.')?.takeIf { it.isNotEmpty() } ?: return false
    val allowedDomains = buildList {
        addAll(platform.cookieDomains)
        when (platform) {
            OfficialPlatform.WY -> addAll(listOf("126.com", "126.net", "netease.com"))
            OfficialPlatform.TX -> addAll(listOf("weixin.qq.com", "open.weixin.qq.com", "graph.qq.com", "ptlogin2.qq.com", "gtimg.cn"))
            OfficialPlatform.KG -> addAll(listOf("kugou.com"))
            OfficialPlatform.KW -> addAll(listOf("kuwo.cn"))
            OfficialPlatform.MG -> addAll(listOf("migu.cn", "cmpassport.com"))
            OfficialPlatform.QS -> addAll(listOf("qishui.com", "douyin.com", "bytedance.com", "snssdk.com"))
        }
    }
    return allowedDomains.any { domain ->
        val d = domain.lowercase().trimEnd('.')
        host == d || host.endsWith(".$d")
    }
}

/**
 * 6-platform official account management hub UI with avatar preview, VIP badge,
 * WebView login, manual cookie paste, logout, and one-tap playlist import sheet.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlatformAccountHubSheet(
    accountStore: PlatformAccountStore,
    accountService: OfficialAccountService,
    playlistImporter: PlatformPlaylistImporter,
    onImportCompleted: (ImportedPlaylistResult) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    val sessions by accountStore.sessions.collectAsState()
    val preferOfficial by accountStore.preferOfficialPlayback.collectAsState()
    val syncLikes by accountStore.syncLikesBack.collectAsState()
    val keystoreError by accountStore.keystoreLoadError.collectAsState()

    var webLoginPlatform by remember { mutableStateOf<OfficialPlatform?>(null) }
    var manualCookiePlatform by remember { mutableStateOf<OfficialPlatform?>(null) }
    var manualCookieDraft by remember { mutableStateOf("") }
    var showPlaylistImporter by remember { mutableStateOf(false) }
    var accountPlaylistsTarget by remember { mutableStateOf<Pair<OfficialPlatform, PlatformAccountSession>?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }
    var isVerifying by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text(
                    text = "平台账号与官方播放",
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    TextButton(onClick = { showPlaylistImporter = true }) {
                        Icon(Icons.AutoMirrored.Filled.PlaylistAdd, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("导入歌单")
                    }
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
            }

            val displayStatus = statusMessage ?: keystoreError
            if (displayStatus != null) {
                Surface(
                    color = if (keystoreError != null && statusMessage == null) {
                        colors.accentPrimary.copy(alpha = 0.16f)
                    } else {
                        colors.accentSecondary.copy(alpha = 0.14f)
                    },
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 6.dp)
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(
                            Icons.Default.CheckCircle,
                            contentDescription = null,
                            tint = colors.accentSecondary,
                            modifier = Modifier.size(16.dp)
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = displayStatus,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textPrimary,
                            modifier = Modifier.weight(1f)
                        )
                        if (statusMessage != null) {
                            IconButton(onClick = { statusMessage = null }, modifier = Modifier.size(24.dp)) {
                                Icon(Icons.Default.Close, contentDescription = null, modifier = Modifier.size(14.dp))
                            }
                        }
                    }
                }
            }

            if (isVerifying) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(8.dp))
                    Text("正在校验官方登录凭证…", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                }
            }

            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item {
                    Surface(
                        color = colors.surfaceGlass,
                        shape = RoundedCornerShape(18.dp),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Column(modifier = Modifier.padding(14.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        "优先使用已登录官方接口播放",
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        "网易云 / QQ 登录后直连官方接口；受限曲目自动回退插件",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = preferOfficial,
                                    onCheckedChange = { scope.launch { accountStore.setPreferOfficialPlayback(it) } }
                                )
                            }
                            HorizontalDivider(modifier = Modifier.padding(vertical = 10.dp), color = colors.borderHairline)
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        "红心收藏同步回官方账号（网易云）",
                                        style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        "收藏或取消收藏网易云曲目时自动同步到云端账号",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = syncLikes,
                                    onCheckedChange = { scope.launch { accountStore.setSyncLikesBack(it) } }
                                )
                            }
                        }
                    }
                }

                items(OfficialPlatform.allSupported, key = { it.code }) { platform ->
                    val session = sessions[platform.code]
                    PlatformAccountCard(
                        platform = platform,
                        session = session,
                        onWebLogin = { webLoginPlatform = platform },
                        onPasteCookie = {
                            manualCookieDraft = ""
                            manualCookiePlatform = platform
                        },
                        onSyncPlaylists = {
                            if (session != null) {
                                accountPlaylistsTarget = platform to session
                            }
                        },
                        onLogout = {
                            scope.launch {
                                accountStore.logout(platform.code)
                                statusMessage = "已退出 ${platform.displayName} 账号"
                            }
                        }
                    )
                }

                item {
                    Text(
                        text = "安全说明：登录 Cookie 仅使用 AES-256-GCM 加密保存在本机应用私有目录（Android Keystore 托管密钥），不上传任何第三方服务器，也不会随备份文件导出。",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.textTertiary,
                        modifier = Modifier.padding(horizontal = 4.dp, vertical = 12.dp)
                    )
                }
            }
        }
    }

    webLoginPlatform?.let { platform ->
        PlatformWebLoginDialog(
            platform = platform,
            onCookieCaptured = { cookie ->
                webLoginPlatform = null
                scope.launch {
                    isVerifying = true
                    runCatching {
                        val verified = accountService.verifySession(platform.code, cookie)
                        accountStore.saveAccount(verified, cookie)
                        statusMessage = "已登录 ${platform.displayName}：${verified.nickname}"
                    }.onFailure { err ->
                        statusMessage = "保存登录状态失败：${err.message}"
                    }
                    isVerifying = false
                }
            },
            onDismiss = { webLoginPlatform = null }
        )
    }

    manualCookiePlatform?.let { platform ->
        AlertDialog(
            onDismissRequest = { manualCookiePlatform = null },
            title = { Text("粘贴 ${platform.displayName} Cookie") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "Cookie 仅保存在本机 AES-GCM 加密存储中，用于官方歌单同步与直连播放。",
                        style = MaterialTheme.typography.bodySmall
                    )
                    OutlinedTextField(
                        value = manualCookieDraft,
                        onValueChange = { manualCookieDraft = it },
                        label = { Text("完整 Cookie 字符串") },
                        singleLine = false,
                        maxLines = 4,
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            },
            confirmButton = {
                Button(
                    enabled = manualCookieDraft.isNotBlank(),
                    onClick = {
                        val raw = manualCookieDraft
                        manualCookiePlatform = null
                        scope.launch {
                            isVerifying = true
                            runCatching {
                                val verified = accountService.verifySession(platform.code, raw)
                                accountStore.saveAccount(verified, raw)
                                statusMessage = "已保存并验证 ${platform.displayName}：${verified.nickname}"
                            }.onFailure { err ->
                                statusMessage = "验证失败：${err.message}"
                            }
                            isVerifying = false
                        }
                    }
                ) { Text("保存验证") }
            },
            dismissButton = {
                TextButton(onClick = { manualCookiePlatform = null }) { Text("取消") }
            }
        )
    }

    accountPlaylistsTarget?.let { (platform, session) ->
        AccountPlaylistsImportDialog(
            platform = platform,
            session = session,
            importer = playlistImporter,
            onImported = { imported ->
                accountPlaylistsTarget = null
                statusMessage = "已导入「${imported.title}」（${imported.tracks.size} 首）"
                onImportCompleted(imported)
            },
            onDismiss = { accountPlaylistsTarget = null }
        )
    }

    if (showPlaylistImporter) {
        PlaylistImportSheet(
            importer = playlistImporter,
            onImported = { imported ->
                showPlaylistImporter = false
                statusMessage = "已导入「${imported.title}」（${imported.tracks.size} 首）"
                onImportCompleted(imported)
            },
            onDismiss = { showPlaylistImporter = false }
        )
    }
}

@Composable
private fun PlatformAccountCard(
    platform: OfficialPlatform,
    session: PlatformAccountSession?,
    onWebLogin: () -> Unit,
    onPasteCookie: () -> Unit,
    onSyncPlaylists: () -> Unit,
    onLogout: () -> Unit
) {
    val colors = LocalXinranColors.current
    val badgeGradient = remember(platform) {
        when (platform) {
            OfficialPlatform.WY -> listOf(Color(0xFFE53935), Color(0xFFFF7043))
            OfficialPlatform.TX -> listOf(Color(0xFF1DB954), Color(0xFF26A69A))
            OfficialPlatform.KG -> listOf(Color(0xFF1E88E5), Color(0xFF42A5F5))
            OfficialPlatform.KW -> listOf(Color(0xFFFFB300), Color(0xFFFF7043))
            OfficialPlatform.MG -> listOf(Color(0xFFEC407A), Color(0xFFAB47BC))
            OfficialPlatform.QS -> listOf(Color(0xFF00ACC1), Color(0xFF26C6DA))
        }
    }

    Surface(
        color = colors.surfaceGlass,
        shape = RoundedCornerShape(18.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier
                        .size(44.dp)
                        .clip(CircleShape)
                        .background(Brush.linearGradient(badgeGradient)),
                    contentAlignment = Alignment.Center
                ) {
                    if (!session?.avatarUrl.isNullOrBlank()) {
                        AsyncImage(
                            model = session.avatarUrl,
                            contentDescription = session.nickname,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize()
                        )
                    } else {
                        Text(
                            text = platform.shortMark,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Black,
                            color = Color.White
                        )
                    }
                }
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = platform.displayName,
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        if (session != null) {
                            Surface(
                                color = colors.accentSecondary.copy(alpha = 0.16f),
                                shape = RoundedCornerShape(8.dp)
                            ) {
                                Text(
                                    text = if (session.isVipHint) "已登录 · VIP" else "已登录",
                                    style = MaterialTheme.typography.labelSmall,
                                    color = colors.accentSecondary,
                                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                                )
                            }
                        }
                    }
                    Text(
                        text = session?.nickname ?: if (platform.supportsDirectApi) "支持官方歌单同步与直连播放" else "支持 Cookie 绑定与分享歌单解析",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (session == null) {
                    Button(onClick = onWebLogin, modifier = Modifier.weight(1f)) {
                        Icon(Icons.AutoMirrored.Filled.Login, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("网页登录")
                    }
                    OutlinedButton(onClick = onPasteCookie) {
                        Icon(Icons.Default.Key, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("Cookie")
                    }
                } else {
                    if (platform.supportsDirectApi) {
                        Button(onClick = onSyncPlaylists, modifier = Modifier.weight(1f)) {
                            Icon(Icons.Default.CloudDownload, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("导入账号歌单")
                        }
                    }
                    OutlinedButton(onClick = onWebLogin) {
                        Text("刷新")
                    }
                    OutlinedButton(onClick = onLogout) {
                        Icon(Icons.AutoMirrored.Filled.Logout, contentDescription = null, modifier = Modifier.size(16.dp))
                    }
                }
            }
        }
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
fun PlatformWebLoginDialog(
    platform: OfficialPlatform,
    onCookieCaptured: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val options = remember(platform) { OfficialAccountService.loginOptions(platform.code) }
    var selectedUrl by remember(platform) {
        mutableStateOf(options.firstOrNull()?.url ?: platform.primaryLoginUrl)
    }
    var capturedHint by remember { mutableStateOf("完成网页登录后，点击右上角「完成提取」") }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = colors.backgroundBase
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "${platform.displayName} 登录",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = capturedHint,
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Button(
                        onClick = {
                            val cm = CookieManager.getInstance()
                            val combined = platform.cookieDomains
                                .mapNotNull { domain -> cm.getCookie("https://$domain") }
                                .joinToString("; ")
                                .trim()
                            if (combined.isNotEmpty()) {
                                onCookieCaptured(combined)
                            } else {
                                capturedHint = "暂未读取到登录 Cookie，请先完成登录"
                            }
                        }
                    ) {
                        Text("完成提取")
                    }
                }

                if (options.size > 1) {
                    LazyRow(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(options) { opt ->
                            FilterChip(
                                selected = selectedUrl == opt.url,
                                onClick = { selectedUrl = opt.url },
                                label = { Text(opt.title) }
                            )
                        }
                    }
                }

                AndroidView(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                    factory = { ctx ->
                        WebView(ctx).apply {
                            CookieManager.getInstance().setAcceptCookie(true)
                            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            settings.allowFileAccess = false
                            settings.allowContentAccess = false
                            webViewClient = object : WebViewClient() {
                                override fun shouldOverrideUrlLoading(
                                    view: WebView?,
                                    request: WebResourceRequest?
                                ): Boolean {
                                    return !isAllowedPlatformLoginUrl(request?.url?.toString(), platform)
                                }

                                override fun onPageFinished(view: WebView?, url: String?) {
                                    super.onPageFinished(view, url)
                                    val cm = CookieManager.getInstance()
                                    val combined = platform.cookieDomains
                                        .mapNotNull { domain -> cm.getCookie("https://$domain") }
                                        .joinToString("; ")
                                    if (PlatformCookieVault.hasAuthenticatedCookie(combined, platform.code)) {
                                        capturedHint = "已检测到有效登录态，可点击「完成提取」"
                                    }
                                }
                            }
                            tag = selectedUrl
                            loadUrl(selectedUrl)
                        }
                    },
                    update = { webView ->
                        if (webView.tag != selectedUrl) {
                            webView.tag = selectedUrl
                            webView.loadUrl(selectedUrl)
                        }
                    },
                    onRelease = { webView ->
                        webView.stopLoading()
                        webView.destroy()
                    }
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlaylistImportSheet(
    importer: PlatformPlaylistImporter,
    onImported: (ImportedPlaylistResult) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()
    var inputText by remember { mutableStateOf("") }
    var selectedPlatform by remember { mutableStateOf<String?>(null) }
    var isImporting by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        containerColor = colors.backgroundBase
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(
                text = "跨平台歌单导入",
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Bold,
                color = colors.textPrimary
            )
            Text(
                text = "粘贴网易云 / QQ / 酷狗 / 酷我 / 咪咕 / 汽水歌单分享文案、纯 ID，或每行一首“歌手 - 歌名”文本。",
                style = MaterialTheme.typography.bodySmall,
                color = colors.textSecondary
            )

            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                item {
                    FilterChip(
                        selected = selectedPlatform == null,
                        onClick = { selectedPlatform = null },
                        label = { Text("自动识别") }
                    )
                }
                items(OfficialPlatform.allSupported) { pf ->
                    FilterChip(
                        selected = selectedPlatform == pf.code,
                        onClick = { selectedPlatform = pf.code },
                        label = { Text(pf.displayName) }
                    )
                }
            }

            OutlinedTextField(
                value = inputText,
                onValueChange = {
                    inputText = it
                    errorMessage = null
                },
                label = { Text("分享链接 / 歌单 ID / 曲目文本") },
                minLines = 3,
                maxLines = 6,
                modifier = Modifier.fillMaxWidth()
            )

            if (errorMessage != null) {
                Text(
                    text = errorMessage.orEmpty(),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error
                )
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 16.dp),
                horizontalArrangement = Arrangement.End
            ) {
                TextButton(onClick = onDismiss) { Text("取消") }
                Spacer(Modifier.width(8.dp))
                Button(
                    enabled = inputText.isNotBlank() && !isImporting,
                    onClick = {
                        scope.launch {
                            isImporting = true
                            errorMessage = null
                            runCatching {
                                importer.importPlaylist(inputText, selectedPlatform)
                            }.onSuccess { imported ->
                                onImported(imported)
                            }.onFailure { err ->
                                errorMessage = err.message ?: "导入失败"
                            }
                            isImporting = false
                        }
                    }
                ) {
                    if (isImporting) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(6.dp))
                    }
                    Text("开始导入")
                }
            }
        }
    }
}

@Composable
private fun AccountPlaylistsImportDialog(
    platform: OfficialPlatform,
    session: PlatformAccountSession,
    importer: PlatformPlaylistImporter,
    onImported: (ImportedPlaylistResult) -> Unit,
    onDismiss: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var playlists by remember { mutableStateOf<List<RemotePlaylist>>(emptyList()) }
    var isLoading by remember { mutableStateOf(true) }
    var errorMsg by remember { mutableStateOf<String?>(null) }

    androidx.compose.runtime.LaunchedEffect(platform.code, session.userId) {
        isLoading = true
        errorMsg = null
        runCatching {
            importer.fetchAccountPlaylists(platform.code, session)
        }.onSuccess {
            playlists = it
        }.onFailure {
            errorMsg = it.message ?: "拉取账号歌单失败"
        }
        isLoading = false
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("${platform.displayName} 账号歌单") },
        text = {
            when {
                isLoading -> {
                    Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
                errorMsg != null -> Text(errorMsg.orEmpty(), color = MaterialTheme.colorScheme.error)
                playlists.isEmpty() -> Text("未找到可同步的账号歌单")
                else -> {
                    val colors = LocalXinranColors.current
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(300.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(playlists, key = { it.id }) { pl ->
                            Surface(
                                color = colors.surfaceGlass,
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(10.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(Icons.Default.AccountCircle, contentDescription = null, modifier = Modifier.size(28.dp))
                                    Spacer(Modifier.width(10.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(pl.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
                                        pl.description?.let {
                                            Text(it, style = MaterialTheme.typography.labelSmall)
                                        }
                                    }
                                    TextButton(onClick = {
                                        scope.launch {
                                            isLoading = true
                                            runCatching {
                                                importer.importFromAccountPlaylist(platform.code, pl)
                                            }.onSuccess { onImported(it) }
                                                .onFailure { errorMsg = it.message }
                                            isLoading = false
                                        }
                                    }) {
                                        Text("导入")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("关闭") }
        }
    )
}
