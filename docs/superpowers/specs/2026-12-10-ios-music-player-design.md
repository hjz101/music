# 多端原生插件化音乐播放器设计文档（iOS 首发 + Android 预留）

日期：2026-12-10  
当前交付目标：iOS 26.0+（本机环境：Xcode 27.2 / iOS 27.2 SDK / Swift 6.4）  
后续规划：Android 原生（Kotlin + Jetpack Compose + Media3 + QuickJS；本机已具 JDK 21 与 Android SDK）  
分发方式：个人自签（iOS: Xcode / AltStore / SideStore；后续 Android: APK 直装）

---

## 1. 背景与意图

用户希望开发一款面向个人自签使用的原生 iOS 音乐播放器，能够灵活接入多平台与第三方音源，并具备日常听歌所需的完整体验（搜索、歌词、歌单、音质选择、离线缓存、本地与自托管曲库）。

由于主流国内商业音乐平台（QQ音乐、网易云音乐、酷我、汽水音乐、酷狗）均未向个人开发者提供公开的官方音乐播放 API/SDK，本项目明确采取**纯净播放器外壳 + 标准化外部音源协议**的架构：App 本体不包含任何商业平台逆向爬虫、私有接口或鉴权绕过逻辑；用户自行导入合规的外部 JS 音源插件、本地音频文件，或连接自有 WebDAV / OpenSubsonic 媒体库。

---

## 2. 目标、非目标与反目标

### 目标（按三阶段交付）
- **M1 核心闭环**：
  - 统一音源抽象与原生音频播放内核（`AVPlayer`、自定义 HTTP 请求头、后台播放、锁屏与控制中心控制、音频中断与耳机拔出处理）。
  - 三协议 `JavaScriptCore` 插件运行时（自动识别）：
    - **MusicFree 协议**：目录/搜索（单曲）、获取播放源、获取歌词、`userVariables` 插件配置注入。
    - **LX Music 协议 (`globalThis.lx`)**：兼容 `EVENT_NAMES` / `request` / `on` / `send`，提供多平台高音质直链解析与换源兜底。
    - **QT 协议 (`globalThis.MusicPlugin`)**：兼容 `customFetch` + `getMusicUrl`，提供多平台直链解析。
  - 双层播放解析调度：支持目录插件（MusicFree）搜歌/拉歌词 + 独立解析源（LX/QT）按优先级解析播放直链与失败自动换源。
  - 插件管理（通过 URL、插件订阅列表或本地 `.js` 文件导入、自动识别协议类型、启停、排序、删除、每插件动态 `userVariables` 表单、脱敏运行日志查看）。
  - 聚合搜索（M1 专注跨已启用目录插件的单曲分页搜索、按源切换结果）。
  - LRC 滚动歌词（支持双语翻译歌词对齐与时间偏移）。
  - 基础曲库管理（收藏、自建歌单、播放队列与播放模式持久化）。
- **M2 歌单导入与离线能力**：
  - 歌单搜索（`type == "sheet"`）+ `getMusicSheetInfo` 远端歌单详情分页加载 + `importMusicSheet` 外部歌单链接导入。
  - 扩展音质切换与自动降级兜底（`master` → `atmos_plus` → `atmos` → `hires` → `flac24bit` → `flac` → `320k` → `128k`，与 MusicFree 四档自动映射）。
  - 主动离线下载与边播边存 LRU 磁盘缓存（统一覆盖插件及 M3 的 WebDAV/OpenSubsonic 音源，播放时优先命中本地文件/缓存）。
- **M3 本地与自托管曲库**：
  - 本地音频文件/目录导入（Files / iCloud Drive，安全书签持久化 + `AVAsset` 元数据/封面提取）。
  - WebDAV 远端曲库浏览与串流播放。
  - OpenSubsonic 远端曲库搜索、浏览、封面、歌词与串流播放。

### 非目标
- 不支持上架 App Store 的商业平台版权审核流程（本应用面向个人自签）。
- 不内置任何商业音乐平台的抓取脚本、Cookie 注入或 VIP/DRM 绕过逻辑。
- 不复刻 **CeruMusic v3 (`ceru-js@1`)** 重型私有宿主（其内嵌 Rust WASM、`@ceru/*` 原生模块、流式 DRM 解密与本地 HTTP 代理）；导入此类文件时给出明确提示，引导用户导入同音源的 LX 或 QT 版本。
- 不支持冷门非原生解码格式（如 OGG、Opus、APE、WMA）与实时音频 DSP/均衡器（EQ）。
- 不支持 macOS / watchOS / CarPlay 界面适配（v1 仅 iPhone 竖屏原生体验；Android 端代码在后续独立里程碑实施，当前阶段仅在 `shared/` 与仓库目录结构中做好跨端解耦预留）。
- 不支持自签名 HTTPS 证书校验（用户确认：仅需标准 HTTPS 与明文 `http://`）。
- 不支持 HLS（`.m3u8`）离线下载及无音频播放时的系统级后台下载会话（`URLSessionConfiguration.background`）。
- 不提供自建云端账号同步或跨设备歌单同步服务。

### 反目标（出现以下任一情况即视为失败）
- 公开仓库（`hjz101/music`）中混入个人签名 Team ID、私钥、付费音源 `.js` 文件或卡密、WebDAV/Subsonic 密码、受版权保护音频或无开源协议的第三方代码。
- 插件运行日志或错误弹窗明文泄露 URL 查询串中的 `key`/`apiKey`/`token`/`sign`/`vkey` 或请求头中的 `X-API-Key`/`X-Request-Key`/`Authorization`。
- 单个故障/恶意外置 JS 插件导致 App 崩溃、主线程卡死、或跨插件窃取其他插件/宿主敏感数据。
- WebDAV / OpenSubsonic 凭据以明文保存在 `SwiftData` 或 `UserDefaults` 中。
- 一次堆砌全部 5 个模块导致 M1 长期无法编译运行或缺乏单元测试覆盖。

---

## 3. 硬约束

1. **工具链与系统版本**：Xcode 27.2、Swift 6.4（开启严格并发检查）、iOS 26.0+，不依赖 Homebrew/XcodeGen/Tuist 等未安装工具。
2. **自签权限边界**：仅使用个人免费/普通开发者签名可用的基础能力（`UIBackgroundModes: audio`、文件选择器与安全作用域书签），不依赖 CloudKit、Push Notifications 等付费专属 Entitlement。
3. **开源合规**：本仓库为 GitHub 公开仓库；引入的任何第三方纯 JS 运行时垫片或 Swift 依赖必须具备明确宽松许可证（MIT / Apache-2.0 / BSD），严禁复制无协议仓库（如 `Mac-XK/KMusic`）源码。
4. **原生音频格式范围**：基于 `AVFoundation` 原生支持格式（MP3、AAC、M4A、FLAC、ALAC、WAV、AIFF）。
5. **安全与网络边界**：
   - JS 沙箱无文件系统访问、无直接 Keychain 访问；每插件的 `userVariables` 由宿主从对应插件作用域的 Keychain 中只读注入，插件之间严格隔离。
   - 原生桥接的 HTTP 客户端仅允许 `http://` 与 `https://` 协议；`Info.plist` 配置 ATS（`NSAllowsArbitraryLoads = true` 与 `NSAllowsLocalNetworking = true`）以放行三方音源常见的明文 `http://` 音频直链与局域网 WebDAV/OpenSubsonic 服务，不绕过 TLS 证书校验。
   - 单次插件异步调用（Promise / 网络请求）设 15 秒硬超时，超时取消底层 `URLSession` 任务并隔离卡死队列；受限于 iOS 公开 `JavaScriptCore` API，不强杀同步死循环（`while(true){}`），由队列隔离避免阻塞主线程与其他插件（Agent 决策）。
   - 远端曲库与插件 `userVariables` 凭据全部存入 iOS Keychain。

---

## 4. 技术方案对比与选型

### 4.1 跨端战略对比（iOS + 未来 Android）

| 路线 | 方案简述 | 权衡 | 结论 |
| :--- | :--- | :--- | :--- |
| **路线 A（双端原生 + Monorepo 共享层）** | `shared/` 沉淀协议规范、JS 启动/垫片脚本、数据 Schema 与测试夹具；`ios/` 先行用 SwiftUI 实现，后续 `android/` 用 Kotlin + Compose + Media3 + QuickJS 对齐实现 | 零新增工具链、双端原生最佳体验、插件运行时 JS 垫片与测试夹具一次编写两端复用；UI 与客户端逻辑需维护两套 | **已选定**（用户确认） |
| **路线 B（Flutter 单码双端）** | Dart + `just_audio` + QuickJS 一套出双端 | 省近一半端侧工作量，但需新装 Flutter SDK、放弃纯原生 iOS 26 体验、边播边存定制受限 | 否决 |
| **路线 C（React Native / KMP）** | RN 生态贴近 MusicFree；KMP 共享 Kotlin 逻辑 | RN 自签与原生依赖维护重；KMP 仍需双端写音频/JS 桥接，构建链偏重 | 否决 |

### 4.2 iOS 端实现路线对比（已排除无协议的 `Mac-XK/KMusic` 及 GPL-3.0 React Native 的 `MusicFree`）

| 路线 | 方案简述 | 权衡 | 结论 |
| :--- | :--- | :--- | :--- |
| **路线 1** | 纯原生 SwiftUI (iOS 26+) + `AVPlayer` + `JavaScriptCore` 沙箱 | 体积最小、零跨端桥接、后台与锁屏最稳定、易于单元测试；需维护一套精简 CommonJS + 网络/工具库垫片以兼容社区 MusicFree 插件 | **已选定**（用户确认） |
| **路线 2** | 纯原生 SwiftUI + `AVPlayer` + 隐藏 `WKWebView` 沙箱 | 自带浏览器 API（`DOMParser`/`SubtleCrypto`），但多一个独立 WebContent 进程与后台回收重建复杂度 | 否决 |
| **路线 3** | 纯原生 SwiftUI + `SFBAudioEngine` / FFmpeg 解码内核 | 通吃 OGG/APE 等冷门格式，但引入重型 C/C++ 依赖链与复杂缓冲/中断处理，超出最小实现原则 | 否决 |

交付节奏由用户确认为 **M1 → M2 → M3 分阶段推进**，共享同一套底层架构，每阶段完成后验证编译与测试并提交独立 Git commit。

---

## 5. 系统架构与核心设计

### 5.1 Monorepo 工程组织（面向 iOS 首发与未来 Android 复用）
采用「跨端共享层 + 精简 iOS App 壳 + 本地 Swift Package 核心库」结构，无需外部工程生成工具：

```text
music/
├── shared/
│   ├── protocol/              # 跨端统一数据 Schema（Track/Playlist/AudioQuality/PlatformCode）与原生桥接契约文档
│   ├── js-shims/              # 平台无关纯 ES2020 JS 启动脚本（MusicFree/LX/QT 适配层）与 MIT/BSD 工具垫片（iOS JSC 与未来 Android QuickJS 共用）
│   └── fixtures/              # 跨端共享测试夹具（Mock MusicFree/LX/QT 插件、LRC 样例、WebDAV/OpenSubsonic 响应样本）
├── ios/
│   ├── MusicApp.xcodeproj     # iOS 26 主 App Target（SwiftUI 视图、App 入口、Info.plist 后台音频声明）
│   ├── Config/                # Signing.xcconfig 模板 + gitignore 忽略的 LocalSigning.xcconfig（防止提交个人 Team ID）
│   └── Packages/MusicCore/    # 本地 Swift Package：模型、插件引擎、播放内核、缓存下载、歌词、WebDAV/OpenSubsonic、仓储（支持 swift test / xcodebuild test）
└── android/                   # 预留目录（后续放置 Kotlin + Jetpack Compose + Media3 + QuickJS 工程）
```

**跨端解耦关键约定**：
- 所有插件协议适配逻辑（CommonJS `require` 封装、`globalThis.lx` 事件路由、`globalThis.MusicPlugin` 包装、`axios` 客户端壳）均写在 `shared/js-shims/` 的纯 JS 层；宿主端（当前 iOS `JavaScriptCore`、未来 Android `QuickJS`）只需注入 3 个极简原生桥接函数：`__nativeHttpRequest`、`__nativeLog`、`__nativeGetUserVariables`，最大限度降低未来安卓端重写成本。
- `Track`、`AudioQuality`、`PlatformCode`、歌单导入导出 JSON 结构遵循 `shared/protocol/` 统一字段命名，保证后续 iOS / Android 歌单与插件配置可互通。

### 5.2 统一领域模型与音源抽象（Agent 提案）
所有音源按职责拆分为两类协议：**目录/完整音源 (`MusicSourceProvider`)**（MusicFree 插件、本地文件、WebDAV、OpenSubsonic）与 **纯直链解析器 (`MediaURLResolver`)**（LX Music / QT 脚本），UI 与播放器不感知底层实现差异：

- `PlatformCode`（标准化平台标识）：`tx`（QQ）、`wy`（网易云）、`kg`（酷狗）、`kw`（酷我）、`mg`（咪咕）、`qs`（汽水，兼容别名 `sd`）、`custom(String)`；支持将 MusicFree 插件导出的中文/英文 `platform` 名称规范化映射到平台代号，供 LX/QT 解析器匹配。
- `Track`（`Codable`, `Hashable`, `Sendable`）：
  - `id: String`（源内唯一 ID）
  - `sourceId: String`（插件 ID / `"local"` / 远端库 UUID）
  - `sourceKind: SourceKind`（`.plugin` / `.local` / `.webdav` / `.opensubsonic`）
  - `platformCode: PlatformCode?`（用于跨插件匹配 LX/QT 直链解析器）
  - `title: String`, `artist: String`, `album: String?`, `artworkURL: URL?`, `duration: TimeInterval?`
  - `rawPayload: [String: JSONValue]?`（原样保留插件返回的扩展字段，含 `songmid`/`hash`/`id` 等，透传给 MusicFree 或 LX/QT 解析器）
- `AudioQuality`（扩展音质体系，按质量从低到高排序）：
  - `q128k` (`"128k"`) | `q320k` (`"320k"`) | `flac` (`"flac"`) | `flac24bit` (`"flac24bit"`) | `hires` (`"hires"`) | `atmos` (`"atmos"`) | `atmosPlus` (`"atmos_plus"`) | `master` (`"master"`)
  - 与 MusicFree 四档双向映射：`low` ↔ `128k`、`standard` ↔ `320k`、`high` ↔ `flac`、`super` ↔ `flac24bit`/`hires`；与 QT 别名映射：`standard`→`128k`、`exhigh`→`320k`、`lossless`→`flac`、`lossless+`→`flac24bit`。
- `ResolvedMediaSource`：`url: URL`, `headers: [String: String]`, `quality: AudioQuality`, `contentLength: Int64?`, `isLocalFile: Bool`, `resolverId: String`。
- `MusicSourceProvider` 协议：
  - `capabilities: SourceCapabilities`（`search`, `resolveMedia`, `lyric`, `importSheet`, `browse`）
  - `search(query: String, page: Int, type: SearchType) async throws -> SearchPage`
  - `resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource`
  - `fetchLyric(track: Track) async throws -> LyricPayload?`
  - `importPlaylist(urlOrText: String) async throws -> ImportedPlaylist?`
  - `fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage`（M2，对应插件 `getMusicSheetInfo`）
  - `browse(path: String?) async throws -> [BrowseItem]`（用于 M3 本地目录/WebDAV/OpenSubsonic 浏览）
- `MediaURLResolver` 协议（LX / QT 实现）：
  - `resolverId: String`, `displayName: String`
  - `supportedQualitiesByPlatform: [PlatformCode: [AudioQuality]]`
  - `resolveURL(platform: PlatformCode, track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource`

### 5.3 `JavaScriptCore` 三协议插件运行时
- **隔离模型**：每个已启用插件拥有独立的 `JSVirtualMachine` + `JSContext`，运行在专有串行执行队列上（避免阻塞主线程并隔离全局污染）。
- **导入与协议自动识别 (`PluginFormatDetector`)**：
  - 导入 `.js` 脚本时自动识别协议：
    1. 检测到 `manifestVersion: 3` 或 `ceru-js@1`（CR3 澜音 v3 插件）→ 直接拒绝并给出清晰提示（建议改导入同音源的 LX 或 QT 版本）。
    2. 检测到 `globalThis.lx` / `EVENT_NAMES` → 识别为 **LX Music 协议 (`.lxMusic`)**，从顶部 JSDoc 注释解析 `@name` / `@version` / `@description` / `@author`。
    3. 检测到 `globalThis.MusicPlugin` 或 `customFetch` → 识别为 **QT 协议 (`.qtPlugin`)**，执行初始化后读取 `globalThis.MusicPlugin.info` JSON。
    4. 其余按 CommonJS 执行后校验 `module.exports.platform` 非空且至少实现一个标准方法 → 识别为 **MusicFree 协议 (`.musicFree`)**。
- **协议 1：MusicFree 运行时桥接**：
  - 包装为 `(function(exports, require, module) { ... })` 读取 `module.exports`。
  - **`userVariables` 插件配置（用户确认支持）**：解析 `userVariables: [{ key, name, hint }]`，在「源管理 → 插件配置」生成表单，按 `<pluginId>/<key>` 存 Keychain，向 `JSContext` 注入只读 `env.getUserVariables()` 与 `env.os = "ios"`。
  - **内置 `require` 兼容层**（MIT/BSD 许可纯 JS 资源打包进 Bundle）：`axios`（桥接 `URLSession`，仅允许 `http`/`https`）、`crypto-js`、`dayjs`、`qs`、`he`、`Buffer` 轻量实现、基础 HTML 解析器（`cheerio` 兼容入口）。
- **协议 2：LX Music (`globalThis.lx`) 运行时桥接**：
  - 向隔离 `JSContext` 注入 `globalThis.lx`（并同步挂全局别名 `lx`）：
    - `EVENT_NAMES = { inited: "inited", request: "request", updateAlert: "updateAlert" }`
    - `env = "mobile"`，`version = "2.0.0"`
    - `request(url, options, callback)`：桥接原生 `URLSession`，支持 `method`、`headers`、`body`/`form`/`formData`、`timeout`、`follow_max`（重定向次数限制），回调 `(err, { statusCode, status, headers, body })`（响应体为有效 JSON 时自动反序列化为 JS 对象，兼顾原始字符串容错）。
    - `on(eventName, handler)`：注册 `EVENT_NAMES.request` 处理函数。
    - `send(eventName, data)`：捕获 `EVENT_NAMES.inited` 中声明的 `sources`（平台列表与各平台支持的 `qualitys` 数组）；`updateAlert` 记录为非阻塞更新通知日志。
    - `utils`：提供基础 `buffer` / `crypto`（MD5/AES/Base64）与 `console.group`/`console.groupEnd` 空实现防止脚本报错。
  - 解析直链时调用 `request` 回调，传入 `{ action: "musicUrl", source: platformCode, info: { type: quality.rawValue, musicInfo } }`（`musicInfo` 合并 `id`/`songmid`/`hash`/`name`/`singer`），接收 `Promise<String>` 音频 URL。
- **协议 3：QT (`globalThis.MusicPlugin`) 运行时桥接**：
  - 向隔离 `JSContext` 注入全局 `customFetch(url, options) -> Promise<String>`（桥接原生 `URLSession`，返回原始响应文本供插件 `JSON.parse`）。
  - 执行脚本后读取 `globalThis.MusicPlugin.info` 获取 `uid`/`name`/`version`/`description`/`support`；解析直链时调用 `globalThis.MusicPlugin.getMusicUrl(source, songId, quality)` 返回 `Promise<String>`。
- **通用运行时与安全脱敏（Agent 决策）**：
  - 全局补齐：`setTimeout`/`clearTimeout`、`atob`/`btoa`、`URL`/`URLSearchParams`、`TextEncoder`/`TextDecoder`、`console.*`（重定向至插件内存环形日志，写入前自动对 `key`/`apiKey`/`vkey`/`token`/`sign`/`X-API-Key`/`X-Request-Key`/`Authorization` 脱敏）。
  - 异步超时：所有 JS `Promise` 调用统一桥接为 Swift `CheckedContinuation`，设 15 秒硬超时并取消底层 `URLSessionTask`；单插件阻塞仅隔离该插件串行队列，不影响宿主及其他插件。
  - 插件管理：支持单文件 URL 导入、MusicFree 订阅 JSON 批量导入、以及本地 `.js` 文件导入（适配用户从「文件」直接导入本地 LX/QT/MusicFree 脚本）；脚本正文存 `Application Support/Plugins/<id>.js`，元数据存 `SwiftData`。

### 5.4 音频播放、系统集成与缓存/离线
- **播放内核 (`AudioPlayerService`, `@Observable`, `@MainActor`)**：
  - 使用 `AVPlayer` + `AVAudioSession`（`.playback` 类别）。
  - 通过 `AVURLAsset(url:options: ["AVURLAssetHTTPHeaderFieldsKey": headers])` 透传插件或 WebDAV 所需的 `Referer`/`User-Agent`/`Authorization` 等请求头。
  - 队列管理：支持顺序播放、列表循环、单曲循环、随机播放，队列与当前曲目进度持久化到本地，冷启动可恢复。
  - 系统集成：`MPNowPlayingInfoCenter`（曲名、歌手、专辑、封面图、总时长、当前进度、速率）+ `MPRemoteCommandCenter`（播放/暂停/切歌/进度条拖动）+ 音频中断恢复与耳机拔出自动暂停。
- **音质切换、双层解析与自动换源兜底（M1 基础 + M2 完整降级）**：
  - 播放解析优先级：`已离线下载本地文件` → `完整流式缓存文件` → `已启用的 LX/QT 解析源（按用户优先级匹配 track.platformCode）` → `原目录插件 getMediaSource`（可在「源管理」中调整解析源优先级或开关「优先使用独立解析源」）。
  - 用户可在设置中指定默认音质，也可在播放页针对当前歌曲切换音质。
  - 若目标音质解析返回空、403/429 限流或音频加载失败，优先在同一解析源支持的音质列表内按 `master → atmos_plus → atmos → hires → flac24bit → flac → 320k → 128k` 向下降级重试；若仍失败则自动切换至下一个匹配该平台的已启用解析源，并记录最终命中音源与音质。
- **离线下载与边播边存（M2，边界由 Agent 决策）**：
  - 播放解析优先级：`已离线下载本地文件` → `完整流式缓存文件` → `实时 resolveMedia 网络播放`。
  - **跨源统一覆盖**：离线下载与流式缓存通过 `MusicSourceProvider.resolveMedia` 统一覆盖 JS 插件、WebDAV 与 OpenSubsonic（每次发起下载或重拉缓存时实时解析最新直链与鉴权 Header/加盐 Token，避免持久化即将过期的签名 URL）。
  - **主动离线下载 (`DownloadManager`)**：携带最新音源请求头经前台 `URLSession` 并发队列（默认并发 2）下载至 `Application Support/Downloads/<hash>.<ext>`，支持暂停/取消/删除，应用挂起时暂停并在回到前台后恢复，元数据写入 `SwiftData`。
  - **边播边存 (`StreamCacheManager`)**：对有确定长度的常规单文件音频流，通过自定义 scheme（`music-cache://`）配合 `AVAssetResourceLoaderDelegate` 边播边落盘，支持 Seek 范围请求与可配置容量上限（默认 1 GB）的 LRU 清理。
  - **HLS 与无长度流降级**：若 `resolveMedia` 返回 HLS（`.m3u8`）或服务端未返回 `Content-Length` 的分块流，自动绕过 `StreamCacheManager` 直连 `AVURLAsset` 播放，且 v1 禁止加入单文件离线下载队列（UI 明确提示不支持离线）。

### 5.5 歌词解析与展示
- `LRCParser` 解析标准时间戳 `[mm:ss.xx]` / `[mm:ss.xxx]`、一行多时间戳（如副歌复用）、`[offset:±ms]` 偏移量。
- 若插件返回 `tlyric`（翻译歌词），按时间戳与主歌词逐行对齐（允许 ≤50ms 误差匹配）。
- 播放页开启歌词视图时，通过 100ms 周期观察器驱动二分查找高亮行并平滑自动滚动，支持点击歌词行跳转进度。

### 5.6 本地文件与远端曲库（M3）
- **本地音频 (`LocalLibraryProvider`，活目录与 iCloud 策略由 Agent 决策)**：
  - 通过 `.fileImporter` 导入单曲文件或整个文件夹（支持 Files / iCloud Drive）。
  - 单曲保存文件级安全作用域书签（`LocalTrackRecord`）；文件夹保存目录级活书签（`LocalFolderRecord`），在 `browse(path:)` 与刷新时实时遍历目录，自动反映新增/删除文件并清理失效书签。
  - 访问时成对调用 `startAccessingSecurityScopedResource()` / `stopAccessingSecurityScopedResource()`；若遇到被系统本地清理的 iCloud Drive 云端占位文件，自动调用 `FileManager.default.startDownloadingUbiquitousItem(at:)` 并在 UI 显示下载状态。
  - 使用 `AVURLAsset.load(.commonMetadata)` 提取标题、歌手、专辑、时长与内嵌封面（无元数据时回退文件名）。
- **WebDAV (`WebDAVProvider`)**：
  - 配置项：服务地址、基础路径、用户名、密码（密码存 Keychain）。
  - 通过 `PROPFIND`（`Depth: 1`）解析标准 DAV XML 响应（`XMLParser` 原生解析，零额外依赖），按目录浏览并过滤支持的音频扩展名，播放时通过自定义 `Authorization` 请求头直连串流。
- **OpenSubsonic (`OpenSubsonicProvider`)**：
  - 配置项：服务地址、用户名、密码（密码存 Keychain）。
  - 对接 OpenSubsonic / Subsonic REST API v1.16+（`ping`、`search3`、`getAlbumList2`、`getAlbum`、`getPlaylists`、`getPlaylist`、`stream`、`getCoverArt`、`getLyricsBySongId`），采用标准加盐 MD5 Token 鉴权（`s=<randomSalt>&t=md5(password+salt)&f=json`），绝不在 URL 中明文传输密码。

### 5.7 数据持久化（Agent 提案）
- **`SwiftData` 模型**：
  - `InstalledPluginRecord`（插件元信息、协议类型 `musicFree`/`lxMusic`/`qtPlugin`、支持平台与音质能力快照、启停状态、解析优先级排序、订阅源 URL）
  - `FavoriteTrackRecord`（收藏歌曲快照）
  - `UserPlaylistRecord`（自建/导入歌单及有序曲目列表）
  - `DownloadedTrackRecord`（离线文件路径、音质、大小、下载时间）
  - `LocalTrackRecord`（单曲本地音频书签数据、缓存元数据）
  - `LocalFolderRecord`（已挂载本地/iCloud 文件夹活书签、显示名称、上次扫描时间）
  - `RemoteSourceRecord`（WebDAV / OpenSubsonic 名称、类型、BaseURL、用户名；敏感凭据仅存 Keychain）
  - `PlaybackStateRecord`（上次队列、索引、播放模式、进度）
- **Keychain 封装 (`KeychainStore`)**：使用系统 `Security` 框架（`kSecClassGenericPassword`），按 `sourceId` 隔离存取远端源密码。

### 5.8 界面信息架构（SwiftUI iOS 26）
- 底部 3 个主 Tab + 悬浮迷你播放条（点击展开全屏播放页）：
  1. **曲库**：收藏、自建歌单（含「从链接导入歌单」入口）、本地音乐、已下载、WebDAV / OpenSubsonic 远端库。
  2. **搜索**：聚合搜索框、按已启用插件/远端源分组切换、分页加载（M1 单曲搜索；M2 扩展歌单搜索与远端歌单详情页）、快捷操作（下一首播放、收藏、加入歌单、下载）。
  3. **源管理**：JS 插件列表（导入/订阅更新/启停/`userVariables` 配置表单/查看运行日志）、远端库账号配置、音质与缓存清理设置。
- **全屏播放页**：封面模糊背景、播放控制、进度条、音质指示与切换菜单、播放队列弹窗、点击封面切换 LRC（含翻译）滚动歌词。

---

## 6. 里程碑验收标准

- **M1 验收**：在 iOS 26 模拟器与真机均可编译运行；可自动识别并导入测试用 MusicFree 插件及 LX Music (`globalThis.lx`) / QT (`globalThis.MusicPlugin`) 解析脚本，完成单曲搜索、经 LX/QT 或 MusicFree 解析直链播放（含自定义 Header 与失败自动换源）、后台持续播放、锁屏切歌、LRC 歌词同步滚动、收藏与自建歌单；日志脱敏无卡密泄露；`MusicCore` 单元测试全绿。
- **M2 验收**：可通过插件 `importMusicSheet` 导入歌单；支持音质切换并在高音质失败时自动降级；可下载离线音频并在断网环境下正常播放；边播边存缓存命中且遵循容量上限清理。
- **M3 验收**：可从系统「文件」导入本地音频并读取元数据/封面播放；可配置并浏览/播放 WebDAV 目录音频与 OpenSubsonic 曲库，凭据仅存 Keychain 且通过连通性测试。

---

## 7. 留给实现阶段决定的细节

以下实现细节由开发阶段按最小实现原则自行决策，无需再次打断确认：
- 具体的 SwiftUI 间距、字体层级、动画曲线与 SF Symbols 图标选型。
- `SwiftData` 内部关系建模方式（关联实体 vs JSON 快照编码）。
- 纯 JS 垫片（`crypto-js` / `dayjs` / `qs` / `he` / HTML 解析器）的具体版本号与打包脚本位置。
- `AVAssetResourceLoaderDelegate` 分块缓存的 chunk 大小与本地索引格式。
- 单元测试所使用的 Mock 插件与 Mock HTTP/WebDAV/OpenSubsonic 夹具实现。
