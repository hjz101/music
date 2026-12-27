package com.hjz101.music.ui.visuals

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.AirplanemodeActive
import androidx.compose.material.icons.filled.Alarm
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.CleaningServices
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudSync
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.DashboardCustomize
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.Lyrics
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.Podcasts
import androidx.compose.material.icons.filled.Radio
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material.icons.filled.Style
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground

/**
 * Global Quick Command identifiers spanning playback, DSP, visuals, sources, sync, and library tools.
 */
enum class QuickCommandId {
    PARAMETRIC_EQ,
    BATCH_LUFS,
    DEVICE_AUDIO_PROFILES,
    CONVOLVER_SPATIAL,
    DSD_HIRES_LAB,
    AI_STEMS_MIXER,
    SMART_DJ_CROSSFADE,
    AUTO_QUEUE_RADIO,
    PITCH_AB_REPEAT,
    AUDIOBOOK_PODCAST_PRO,
    CUSTOM_THEME_STUDIO,
    NOW_PLAYING_ARCHITECTURE,
    AGSL_SHADER_STAGE,
    FONT_AND_LYRIC_STYLE,
    LYRIC_PHONETICS,
    SPEECH_TO_LYRICS,
    PLATFORM_ACCOUNTS,
    ADD_REMOTE_SOURCE,
    PLUGIN_SUBSCRIPTION_HUB,
    WIFI_TRANSFER,
    INCREMENTAL_CLOUD_SYNC,
    LAN_HANDOFF,
    WEB_REMOTE_CONTROL,
    SLEEP_TIMER,
    MUSIC_ALARM,
    BEDSIDE_VINYL_CLOCK,
    PLAYLIST_FOLDERS,
    STORAGE_CLEANER,
    LISTENING_HEATMAP_RECAP,
    TOGGLE_OFFLINE_MODE,
    LOSSLESS_SPECTROGRAM,
    KARAOKE_SING_ALONG,
    AUDIO_CLIP_EXPORT,
    SONG_RECOGNITION,
    LOCAL_SCRAPER_CUE,
    SMART_PROMPT_PLAYLIST,
    WRAPPED_STORY,
    LYRIC_SOURCE_PICKER,
    UI_LAYOUT_CUSTOMIZATION,
    SCROBBLE_SETTINGS,
    SYNC_ROOM,
    PODCAST_RADIO,
    DLNA_CAST
}

@Immutable
data class QuickCommandItem(
    val id: QuickCommandId,
    val title: String,
    val subtitle: String,
    val category: String,
    val keywords: List<String>
)

/**
 * Searchable catalog of 30 global commands aligned with iOS QuickCommandCatalog.
 */
object QuickCommandCatalog {
    val categoryOrder: List<String> = listOf(
        "音频与声学 DSP",
        "外观与歌词舞台",
        "音源与跨端同步",
        "曲库与定时工具"
    )

    val all: List<QuickCommandItem> = listOf(
        QuickCommandItem(
            id = QuickCommandId.PARAMETRIC_EQ,
            title = "10 段参量均衡器（PEQ）与 AutoEQ",
            subtitle = "自定义频点增益、Q 值与 Crossfeed 交叉馈送",
            category = "音频与声学 DSP",
            keywords = listOf("peq", "eq", "equalizer", "autoeq", "crossfeed", "均衡器", "音效", "重低音")
        ),
        QuickCommandItem(
            id = QuickCommandId.BATCH_LUFS,
            title = "批量响度扫描（LUFS / ReplayGain）",
            subtitle = "EBU R128 响度归一化，统一专辑音量",
            category = "音频与声学 DSP",
            keywords = listOf("lufs", "replaygain", "loudness", "响度", "音量均衡", "扫描")
        ),
        QuickCommandItem(
            id = QuickCommandId.DEVICE_AUDIO_PROFILES,
            title = "外设独立音效配置（蓝牙 / USB DAC）",
            subtitle = "根据耳机与输出设备自动切换专属 EQ",
            category = "音频与声学 DSP",
            keywords = listOf("dac", "usb", "bluetooth", "headphone", "蓝牙", "耳机", "设备", "配置")
        ),
        QuickCommandItem(
            id = QuickCommandId.CONVOLVER_SPATIAL,
            title = "IR 脉冲卷积与空间头部追踪",
            subtitle = "音乐厅 / 爵士酒吧声场卷积与陀螺仪双耳定位",
            category = "音频与声学 DSP",
            keywords = listOf("ir", "convolver", "spatial", "headtracking", "卷积", "空间音频", "混响")
        ),
        QuickCommandItem(
            id = QuickCommandId.DSD_HIRES_LAB,
            title = "Hi-Res 与 DSD64/128 软解实验室",
            subtitle = "检验 DSF/DFF/APE/WV 规格与纯 Kotlin 软解",
            category = "音频与声学 DSP",
            keywords = listOf("dsd", "dsf", "dff", "hires", "flac", "ape", "无损", "软解")
        ),
        QuickCommandItem(
            id = QuickCommandId.AI_STEMS_MIXER,
            title = "4 轨 AI 音轨分离混音台（Stems）",
            subtitle = "人声 / 鼓组 / 贝斯 / 伴奏独立推子与独奏",
            category = "音频与声学 DSP",
            keywords = listOf("stems", "demucs", "vocal", "karaoke", "分轨", "消人声", "伴奏")
        ),
        QuickCommandItem(
            id = QuickCommandId.SMART_DJ_CROSSFADE,
            title = "智能 DJ 节拍混音（BPM Crossfade）",
            subtitle = "自动检测 BPM 并按小节对齐无缝过渡",
            category = "音频与声学 DSP",
            keywords = listOf("bpm", "dj", "crossfade", "beat", "节拍", "淡入淡出", "混音")
        ),
        QuickCommandItem(
            id = QuickCommandId.AUTO_QUEUE_RADIO,
            title = "相似曲风无限续播电台",
            subtitle = "根据当前声学特征与流派自动续播",
            category = "音频与声学 DSP",
            keywords = listOf("radio", "autoqueue", "电台", "续播", "推荐", "无限")
        ),
        QuickCommandItem(
            id = QuickCommandId.PITCH_AB_REPEAT,
            title = "升降调与 A-B 复读 / 副歌书签",
            subtitle = "±12 半音移调与精准区间循环",
            category = "音频与声学 DSP",
            keywords = listOf("pitch", "ab", "repeat", "loop", "升降调", "复读", "变调")
        ),
        QuickCommandItem(
            id = QuickCommandId.AUDIOBOOK_PODCAST_PRO,
            title = "播客与有声书专业模式",
            subtitle = "章节跳转、跳过片头片尾、智能跳过静音",
            category = "音频与声学 DSP",
            keywords = listOf("podcast", "audiobook", "chapter", "播客", "有声书", "倍速", "章节")
        ),
        QuickCommandItem(
            id = QuickCommandId.CUSTOM_THEME_STUDIO,
            title = "皮肤与主题工坊（XINRAN-THEME）",
            subtitle = "自定义双色光晕、导入/导出跨端主题码",
            category = "外观与歌词舞台",
            keywords = listOf("theme", "skin", "color", "xinran-theme", "主题", "皮肤", "配色", "主题码")
        ),
        QuickCommandItem(
            id = QuickCommandId.NOW_PLAYING_ARCHITECTURE,
            title = "切换播放页架构皮肤",
            subtitle = "流体全屏 / 经典黑胶 / 千千静听 / 极简杂志",
            category = "外观与歌词舞台",
            keywords = listOf("layout", "vinyl", "ttplayer", "magazine", "播放页", "黑胶", "千千静听", "杂志")
        ),
        QuickCommandItem(
            id = QuickCommandId.AGSL_SHADER_STAGE,
            title = "120Hz AGSL 声波着色器舞台",
            subtitle = "液态极光 / 黑洞星云 / 3D 山脉 / 雨夜散景",
            category = "外观与歌词舞台",
            keywords = listOf("agsl", "shader", "metal", "120hz", "aurora", "着色器", "极光", "视觉")
        ),
        QuickCommandItem(
            id = QuickCommandId.FONT_AND_LYRIC_STYLE,
            title = "全局字体与歌词颜色样式",
            subtitle = "独立调整字族、歌词字号、描边与辉光",
            category = "外观与歌词舞台",
            keywords = listOf("font", "lyric", "glow", "字体", "歌词", "描边", "颜色")
        ),
        QuickCommandItem(
            id = QuickCommandId.LYRIC_PHONETICS,
            title = "外语歌词注音（罗马音 / 粤拼 / 韩语）",
            subtitle = "自动叠加日文、韩文、粤语发音辅助",
            category = "外观与歌词舞台",
            keywords = listOf("phonetic", "romaji", "jyutping", "注音", "罗马音", "粤拼", "翻译")
        ),
        QuickCommandItem(
            id = QuickCommandId.SPEECH_TO_LYRICS,
            title = "AI 听音识词（Speech-to-Lyrics）",
            subtitle = "无歌词本地曲目自动转写时间轴 LRC",
            category = "外观与歌词舞台",
            keywords = listOf("stt", "whisper", "lrc", "speech", "听音识词", "歌词", "转写")
        ),
        QuickCommandItem(
            id = QuickCommandId.PLATFORM_ACCOUNTS,
            title = "音乐平台账号中心（网易 / QQ / 酷狗 / 汽水）",
            subtitle = "管理登录态、同步个人歌单与日推",
            category = "音源与跨端同步",
            keywords = listOf("account", "login", "qq", "netease", "账号", "登录", "网易云", "歌单同步")
        ),
        QuickCommandItem(
            id = QuickCommandId.ADD_REMOTE_SOURCE,
            title = "挂载网盘与 NAS（SMB / WebDAV / Subsonic）",
            subtitle = "直连家庭 NAS、Navidrome、Jellyfin 与阿里云盘",
            category = "音源与跨端同步",
            keywords = listOf("smb", "webdav", "nas", "subsonic", "navidrome", "jellyfin", "网盘", "远程")
        ),
        QuickCommandItem(
            id = QuickCommandId.PLUGIN_SUBSCRIPTION_HUB,
            title = "音源插件订阅中心与工坊",
            subtitle = "管理 LX / MusicFree / QT 插件源并一键更新",
            category = "音源与跨端同步",
            keywords = listOf("plugin", "lx", "musicfree", "插件", "订阅", "音源")
        ),
        QuickCommandItem(
            id = QuickCommandId.WIFI_TRANSFER,
            title = "局域网 Wi-Fi 浏览器传歌",
            subtitle = "电脑浏览器直传 FLAC/MP3/LRC 至手机曲库",
            category = "音源与跨端同步",
            keywords = listOf("wifi", "transfer", "upload", "传歌", "局域网", "导入")
        ),
        QuickCommandItem(
            id = QuickCommandId.INCREMENTAL_CLOUD_SYNC,
            title = "增量云同步与加密备份",
            subtitle = "AES-GCM 端到端加密同步歌单、收藏与历史",
            category = "音源与跨端同步",
            keywords = listOf("sync", "backup", "cloud", "aes", "云同步", "备份", "恢复")
        ),
        QuickCommandItem(
            id = QuickCommandId.LAN_HANDOFF,
            title = "Mac / 多端局域网接力播放（Handoff）",
            subtitle = "通过 mDNS 一键把当前进度接力到桌面端",
            category = "音源与跨端同步",
            keywords = listOf("mac", "handoff", "mdns", "接力", "多端", "互联")
        ),
        QuickCommandItem(
            id = QuickCommandId.WEB_REMOTE_CONTROL,
            title = "局域网网页遥控与一起听房间",
            subtitle = "浏览器远程切歌调音或多人实时同步听歌",
            category = "音源与跨端同步",
            keywords = listOf("remote", "web", "room", "遥控", "一起听", "网页")
        ),
        QuickCommandItem(
            id = QuickCommandId.SLEEP_TIMER,
            title = "助眠定时关闭与白噪音混音",
            subtitle = "倒计时渐弱淡出与 5 层自然白噪音",
            category = "曲库与定时工具",
            keywords = listOf("sleep", "timer", "ambient", "定时", "睡眠", "白噪音", "倒计时")
        ),
        QuickCommandItem(
            id = QuickCommandId.MUSIC_ALARM,
            title = "渐强音乐闹钟",
            subtitle = "选定歌单在清晨柔和渐强唤醒",
            category = "曲库与定时工具",
            keywords = listOf("alarm", "wake", "闹钟", "叫醒", "起床")
        ),
        QuickCommandItem(
            id = QuickCommandId.BEDSIDE_VINYL_CLOCK,
            title = "床头黑胶时钟（StandBy）",
            subtitle = "全屏暗夜极简桌面黑胶时钟模式",
            category = "曲库与定时工具",
            keywords = listOf("clock", "standby", "bedside", "时钟", "床头", "黑胶钟")
        ),
        QuickCommandItem(
            id = QuickCommandId.PLAYLIST_FOLDERS,
            title = "歌单文件夹与整夹随机播放",
            subtitle = "按场景整理多个歌单并一键合并随机播放",
            category = "曲库与定时工具",
            keywords = listOf("folder", "playlist", "shuffle", "歌单", "文件夹", "分类")
        ),
        QuickCommandItem(
            id = QuickCommandId.STORAGE_CLEANER,
            title = "存储体检与缓存清理",
            subtitle = "扫描孤立缓存、去重重复音频并释放空间",
            category = "曲库与定时工具",
            keywords = listOf("clean", "storage", "cache", "dedupe", "清理", "缓存", "空间", "去重")
        ),
        QuickCommandItem(
            id = QuickCommandId.LISTENING_HEATMAP_RECAP,
            title = "365 天听歌热力图与年度报告海报",
            subtitle = "查看连续听歌天数、常听歌手与专属海报",
            category = "曲库与定时工具",
            keywords = listOf("heatmap", "stats", "recap", "wrapped", "热力图", "统计", "海报", "听歌报告")
        ),
        QuickCommandItem(
            id = QuickCommandId.TOGGLE_OFFLINE_MODE,
            title = "切换纯离线本地模式",
            subtitle = "仅展示本地与已离线缓存曲目，零流量播放",
            category = "曲库与定时工具",
            keywords = listOf("offline", "local", "airplane", "离线", "本地", "省流量")
        ),
        QuickCommandItem(
            id = QuickCommandId.LOSSLESS_SPECTROGRAM,
            title = "无损频谱验真（FFT Spectrogram）",
            subtitle = "检测真无损频响截止频率、伪无损升频与热力声谱图",
            category = "音频与声学 DSP",
            keywords = listOf("spectrogram", "fft", "lossless", "flac", "频谱", "验真", "真无损")
        ),
        QuickCommandItem(
            id = QuickCommandId.KARAOKE_SING_ALONG,
            title = "K 歌实时耳返与音高跟唱",
            subtitle = "麦克风混响耳返、实时音高曲线与跟唱录音回放",
            category = "音频与声学 DSP",
            keywords = listOf("karaoke", "sing", "mic", "ktv", "k歌", "耳返", "跟唱", "录音")
        ),
        QuickCommandItem(
            id = QuickCommandId.AUDIO_CLIP_EXPORT,
            title = "高潮片段剪辑与铃声导出",
            subtitle = "可视化选段、淡入淡出与高潮片段 / 铃声导出",
            category = "音频与声学 DSP",
            keywords = listOf("clip", "cut", "ringtone", "trim", "剪辑", "铃声", "片段", "高潮")
        ),
        QuickCommandItem(
            id = QuickCommandId.SONG_RECOGNITION,
            title = "听歌识曲（麦克风 / 声纹）",
            subtitle = "本地离线声纹指纹库与 AudD 云端听歌识曲",
            category = "曲库与定时工具",
            keywords = listOf("shazam", "audd", "recognize", "mic", "听歌识曲", "识曲", "声纹")
        ),
        QuickCommandItem(
            id = QuickCommandId.LOCAL_SCRAPER_CUE,
            title = "CUE 分轨与本地元数据刮削",
            subtitle = "解析 UTF-8/GB18030 CUE 分轨并批量刮削封面和标签",
            category = "曲库与定时工具",
            keywords = listOf("cue", "scrape", "scraper", "tag", "分轨", "刮削", "元数据")
        ),
        QuickCommandItem(
            id = QuickCommandId.SMART_PROMPT_PLAYLIST,
            title = "AI 提示词场景歌单生成器",
            subtitle = "输入心情、速度或场景描述一键策展并保存歌单",
            category = "曲库与定时工具",
            keywords = listOf("prompt", "ai", "smart", "playlist", "提示词", "场景歌单", "智能生成")
        ),
        QuickCommandItem(
            id = QuickCommandId.WRAPPED_STORY,
            title = "年度音乐故事（Wrapped）",
            subtitle = "全屏互动故事卡片回顾听歌时长、常听歌手与热曲",
            category = "曲库与定时工具",
            keywords = listOf("wrapped", "story", "annual", "year", "年度报告", "音乐故事", "总结")
        ),
        QuickCommandItem(
            id = QuickCommandId.LYRIC_SOURCE_PICKER,
            title = "手动切换歌词源（AMLL / 多源）",
            subtitle = "跨源检索逐字/逐行歌词并立即覆盖当前播放歌曲",
            category = "外观与歌词舞台",
            keywords = listOf("lyric", "amll", "ttml", "lrc", "词源", "换词", "歌词源")
        ),
        QuickCommandItem(
            id = QuickCommandId.UI_LAYOUT_CUSTOMIZATION,
            title = "界面布局与组件定制",
            subtitle = "自定义启动页、迷你播放器样式、封面圆角与发现模块",
            category = "外观与歌词舞台",
            keywords = listOf("layout", "ui", "miniplayer", "tab", "布局", "定制", "圆角", "迷你播放器")
        ),
        QuickCommandItem(
            id = QuickCommandId.SCROBBLE_SETTINGS,
            title = "听歌打卡（ListenBrainz / Last.fm）",
            subtitle = "配置自动 Scrobble 上报、离线补传队列与打卡历史",
            category = "音源与跨端同步",
            keywords = listOf("scrobble", "listenbrainz", "lastfm", "打卡", "听歌记录", "上报")
        ),
        QuickCommandItem(
            id = QuickCommandId.SYNC_ROOM,
            title = "多人一起听同步房间（Sync Room）",
            subtitle = "局域网 SSE 或 WebSocket 同步进度、切歌与聊天弹幕",
            category = "音源与跨端同步",
            keywords = listOf("syncroom", "together", "room", "party", "一起听", "房间", "同步")
        ),
        QuickCommandItem(
            id = QuickCommandId.PODCAST_RADIO,
            title = "播客 RSS 与全球网络电台",
            subtitle = "订阅播客 RSS 单集并畅听全球无损网络广播电台",
            category = "音源与跨端同步",
            keywords = listOf("rss", "podcast", "radio", "fm", "播客", "电台", "广播", "直播")
        ),
        QuickCommandItem(
            id = QuickCommandId.DLNA_CAST,
            title = "DLNA / UPnP 局域网投屏",
            subtitle = "SSDP 发现局域网音箱/电视并投送音频与远程调音",
            category = "音源与跨端同步",
            keywords = listOf("dlna", "upnp", "cast", "ssdp", "投屏", "音箱", "电视")
        )
    )

    fun itemFor(id: QuickCommandId): QuickCommandItem? = all.firstOrNull { it.id == id }

    /**
     * Multi-token case-insensitive filter across title, subtitle, category, and Chinese/English keywords.
     * Exact/prefix title or keyword hits are ranked ahead of substring matches.
     */
    fun search(query: String): List<QuickCommandItem> {
        val normalized = query.trim().lowercase()
        if (normalized.isEmpty()) return all
        val tokens = normalized.split(Regex("\\s+")).filter { it.isNotBlank() }
        if (tokens.isEmpty()) return all

        return all.mapNotNull { item ->
            val titleLow = item.title.lowercase()
            val subLow = item.subtitle.lowercase()
            val catLow = item.category.lowercase()
            val kwLow = item.keywords.map { it.lowercase() }

            var score = 0
            for (tok in tokens) {
                val tokScore = when {
                    kwLow.any { it == tok } -> 120
                    titleLow.startsWith(tok) -> 100
                    kwLow.any { it.startsWith(tok) } -> 85
                    titleLow.contains(tok) -> 70
                    kwLow.any { it.contains(tok) } -> 55
                    subLow.contains(tok) -> 35
                    catLow.contains(tok) -> 20
                    else -> 0
                }
                if (tokScore == 0) return@mapNotNull null
                score += tokScore
            }
            item to score
        }.sortedByDescending { it.second }.map { it.first }
    }
}

private fun iconForCommand(id: QuickCommandId): ImageVector = when (id) {
    QuickCommandId.PARAMETRIC_EQ -> Icons.Default.Equalizer
    QuickCommandId.BATCH_LUFS -> Icons.Default.GraphicEq
    QuickCommandId.DEVICE_AUDIO_PROFILES -> Icons.Default.Headphones
    QuickCommandId.CONVOLVER_SPATIAL -> Icons.Default.Tune
    QuickCommandId.DSD_HIRES_LAB -> Icons.Default.Album
    QuickCommandId.AI_STEMS_MIXER -> Icons.Default.Layers
    QuickCommandId.SMART_DJ_CROSSFADE -> Icons.Default.Speed
    QuickCommandId.AUTO_QUEUE_RADIO -> Icons.Default.Radio
    QuickCommandId.PITCH_AB_REPEAT -> Icons.Default.Tune
    QuickCommandId.AUDIOBOOK_PODCAST_PRO -> Icons.Default.Podcasts
    QuickCommandId.CUSTOM_THEME_STUDIO -> Icons.Default.Palette
    QuickCommandId.NOW_PLAYING_ARCHITECTURE -> Icons.Default.Style
    QuickCommandId.AGSL_SHADER_STAGE -> Icons.Default.AutoAwesome
    QuickCommandId.FONT_AND_LYRIC_STYLE -> Icons.Default.TextFields
    QuickCommandId.LYRIC_PHONETICS -> Icons.Default.Translate
    QuickCommandId.SPEECH_TO_LYRICS -> Icons.Default.Lyrics
    QuickCommandId.PLATFORM_ACCOUNTS -> Icons.Default.AccountCircle
    QuickCommandId.ADD_REMOTE_SOURCE -> Icons.Default.Storage
    QuickCommandId.PLUGIN_SUBSCRIPTION_HUB -> Icons.Default.AutoAwesome
    QuickCommandId.WIFI_TRANSFER -> Icons.Default.Wifi
    QuickCommandId.INCREMENTAL_CLOUD_SYNC -> Icons.Default.CloudSync
    QuickCommandId.LAN_HANDOFF -> Icons.Default.Devices
    QuickCommandId.WEB_REMOTE_CONTROL -> Icons.Default.Devices
    QuickCommandId.SLEEP_TIMER -> Icons.Default.Bedtime
    QuickCommandId.MUSIC_ALARM -> Icons.Default.Alarm
    QuickCommandId.BEDSIDE_VINYL_CLOCK -> Icons.Default.Bedtime
    QuickCommandId.PLAYLIST_FOLDERS -> Icons.Default.Folder
    QuickCommandId.STORAGE_CLEANER -> Icons.Default.CleaningServices
    QuickCommandId.LISTENING_HEATMAP_RECAP -> Icons.Default.History
    QuickCommandId.TOGGLE_OFFLINE_MODE -> Icons.Default.AirplanemodeActive
    QuickCommandId.LOSSLESS_SPECTROGRAM -> Icons.Default.GraphicEq
    QuickCommandId.KARAOKE_SING_ALONG -> Icons.Default.Mic
    QuickCommandId.AUDIO_CLIP_EXPORT -> Icons.Default.ContentCut
    QuickCommandId.SONG_RECOGNITION -> Icons.Default.Mic
    QuickCommandId.LOCAL_SCRAPER_CUE -> Icons.Default.Description
    QuickCommandId.SMART_PROMPT_PLAYLIST -> Icons.Default.AutoAwesome
    QuickCommandId.WRAPPED_STORY -> Icons.Default.LocalFireDepartment
    QuickCommandId.LYRIC_SOURCE_PICKER -> Icons.Default.Lyrics
    QuickCommandId.UI_LAYOUT_CUSTOMIZATION -> Icons.Default.DashboardCustomize
    QuickCommandId.SCROBBLE_SETTINGS -> Icons.Default.CloudUpload
    QuickCommandId.SYNC_ROOM -> Icons.Default.Group
    QuickCommandId.PODCAST_RADIO -> Icons.Default.Podcasts
    QuickCommandId.DLNA_CAST -> Icons.Default.Cast
}

/**
 * Global searchable Quick Command Palette dialog (Cmd+K style) with Pure Offline Mode switch,
 * recent commands strip, and categorized instant search across 30 actions.
 */
@Composable
fun QuickCommandPaletteDialog(
    store: CustomThemeStore,
    onSelectCommand: (QuickCommandId) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val experience by store.experience.collectAsState()
    var query by remember { mutableStateOf("") }

    val matched = remember(query) { QuickCommandCatalog.search(query) }
    val recentItems = remember(experience.recentCommandIds) {
        experience.recentCommandIds.mapNotNull { name ->
            runCatching { QuickCommandId.valueOf(name) }.getOrNull()?.let(QuickCommandCatalog::itemFor)
        }
    }
    val grouped = remember(matched) {
        val byCat = matched.groupBy { it.category }
        buildList {
            QuickCommandCatalog.categoryOrder.forEach { cat ->
                byCat[cat]?.takeIf { it.isNotEmpty() }?.let { add(cat to it) }
            }
            byCat.forEach { (cat, list) ->
                if (cat !in QuickCommandCatalog.categoryOrder && list.isNotEmpty()) {
                    add(cat to list)
                }
            }
        }
    }

    fun trigger(id: QuickCommandId) {
        store.recordRecentCommand(id.name)
        if (id == QuickCommandId.TOGGLE_OFFLINE_MODE) {
            store.updateExperience(experience.copy(pureOfflineMode = !experience.pureOfflineMode))
        }
        onDismiss()
        onSelectCommand(id)
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        PastelMeshBackground(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(modifier = Modifier.fillMaxSize()) {
                // Header
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "快捷指令面板",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "一键直达 ${QuickCommandCatalog.all.size} 项声学、视觉与跨端功能",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                // Search bar
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("搜索 PEQ / SMB / LUFS / 黑胶 / 离线 / 歌词...") },
                    leadingIcon = {
                        Icon(Icons.Default.Search, contentDescription = null, tint = colors.accentPrimary)
                    },
                    trailingIcon = {
                        if (query.isNotEmpty()) {
                            IconButton(onClick = { query = "" }) {
                                Icon(Icons.Default.Close, contentDescription = "清空")
                            }
                        }
                    },
                    singleLine = true,
                    shape = RoundedCornerShape(18.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp)
                )

                Spacer(Modifier.height(10.dp))

                // Pure Offline Mode quick banner
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .background(
                            if (experience.pureOfflineMode) colors.accentSecondary.copy(alpha = 0.16f)
                            else colors.surfaceGlassStrong
                        )
                        .border(1.dp, colors.borderHairline, RoundedCornerShape(18.dp))
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(
                                if (experience.pureOfflineMode) colors.accentSecondary.copy(alpha = 0.24f)
                                else colors.accentPrimary.copy(alpha = 0.18f)
                            ),
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            imageVector = Icons.Default.AirplanemodeActive,
                            contentDescription = null,
                            tint = if (experience.pureOfflineMode) colors.accentSecondary else colors.accentPrimary,
                            modifier = Modifier.size(18.dp)
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "纯离线本地模式",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = if (experience.pureOfflineMode) "已开启：仅聚焦本地与已缓存歌曲" else "已关闭：在线发现与本地曲库并行",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    Switch(
                        checked = experience.pureOfflineMode,
                        onCheckedChange = {
                            store.updateExperience(experience.copy(pureOfflineMode = it))
                        }
                    )
                }

                Spacer(Modifier.height(10.dp))

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, bottom = 28.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    if (query.isBlank() && recentItems.isNotEmpty()) {
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Text(
                                        text = "最近使用",
                                        style = MaterialTheme.typography.labelMedium,
                                        fontWeight = FontWeight.Bold,
                                        color = colors.textSecondary
                                    )
                                    TextButton(onClick = { store.clearRecentCommands() }) {
                                        Text("清空", style = MaterialTheme.typography.labelSmall)
                                    }
                                }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .horizontalScroll(rememberScrollState()),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    recentItems.forEach { item ->
                                        Row(
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(colors.surfacePill)
                                                .border(0.8.dp, colors.borderHairline, CircleShape)
                                                .clickable { trigger(item.id) }
                                                .padding(horizontal = 12.dp, vertical = 8.dp),
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            Icon(
                                                imageVector = iconForCommand(item.id),
                                                contentDescription = null,
                                                tint = colors.accentPrimary,
                                                modifier = Modifier.size(14.dp)
                                            )
                                            Spacer(Modifier.width(6.dp))
                                            Text(
                                                text = item.title,
                                                style = MaterialTheme.typography.labelMedium,
                                                color = colors.textPrimary,
                                                maxLines = 1
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if (grouped.isEmpty()) {
                        item {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(22.dp))
                                    .background(colors.surfaceGlassStrong)
                                    .border(1.dp, colors.borderHairline, RoundedCornerShape(22.dp))
                                    .padding(28.dp),
                                contentAlignment = Alignment.Center
                            ) {
                                Text(
                                    text = "未找到匹配「$query」的指令，试试输入 PEQ / SMB / 黑胶 / 定时",
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.textSecondary
                                )
                            }
                        }
                    } else {
                        grouped.forEach { (category, items) ->
                            item(key = category) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(
                                        text = category,
                                        style = MaterialTheme.typography.labelMedium,
                                        fontWeight = FontWeight.Bold,
                                        color = colors.textSecondary,
                                        modifier = Modifier.padding(horizontal = 4.dp)
                                    )
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(22.dp))
                                            .background(colors.surfaceGlassStrong)
                                            .border(1.dp, colors.borderHairline, RoundedCornerShape(22.dp))
                                    ) {
                                        items.forEachIndexed { idx, item ->
                                            Row(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clickable { trigger(item.id) }
                                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .size(36.dp)
                                                        .clip(RoundedCornerShape(11.dp))
                                                        .background(colors.accentPrimary.copy(alpha = 0.14f)),
                                                    contentAlignment = Alignment.Center
                                                ) {
                                                    Icon(
                                                        imageVector = iconForCommand(item.id),
                                                        contentDescription = null,
                                                        tint = colors.accentPrimary,
                                                        modifier = Modifier.size(18.dp)
                                                    )
                                                }
                                                Spacer(Modifier.width(12.dp))
                                                Column(Modifier.weight(1f)) {
                                                    Text(
                                                        text = item.title,
                                                        style = MaterialTheme.typography.bodyMedium,
                                                        fontWeight = FontWeight.SemiBold,
                                                        color = colors.textPrimary,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                    Text(
                                                        text = item.subtitle,
                                                        style = MaterialTheme.typography.bodySmall,
                                                        color = colors.textSecondary,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis
                                                    )
                                                }
                                            }
                                            if (idx < items.lastIndex) {
                                                HorizontalDivider(
                                                    modifier = Modifier.padding(start = 62.dp),
                                                    color = colors.borderHairline.copy(alpha = 0.55f)
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
