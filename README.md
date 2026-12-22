# 欣然 (Music)

面向个人自签使用的多端原生插件化音乐播放器（当前以 **iOS** 为主力端）。应用本体采用「纯净播放器外壳 + 标准化外部音源协议」架构，不内置任何商业音乐平台抓取脚本或鉴权绕过逻辑。

## 目录结构

- `ios/`：iOS 26.0+ 主应用（`MusicApp`）、核心包（`Packages/MusicCore`）、小组件与灵动岛（`MusicWidgetExtension`）、分享扩展（`MusicShareExtension`）
- `shared/`：跨端共享的 JS 运行时垫片（`js-shims/`）、协议规范（`protocol/schema.md`）与测试夹具（`fixtures/`）
- `macos/`：macOS 菜单栏伴侣应用（`MusicMenuBar`）
- `android/`：Android 原生客户端（Kotlin + Jetpack Compose + QuickJS + Media3）
- `docs/`：设计文档与里程碑规划

## 支持的音源与曲库

- **外部 JS 插件（三协议自动识别）**：
  - **MusicFree 协议**：目录搜索、歌单、歌词与播放源
  - **LX Music 协议（`globalThis.lx`）**：多平台高音质直链解析与换源兜底
  - **QT 协议（`globalThis.MusicPlugin`）**：多平台直链解析
- **本地与自托管曲库**：本地音频文件/文件夹（Files / iCloud Drive）、WebDAV、OpenSubsonic（支持双向同步）与局域网 PIN 保护 Wi-Fi 传歌

## iOS 本机构建与自签

### 1. 配置个人签名（可选，已加入 `.gitignore`）
新建 `ios/Config/LocalSigning.xcconfig` 覆盖签名参数：

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = com.yourname.music
APP_GROUP_IDENTIFIER = group.com.yourname.music
// 免费 7 天个人签名如不支持 App Group，可取消下面注释：
// CODE_SIGN_ENTITLEMENTS =
```

实体黑胶标签读写需要主应用的签名描述文件支持 NFC Tag Reading 和 App Group。具备这两项能力时，在上述本地配置中加入 `MusicApp_ENTITLEMENTS = Config/MusicAppNFC.entitlements`，保留扩展原有的签名配置。默认自签包可以使用黑胶二维码，未启用 NFC 时无需增加这项配置。

### 2. 运行核心单元测试

```bash
swift test --package-path ios/Packages/MusicCore
```

> **本机若报 `sandbox-exec: sandbox_apply: Operation not permitted`**：说明执行环境禁用了 `sandbox-exec`，需改为
> `swift test --package-path ios/Packages/MusicCore --disable-sandbox`。

### 2.1 本地构建（模拟器）

```bash
xcodebuild -project ios/MusicApp.xcodeproj \
  -scheme MusicApp \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' \
  -derivedDataPath /tmp/music-dd \
  -IDEPackageSupportDisableManifestSandbox=1 \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  build
```

上面两个沙箱参数在**禁用 `sandbox-exec` 的环境下是必需的**，否则会分别导致：

| 现象 | 原因 | 参数 |
| :--- | :--- | :--- |
| `Could not resolve package dependencies` | SwiftPM 解析依赖需沙箱 | `-IDEPackageSupportDisableManifestSandbox=1` |
| 所有 `@Observable`/`@Model` 报 `swift-plugin-server produced malformed response` | 宏展开插件进程启动失败 | `OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'` |

第二种报错会指向业务代码行，但**代码本身没有错**，加参数即可通过。若环境正常（`sandbox-exec` 可用），这两个参数可省略。

安装并启动到模拟器：

```bash
xcrun simctl install booted /tmp/music-dd/Build/Products/Debug-iphonesimulator/MusicApp.app
xcrun simctl launch booted com.hjz101.music
```

### 3. 打包未签名 `.ipa`（适用于 AltStore / SideStore / Sideloadly）

```bash
xcodebuild -project ios/MusicApp.xcodeproj \
  -scheme MusicApp \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/MusicApp.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  -IDEPackageSupportDisableManifestSandbox=1 \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  archive

rm -rf build/Payload build/MusicApp.ipa
mkdir -p build/Payload
cp -R build/MusicApp.xcarchive/Products/Applications/MusicApp.app build/Payload/
(cd build && zip -r -9 MusicApp.ipa Payload)
```

> 归档同样受 `sandbox-exec` 限制影响，因此上面也带了那两个参数。

## 自动构建（GitHub Actions）

仓库已包含 `.github/workflows/ios-ipa.yml`：每次推送到 `main` 或打 `v*` 标签时会自动运行 `MusicCore` 单元测试并产出未签名 `MusicApp.ipa`，可在 GitHub 页面的 **Actions → Artifacts** 或 **Releases** 中直接下载。
