import Foundation
import Observation

/// Thread-safe in-memory cookie cache shared by `OfficialCatalogProvider` and `OfficialAccountMediaResolver`.
/// Raw cookie secrets are stored persistently in `SecretStore` (Keychain) and hydrated into this vault at launch.
public final class PlatformCookieVault: @unchecked Sendable {
    public static let shared = PlatformCookieVault()

    private let lock = NSLock()
    private var cookiesByPlatform: [String: String] = [:]

    public init() {}

    public func setCookie(_ cookie: String?, for platform: PlatformCode) {
        let cleaned = cookie?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lock.withLock {
            if cleaned.isEmpty {
                cookiesByPlatform.removeValue(forKey: platform.code)
            } else {
                cookiesByPlatform[platform.code] = cleaned
            }
        }
    }

    public func cookieHeader(for platform: PlatformCode) -> String? {
        lock.withLock {
            cookiesByPlatform[platform.code]
        }
    }

    public func hasCookie(for platform: PlatformCode) -> Bool {
        cookieHeader(for: platform)?.isEmpty == false
    }

    public func cookieValue(named name: String, for platform: PlatformCode) -> String? {
        guard let header = cookieHeader(for: platform) else { return nil }
        return Self.extractCookieValue(named: name, from: header)
    }

    public func removeAll() {
        lock.withLock {
            cookiesByPlatform.removeAll()
        }
    }

    public static func extractCookieValue(named name: String, from cookieHeader: String) -> String? {
        for rawPair in cookieHeader.split(separator: ";") {
            let pair = rawPair.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            if key.caseInsensitiveCompare(name) == .orderedSame {
                let value = String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }
}

public struct PlatformAccountSession: Codable, Equatable, Identifiable, Sendable {
    public let platform: PlatformCode
    public let userId: String?
    public let nickname: String
    public let avatarURL: URL?
    public let isVIPHint: Bool
    public let updatedAt: Date

    public var id: String { platform.code }

    public init(
        platform: PlatformCode,
        userId: String?,
        nickname: String,
        avatarURL: URL? = nil,
        isVIPHint: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.platform = platform
        self.userId = userId
        self.nickname = nickname
        self.avatarURL = avatarURL
        self.isVIPHint = isVIPHint
        self.updatedAt = updatedAt
    }
}

/// Manages official platform account bindings (WY / TX / KG / KW / MG / QS).
/// Metadata persists in UserDefaults; raw session cookies are stored strictly in `SecretStore` (Keychain).
@Observable
@MainActor
public final class PlatformAccountStore {
    public static let supportedPlatforms: [PlatformCode] = [.wy, .tx, .kg, .kw, .mg, .qs]
    private static let sessionsKey = "com.hjz101.music.platformAccountSessions"
    private static let preferOfficialPlaybackKey = "com.hjz101.music.preferOfficialAccountPlayback"

    public private(set) var sessionsByCode: [String: PlatformAccountSession] = [:]
    public var preferOfficialAccountPlayback: Bool {
        didSet {
            defaults.set(preferOfficialAccountPlayback, forKey: Self.preferOfficialPlaybackKey)
        }
    }

    private let secretStore: any SecretStore
    private let vault: PlatformCookieVault
    private let defaults: UserDefaults

    public init(
        secretStore: any SecretStore,
        vault: PlatformCookieVault = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.secretStore = secretStore
        self.vault = vault
        self.defaults = defaults
        if defaults.object(forKey: Self.preferOfficialPlaybackKey) != nil {
            self.preferOfficialAccountPlayback = defaults.bool(forKey: Self.preferOfficialPlaybackKey)
        } else {
            self.preferOfficialAccountPlayback = true
        }
        loadSessionsAndHydrateVault()
    }

    public func session(for platform: PlatformCode) -> PlatformAccountSession? {
        sessionsByCode[platform.code]
    }

    public var loggedInPlatforms: [PlatformCode] {
        Self.supportedPlatforms.filter { sessionsByCode[$0.code] != nil }
    }

    public func saveAccount(session: PlatformAccountSession, cookieHeader: String) throws {
        let cleaned = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        try secretStore.set(cleaned, forKey: Self.cookieSecretKey(for: session.platform))
        vault.setCookie(cleaned, for: session.platform)
        sessionsByCode[session.platform.code] = session
        persistSessions()
    }

    public func logout(platform: PlatformCode) {
        try? secretStore.delete(forKey: Self.cookieSecretKey(for: platform))
        vault.setCookie(nil, for: platform)
        sessionsByCode.removeValue(forKey: platform.code)
        persistSessions()
    }

    public func cookieHeader(for platform: PlatformCode) -> String? {
        vault.cookieHeader(for: platform)
    }

    public static func cookieSecretKey(for platform: PlatformCode) -> String {
        "platform_account_cookie::\(platform.code)"
    }

    private func loadSessionsAndHydrateVault() {
        if let data = defaults.data(forKey: Self.sessionsKey),
           let decoded = try? JSONDecoder().decode([String: PlatformAccountSession].self, from: data) {
            var valid: [String: PlatformAccountSession] = [:]
            for (code, session) in decoded {
                if let cookie = try? secretStore.get(forKey: Self.cookieSecretKey(for: session.platform)),
                   !cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    vault.setCookie(cookie, for: session.platform)
                    valid[code] = session
                }
            }
            sessionsByCode = valid
        }
    }

    private func persistSessions() {
        if let data = try? JSONEncoder().encode(sessionsByCode) {
            defaults.set(data, forKey: Self.sessionsKey)
        }
    }
}
