import CryptoKit
import Foundation
import Observation

public struct PendingScrobbleEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let durationSeconds: Int?
    public let listenedAtEpoch: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        artist: String,
        album: String? = nil,
        durationSeconds: Int? = nil,
        listenedAtEpoch: Int
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSeconds = durationSeconds
        self.listenedAtEpoch = listenedAtEpoch
    }
}

/// Manages ListenBrainz and Last.fm scrobbling with Keychain-backed credentials and offline retry queue.
@Observable
@MainActor
public final class ScrobbleService {
    private static let listenBrainzEnabledKey = "com.hjz101.music.scrobble.lbEnabled"
    private static let lastFmEnabledKey = "com.hjz101.music.scrobble.lfmEnabled"
    private static let pendingQueueKey = "com.hjz101.music.scrobble.pendingQueue"

    private static let lbTokenSecretKey = "scrobble.listenbrainz.token"
    private static let lfmApiKeySecretKey = "scrobble.lastfm.apiKey"
    private static let lfmApiSecretKey = "scrobble.lastfm.apiSecret"
    private static let lfmSessionKeySecretKey = "scrobble.lastfm.sessionKey"

    public var listenBrainzEnabled: Bool {
        didSet { defaults.set(listenBrainzEnabled, forKey: Self.listenBrainzEnabledKey) }
    }
    public var lastFmEnabled: Bool {
        didSet { defaults.set(lastFmEnabled, forKey: Self.lastFmEnabledKey) }
    }
    public private(set) var pendingEntries: [PendingScrobbleEntry] = []
    public private(set) var lastStatusMessage: String?

    private let secretStore: any SecretStore
    private let httpClient: any HTTPBridgeClient
    private let defaults: UserDefaults

    public init(
        secretStore: any SecretStore,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        defaults: UserDefaults = .standard
    ) {
        self.secretStore = secretStore
        self.httpClient = httpClient
        self.defaults = defaults
        self.listenBrainzEnabled = defaults.bool(forKey: Self.listenBrainzEnabledKey)
        self.lastFmEnabled = defaults.bool(forKey: Self.lastFmEnabledKey)
        if let data = defaults.data(forKey: Self.pendingQueueKey),
           let decoded = try? JSONDecoder().decode([PendingScrobbleEntry].self, from: data) {
            self.pendingEntries = decoded
        }
    }

    public var hasListenBrainzToken: Bool {
        (try? secretStore.get(forKey: Self.lbTokenSecretKey))?.isEmpty == false
    }

    public var hasLastFmCredentials: Bool {
        let key = (try? secretStore.get(forKey: Self.lfmApiKeySecretKey)) ?? ""
        let secret = (try? secretStore.get(forKey: Self.lfmApiSecretKey)) ?? ""
        let sk = (try? secretStore.get(forKey: Self.lfmSessionKeySecretKey)) ?? ""
        return !key.isEmpty && !secret.isEmpty && !sk.isEmpty
    }

    public func saveListenBrainzToken(_ token: String) throws {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            try secretStore.delete(forKey: Self.lbTokenSecretKey)
            listenBrainzEnabled = false
        } else {
            try secretStore.set(cleaned, forKey: Self.lbTokenSecretKey)
            listenBrainzEnabled = true
        }
    }

    public func saveLastFmCredentials(apiKey: String, apiSecret: String, sessionKey: String) throws {
        let k = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = apiSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let sk = sessionKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty || s.isEmpty || sk.isEmpty {
            try secretStore.delete(forKey: Self.lfmApiKeySecretKey)
            try secretStore.delete(forKey: Self.lfmApiSecretKey)
            try secretStore.delete(forKey: Self.lfmSessionKeySecretKey)
            lastFmEnabled = false
        } else {
            try secretStore.set(k, forKey: Self.lfmApiKeySecretKey)
            try secretStore.set(s, forKey: Self.lfmApiSecretKey)
            try secretStore.set(sk, forKey: Self.lfmSessionKeySecretKey)
            lastFmEnabled = true
        }
    }

    /// Standard Last.fm / ListenBrainz eligibility: track >= 30s and listened >= 50% or >= 240s.
    public nonisolated static func shouldScrobble(playedSeconds: TimeInterval, duration: TimeInterval) -> Bool {
        guard duration >= 30, playedSeconds.isFinite, duration.isFinite else { return false }
        return playedSeconds >= min(240.0, duration * 0.5)
    }

    public func submitNowPlaying(track: Track) async {
        guard listenBrainzEnabled || lastFmEnabled else { return }
        let entry = PendingScrobbleEntry(
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: track.duration.map { Int($0.rounded()) },
            listenedAtEpoch: Int(Date().timeIntervalSince1970)
        )
        if listenBrainzEnabled, let token = try? secretStore.get(forKey: Self.lbTokenSecretKey), !token.isEmpty {
            _ = await sendListenBrainz(entry: entry, listenType: "playing_now", token: token)
        }
        if lastFmEnabled, let creds = loadLastFmCredentials() {
            _ = await sendLastFm(entry: entry, method: "track.updateNowPlaying", creds: creds)
        }
    }

    public func submitScrobble(track: Track, startedAt: Date = Date()) async {
        guard listenBrainzEnabled || lastFmEnabled else { return }
        let entry = PendingScrobbleEntry(
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationSeconds: track.duration.map { Int($0.rounded()) },
            listenedAtEpoch: Int(startedAt.timeIntervalSince1970)
        )
        let ok = await deliverScrobble(entry)
        if ok {
            lastStatusMessage = "已打卡：\(track.title)"
            await flushPendingQueue()
        } else {
            enqueuePending(entry)
            lastStatusMessage = "网络波动，已暂存离线打卡队列（待传 \(pendingEntries.count) 条）"
        }
    }

    public func flushPendingQueue() async {
        guard !pendingEntries.isEmpty else { return }
        var remaining: [PendingScrobbleEntry] = []
        var sent = 0
        for entry in pendingEntries {
            if await deliverScrobble(entry) {
                sent += 1
            } else {
                remaining.append(entry)
            }
        }
        pendingEntries = remaining
        persistPendingQueue()
        if sent > 0 {
            lastStatusMessage = "已补传 \(sent) 条离线打卡记录"
        }
    }

    public nonisolated static func makeLastFmSignature(params: [String: String], apiSecret: String) -> String {
        let sortedKeys = params.keys.sorted()
        var concat = ""
        for key in sortedKeys where key != "format" && key != "callback" {
            concat += key + (params[key] ?? "")
        }
        concat += apiSecret
        return Insecure.MD5.hash(data: Data(concat.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    // MARK: - Private Delivery

    private func deliverScrobble(_ entry: PendingScrobbleEntry) async -> Bool {
        var anyAttempted = false
        var allSucceeded = true
        if listenBrainzEnabled, let token = try? secretStore.get(forKey: Self.lbTokenSecretKey), !token.isEmpty {
            anyAttempted = true
            if !(await sendListenBrainz(entry: entry, listenType: "single", token: token)) {
                allSucceeded = false
            }
        }
        if lastFmEnabled, let creds = loadLastFmCredentials() {
            anyAttempted = true
            if !(await sendLastFm(entry: entry, method: "track.scrobble", creds: creds)) {
                allSucceeded = false
            }
        }
        return anyAttempted && allSucceeded
    }

    private func sendListenBrainz(entry: PendingScrobbleEntry, listenType: String, token: String) async -> Bool {
        guard let url = URL(string: "https://api.listenbrainz.org/1/submit-listens") else { return false }
        var meta: [String: Any] = [
            "artist_name": entry.artist,
            "track_name": entry.title
        ]
        if let album = entry.album, !album.isEmpty {
            meta["release_name"] = album
        }
        if let dur = entry.durationSeconds, dur > 0 {
            meta["additional_info"] = ["duration_ms": dur * 1000, "media_player": "Xinran Music"]
        }
        var listenItem: [String: Any] = ["track_metadata": meta]
        if listenType == "single" {
            listenItem["listened_at"] = entry.listenedAtEpoch
        }
        let bodyObj: [String: Any] = [
            "listen_type": listenType,
            "payload": [listenItem]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: bodyObj) else { return false }
        let req = HTTPBridgeRequest(
            url: url,
            method: "POST",
            headers: [
                "Authorization": "Token \(token)",
                "Content-Type": "application/json"
            ],
            body: body,
            timeoutSeconds: 10
        )
        guard let resp = try? await httpClient.send(req) else { return false }
        return (200...299).contains(resp.statusCode)
    }

    private func sendLastFm(
        entry: PendingScrobbleEntry,
        method: String,
        creds: (apiKey: String, apiSecret: String, sessionKey: String)
    ) async -> Bool {
        guard let url = URL(string: "https://ws.audioscrobbler.com/2.0/") else { return false }
        var params: [String: String] = [
            "method": method,
            "api_key": creds.apiKey,
            "sk": creds.sessionKey,
            "artist": entry.artist,
            "track": entry.title
        ]
        if let album = entry.album, !album.isEmpty {
            params["album"] = album
        }
        if method == "track.scrobble" {
            params["timestamp"] = String(entry.listenedAtEpoch)
        }
        let sig = Self.makeLastFmSignature(params: params, apiSecret: creds.apiSecret)
        params["api_sig"] = sig
        params["format"] = "json"

        var comp = URLComponents()
        comp.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let formBody = comp.percentEncodedQuery?.data(using: .utf8) else { return false }
        let req = HTTPBridgeRequest(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: formBody,
            timeoutSeconds: 10
        )
        guard let resp = try? await httpClient.send(req) else { return false }
        return (200...299).contains(resp.statusCode)
    }

    private func loadLastFmCredentials() -> (apiKey: String, apiSecret: String, sessionKey: String)? {
        guard let k = try? secretStore.get(forKey: Self.lfmApiKeySecretKey), !k.isEmpty,
              let s = try? secretStore.get(forKey: Self.lfmApiSecretKey), !s.isEmpty,
              let sk = try? secretStore.get(forKey: Self.lfmSessionKeySecretKey), !sk.isEmpty else {
            return nil
        }
        return (k, s, sk)
    }

    private func enqueuePending(_ entry: PendingScrobbleEntry) {
        pendingEntries.append(entry)
        if pendingEntries.count > 200 {
            pendingEntries.removeFirst(pendingEntries.count - 200)
        }
        persistPendingQueue()
    }

    private func persistPendingQueue() {
        if let data = try? JSONEncoder().encode(pendingEntries) {
            defaults.set(data, forKey: Self.pendingQueueKey)
        }
    }
}
