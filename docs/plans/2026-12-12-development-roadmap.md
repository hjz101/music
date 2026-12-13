# 后续开发路线（基于 2026-12-12 全量代码体检）

> 本文档基于对仓库的实际测量结果（非主观判断），所有数字可复现。

---

## 一、现状体检数据

### 1.1 代码规模

| 端 | 代码行数 | 文件数 | 状态 |
| :--- | ---: | ---: | :--- |
| iOS 主应用（MusicApp 壳层） | 18,257 | — | 功能完整 |
| iOS 核心包（MusicCore） | 18,540 | 123 | 功能完整 |
| iOS 小组件 + 分享扩展 | 885 | — | 功能完整 |
| **iOS 合计** | **46,875** | — | **可交付** |
| Android（Kotlin + Compose） | 2,626 | 14 | **单页骨架** |
| macOS（菜单栏伴侣） | 914 | 3 | 遥控壳 |

### 1.2 质量基线（实测）

- `swift test --package-path ios/Packages/MusicCore` → **233 个用例 / 64 个套件全部通过**
- 测试代码 9,086 行，测试/生产代码比 **19.4%**
- 全仓库 `TODO / FIXME / HACK` 计数：**0**
- 提交历史：85 个提交，**19 个 `fix(...)` 提交（22%）**
- 其中 **14 个 "Review Regression" 套件、68 个用例（占 29%）** 是评审后补的回归测试

> **⚠ 测试存在偶发失败（flaky）**
> 同一份代码、同一条命令连续运行 11 次：**10 次全绿，1 次报告 1 个 issue**（未能捕获到具体用例名，后续 6 连跑均通过）。
> 疑似与并发/时序相关（套件中有大量 `AVPlayer`、下载并发、静音检测的异步断言）。
> 影响：CI 中会出现"无代码改动却红"的情况，容易让人忽略真实失败。
> 建议：M17 中定位并修复，或对该用例加 `retry` 策略；在定位前**不要把测试红绿当作唯一质量门禁**。

### 1.3 工程化短板（实测）

| 项目 | 现状 |
| :--- | :--- |
| UI 自动化测试 | **无**（无 UITest target、无 xctestplan） |
| 本地化 | **无**（无 `.lproj`；约 1,100 处中文硬编码，Views 目录 922 行含中文） |
| 无障碍标记 | 仅 12 处 `accessibilityLabel`（对比 18,257 行 UI 代码） |
| 崩溃/性能上报 | **无**（无 Crashlytics / Sentry / MetricKit） |
| Lint / 格式化 | **无**（无 SwiftLint / SwiftFormat / .editorconfig） |
| CI 覆盖 | **仅 iOS**（`.github/workflows/ios-ipa.yml`），Android 无 CI |

### 1.4 文档与实现脱节（关键问题）

- `docs/superpowers/` 下只有 **M1 / M2 / M3** 三份计划书与一份设计 spec
- 代码实际推进到 **M16**，**M4–M16 共 13 个里程碑零文档**
- **设计文档声明的「非目标」已被代码突破**：
  - 文档第 45 行：「不支持实时音频 DSP/均衡器（EQ）」→ 实际 `AudioEqualizer.swift` **1,069 行**
  - 文档第 46 行：「不支持 macOS 界面适配」→ 实际 `macos/MusicMenuBar` 已实现
  - 另新增：无损转码器（260 行）、频谱可视化、PiP 歌词、番茄钟、听歌热力图

### 1.6 本机构建阻塞：`sandbox-exec` 被系统禁止

实测本机执行上下文中 `sandbox-exec` 无法申请权限：

```
sandbox-exec: sandbox_apply: Operation not permitted
```

这在两处直接阻断构建：

1. **SwiftPM 解析依赖** → `Could not resolve package dependencies`
2. **Swift 宏展开**（更隐蔽）→ 所有 `@Observable` / `@Model` 报
   `external macro implementation type 'ObservationMacros.ObservableMacro' could not be found ... swift-plugin-server produced malformed response`

第 2 点极具误导性：报错指向业务代码行（如 `LocalLibraryManager.swift:173`），但**代码本身完全正确**，是 `swift-plugin-server` 启动失败。用一个 `@Observable class Foo {}` 的最小样本也能稳定复现。

**解决办法**（两个参数缺一不可）：

| 问题 | 参数 |
| :--- | :--- |
| SwiftPM 依赖解析 | `-IDEPackageSupportDisableManifestSandbox=1` |
| Swift 宏展开 | `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'` |

纯 `swiftc` 场景同理，加 `-Xfrontend -disable-sandbox` 即可让 `@Observable` 通过 typecheck。

> 建议：把这两条固化进 `README.md` 或一个 `Makefile`/脚本，避免每次构建重新踩坑。

### 1.5 复杂度热点（单文件过大）

| 文件 | 行数 | 问题 |
| :--- | ---: | :--- |
| `Views/SourcesView.swift` | 1,660 | 设置页塞了 30+ 方法（插件/远端源/订阅/备份/缓存/换图标） |
| `Playback/AudioPlayerService.swift` | 1,566 | 51 个方法/属性，God Object |
| `Views/LibraryView.swift` | 1,232 | 曲库页含查重/歌单运算/迁移入口 |
| `AppEnvironment.swift` | 1,115 | 43 个方法/属性，全局仓储 |

### 1.7 开发节奏

- 时间跨度：**2026-12-10 21:05 → 12-12 14:44（约 42 小时）**
- 产出：85 个提交、46,875 行 Swift、233 个测试
- 推断：高强度 AI 辅助开发，**功能速度远超稳定速度**

---

## 二、三个结构性风险（按严重度排序）

### 验证进展（2026-12-12 补记）

**iOS 构建已验证成功。** 用带两个沙箱绕过参数的 `xcodebuild` 命令构建通过，产物 39MB，含 Widget/Share 两个扩展且均通过嵌入校验；安装到 iPhone 18 Pro Max 模拟器正常启动，界面完整渲染，无业务错误日志、无 MusicApp 崩溃报告。

由此确认：**代码基线是可编译、可运行的**（此前 `ios/build/` 也有 12-11 21:00 打包的 15MB 未签名 IPA 佐证）。但这不等于真机验收通过——模拟器无法覆盖自签、后台回收、真实网络与插件异常等场景，P0 仍必须做。

构建命令（本机必需两个参数，原因见 1.7 节）：

```bash
xcodebuild -project ios/MusicApp.xcodeproj -scheme MusicApp \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' \
  -derivedDataPath /tmp/music-dd \
  -IDEPackageSupportDisableManifestSandbox=1 \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' build
```

### 风险 1（最高）：46,875 行代码从未在真机上系统验证

233 个单元测试全部是 `MusicCore` 的**逻辑层**测试，而 **18,257 行 UI 壳层零测试覆盖**。

单元测试绿 ≠ App 能用。这个项目的真实失败模式不是"函数返回错值"，而是：

- 真机自签后 App Group 不可用 → 小组件/分享扩展取不到数据（README 已提示免费签名可能不支持 App Group，但无降级验证）
- 后台音频在锁屏 / 系统回收后被切断
- 第三方 JS 插件在 `JavaScriptCore` 内同步死循环 → 整个插件队列卡死（设计文档第 69 行已承认无法强杀）
- 分享扩展在内存受限时被系统 kill
- 45 个 UI 文件中有 15,000 行从未被人眼在真机上看过一遍

**结论：现在最缺的不是功能，是一份真机验收清单。**

### 风险 2（高）：13 个里程碑的决策理由全部丢失

M4–M16 的功能（EQ、频谱、PiP、番茄钟、转码器、Wi-Fi 传歌、听歌统计……）**没有任何设计文档**。

后果：
- 一个月后你自己也不知道「为什么用 10 段 EQ 而不是系统 `AVAudioUnitEQ` 的默认配置」
- 无法判断某项功能是否值得维护，只能全量保留
- 任何重构都可能踩到未记录的约束（例如 AudioEqualizer 1069 行里必然有踩过的坑）

设计文档的「非目标」已被突破，说明该文档**已失去约束力**——留着比删掉更危险，因为新人（或未来的你）会照它做事。

### 风险 3（中）：跨端战略已经实际分叉

`shared/` 层（JS 垫片 + 协议 + 夹具）是可复用资产，Android 客户端的存在证明了这层可移植。

但 **Android 只有 2,626 行 = iOS 的 5.6%**，且 UI 是单文件 677 行的单页骨架。要追平 iOS 的 16 个里程碑，需再写约 **35,000–40,000 行 Kotlin**，并永久承担双端维护成本。

这不是"再补一补"，这是**第二个完整项目的工作量**。

---

## 三、后续开发路线

### 决策分叉（必须先定，否则下面都是空谈）

| | 方案 A：iOS 单端深耕 | 方案 B：Android 追平 |
| :--- | :--- | :--- |
| 投入 | 全部精力打磨 iOS | 3.5–4 万行 Kotlin 重写 |
| 收益 | 单端体验做到极致，可长期自用 | 双端可用 |
| 风险 | Android 端长期停在骨架 | 双端都半成品；无测试覆盖的 Android 会更糟 |
| 适配场景 | **个人自签、iPhone 为主力端（README 已声明）** | 有明确 Android 主力设备需求 |

**建议方案 A**。理由：本项目定位是「个人自签使用」（README 第 3 行），不是商业产品；Android 端的价值在**证明 shared 层可移植**，这个目标**已经达成**，继续投入边际收益极低。

Android 端建议**冻结在骨架状态**，仅做两件事：修致命 bug、保持能编译。等真有 Android 主力机需求时再重启。

---

### P0：真机验收（本周，最高优先级）

**目标**：把 46,875 行代码从"测试通过"推进到"我敢天天用"。

1. **真机自签安装**，走通 README 的未签名 IPA 流程（AltStore / SideStore）
2. **建一份真机验收清单**（见第四节），逐项手测并记录
3. **优先验证 4 条易崩链路**：
   - 后台播放 + 锁屏切歌 + 耳机拔出
   - 三协议插件导入（MusicFree / LX / QT）→ 搜索 → 解析 → 播放
   - 免费签名（无 App Group）降级路径：小组件/分享扩展是否会崩
   - 恶意/异常插件：`mock-hung.js`（`shared/fixtures/` 已有夹具）导入后是否拖死整个 App
4. **加最小可观测性**：接 `MetricKit`（系统原生、零依赖、符合 AGENTS.md 最小实现原则），收集崩溃与卡顿。**不要引入 Crashlytics/Sentry**——自签 App 用不上第三方崩溃后台。

**完成标准**：连续 3 天作为日常播放器使用，无阻断性崩溃。

### P1：补齐决策记录（P0 之后，1–2 天）

不要求补 13 份完整设计文档（那是过度工程）。只补两份**高信息密度**文件：

1. **`docs/ARCHITECTURE.md`**（单页）
   - 当前真实架构：三协议运行时 / 双层解析调度 / 音源抽象 / 数据持久化
   - 分层依赖图：`View → AppEnvironment → MusicCore`
   - 各模块职责一句话

2. **`docs/DECISIONS.md`**（ADR 清单，每条 3–5 行）
   - 只记「为什么这样选」，不记「怎么做的」
   - 必记条目：EQ 用自研 1069 行而非 `AVAudioUnitEQ` 直连的原因；`AVQueuePlayer` 无缝切换的实现约束；插件 15 秒超时与队列隔离的边界；离线缓存 LRU 与边播边存的优先级规则
   - 每条格式：`决策 / 背景 / 被否方案 / 代价`

3. **修正设计文档**：把第 45–46 行的「非目标」改成已实现项，或明确标注「v1 非目标，已在 M14/M16 突破」。**不能让文档和代码互相矛盾。**

### P2：偿还复杂度债（按需，不紧急）

仅在**下次要改这些文件时**顺手做，不做独立重构专项：

| 目标 | 做法 | 触发时机 |
| :--- | :--- | :--- |
| `SourcesView.swift` 1,660 行 | 按业务切 4 个子 View：插件 / 远端源 / 订阅 / 备份 | 下次加设置项时 |
| `AudioPlayerService.swift` 1,566 行 | 抽出 `ResolutionCoordinator`（解析调度）+ `PreloadCoordinator`（预加载） | 下次改编排逻辑时 |
| 约 1,100 处中文硬编码 | 若确定只自己用 → **不做**；若考虑英文 → 一次性抽 `Localizable.strings` | 有明确多语言需求时 |

**注意**：这三项都不该现在做。P0 没完成前重构是浪费时间——你可能重构完发现某个功能本来就要砍。

### P3：可选增强（明确排除）

以下是**不建议做**的，列出来是为了避免以后反复纠结：

- ❌ Android 功能追平（见决策分叉）
- ❌ 上架 App Store（本项目依赖第三方音源插件，过不了审核，设计文档已声明非目标）
- ❌ watchOS / CarPlay 适配（设计文档已列非目标，且自签权限受限）
- ❌ 云端账号同步（自签场景无服务端，且涉及隐私合规）
- ❌ 引入第三方崩溃/分析 SDK（违反最小依赖原则，自签无收益）
- ❌ Flutter / KMP 重写（双端已各自原生，重写成本 > 收益）

---

## 四、真机验收清单（P0 交付物）

### 4.1 播放核心
- [ ] 本地音频（Files / iCloud Drive）导入 → 元数据与封面正确 → 播放
- [ ] `iCloud` 云端占位文件自动下载后播放
- [ ] 三协议插件导入：MusicFree / LX / QT 各 1 个，自动识别协议类型
- [ ] 搜索 → 解析直链 → 播放（含自定义 Header）
- [ ] 高音质解析失败 → 自动降级 → 自动换源
- [ ] 后台播放持续 30 分钟不中断
- [ ] 锁屏 / 控制中心切歌、进度拖动
- [ ] 耳机拔出 → 暂停；音频中断（来电）→ 恢复
- [ ] 无缝切歌（`AVQueuePlayer` 交接）无爆音、无静默

### 4.2 稳定性与安全
- [ ] 导入 `shared/fixtures/mock-hung.js`（同步死循环）→ App 不崩溃、其他插件可用
- [ ] 导入 `mock-cr3.js` → 给出明确拒绝提示，不静默失败
- [ ] 插件日志脱敏：URL 中 `key/token/sign/vkey` 与 `Authorization` 头**不可见**
- [ ] WebDAV / OpenSubsonic 密码仅存 Keychain（检查 `SwiftData` 无明文）
- [ ] Wi-Fi 传歌服务：非局域网设备无法访问；PIN 错误拒绝

### 4.3 自签边界
- [ ] 免费签名（**无 App Group**）安装 → App 主功能正常、不崩溃
- [ ] 有 App Group：小组件 / 灵动岛 / 分享扩展正常
- [ ] 7 天签名过期后重装，数据（曲库/歌单/插件）不丢

### 4.4 曲库与生态
- [ ] 收藏 / 自建歌单 / 播放队列持久化（杀进程重启后恢复）
- [ ] 歌单导入（插件 `importMusicSheet` + 链接导入）
- [ ] 离线下载 → 飞行模式播放
- [ ] 边播边存缓存命中 + 容量上限清理生效
- [ ] WebDAV 浏览/串流；OpenSubsonic 搜索/播放/双向同步

### 4.5 特色功能抽查（M14–M16 无文档，重点抽查）
- [ ] EQ 10 段 + AutoEQ 耳机配置生效且不爆音
- [ ] ReplayGain 响度归一化
- [ ] 频谱可视化（含后台休眠）
- [ ] PiP 悬浮歌词
- [ ] 睡眠定时淡出
- [ ] 番茄钟
- [ ] 听歌统计 / 热力图 / 年度回顾海报导出
- [ ] Wi-Fi 传歌上传大文件不断流

---

## 五、建议的下一里程碑（M17）

若 P0 验收完成，建议 M17 定义为 **「稳定性与可维护性」**，而非新功能：

| 项 | 内容 | 验收 |
| :--- | :--- | :--- |
| M17.1 | MetricKit 崩溃/卡顿采集 + 本地日志导出 | 能导出最近 30 天崩溃报告 |
| M17.2 | 真机验收清单固化为 `docs/QA-CHECKLIST.md` | 清单可复用 |
| M17.3 | `ARCHITECTURE.md` + `DECISIONS.md` 落地 | 13 个里程碑决策可追溯 |
| M17.4 | 设计文档「非目标」与实现对齐 | 文档无矛盾 |
| M17.5 | `AudioPlayerService` 抽出 2 个 Coordinator | 行数降 30%，233 测试仍全绿 |
| M17.6 | Android CI（仅编译 + 单测门禁），保持骨架可编译 | CI 绿灯 |
| M17.7 | 定位并修复测试偶发失败（约 9% 运行概率） | 连续 20 次运行全绿 |

**M17 的核心原则：不加新功能。**

原因：42 小时内堆了 16 个里程碑、46,875 行代码，功能密度已经过高而验证密度过低。此时继续加功能，边际价值为负——每新增 1,000 行都在放大未验证的风险面。

---

## 六、下一步

1. 先做 **P0 真机验收**，把第四节清单跑一遍
2. 验收中发现的每个问题，按「阻断 / 严重 / 一般」分级，阻断项立即修
3. 验收通过后进入 **M17 稳定性里程碑**
4. 一个月后回来做一次**健康度检查**：崩溃率、卡顿、缓存命中、启动耗时
