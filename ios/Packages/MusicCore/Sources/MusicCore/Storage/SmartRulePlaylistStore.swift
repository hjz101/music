import Foundation
import Observation

// MARK: - Smart Rule Models

public enum SmartRuleMatchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case all
    case any

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "满足全部条件 (AND)"
        case .any: return "满足任一条件 (OR)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .all: return "AND"
        case .any: return "OR"
        }
    }
}

public enum SmartRuleField: String, Codable, CaseIterable, Identifiable, Sendable {
    case format
    case playCount
    case lastPlayedDaysAgo
    case tag
    case platform
    case artist
    case duration
    case isFavorite

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .format: return "格式 / 无损"
        case .playCount: return "播放次数"
        case .lastPlayedDaysAgo: return "距上次播放 (天)"
        case .tag: return "自定义标签"
        case .platform: return "平台 / 曲源"
        case .artist: return "歌手"
        case .duration: return "时长 (秒)"
        case .isFavorite: return "收藏状态"
        }
    }

    public var defaultOperator: SmartRuleOperator {
        switch self {
        case .format, .platform: return .equals
        case .playCount, .duration: return .greaterThanOrEqual
        case .lastPlayedDaysAgo: return .lessThanOrEqual
        case .tag, .artist: return .contains
        case .isFavorite: return .isTrue
        }
    }

    public var supportedOperators: [SmartRuleOperator] {
        switch self {
        case .format, .platform:
            return [.equals, .notEquals, .contains]
        case .playCount, .lastPlayedDaysAgo, .duration:
            return [.greaterThanOrEqual, .lessThanOrEqual, .equals]
        case .tag, .artist:
            return [.contains, .notContains, .equals, .notEquals]
        case .isFavorite:
            return [.isTrue, .isFalse]
        }
    }

    public var placeholder: String {
        switch self {
        case .format: return "lossless / flac / hires / mp3"
        case .playCount: return "例如 5"
        case .lastPlayedDaysAgo: return "例如 7（填 never 表示未播）"
        case .tag: return "例如 #深夜 或 #通勤"
        case .platform: return "tx / wy / kg / local / webdav"
        case .artist: return "例如 周杰伦"
        case .duration: return "例如 240"
        case .isFavorite: return "true"
        }
    }
}

public enum SmartRuleOperator: String, Codable, CaseIterable, Identifiable, Sendable {
    case equals
    case notEquals
    case contains
    case notContains
    case greaterThanOrEqual
    case lessThanOrEqual
    case isTrue
    case isFalse

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .equals: return "等于"
        case .notEquals: return "不等于"
        case .contains: return "包含"
        case .notContains: return "不包含"
        case .greaterThanOrEqual: return "≥"
        case .lessThanOrEqual: return "≤"
        case .isTrue: return "是"
        case .isFalse: return "否"
        }
    }
}

public struct SmartPlaylistCondition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var field: SmartRuleField
    public var op: SmartRuleOperator
    public var value: String

    public init(
        id: UUID = UUID(),
        field: SmartRuleField,
        op: SmartRuleOperator,
        value: String = ""
    ) {
        self.id = id
        self.field = field
        self.op = op
        self.value = value
    }

    public var summaryText: String {
        switch op {
        case .isTrue:
            return "\(field.displayName)：是"
        case .isFalse:
            return "\(field.displayName)：否"
        default:
            return "\(field.displayName) \(op.displayName) \(value)"
        }
    }
}

public enum SmartPlaylistSortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case playCountDesc
    case recentlyPlayed
    case durationDesc
    case durationAsc
    case titleAsc

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .playCountDesc: return "按播放次数"
        case .recentlyPlayed: return "按最近播放"
        case .durationDesc: return "时长从长到短"
        case .durationAsc: return "时长从短到长"
        case .titleAsc: return "按曲名排序"
        }
    }
}

public struct SmartRulePlaylist: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var icon: String
    public var matchMode: SmartRuleMatchMode
    public var conditions: [SmartPlaylistCondition]
    public var sortOrder: SmartPlaylistSortOrder
    public var limit: Int?
    public var isBuiltIn: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        icon: String = "sparkles.rectangle.stack",
        matchMode: SmartRuleMatchMode = .all,
        conditions: [SmartPlaylistCondition],
        sortOrder: SmartPlaylistSortOrder = .playCountDesc,
        limit: Int? = nil,
        isBuiltIn: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.matchMode = matchMode
        self.conditions = conditions
        self.sortOrder = sortOrder
        self.limit = limit
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SmartRuleEvaluationContext: Sendable {
    public let playCountByTrackKey: [String: Int]
    public let lastPlayedByTrackKey: [String: Date]
    public let favoriteTrackKeys: Set<String>
    public let tagsByTrackKey: [String: [String]]
    public let downloadedQualities: [String: AudioQuality]
    public let now: Date

    public init(
        playCountByTrackKey: [String: Int] = [:],
        lastPlayedByTrackKey: [String: Date] = [:],
        favoriteTrackKeys: Set<String> = [],
        tagsByTrackKey: [String: [String]] = [:],
        downloadedQualities: [String: AudioQuality] = [:],
        now: Date = Date()
    ) {
        self.playCountByTrackKey = playCountByTrackKey
        self.lastPlayedByTrackKey = lastPlayedByTrackKey
        self.favoriteTrackKeys = favoriteTrackKeys
        self.tagsByTrackKey = tagsByTrackKey
        self.downloadedQualities = downloadedQualities
        self.now = now
    }
}

public struct SmartRulePlaylistBackup: Codable, Equatable, Sendable {
    public let tagsByTrackKey: [String: [String]]
    public let rules: [SmartRulePlaylist]

    public init(
        tagsByTrackKey: [String: [String]] = [:],
        rules: [SmartRulePlaylist] = []
    ) {
        self.tagsByTrackKey = tagsByTrackKey
        self.rules = rules
    }

    public var isEmpty: Bool {
        tagsByTrackKey.isEmpty && rules.isEmpty
    }
}

public struct SmartRuleMergeResult: Equatable, Sendable {
    public let taggedTracksAdded: Int
    public let rulesAdded: Int

    public init(taggedTracksAdded: Int, rulesAdded: Int) {
        self.taggedTracksAdded = taggedTracksAdded
        self.rulesAdded = rulesAdded
    }
}

// MARK: - Rule Evaluator

public enum SmartRuleEvaluator {
    private static let losslessTokens: Set<String> = [
        "flac", "alac", "wav", "aiff", "aif", "ape", "dsd", "dsf", "dff",
        "flac24bit", "hires", "hi-res", "lossless", "master", "atmos", "atmos_plus"
    ]

    public static func trackKey(_ track: Track) -> String {
        "\(track.sourceId)::\(track.id)"
    }

    public static func normalizeTag(_ raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        guard !trimmed.isEmpty else { return nil }
        let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        guard !body.isEmpty else { return nil }
        let limited = String(body.prefix(30))
        return "#\(limited)"
    }

    public static func detectedFormatTokens(for track: Track, downloadedQuality: AudioQuality?) -> Set<String> {
        var tokens: Set<String> = []

        if let q = downloadedQuality {
            tokens.insert(q.rawValue.lowercased())
            if q >= .flac {
                tokens.insert("lossless")
                tokens.insert("flac")
            }
            if q >= .hires {
                tokens.insert("hires")
            }
        }

        if let payload = track.rawPayload {
            let candidateKeys = ["format", "ext", "fileExtension", "suffix", "codec", "quality", "audioQuality"]
            for key in candidateKeys {
                if let val = payload[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !val.isEmpty {
                    tokens.insert(val)
                }
            }
            let pathKeys = ["relativePath", "fileName", "webdavPath", "path"]
            for key in pathKeys {
                if let path = payload[key]?.stringValue, !path.isEmpty {
                    let ext = (path as NSString).pathExtension.lowercased()
                    if !ext.isEmpty {
                        tokens.insert(ext)
                    }
                }
            }
            if let sr = payload["sampleRate"]?.doubleValue ?? payload["sampleRateHz"]?.doubleValue, sr >= 88_200 {
                tokens.insert("hires")
                tokens.insert("lossless")
            }
            if let bitDepth = payload["bitDepth"]?.doubleValue, bitDepth >= 24 {
                tokens.insert("hires")
                tokens.insert("lossless")
            }
        }

        let idExt = (track.id as NSString).pathExtension.lowercased()
        if !idExt.isEmpty && idExt.count <= 5 {
            tokens.insert(idExt)
        }

        if !tokens.isDisjoint(with: losslessTokens) {
            tokens.insert("lossless")
        }
        return tokens
    }

    public static func isLosslessTrack(_ track: Track, downloadedQuality: AudioQuality? = nil) -> Bool {
        detectedFormatTokens(for: track, downloadedQuality: downloadedQuality).contains("lossless")
    }

    public static func matches(
        condition: SmartPlaylistCondition,
        track: Track,
        context: SmartRuleEvaluationContext
    ) -> Bool {
        let key = trackKey(track)
        let needle = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerNeedle = needle.lowercased()

        switch condition.field {
        case .format:
            guard !lowerNeedle.isEmpty else { return true }
            let tokens = detectedFormatTokens(for: track, downloadedQuality: context.downloadedQualities[key])
            let wantsLossless = lowerNeedle == "lossless" || lowerNeedle == "无损"
            let isHit: Bool = wantsLossless
                ? tokens.contains("lossless")
                : (tokens.contains(lowerNeedle) || tokens.contains(where: { $0.contains(lowerNeedle) }))
            switch condition.op {
            case .equals, .contains, .isTrue: return isHit
            case .notEquals, .notContains, .isFalse: return !isHit
            default: return isHit
            }

        case .playCount:
            let count = context.playCountByTrackKey[key] ?? 0
            guard let target = Int(needle) else { return false }
            return compareInt(count, target: target, op: condition.op)

        case .lastPlayedDaysAgo:
            let lastPlayed = context.lastPlayedByTrackKey[key]
            if lowerNeedle == "never" || lowerNeedle == "未播放" || lowerNeedle == "从未" {
                switch condition.op {
                case .notEquals, .isFalse: return lastPlayed != nil
                default: return lastPlayed == nil
                }
            }
            guard let targetDays = Double(needle) else { return false }
            guard let lastPlayed else {
                // Tracks never played satisfy "not played in at least N days" (>=)
                return condition.op == .greaterThanOrEqual
            }
            let daysAgo = max(0, context.now.timeIntervalSince(lastPlayed) / 86_400.0)
            return compareDouble(daysAgo, target: targetDays, op: condition.op)

        case .tag:
            guard let normalizedTarget = normalizeTag(needle)?.lowercased() else { return false }
            let bareTarget = String(normalizedTarget.dropFirst())
            let rawTags = context.tagsByTrackKey[key] ?? []
            let normalizedTags = rawTags.compactMap { normalizeTag($0)?.lowercased() }
            let exactMatch = normalizedTags.contains(normalizedTarget)
            let containsMatch = normalizedTags.contains { $0 == normalizedTarget || $0.contains(bareTarget) }
            switch condition.op {
            case .equals: return exactMatch
            case .notEquals: return !exactMatch
            case .contains, .isTrue: return containsMatch
            case .notContains, .isFalse: return !containsMatch
            default: return containsMatch
            }

        case .platform:
            guard !lowerNeedle.isEmpty else { return true }
            let platformCode = track.platformCode?.code.lowercased() ?? ""
            let platformDisplay = track.platformCode?.displayName.lowercased() ?? ""
            let sourceKind = track.sourceKind.rawValue.lowercased()
            let sourceId = track.sourceId.lowercased()
            let normalizedQueryCode = PlatformCode.normalize(lowerNeedle).code.lowercased()
            let candidates = [platformCode, platformDisplay, sourceKind, sourceId].filter { !$0.isEmpty }
            let exactHit = candidates.contains(lowerNeedle) || (!platformCode.isEmpty && platformCode == normalizedQueryCode)
            let containsHit = exactHit || candidates.contains(where: { $0.contains(lowerNeedle) })
            switch condition.op {
            case .equals, .isTrue: return exactHit
            case .notEquals, .isFalse: return !exactHit
            case .contains: return containsHit
            case .notContains: return !containsHit
            default: return exactHit
            }

        case .artist:
            guard !lowerNeedle.isEmpty else { return true }
            let artistLower = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let artistTokens = EntityDetailAggregator.splitArtistNames(track.artist).map { $0.lowercased() }
            switch condition.op {
            case .equals:
                return artistLower == lowerNeedle || artistTokens.contains(lowerNeedle)
            case .notEquals:
                return artistLower != lowerNeedle && !artistTokens.contains(lowerNeedle)
            case .contains, .isTrue:
                return artistLower.contains(lowerNeedle) || artistTokens.contains(where: { $0.contains(lowerNeedle) })
            case .notContains, .isFalse:
                return !artistLower.contains(lowerNeedle) && !artistTokens.contains(where: { $0.contains(lowerNeedle) })
            default:
                return artistLower.contains(lowerNeedle)
            }

        case .duration:
            guard let targetSeconds = Double(needle),
                  let duration = track.duration, duration > 0 else {
                return false
            }
            return compareDouble(duration, target: targetSeconds, op: condition.op)

        case .isFavorite:
            let fav = context.favoriteTrackKeys.contains(key)
            switch condition.op {
            case .isFalse: return !fav
            case .equals:
                if lowerNeedle == "false" || lowerNeedle == "0" || lowerNeedle == "否" {
                    return !fav
                }
                return fav
            case .notEquals:
                if lowerNeedle == "false" || lowerNeedle == "0" || lowerNeedle == "否" {
                    return fav
                }
                return !fav
            default:
                return fav
            }
        }
    }

    public static func evaluate(
        rule: SmartRulePlaylist,
        tracks: [Track],
        context: SmartRuleEvaluationContext
    ) -> [Track] {
        var seen: Set<String> = []
        var matched: [Track] = []
        for track in tracks {
            let key = trackKey(track)
            guard seen.insert(key).inserted else { continue }
            guard !rule.conditions.isEmpty else {
                matched.append(track)
                continue
            }
            let passes: Bool
            switch rule.matchMode {
            case .all:
                passes = rule.conditions.allSatisfy { matches(condition: $0, track: track, context: context) }
            case .any:
                passes = rule.conditions.contains { matches(condition: $0, track: track, context: context) }
            }
            if passes {
                matched.append(track)
            }
        }

        let sorted = matched.sorted { lhs, rhs in
            let lKey = trackKey(lhs)
            let rKey = trackKey(rhs)
            switch rule.sortOrder {
            case .playCountDesc:
                let lc = context.playCountByTrackKey[lKey] ?? 0
                let rc = context.playCountByTrackKey[rKey] ?? 0
                if lc != rc { return lc > rc }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .recentlyPlayed:
                let ld = context.lastPlayedByTrackKey[lKey] ?? .distantPast
                let rd = context.lastPlayedByTrackKey[rKey] ?? .distantPast
                if ld != rd { return ld > rd }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .durationDesc:
                let ld = lhs.duration ?? 0
                let rd = rhs.duration ?? 0
                if ld != rd { return ld > rd }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .durationAsc:
                let ld = lhs.duration ?? Double.greatestFiniteMagnitude
                let rd = rhs.duration ?? Double.greatestFiniteMagnitude
                if ld != rd { return ld < rd }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            case .titleAsc:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lKey < rKey
            }
        }

        if let limit = rule.limit, limit > 0 {
            return Array(sorted.prefix(limit))
        }
        return sorted
    }

    private static func compareInt(_ actual: Int, target: Int, op: SmartRuleOperator) -> Bool {
        switch op {
        case .greaterThanOrEqual: return actual >= target
        case .lessThanOrEqual: return actual <= target
        case .equals: return actual == target
        case .notEquals: return actual != target
        default: return actual >= target
        }
    }

    private static func compareDouble(_ actual: Double, target: Double, op: SmartRuleOperator) -> Bool {
        switch op {
        case .greaterThanOrEqual: return actual >= target
        case .lessThanOrEqual: return actual <= target
        case .equals: return abs(actual - target) < 0.5
        case .notEquals: return abs(actual - target) >= 0.5
        default: return actual >= target
        }
    }
}

// MARK: - Persistent Store

@Observable
@MainActor
public final class SmartRulePlaylistStore {
    public static let suggestedTags: [String] = [
        "#深夜", "#通勤", "#专注", "#运动", "#车载", "#治愈", "#无损精选", "#单曲循环"
    ]

    public static let builtInPresets: [SmartRulePlaylist] = [
        SmartRulePlaylist(
            id: "preset.lossless",
            name: "无损 Hi-Res 精选",
            icon: "hifispeaker.fill",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .format, op: .equals, value: "lossless")
            ],
            sortOrder: .playCountDesc,
            isBuiltIn: true
        ),
        SmartRulePlaylist(
            id: "preset.late-night",
            name: "深夜歌单",
            icon: "moon.stars.fill",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .tag, op: .contains, value: "#深夜")
            ],
            sortOrder: .recentlyPlayed,
            isBuiltIn: true
        ),
        SmartRulePlaylist(
            id: "preset.commute",
            name: "通勤轻快循环",
            icon: "tram.fill",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .tag, op: .contains, value: "#通勤"),
                SmartPlaylistCondition(field: .duration, op: .lessThanOrEqual, value: "360")
            ],
            sortOrder: .playCountDesc,
            isBuiltIn: true
        ),
        SmartRulePlaylist(
            id: "preset.high-rotation",
            name: "高频热播（≥ 5 次）",
            icon: "flame.fill",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .playCount, op: .greaterThanOrEqual, value: "5")
            ],
            sortOrder: .playCountDesc,
            limit: 50,
            isBuiltIn: true
        ),
        SmartRulePlaylist(
            id: "preset.rediscover",
            name: "久未重温的红心",
            icon: "sparkles",
            matchMode: .all,
            conditions: [
                SmartPlaylistCondition(field: .isFavorite, op: .isTrue, value: "true"),
                SmartPlaylistCondition(field: .lastPlayedDaysAgo, op: .greaterThanOrEqual, value: "30")
            ],
            sortOrder: .titleAsc,
            isBuiltIn: true
        )
    ]

    public private(set) var tagsByTrackKey: [String: [String]] = [:]
    public private(set) var rules: [SmartRulePlaylist] = []
    public private(set) var revision: UInt64 = 0

    private let fileURL: URL

    private struct DiskPayload: Codable {
        var tagsByTrackKey: [String: [String]]
        var rules: [SmartRulePlaylist]
    }

    public init(directory: URL? = nil) {
        let baseDir = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = baseDir.appendingPathComponent("SmartRulePlaylists", isDirectory: true)
        self.fileURL = folder.appendingPathComponent("smart_rules_v1.json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                saved = try decoder.decode(DiskPayload.self, from: Data(contentsOf: fileURL))
                tagsByTrackKey = saved.tagsByTrackKey
                rules = saved.rules
            } catch {
                unreadable = true
                lastWriteError = "无法读取规则文件，已保留原文件。请先恢复备份后重新打开。"
            }
        } else {
            rules = Self.builtInPresets
            saved.rules = rules
        }
    }

    // MARK: - Tags

    public func tags(for track: Track) -> [String] {
        tagsByTrackKey[SmartRuleEvaluator.trackKey(track)] ?? []
    }

    @discardableResult
    public func addTag(_ rawTag: String, to track: Track) -> Bool {
        guard let normalized = SmartRuleEvaluator.normalizeTag(rawTag) else { return false }
        let key = SmartRuleEvaluator.trackKey(track)
        var current = tagsByTrackKey[key] ?? []
        guard !current.contains(where: { $0.caseInsensitiveCompare(normalized) == .orderedSame }) else {
            return false
        }
        guard current.count < 24 else { return false }
        current.append(normalized)
        tagsByTrackKey[key] = current
        return commitMutation()
    }

    @discardableResult
    public func removeTag(_ rawTag: String, from track: Track) -> Bool {
        guard let normalized = SmartRuleEvaluator.normalizeTag(rawTag) else { return false }
        let key = SmartRuleEvaluator.trackKey(track)
        guard var current = tagsByTrackKey[key] else { return false }
        let before = current.count
        current.removeAll { $0.caseInsensitiveCompare(normalized) == .orderedSame }
        guard current.count != before else { return false }
        if current.isEmpty {
            tagsByTrackKey.removeValue(forKey: key)
        } else {
            tagsByTrackKey[key] = current
        }
        return commitMutation()
    }

    public func setTags(_ rawTags: [String], for track: Track) {
        var seen: Set<String> = []
        var clean: [String] = []
        for raw in rawTags {
            guard let normalized = SmartRuleEvaluator.normalizeTag(raw) else { continue }
            if seen.insert(normalized.lowercased()).inserted {
                clean.append(normalized)
            }
            if clean.count >= 24 { break }
        }
        let key = SmartRuleEvaluator.trackKey(track)
        if clean.isEmpty {
            tagsByTrackKey.removeValue(forKey: key)
        } else {
            tagsByTrackKey[key] = clean
        }
        commitMutation()
    }

    public func allTagSummaries() -> [TrackTagSummary] {
        var counts: [String: (display: String, count: Int)] = [:]
        for list in tagsByTrackKey.values {
            var seenInTrack: Set<String> = []
            for tag in list {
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

    public func tracks(withTag rawTag: String, in tracks: [Track]) -> [Track] {
        guard let normalized = SmartRuleEvaluator.normalizeTag(rawTag)?.lowercased() else { return [] }
        return tracks.filter { track in
            tags(for: track).contains { $0.lowercased() == normalized }
        }
    }

    public func migrateTrack(from oldTrack: Track, to newTrack: Track) {
        let oldKey = SmartRuleEvaluator.trackKey(oldTrack)
        let newKey = SmartRuleEvaluator.trackKey(newTrack)
        guard oldKey != newKey, let oldTags = tagsByTrackKey.removeValue(forKey: oldKey) else { return }
        var merged = tagsByTrackKey[newKey] ?? []
        var seen = Set(merged.map { $0.lowercased() })
        for tag in oldTags where seen.insert(tag.lowercased()).inserted {
            merged.append(tag)
        }
        if !merged.isEmpty {
            tagsByTrackKey[newKey] = merged
        }
        commitMutation()
    }

    // MARK: - Rule Playlists

    @discardableResult
    public func addRule(_ rule: SmartRulePlaylist) -> Bool {
        var next = rule
        next.updatedAt = Date()
        if let idx = rules.firstIndex(where: { $0.id == next.id }) {
            rules[idx] = next
        } else {
            rules.insert(next, at: 0)
        }
        return commitMutation()
    }

    public func updateRule(_ rule: SmartRulePlaylist) {
        addRule(rule)
    }

    public func deleteRule(id: String) {
        let before = rules.count
        rules.removeAll { $0.id == id }
        if rules.count != before {
            commitMutation()
        }
    }

    public func restoreMissingBuiltInPresets() {
        let existingIds = Set(rules.map(\.id))
        var added = false
        for preset in Self.builtInPresets where !existingIds.contains(preset.id) {
            rules.append(preset)
            added = true
        }
        if added {
            commitMutation()
        }
    }

    // MARK: - Live Evaluation

    public func evaluate(
        _ rule: SmartRulePlaylist,
        tracks: [Track],
        libraryStore: LibraryStore,
        curationStore: TrackCurationStore? = nil,
        downloadedQualities: [String: AudioQuality] = [:],
        now: Date = Date()
    ) -> [Track] {
        let (lastPlayed, playCounts) = libraryStore.fetchPlayHistoryMetadata()
        let favKeys = Set(libraryStore.favorites.map(SmartRuleEvaluator.trackKey))

        var mergedTags = tagsByTrackKey
        if let curationStore {
            for (key, extraTags) in curationStore.tagsByTrackKey {
                var list = mergedTags[key] ?? []
                var seen = Set(list.map { $0.lowercased() })
                for raw in extraTags {
                    if let norm = SmartRuleEvaluator.normalizeTag(raw), seen.insert(norm.lowercased()).inserted {
                        list.append(norm)
                    }
                }
                if !list.isEmpty {
                    mergedTags[key] = list
                }
            }
        }

        let context = SmartRuleEvaluationContext(
            playCountByTrackKey: playCounts,
            lastPlayedByTrackKey: lastPlayed,
            favoriteTrackKeys: favKeys,
            tagsByTrackKey: mergedTags,
            downloadedQualities: downloadedQualities,
            now: now
        )
        return SmartRuleEvaluator.evaluate(rule: rule, tracks: tracks, context: context)
    }

    // MARK: - Backup & Restore

    public func exportBackup() -> SmartRulePlaylistBackup {
        SmartRulePlaylistBackup(
            tagsByTrackKey: tagsByTrackKey,
            rules: rules
        )
    }

    @discardableResult
    public func mergeBackup(
        _ backup: SmartRulePlaylistBackup,
        sourceIds: [String: String] = [:]
    ) -> SmartRuleMergeResult {
        var taggedTracksAdded = 0
        var rulesAdded = 0

        for (rawKey, incomingTags) in backup.tagsByTrackKey {
            let remappedKey = Self.remapTrackKey(rawKey, sourceIds: sourceIds)
            var current = tagsByTrackKey[remappedKey] ?? []
            var seen = Set(current.map { $0.lowercased() })
            var addedForTrack = false
            for rawTag in incomingTags {
                guard let clean = SmartRuleEvaluator.normalizeTag(rawTag) else { continue }
                if seen.insert(clean.lowercased()).inserted && current.count < 24 {
                    current.append(clean)
                    addedForTrack = true
                }
            }
            if addedForTrack {
                tagsByTrackKey[remappedKey] = current
                taggedTracksAdded += 1
            }
        }

        var existingRuleIds = Set(rules.map(\.id))
        var existingSignatures = Set(rules.map { Self.ruleSignature($0) })
        for incoming in backup.rules {
            let sig = Self.ruleSignature(incoming)
            guard !existingRuleIds.contains(incoming.id),
                  existingSignatures.insert(sig).inserted else {
                continue
            }
            existingRuleIds.insert(incoming.id)
            rules.append(incoming)
            rulesAdded += 1
        }

        if (taggedTracksAdded > 0 || rulesAdded > 0), !commitMutation() {
            return SmartRuleMergeResult(taggedTracksAdded: 0, rulesAdded: 0)
        }
        return SmartRuleMergeResult(taggedTracksAdded: taggedTracksAdded, rulesAdded: rulesAdded)
    }

    // MARK: - Persistence

    public private(set) var lastWriteError: String?
    private var unreadable = false
    private var saved = DiskPayload(tagsByTrackKey: [:], rules: [])

    @discardableResult
    private func commitMutation() -> Bool {
        if !unreadable {
            do {
                let next = DiskPayload(tagsByTrackKey: tagsByTrackKey, rules: rules)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try encoder.encode(next).write(to: fileURL, options: .atomic)
                saved = next
                lastWriteError = nil
                revision &+= 1
                return true
            } catch {
                lastWriteError = "规则与标签未保存：\(error.localizedDescription)"
            }
        }
        tagsByTrackKey = saved.tagsByTrackKey
        rules = saved.rules
        return false
    }

    private static func remapTrackKey(_ key: String, sourceIds: [String: String]) -> String {
        guard !sourceIds.isEmpty, let range = key.range(of: "::") else { return key }
        let oldSourceId = String(key[..<range.lowerBound])
        guard let newSourceId = sourceIds[oldSourceId], newSourceId != oldSourceId else { return key }
        let trackId = String(key[range.upperBound...])
        return "\(newSourceId)::\(trackId)"
    }

    private static func ruleSignature(_ rule: SmartRulePlaylist) -> String {
        let conds = rule.conditions
            .map { "\($0.field.rawValue):\($0.op.rawValue):\($0.value.lowercased())" }
            .sorted()
            .joined(separator: "&")
        return "\(rule.name.lowercased())|\(rule.matchMode.rawValue)|\(conds)"
    }
}
