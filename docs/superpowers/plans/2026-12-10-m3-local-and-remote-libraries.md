# M3 Local Files, WebDAV & OpenSubsonic Libraries Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement M3 of the iOS 26 music player — local audio file & live folder import (Files / iCloud Drive with security-scoped bookmarks, `AVAsset` metadata/artwork, and on-demand iCloud download), WebDAV directory browsing & streaming, OpenSubsonic search/browse/lyrics/streaming with salted MD5 auth, Keychain credential storage, and M3 SwiftUI screens.

**Architecture:** Extends `MusicCore` (`ios/Packages/MusicCore/Sources/MusicCore/Libraries/`) with `LocalLibraryManager`, `WebDAVProvider`, `OpenSubsonicProvider`, and `RemoteLibraryManager` conforming to `MusicSourceProvider` so M1 playback and M2 offline downloads/caching work uniformly across all local and remote sources. All remote passwords stay exclusively in `SecretStore` (iOS Keychain).

**Tech Stack:** Swift 6.4, SwiftUI (iOS 26.0+), `AVFoundation` (`AVURLAsset.load(.commonMetadata)`), `Foundation` (`XMLParser`, `FileManager`), `CryptoKit` (salted MD5), `SwiftData`, `Security` (Keychain), `Swift Testing`.

**Spec:** `docs/superpowers/specs/2026-12-10-ios-music-player-design.md`

## Global Constraints

- Deployment target: `iOS 26.0+`, Swift 6.4 strict concurrency, macOS 15+ package tests (`swift test`).
- Zero third-party XML/WebDAV/Subsonic dependencies: parse WebDAV XML with Foundation `XMLParser` and OpenSubsonic JSON with `JSONSerialization`/`Codable`.
- Security: WebDAV & OpenSubsonic passwords MUST be stored ONLY in `SecretStore` (Keychain) keyed by `remote.<sourceId>.password`; OpenSubsonic MUST use salted MD5 (`s` + `t = md5(password + salt)`), never plaintext `p=`; only `http://` and `https://` base URLs allowed (no self-signed TLS bypass).
- Local files: support single-file bookmarks (`LocalTrackRecord`) and live directory bookmarks (`LocalFolderRecord`); pair `startAccessingSecurityScopedResource()` / `stopAccessingSecurityScopedResource()`; auto-trigger `FileManager.default.startDownloadingUbiquitousItem(at:)` on evicted iCloud Drive files.
- Redact `t=` / `s=` Subsonic auth tokens in `LogRedactor` alongside existing secrets.

## Review Focus

1. **Security-scoped resource lifecycle for playing local files:** Releasing `stopAccessingSecurityScopedResource()` before `AVPlayer` finishes reading breaks playback on iOS; `LocalLibraryManager` must retain active access for the currently playing local URL and release the previous one cleanly when switching tracks (pinned in Task 2).
2. **WebDAV XML namespace variations & self-directory exclusion:** Servers return `D:response`, `d:response`, or unprefixed `response`, plus the requested directory itself as the first `<response>`; parser must ignore namespace prefixes and skip the self-directory entry to prevent infinite recursion (pinned in Task 3).
3. **OpenSubsonic secret hygiene:** Must never emit `p=` plaintext passwords, never persist passwords in `RemoteSourceRecord`, scrub `t`/`s`/`Authorization` in `LogRedactor`, and delete Keychain entries when removing a remote source (pinned in Task 4).
4. **Evicted iCloud Drive files:** Tapping an evicted ubiquitous item must detect `.notDownloaded`, invoke `startDownloadingUbiquitousItem(at:)`, and surface a clear status/error instead of an opaque `AVPlayer` crash (pinned in Task 2).
5. **Uniform M2 offline download & playback integration for WebDAV/OpenSubsonic:** `AppEnvironment` must route `originProviderLookup` across both `PluginManager` and `RemoteLibraryManager` so WebDAV/OpenSubsonic tracks play, cache, and download offline with fresh auth headers/salted tokens (pinned in Task 4 & Task 5).

---

## File Structure Map

- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Models/SourceProtocols.swift` — add `BrowseItem`, `RemoteSourceKind`, `RemoteSourceConfig`, `browse(path:)` default method
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift` — add `LocalTrackRecord`, `LocalFolderRecord`, `RemoteSourceRecord`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Utils/LogRedactor.swift` — scrub Subsonic `t`/`s` query params too
- Create: `shared/fixtures/webdav-propfind.xml`, `shared/fixtures/opensubsonic-search3.json`, `shared/fixtures/opensubsonic-playlists.json`, `shared/fixtures/opensubsonic-lyrics.json`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/LocalLibraryManager.swift` — `LocalLibraryError`, `AudioMetadataReader`, `UbiquitousFileChecker`, `LocalLibraryManager`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/WebDAVProvider.swift` — `WebDAVXMLParser`, `WebDAVProvider`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/OpenSubsonicProvider.swift` — `OpenSubsonicProvider`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/RemoteLibraryManager.swift` — `RemoteLibraryManager`
- Modify: `ios/MusicApp/AppEnvironment.swift` — register M3 SwiftData models, wire `LocalLibraryManager` & `RemoteLibraryManager` into `AudioPlayerService` & `DownloadManager`
- Create: `ios/MusicApp/Views/LocalLibraryView.swift` — import files/folders, live refresh, folder browse, playback
- Create: `ios/MusicApp/Views/RemoteLibraryBrowserView.swift` — WebDAV folder browser & OpenSubsonic album/playlist browser
- Create: `ios/MusicApp/Views/AddRemoteSourceSheet.swift` — WebDAV/OpenSubsonic form + connection test + Keychain save
- Modify: `ios/MusicApp/Views/LibraryView.swift`, `SearchView.swift`, `SourcesView.swift` — M3 UI integration

---

### Task 1: M3 Domain Models, SwiftData Records, LogRedactor Update & Shared Fixtures

**Files:**
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Models/SourceProtocols.swift`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Storage/SwiftDataModels.swift`
- Modify: `ios/Packages/MusicCore/Sources/MusicCore/Utils/LogRedactor.swift`
- Create: `shared/fixtures/webdav-propfind.xml`
- Create: `shared/fixtures/opensubsonic-search3.json`
- Create: `shared/fixtures/opensubsonic-playlists.json`
- Create: `shared/fixtures/opensubsonic-lyrics.json`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/M3ModelTests.swift`

**Interfaces:**
- Consumes: M1/M2 `Track`, `RemotePlaylist`, `LogRedactor`.
- Produces:
  - `public enum BrowseItem: Equatable, Hashable, Identifiable, Sendable` (`.directory(id: String, name: String, path: String)`, `.track(Track)`, `.playlist(RemotePlaylist)`)
  - `public enum RemoteSourceKind: String, Codable, CaseIterable, Sendable` (`.webdav`, `.opensubsonic`)
  - `public struct RemoteSourceConfig: Codable, Hashable, Identifiable, Sendable` (`id`, `name`, `kind`, `baseURL`, `basePath`, `username`)
  - `MusicSourceProvider.browse(path: String?) async throws -> [BrowseItem]` (default throws `.unsupportedCapability`)
  - `@Model public final class LocalTrackRecord` (`trackId`, `bookmarkData`, `title`, `artist`, `album`, `duration`, `artworkFileName`, `addedAt`)
  - `@Model public final class LocalFolderRecord` (`folderId`, `name`, `bookmarkData`, `lastScannedAt`)
  - `@Model public final class RemoteSourceRecord` (`sourceId`, `name`, `kindRaw`, `baseURLString`, `basePath`, `username`, `createdAt`)

- [ ] **Step 1: Add M3 fixtures and write failing `M3ModelTests.swift`**

Write fixtures (`webdav-propfind.xml` with mixed `D:`/`d:` namespaces and percent-encoded Chinese names, `opensubsonic-search3.json`, `opensubsonic-playlists.json`, `opensubsonic-lyrics.json`) and tests asserting:
1. `browseItemIdentitiesAndRemoteSourceConfigRoundTrip`
2. `m3SwiftDataRecordsPersistWithoutStoringPasswords`
3. `logRedactorScrubsSubsonicTokenAndSaltQueryParams`

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter M3ModelTests`
Expected: FAIL.

- [ ] **Step 3: Implement M3 models, SwiftData records, and `LogRedactor` update**

Add `t` and `s` (when preceded by `[?&]`) to `LogRedactor` query redaction patterns so Subsonic salted tokens never leak in logs.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add shared/fixtures ios/Packages/MusicCore
git commit -m "feat(m3): add local/remote library models, SwiftData records, and test fixtures"
```

---

### Task 2: `LocalLibraryManager` (Single File & Live Folder Bookmarks, Metadata, iCloud Drive)

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/LocalLibraryManager.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/LocalLibraryTests.swift`

**Interfaces:**
- Consumes: Task 1 (`LocalTrackRecord`, `LocalFolderRecord`, `BrowseItem`), M1 (`Track`, `ResolvedMediaSource`).
- Produces:
  - `public enum LocalLibraryError: Error, LocalizedError, Equatable, Sendable` (`.unsupportedAudioFormat`, `.bookmarkStale`, `.downloadingFromICloud`, `.fileUnavailable`)
  - `public struct LocalAudioMetadata: Equatable, Sendable` (`title`, `artist`, `album`, `duration`, `artworkData`)
  - `public protocol AudioMetadataReader: Sendable` (`func readMetadata(from url: URL) async -> LocalAudioMetadata`)
  - `public final class AVFoundationMetadataReader: AudioMetadataReader`
  - `public protocol UbiquitousFileChecker: Sendable` (`func ensureLocalOrTriggerDownload(url: URL) throws -> Bool` — returns `true` if locally readable, `false` if evicted & download triggered)
  - `public final class FileManagerUbiquitousChecker: UbiquitousFileChecker`
  - `@Observable @MainActor public final class LocalLibraryManager`
    - `public static let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "alac", "wav", "aiff", "aif"]`
    - `singleTracks: [Track]`, `folders: [LocalFolderRecord]`, `folderTracksById: [String: [Track]]`
    - `importFile(url: URL) async throws -> Track`
    - `importFolder(url: URL) async throws -> LocalFolderRecord`
    - `refreshFolders() async`
    - `browseFolder(folderId: String, subpath: String?) async throws -> [BrowseItem]`
    - `resolveLocalMediaSource(for track: Track) throws -> ResolvedMediaSource` (checks ubiquitous download status, retains security-scoped access for active track and releases previous access)
    - `removeTrack(id: String) throws`, `removeFolder(id: String) throws`

- [ ] **Step 1: Write failing tests in `LocalLibraryTests.swift`**

Test:
1. `importsSingleAudioFileExtractsMetadataAndRejectsNonAudio`: imports temp `.flac` file with stub `AudioMetadataReader` returning artwork + tags; verifies artwork cached to disk & non-audio `.txt` throws `.unsupportedAudioFormat`.
2. `liveFolderReflectsAddedAndDeletedFilesAndBrowsesSubdirectories`: imports temp directory containing `sub/b.mp3` & `a.flac`, verifies `browseFolder` returns directory `sub` + track `a.flac`; adds `c.m4a` and deletes `a.flac`, calls `refreshFolders()`, asserts live update.
3. `evictedICloudFileTriggersDownloadAndThrowsDownloadingStatus`: stub `UbiquitousFileChecker` returns `false` on evicted URL; asserts `resolveLocalMediaSource` throws `.downloadingFromICloud`.
4. `removeTrackAndFolderDeletesRecordsAndCleansArtwork`: verifies CRUD cleanup.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter LocalLibraryTests`
Expected: FAIL.

- [ ] **Step 3: Implement `LocalLibraryManager.swift`**

Use `.minimalBookmark` on iOS (`#if os(iOS)`) and `[]` on macOS (`swift test`) for bookmark creation/resolution. Track `activeScopedURL: URL?` so switching tracks calls `stopAccessingSecurityScopedResource()` on the prior URL only after the new track takes over.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Libraries/LocalLibraryManager.swift ios/Packages/MusicCore/Tests/MusicCoreTests/LocalLibraryTests.swift
git commit -m "feat(local): add LocalLibraryManager with live folder bookmarks, metadata, and iCloud support"
```

---

### Task 3: `WebDAVProvider` (`PROPFIND` XML Parser, Browsing & Auth Streaming)

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/WebDAVProvider.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/WebDAVProviderTests.swift`

**Interfaces:**
- Consumes: Task 1 (`BrowseItem`, `RemoteSourceConfig`), M1 (`HTTPBridgeClient`, `SecretStore`, `MusicSourceProvider`, `Track`, `ResolvedMediaSource`, `LogRedactor`).
- Produces:
  - `public struct WebDAVEntry: Equatable, Sendable` (`href`, `displayName`, `isDirectory`, `contentLength`, `contentType`)
  - `public enum WebDAVXMLParser` (`public static func parse(xml: String) throws -> [WebDAVEntry]`)
  - `public final class WebDAVProvider: MusicSourceProvider`
    - `init(config: RemoteSourceConfig, secretStore: any SecretStore, httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient())`
    - `func testConnection() async throws`
    - `func browse(path: String?) async throws -> [BrowseItem]`
    - `func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource`

- [ ] **Step 1: Write failing tests in `WebDAVProviderTests.swift`**

Test:
1. `parsesMixedNamespacePropfindXMLAndDecodesChinesePaths`: parses `shared/fixtures/webdav-propfind.xml`, asserts `D:` and `d:` elements both parsed, percent-encoded Chinese filenames decoded, and collections distinguished from files.
2. `browseExcludesSelfDirectoryFiltersAudioAndSendsBasicAuth`: verifies `PROPFIND` with `Depth: 1` and `Authorization: Basic ...`, excludes self directory, returns subdirectories + supported audio files only (skipping `.txt`/`.jpg`).
3. `resolveMediaBuildsAuthenticatedStreamSourceAndRejectsPathTraversal`: verifies `resolveMedia` returns direct `http`/`https` URL with fresh `Authorization: Basic ...` header from `SecretStore` and rejects `..` traversal paths.
4. `testConnectionValidates207Or2xxAndFailsOn401`: verifies 207 succeeds and 401 throws redacted error.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter WebDAVProviderTests`
Expected: FAIL.

- [ ] **Step 3: Implement `WebDAVXMLParser` and `WebDAVProvider`**

Strip XML namespace prefixes by comparing `elementName.split(separator: ":").last?.lowercased()`. Normalize request path vs `<href>` path (stripping trailing `/` and percent-decoding) to exclude the self directory reliably.

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Libraries/WebDAVProvider.swift ios/Packages/MusicCore/Tests/MusicCoreTests/WebDAVProviderTests.swift
git commit -m "feat(webdav): add WebDAV XML parser and authenticated WebDAVProvider"
```

---

### Task 4: `OpenSubsonicProvider` & `RemoteLibraryManager`

**Files:**
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/OpenSubsonicProvider.swift`
- Create: `ios/Packages/MusicCore/Sources/MusicCore/Libraries/RemoteLibraryManager.swift`
- Test: `ios/Packages/MusicCore/Tests/MusicCoreTests/OpenSubsonicAndRemoteManagerTests.swift`

**Interfaces:**
- Consumes: Task 1 (`RemoteSourceConfig`, `RemoteSourceRecord`, `BrowseItem`), Task 3 (`WebDAVProvider`), M1 (`HTTPBridgeClient`, `SecretStore`, `MusicSourceProvider`, `Track`, `RemotePlaylist`, `LyricPayload`).
- Produces:
  - `public final class OpenSubsonicProvider: MusicSourceProvider`
    - `init(config: RemoteSourceConfig, secretStore: any SecretStore, httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(), saltGenerator: @escaping @Sendable () -> String = ...)`
    - `func testConnection() async throws` (`ping.view`)
    - `func search(query: String, page: Int, type: SearchType) async throws -> SearchPage` (`search3.view`)
    - `func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage` (`getPlaylists.view`)
    - `func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage` (`getPlaylist.view`)
    - `func browse(path: String?) async throws -> [BrowseItem]` (`path == nil` -> playlists + recent albums; `path == "album:<id>"` -> `getAlbum.view` tracks)
    - `func fetchLyric(track: Track) async throws -> LyricPayload?` (`getLyricsBySongId.view` with fallback to `getLyrics.view`)
    - `func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource` (builds fresh salted `stream.view` URL)
  - `@Observable @MainActor public final class RemoteLibraryManager`
    - `sources: [RemoteSourceRecord]`
    - `addSource(name:kind:baseURL:basePath:username:password:) throws -> RemoteSourceRecord`
    - `testConnection(kind:baseURL:basePath:username:password:) async throws`
    - `deleteSource(id: String) throws` (also deletes Keychain secret!)
    - `provider(forSourceId: String) -> (any MusicSourceProvider)?`
    - `enabledSearchProviders() -> [any MusicSourceProvider]`

- [ ] **Step 1: Write failing tests in `OpenSubsonicAndRemoteManagerTests.swift`**

Test:
1. `openSubsonicUsesSaltedMD5NeverPlaintextPassword`: verifies `t = md5(password + salt)`, `s = salt`, `v = 1.16.1`, `f = json`, and `p=` is NEVER in any URL (`ping`, `search3`, `stream`, `getCoverArt`).
2. `openSubsonicSearchPlaylistsLyricsAndStreamResolution`: loads `shared/fixtures/opensubsonic-*.json` via mock HTTP client; verifies `search3` tracks + cover art URL, `getPlaylists` / `getPlaylist`, `getLyricsBySongId` (structured synced lyrics converted to LRC or raw text), and `resolveMedia` fresh salted stream URL.
3. `remoteLibraryManagerPersistsConfigAndStoresPasswordInSecretStoreOnly`: adds WebDAV & OpenSubsonic sources, verifies passwords exist only in `SecretStore` (`remote.<id>.password`), `enabledSearchProviders()` includes OpenSubsonic, `provider(forSourceId:)` returns both, and `deleteSource` wipes Keychain secret.

- [ ] **Step 2: Run tests to verify failure**

Run: `swift test --package-path ios/Packages/MusicCore --filter OpenSubsonicAndRemoteManagerTests`
Expected: FAIL.

- [ ] **Step 3: Implement `OpenSubsonicProvider.swift` and `RemoteLibraryManager.swift`**

In `OpenSubsonicProvider.fetchLyric`, handle OpenSubsonic `lyricsList.structuredLyrics` (converting `line: [{ start, value }]` millisecond timestamps to standard `[mm:ss.xxx]` LRC lines so `LRCParser` syncs them seamlessly!).

- [ ] **Step 4: Run tests to verify pass**

Run: `swift test --package-path ios/Packages/MusicCore`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/MusicCore/Sources/MusicCore/Libraries/OpenSubsonicProvider.swift ios/Packages/MusicCore/Sources/MusicCore/Libraries/RemoteLibraryManager.swift ios/Packages/MusicCore/Tests/MusicCoreTests/OpenSubsonicAndRemoteManagerTests.swift
git commit -m "feat(remote): add OpenSubsonicProvider with salted MD5 auth and RemoteLibraryManager"
```

---

### Task 5: M3 SwiftUI UI Integration & iOS 26 Build Verification

**Files:**
- Modify: `ios/MusicApp/AppEnvironment.swift`
- Create: `ios/MusicApp/Views/LocalLibraryView.swift`
- Create: `ios/MusicApp/Views/RemoteLibraryBrowserView.swift`
- Create: `ios/MusicApp/Views/AddRemoteSourceSheet.swift`
- Modify: `ios/MusicApp/Views/LibraryView.swift`
- Modify: `ios/MusicApp/Views/SearchView.swift`
- Modify: `ios/MusicApp/Views/SourcesView.swift`

**Interfaces:**
- Consumes: All M1–M3 public APIs of `MusicCore`.
- Produces: Complete M3 runnable iOS 26 Simulator app.

- [ ] **Step 1: Wire `LocalLibraryManager`, `RemoteLibraryManager`, and M3 SwiftData models in `AppEnvironment.swift`**

Update `AudioPlayerService.localMediaLookup` to allow `throws` (`(@MainActor (Track, AudioQuality) throws -> ResolvedMediaSource?)?`) so `LocalLibraryError.downloadingFromICloud` sets `status = .failed(...)` directly without falling through to network resolvers. Register `LocalTrackRecord`, `LocalFolderRecord`, `RemoteSourceRecord` in `ModelContainer`. Route `originProviderLookup` across `pluginManager.catalogProvider(forPluginId:) ?? remoteLibraryManager.provider(forSourceId:)` for both `AudioPlayerService` and `DownloadManager`. Route `localMediaLookup` to check `localLibraryManager` (for `track.sourceKind == .local`), then `downloadManager`, then `streamCacheManager`.

- [ ] **Step 2: Create `LocalLibraryView`, `RemoteLibraryBrowserView`, `AddRemoteSourceSheet`, and update `LibraryView`, `SearchView`, `SourcesView`**

- `LocalLibraryView`: `.fileImporter` for audio files AND folders, live refresh button, folder navigation (`browseFolder`), play local tracks, swipe-to-remove.
- `RemoteLibraryBrowserView`: browse WebDAV nested directories (`browse(path:)`) or OpenSubsonic albums & playlists, play tracks, context menu to download offline or favorite.
- `AddRemoteSourceSheet`: picker for WebDAV / OpenSubsonic, BaseURL, optional base path (WebDAV), username, `SecureField` password, 「测试连接」 button, save.
- `LibraryView`: add 「本地音乐」 entry and 「远端曲库」 list (navigating to `RemoteLibraryBrowserView`).
- `SearchView`: combine `pluginManager.enabledCatalogProviders() + remoteLibraryManager.enabledSearchProviders()` in the source chips so users can search OpenSubsonic right alongside MusicFree plugins!
- `SourcesView`: add 「远端曲库（WebDAV / OpenSubsonic）」 section with add sheet & swipe-to-delete.

- [ ] **Step 3: Run full `MusicCore` test suite and iOS 26 Simulator build**

Run:
1. `swift test --package-path ios/Packages/MusicCore`
2. `xcodebuild -project ios/MusicApp.xcodeproj -scheme MusicApp -sdk iphonesimulator -destination 'platform=iOS Simulator,id=0ABF6856-30C5-4D70-89BD-46DF1542E955' CODE_SIGNING_ALLOWED=NO build`
Expected: Both exit 0 with zero errors.

- [ ] **Step 4: Commit**

```bash
git add ios/MusicApp
git commit -m "feat(ios): add M3 local library, WebDAV, and OpenSubsonic UI"
```
