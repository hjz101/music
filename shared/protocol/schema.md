# Cross-Platform Music Player Protocol & JS Bridge Schema

This document defines the platform-agnostic contracts shared between the iOS client (`ios/`) and the future Android client (`android/`).

## 1. Canonical Domain Schemas

### `PlatformCode`
- `tx` — QQ Music (aliases: `qq`, `qq音乐`, `tencent`)
- `wy` — NetEase Cloud Music (aliases: `netease`, `网易云`, `网易云音乐`, `cloudmusic`)
- `kg` — Kugou Music (aliases: `kugou`, `酷狗`, `酷狗音乐`)
- `kw` — Kuwo Music (aliases: `kuwo`, `酷我`, `酷我音乐`)
- `mg` — Migu Music (aliases: `migu`, `咪咕`, `咪咕音乐`)
- `qs` — Qishui / Soda Music (aliases: `qishui`, `汽水`, `汽水音乐`, `sd`, `soda`)
- Any other non-empty string -> `custom(<lowercased>)`

### `AudioQuality` (Ascending Order)
`128k` < `320k` < `flac` < `flac24bit` < `hires` < `atmos` < `atmos_plus` < `master`

Mappings:
- MusicFree: `low` <-> `128k`, `standard` <-> `320k`, `high` <-> `flac`, `super` <-> `flac24bit` (also matches `hires`+)
- QT aliases: `standard` -> `128k`, `exhigh` -> `320k`, `lossless` -> `flac`, `lossless+` -> `flac24bit`

### `Track` JSON
```json
{
  "id": "string",
  "sourceId": "string",
  "sourceKind": "plugin | local | webdav | opensubsonic",
  "platformCode": "tx | wy | kg | kw | mg | qs | ...",
  "title": "string",
  "artist": "string",
  "album": "string | null",
  "artworkURL": "url | null",
  "duration": 240.0,
  "rawPayload": { "songmid": "...", "hash": "..." }
}
```

## 2. Native JS Runtime Host Contract

Platform-agnostic bootstrap scripts live in `shared/js-shims/`. Both iOS (`JavaScriptCore`) and future Android (`QuickJS`) expose only 3 core native bridges (plus timer & crypto helpers):

1. `__nativeHttpRequest(requestJson, callbackId)`
   - Request JSON: `{ url, method, headers, body, timeoutMs, followMax, responseType }`
   - Enforces `http` / `https` URL scheme allowlist.
   - Resolves callback with `{ ok, statusCode, headers, body, error }`.
2. `__nativeLog(level, message)`
   - Host applies secret redaction before appending to the plugin's bounded diagnostic ring buffer.
3. `__nativeGetUserVariables()`
   - Returns JSON object of Keychain/Keystore variables scoped strictly to this plugin ID.
4. Helper bridges:
   - `__nativeSetTimeout(callbackId, delayMs)` / `__nativeClearTimeout(timerId)`
   - `__nativeCrypto(op, payloadJson)` — native MD5, SHA1, SHA256, HMAC-SHA256, AES-CBC/ECB PKCS7.
