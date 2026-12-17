import Foundation

/// Persists per-audio-output-device EQ profiles (keyed by AVAudioSession portName, e.g. "AirPods Pro", "CarPlay")
/// so switching headphones/speakers can automatically restore the matching EQ curve.
public final class DeviceEQProfileStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let profilesKey: String
    private let autoSwitchKey: String
    private let lock = NSLock()
    private var cachedProfiles: [String: EqualizerSettings]
    private var cachedAutoSwitch: Bool

    public init(
        defaults: UserDefaults = .standard,
        profilesKey: String = "com.hjz101.music.deviceEQProfiles",
        autoSwitchKey: String = "com.hjz101.music.deviceEQAutoSwitchEnabled"
    ) {
        self.defaults = defaults
        self.profilesKey = profilesKey
        self.autoSwitchKey = autoSwitchKey
        if let data = defaults.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([String: EqualizerSettings].self, from: data) {
            self.cachedProfiles = decoded
        } else {
            self.cachedProfiles = [:]
        }
        if defaults.object(forKey: autoSwitchKey) != nil {
            self.cachedAutoSwitch = defaults.bool(forKey: autoSwitchKey)
        } else {
            self.cachedAutoSwitch = true
        }
    }

    public var isAutoSwitchEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return cachedAutoSwitch
        }
        set {
            lock.lock()
            cachedAutoSwitch = newValue
            lock.unlock()
            defaults.set(newValue, forKey: autoSwitchKey)
        }
    }

    public var allProfiles: [String: EqualizerSettings] {
        lock.lock()
        defer { lock.unlock() }
        return cachedProfiles
    }

    public var savedDeviceNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return cachedProfiles.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func profile(forDevice deviceName: String) -> EqualizerSettings? {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cachedProfiles[key]
    }

    public func saveProfile(_ settings: EqualizerSettings, forDevice deviceName: String) {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return }
        lock.lock()
        cachedProfiles[key] = settings
        let snapshot = cachedProfiles
        lock.unlock()
        persist(snapshot)
    }

    public func removeProfile(forDevice deviceName: String) {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return }
        lock.lock()
        let removed = cachedProfiles.removeValue(forKey: key) != nil
        let snapshot = cachedProfiles
        lock.unlock()
        if removed {
            persist(snapshot)
        }
    }

    public static func normalizeDeviceName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func persist(_ snapshot: [String: EqualizerSettings]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: profilesKey)
        }
    }
}
