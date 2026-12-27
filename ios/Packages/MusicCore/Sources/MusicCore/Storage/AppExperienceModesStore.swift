import Foundation
import Observation

// MARK: - Quick Command Catalog Models

public enum QuickCommandID: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case toggleOfflineMode
    case equalizer
    case parametricEQ
    case batchLUFS
    case smartDJ
    case deviceAudioProfiles
    case pitchAndAB
    case sleepEnhancement
    case musicAlarm
    case ambientMixer
    case bedsideClock
    case creativeVisuals
    case playlistFolders
    case smartRulePlaylists
    case deduplicateLibrary
    case offlineBundleExport
    case encryptedBackup
    case remoteTranscode
    case networkProxy
    case lanWebRemote
    case wifiTransfer
    case lanHandoff
    case nfcVinyl
    case urlAutomation
    case speechToLyrics
    case lyricPhonetics
    case autoQueueRadio
    case addRemoteSource
    case pluginHub

    public var id: String { rawValue }
}

public struct QuickCommandItem: Identifiable, Hashable, Sendable {
    public let id: QuickCommandID
    public let title: String
    public let subtitle: String
    public let category: String
    public let systemImage: String
    public let keywords: [String]

    public init(
        id: QuickCommandID,
        title: String,
        subtitle: String,
        category: String,
        systemImage: String,
        keywords: [String]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.systemImage = systemImage
        self.keywords = keywords
    }
}

public enum QuickCommandCatalog: Sendable {
    public static let categoryOrder: [String] = [
        "模式与体验",
        "声学与音质",
        "听觉与睡眠",
        "曲库与歌单",
        "歌词与 AI",
        "同步与连接",
        "音源与插件"
    ]

    public static let all: [QuickCommandItem] = [
        // 模式与体验
        QuickCommandItem(
            id: .toggleOfflineMode,
            title: "纯离线本地模式",
            subtitle: "切换仅聚焦本地曲库与已下载歌曲，屏蔽网络请求",
            category: "模式与体验",
            systemImage: "airplane.circle.fill",
            keywords: ["offline", "离线", "纯离线", "飞行", "本地", "断网", "省流", "downloaded"]
        ),
        QuickCommandItem(
            id: .creativeVisuals,
            title: "创意视觉与音频可视化",
            subtitle: "流体频谱、环绕声场与桌面氛围视觉工坊",
            category: "模式与体验",
            systemImage: "sparkles.tv.fill",
            keywords: ["visual", "视觉", "频谱", "可视化", "spectrum", "creative", "动效", "桌面"]
        ),
        QuickCommandItem(
            id: .bedsideClock,
            title: "床头黑胶时钟",
            subtitle: "全屏黑胶旋转时钟与夜间低亮度常亮面板",
            category: "模式与体验",
            systemImage: "clock.fill",
            keywords: ["clock", "时钟", "床头", "黑胶", "vinyl", "bedside", "夜间", "翻页"]
        ),
        QuickCommandItem(
            id: .autoQueueRadio,
            title: "相似歌曲自动续播电台",
            subtitle: "队列将尽时智能衔接同风格与高匹配曲目",
            category: "模式与体验",
            systemImage: "dot.radiowaves.left.and.right",
            keywords: ["radio", "电台", "续播", "自动播放", "推荐", "autoqueue", "漫游", "相似"]
        ),

        // 声学与音质
        QuickCommandItem(
            id: .equalizer,
            title: "图形均衡器与 AutoEQ",
            subtitle: "10 段均衡、耳机频响补偿与预设调音",
            category: "声学与音质",
            systemImage: "slider.vertical.3",
            keywords: ["eq", "equalizer", "均衡器", "autoeq", "调音", "音质", "低音", "耳机"]
        ),
        QuickCommandItem(
            id: .parametricEQ,
            title: "专业参量均衡器 (PEQ)",
            subtitle: "自定义频点、Q 值、滤波器类型与 Crossfeed 交叉馈送",
            category: "声学与音质",
            systemImage: "waveform.path.ecg.rectangle",
            keywords: ["peq", "parametric", "参量", "均衡", "crossfeed", "交叉馈送", "q值", "声学", "滤波"]
        ),
        QuickCommandItem(
            id: .batchLUFS,
            title: "批量响度扫描 (LUFS)",
            subtitle: "离线测算 EBU R128 综合响度与真峰值，平衡曲库音量",
            category: "声学与音质",
            systemImage: "gauge.with.dots.needle.67percent",
            keywords: ["lufs", "loudness", "响度", "replaygain", "音量平衡", "扫描", "ebur128", "峰值"]
        ),
        QuickCommandItem(
            id: .smartDJ,
            title: "智能 DJ 节拍混音",
            subtitle: "BPM 节拍检测与无缝交叉淡入淡出过渡",
            category: "声学与音质",
            systemImage: "dial.medium.fill",
            keywords: ["dj", "bpm", "节拍", "混音", "crossfade", "淡入淡出", "无缝", "smartdj"]
        ),
        QuickCommandItem(
            id: .deviceAudioProfiles,
            title: "设备专属音频档案",
            subtitle: "按蓝牙耳机、CarPlay 与扬声器自动切换音效配置",
            category: "声学与音质",
            systemImage: "headphones.circle.fill",
            keywords: ["device", "profile", "设备", "耳机", "蓝牙", "carplay", "airpods", "dac", "音频档案"]
        ),
        QuickCommandItem(
            id: .pitchAndAB,
            title: "变速变调与 A-B 复读",
            subtitle: "独立调节倍速、升降半音与高潮段落循环精听",
            category: "声学与音质",
            systemImage: "tuningfork",
            keywords: ["pitch", "ab", "a-b", "变调", "变速", "倍速", "复读", "循环", "扒谱", "练歌"]
        ),

        // 听觉与睡眠
        QuickCommandItem(
            id: .sleepEnhancement,
            title: "助眠渐弱与定时关闭",
            subtitle: "按时长或播完当前曲目后自动淡出停止播放",
            category: "听觉与睡眠",
            systemImage: "moon.zzz.fill",
            keywords: ["sleep", "timer", "定时", "定时关闭", "睡眠", "助眠", "渐弱", "倒计时"]
        ),
        QuickCommandItem(
            id: .musicAlarm,
            title: "音乐闹钟与晨间唤醒",
            subtitle: "用指定歌单或本地曲目柔和渐强唤醒每个清晨",
            category: "听觉与睡眠",
            systemImage: "alarm.fill",
            keywords: ["alarm", "闹钟", "叫醒", "起床", "定时播放", "唤醒", "晨间"]
        ),
        QuickCommandItem(
            id: .ambientMixer,
            title: "环境白噪音混音台",
            subtitle: "雨声、海浪、壁炉与咖啡馆声景与音乐实时叠加",
            category: "听觉与睡眠",
            systemImage: "cloud.rain.fill",
            keywords: ["ambient", "白噪音", "混音台", "雨声", "专注", "冥想", "氛围", "声景"]
        ),

        // 曲库与歌单
        QuickCommandItem(
            id: .playlistFolders,
            title: "歌单文件夹管理",
            subtitle: "将歌单分类归档，支持整个文件夹顺序或随机联播",
            category: "曲库与歌单",
            systemImage: "folder.badge.gearshape",
            keywords: ["folder", "playlist", "歌单", "文件夹", "分组", "整理", "联播", "归类"]
        ),
        QuickCommandItem(
            id: .smartRulePlaylists,
            title: "规则智能歌单与标签",
            subtitle: "按标签、音质、时长与播放次数自动生成动态歌单",
            category: "曲库与歌单",
            systemImage: "wand.and.stars",
            keywords: ["smart", "rule", "智能歌单", "规则", "标签", "tag", "歌单", "无损", "筛选"]
        ),
        QuickCommandItem(
            id: .deduplicateLibrary,
            title: "曲库重复项智能清理",
            subtitle: "按标题、时长与无损优先级一键识别并合并重复曲目",
            category: "曲库与歌单",
            systemImage: "rectangle.on.rectangle.slash",
            keywords: ["dedup", "duplicate", "去重", "重复", "清理", "曲库", "合并"]
        ),
        QuickCommandItem(
            id: .offlineBundleExport,
            title: "离线音频包导出",
            subtitle: "打包歌单音频、封面与歌词为可迁移离线合集",
            category: "曲库与歌单",
            systemImage: "shippingbox.fill",
            keywords: ["export", "bundle", "导出", "离线包", "打包", "迁移", "归档", "离线"]
        ),
        QuickCommandItem(
            id: .encryptedBackup,
            title: "加密备份与 WebDAV 同步",
            subtitle: "AES-GCM 加密导出或自动同步歌单、收藏与设置",
            category: "曲库与歌单",
            systemImage: "lock.icloud.fill",
            keywords: ["backup", "sync", "webdav", "加密", "备份", "同步", "恢复", "云同步"]
        ),

        // 歌词与 AI
        QuickCommandItem(
            id: .speechToLyrics,
            title: "离线语音转歌词 (AI)",
            subtitle: "使用设备端语音识别为无歌词本地曲目生成时间轴",
            category: "歌词与 AI",
            systemImage: "waveform.badge.mic",
            keywords: ["speech", "stt", "asr", "歌词", "识别", "转歌词", "离线", "ai", "字幕"]
        ),
        QuickCommandItem(
            id: .lyricPhonetics,
            title: "外语歌词注音与音译",
            subtitle: "日语假名罗马音、韩语发音与粤语拼音逐行标注",
            category: "歌词与 AI",
            systemImage: "character.book.closed.fill",
            keywords: ["phonetic", "romaji", "歌词", "注音", "罗马音", "音译", "日语", "韩语", "粤语"]
        ),

        // 同步与连接
        QuickCommandItem(
            id: .wifiTransfer,
            title: "Wi-Fi 传歌",
            subtitle: "在同一 Wi-Fi 内从浏览器上传本地音乐和歌词",
            category: "同步与连接",
            systemImage: "wifi",
            keywords: ["wifi", "transfer", "传歌", "上传", "局域网"]
        ),
        QuickCommandItem(
            id: .lanWebRemote,
            title: "局域网网页遥控器",
            subtitle: "在浏览器或 Mac 上通过局域网实时控制播放与切歌",
            category: "同步与连接",
            systemImage: "globe.badge.chevron.backward",
            keywords: ["lan", "web", "remote", "遥控", "局域网", "网页", "mac", "电脑", "控制"]
        ),
        QuickCommandItem(
            id: .lanHandoff,
            title: "跨设备局域网接力",
            subtitle: "与 Mac / iPad 同步当前播放进度与队列接力",
            category: "同步与连接",
            systemImage: "laptopcomputer.and.iphone",
            keywords: ["handoff", "接力", "mac", "ipad", "局域网", "多端", "无缝", "同步"]
        ),
        QuickCommandItem(
            id: .nfcVinyl,
            title: "NFC 黑胶实体唱片碰一碰",
            subtitle: "写入或扫描 NFC 标签，轻触即播专属专辑与歌单",
            category: "同步与连接",
            systemImage: "wave.3.right.circle.fill",
            keywords: ["nfc", "vinyl", "黑胶", "碰一碰", "标签", "实体", "唱片"]
        ),
        QuickCommandItem(
            id: .urlAutomation,
            title: "URL Scheme 与快捷指令自动化",
            subtitle: "生成深度链接接入 iOS 快捷指令、NFC 与桌面组件",
            category: "同步与连接",
            systemImage: "link.badge.plus",
            keywords: ["url", "scheme", "shortcuts", "快捷指令", "自动化", "deeplink", "链接"]
        ),
        QuickCommandItem(
            id: .networkProxy,
            title: "网络代理与镜像路由",
            subtitle: "配置 HTTP/SOCKS 代理规则与音源访问策略",
            category: "同步与连接",
            systemImage: "network.badge.shield.half.filled",
            keywords: ["proxy", "代理", "网络", "socks", "http", "路由", "节点"]
        ),
        QuickCommandItem(
            id: .remoteTranscode,
            title: "远程流媒体实时转码",
            subtitle: "蜂窝网络下降低码率节省流量，Wi-Fi 自动直出无损",
            category: "同步与连接",
            systemImage: "arrow.triangle.2.circlepath.circle.fill",
            keywords: ["transcode", "转码", "码率", "省流", "蜂窝", "远程", "flac", "mp3", "aac"]
        ),

        // 音源与插件
        QuickCommandItem(
            id: .addRemoteSource,
            title: "添加私有云与 NAS 音源",
            subtitle: "挂载 SMB2/NAS、OpenList/AList、WebDAV、Subsonic、Jellyfin 与 Plex",
            category: "音源与插件",
            systemImage: "externaldrive.connected.to.line.below.fill",
            keywords: ["smb", "nas", "openlist", "alist", "webdav", "subsonic", "jellyfin", "plex", "emby", "私有云", "挂载", "音源"]
        ),
        QuickCommandItem(
            id: .pluginHub,
            title: "音源插件与订阅中心",
            subtitle: "管理 MusicFree / LX / QT 插件订阅与解析优先级",
            category: "音源与插件",
            systemImage: "puzzlepiece.extension.fill",
            keywords: ["plugin", "插件", "音源", "订阅", "musicfree", "lx", "脚本", "解析"]
        )
    ]

    public static func item(for id: QuickCommandID) -> QuickCommandItem? {
        all.first { $0.id == id }
    }

    public static func search(_ query: String) -> [QuickCommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }

        let tokens = trimmed
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !tokens.isEmpty else { return all }

        let scored: [(index: Int, score: Int, item: QuickCommandItem)] = all.enumerated().compactMap { index, item in
            let titleLower = item.title.lowercased()
            let subtitleLower = item.subtitle.lowercased()
            let categoryLower = item.category.lowercased()
            let idLower = item.id.rawValue.lowercased()
            let keywordsLower = item.keywords.map { $0.lowercased() }

            var totalScore = 0
            for token in tokens {
                var tokenScore = 0
                if titleLower == token || keywordsLower.contains(token) || idLower == token {
                    tokenScore = 100
                } else if titleLower.hasPrefix(token) || keywordsLower.contains(where: { $0.hasPrefix(token) }) {
                    tokenScore = 75
                } else if titleLower.contains(token) {
                    tokenScore = 60
                } else if keywordsLower.contains(where: { $0.contains(token) }) || idLower.contains(token) {
                    tokenScore = 50
                } else if categoryLower.contains(token) {
                    tokenScore = 35
                } else if subtitleLower.contains(token) {
                    tokenScore = 25
                }

                guard tokenScore > 0 else { return nil }
                totalScore += tokenScore
            }
            return (index, totalScore, item)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score > rhs.score
                }
                return lhs.index < rhs.index
            }
            .map(\.item)
    }
}

// MARK: - Experience Modes Persistence Store

@Observable
@MainActor
public final class AppExperienceModesStore {
    public static let shared = AppExperienceModesStore()

    /// URLSession delegates and background jobs use the same persisted switch as the app.
    public nonisolated static var isOffline: Bool {
        UserDefaults.standard.bool(forKey: "com.hjz101.music.experienceModes.v1.pureOfflineModeEnabled")
    }
    nonisolated static let wentOffline = Notification.Name("com.hjz101.music.wentOffline")
    @ObservationIgnored public var onOfflineModeChanged: ((Bool) -> Void)?

    public var pureOfflineModeEnabled: Bool {
        didSet {
            defaults.set(pureOfflineModeEnabled, forKey: offlineKey)
            guard oldValue != pureOfflineModeEnabled else { return }
            if pureOfflineModeEnabled, defaults === UserDefaults.standard {
                NotificationCenter.default.post(name: Self.wentOffline, object: nil)
            }
            onOfflineModeChanged?(pureOfflineModeEnabled)
        }
    }

    public var animatedArtworkEnabled: Bool {
        didSet {
            defaults.set(animatedArtworkEnabled, forKey: animatedArtworkKey)
        }
    }

    public var disableAnimatedArtworkInLowPower: Bool {
        didSet {
            defaults.set(disableAnimatedArtworkInLowPower, forKey: disableInLowPowerKey)
        }
    }

    public private(set) var recentCommandIDs: [QuickCommandID]

    private let defaults: UserDefaults
    private let offlineKey: String
    private let animatedArtworkKey: String
    private let disableInLowPowerKey: String
    private let recentCommandsKey: String
    private let maxRecentCommands = 8

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "com.hjz101.music.experienceModes.v1"
    ) {
        self.defaults = defaults
        self.offlineKey = "\(keyPrefix).pureOfflineModeEnabled"
        self.animatedArtworkKey = "\(keyPrefix).animatedArtworkEnabled"
        self.disableInLowPowerKey = "\(keyPrefix).disableAnimatedArtworkInLowPower"
        self.recentCommandsKey = "\(keyPrefix).recentCommandIDs"

        self.pureOfflineModeEnabled = defaults.object(forKey: offlineKey) as? Bool ?? false
        self.animatedArtworkEnabled = defaults.object(forKey: animatedArtworkKey) as? Bool ?? true
        self.disableAnimatedArtworkInLowPower = defaults.object(forKey: disableInLowPowerKey) as? Bool ?? true

        if let rawIDs = defaults.stringArray(forKey: recentCommandsKey) {
            var seen = Set<QuickCommandID>()
            self.recentCommandIDs = rawIDs.compactMap { QuickCommandID(rawValue: $0) }
                .filter { seen.insert($0).inserted }
        } else {
            self.recentCommandIDs = []
        }
    }

    public func togglePureOfflineMode() {
        pureOfflineModeEnabled.toggle()
    }

    public func shouldRenderAnimatedArtwork(
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) -> Bool {
        guard animatedArtworkEnabled else { return false }
        if disableAnimatedArtworkInLowPower && isLowPowerMode {
            return false
        }
        return true
    }

    public func recordRecentCommand(_ id: QuickCommandID) {
        var updated = recentCommandIDs.filter { $0 != id }
        updated.insert(id, at: 0)
        if updated.count > maxRecentCommands {
            updated = Array(updated.prefix(maxRecentCommands))
        }
        recentCommandIDs = updated
        defaults.set(updated.map(\.rawValue), forKey: recentCommandsKey)
    }

    public func clearRecentCommands() {
        recentCommandIDs = []
        defaults.removeObject(forKey: recentCommandsKey)
    }
}
