import CFNetwork
import Foundation
import Observation

// MARK: - Per-Source Proxy & Mirror Routing Models

public enum NetworkRouteScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case all
    case officialAPI
    case jsPlugins
    case scrobble
    case remoteNAS
    case customHost

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部网络请求"
        case .officialAPI: return "官方音乐接口"
        case .jsPlugins: return "JS 音源插件"
        case .scrobble: return "Scrobble 同步"
        case .remoteNAS: return "远端 NAS / 媒体库"
        case .customHost: return "自定义域名"
        }
    }

    public func matchesHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        switch self {
        case .all:
            return true
        case .officialAPI:
            return Self.matchesAnySuffix(lower, suffixes: [
                "music.163.com", "126.net", "y.qq.com", "qq.com",
                "kugou.com", "kuwo.cn", "migu.cn", "bilibili.com", "itunes.apple.com"
            ])
        case .jsPlugins:
            return Self.matchesAnySuffix(lower, suffixes: [
                "raw.githubusercontent.com", "github.com", "gist.githubusercontent.com",
                "cdn.jsdelivr.net", "unpkg.com", "gitee.com"
            ])
        case .scrobble:
            return Self.matchesAnySuffix(lower, suffixes: [
                "ws.audioscrobbler.com", "last.fm", "api.listenbrainz.org",
                "listenbrainz.org", "libre.fm"
            ])
        case .remoteNAS:
            return lower == "localhost"
                || lower.hasSuffix(".local")
                || lower.hasPrefix("192.168.")
                || lower.hasPrefix("10.")
                || lower.hasPrefix("172.16.")
                || lower.hasPrefix("172.17.")
                || lower.hasPrefix("172.18.")
                || lower.hasPrefix("172.19.")
                || lower.hasPrefix("172.2")
                || lower.hasPrefix("172.30.")
                || lower.hasPrefix("172.31.")
                || lower.hasPrefix("100.")
        case .customHost:
            // Requires explicit hostPattern matching on the rule itself
            return false
        }
    }

    private static func matchesAnySuffix(_ host: String, suffixes: [String]) -> Bool {
        suffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }
}

public enum NetworkProxyKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case direct
    case http
    case socks5
    case mirrorDomain

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .direct: return "直连"
        case .http: return "HTTP 代理"
        case .socks5: return "SOCKS5 代理"
        case .mirrorDomain: return "镜像 / 反代域名"
        }
    }
}

public struct NetworkRoutingRule: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var enabled: Bool
    public var scope: NetworkRouteScope
    public var hostPattern: String
    public var proxyKind: NetworkProxyKind
    public var proxyHost: String
    public var proxyPort: Int
    public var mirrorBaseURL: String
    public var username: String
    public var password: String

    public init(
        id: String = UUID().uuidString,
        name: String,
        enabled: Bool = true,
        scope: NetworkRouteScope = .customHost,
        hostPattern: String = "",
        proxyKind: NetworkProxyKind = .direct,
        proxyHost: String = "",
        proxyPort: Int = 7890,
        mirrorBaseURL: String = "",
        username: String = "",
        password: String = ""
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.scope = scope
        self.hostPattern = hostPattern
        self.proxyKind = proxyKind
        self.proxyHost = proxyHost
        self.proxyPort = proxyPort
        self.mirrorBaseURL = mirrorBaseURL
        self.username = username
        self.password = password
    }

    public func matches(url: URL, scopeHint: NetworkRouteScope? = nil) -> Bool {
        guard enabled, let host = url.host?.lowercased(), !host.isEmpty else { return false }

        let trimmedPattern = hostPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPattern.isEmpty {
            let patternMatch = Self.matchesHostPattern(host: host, patternList: trimmedPattern)
            if !patternMatch {
                return false
            }
            // If an explicit scopeHint is provided and rule is scoped to a specific category (not .all / .customHost), honor it.
            if let scopeHint, scope != .all, scope != .customHost {
                return scope == scopeHint
            }
            return true
        }

        // Empty hostPattern -> match by scope alone
        if let scopeHint {
            return scope == .all || scope == scopeHint
        }
        return scope.matchesHost(host)
    }

    public static func matchesHostPattern(host: String, patternList: String) -> Bool {
        let lowerHost = host.lowercased()
        let tokens = patternList
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }

        for token in tokens {
            if token == "*" { return true }
            if token.hasPrefix("*.") {
                let suffix = String(token.dropFirst(2))
                if lowerHost == suffix || lowerHost.hasSuffix(".\(suffix)") {
                    return true
                }
            } else if token.hasSuffix(".*") {
                let prefix = String(token.dropLast(1))
                if lowerHost.hasPrefix(prefix) {
                    return true
                }
            } else if token.hasPrefix(".") {
                let bare = String(token.dropFirst())
                if lowerHost == bare || lowerHost.hasSuffix(token) {
                    return true
                }
            } else if lowerHost == token {
                return true
            }
        }
        return false
    }
}

public struct NetworkRoutingDecision: Equatable, Sendable {
    public let matchedRuleId: String?
    public let matchedRuleName: String?
    public let proxyKind: NetworkProxyKind
    public let effectiveURL: URL
    public let proxyHost: String?
    public let proxyPort: Int?
    public let username: String?
    public let password: String?

    public var isDirect: Bool {
        proxyKind == .direct
    }

    public var sessionCacheKey: String? {
        guard proxyKind == .http || proxyKind == .socks5,
              let host = proxyHost, !host.isEmpty,
              let port = proxyPort, (1...65535).contains(port) else {
            return nil
        }
        return "\(proxyKind.rawValue)|\(host):\(port)|\(username ?? "")|\(password ?? "")"
    }

    public init(
        matchedRuleId: String? = nil,
        matchedRuleName: String? = nil,
        proxyKind: NetworkProxyKind = .direct,
        effectiveURL: URL,
        proxyHost: String? = nil,
        proxyPort: Int? = nil,
        username: String? = nil,
        password: String? = nil
    ) {
        self.matchedRuleId = matchedRuleId
        self.matchedRuleName = matchedRuleName
        self.proxyKind = proxyKind
        self.effectiveURL = effectiveURL
        self.proxyHost = proxyHost
        self.proxyPort = proxyPort
        self.username = username
        self.password = password
    }

    /// Generates a `URLSessionConfiguration.connectionProxyDictionary` compatible with both iOS and macOS CFNetwork.
    public func makeConnectionProxyDictionary() -> [AnyHashable: Any]? {
        guard let host = proxyHost?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              let port = proxyPort,
              (1...65535).contains(port) else {
            return nil
        }

        switch proxyKind {
        case .direct, .mirrorDomain:
            return nil
        case .http:
            return [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: port,
                "HTTPSEnable": 1,
                "HTTPSProxy": host,
                "HTTPSPort": port
            ]
        case .socks5:
            var dict: [AnyHashable: Any] = [
                "SOCKSEnable": 1,
                "SOCKSProxy": host,
                "SOCKSPort": port
            ]
            if let user = username, !user.isEmpty {
                dict["SOCKSUser"] = user
                dict["SOCKSPassword"] = password ?? ""
            }
            return dict
        }
    }

    public func proxyAuthorizationHeaderValue() -> String? {
        guard proxyKind == .http,
              let user = username, !user.isEmpty else {
            return nil
        }
        let raw = "\(user):\(password ?? "")"
        return "Basic \(Data(raw.utf8).base64EncodedString())"
    }
}

// MARK: - Store & URL Resolver

private final class RoutingRulesSnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var rules: [NetworkRoutingRule]

    init(initial: [NetworkRoutingRule]) {
        self.rules = initial
    }

    init(loadingFromDefaultKey key: String) {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([NetworkRoutingRule].self, from: data) {
            self.rules = decoded
        } else {
            self.rules = []
        }
    }

    func update(_ newRules: [NetworkRoutingRule]) {
        lock.withLock { self.rules = newRules }
    }

    func snapshot() -> [NetworkRoutingRule] {
        lock.withLock { rules }
    }
}

@Observable
@MainActor
public final class NetworkProxyRoutingStore {
    public static let shared = NetworkProxyRoutingStore()
    public nonisolated static let defaultStorageKey = "com.hjz101.music.networkProxyRoutingRules.v1"
    private nonisolated static let sharedSnapshot = RoutingRulesSnapshotBox(loadingFromDefaultKey: defaultStorageKey)

    public private(set) var rules: [NetworkRoutingRule] = []

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let mirrorsSharedSnapshot: Bool
    private nonisolated let instanceSnapshot: RoutingRulesSnapshotBox

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = NetworkProxyRoutingStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.mirrorsSharedSnapshot = (userDefaults === UserDefaults.standard && storageKey == Self.defaultStorageKey)

        let loaded: [NetworkRoutingRule]
        if let data = userDefaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([NetworkRoutingRule].self, from: data) {
            loaded = decoded
        } else {
            loaded = []
        }
        self.rules = loaded
        self.instanceSnapshot = RoutingRulesSnapshotBox(initial: loaded)
        if mirrorsSharedSnapshot {
            Self.sharedSnapshot.update(loaded)
        }
    }

    public func addRule(_ rule: NetworkRoutingRule) {
        rules.append(rule)
        syncAndPersist()
    }

    public func updateRule(_ rule: NetworkRoutingRule) {
        if let idx = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[idx] = rule
            syncAndPersist()
        }
    }

    public func deleteRule(id: String) {
        rules.removeAll { $0.id == id }
        syncAndPersist()
    }

    public func toggleRule(id: String, enabled: Bool) {
        if let idx = rules.firstIndex(where: { $0.id == id }) {
            rules[idx].enabled = enabled
            syncAndPersist()
        }
    }

    public func replaceRules(_ newRules: [NetworkRoutingRule]) {
        rules = newRules
        syncAndPersist()
    }

    public func clearAll() {
        rules.removeAll()
        syncAndPersist()
    }

    /// Thread-safe nonisolated routing resolution for `URLSessionHTTPBridgeClient` and live UI URL testers.
    public nonisolated func resolve(
        for url: URL,
        scopeHint: NetworkRouteScope? = nil
    ) -> NetworkRoutingDecision {
        Self.resolve(url: url, rules: instanceSnapshot.snapshot(), scopeHint: scopeHint)
    }

    /// Nonisolated resolution against the global shared store (Swift 6 strict concurrency safe).
    public nonisolated static func resolveShared(
        for url: URL,
        scopeHint: NetworkRouteScope? = nil
    ) -> NetworkRoutingDecision {
        resolve(url: url, rules: sharedSnapshot.snapshot(), scopeHint: scopeHint)
    }

    public nonisolated static func resolve(
        url: URL,
        rules currentRules: [NetworkRoutingRule],
        scopeHint: NetworkRouteScope? = nil
    ) -> NetworkRoutingDecision {
        guard !currentRules.isEmpty else {
            return NetworkRoutingDecision(proxyKind: .direct, effectiveURL: url)
        }

        for rule in currentRules where rule.matches(url: url, scopeHint: scopeHint) {
            switch rule.proxyKind {
            case .direct:
                return NetworkRoutingDecision(
                    matchedRuleId: rule.id,
                    matchedRuleName: rule.name,
                    proxyKind: .direct,
                    effectiveURL: url
                )
            case .mirrorDomain:
                if let rewritten = Self.rewriteMirrorURL(original: url, mirrorBaseURLString: rule.mirrorBaseURL) {
                    return NetworkRoutingDecision(
                        matchedRuleId: rule.id,
                        matchedRuleName: rule.name,
                        proxyKind: .mirrorDomain,
                        effectiveURL: rewritten
                    )
                }
            case .http, .socks5:
                let host = rule.proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
                if !host.isEmpty, (1...65535).contains(rule.proxyPort) {
                    return NetworkRoutingDecision(
                        matchedRuleId: rule.id,
                        matchedRuleName: rule.name,
                        proxyKind: rule.proxyKind,
                        effectiveURL: url,
                        proxyHost: host,
                        proxyPort: rule.proxyPort,
                        username: rule.username.isEmpty ? nil : rule.username,
                        password: rule.password.isEmpty ? nil : rule.password
                    )
                }
            }
        }

        return NetworkRoutingDecision(proxyKind: .direct, effectiveURL: url)
    }

    /// Rewrites an HTTP/HTTPS URL onto a configured reverse-proxy / mirror base URL, validating schemes and preserving path/query/fragment.
    public nonisolated static func rewriteMirrorURL(original: URL, mirrorBaseURLString: String) -> URL? {
        let trimmedMirror = mirrorBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMirror.isEmpty else { return nil }

        let origScheme = (original.scheme ?? "").lowercased()
        guard origScheme == "http" || origScheme == "https" else { return nil }

        // Optional template format: https://mirror.example.com/proxy?url={url} or https://ghproxy.net/{url}
        if trimmedMirror.contains("{url}") {
            let encoded = original.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? original.absoluteString
            let candidateString = trimmedMirror.replacingOccurrences(of: "{url}", with: encoded)
            guard let candidate = URL(string: candidateString),
                  let scheme = candidate.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = candidate.host, !host.isEmpty,
                  candidate.user == nil, candidate.password == nil else {
                return nil
            }
            return candidate
        }

        guard let mirrorURL = URL(string: trimmedMirror),
              let mirrorScheme = mirrorURL.scheme?.lowercased(),
              mirrorScheme == "http" || mirrorScheme == "https",
              let mirrorHost = mirrorURL.host, !mirrorHost.isEmpty,
              mirrorURL.user == nil, mirrorURL.password == nil,
              var origComps = URLComponents(url: original, resolvingAgainstBaseURL: false),
              let mirrorComps = URLComponents(url: mirrorURL, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let mirrorBasePath = mirrorComps.path.hasSuffix("/")
            ? String(mirrorComps.path.dropLast())
            : mirrorComps.path
        let origPath = origComps.path.hasPrefix("/") ? origComps.path : "/\(origComps.path)"

        origComps.scheme = mirrorComps.scheme
        origComps.host = mirrorComps.host
        origComps.port = mirrorComps.port
        origComps.user = nil
        origComps.password = nil
        origComps.path = mirrorBasePath.isEmpty ? origPath : (mirrorBasePath + origPath)
        return origComps.url
    }

    // MARK: - Quick Presets

    public static var quickPresets: [NetworkRoutingRule] {
        [
            NetworkRoutingRule(
                name: "Last.fm 反代镜像",
                enabled: true,
                scope: .scrobble,
                hostPattern: "ws.audioscrobbler.com",
                proxyKind: .mirrorDomain,
                mirrorBaseURL: "https://lastfm-proxy.example.com"
            ),
            NetworkRoutingRule(
                name: "ListenBrainz 代理",
                enabled: true,
                scope: .scrobble,
                hostPattern: "api.listenbrainz.org",
                proxyKind: .http,
                proxyHost: "127.0.0.1",
                proxyPort: 7890
            ),
            NetworkRoutingRule(
                name: "GitHub Raw 插件镜像",
                enabled: true,
                scope: .jsPlugins,
                hostPattern: "raw.githubusercontent.com",
                proxyKind: .mirrorDomain,
                mirrorBaseURL: "https://ghfast.top/https://raw.githubusercontent.com"
            ),
            NetworkRoutingRule(
                name: "自定义 NAS SOCKS5 代理",
                enabled: true,
                scope: .remoteNAS,
                hostPattern: "*.local, 192.168.*",
                proxyKind: .socks5,
                proxyHost: "127.0.0.1",
                proxyPort: 1080
            )
        ]
    }

    private func syncAndPersist() {
        let current = rules
        instanceSnapshot.update(current)
        if mirrorsSharedSnapshot {
            Self.sharedSnapshot.update(current)
        }
        if let data = try? JSONEncoder().encode(current) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}
