# Music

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

### 2. 运行核心单元测试

```bash
swift test --package-path ios/Packages/MusicCore
```

### 3. 打包未签名 `.ipa`（适用于 AltStore / SideStore / Sideloadly）

```bash
xcodebuild -project ios/MusicApp.xcodeproj \
  -scheme MusicApp \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/MusicApp.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  archive

rm -rf build/Payload build/MusicApp.ipa
mkdir -p build/Payload
cp -R build/MusicApp.xcarchive/Products/Applications/MusicApp.app build/Payload/
(cd build && zip -r -9 MusicApp.ipa Payload)
```

## 自动构建（GitHub Actions）

仓库已包含 `.github/workflows/ios-ipa.yml`：每次推送到 `main` 或打 `v*` 标签时会自动运行 `MusicCore` 单元测试并产出未签名 `MusicApp.ipa`，可在 GitHub 页面的 **Actions → Artifacts** 或 **Releases** 中直接下载。
