# M1 Core iOS Music Player Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build M1 of the multi-source iOS 26 music player — monorepo scaffold (`shared/` + `ios/`), three-protocol `JavaScriptCore` plugin runtime (MusicFree + LX Music + QT), dual-layer playback resolution with failover, `AVPlayer` audio engine with background/Lock Screen controls, LRC lyrics, persistence, and SwiftUI 3-tab app.

**Architecture:** All non-UI domain logic lives in local Swift Package `ios/Packages/MusicCore` (cross-compilable on macOS for fast `swift test` and iOS 26 for `xcodebuild`). Platform-agnostic JS protocol bootstraps and shims live in `shared/js-shims/` so iOS `JavaScriptCore` (and future Android `QuickJS`) only bridge three native functions (`__nativeHttpRequest`, `__nativeLog`, `__nativeGetUserVariables`). `ios/MusicApp.xcodeproj` is a thin SwiftUI shell linking `MusicCore`.

**Tech Stack:** Swift 6.4, SwiftUI (iOS 26.0+), `AVFoundation`, `MediaPlayer`, `JavaScriptCore`, `SwiftData`, `Security` (Keychain), `CryptoKit`, `Swift Testing` / `XCTest`.

**Spec:** `docs/superpowers/specs/2026-12-10-ios-music-player-design.md`

## Global Constraints

- Deployment target: `iOS 26.0+` (Xcode 27.2 / iOS 27.2 SDK / Swift 6.4 strict concurrency).
- Distribution: Personal sideloading only — only `UIBackgroundModes: audio` and Files access; no CloudKit, Push Notifications, or paid-only entitlements.
- Public repo hygiene: Never commit personal Team ID (`ios/Config/LocalSigning.xcconfig` gitignored), paid plugin scripts, API keys, or non-MIT/Apache/BSD third-party code.
- Network & security: ATS allows `http://` (`NSAllowsArbitraryLoads = true`, `NSAllowsLocalNetworking = true`) without bypassing TLS verification; JS HTTP bridge allows only `http`/`https` schemes; 15s async timeout per JS call; Keychain-only storage for plugin `userVariables`.
- No built-in commercial streaming platform scrapers, cookies, or DRM bypass; reject `ceru-js@1` (`manifestVersion: 3`) plugins with an explicit error message.
- Keep M1 strictly scoped: M2 (`sheet` search, `getMusicSheetInfo`, `importMusicSheet`, `DownloadManager`, `StreamCacheManager`) and M3 (local files/folders, WebDAV, OpenSubsonic) will have their own follow-up plans after M1 ships.

## Review Focus

1. **Non-JSON / HTML error response (HTTP 429/403/502) to LX or QT plugin:** Must not crash JS parsing; returns typed plugin error and triggers failover to next enabled resolver (pinned in Task 3 & Task 4).
2. **Verbose plugin logging sensitive credentials (`key`, `apiKey`, `token`, `sign`, `vkey`, `X-API-Key`, `X-Request-Key`, `Authorization`, `CERU_KEY-...`):** `LogRedactor` scrubs both URL query parameters and key/header values before writing to diagnostic ring buffer (pinned in Task 1 & Task 3).
3. **Chinese/mixed MusicFree platform names (e.g. `"QQ音乐"`, `"网易云音乐"`, `"汽水音乐"`) played via LX/QT resolvers expecting `"tx"`/`"wy"`/`"qs"` and `songmid`/`hash`:** `PlatformCode` normalization + `rawPayload` passthrough must map reliably or fall back cleanly to MusicFree `getMediaSource` (pinned in Task 1 & Task 4).
4. **Syntax-broken, non-UTF8, or CR3 `.js` plugin imported by user:** `PluginManager` must reject atomically with no orphan file written under `Plugins/` and zero impact on existing plugins (pinned in Task 3 & Task 6).
5. **Rapid next/prev skipping while a slow async `resolveMedia` is in flight:** `AudioPlayerService` cancels/ignores stale resolution results via a monotonic request token so an older track never hijacks the current track (pinned in Task 5).

---

## File Structure Map

- `.gitignore` — ignore `ios/Config/LocalSigning.xcconfig`, Xcode user state, `DerivedData/`, `.build/`
- `android/.gitkeep` — reserved monorepo directory for future Android client
- `shared/protocol/schema.md` — cross-platform JSON schema & 3-function native JS bridge contract
- `shared/js-shims/core-shims.js` — pure ES2020 `Buffer`, `atob`/`btoa`, `URL`/`URLSearchParams`, `TextEncoder`/`TextDecoder`, `qs`, `he`, `dayjs`, minimal HTML selector, `axios` over `__nativeHttpRequest`, `crypto-js` subset over `__nativeCrypto`
- `shared/js-shims/bootstrap-musicfree.js` — CommonJS MusicFree loader + `env.getUserVariables()`
- `shared/js-shims/bootstrap-lx.js` — `globalThis.lx` (`EVENT_NAMES`, `request`, `on`, `send`, `env`, `version`, `utils`)
- `shared/js-shims/bootstrap-qt.js` — `customFetch` + `globalThis.MusicPlugin` wrapper
- `shared/fixtures/` — `mock-musicfree.js`, `mock-lx.js`, `mock-qt.js`, `mock-cr3.js`, `mock-hung.js`, `sample.lrc`
- `ios/Packages/MusicCore/Package.swift` — Swift Package (`MusicCore` library + `MusicCoreTests`, resources bundled from `Resources/JSShims/`)
- `ios/Packages/MusicCore/Sources/MusicCore/Models/` — `JSONValue.swift`, `PlatformCode.swift`, `AudioQuality.swift`, `Track.swift`, `PluginModels.swift`, `SourceProtocols.swift`
- `ios/Packages/MusicCore/Sources/MusicCore/Utils/` — `LogRedactor.swift`, `LRCParser.swift`
- `ios/Packages/MusicCore/Sources/MusicCore/Plugins/` — `PluginFormatDetector.swift`, `HTTPBridgeClient.swift`, `NativeCryptoBridge.swift`, `JSPluginContext.swift`, `MusicFreePluginAdapter.swift`, `LXPluginResolver.swift`, `QTPluginResolver.swift`
- `ios/Packages/MusicCore/Sources/MusicCore/Playback/` — `PlaybackResolver.swift`, `AudioPlayerBackend.swift`, `AudioPlayerService.swift`
- `ios/Packages/MusicCore/Sources/MusicCore/Storage/` — `SecretStore.swift`, `SwiftDataModels.swift`, `LibraryStore.swift`, `PluginManager.swift`
- `ios/Config/Signing.xcconfig` — safe signing template (includes optional `LocalSigning.xcconfig`)
- `ios/MusicApp.xcodeproj/project.pbxproj` — iOS 26 Xcode project using synchronized folder + `MusicCore` package
- `ios/MusicApp/` — `Info.plist`, `MusicApp.swift`, `AppEnvironment.swift`, `Views/RootTabView.swift`, `Views/LibraryView.swift`, `Views/PlaylistDetailView.swift`, `Views/SearchView.swift`, `Views/SourcesView.swift`, `Views/PluginConfigSheet.swift`, `Views/MiniPlayerBar.swift`, `Views/NowPlayingView.swift`, `Views/LyricsView.swift`, `Views/QueueSheet.swift`

---

### Task 1: Monorepo Scaffold, Shared Protocol & Core Domain Models

**Files:**
- Modify: `.gitignore`
- Create: `android/.gitkeep`
- Create: `shared/protocol/schema.md`
- Create: `ios/Packages/MusicCore/Package.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/JSONValue.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/PlatformCode.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/AudioQuality.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/Track.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/PluginModels.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Models/SourceProtocols.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Utils/LogRedactor.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/DomainModelTests.swift`

**Interfaces:**
- Consumes: Foundation only.
- Produces:
  - `public enum JSONValue: Codable, Hashable, Sendable` (`.string`, `.number`, `.bool`, `.array`, `.object`, `.null`; helper `toFoundationObject() -> Any`, `init(foundationObject: Any)`)
  - `public enum PlatformCode: Codable, Hashable, Sendable` (`.tx`, `.wy`, `.kg`, `.kw`, `.mg`, `.qs`, `.custom(String)`; `public static func normalize(_ raw: String) -> PlatformCode`; `public var code: String`)
  - `public enum AudioQuality: String, Codable, CaseIterable, Comparable, Sendable` (`q128k = "128k"`, `q320k = "320k"`, `flac = "flac"`, `flac24bit = "flac24bit"`, `hires = "hires"`, `atmos = "atmos"`, `atmosPlus = "atmos_plus"`, `master = "master"`; `var musicFreeKey: String`; `static func fromMusicFree(_ key: String) -> AudioQuality`; `static func fromQTAlias(_ key: String) -> AudioQuality`; `func fallbackChain() -> [AudioQuality]`)
  - `public struct Track: Codable, Hashable, Identifiable, Sendable` (`id`, `sourceId`, `sourceKind`, `platformCode`, `title`, `artist`, `album`, `artworkURL`, `duration`, `rawPayload`)
  - `public enum PluginProtocolKind: String, Codable, Sendable` (`.musicFree`, `.lxMusic`, `.qtPlugin`)
  - `public struct PluginUserVariableSpec: Codable, Hashable, Sendable` (`key`, `name`, `hint`)
  - `public struct PluginMetadata: Codable, Hashable, Sendable` (`id`, `name`, `version`, `author`, `description`, `protocolKind`, `platformName`, `userVariables`, `supportedQualitiesByPlatform`)
  - `public struct ResolvedMediaSource: Equatable, Sendable` (`url`, `headers`, `quality`, `contentLength`, `isLocalFile`, `resolverId`)
  - `public protocol MusicSourceProvider: Sendable` and `public protocol MediaURLResolver: Sendable`
  - `public enum LogRedactor` (`public static func redact(_ text: String) -> String`, `public static func redactHeaders(_ headers: [String: String]) -> [String: String]`)

- [ ] **Step 1: Scaffold monorepo directories, `.gitignore`, `shared/protocol/schema.md`, and `Package.swift`**

Append Xcode/SwiftPM ignores (`ios/Config/LocalSigning.xcconfig`, `*.xcuserstate`, `DerivedData/`, `.build/`, `.swiftpm/`) to `.gitignore`. Create `android/.gitkeep`. Document the JSON schema and 3-function native JS bridge (`__nativeHttpRequest`, `__nativeLog`, `__nativeGetUserVariables`) in `shared/protocol/schema.md`. Create `ios/Packages/MusicCore/Package.swift` targeting `.iOS(.v26)` and `.macOS(.v15)` with `swift-tools-version: 6.0`, target `MusicCore`, and testTarget `MusicCoreTests`.

- [ ] **Step 2: Write failing domain model and redactor tests in `DomainModelTests.swift`**

```swift
import Foundation
import Testing
@testable import MusicCore

@Suite("Domain Models & LogRedactor")
struct DomainModelTests {
    @Test func platformCodeNormalizesChineseAndAliases() {
        #expect(PlatformCode.normalize("QQ音乐") == .tx)
        #expect(PlatformCode.normalize("tx") == .tx)
        #expect(PlatformCode.normalize("网易云音乐") == .wy)
        #expect(PlatformCode.normalize("netease") == .wy)
        #expect(PlatformCode.normalize("酷狗") == .kg)
        #expect(PlatformCode.normalize("酷我音乐") == .kw)
        #expect(PlatformCode.normalize("咪咕") == .mg)
        #expect(PlatformCode.normalize("汽水音乐") == .qs)
        #expect(PlatformCode.normalize("sd") == .qs)
        #expect(PlatformCode.normalize("bandcamp") == .custom("bandcamp"))
    }

    @Test func audioQualityMappingAndFallbackOrder() {
        #expect(AudioQuality.fromMusicFree("low") == .q128k)
        #expect(AudioQuality.fromMusicFree("standard") == .q320k)
        #expect(AudioQuality.fromMusicFree("high") == .flac)
        #expect(AudioQuality.fromMusicFree("super") == .flac24bit)
        #expect(AudioQuality.fromQTAlias("exhigh") == .q320k)
        #expect(AudioQuality.fromQTAlias("lossless+") == .flac24bit)
        #expect(AudioQuality.hires.fallbackChain() == [.hires, .flac24bit, .flac, .q320k, .q128k])
    }

    @Test func trackRoundTripsRawPayloadForLXAndMusicFree() throws {
        let track = Track(
            id: "123",
            sourceId: "mf-qq",
            sourceKind: .plugin,
            platformCode: .tx,
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            artworkURL: URL(string: "https://example.com/a.jpg"),
            duration: 269,
            rawPayload: ["songmid": .string("0039MnYb0qxYhV"), "hash": .string("ABC")]
        )
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        #expect(decoded == track)
        #expect(decoded.rawPayload?["songmid"] == .string("0039MnYb0qxYhV"))
    }

    @Test func logRedactorScrubsQuerySecretsAndHeaders() {
        let raw = "GET https://api.example.com/url?source=tx&key=SECRET_123&token=abc&vkey=xyz X-API-Key: CERU_KEY-1111-2222"
        let scrubbed = LogRedactor.redact(raw)
        #expect(!scrubbed.contains("SECRET_123"))
        #expect(!scrubbed.contains("abc"))
        #expect(!scrubbed.contains("xyz"))
        #expect(!scrubbed.contains("CERU_KEY-1111-2222"))
        #expect(scrubbed.contains("source=tx"))

        let headers = LogRedactor.redactHeaders([
            "X-API-Key": "secret",
            "X-Request-Key": "secret2",
            "Authorization": "Bearer tok",
            "User-Agent": "MusicApp/1.0"
        ])
        #expect(headers["X-API-Key"] == "<redacted>")
        #expect(headers["X-Request-Key"] == "<redacted>")
        #expect(headers["Authorization"] == "<redacted>")
        #expect(headers["User-Agent"] == "MusicApp/1.0")
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: FAIL (missing `PlatformCode`, `AudioQuality`, `Track`, `LogRedactor`).

- [ ] **Step 4: Implement models, protocols, and `LogRedactor`**

Create `JSONValue.swift`, `PlatformCode.swift`, `AudioQuality.swift`, `Track.swift`, `PluginModels.swift`, `SourceProtocols.swift`, and `LogRedactor.swift` matching the exact interfaces above. In `LogRedactor.redact(_:)`, scrub query params (`key`, `apiKey`, `vkey`, `token`, `sign`, `mask`, `password`, `p`), header/assignment values for `X-API-Key`/`X-Request-Key`/`Authorization`, and `CERU_KEY-[A-Za-z0-9-]+` patterns.

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS (all 4 tests green).

- [ ] **Step 6: Commit**

```bash
git add .gitignore android/.gitkeep shared/protocol/schema.md ios/Packages/MusicCore
git commit -m "feat(core): scaffold monorepo and add domain models with log redaction"
```

---

### Task 2: LRC Parser & Dual-Language Lyric Synchronization

**Files:**
- Create: `shared/fixtures/sample.lrc`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Utils/LRCParser.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/LRCParserTests.swift`

**Interfaces:**
- Consumes: Foundation.
- Produces:
  - `public struct LyricLine: Equatable, Hashable, Identifiable, Sendable` (`id: Int`, `time: TimeInterval`, `text: String`, `translation: String?`)
  - `public struct LyricDocument: Equatable, Sendable` (`lines: [LyricLine]`, `offsetMilliseconds: Int`, `public func activeLineIndex(at time: TimeInterval) -> Int?`)
  - `public enum LRCParser` (`public static func parse(lyric: String, translation: String? = nil) -> LyricDocument`)

- [ ] **Step 1: Write failing tests in `LRCParserTests.swift` and add `shared/fixtures/sample.lrc`**

```swift
import Testing
@testable import MusicCore

@Suite("LRCParser")
struct LRCParserTests {
    @Test func parsesMultiTimestampOffsetAndTranslation() {
        let lrc = """
        [ti:Test]
        [offset:500]
        [00:01.00][00:10.500]First chorus
        [00:05.25]Second line
        [invalid]Ignored timestamp
        """
        let tlyric = """
        [00:01.03]第一段副歌
        [00:05.25]第二行
        [00:10.50]第一段副歌
        """
        let doc = LRCParser.parse(lyric: lrc, translation: tlyric)
        #expect(doc.offsetMilliseconds == 500)
        #expect(doc.lines.count == 3)
        #expect(abs(doc.lines[0].time - 0.5) < 0.001)
        #expect(doc.lines[0].text == "First chorus")
        #expect(doc.lines[0].translation == "第一段副歌")
        #expect(abs(doc.lines[1].time - 4.75) < 0.001)
        #expect(doc.lines[1].translation == "第二行")
        #expect(abs(doc.lines[2].time - 10.0) < 0.001)
    }

    @Test func activeLineIndexBinarySearchHandlesBoundaries() {
        let doc = LRCParser.parse(lyric: "[00:02.00]A\n[00:05.00]B\n[00:09.00]C")
        #expect(doc.activeLineIndex(at: 0.0) == nil)
        #expect(doc.activeLineIndex(at: 1.99) == nil)
        #expect(doc.activeLineIndex(at: 2.0) == 0)
        #expect(doc.activeLineIndex(at: 4.99) == 0)
        #expect(doc.activeLineIndex(at: 5.0) == 1)
        #expect(doc.activeLineIndex(at: 99.0) == 2)
        #expect(LRCParser.parse(lyric: "").activeLineIndex(at: 1.0) == nil)
    }
}
```

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter LRCParserTests`
Expected: FAIL (`LRCParser` not found).

- [ ] **Step 3: Implement `LRCParser` and `LyricDocument` in `LRCParser.swift`**

Support `[mm:ss.xx]` (centiseconds) and `[mm:ss.xxx]` (milliseconds), expand multiple timestamps per line, apply `[offset:ms]` (positive offset shifts lyric earlier by `offset/1000`, clamped `>= 0`), sort stably by time, match `tlyric` lines within `<= 0.05s` tolerance, and use binary search in `activeLineIndex(at:)`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore --filter LRCParserTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add shared/fixtures/sample.lrc ios/Packages/MusicCore/Sources/MusicCore/Utils/LRCParser.swift ios/Packages/MusicCore/Tests/MusicCoreTests/LRCParserTests.swift
git commit -m "feat(core): add LRC parser with multi-timestamp and translation sync"
```

---

### Task 3: Shared JS Shims & `JavaScriptCore` Three-Protocol Plugin Runtime

**Files:**
- Create: `shared/js-shims/core-shims.js`
- Create: `shared/js-shims/bootstrap-musicfree.js`
- Create: `shared/js-shims/bootstrap-lx.js`
- Create: `shared/js-shims/bootstrap-qt.js`
- Create: `shared/fixtures/mock-musicfree.js`
- Create: `shared/fixtures/mock-lx.js`
- Create: `shared/fixtures/mock-qt.js`
- Create: `shared/fixtures/mock-cr3.js`
- Create: `shared/fixtures/mock-hung.js`
- Modify: `ios/Packages/MusicCore/Package.swift` (include `Resources/JSShims` via copied/synced resources)
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Resources/JSShims/` (mirror of `shared/js-shims/*.js` + a test asserting byte-equality with `shared/js-shims/` so they never drift!)
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/PluginFormatDetector.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/HTTPBridgeClient.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/NativeCryptoBridge.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/JSPluginContext.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/MusicFreePluginAdapter.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/LXPluginResolver.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/QTPluginResolver.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/JSPluginRuntimeTests.swift`

**Interfaces:**
- Consumes: Task 1 models (`Track`, `PlatformCode`, `AudioQuality`, `JSONValue`, `PluginMetadata`, `PluginProtocolKind`, `ResolvedMediaSource`, `MusicSourceProvider`, `MediaURLResolver`, `LogRedactor`).
- Produces:
  - `public enum PluginError: Error, LocalizedError, Equatable` (`.unsupportedCR3Format`, `.invalidScript(String)`, `.timeout`, `.disallowedURLScheme(String)`, `.executionFailed(String)`, `.invalidResponse(String)`, `.unsupportedCapability`)
  - `public struct HTTPBridgeRequest: Sendable`, `public struct HTTPBridgeResponse: Sendable`, `public protocol HTTPBridgeClient: Sendable`, `public final class URLSessionHTTPBridgeClient: HTTPBridgeClient`
  - `public enum PluginFormatDetector` (`public static func detect(code: String) throws -> PluginProtocolKind`, `public static func parseJSDocHeader(code: String) -> [String: String]`)
  - `public struct PluginLogEntry: Equatable, Identifiable, Sendable` (`id`, `timestamp`, `level`, `message`)
  - `public final class JSPluginContext: @unchecked Sendable` (isolated `JSVirtualMachine` + `JSContext` on serial `DispatchQueue`, configurable `timeoutSeconds: TimeInterval = 15`, `func recentLogs() -> [PluginLogEntry]`)
  - `public final class MusicFreePluginAdapter: MusicSourceProvider` (`init(pluginId: String, code: String, httpClient: HTTPBridgeClient, userVariablesProvider: @escaping @Sendable () -> [String: String], timeoutSeconds: TimeInterval = 15) async throws`; `public let metadata: PluginMetadata`)
  - `public final class LXPluginResolver: MediaURLResolver` (`init(pluginId: String, code: String, httpClient: HTTPBridgeClient, timeoutSeconds: TimeInterval = 15) async throws`; `public let metadata: PluginMetadata`)
  - `public final class QTPluginResolver: MediaURLResolver` (`init(pluginId: String, code: String, httpClient: HTTPBridgeClient, timeoutSeconds: TimeInterval = 15) async throws`; `public let metadata: PluginMetadata`)

- [ ] **Step 1: Write `shared/js-shims/*.js` and `shared/fixtures/mock-*.js`**

Implement the 4 pure-ES2020 JS runtime files (and mirror them into `ios/Packages/MusicCore/Sources/MusicCore/Resources/JSShims/`):
- `core-shims.js`: `Buffer` (utf8/base64/hex), `atob`/`btoa`, `TextEncoder`/`TextDecoder`, `URL`/`URLSearchParams`, `setTimeout`/`clearTimeout` via `__nativeSetTimeout`/`__nativeClearTimeout`, `console.log/warn/error/group/groupEnd` via `__nativeLog`, `qs` (`stringify`/`parse`), `he` (`decode`/`encode`), `dayjs` (basic format/unix), `crypto-js` (`MD5`/`SHA1`/`SHA256`/`HmacSHA256`/`AES`/`enc.Utf8`/`enc.Hex`/`enc.Base64` backed by `__nativeCrypto`), lightweight `cheerio.load` CSS/regex selector fallback, and `axios` (`request`/`get`/`post`/`create`) backed by `__nativeHttpRequest`.
- `bootstrap-musicfree.js`: wraps CommonJS module with `require`, injects `env = { os: "ios", getUserVariables: __nativeGetUserVariables }`, exposes `__mfInvoke(method, argsJson)` returning JSON-serialized result via promise callback.
- `bootstrap-lx.js`: sets `globalThis.lx = lx = { EVENT_NAMES, env: "mobile", version: "2.0.0", request, on, send, utils }`; captures `inited` sources and invokes registered `request` handler for `musicUrl`.
- `bootstrap-qt.js`: injects `customFetch(url, options) -> Promise<String>` backed by `__nativeHttpRequest` returning raw response body string, reads `globalThis.MusicPlugin.info`, invokes `globalThis.MusicPlugin.getMusicUrl(source, id, quality)`.
- Fixtures: `mock-musicfree.js` (uses `require("axios")`, `env.getUserVariables()`, returns search/media/lyric), `mock-lx.js` (uses `globalThis.lx`, returns URL & handles 429/HTML error), `mock-qt.js` (uses `customFetch` & `globalThis.MusicPlugin`), `mock-cr3.js` (`exports.manifest = { manifestVersion: 3, engines: { logicRuntime: "ceru-js@1" } }`), `mock-hung.js` (never-resolving Promise).

- [ ] **Step 2: Write failing tests in `JSPluginRuntimeTests.swift`**

Write tests covering:
1. `detectsFormatsAndRejectsCR3`: `.musicFree`, `.lxMusic`, `.qtPlugin`, and `mock-cr3.js` throws `.unsupportedCR3Format`.
2. `musicFreeSearchMediaLyricAndUserVariables`: runs `mock-musicfree.js` with mock `HTTPBridgeClient` + `userVariablesProvider` returning `["apiToken": "tok_42"]`; asserts `search` returns `Track` with `platformCode == .tx`, `resolveMedia` returns URL + custom `Referer` header, `fetchLyric` returns `lyric` + `tlyric`.
3. `lxPluginInitAndResolveURL`: runs `mock-lx.js`; asserts `metadata.supportedQualitiesByPlatform[.tx]` contains `.flac` & `.q320k`; asserts `resolveURL(platform: .tx, track: ..., quality: .flac)` returns expected URL; asserts HTML 502 error body throws `.executionFailed` without crashing.
4. `qtPluginInitAndResolveURL`: runs `mock-qt.js`; asserts `metadata.name`, `supportedQualitiesByPlatform`, and `resolveURL` work via `customFetch`.
5. `rejectsDisallowedURLScheme`: plugin requesting `file:///etc/passwd` fails with `.disallowedURLScheme`.
6. `asyncTimeoutCancelsAndDoesNotHang`: runs `mock-hung.js` with `timeoutSeconds: 0.2`; asserts `.timeout` thrown in `< 1.0s`.
7. `pluginLogsRedactSecrets`: plugin calling `console.log("url=https://a.com?key=MYSECRET", "CERU_KEY-9999")`; asserts `recentLogs()` masks both secrets.
8. `jsShimsStayInSyncWithSharedDirectory`: compares files in `shared/js-shims/` vs `Resources/JSShims/` byte-for-byte.

- [ ] **Step 3: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter JSPluginRuntimeTests`
Expected: FAIL.

- [ ] **Step 4: Implement `PluginFormatDetector`, `HTTPBridgeClient`, `NativeCryptoBridge`, `JSPluginContext`, and the 3 protocol adapters**

Ensure:
- `URLSessionHTTPBridgeClient` enforces `http`/`https` scheme allowlist, respects `timeout`, honors `follow_max` via redirect delegate, and cancels in-flight `URLSessionDataTask` on Swift task cancellation.
- `NativeCryptoBridge` uses `CryptoKit` (`Insecure.MD5`, `Insecure.SHA1`, `SHA256`, `HMAC<SHA256>`) and `CommonCrypto` (`CCCrypt` AES-CBC/ECB PKCS7) for zero external dependencies.
- `JSPluginContext` creates a dedicated `JSVirtualMachine` + `JSContext` on its own serial `DispatchQueue`, bridges Swift async calls with `withTaskCancellationHandler` + timeout race, and sanitizes all `console.*` messages via `LogRedactor.redact` into a bounded 200-entry ring buffer.

- [ ] **Step 5: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore --filter JSPluginRuntimeTests`
Expected: PASS (all 8 tests green).

- [ ] **Step 6: Commit**

```bash
git add shared/js-shims shared/fixtures ios/Packages/MusicCore
git commit -m "feat(plugins): add shared JS shims and 3-protocol JavaScriptCore runtime"
```

---

### Task 4: Dual-Layer Playback Resolver & Failover Scheduler

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Playback/PlaybackResolver.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/PlaybackResolverTests.swift`

**Interfaces:**
- Consumes: Task 1 (`Track`, `PlatformCode`, `AudioQuality`, `ResolvedMediaSource`, `MusicSourceProvider`, `MediaURLResolver`).
- Produces:
  - `public struct PlaybackResolutionAttempt: Equatable, Sendable` (`resolverId`, `quality`, `errorDescription`)
  - `public enum PlaybackResolutionError: Error, LocalizedError` (`.allSourcesFailed([PlaybackResolutionAttempt])`)
  - `public struct PlaybackResolver: Sendable`
    - `public init(preferExternalResolvers: Bool = true)`
    - `public func resolve(track: Track, preferredQuality: AudioQuality, resolvers: [any MediaURLResolver], originProvider: (any MusicSourceProvider)?) async throws -> ResolvedMediaSource`

- [ ] **Step 1: Write failing tests in `PlaybackResolverTests.swift`**

Write tests using lightweight mock `MediaURLResolver` / `MusicSourceProvider` structs covering:
1. `prefersOrderedExternalResolversWhenEnabled`: track with `platformCode == .tx`, two LX/QT resolvers; asserts first matching resolver wins.
2. `downgradesQualityWithinResolverBeforeFailingOver`: resolver 1 supports `[.q320k, .q128k]` and fails on `.q320k`; asserts it retries `.q128k` before falling over.
3. `failsOverToNextResolverOn429OrError`: resolver 1 throws error on all qualities; asserts resolver 2 succeeds and returns its `resolverId`.
4. `fallsBackToOriginMusicFreeProvider`: all LX/QT resolvers fail or don't support `track.platformCode`; asserts `originProvider.resolveMedia` is called and succeeds.
5. `skipsExternalResolversWhenPreferenceDisabled`: `preferExternalResolvers == false` tries `originProvider` first, falling back to external resolvers only if origin fails.
6. `returnsAllAttemptsWhenEverythingFails`: throws `.allSourcesFailed` with non-empty redacted attempt diagnostics.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter PlaybackResolverTests`
Expected: FAIL.

- [ ] **Step 3: Implement `PlaybackResolver` in `PlaybackResolver.swift`**

Filter candidate qualities per resolver by intersecting `preferredQuality.fallbackChain()` with `resolver.supportedQualitiesByPlatform[platform]` (if none intersect, fall back to the highest supported quality on that resolver). Propagate cancellation (`Task.isCancelled`) immediately without retrying further resolvers.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore --filter PlaybackResolverTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Playback/PlaybackResolver.swift ios/Packages/MusicCore/Tests/MusicCoreTests/PlaybackResolverTests.swift
git commit -m "feat(playback): add dual-layer PlaybackResolver with quality downgrade and failover"
```

---

### Task 5: Native Audio Player Engine & System Integration

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerBackend.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerService.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/AudioPlayerServiceTests.swift`

**Interfaces:**
- Consumes: Task 1 (`Track`, `AudioQuality`, `ResolvedMediaSource`), Task 2 (`LyricDocument`, `LRCParser`), Task 4 (`PlaybackResolver`).
- Produces:
  - `public enum PlayMode: String, Codable, CaseIterable, Sendable` (`.sequential`, `.loopAll`, `.loopOne`, `.shuffle`)
  - `public enum PlaybackStatus: Equatable, Sendable` (`.idle`, `.loading`, `.playing`, `.paused`, `.failed(String)`)
  - `public struct PlaybackSnapshot: Codable, Equatable, Sendable` (`queue: [Track]`, `currentIndex: Int?`, `playMode: PlayMode`, `positionSeconds: TimeInterval`, `preferredQuality: AudioQuality`)
  - `@MainActor public protocol AudioPlayerBackend: AnyObject` (`load(source: ResolvedMediaSource)`, `play()`, `pause()`, `seek(to: TimeInterval)`, `updateNowPlaying(track: Track, elapsed: TimeInterval, duration: TimeInterval, rate: Float)`, callbacks `onTimeUpdate`, `onDurationUpdate`, `onDidPlayToEnd`, `onPlaybackFailed`, `onRemoteCommand`)
  - `@MainActor public final class AVAudioPlayerBackend: AudioPlayerBackend` (`AVPlayer`, `AVURLAsset(url:options: ["AVURLAssetHTTPHeaderFieldsKey": source.headers])`, `#if os(iOS)` `AVAudioSession.playback`, interruption & route-change pause, `MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`)
  - `@Observable @MainActor public final class AudioPlayerService` (`init(backend: any AudioPlayerBackend, playbackResolver: PlaybackResolver, originProviderLookup: @escaping @MainActor (String) -> (any MusicSourceProvider)?, resolversProvider: @escaping @MainActor () -> [any MediaURLResolver], onSnapshotChanged: (@MainActor (PlaybackSnapshot) -> Void)? = nil)`; properties `queue`, `currentIndex`, `currentTrack`, `status`, `currentTime`, `duration`, `playMode`, `preferredQuality`, `activeQuality`, `activeResolverId`, `lyrics`; methods `play(tracks:startIndex:)`, `enqueueNext(_:)`, `togglePlayPause()`, `next()`, `previous()`, `seek(to:)`, `cyclePlayMode()`, `restore(snapshot:)`, `makeSnapshot() -> PlaybackSnapshot`)

- [ ] **Step 1: Write failing tests in `AudioPlayerServiceTests.swift`**

Use a deterministic `MockAudioPlayerBackend` to test:
1. `playTracksResolvesForwardsHeadersAndStartsPlayback`: verifies `backend.load` receives exact URL & custom `headers` (`Referer`, `User-Agent`) and `status == .playing`.
2. `playModesControlNextPreviousAndAutoAdvance`: tests `.sequential` (stops at end), `.loopAll` (wraps), `.loopOne` (replays same index), `.shuffle` (visits valid index).
3. `rapidSkipCancelsStaleInFlightResolution`: track A resolves after 200ms while user immediately skips to track B resolving in 10ms; asserts `currentTrack == trackB` and `backend.loadedSources.last?.url == urlB` (track A never overwrites track B).
4. `snapshotRoundTripRestoresQueueAndPosition`: calls `makeSnapshot()` -> new `AudioPlayerService` calls `restore(snapshot:)` -> verifies `queue`, `currentIndex`, `playMode`, `currentTime`.
5. `resolutionFailureSetsFailedStatusWithoutCrashing`: resolver throws -> `status == .failed(...)`, subsequent valid `play(...)` recovers cleanly.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter AudioPlayerServiceTests`
Expected: FAIL.

- [ ] **Step 3: Implement `AudioPlayerBackend.swift` and `AudioPlayerService.swift`**

In `AudioPlayerService`, maintain a monotonic `playbackGeneration: UInt64` incremented on every track change; discard any `resolve` / `fetchLyric` result whose generation no longer matches. In `AVAudioPlayerBackend`, configure `AVAudioSession` (`.playback`) and `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter` inside `#if os(iOS)` so macOS `swift test` compiles cleanly while iOS gets full lock-screen & background support.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore --filter AudioPlayerServiceTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerBackend.swift ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerService.swift ios/Packages/MusicCore/Tests/MusicCoreTests/AudioPlayerServiceTests.swift
git commit -m "feat(playback): implement AudioPlayerService and AVPlayer backend with lock-screen controls"
```

---

### Task 6: Persistence (`SwiftData`), Keychain & Plugin Manager

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SecretStore.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Storage/LibraryStore.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Storage/PluginManager.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/StorageAndPluginManagerTests.swift`

**Interfaces:**
- Consumes: Tasks 1, 3, 5 (`Track`, `PluginMetadata`, `PluginProtocolKind`, `PlaybackSnapshot`, `MusicFreePluginAdapter`, `LXPluginResolver`, `QTPluginResolver`, `HTTPBridgeClient`).
- Produces:
  - `public protocol SecretStore: Sendable` (`set(_ value: String, forKey: String) throws`, `get(forKey: String) throws -> String?`, `delete(forKey: String) throws`)
  - `public final class KeychainSecretStore: SecretStore` and `public final class InMemorySecretStore: SecretStore`
  - `@Model public final class InstalledPluginRecord`, `FavoriteTrackRecord`, `UserPlaylistRecord`, `PlaybackStateRecord`
  - `@MainActor public final class LibraryStore` (`favorites`, `playlists`, `toggleFavorite(_:)`, `isFavorite(_:)`, `createPlaylist(name:)`, `deletePlaylist(id:)`, `addTrack(_:toPlaylist:)`, `removeTrack(at:fromPlaylist:)`, `savePlaybackSnapshot(_:)`, `loadPlaybackSnapshot() -> PlaybackSnapshot?`)
  - `@Observable @MainActor public final class PluginManager` (`installedPlugins`, `importPlugin(code:sourceURL:) async throws -> InstalledPluginRecord`, `importFromURL(_ url: URL) async throws -> [InstalledPluginRecord]` (supports both single `.js` and MusicFree subscription JSON `{ "plugins": [{ "name", "url", "version" }] }`), `setEnabled(_:forPluginId:) async throws`, `moveResolver(fromOffsets:toOffset:)`, `deletePlugin(id:) throws`, `setUserVariable(pluginId:key:value:) throws`, `userVariables(forPluginId:) -> [String: String]`, `enabledCatalogProviders() -> [any MusicSourceProvider]`, `enabledMediaResolvers() -> [any MediaURLResolver]`, `logs(forPluginId:) -> [PluginLogEntry]`)

- [ ] **Step 1: Write failing tests in `StorageAndPluginManagerTests.swift`**

Using in-memory `ModelContainer` (`isStoredInMemoryOnly: true`), temp plugins directory, `InMemorySecretStore`, and mock `HTTPBridgeClient`, test:
1. `importsMusicFreeLXAndQTPluginsAndRejectsBrokenOrCR3Atomically`: verifies valid plugins persist to disk + SwiftData and become active providers/resolvers; syntax-broken JS and `mock-cr3.js` throw and leave zero orphan files in `Plugins/`.
2. `importsSubscriptionJSONBatch`: mocks a URL returning `{ "plugins": [{ "name": "A", "url": "https://ex.com/a.js" }] }` and verifies plugin A is fetched, validated, and installed.
3. `storesUserVariablesInSecretStoreOnly`: sets a secret variable, verifies `PluginManager.userVariables(forPluginId:)` reads it from `SecretStore` and `InstalledPluginRecord` never persists the value.
4. `favoritesAndPlaylistsCRUDAndPlaybackSnapshot`: tests toggling favorites, creating/deleting playlists, adding/removing tracks, and saving/loading `PlaybackSnapshot`.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter StorageAndPluginManagerTests`
Expected: FAIL.

- [ ] **Step 3: Implement `SecretStore`, `SwiftDataModels`, `LibraryStore`, and `PluginManager`**

Validate and initialize any imported plugin in memory **before** writing `<pluginsDir>/<id>.js` or inserting `InstalledPluginRecord` so failed imports are strictly atomic. Use `KeychainSecretStore` with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and service prefix `com.hjz101.music.secrets`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS (full `MusicCore` suite green).

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Storage ios/Packages/MusicCore/Tests/MusicCoreTests/StorageAndPluginManagerTests.swift
git commit -m "feat(storage): add SwiftData library store, Keychain secret store, and PluginManager"
```

---

### Task 7: iOS 26 SwiftUI App Shell (`MusicApp.xcodeproj`) & Core UI

**Files:**
- Create: `ios/Config/Signing.xcconfig`
- Create: `ios/MusicApp.xcodeproj/project.pbxproj`
- Create: `ios/MusicApp/Info.plist`
- Create: `ios/MusicApp/AppEnvironment.swift`
- Create: `ios/MusicApp/MusicApp.swift`
- Create: `ios/MusicApp/Views/RootTabView.swift`
- Create: `ios/MusicApp/Views/LibraryView.swift`
- Create: `ios/MusicApp/Views/PlaylistDetailView.swift`
- Create: `ios/MusicApp/Views/SearchView.swift`
- Create: `ios/MusicApp/Views/SourcesView.swift`
- Create: `ios/MusicApp/Views/PluginConfigSheet.swift`
- Create: `ios/MusicApp/Views/MiniPlayerBar.swift`
- Create: `ios/MusicApp/Views/NowPlayingView.swift`
- Create: `ios/MusicApp/Views/LyricsView.swift`
- Create: `ios/MusicApp/Views/QueueSheet.swift`

**Interfaces:**
- Consumes: All public APIs of `MusicCore` (`PluginManager`, `LibraryStore`, `AudioPlayerService`, `AVAudioPlayerBackend`, `KeychainSecretStore`, `PlaybackResolver`, `Track`, `AudioQuality`, `LyricDocument`, `PluginLogEntry`).
- Produces: Compilable & runnable `MusicApp.app` for iOS 26.0+ Simulator and sideloadable device target.

- [ ] **Step 1: Create `ios/Config/Signing.xcconfig`, `ios/MusicApp/Info.plist`, and `ios/MusicApp.xcodeproj/project.pbxproj`**

Configure:
- `Signing.xcconfig`: default `PRODUCT_BUNDLE_IDENTIFIER = com.hjz101.music`, `CODE_SIGN_STYLE = Automatic`, `#include? "LocalSigning.xcconfig"`.
- `Info.plist`: `UIBackgroundModes = ["audio"]`, `NSAppTransportSecurity = { NSAllowsArbitraryLoads: true, NSAllowsLocalNetworking: true }`, `LSSupportsOpeningDocumentsInPlace = true`, `UIRequiresFullScreen = false`.
- `project.pbxproj`: `objectVersion = 77` with `PBXFileSystemSynchronizedRootGroup` for `MusicApp/`, `IPHONEOS_DEPLOYMENT_TARGET = 26.0`, local Swift Package reference `Packages/MusicCore` linked to `MusicApp`.

- [ ] **Step 2: Implement `AppEnvironment.swift` and `MusicApp.swift`**

Wire `ModelContainer`, `KeychainSecretStore`, `LibraryStore`, `PluginManager`, `PlaybackResolver`, `AVAudioPlayerBackend`, and `AudioPlayerService`. On launch, load installed plugins and restore `PlaybackSnapshot`; observe playback state changes to persist snapshots cleanly.

- [ ] **Step 3: Implement the 3-tab UI, MiniPlayerBar, NowPlayingView, LyricsView, and Plugin Management**

- `RootTabView`: 3 tabs (`曲库`, `搜索`, `源管理`), persistent `MiniPlayerBar` overlaid cleanly above tab bar (tapping opens `.sheet` / `.fullScreenCover` for `NowPlayingView`).
- `LibraryView` + `PlaylistDetailView`: Favorites section, user playlists (create/delete/rename), play all, remove track.
- `SearchView`: Search bar, source selector chips (all enabled MusicFree catalog plugins), paginated single-track results (`type == .music`), row actions (play, play next, toggle favorite, add to playlist).
- `SourcesView` + `PluginConfigSheet`: Import plugin via URL/subscription sheet or `.fileImporter` (`.js`), list showing protocol badge (`MusicFree` / `LX` / `QT`) + supported platforms, toggle enable, drag-to-reorder resolver priority, toggle `优先使用独立解析源`, default `AudioQuality` picker, per-plugin `userVariables` Keychain form, and redacted log viewer.
- `NowPlayingView` + `LyricsView` + `QueueSheet`: blurred artwork backdrop, scrubber, play/pause/next/prev, play mode button, quality badge + resolver badge, toggle between cover art and tap-to-seek scrolling `LyricsView` (with translation lines), and `QueueSheet`.

- [ ] **Step 4: Build & verify on iOS 26 Simulator + run full `MusicCore` test suite**

Run:
1. `swift test --package-path ios/Packages/MusicCore`
2. `xcodebuild -project ios/MusicApp.xcodeproj -scheme MusicApp -sdk iphonesimulator -destination 'platform=iOS Simulator,id=0ABF6856-30C5-4D70-89BD-46DF1542E955' CODE_SIGNING_ALLOWED=NO build`
Expected: Both commands exit 0 with zero errors.

- [ ] **Step 5: Commit**

```bash
git add ios/Config/Signing.xcconfig ios/MusicApp.xcodeproj ios/MusicApp
git commit -m "feat(ios): add iOS 26 SwiftUI MusicApp shell and M1 player UI"
```

---

## Follow-up Plans (Not in This Plan)

Once M1 is verified and signed off on Simulator/Device:
- **M2 Plan (`2026-12-10-m2-playlists-and-offline.md`)**: `sheet` search, `getMusicSheetInfo`, `importMusicSheet`, `DownloadManager`, `StreamCacheManager` (LRU + HLS bypass).
- **M3 Plan (`2026-12-10-m3-local-and-remote-libraries.md`)**: `LocalLibraryProvider` (file + live folder bookmarks + iCloud Drive download), `WebDAVProvider`, `OpenSubsonicProvider`.
