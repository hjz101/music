# M2 Playlists, Quality & Offline Capabilities Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement M2 of the iOS 26 music player — remote playlist search (`sheet`), `getMusicSheetInfo` paginated detail, `importMusicSheet` link import, foreground offline `DownloadManager`, LRU `StreamCacheManager` (`AVAssetResourceLoaderDelegate`), local/cache-first playback priority, and M2 SwiftUI screens.

**Architecture:** Extends `MusicCore` (`ios/Packages/MusicCore`) with playlist discovery/import protocols, `DownloadManager` (SwiftData `DownloadedTrackRecord` + foreground `URLSession` concurrency=2), and `StreamCacheManager` (LRU disk cache + `music-cache://` `AVAssetResourceLoaderDelegate` with automatic HLS/no-`Content-Length` bypass). `AudioPlayerService` checks offline download -> complete stream cache -> live `PlaybackResolver`.

**Tech Stack:** Swift 6.4, SwiftUI (iOS 26.0+), `AVFoundation` (`AVAssetResourceLoaderDelegate`), `SwiftData`, `CryptoKit`, `Swift Testing`.

**Spec:** `docs/superpowers/specs/2026-12-10-ios-music-player-design.md`

## Global Constraints

- Deployment target: `iOS 26.0+`, Swift 6.4 strict concurrency, macOS 15+ package tests (`swift test`).
- Offline downloads & stream caching apply uniformly to all non-local sources (`MusicSourceProvider` + `MediaURLResolver`), always resolving fresh URLs & headers on demand via `PlaybackResolver` (never persisting expiring signed URLs).
- HLS (`.m3u8` / `mpegurl`) or streams missing `Content-Length` automatically bypass `StreamCacheManager` and stream directly via `AVURLAsset`; v1 rejects HLS offline downloads with a clear error.
- Offline downloads run on a foreground `URLSession` queue (default max concurrency 2), pausing cleanly when the app backgrounds and resuming on foreground (no `URLSessionConfiguration.background`).
- All logs/errors pass through `LogRedactor.redact`; zero secrets or personal files committed.

## Review Focus

1. **`importMusicSheet` polymorphic return & missing child `platform`:** MusicFree plugins return either `[IMusicItem]` or `{ title, artwork, musicList }`, and child tracks may omit `platform`. Adapter must normalize both shapes and inherit parent plugin's `platformCode` (pinned in Task 1).
2. **HLS (`.m3u8`) and chunked streams lacking `Content-Length`:** Must bypass `StreamCacheManager` without corrupting cache files and reject single-file offline download with `DownloadError.hlsNotSupported` (pinned in Task 2 & Task 3).
3. **Resuming paused/queued downloads after signed CDN URL expiry:** `DownloadManager` must invoke `PlaybackResolver` fresh at each download start/resume, never storing or replaying stale URLs (pinned in Task 2).
4. **True offline playback with no network:** When a track has a completed `DownloadedTrackRecord`, `AudioPlayerService` must play directly from disk (`isLocalFile = true`) with zero resolver/network calls (pinned in Task 4).
5. **LRU cache eviction safety:** `StreamCacheManager.evictIfNeeded(excludingKey:)` must never evict an active/in-progress cache key while deterministically keeping total cache size `<= maxBytes` (pinned in Task 3).

---

## File Structure Map

- Modify: `shared/fixtures/mock-musicfree.js` — add `sheet` search, `getMusicSheetInfo`, `importMusicSheet`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Models/SourceProtocols.swift` — add `RemotePlaylist`, `PlaylistSearchPage`, `PlaylistDetailPage`, `ImportedPlaylist`, and `MusicSourceProvider` M2 methods
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/MusicFreePluginAdapter.swift` — implement `searchSheets`, `fetchPlaylistDetail`, `importPlaylist`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift` — add `DownloadedTrackRecord`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/LibraryStore.swift` — add `importPlaylist(name:tracks:)`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Offline/DownloadManager.swift` — `DownloadError`, `DownloadTaskState`, `FileDownloadTransport`, `URLSessionFileDownloadTransport`, `DownloadManager`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Offline/StreamCacheManager.swift` — `StreamCacheManager` (LRU disk cache) + `CachingResourceLoaderDelegate` (`music-cache://` `AVAssetResourceLoaderDelegate`)
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerBackend.swift` — support local files directly & optional `StreamCacheManager` routing for cacheable remote streams
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerService.swift` — add `localMediaLookup` hook (`downloaded -> complete cache -> live resolver`)
- Modify: `ios/MusicApp/AppEnvironment.swift` & `ios/MusicApp/MusicApp.swift` — wire `DownloadedTrackRecord`, `DownloadManager`, `StreamCacheManager`, and foreground/background download pause/resume
- Create: `ios/MusicApp/Views/RemotePlaylistDetailView.swift` — paginated remote playlist detail + save as local playlist
- Create: `ios/MusicApp/Views/ImportPlaylistSheet.swift` — paste playlist URL/ID & import via enabled MusicFree plugin
- Modify: `ios/MusicApp/Views/SearchView.swift`, `LibraryView.swift`, `NowPlayingView.swift`, `SourcesView.swift` — M2 UI integration

---

### Task 1: Remote Playlist Search (`sheet`), `getMusicSheetInfo` & `importMusicSheet`

**Files:**
- Modify: `shared/fixtures/mock-musicfree.js`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Models/SourceProtocols.swift`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Plugins/MusicFreePluginAdapter.swift`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/LibraryStore.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/PlaylistImportAndSheetTests.swift`

**Interfaces:**
- Consumes: Task 1–6 of M1 (`Track`, `PlatformCode`, `JSONValue`, `MusicSourceProvider`, `MusicFreePluginAdapter`, `LibraryStore`).
- Produces:
  - `public struct RemotePlaylist: Codable, Hashable, Identifiable, Sendable` (`id`, `sourceId`, `platformCode`, `title`, `artist`, `artworkURL`, `playCount`, `worksNum`, `description`, `rawPayload`)
  - `public struct PlaylistSearchPage: Equatable, Sendable` (`playlists: [RemotePlaylist]`, `isEnd: Bool`)
  - `public struct PlaylistDetailPage: Equatable, Sendable` (`playlist: RemotePlaylist?`, `tracks: [Track]`, `isEnd: Bool`)
  - `public struct ImportedPlaylist: Equatable, Sendable` (`title: String`, `tracks: [Track]`)
  - `MusicSourceProvider` additions (with default `.unsupportedCapability` throwing implementations):
    - `func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage`
    - `func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage`
    - `func importPlaylist(urlOrText: String) async throws -> ImportedPlaylist?`
  - `LibraryStore.importPlaylist(name: String, tracks: [Track]) -> UserPlaylistRecord`

- [ ] **Step 1: Extend `shared/fixtures/mock-musicfree.js` and write failing `PlaylistImportAndSheetTests.swift`**

Add `type === "sheet"` handling, `getMusicSheetInfo(sheetItem, page)`, and `importMusicSheet(urlLike)` (supporting both array return and object `{ title, musicList }` return) to `mock-musicfree.js`. Write tests asserting:
1. `searchSheetsReturnsPaginatedRemotePlaylists`
2. `fetchPlaylistDetailLoadsTracksAndInheritsPlatformCode`
3. `importMusicSheetNormalizesArrayAndObjectReturns`
4. `libraryStoreImportPlaylistPersistsOrderedTracks`

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter PlaylistImportAndSheetTests`
Expected: FAIL (`RemotePlaylist`, `searchSheets`, `fetchPlaylistDetail`, `importPlaylist` missing).

- [ ] **Step 3: Implement models, `MusicFreePluginAdapter` methods, and `LibraryStore.importPlaylist`**

Ensure `SourceCapabilities` includes `.sheetDetail` (`getMusicSheetInfo`), `importMusicSheet` handles both `[Track]` array and `{ title/name, musicList/tracks/data }` object, and child tracks without an explicit `platform` inherit the adapter's normalized `PlatformCode`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add shared/fixtures/mock-musicfree.js ios/Packages/MusicCore
git commit -m "feat(playlists): add remote sheet search, detail pagination, and importMusicSheet"
```

---

### Task 2: `DownloadManager` & `DownloadedTrackRecord` (Offline Downloads)

**Files:**
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Offline/DownloadManager.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/DownloadManagerTests.swift`

**Interfaces:**
- Consumes: `Track`, `AudioQuality`, `ResolvedMediaSource`, `PlaybackResolver`, `LogRedactor`.
- Produces:
  - `@Model public final class DownloadedTrackRecord` (`trackKey`, `trackJSON`, `fileName`, `qualityRaw`, `byteSize`, `downloadedAt`, `func decodedTrack() -> Track?`)
  - `public enum DownloadError: Error, LocalizedError, Equatable, Sendable` (`.hlsNotSupported`, `.disallowedURLScheme(String)`, `.httpStatus(Int)`, `.ioFailed(String)`)
  - `public enum DownloadTaskStatus: Equatable, Sendable` (`.queued`, `.downloading(Double)`, `.paused`, `.completed`, `.failed(String)`)
  - `public struct DownloadTaskItem: Identifiable, Equatable, Sendable` (`id: String`, `track: Track`, `preferredQuality: AudioQuality`, `status: DownloadTaskStatus`)
  - `public struct FileDownloadResult: Sendable` (`tempFileURL: URL`, `contentType: String?`, `expectedLength: Int64?`)
  - `public protocol FileDownloadTransport: Sendable` (`func download(url: URL, headers: [String: String], onProgress: @escaping @Sendable (Double) -> Void) async throws -> FileDownloadResult`)
  - `public final class URLSessionFileDownloadTransport: FileDownloadTransport`
  - `@Observable @MainActor public final class DownloadManager`
    - `downloadsDirectory: URL`, `maxConcurrentDownloads: Int = 2`, `activeTasks: [DownloadTaskItem]`, `downloadedRecords: [DownloadedTrackRecord]`
    - `enqueue(track: Track, preferredQuality: AudioQuality)`
    - `pause(trackKey: String)`, `resume(trackKey: String)`, `cancel(trackKey: String)`
    - `pauseAll()`, `resumeAll()`
    - `deleteDownload(trackKey: String) throws`
    - `localMediaSource(for track: Track) -> ResolvedMediaSource?`
    - `isDownloaded(_ track: Track) -> Bool`
    - `static func trackKey(_ track: Track) -> String`

- [ ] **Step 1: Write failing tests in `DownloadManagerTests.swift`**

Test:
1. `downloadsTrackResolvesFreshHeadersAndMovesAtomically`: verifies custom headers forwarded, file written under `Downloads/`, `localMediaSource(for:)` returns `isLocalFile == true`, and `downloadedRecords` persisted.
2. `rejectsHLSUrlAndMpegURLContentType`: verifies `.m3u8` URL and `application/vnd.apple.mpegurl` fail with `.failed` mentioning HLS unsupported and leave zero files on disk.
3. `enforcesMaxConcurrencyOfTwo`: enqueues 4 delayed tracks, asserts peak concurrent transport calls `<= 2`, and all 4 finish cleanly.
4. `pauseResumeResolvesFreshURLAndDeleteRemovesDiskFile`: pauses in-flight task, resumes (asserts resolver is invoked again for a fresh URL rather than reusing stale URL), then deletes and verifies disk file removed.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter DownloadManagerTests`
Expected: FAIL.

- [ ] **Step 3: Implement `DownloadedTrackRecord` and `DownloadManager.swift`**

Enforce `http`/`https` scheme check, reject `.m3u8` / `mpegurl` before and after response headers, move temp file atomically to `Downloads/<sha256(trackKey)>.<ext>`, clean temp file on any error, and persist `DownloadedTrackRecord` in `SwiftData`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift ios/Packages/MusicCore/Sources/MusicCore/Offline/DownloadManager.swift ios/Packages/MusicCore/Tests/MusicCoreTests/DownloadManagerTests.swift
git commit -m "feat(offline): add DownloadManager and SwiftData DownloadedTrackRecord"
```

---

### Task 3: `StreamCacheManager` (LRU Disk Cache + `AVAssetResourceLoaderDelegate`)

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Offline/StreamCacheManager.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/StreamCacheManagerTests.swift`

**Interfaces:**
- Consumes: `Track`, `AudioQuality`, `ResolvedMediaSource`, `LogRedactor`.
- Produces:
  - `public final class StreamCacheManager: @unchecked Sendable`
    - `public static let cacheScheme = "music-cache"`
    - `public init(directory: URL, maxBytes: Int64 = 1_073_741_824)`
    - `public var maxBytes: Int64`
    - `public func cacheKey(for track: Track, quality: AudioQuality) -> String`
    - `public func isCacheable(source: ResolvedMediaSource) -> Bool` (false for local files or `.m3u8` URLs)
    - `public func completeCachedSource(for track: Track, quality: AudioQuality) -> ResolvedMediaSource?`
    - `public func storeComplete(data: Data, forKey key: String, fileExtension: String, contentType: String?, quality: AudioQuality, resolverId: String) throws`
    - `public func currentUsageBytes() -> Int64`
    - `public func evictIfNeeded(excludingKey: String? = nil)`
    - `public func clearAll() throws`
    - `public func makeCachingURL(from originalURL: URL) -> URL?`
  - `public final class CachingResourceLoaderDelegate: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable`
    - `public init(originalURL: URL, headers: [String: String], cacheKey: String, quality: AudioQuality, resolverId: String, cacheManager: StreamCacheManager)`

- [ ] **Step 1: Write failing tests in `StreamCacheManagerTests.swift`**

Test:
1. `completeCachedSourceReturnsLocalFileAndTouchesLastAccess`: stores data, reads back `completeCachedSource`, verifies `isLocalFile == true` and file bytes match.
2. `lruEvictionDeletesOldestAccessedAndProtectsExcludedKey`: sets `maxBytes = 250`, stores 3 entries of 100 bytes each (touching entry 1 so entry 2 is oldest), asserts entry 2 is evicted while `excludingKey` is protected and `currentUsageBytes() <= 250`.
3. `isCacheableRejectsHLSAndLocalFilesAndRewritesScheme`: verifies `.m3u8` and `isLocalFile == true` return `false`, standard `.flac`/`.mp3` return `true`, and `makeCachingURL` swaps scheme to `music-cache`.
4. `clearAllRemovesAllCachedFilesAndResetsUsage`: stores entries, calls `clearAll()`, asserts `currentUsageBytes() == 0`.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter StreamCacheManagerTests`
Expected: FAIL.

- [ ] **Step 3: Implement `StreamCacheManager` and `CachingResourceLoaderDelegate`**

Persist lightweight `index.json` alongside cached audio files under `directory`; protect reads/writes with `NSLock`. In `CachingResourceLoaderDelegate`, serve `AVAssetResourceLoadingRequest` via `URLSession` `Range` requests with custom `headers`; if response lacks `Content-Length` or has `mpegurl` content-type, stream directly to `dataRequest` without writing partial/invalid cache entries; when full content bytes `[0..<contentLength]` are collected cleanly, persist via `cacheManager.storeComplete(...)` and evict LRU excluding active `cacheKey`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Offline/StreamCacheManager.swift ios/Packages/MusicCore/Tests/MusicCoreTests/StreamCacheManagerTests.swift
git commit -m "feat(offline): add LRU StreamCacheManager and AVAssetResourceLoaderDelegate proxy"
```

---

### Task 4: Offline/Cache-First Playback Resolution & Backend Integration

**Files:**
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerBackend.swift`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Playback/AudioPlayerService.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/OfflineAndCachePlaybackTests.swift`

**Interfaces:**
- Consumes: Task 2 (`DownloadManager`), Task 3 (`StreamCacheManager`, `CachingResourceLoaderDelegate`), M1 (`AudioPlayerService`, `AVAudioPlayerBackend`, `PlaybackResolver`).
- Produces:
  - `AudioPlayerBackend.load(source: ResolvedMediaSource, cacheKey: String?)` (default forwarding convenience keeps existing calls valid)
  - `AVAudioPlayerBackend.init(streamCacheManager: StreamCacheManager? = nil)` — routes cacheable remote HTTP(S) URLs through `CachingResourceLoaderDelegate` (`music-cache://`), loads `source.isLocalFile` or non-cacheable/HLS URLs directly via `AVURLAsset`.
  - `AudioPlayerService.init(..., localMediaLookup: (@MainActor (Track, AudioQuality) -> ResolvedMediaSource?)? = nil)` — checks `localMediaLookup` before calling `PlaybackResolver`.

- [ ] **Step 1: Write failing tests in `OfflineAndCachePlaybackTests.swift`**

Test:
1. `downloadedTrackPlaysOfflineWithoutInvokingResolvers`: resolver always throws network error; `localMediaLookup` returns offline `file://` `ResolvedMediaSource`; asserts `status == .playing`, `activeResolverId == "offline"`, and resolver call count `== 0`.
2. `completeStreamCacheTakesPrecedenceOverLiveResolverWhenNotDownloaded`: `localMediaLookup` returns complete stream cache `file://` source; asserts `activeResolverId == "cache"` and resolver call count `== 0`.
3. `cacheMissFallsThroughToLiveResolver`: `localMediaLookup` returns `nil`; asserts live resolver is invoked and `backend.load` receives non-nil `cacheKey`.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter OfflineAndCachePlaybackTests`
Expected: FAIL.

- [ ] **Step 3: Update `AudioPlayerBackend.swift` and `AudioPlayerService.swift`**

Keep existing `AudioPlayerBackend.load(source:)` signature working via protocol extension or optional parameter so M1 tests remain green without breaking edits. Attach `CachingResourceLoaderDelegate` to `AVURLAsset.resourceLoader` on a dedicated serial queue only when `streamCacheManager != nil`, `!source.isLocalFile`, `cacheKey != nil`, and `cacheManager.isCacheable(source: source)`.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Playback ios/Packages/MusicCore/Tests/MusicCoreTests/OfflineAndCachePlaybackTests.swift
git commit -m "feat(playback): prioritize offline downloads and stream cache before live resolution"
```

---

### Task 5: M2 SwiftUI UI Integration & iOS 26 Build Verification

**Files:**
- Modify: `ios/MusicApp/AppEnvironment.swift`
- Modify: `ios/MusicApp/MusicApp.swift`
- Create: `ios/MusicApp/Views/RemotePlaylistDetailView.swift`
- Create: `ios/MusicApp/Views/ImportPlaylistSheet.swift`
- Modify: `ios/MusicApp/Views/SearchView.swift`
- Modify: `ios/MusicApp/Views/LibraryView.swift`
- Modify: `ios/MusicApp/Views/NowPlayingView.swift`
- Modify: `ios/MusicApp/Views/SourcesView.swift`

**Interfaces:**
- Consumes: All M1 + M2 public APIs of `MusicCore`.
- Produces: Complete M2 runnable iOS 26 Simulator app.

- [ ] **Step 1: Wire `DownloadManager`, `StreamCacheManager`, and `DownloadedTrackRecord` in `AppEnvironment.swift` and `MusicApp.swift`**

Register `DownloadedTrackRecord.self` in `ModelContainer`, construct `StreamCacheManager` under `Caches/StreamCache` and `DownloadManager` under `Application Support/Downloads`, pass `localMediaLookup` (`downloadManager.localMediaSource(for: track) ?? streamCacheManager.completeCachedSource(for: track, quality: quality)`) into `AudioPlayerService`, and pause/resume downloads on `scenePhase` changes.

- [ ] **Step 2: Add `RemotePlaylistDetailView.swift` and `ImportPlaylistSheet.swift`, and update `SearchView`, `LibraryView`, `NowPlayingView`, `SourcesView`**

- `SearchView`: add segmented `单曲 | 歌单` mode; in `歌单` mode call `provider.searchSheets(query:page:)` and navigate to `RemotePlaylistDetailView` (paginated `fetchPlaylistDetail`, play all, save to local playlists). Also add "下载" action to track context menus.
- `LibraryView`: add 「已下载」 section (active download queue with progress/pause/resume/cancel + completed offline tracks with play-all and swipe-to-delete) and toolbar button opening `ImportPlaylistSheet` (pick enabled plugin with `.importSheet`, paste link/ID, call `importPlaylist`, save via `LibraryStore.importPlaylist`).
- `NowPlayingView`: add download button (shows progress / checkmark / HLS error banner), always show quality selector (`player.activeQuality ?? player.preferredQuality`), clamp Slider max bound with `max(player.duration, player.currentTime, 1)`.
- `SourcesView`: add 「离线与播放缓存」 section showing current stream cache MB, LRU cap picker (`500 MB` / `1 GB` / `2 GB`), and 「清空播放缓存」 button.

- [ ] **Step 3: Run full `MusicCore` tests and iOS 26 Simulator build**

Run:
1. `swift test --package-path ios/Packages/MusicCore`
2. `xcodebuild -project ios/MusicApp.xcodeproj -scheme MusicApp -sdk iphonesimulator -destination 'platform=iOS Simulator,id=0ABF6856-30C5-4D70-89BD-46DF1542E955' CODE_SIGNING_ALLOWED=NO build`
Expected: Both exit 0 with zero errors.

- [ ] **Step 4: Commit**

```bash
git add ios/MusicApp
git commit -m "feat(ios): add M2 playlist search/import, offline downloads, and cache UI"
```
