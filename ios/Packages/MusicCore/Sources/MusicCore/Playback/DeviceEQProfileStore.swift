@preconcurrency import AVFoundation
import Foundation

/// Describes an active audio output route by its hardware UID (`AVAudioSessionPortDescription.uid`),
/// human-readable `portName`, and `portType`.
public struct AudioRouteDescriptor: Codable, Equatable, Hashable, Sendable {
    public let uid: String
    public let portName: String
    public let portType: String

    public init(uid: String = "", portName: String, portType: String = "Unknown") {
        self.uid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        self.portName = portName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.portType = portType.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var canonicalKey: String {
        if !uid.isEmpty { return "uid::\(uid)" }
        return "name::\(portName.lowercased())"
    }

    public var displayTitle: String {
        portName.isEmpty ? "本机扬声器" : portName
    }

    /// Reads the currently active `AVAudioSession` output route on iOS (falls back to speaker on macOS/empty).
    public static func currentActiveRoute() -> AudioRouteDescriptor {
        #if os(iOS)
        if let output = AVAudioSession.sharedInstance().currentRoute.outputs.first {
            let name = output.portName.trimmingCharacters(in: .whitespacesAndNewlines)
            return AudioRouteDescriptor(
                uid: output.uid,
                portName: name.isEmpty ? "本机扬声器" : name,
                portType: output.portType.rawValue
            )
        }
        #endif
        return AudioRouteDescriptor(uid: "built-in-speaker", portName: "本机扬声器", portType: "Speaker")
    }
}

/// Complete per-audio-output-device profile binding AutoEQ preset, preamp, ReplayGain mode/target LUFS,
/// pitch shift, silence trim, and full EqualizerSettings to a specific audio route UID and portName.
public struct DeviceAudioProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var routeUID: String?
    public var portName: String
    public var portType: String
    public var autoEQProfileId: String?
    public var autoEQDisplayName: String?
    public var equalizerSettings: EqualizerSettings
    public var preampDB: Double
    public var replayGainMode: ReplayGainMode
    public var targetLUFS: Double
    public var pitchShift: PitchShiftSettings
    public var silenceTrimEnabled: Bool
    public var updatedAt: Date

    public init(
        id: String? = nil,
        routeUID: String? = nil,
        portName: String,
        portType: String = "Unknown",
        autoEQProfileId: String? = nil,
        autoEQDisplayName: String? = nil,
        equalizerSettings: EqualizerSettings = EqualizerSettings(),
        preampDB: Double? = nil,
        replayGainMode: ReplayGainMode? = nil,
        targetLUFS: Double? = nil,
        pitchShift: PitchShiftSettings? = nil,
        silenceTrimEnabled: Bool? = nil,
        updatedAt: Date = Date()
    ) {
        let cleanUID = routeUID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedUID = (cleanUID?.isEmpty == false) ? cleanUID : nil
        let cleanName = DeviceEQProfileStore.normalizeDeviceName(portName)
        self.routeUID = normalizedUID
        self.portName = cleanName.isEmpty ? "本机扬声器" : cleanName
        self.portType = portType.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = id ?? (normalizedUID.map { "uid::\($0)" } ?? "name::\(self.portName.lowercased())")
        self.autoEQProfileId = autoEQProfileId
        self.autoEQDisplayName = autoEQDisplayName
        self.equalizerSettings = equalizerSettings
        self.preampDB = EqualizerSettings.normalizedPreamp(preampDB ?? equalizerSettings.preampGainDB)
        let resolvedRGMode = replayGainMode ?? (equalizerSettings.replayGainEnabled ? equalizerSettings.replayGainMode : .off)
        self.replayGainMode = resolvedRGMode
        self.targetLUFS = LoudnessSettings.normalizedTargetLUFS(targetLUFS ?? equalizerSettings.targetLUFS)
        self.pitchShift = pitchShift ?? equalizerSettings.pitchShift
        self.silenceTrimEnabled = silenceTrimEnabled ?? equalizerSettings.silenceSkipEnabled
        self.updatedAt = updatedAt
    }

    /// Produces a unified `EqualizerSettings` applying this device profile's preamp, ReplayGain, pitch, and silence trim overrides.
    public func resolvedEqualizerSettings() -> EqualizerSettings {
        var next = equalizerSettings
        next.preampGainDB = EqualizerSettings.normalizedPreamp(preampDB)
        next.replayGainMode = replayGainMode
        next.replayGainEnabled = (replayGainMode != .off)
        next.targetLUFS = LoudnessSettings.normalizedTargetLUFS(targetLUFS)
        next.pitchShift = pitchShift
        next.silenceSkipEnabled = silenceTrimEnabled
        if next.replayGainEnabled || abs(next.preampGainDB) >= 0.05 || next.hasNonFlatBands || next.silenceSkipEnabled {
            next.isEnabled = true
        }
        return next
    }
}

/// Persists per-audio-output-device EQ & full DSP audio profiles (keyed by AVAudioSession route UID & portName,
/// e.g. "AirPods Pro", "CarPlay") so switching headphones/speakers restores AutoEQ, preamp, ReplayGain, and pitch/DSP.
public final class DeviceEQProfileStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let profilesKey: String
    private let richProfilesKey: String
    private let autoSwitchKey: String
    private let lock = NSLock()
    private var cachedProfiles: [String: EqualizerSettings]
    private var cachedAudioProfiles: [String: DeviceAudioProfile]
    private var cachedAutoSwitch: Bool

    public init(
        defaults: UserDefaults = .standard,
        profilesKey: String = "com.hjz101.music.deviceEQProfiles",
        richProfilesKey: String = "com.hjz101.music.deviceAudioProfiles.v2",
        autoSwitchKey: String = "com.hjz101.music.deviceEQAutoSwitchEnabled"
    ) {
        self.defaults = defaults
        self.profilesKey = profilesKey
        self.richProfilesKey = richProfilesKey
        self.autoSwitchKey = autoSwitchKey
        if let data = defaults.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([String: EqualizerSettings].self, from: data) {
            self.cachedProfiles = decoded
        } else {
            self.cachedProfiles = [:]
        }
        if let richData = defaults.data(forKey: richProfilesKey),
           let decodedRich = try? JSONDecoder().decode([String: DeviceAudioProfile].self, from: richData) {
            self.cachedAudioProfiles = decodedRich
        } else {
            self.cachedAudioProfiles = [:]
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

    // MARK: - Legacy EqualizerSettings API (100% Backward Compatible)

    public var allProfiles: [String: EqualizerSettings] {
        lock.lock()
        defer { lock.unlock() }
        return cachedProfiles
    }

    public var savedDeviceNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        var names = Set(cachedProfiles.keys)
        for profile in cachedAudioProfiles.values {
            names.insert(profile.portName)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func profile(forDevice deviceName: String) -> EqualizerSettings? {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let direct = cachedProfiles[key] {
            return direct
        }
        if let matchedRich = cachedAudioProfiles.values.first(where: {
            $0.portName.caseInsensitiveCompare(key) == .orderedSame
        }) {
            return matchedRich.resolvedEqualizerSettings()
        }
        return nil
    }

    public func saveProfile(_ settings: EqualizerSettings, forDevice deviceName: String) {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return }
        lock.lock()
        cachedProfiles[key] = settings
        if var existing = cachedAudioProfiles.values.first(where: { $0.portName.caseInsensitiveCompare(key) == .orderedSame }) {
            existing.equalizerSettings = settings
            existing.preampDB = settings.preampGainDB
            existing.replayGainMode = settings.replayGainEnabled ? settings.replayGainMode : .off
            existing.targetLUFS = settings.targetLUFS
            existing.pitchShift = settings.pitchShift
            existing.silenceTrimEnabled = settings.silenceSkipEnabled
            existing.updatedAt = Date()
            cachedAudioProfiles[existing.id] = existing
        }
        let legacySnapshot = cachedProfiles
        let richSnapshot = cachedAudioProfiles
        lock.unlock()
        persistLegacy(legacySnapshot)
        persistRich(richSnapshot)
    }

    public func removeProfile(forDevice deviceName: String) {
        let key = Self.normalizeDeviceName(deviceName)
        guard !key.isEmpty else { return }
        lock.lock()
        let removedLegacy = cachedProfiles.removeValue(forKey: key) != nil
        let matchingRichIDs = cachedAudioProfiles.values
            .filter { $0.portName.caseInsensitiveCompare(key) == .orderedSame }
            .map(\.id)
        for id in matchingRichIDs {
            cachedAudioProfiles.removeValue(forKey: id)
        }
        let legacySnapshot = cachedProfiles
        let richSnapshot = cachedAudioProfiles
        lock.unlock()
        if removedLegacy {
            persistLegacy(legacySnapshot)
        }
        if !matchingRichIDs.isEmpty {
            persistRich(richSnapshot)
        }
    }

    // MARK: - Rich Per-Device Audio Profile API (UID + portName matching)

    /// Returns all saved rich device profiles (automatically lifting any legacy-only entries for display).
    public var allAudioProfiles: [DeviceAudioProfile] {
        lock.lock()
        defer { lock.unlock() }
        var result = Array(cachedAudioProfiles.values)
        let richPortNames = Set(result.map { $0.portName.lowercased() })
        for (name, eq) in cachedProfiles where !richPortNames.contains(name.lowercased()) {
            result.append(DeviceAudioProfile(portName: name, equalizerSettings: eq))
        }
        return result.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.portName.localizedStandardCompare(rhs.portName) == .orderedAscending
        }
    }

    /// Matches a saved device profile by exact route UID first, then case-insensitive `portName`, then legacy EQ store.
    public func audioProfile(for route: AudioRouteDescriptor) -> DeviceAudioProfile? {
        audioProfile(forUID: route.uid.isEmpty ? nil : route.uid, portName: route.portName)
    }

    public func audioProfile(forUID uid: String?, portName: String) -> DeviceAudioProfile? {
        let cleanUID = uid?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanName = Self.normalizeDeviceName(portName)
        lock.lock()
        defer { lock.unlock() }

        // 1. Exact hardware UID match (distinguishes two devices with identical or renamed Bluetooth names).
        if !cleanUID.isEmpty {
            if let direct = cachedAudioProfiles["uid::\(cleanUID)"] {
                return direct
            }
            if let uidMatch = cachedAudioProfiles.values.first(where: { $0.routeUID == cleanUID }) {
                return uidMatch
            }
        }

        // 2. Exact case-insensitive portName match in rich profiles.
        if !cleanName.isEmpty {
            if let directByName = cachedAudioProfiles["name::\(cleanName.lowercased())"] {
                return directByName
            }
            if let nameMatch = cachedAudioProfiles.values.first(where: {
                $0.portName.caseInsensitiveCompare(cleanName) == .orderedSame
            }) {
                return nameMatch
            }
            // 3. Fallback to legacy EqualizerSettings entry.
            if let legacy = cachedProfiles[cleanName] {
                return DeviceAudioProfile(
                    routeUID: cleanUID.isEmpty ? nil : cleanUID,
                    portName: cleanName,
                    equalizerSettings: legacy
                )
            }
        }
        return nil
    }

    public func saveAudioProfile(_ profile: DeviceAudioProfile) {
        var updated = profile
        updated.updatedAt = Date()
        let key = updated.id
        let nameKey = Self.normalizeDeviceName(updated.portName)
        lock.lock()
        cachedAudioProfiles[key] = updated
        if !nameKey.isEmpty {
            cachedProfiles[nameKey] = updated.resolvedEqualizerSettings()
        }
        let legacySnapshot = cachedProfiles
        let richSnapshot = cachedAudioProfiles
        lock.unlock()
        persistRich(richSnapshot)
        persistLegacy(legacySnapshot)
    }

    public func removeAudioProfile(id: String) {
        lock.lock()
        let removed = cachedAudioProfiles.removeValue(forKey: id)
        var legacyRemoved = false
        if let removed {
            let stillHasSameName = cachedAudioProfiles.values.contains {
                $0.portName.caseInsensitiveCompare(removed.portName) == .orderedSame
            }
            if !stillHasSameName {
                legacyRemoved = cachedProfiles.removeValue(forKey: removed.portName) != nil
            }
        }
        let legacySnapshot = cachedProfiles
        let richSnapshot = cachedAudioProfiles
        lock.unlock()
        if removed != nil {
            persistRich(richSnapshot)
        }
        if legacyRemoved {
            persistLegacy(legacySnapshot)
        }
    }

    public func captureCurrentProfile(
        for route: AudioRouteDescriptor,
        equalizerSettings: EqualizerSettings,
        autoEQ: AutoEQProfile? = nil,
        preampDB: Double? = nil,
        replayGainMode: ReplayGainMode? = nil,
        targetLUFS: Double? = nil,
        pitchShift: PitchShiftSettings? = nil,
        silenceTrimEnabled: Bool? = nil
    ) -> DeviceAudioProfile {
        let baseEQ = autoEQ?.apply(to: equalizerSettings) ?? equalizerSettings
        let resolvedPreamp = preampDB ?? autoEQ?.preampDB ?? baseEQ.preampGainDB
        let profile = DeviceAudioProfile(
            routeUID: route.uid.isEmpty ? nil : route.uid,
            portName: route.displayTitle,
            portType: route.portType,
            autoEQProfileId: autoEQ?.id,
            autoEQDisplayName: autoEQ?.displayName,
            equalizerSettings: baseEQ,
            preampDB: resolvedPreamp,
            replayGainMode: replayGainMode ?? (baseEQ.replayGainEnabled ? baseEQ.replayGainMode : .off),
            targetLUFS: targetLUFS ?? baseEQ.targetLUFS,
            pitchShift: pitchShift ?? baseEQ.pitchShift,
            silenceTrimEnabled: silenceTrimEnabled ?? baseEQ.silenceSkipEnabled
        )
        saveAudioProfile(profile)
        return profile
    }

    public static func normalizeDeviceName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func persistLegacy(_ snapshot: [String: EqualizerSettings]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: profilesKey)
        }
    }

    private func persistRich(_ snapshot: [String: DeviceAudioProfile]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: richProfilesKey)
        }
    }
}
