import Foundation
import Observation

public struct TrackCurationBackup: Codable, Equatable, Sendable {
    public let tagsByTrackKey: [String: [String]]
    public let ratingsByTrackKey: [String: Int]
    public let skippedTrackKeys: [String]
    public let skippedArtists: [String]

    public init(
        tagsByTrackKey: [String: [String]] = [:],
        ratingsByTrackKey: [String: Int] = [:],
        skippedTrackKeys: [String] = [],
        skippedArtists: [String] = []
    ) {
        self.tagsByTrackKey = tagsByTrackKey
        self.ratingsByTrackKey = ratingsByTrackKey
        self.skippedTrackKeys = skippedTrackKeys
        self.skippedArtists = skippedArtists
    }

    public var isEmpty: Bool {
        tagsByTrackKey.isEmpty
            && ratingsByTrackKey.isEmpty
            && skippedTrackKeys.isEmpty
            && skippedArtists.isEmpty
    }
}

public struct TrackTagSummary: Identifiable, Equatable, Sendable {
    public var id: String { name.lowercased() }
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct TrackCurationMergeResult: Equatable, Sendable {
    public let taggedTracksAdded: Int
    public let ratingsAdded: Int
    public let skippedEntriesAdded: Int

    public init(taggedTracksAdded: Int, ratingsAdded: Int, skippedEntriesAdded: Int) {
        self.taggedTracksAdded = taggedTracksAdded
        self.ratingsAdded = ratingsAdded
        self.skippedEntriesAdded = skippedEntriesAdded
    }
}

@Observable
@MainActor
public final class TrackCurationStore {
    public static let maxTagsPerTrack = 20
    public static let maxTagLength = 32

    public private(set) var tagsByTrackKey: [String: [String]] = [:]
    public private(set) var ratingsByTrackKey: [String: Int] = [:]
    public private(set) var skippedTrackKeys: Set<String> = []
    public private(set) var skippedArtists: [String] = []
    public private(set) var revision: UInt64 = 0

    public var onBlacklistChanged: (@MainActor () -> Void)?

    private let directory: URL
    private let fileURL: URL
    private var skippedArtistKeys: Set<String> = []

    public init(directory: URL) {
        self.directory = directory
        self.fileURL = directory.appendingPathComponent("curation.json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            restore(try JSONDecoder().decode(TrackCurationBackup.self, from: Data(contentsOf: fileURL)))
            saved = exportBackup()
        } catch {
            unreadable = true
            lastWriteError = "无法读取标签与评分，已保留原文件。请先恢复备份后重新打开。"
        }
    }

    public static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    public static func normalizeTag(_ raw: String) -> String? {
        let collapsed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= maxTagLength {
            return collapsed
        }
        return String(collapsed.prefix(maxTagLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizeArtistKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
    }

    public static func splitArtistTokens(_ artist: String) -> [String] {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let normalized = trimmed
            .replacingOccurrences(of: "(?i)\\s+(?:feat\\.?|ft\\.?|featuring)\\s+", with: "|", options: .regularExpression)
            .replacingOccurrences(of: "[/、,，&＆;×]", with: "|", options: .regularExpression)
        let parts = normalized
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        var result: [String] = []
        for token in [trimmed] + parts {
            let key = normalizeArtistKey(token)
            if !key.isEmpty && seen.insert(key).inserted {
                result.append(token)
            }
        }
        return result
    }

    // MARK: - Tags

    public func tags(for track: Track) -> [String] {
        tagsByTrackKey[Self.trackKey(track)] ?? []
    }

    public var allTagSummaries: [TrackTagSummary] {
        var counts: [String: (display: String, count: Int)] = [:]
        for tagList in tagsByTrackKey.values {
            var seenInTrack = Set<String>()
            for tag in tagList {
                let lower = tag.lowercased()
                guard seenInTrack.insert(lower).inserted else { continue }
                if let existing = counts[lower] {
                    counts[lower] = (existing.display, existing.count + 1)
                } else {
                    counts[lower] = (tag, 1)
                }
            }
        }
        return counts.values
            .map { TrackTagSummary(name: $0.display, count: $0.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    @discardableResult
    public func addTag(_ rawTag: String, to track: Track) -> Bool {
        guard let clean = Self.normalizeTag(rawTag) else { return false }
        let key = Self.trackKey(track)
        var list = tagsByTrackKey[key] ?? []
        guard !list.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else {
            return false
        }
        guard list.count < Self.maxTagsPerTrack else { return false }
        list.append(clean)
        tagsByTrackKey[key] = list
        return commitMutation()
    }

    @discardableResult
    public func removeTag(_ rawTag: String, from track: Track) -> Bool {
        guard let clean = Self.normalizeTag(rawTag) else { return false }
        let key = Self.trackKey(track)
        guard var list = tagsByTrackKey[key] else { return false }
        let before = list.count
        list.removeAll { $0.caseInsensitiveCompare(clean) == .orderedSame }
        guard list.count != before else { return false }
        if list.isEmpty {
            tagsByTrackKey.removeValue(forKey: key)
        } else {
            tagsByTrackKey[key] = list
        }
        return commitMutation()
    }

    public func setTags(_ rawTags: [String], for track: Track) {
        let cleaned = sanitizeTagList(rawTags)
        let key = Self.trackKey(track)
        if cleaned.isEmpty {
            guard tagsByTrackKey.removeValue(forKey: key) != nil else { return }
        } else {
            guard tagsByTrackKey[key] != cleaned else { return }
            tagsByTrackKey[key] = cleaned
        }
        commitMutation()
    }

    @discardableResult
    public func renameTag(from oldTag: String, to newTag: String) -> Int {
        guard let cleanOld = Self.normalizeTag(oldTag),
              let cleanNew = Self.normalizeTag(newTag),
              cleanOld != cleanNew else {
            return 0
        }
        var updatedCount = 0
        for (key, list) in tagsByTrackKey {
            guard list.contains(where: { $0.caseInsensitiveCompare(cleanOld) == .orderedSame }) else {
                continue
            }
            let replaced = sanitizeTagList(list.map { item in
                item.caseInsensitiveCompare(cleanOld) == .orderedSame ? cleanNew : item
            })
            if replaced != list {
                tagsByTrackKey[key] = replaced
                updatedCount += 1
            }
        }
        if updatedCount > 0, !commitMutation() { return 0 }
        return updatedCount
    }

    @discardableResult
    public func deleteTag(_ rawTag: String) -> Int {
        guard let clean = Self.normalizeTag(rawTag) else { return 0 }
        var removedCount = 0
        for (key, var list) in tagsByTrackKey {
            let before = list.count
            list.removeAll { $0.caseInsensitiveCompare(clean) == .orderedSame }
            if list.count != before {
                removedCount += 1
                if list.isEmpty {
                    tagsByTrackKey.removeValue(forKey: key)
                } else {
                    tagsByTrackKey[key] = list
                }
            }
        }
        if removedCount > 0, !commitMutation() { return 0 }
        return removedCount
    }

    /// Returns deduplicated tracks from `pool` that possess ALL of `requiredTags` (intersection / AND).
    public func tracksMatchingAllTags(_ requiredTags: [String], in pool: [Track]) -> [Track] {
        let requiredKeys = Set(requiredTags.compactMap(Self.normalizeTag).map { $0.lowercased() })
        guard !requiredKeys.isEmpty else { return [] }
        var seenTrackKeys = Set<String>()
        var result: [Track] = []
        for track in pool {
            let key = Self.trackKey(track)
            guard seenTrackKeys.insert(key).inserted else { continue }
            let trackTagKeys = Set((tagsByTrackKey[key] ?? []).map { $0.lowercased() })
            if requiredKeys.isSubset(of: trackTagKeys) {
                result.append(track)
            }
        }
        return result
    }

    // MARK: - Ratings (1...5 stars; 0 = unrated)

    public func rating(for track: Track) -> Int {
        ratingsByTrackKey[Self.trackKey(track)] ?? 0
    }

    public func setRating(_ stars: Int, for track: Track) {
        let clamped = max(0, min(5, stars))
        let key = Self.trackKey(track)
        if clamped == 0 {
            guard ratingsByTrackKey.removeValue(forKey: key) != nil else { return }
        } else {
            guard ratingsByTrackKey[key] != clamped else { return }
            ratingsByTrackKey[key] = clamped
        }
        commitMutation()
    }

    public func tracks(withMinRating minRating: Int, in pool: [Track]) -> [Track] {
        let threshold = max(1, min(5, minRating))
        var seen = Set<String>()
        return pool.filter { track in
            let key = Self.trackKey(track)
            guard seen.insert(key).inserted else { return false }
            return (ratingsByTrackKey[key] ?? 0) >= threshold
        }
    }

    // MARK: - Shuffle Skip Blacklist

    public func isTrackSkippedInShuffle(_ track: Track) -> Bool {
        skippedTrackKeys.contains(Self.trackKey(track))
    }

    public func isArtistSkippedInShuffle(_ artist: String) -> Bool {
        let key = Self.normalizeArtistKey(artist)
        guard !key.isEmpty else { return false }
        return skippedArtistKeys.contains(key)
    }

    public func isExcludedFromShuffle(_ track: Track) -> Bool {
        if skippedTrackKeys.contains(Self.trackKey(track)) {
            return true
        }
        guard !skippedArtistKeys.isEmpty else { return false }
        for token in Self.splitArtistTokens(track.artist) {
            if skippedArtistKeys.contains(Self.normalizeArtistKey(token)) {
                return true
            }
        }
        return false
    }

    public func setTrackSkippedInShuffle(_ skipped: Bool, for track: Track) {
        let key = Self.trackKey(track)
        let changed: Bool
        if skipped {
            changed = skippedTrackKeys.insert(key).inserted
        } else {
            changed = skippedTrackKeys.remove(key) != nil
        }
        guard changed else { return }
        commitMutation(blacklistChanged: true)
    }

    public func setArtistSkippedInShuffle(_ skipped: Bool, artist: String) {
        let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.normalizeArtistKey(trimmed)
        guard !key.isEmpty else { return }
        if skipped {
            guard skippedArtistKeys.insert(key).inserted else { return }
            skippedArtists.append(trimmed)
            skippedArtists.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        } else {
            guard skippedArtistKeys.remove(key) != nil else { return }
            skippedArtists.removeAll { Self.normalizeArtistKey($0) == key }
        }
        commitMutation(blacklistChanged: true)
    }

    public func removeSkippedTrackKey(_ key: String) {
        guard skippedTrackKeys.remove(key) != nil else { return }
        commitMutation(blacklistChanged: true)
    }

    // MARK: - Migration (M12.3 source switch)

    public func migrateTrack(from oldTrack: Track, to newTrack: Track) {
        let oldKey = Self.trackKey(oldTrack)
        let newKey = Self.trackKey(newTrack)
        guard oldKey != newKey else { return }

        var changed = false
        var blacklistChanged = false

        if let oldTags = tagsByTrackKey.removeValue(forKey: oldKey), !oldTags.isEmpty {
            let merged = sanitizeTagList((tagsByTrackKey[newKey] ?? []) + oldTags)
            if !merged.isEmpty {
                tagsByTrackKey[newKey] = merged
            }
            changed = true
        }
        if let oldRating = ratingsByTrackKey.removeValue(forKey: oldKey) {
            let currentNew = ratingsByTrackKey[newKey] ?? 0
            ratingsByTrackKey[newKey] = max(currentNew, oldRating)
            changed = true
        }
        if skippedTrackKeys.remove(oldKey) != nil {
            skippedTrackKeys.insert(newKey)
            changed = true
            blacklistChanged = true
        }

        if changed {
            commitMutation(blacklistChanged: blacklistChanged)
        }
    }

    // MARK: - Backup / Restore (Zero Secrets)

    public func exportBackup() -> TrackCurationBackup {
        TrackCurationBackup(
            tagsByTrackKey: tagsByTrackKey,
            ratingsByTrackKey: ratingsByTrackKey,
            skippedTrackKeys: skippedTrackKeys.sorted(),
            skippedArtists: skippedArtists
        )
    }

    @discardableResult
    public func mergeBackup(_ backup: TrackCurationBackup, sourceIds: [String: String] = [:]) -> TrackCurationMergeResult {
        func restoredKey(_ raw: String) -> String {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = key.range(of: "::"),
                  let destination = sourceIds[String(key[..<separator.lowerBound])] else { return key }
            return destination + key[separator.lowerBound...]
        }

        var taggedAdded = 0
        var ratingsAdded = 0
        var skippedAdded = 0
        var changed = false
        var blacklistChanged = false

        for (key, rawTags) in backup.tagsByTrackKey {
            let cleanKey = restoredKey(key)
            guard cleanKey.contains("::") else { continue }
            let cleanIncoming = sanitizeTagList(rawTags)
            guard !cleanIncoming.isEmpty else { continue }
            let existing = tagsByTrackKey[cleanKey] ?? []
            let merged = sanitizeTagList(existing + cleanIncoming)
            if merged != existing {
                tagsByTrackKey[cleanKey] = merged
                if existing.isEmpty { taggedAdded += 1 }
                changed = true
            }
        }

        for (key, rawRating) in backup.ratingsByTrackKey {
            let cleanKey = restoredKey(key)
            guard cleanKey.contains("::"), (1...5).contains(rawRating) else { continue }
            if ratingsByTrackKey[cleanKey] == nil {
                ratingsByTrackKey[cleanKey] = rawRating
                ratingsAdded += 1
                changed = true
            }
        }

        for key in backup.skippedTrackKeys {
            let cleanKey = restoredKey(key)
            guard cleanKey.contains("::") else { continue }
            if skippedTrackKeys.insert(cleanKey).inserted {
                skippedAdded += 1
                changed = true
                blacklistChanged = true
            }
        }

        for artist in backup.skippedArtists {
            let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = Self.normalizeArtistKey(trimmed)
            guard !norm.isEmpty else { continue }
            if skippedArtistKeys.insert(norm).inserted {
                skippedArtists.append(trimmed)
                skippedAdded += 1
                changed = true
                blacklistChanged = true
            }
        }

        if blacklistChanged {
            skippedArtists.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        if changed, !commitMutation(blacklistChanged: blacklistChanged) {
            return TrackCurationMergeResult(taggedTracksAdded: 0, ratingsAdded: 0, skippedEntriesAdded: 0)
        }
        return TrackCurationMergeResult(
            taggedTracksAdded: taggedAdded,
            ratingsAdded: ratingsAdded,
            skippedEntriesAdded: skippedAdded
        )
    }

    // MARK: - Private

    private func sanitizeTagList(_ rawTags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawTags {
            guard let clean = Self.normalizeTag(raw) else { continue }
            let lower = clean.lowercased()
            guard seen.insert(lower).inserted else { continue }
            result.append(clean)
            if result.count >= Self.maxTagsPerTrack { break }
        }
        return result
    }

    public private(set) var lastWriteError: String?
    private var unreadable = false
    private var saved = TrackCurationBackup()

    @discardableResult
    private func commitMutation(blacklistChanged: Bool = false) -> Bool {
        if !unreadable {
            do {
                let next = exportBackup()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try encoder.encode(next).write(to: fileURL, options: .atomic)
                saved = next
                lastWriteError = nil
                revision &+= 1
                if blacklistChanged { onBlacklistChanged?() }
                return true
            } catch {
                lastWriteError = "标签与评分未保存：\(error.localizedDescription)"
            }
        }
        restore(saved)
        return false
    }

    private func restore(_ backup: TrackCurationBackup) {
        var cleanedTags: [String: [String]] = [:]
        for (key, list) in backup.tagsByTrackKey {
            let sanitized = sanitizeTagList(list)
            if !sanitized.isEmpty {
                cleanedTags[key] = sanitized
            }
        }
        tagsByTrackKey = cleanedTags

        var cleanedRatings: [String: Int] = [:]
        for (key, value) in backup.ratingsByTrackKey where (1...5).contains(value) {
            cleanedRatings[key] = value
        }
        ratingsByTrackKey = cleanedRatings

        skippedTrackKeys = Set(backup.skippedTrackKeys.filter { $0.contains("::") })

        var artists: [String] = []
        var artistKeys = Set<String>()
        for raw in backup.skippedArtists {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = Self.normalizeArtistKey(trimmed)
            if !norm.isEmpty && artistKeys.insert(norm).inserted {
                artists.append(trimmed)
            }
        }
        skippedArtists = artists.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        skippedArtistKeys = artistKeys
    }
}
