import Foundation
import Observation

/// Strategy governing how Auto-Queue Acoustic Similarity Radio picks upcoming tracks.
public enum AutoQueueRadioMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case acousticMood = "acoustic_mood"
    case sameArtistAndStyle = "same_artist_and_style"
    case balancedDiscovery = "balanced_discovery"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .acousticMood: return "声学情绪"
        case .sameArtistAndStyle: return "同歌手与风格"
        case .balancedDiscovery: return "均衡探索"
        }
    }

    public var subtitle: String {
        switch self {
        case .acousticMood: return "优先匹配相近情绪象限、能量与 BPM 节拍"
        case .sameArtistAndStyle: return "围绕当前歌手、合作者与同专辑延展"
        case .balancedDiscovery: return "兼顾听感连贯性与新鲜曲目探索"
        }
    }

    public var systemImage: String {
        switch self {
        case .acousticMood: return "waveform.path.ecg"
        case .sameArtistAndStyle: return "person.2.wave.2"
        case .balancedDiscovery: return "sparkles"
        }
    }
}

/// Persisted preferences and last-enqueue summary for Auto-Queue Acoustic Similarity Radio.
@Observable
@MainActor
public final class AutoQueueRadioStore {
    public static let shared = AutoQueueRadioStore()

    public static let minBatchSize = 1
    public static let maxBatchSize = 20

    private let defaults: UserDefaults
    private let enabledKey: String
    private let modeKey: String
    private let batchSizeKey: String
    private let lastSummaryKey: String

    public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: enabledKey)
        }
    }

    public var mode: AutoQueueRadioMode {
        didSet {
            defaults.set(mode.rawValue, forKey: modeKey)
        }
    }

    public var batchSize: Int {
        didSet {
            let clamped = Self.clampBatchSize(batchSize)
            if batchSize != clamped {
                batchSize = clamped
                return
            }
            defaults.set(clamped, forKey: batchSizeKey)
        }
    }

    public var lastReasonSummary: String? {
        didSet {
            if let lastReasonSummary, !lastReasonSummary.isEmpty {
                defaults.set(lastReasonSummary, forKey: lastSummaryKey)
            } else {
                defaults.removeObject(forKey: lastSummaryKey)
            }
        }
    }

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "com.hjz101.music.autoQueueRadio"
    ) {
        self.defaults = defaults
        self.enabledKey = "\(keyPrefix).isEnabled"
        self.modeKey = "\(keyPrefix).mode"
        self.batchSizeKey = "\(keyPrefix).batchSize"
        self.lastSummaryKey = "\(keyPrefix).lastReasonSummary"

        self.isEnabled = defaults.bool(forKey: enabledKey)
        if let rawMode = defaults.string(forKey: modeKey),
           let decoded = AutoQueueRadioMode(rawValue: rawMode) {
            self.mode = decoded
        } else {
            self.mode = .balancedDiscovery
        }
        let storedBatch = defaults.object(forKey: batchSizeKey) as? Int
        self.batchSize = Self.clampBatchSize(storedBatch ?? 5)
        self.lastReasonSummary = defaults.string(forKey: lastSummaryKey)
    }

    public func recordEnqueueSummary(count: Int, topReason: String?) {
        guard count > 0 else { return }
        if let topReason, !topReason.isEmpty {
            lastReasonSummary = "已续排 \(count) 首 · \(topReason)"
        } else {
            lastReasonSummary = "已续排 \(count) 首相似曲目"
        }
    }

    private static func clampBatchSize(_ value: Int) -> Int {
        max(minBatchSize, min(maxBatchSize, value))
    }
}

/// Ranked candidate returned by `AutoQueueRadioEngine`.
public struct AutoQueueCandidateScore: Equatable, Identifiable, Sendable {
    public let track: Track
    public let score: Double
    public let reason: String

    public var id: String {
        TrackMoodEnergyAnalyzer.trackKey(for: track)
    }

    public init(track: Track, score: Double, reason: String) {
        self.track = track
        self.score = score.isFinite ? score : 0
        self.reason = reason
    }
}

/// Pure, deterministic acoustic + BPM + artist affinity recommendation engine for Auto-Queue infinite radio.
public enum AutoQueueRadioEngine: Sendable {
    /// Maximum 2D Euclidean distance in `(valence: -1...1, energyAxis: -1...1)` space = `sqrt(8)`.
    private static let maxMoodDistance = 8.0.squareRoot()

    public static func trackKey(for track: Track) -> String {
        TrackMoodEnergyAnalyzer.trackKey(for: track)
    }

    /// Recommends the next `limit` tracks to append after `seed`, reusing cached `TrackMoodProfileCache`
    /// and `BPMAnalysisCache` data (falling back to deterministic `TrackMoodEnergyAnalyzer.heuristicProfile`).
    public static func recommendNext(
        seed: Track,
        candidates: [Track],
        existingQueueKeys: Set<String> = [],
        recentHistoryKeys: Set<String> = [],
        mode: AutoQueueRadioMode = .balancedDiscovery,
        limit: Int = 5,
        moodCache: TrackMoodProfileCache = .shared,
        bpmCache: BPMAnalysisCache = BPMAndBeatMixAnalyzer.shared.cache
    ) -> [AutoQueueCandidateScore] {
        guard limit > 0, !candidates.isEmpty else { return [] }

        let seedKey = trackKey(for: seed)
        let seedSignature = normalizedSongSignature(for: seed)
        let seedMood = moodCache.profile(for: seedKey) ?? TrackMoodEnergyAnalyzer.heuristicProfile(for: seed)
        let seedBPM = reliableBPM(forKey: seedKey, cache: bpmCache)
        let seedArtists = normalizedArtistTokens(seed.artist)
        let seedPrimaryArtist = seedArtists.first
        let seedAlbum = normalizedToken(seed.album)

        var seenKeys = Set<String>([seedKey])
        seenKeys.formUnion(existingQueueKeys)
        var seenSignatures = Set<String>([seedSignature])

        struct EvaluatedCandidate {
            let track: Track
            let key: String
            let primaryArtist: String
            let baseScore: Double
            let reason: String
        }

        var evaluated: [EvaluatedCandidate] = []
        evaluated.reserveCapacity(candidates.count)

        for candidate in candidates {
            let key = trackKey(for: candidate)
            guard seenKeys.insert(key).inserted else { continue }
            let signature = normalizedSongSignature(for: candidate)
            guard seenSignatures.insert(signature).inserted else { continue }

            let candMood = moodCache.profile(for: key) ?? TrackMoodEnergyAnalyzer.heuristicProfile(for: candidate)
            let candBPM = reliableBPM(forKey: key, cache: bpmCache)

            // 1. Acoustic mood similarity in (valence: -1...1, energyAxis: -1...1)
            let dv = candMood.valence - seedMood.valence
            let de = candMood.compassX - seedMood.compassX
            let moodDistance = (dv * dv + de * de).squareRoot()
            let sameQuadrant = candMood.quadrant == seedMood.quadrant
            let clampedMoodScore = clamp01(1.0 - moodDistance / maxMoodDistance)
            let quadrantBonus = sameQuadrant ? 0.04 : 0.0

            // 2. BPM tempo compatibility (supports exact, half-time, and double-time matching)
            let bpmMatch = bpmCompatibility(seedBPM: seedBPM, candidateBPM: candBPM)
            let bpmScore = bpmMatch?.score ?? 0.50

            // 3. Artist & album affinity
            let candArtists = normalizedArtistTokens(candidate.artist)
            let candPrimaryArtist = candArtists.first ?? ""
            let seedArtistSet = Set(seedArtists)
            let isSamePrimaryArtist = (seedPrimaryArtist != nil && !candPrimaryArtist.isEmpty && seedPrimaryArtist == candPrimaryArtist)
            let hasSharedArtist = !seedArtistSet.isEmpty && !candArtists.isEmpty && !seedArtistSet.isDisjoint(with: candArtists)
            let candAlbum = normalizedToken(candidate.album)
            let isSameAlbum = (!seedAlbum.isEmpty && seedAlbum == candAlbum)

            let artistScore: Double
            if isSamePrimaryArtist {
                artistScore = 1.0
            } else if hasSharedArtist {
                artistScore = 0.78
            } else if isSameAlbum {
                artistScore = 0.55
            } else {
                artistScore = 0.0
            }

            // 4. Diversity / freshness modulation against recently played tracks
            let isRecentlyPlayed = recentHistoryKeys.contains(key)
            let recencyPenalty = isRecentlyPlayed ? 0.42 : 0.0

            // 5. Mode-weighted composite score
            let rawScore: Double
            switch mode {
            case .acousticMood:
                let acousticBonus = (seedMood.isAcousticAnalysis && candMood.isAcousticAnalysis) ? 0.05 : 0.0
                rawScore = clampedMoodScore * 0.62
                    + bpmScore * 0.26
                    + artistScore * 0.12
                    + quadrantBonus
                    + acousticBonus
                    - recencyPenalty
            case .sameArtistAndStyle:
                rawScore = artistScore * 0.54
                    + clampedMoodScore * 0.31
                    + bpmScore * 0.15
                    + quadrantBonus * 0.5
                    - recencyPenalty * 0.75
            case .balancedDiscovery:
                let noveltyBonus = (!isSamePrimaryArtist && !isRecentlyPlayed) ? 0.14 : 0.0
                rawScore = clampedMoodScore * 0.44
                    + bpmScore * 0.24
                    + artistScore * 0.18
                    + quadrantBonus
                    + noveltyBonus
                    - recencyPenalty
            }

            let reason = buildReason(
                mode: mode,
                moodScore: clampedMoodScore,
                sameQuadrant: sameQuadrant,
                quadrant: candMood.quadrant,
                bpmMatch: bpmMatch,
                isSamePrimaryArtist: isSamePrimaryArtist,
                hasSharedArtist: hasSharedArtist,
                isSameAlbum: isSameAlbum
            )

            evaluated.append(
                EvaluatedCandidate(
                    track: candidate,
                    key: key,
                    primaryArtist: candPrimaryArtist,
                    baseScore: rawScore,
                    reason: reason
                )
            )
        }

        guard !evaluated.isEmpty else { return [] }

        // Greedy diversity selection so acoustic/discovery modes avoid stacking the same artist back-to-back.
        let repeatArtistPenalty: Double = {
            switch mode {
            case .balancedDiscovery: return 0.16
            case .acousticMood: return 0.10
            case .sameArtistAndStyle: return 0.03
            }
        }()

        var remaining = evaluated
        var artistCounts: [String: Int] = [:]
        var chosen: [AutoQueueCandidateScore] = []
        chosen.reserveCapacity(min(limit, remaining.count))

        while chosen.count < limit, !remaining.isEmpty {
            var bestIdx = 0
            var bestAdjusted = -Double.infinity

            for idx in remaining.indices {
                let item = remaining[idx]
                let priorCount = item.primaryArtist.isEmpty ? 0 : (artistCounts[item.primaryArtist] ?? 0)
                let adjusted = item.baseScore - Double(priorCount) * repeatArtistPenalty
                if adjusted > bestAdjusted + 1e-9
                    || (abs(adjusted - bestAdjusted) <= 1e-9 && item.key < remaining[bestIdx].key) {
                    bestAdjusted = adjusted
                    bestIdx = idx
                }
            }

            let picked = remaining.remove(at: bestIdx)
            if !picked.primaryArtist.isEmpty {
                artistCounts[picked.primaryArtist, default: 0] += 1
            }
            let displayScore = clamp01(picked.baseScore)
            chosen.append(
                AutoQueueCandidateScore(
                    track: picked.track,
                    score: displayScore,
                    reason: picked.reason
                )
            )
        }

        return chosen
    }

    // MARK: - Scoring Helpers

    private struct BPMMatchResult {
        let score: Double
        let candidateBPM: Double
        let isOctaveMatch: Bool
        let deltaRatio: Double
    }

    private static func reliableBPM(forKey key: String, cache: BPMAnalysisCache) -> Double? {
        guard let analysis = cache.analysis(forKey: key), analysis.isReliable else {
            return nil
        }
        return analysis.bpm
    }

    private static func bpmCompatibility(seedBPM: Double?, candidateBPM: Double?) -> BPMMatchResult? {
        guard let seedBPM, let candidateBPM, seedBPM > 0, candidateBPM > 0 else {
            return nil
        }
        let direct = candidateBPM / seedBPM
        let options: [(ratio: Double, isOctave: Bool)] = [
            (direct, false),
            (direct * 2.0, true),
            (direct * 0.5, true)
        ]
        guard let best = options.min(by: { abs($0.ratio - 1.0) < abs($1.ratio - 1.0) }) else {
            return nil
        }
        let delta = abs(best.ratio - 1.0)
        // Within ±35% linearly scales from 1.0 -> 0.0; direct tempo slightly preferred over half/double-time.
        let octaveDiscount = best.isOctave ? 0.04 : 0.0
        let score = clamp01(1.0 - delta / 0.35 - octaveDiscount)
        return BPMMatchResult(
            score: score,
            candidateBPM: candidateBPM,
            isOctaveMatch: best.isOctave,
            deltaRatio: delta
        )
    }

    private static func buildReason(
        mode: AutoQueueRadioMode,
        moodScore: Double,
        sameQuadrant: Bool,
        quadrant: MoodQuadrant,
        bpmMatch: BPMMatchResult?,
        isSamePrimaryArtist: Bool,
        hasSharedArtist: Bool,
        isSameAlbum: Bool
    ) -> String {
        let bpmInt = bpmMatch.map { Int($0.candidateBPM.rounded()) }
        let strongBPM = (bpmMatch?.deltaRatio ?? 1.0) <= 0.10

        if mode == .sameArtistAndStyle {
            if isSamePrimaryArtist {
                if let bpmInt, strongBPM {
                    return "同歌手延展·\(bpmInt) BPM"
                }
                return "同歌手延展"
            }
            if hasSharedArtist {
                return "合作歌手延展"
            }
            if isSameAlbum {
                return "同专辑延续"
            }
        }

        if let bpmMatch, let bpmInt, strongBPM, moodScore >= 0.65 {
            return bpmMatch.isOctaveMatch
                ? "相似情绪·半/倍速 \(bpmInt) BPM"
                : "相似情绪·\(bpmInt) BPM"
        }

        if isSamePrimaryArtist {
            return "同歌手延展"
        }

        if let bpmInt, strongBPM {
            return "节拍合拍·\(bpmInt) BPM"
        }

        if sameQuadrant && moodScore >= 0.72 {
            return "同氛围探索·\(quadrant.rawValue)"
        }

        if isSameAlbum {
            return "同专辑延续"
        }

        if moodScore >= 0.68 {
            return "相似情绪"
        }

        return "同氛围探索"
    }

    private static func normalizedSongSignature(for track: Track) -> String {
        let t = normalizedToken(track.title)
        let a = normalizedArtistTokens(track.artist).first ?? normalizedToken(track.artist)
        return "\(t)::\(a)"
    }

    private static func normalizedToken(_ raw: String?) -> String {
        guard let raw else { return "" }
        return raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func normalizedArtistTokens(_ raw: String) -> [String] {
        let lowered = raw
            .replacingOccurrences(of: "feat.", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: "ft.", with: ",", options: .caseInsensitive)
            .replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "/", with: ",")
            .replacingOccurrences(of: "&", with: ",")
            .replacingOccurrences(of: "×", with: ",")
            .lowercased()
        return lowered
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func clamp01(_ value: Double) -> Double {
        max(0.0, min(1.0, value.isFinite ? value : 0.0))
    }
}
