import Foundation

// MARK: - Quality Tier Ranking

public enum TrackQualityTier: Int, Codable, CaseIterable, Comparable, Sendable {
    case unknown = 0
    case lossy128k = 1
    case lossy320k = 2
    case losslessFLAC = 3
    case hiRes = 4

    public static func < (lhs: TrackQualityTier, rhs: TrackQualityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .hiRes: return "Hi-Res"
        case .losslessFLAC: return "无损 FLAC"
        case .lossy320k: return "高品 320k"
        case .lossy128k: return "标准 128k"
        case .unknown: return "标准音质"
        }
    }

    public static func from(audioQuality: AudioQuality) -> TrackQualityTier {
        switch audioQuality {
        case .q128k:
            return .lossy128k
        case .q320k:
            return .lossy320k
        case .flac:
            return .losslessFLAC
        case .flac24bit, .hires, .atmos, .atmosPlus, .master:
            return .hiRes
        }
    }

    public static func detect(
        for track: Track,
        downloadedQuality: AudioQuality? = nil,
        audioInfo: AudioTechnicalInfo? = nil
    ) -> TrackQualityTier {
        var best: TrackQualityTier = .unknown

        func promote(_ candidate: TrackQualityTier) {
            if candidate > best { best = candidate }
        }

        if let downloadedQuality {
            promote(from(audioQuality: downloadedQuality))
        }

        if let audioInfo {
            let codec = (audioInfo.codec ?? audioInfo.fileExtension ?? "").uppercased()
            if let sr = audioInfo.sampleRateHz, sr >= 88_200 {
                promote(.hiRes)
            } else if ["FLAC", "ALAC", "WAV", "PCM", "AIFF", "AIF", "DSD", "APE"].contains(codec) {
                promote(.losslessFLAC)
            } else if let kbps = audioInfo.bitrateKbps {
                if kbps >= 700 {
                    promote(.losslessFLAC)
                } else if kbps >= 256 {
                    promote(.lossy320k)
                } else if kbps > 0 {
                    promote(.lossy128k)
                }
            }
        }

        if let payload = track.rawPayload {
            if let qRaw = payload["quality"]?.stringValue ?? payload["audioQuality"]?.stringValue {
                promote(tierFromQualityString(qRaw))
            }
            if let sampleRate = payload["sampleRate"]?.doubleValue ?? payload["sampleRateHz"]?.doubleValue,
               sampleRate >= 88_200 {
                promote(.hiRes)
            }
            if let bitDepth = payload["bitDepth"]?.doubleValue, bitDepth >= 24 {
                promote(.hiRes)
            }
            if let bitrate = payload["bitrate"]?.doubleValue ?? payload["bitrateKbps"]?.doubleValue {
                let kbps = bitrate > 10_000 ? bitrate / 1000.0 : bitrate
                if kbps >= 1400 {
                    promote(.hiRes)
                } else if kbps >= 700 {
                    promote(.losslessFLAC)
                } else if kbps >= 256 {
                    promote(.lossy320k)
                } else if kbps > 0 {
                    promote(.lossy128k)
                }
            }
            let extCandidates: [String] = [
                payload["fileExtension"]?.stringValue,
                payload["ext"]?.stringValue,
                payload["format"]?.stringValue,
                payload["suffix"]?.stringValue,
                payload["codec"]?.stringValue,
                payload["relativePath"]?.stringValue.map { ($0 as NSString).pathExtension },
                payload["fileName"]?.stringValue.map { ($0 as NSString).pathExtension },
                payload["webdavPath"]?.stringValue.map { ($0 as NSString).pathExtension }
            ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

            for token in extCandidates where !token.isEmpty {
                promote(tierFromQualityString(token))
            }
        }

        let idExt = (track.id as NSString).pathExtension.lowercased()
        if !idExt.isEmpty && idExt.count <= 5 {
            promote(tierFromQualityString(idExt))
        }

        if best == .unknown {
            let lowerTitle = track.title.lowercased()
            if lowerTitle.contains("hi-res") || lowerTitle.contains("hires") || lowerTitle.contains("24bit") || lowerTitle.contains("母带") {
                promote(.hiRes)
            } else if lowerTitle.contains("flac") || lowerTitle.contains("无损") || lowerTitle.contains("sq") {
                promote(.losslessFLAC)
            } else if lowerTitle.contains("320k") || lowerTitle.contains("hq") {
                promote(.lossy320k)
            } else if lowerTitle.contains("128k") {
                promote(.lossy128k)
            }
        }

        return best
    }

    private static func tierFromQualityString(_ raw: String) -> TrackQualityTier {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["hires", "hi-res", "flac24bit", "lossless+", "master", "atmos", "atmos_plus", "dsd", "dsf", "dff", "24bit"].contains(lower) {
            return .hiRes
        }
        if ["flac", "alac", "wav", "aiff", "aif", "ape", "lossless", "sq"].contains(lower) {
            return .losslessFLAC
        }
        if ["320k", "320", "exhigh", "hq", "aac", "m4a", "ogg", "opus"].contains(lower) {
            return .lossy320k
        }
        if ["128k", "128", "standard", "low", "mp3"].contains(lower) {
            return .lossy128k
        }
        return .unknown
    }
}

// MARK: - Duplicate Cluster & Cleanup Models

public struct DuplicateCandidate: Identifiable, Equatable, Sendable {
    public var id: String { "\(track.sourceId)::\(track.id)" }
    public let track: Track
    public let qualityTier: TrackQualityTier
    public let qualityScore: Int
    public let locations: [String]
    public let isDownloaded: Bool

    public init(
        track: Track,
        qualityTier: TrackQualityTier,
        qualityScore: Int,
        locations: [String],
        isDownloaded: Bool
    ) {
        self.track = track
        self.qualityTier = qualityTier
        self.qualityScore = qualityScore
        self.locations = locations
        self.isDownloaded = isDownloaded
    }
}

public struct DuplicateCluster: Identifiable, Equatable, Sendable {
    public let id: String
    public let canonicalTitle: String
    public let canonicalArtist: String
    public let matchReason: String
    public let candidates: [DuplicateCandidate]
    public let recommendedKeepId: String

    public var removableIds: [String] {
        candidates.map(\.id).filter { $0 != recommendedKeepId }
    }

    public init(
        id: String,
        canonicalTitle: String,
        canonicalArtist: String,
        matchReason: String,
        candidates: [DuplicateCandidate],
        recommendedKeepId: String
    ) {
        self.id = id
        self.canonicalTitle = canonicalTitle
        self.canonicalArtist = canonicalArtist
        self.matchReason = matchReason
        self.candidates = candidates
        self.recommendedKeepId = recommendedKeepId
    }
}

public struct DuplicateCleanupAction: Identifiable, Equatable, Sendable {
    public var id: String { clusterId }
    public let clusterId: String
    public let keepTrack: Track
    public let removeTracks: [Track]
    public let keepQuality: TrackQualityTier

    public init(
        clusterId: String,
        keepTrack: Track,
        removeTracks: [Track],
        keepQuality: TrackQualityTier
    ) {
        self.clusterId = clusterId
        self.keepTrack = keepTrack
        self.removeTracks = removeTracks
        self.keepQuality = keepQuality
    }
}

public struct DuplicateCleanupSummary: Equatable, Sendable {
    public let clustersProcessed: Int
    public let tracksMergedOrRemoved: Int
    public let referencesMigrated: Int

    public init(
        clustersProcessed: Int,
        tracksMergedOrRemoved: Int,
        referencesMigrated: Int
    ) {
        self.clustersProcessed = clustersProcessed
        self.tracksMergedOrRemoved = tracksMergedOrRemoved
        self.referencesMigrated = referencesMigrated
    }
}

// MARK: - Smart Library Deduplicator

public enum LibraryDeduplicator {
    public static func normalizedTitle(_ raw: String) -> String {
        var base = raw
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        // Strip extra bitrate/format/quality bracket suffixes not covered by TrackNormalization.
        base = base.replacingOccurrences(
            of: "(?i)\\s*[\\(\\[【][^\\)\\]】]*(?:128k|192k|256k|320k|24bit|16bit|lossless|无损|母带|高品|mp3|aac|alac|wav|dsd)[^\\)\\]】]*[\\)\\]】]",
            with: "",
            options: .regularExpression
        )
        return TrackNormalization.normalizeTitle(base)
    }

    public static func normalizedArtist(_ raw: String) -> String {
        let base = raw
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        return TrackNormalization.normalizePrimaryArtist(base)
    }

    public static func similarityScore(_ lhs: String, _ rhs: String) -> Double {
        if lhs == rhs { return lhs.isEmpty ? 0.0 : 1.0 }
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0.0 }

        let aChars = Array(lhs)
        let bChars = Array(rhs)
        if aChars.count < 2 || bChars.count < 2 {
            let maxLen = max(aChars.count, bChars.count)
            let common = Set(aChars).intersection(Set(bChars)).count
            return Double(common) / Double(maxLen)
        }

        let levDist = levenshteinDistance(aChars, bChars)
        let maxLen = max(aChars.count, bChars.count)
        let levSim = max(0.0, 1.0 - (Double(levDist) / Double(maxLen)))

        var aBigrams: [String: Int] = [:]
        for i in 0..<(aChars.count - 1) {
            let bg = String([aChars[i], aChars[i + 1]])
            aBigrams[bg, default: 0] += 1
        }
        var intersection = 0
        for i in 0..<(bChars.count - 1) {
            let bg = String([bChars[i], bChars[i + 1]])
            if let count = aBigrams[bg], count > 0 {
                intersection += 1
                aBigrams[bg] = count - 1
            }
        }
        let totalBigrams = (aChars.count - 1) + (bChars.count - 1)
        let diceSim = Double(2 * intersection) / Double(totalBigrams)
        return max(levSim, (levSim + diceSim) / 2.0)
    }

    public static func areFuzzyDuplicates(
        _ a: Track,
        _ b: Track,
        durationTolerance: TimeInterval = 8.0,
        minTitleSimilarity: Double = 0.84
    ) -> (matched: Bool, similarity: Double, reason: String) {
        let titleA = normalizedTitle(a.title)
        let titleB = normalizedTitle(b.title)
        guard !titleA.isEmpty, !titleB.isEmpty else {
            return (false, 0, "")
        }

        var durationDiff: TimeInterval?
        if let d1 = a.duration, d1 > 0, let d2 = b.duration, d2 > 0 {
            let diff = abs(d1 - d2)
            guard diff <= durationTolerance else {
                return (false, 0, "")
            }
            durationDiff = diff
        }

        let artistA = normalizedArtist(a.artist)
        let artistB = normalizedArtist(b.artist)
        guard !artistA.isEmpty, !artistB.isEmpty else {
            return (false, 0, "")
        }
        let tokensA = Set(EntityDetailAggregator.splitArtistNames(a.artist).map {
            TrackNormalization.stripPunctuationAndWhitespace($0.lowercased())
        }.filter { !$0.isEmpty })
        let tokensB = Set(EntityDetailAggregator.splitArtistNames(b.artist).map {
            TrackNormalization.stripPunctuationAndWhitespace($0.lowercased())
        }.filter { !$0.isEmpty })

        let artistExact = (artistA == artistB) || !tokensA.isDisjoint(with: tokensB)
        let artistSim = artistExact ? 1.0 : similarityScore(artistA, artistB)
        guard artistExact || artistSim >= 0.85 else {
            return (false, 0, "")
        }

        let titleExact = (titleA == titleB)
        let titleSim: Double
        if titleExact {
            titleSim = 1.0
        } else {
            guard min(titleA.count, titleB.count) >= 3 else {
                return (false, 0, "")
            }
            titleSim = similarityScore(titleA, titleB)
            guard titleSim >= minTitleSimilarity else {
                return (false, titleSim, "")
            }
        }

        let combinedSim = min(titleSim, artistSim)
        let durNote = durationDiff.map { String(format: " · 时长差 %.1fs", $0) } ?? ""
        if titleExact && artistExact {
            return (true, 1.0, "标题与歌手一致\(durNote)")
        }
        let pct = Int((combinedSim * 100).rounded())
        return (true, combinedSim, "模糊匹配 (\(pct)%)\(durNote)")
    }

    public static func qualityScore(
        for track: Track,
        qualityTier: TrackQualityTier,
        isDownloaded: Bool,
        locationsCount: Int
    ) -> Int {
        var score = qualityTier.rawValue * 100
        if track.sourceKind == .local { score += 35 }
        if isDownloaded { score += 25 }
        if track.artworkURL != nil { score += 10 }
        if let album = track.album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            score += 6
        }
        if let dur = track.duration, dur > 0 { score += 4 }
        score += min(locationsCount, 10) * 2
        return score
    }

    public static func findDuplicateClusters(
        tracks: [Track],
        locationsByTrackKey: [String: [String]] = [:],
        downloadedQualities: [String: AudioQuality] = [:],
        audioInfoByTrackKey: [String: AudioTechnicalInfo] = [:],
        durationTolerance: TimeInterval = 8.0,
        minTitleSimilarity: Double = 0.84
    ) -> [DuplicateCluster] {
        var uniqueByKey: [String: Track] = [:]
        var orderedKeys: [String] = []
        for track in tracks {
            let key = "\(track.sourceId)::\(track.id)"
            if uniqueByKey[key] == nil {
                uniqueByKey[key] = track
                orderedKeys.append(key)
            }
        }

        let items: [(key: String, track: Track, normTitle: String, normArtist: String)] = orderedKeys
            .compactMap { key in
                guard let track = uniqueByKey[key] else { return nil }
                let nt = normalizedTitle(track.title)
                let na = normalizedArtist(track.artist)
                guard !nt.isEmpty, !na.isEmpty else { return nil }
                return (key, track, nt, na)
            }
            .sorted { lhs, rhs in
                if lhs.normArtist != rhs.normArtist { return lhs.normArtist < rhs.normArtist }
                if lhs.normTitle != rhs.normTitle { return lhs.normTitle < rhs.normTitle }
                return lhs.key < rhs.key
            }

        guard items.count >= 2 else { return [] }

        var parent = Array(0..<items.count)
        var reasonByPair: [Int: String] = [:]

        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root {
                root = parent[root]
            }
            var cur = x
            while parent[cur] != root {
                let next = parent[cur]
                parent[cur] = root
                cur = next
            }
            return root
        }

        func unite(_ a: Int, _ b: Int, reason: String) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb {
                let target = min(ra, rb)
                let other = max(ra, rb)
                parent[other] = target
                if reasonByPair[target] == nil {
                    reasonByPair[target] = reason
                }
            }
        }

        var exactBuckets: [String: [Int]] = [:]
        for (idx, item) in items.enumerated() {
            let sig = "\(item.normTitle)::\(item.normArtist)"
            exactBuckets[sig, default: []].append(idx)
        }
        for indices in exactBuckets.values where indices.count >= 2 {
            for i in 0..<indices.count {
                for j in (i + 1)..<indices.count {
                    let lhs = items[indices[i]]
                    let rhs = items[indices[j]]
                    let check = areFuzzyDuplicates(
                        lhs.track,
                        rhs.track,
                        durationTolerance: durationTolerance,
                        minTitleSimilarity: minTitleSimilarity
                    )
                    if check.matched {
                        unite(indices[i], indices[j], reason: check.reason)
                    }
                }
            }
        }

        var artistBuckets: [String: [Int]] = [:]
        for (idx, item) in items.enumerated() {
            let tokens = EntityDetailAggregator.splitArtistNames(item.track.artist)
                .map { TrackNormalization.stripPunctuationAndWhitespace($0.lowercased()) }
                .filter { !$0.isEmpty }
            let bucketKeys = Set(tokens + [String(item.normArtist.prefix(2))])
            for bk in bucketKeys where !bk.isEmpty {
                artistBuckets[bk, default: []].append(idx)
            }
        }
        for indices in artistBuckets.values where indices.count >= 2 {
            let capped = indices.prefix(250)
            for i in 0..<capped.count {
                for j in (i + 1)..<capped.count {
                    let aIdx = capped[i]
                    let bIdx = capped[j]
                    if find(aIdx) == find(bIdx) { continue }
                    let check = areFuzzyDuplicates(
                        items[aIdx].track,
                        items[bIdx].track,
                        durationTolerance: durationTolerance,
                        minTitleSimilarity: minTitleSimilarity
                    )
                    if check.matched {
                        unite(aIdx, bIdx, reason: check.reason)
                    }
                }
            }
        }

        var groupedIndices: [Int: [Int]] = [:]
        for idx in 0..<items.count {
            groupedIndices[find(idx), default: []].append(idx)
        }

        var clusters: [DuplicateCluster] = []
        for (root, memberIndices) in groupedIndices where memberIndices.count >= 2 {
            let candidates: [DuplicateCandidate] = memberIndices.map { idx in
                let item = items[idx]
                let dlQuality = downloadedQualities[item.key]
                let techInfo = audioInfoByTrackKey[item.key]
                let tier = TrackQualityTier.detect(
                    for: item.track,
                    downloadedQuality: dlQuality,
                    audioInfo: techInfo
                )
                let locs = locationsByTrackKey[item.key] ?? []
                let isDL = dlQuality != nil
                let score = qualityScore(
                    for: item.track,
                    qualityTier: tier,
                    isDownloaded: isDL,
                    locationsCount: locs.count
                )
                return DuplicateCandidate(
                    track: item.track,
                    qualityTier: tier,
                    qualityScore: score,
                    locations: locs,
                    isDownloaded: isDL
                )
            }.sorted { lhs, rhs in
                if lhs.qualityTier != rhs.qualityTier {
                    return lhs.qualityTier > rhs.qualityTier
                }
                if lhs.qualityScore != rhs.qualityScore {
                    return lhs.qualityScore > rhs.qualityScore
                }
                return lhs.id < rhs.id
            }

            guard let keep = candidates.first else { continue }
            let clusterId = "\(items[root].normTitle)::\(items[root].normArtist)::\(keep.id)"
            clusters.append(
                DuplicateCluster(
                    id: clusterId,
                    canonicalTitle: keep.track.title,
                    canonicalArtist: keep.track.artist,
                    matchReason: reasonByPair[root] ?? "标题与歌手一致",
                    candidates: candidates,
                    recommendedKeepId: keep.id
                )
            )
        }

        return clusters.sorted { lhs, rhs in
            if lhs.candidates.count != rhs.candidates.count {
                return lhs.candidates.count > rhs.candidates.count
            }
            return lhs.canonicalTitle.localizedCaseInsensitiveCompare(rhs.canonicalTitle) == .orderedAscending
        }
    }

    public static func scanLibrary(
        favorites: [Track],
        playlists: [(name: String, tracks: [Track])],
        localTracks: [Track] = [],
        downloadedQualities: [String: AudioQuality] = [:],
        audioInfoByTrackKey: [String: AudioTechnicalInfo] = [:],
        durationTolerance: TimeInterval = 8.0,
        minTitleSimilarity: Double = 0.84
    ) -> [DuplicateCluster] {
        var locationsByKey: [String: [String]] = [:]
        var allTracks: [Track] = []

        func register(_ track: Track, location: String) {
            let key = "\(track.sourceId)::\(track.id)"
            var list = locationsByKey[key] ?? []
            if !list.contains(location) {
                list.append(location)
                locationsByKey[key] = list
            }
            allTracks.append(track)
        }

        for t in favorites { register(t, location: "我喜欢") }
        for pl in playlists {
            for t in pl.tracks { register(t, location: "歌单：\(pl.name)") }
        }
        for t in localTracks { register(t, location: "本地音乐") }

        return findDuplicateClusters(
            tracks: allTracks,
            locationsByTrackKey: locationsByKey,
            downloadedQualities: downloadedQualities,
            audioInfoByTrackKey: audioInfoByTrackKey,
            durationTolerance: durationTolerance,
            minTitleSimilarity: minTitleSimilarity
        )
    }

    public static func planKeepHighestQualityCleanup(
        clusters: [DuplicateCluster],
        customKeepIdByCluster: [String: String] = [:]
    ) -> [DuplicateCleanupAction] {
        clusters.compactMap { cluster in
            let keepId = customKeepIdByCluster[cluster.id] ?? cluster.recommendedKeepId
            guard let keepCandidate = cluster.candidates.first(where: { $0.id == keepId }) ?? cluster.candidates.first else {
                return nil
            }
            let removeTracks = cluster.candidates
                .filter { $0.id != keepCandidate.id }
                .map(\.track)
            guard !removeTracks.isEmpty else { return nil }
            return DuplicateCleanupAction(
                clusterId: cluster.id,
                keepTrack: keepCandidate.track,
                removeTracks: removeTracks,
                keepQuality: keepCandidate.qualityTier
            )
        }
    }

    @MainActor
    @discardableResult
    public static func applyCleanup(
        actions: [DuplicateCleanupAction],
        migrateTrack: (Track, Track) -> Int
    ) -> DuplicateCleanupSummary {
        var clustersProcessed = 0
        var tracksMerged = 0
        var referencesMigrated = 0
        for action in actions {
            let before = tracksMerged
            for redundant in action.removeTracks {
                let changed = migrateTrack(redundant, action.keepTrack)
                guard changed > 0 else { continue }
                referencesMigrated += changed
                tracksMerged += 1
            }
            if tracksMerged > before { clustersProcessed += 1 }
        }
        return DuplicateCleanupSummary(
            clustersProcessed: clustersProcessed,
            tracksMergedOrRemoved: tracksMerged,
            referencesMigrated: referencesMigrated
        )
    }

    private static func levenshteinDistance(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count
        let n = b.count
        if m == 0 { return n }
        if n == 0 { return m }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return prev[n]
    }
}
