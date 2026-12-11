import Foundation
import Observation

public struct LongAudioTrackRecord: Codable, Equatable, Sendable {
    public var positionSeconds: TimeInterval
    public var customPlaybackRate: Float?
    public var isManuallyEnabled: Bool
    public var updatedAt: Date

    public init(
        positionSeconds: TimeInterval = 0,
        customPlaybackRate: Float? = nil,
        isManuallyEnabled: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.positionSeconds = max(0, positionSeconds.isFinite ? positionSeconds : 0)
        if let r = customPlaybackRate, r.isFinite {
            self.customPlaybackRate = min(2.0, max(0.5, r))
        } else {
            self.customPlaybackRate = nil
        }
        self.isManuallyEnabled = isManuallyEnabled
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        positionSeconds < 1 && customPlaybackRate == nil && !isManuallyEnabled
    }
}

/// Persists resume bookmarks and per-track playback rates for long-form audio (podcasts, audiobooks, live sets).
@Observable
@MainActor
public final class LongAudioBookmarkStore {
    public static let defaultAutoThresholdSeconds: TimeInterval = 900 // 15 minutes
    private static let thresholdDefaultsKey = "com.hjz101.music.longAudioThresholdSeconds"

    public var autoThresholdSeconds: TimeInterval {
        didSet {
            let clamped = max(180, min(3600, autoThresholdSeconds.isFinite ? autoThresholdSeconds : Self.defaultAutoThresholdSeconds))
            if autoThresholdSeconds != clamped {
                autoThresholdSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Self.thresholdDefaultsKey)
        }
    }

    public private(set) var recordsByKey: [String: LongAudioTrackRecord] = [:]
    public private(set) var revision: UInt64 = 0

    private let directory: URL
    private let fileURL: URL
    private let defaults: UserDefaults
    private var lastPersistAt: Date = .distantPast

    public init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.fileURL = directory.appendingPathComponent("bookmarks.json")
        self.defaults = defaults
        let savedThreshold = defaults.double(forKey: Self.thresholdDefaultsKey)
        if savedThreshold >= 180 {
            self.autoThresholdSeconds = min(3600, savedThreshold)
        } else {
            self.autoThresholdSeconds = Self.defaultAutoThresholdSeconds
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadFromDisk()
    }

    public static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    public func isLongAudio(_ track: Track, knownDuration: TimeInterval? = nil) -> Bool {
        let key = Self.trackKey(track)
        if recordsByKey[key]?.isManuallyEnabled == true {
            return true
        }
        let duration = max(knownDuration ?? 0, track.duration ?? 0)
        return duration >= autoThresholdSeconds
    }

    public func isManuallyEnabled(for track: Track) -> Bool {
        recordsByKey[Self.trackKey(track)]?.isManuallyEnabled ?? false
    }

    public func setManualLongAudio(_ enabled: Bool, for track: Track) {
        let key = Self.trackKey(track)
        var rec = recordsByKey[key] ?? LongAudioTrackRecord()
        guard rec.isManuallyEnabled != enabled else { return }
        rec.isManuallyEnabled = enabled
        if !enabled {
            rec.positionSeconds = 0
        }
        rec.updatedAt = Date()
        saveRecord(rec, forKey: key)
    }

    public func savedResumePosition(for track: Track, knownDuration: TimeInterval? = nil) -> TimeInterval? {
        guard isLongAudio(track, knownDuration: knownDuration) else { return nil }
        guard let pos = recordsByKey[Self.trackKey(track)]?.positionSeconds, pos >= 5.0 else {
            return nil
        }
        let duration = max(knownDuration ?? 0, track.duration ?? 0)
        if duration > 30 && pos >= max(duration - 15, duration * 0.97) {
            return nil
        }
        return pos
    }

    public func recordProgress(_ positionSeconds: TimeInterval, duration: TimeInterval, for track: Track, forceFlush: Bool = false) {
        guard positionSeconds.isFinite, duration.isFinite, duration > 0 else { return }
        guard isLongAudio(track, knownDuration: duration) else { return }

        let key = Self.trackKey(track)
        var rec = recordsByKey[key] ?? LongAudioTrackRecord()
        let nearEnd = positionSeconds >= max(duration - 15, duration * 0.97)
        let nextPos: TimeInterval = (nearEnd || positionSeconds < 5.0) ? 0 : positionSeconds
        guard abs(rec.positionSeconds - nextPos) >= 1.0 || (nextPos == 0 && rec.positionSeconds > 0) else {
            return
        }
        rec.positionSeconds = nextPos
        rec.updatedAt = Date()
        saveRecord(rec, forKey: key, forceFlush: forceFlush || nextPos == 0)
    }

    public func markCompleted(for track: Track) {
        let key = Self.trackKey(track)
        guard var rec = recordsByKey[key], rec.positionSeconds > 0 else { return }
        rec.positionSeconds = 0
        rec.updatedAt = Date()
        saveRecord(rec, forKey: key)
    }

    public func customPlaybackRate(for track: Track) -> Float? {
        recordsByKey[Self.trackKey(track)]?.customPlaybackRate
    }

    public func setCustomPlaybackRate(_ rate: Float?, for track: Track) {
        let key = Self.trackKey(track)
        var rec = recordsByKey[key] ?? LongAudioTrackRecord()
        let clamped: Float?
        if let rate, rate.isFinite {
            clamped = min(2.0, max(0.5, rate))
        } else {
            clamped = nil
        }
        guard rec.customPlaybackRate != clamped else { return }
        rec.customPlaybackRate = clamped
        rec.updatedAt = Date()
        saveRecord(rec, forKey: key)
    }

    public func migrateTrack(from oldTrack: Track, to newTrack: Track) {
        let oldKey = Self.trackKey(oldTrack)
        let newKey = Self.trackKey(newTrack)
        guard oldKey != newKey, let oldRec = recordsByKey.removeValue(forKey: oldKey) else { return }
        if var existing = recordsByKey[newKey] {
            existing.positionSeconds = max(existing.positionSeconds, oldRec.positionSeconds)
            existing.customPlaybackRate = existing.customPlaybackRate ?? oldRec.customPlaybackRate
            existing.isManuallyEnabled = existing.isManuallyEnabled || oldRec.isManuallyEnabled
            existing.updatedAt = Date()
            recordsByKey[newKey] = existing
        } else {
            recordsByKey[newKey] = oldRec
        }
        commitMutation()
    }

    // MARK: - Private

    private func saveRecord(_ rec: LongAudioTrackRecord, forKey key: String, forceFlush: Bool = true) {
        if rec.isEmpty {
            recordsByKey.removeValue(forKey: key)
        } else {
            recordsByKey[key] = rec
        }
        commitMutation(forceFlush: forceFlush)
    }

    private func commitMutation(forceFlush: Bool = true) {
        revision &+= 1
        let now = Date()
        guard forceFlush || now.timeIntervalSince(lastPersistAt) >= 10.0 else { return }
        lastPersistAt = now
        persistToDisk()
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: LongAudioTrackRecord].self, from: data) else {
            return
        }
        recordsByKey = decoded.filter { !$0.value.isEmpty }
    }

    private func persistToDisk() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(recordsByKey) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
