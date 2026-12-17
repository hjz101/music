import Foundation

public struct CrossSourceLyricResult: Equatable, Sendable {
    public let document: LyricDocument
    public let payload: LyricPayload
    public let sourceId: String
    public let lyricScore: Int
    public let matchScore: Double

    public init(
        document: LyricDocument,
        payload: LyricPayload,
        sourceId: String,
        lyricScore: Int,
        matchScore: Double
    ) {
        self.document = document
        self.payload = payload
        self.sourceId = sourceId
        self.lyricScore = lyricScore
        self.matchScore = matchScore
    }
}

public struct CrossSourceLyricCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let sourceId: String
    public let sourceName: String
    public let matchedTrack: Track
    public let document: LyricDocument
    public let payload: LyricPayload
    public let lyricScore: Int
    public let matchScore: Double
    public let previewLines: [String]

    public init(
        sourceId: String,
        sourceName: String,
        matchedTrack: Track,
        document: LyricDocument,
        payload: LyricPayload,
        lyricScore: Int,
        matchScore: Double
    ) {
        self.id = "\(sourceId)::\(matchedTrack.id)"
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.matchedTrack = matchedTrack
        self.document = document
        self.payload = payload
        self.lyricScore = lyricScore
        self.matchScore = matchScore
        self.previewLines = Array(
            document.lines
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(2)
        )
    }
}

public enum LyricMatcher {
    private static let bracketNoiseRegex = try! NSRegularExpression(
        pattern: #"[\(\[（【《<].*?[\)\]）】》>]"#,
        options: []
    )
    private static let featSuffixRegex = try! NSRegularExpression(
        pattern: #"(?:\s*[-–—]\s*|\s+)(?:feat\.?|ft\.?|featuring)\s+.*$"#,
        options: [.caseInsensitive]
    )
    private static let artistSplitRegex = try! NSRegularExpression(
        pattern: #"\s*(?:[/、,&，;；]|feat\.?|ft\.?|featuring|\s+x\s+|\s*×\s*)\s*"#,
        options: [.caseInsensitive]
    )
    private static let nonAlnumCJKRegex = try! NSRegularExpression(
        pattern: #"[^\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}a-z0-9]"#,
        options: [.caseInsensitive]
    )

    private static let traditionalToSimplifiedTransform = StringTransform("Traditional-Simplified")

    /// Converts Traditional Chinese characters to Simplified Chinese using ICU transliteration.
    public static func toSimplified(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        return input.applyingTransform(traditionalToSimplifiedTransform, reverse: false) ?? input
    }

    /// Builds a clean search query suitable for cross-source lyric lookup.
    public static func buildSearchQuery(for track: Track) -> String {
        let cleanTitle = stripBracketAndFeat(toSimplified(track.title))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let titlePart = cleanTitle.isEmpty ? toSimplified(track.title).trimmingCharacters(in: .whitespacesAndNewlines) : cleanTitle
        let artistRaw = toSimplified(track.artist).trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerArtist = artistRaw.lowercased()
        let ignoreArtist = artistRaw.isEmpty
            || lowerArtist == "unknown"
            || lowerArtist == "unknown artist"
            || artistRaw == "未知歌手"
            || artistRaw == "群星"
        if ignoreArtist {
            return titlePart
        }
        let primaryArtist = splitArtists(artistRaw).first ?? artistRaw
        return "\(titlePart) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalizes a song title by converting to Simplified Chinese, removing version/feat brackets, and stripping punctuation.
    public static func normalizeTitle(_ raw: String) -> String {
        let simplified = toSimplified(raw)
        let stripped = stripBracketAndFeat(simplified)
        let compact = stripPunctuationAndSpaces(stripped.lowercased())
        if !compact.isEmpty {
            return compact
        }
        return stripPunctuationAndSpaces(simplified.lowercased())
    }

    /// Extracts normalized individual artist names in order.
    public static func primaryArtists(_ raw: String) -> [String] {
        let simplified = toSimplified(raw)
        return splitArtists(simplified)
            .map { stripPunctuationAndSpaces($0.lowercased()) }
            .filter { !$0.isEmpty }
    }

    /// Detects version markers (live, dj, instrumental, cover, speed) from title/album text.
    public static func detectVersionTags(_ raw: String) -> Set<String> {
        let text = toSimplified(raw).lowercased()
        var tags: Set<String> = []

        if text.contains("live") || text.contains("现场") || text.contains("演唱会") || text.contains("unplugged") {
            tags.insert("live")
        }
        if text.contains("dj") || text.contains("remix") || text.contains("电音") || text.contains("舞曲") || text.contains("mashup") {
            tags.insert("dj")
        }
        if text.contains("伴奏") || text.contains("纯音乐") || text.contains("instrumental") || text.contains("off vocal") || text.contains("karaoke") || text.contains("消音") {
            tags.insert("instrumental")
        }
        if text.contains("翻唱") || text.contains("cover") {
            tags.insert("cover")
        }
        if text.contains("加速") || text.contains("sped up") || text.contains("nightcore") || text.contains("降调") || text.contains("升调") || text.contains("0.8x") || text.contains("1.2x") {
            tags.insert("speed")
        }
        return tags
    }

    /// Scores how closely a candidate track matches the target track for lyric borrowing.
    public static func scoreCandidateTrack(target: Track, candidate: Track) -> Double {
        let targetTitle = normalizeTitle(target.title)
        let candTitle = normalizeTitle(candidate.title)
        guard !targetTitle.isEmpty, !candTitle.isEmpty else { return -100.0 }

        var score: Double = 0

        // 1. Title similarity
        if targetTitle == candTitle {
            score += 55.0
        } else if targetTitle.contains(candTitle) || candTitle.contains(targetTitle) {
            let shorter = Double(min(targetTitle.count, candTitle.count))
            let longer = Double(max(targetTitle.count, candTitle.count))
            score += 20.0 + 25.0 * (shorter / max(1.0, longer))
        } else {
            let dice = bigramDiceSimilarity(targetTitle, candTitle)
            if dice >= 0.45 {
                score += dice * 35.0
            } else {
                score -= 40.0
            }
        }

        // 2. Version-tag mismatch penalty (Live / DJ / 伴奏 / 翻唱 / 加速版)
        let targetTags = detectVersionTags("\(target.title) \(target.album ?? "")")
        let candTags = detectVersionTags("\(candidate.title) \(candidate.album ?? "")")
        if targetTags != candTags {
            score -= 35.0
        }

        // 3. Artist similarity with strict primary-artist mismatch penalty (-30.0)
        let targetArtists = primaryArtists(target.artist)
        let candArtists = primaryArtists(candidate.artist)
        if !targetArtists.isEmpty && !candArtists.isEmpty {
            let targetSet = Set(targetArtists)
            let candSet = Set(candArtists)
            let shared = targetSet.intersection(candSet)
            if !shared.isEmpty {
                score += 30.0
                if targetArtists.first == candArtists.first {
                    score += 5.0
                }
            } else if targetArtists.contains(where: { ta in candArtists.contains { ca in ta.contains(ca) || ca.contains(ta) } }) {
                score += 20.0
            } else {
                score -= 30.0
            }
        }

        // 4. Dynamic duration tolerance: min(12.0, max(3.5, targetDur * 0.045))
        if let targetDur = target.duration, let candDur = candidate.duration, targetDur > 10, candDur > 10 {
            let tolerance = min(12.0, max(3.5, targetDur * 0.045))
            let diff = abs(targetDur - candDur)
            if diff <= tolerance {
                score += 15.0 * (1.0 - diff / (tolerance * 2.0))
            } else if diff <= tolerance * 2.5 {
                score -= 10.0
            } else {
                score -= 25.0
            }
        }

        return score
    }

    /// Scores lyric document richness:
    /// - Missing/empty: 0
    /// - Unsynced plain text: 20...50
    /// - Sparse synced (< 4 lines): up to 60
    /// - Synced LRC: 80...100 (+10 if bilingual translation)
    /// - Word-timed (YRC/QRC/enhanced LRC): 115...145
    public static func scoreLyricDocument(_ doc: LyricDocument?) -> Int {
        guard let doc, !doc.lines.isEmpty else { return 0 }
        let lineCount = doc.lines.count
        guard doc.isSynced else {
            return min(50, 20 + lineCount)
        }
        if lineCount < 4 {
            return min(60, 40 + lineCount * 5)
        }
        var score = 80 + min(20, lineCount)
        if doc.hasTranslation {
            score += 10
        }
        if doc.hasWordTiming {
            score += 35
        }
        return score
    }

    /// Searches other enabled catalog providers concurrently to rescue missing or low-scoring lyrics.
    public static func findBestCrossSourceLyric(
        for track: Track,
        providers: [any MusicSourceProvider],
        currentBestScore: Int = 0,
        maxProviders: Int = 4,
        minimumTrackScore: Double = 45.0
    ) async -> CrossSourceLyricResult? {
        let query = buildSearchQuery(for: track)
        guard !query.isEmpty else { return nil }

        let candidates = providers.filter { provider in
            provider.sourceId != track.sourceId
                && provider.capabilities.contains(.search)
                && provider.capabilities.contains(.lyric)
        }.prefix(maxProviders)

        guard !candidates.isEmpty else { return nil }

        return await withTaskGroup(of: CrossSourceLyricResult?.self, returning: CrossSourceLyricResult?.self) { group in
            for provider in candidates {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    guard let page = try? await provider.search(query: query, page: 1, type: .music),
                          !page.tracks.isEmpty,
                          !Task.isCancelled else {
                        return nil
                    }

                    let ranked = page.tracks
                        .map { (track: $0, score: scoreCandidateTrack(target: track, candidate: $0)) }
                        .filter { $0.score >= minimumTrackScore }
                        .sorted { $0.score > $1.score }

                    for item in ranked.prefix(2) {
                        guard !Task.isCancelled else { return nil }
                        guard let payload = try? await provider.fetchLyric(track: item.track),
                              !payload.rawLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            continue
                        }
                        let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
                        let docScore = scoreLyricDocument(doc)
                        if docScore > currentBestScore {
                            return CrossSourceLyricResult(
                                document: doc,
                                payload: payload,
                                sourceId: provider.sourceId,
                                lyricScore: docScore,
                                matchScore: item.score
                            )
                        }
                    }
                    return nil
                }
            }

            var best: CrossSourceLyricResult?
            for await result in group {
                guard let result else { continue }
                if let existing = best {
                    if result.lyricScore > existing.lyricScore
                        || (result.lyricScore == existing.lyricScore && result.matchScore > existing.matchScore) {
                        best = result
                    }
                } else {
                    best = result
                }
            }
            return best
        }
    }

    /// Searches enabled catalog providers concurrently and returns all usable lyric candidates
    /// ranked by lyric richness and track match score for manual cross-source lyric picking.
    public static func searchCrossSourceLyricCandidates(
        for track: Track,
        providers: [any MusicSourceProvider],
        maxProviders: Int = 6,
        minimumTrackScore: Double = 35.0
    ) async -> [CrossSourceLyricCandidate] {
        let query = buildSearchQuery(for: track)
        guard !query.isEmpty else { return [] }

        let eligible = providers.filter { provider in
            provider.capabilities.contains(.search) && provider.capabilities.contains(.lyric)
        }.prefix(maxProviders)

        guard !eligible.isEmpty else { return [] }

        return await withTaskGroup(of: [CrossSourceLyricCandidate].self, returning: [CrossSourceLyricCandidate].self) { group in
            for provider in eligible {
                group.addTask {
                    guard !Task.isCancelled else { return [] }
                    guard let page = try? await provider.search(query: query, page: 1, type: .music),
                          !page.tracks.isEmpty,
                          !Task.isCancelled else {
                        return []
                    }

                    let ranked = page.tracks
                        .map { (track: $0, score: scoreCandidateTrack(target: track, candidate: $0)) }
                        .filter { $0.score >= minimumTrackScore }
                        .sorted { $0.score > $1.score }

                    var found: [CrossSourceLyricCandidate] = []
                    for item in ranked.prefix(2) {
                        guard !Task.isCancelled else { break }
                        guard let payload = try? await provider.fetchLyric(track: item.track),
                              !payload.rawLyric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            continue
                        }
                        let doc = LRCParser.parse(lyric: payload.rawLyric, translation: payload.translation)
                        let docScore = scoreLyricDocument(doc)
                        guard docScore > 0 else { continue }
                        found.append(
                            CrossSourceLyricCandidate(
                                sourceId: provider.sourceId,
                                sourceName: provider.displayName,
                                matchedTrack: item.track,
                                document: doc,
                                payload: payload,
                                lyricScore: docScore,
                                matchScore: item.score
                            )
                        )
                    }
                    return found
                }
            }

            var all: [CrossSourceLyricCandidate] = []
            var seenIds = Set<String>()
            for await batch in group {
                for cand in batch where seenIds.insert(cand.id).inserted {
                    all.append(cand)
                }
            }
            return all.sorted { lhs, rhs in
                if lhs.lyricScore != rhs.lyricScore { return lhs.lyricScore > rhs.lyricScore }
                return lhs.matchScore > rhs.matchScore
            }
        }
    }

    /// Searches other enabled catalog providers concurrently to find the highest-scoring
    /// matching alternate track for seamless cross-source playback failover.
    public static func findBestCrossSourceTrack(
        for track: Track,
        providers: [any MusicSourceProvider],
        maxProviders: Int = 4,
        minimumTrackScore: Double = 60.0
    ) async -> Track? {
        let query = buildSearchQuery(for: track)
        guard !query.isEmpty else { return nil }

        let candidates = providers.filter { provider in
            provider.sourceId != track.sourceId
                && provider.capabilities.contains(.search)
        }.prefix(maxProviders)

        guard !candidates.isEmpty else { return nil }

        return await withTaskGroup(of: (track: Track, score: Double)?.self, returning: Track?.self) { group in
            for provider in candidates {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    guard let page = try? await provider.search(query: query, page: 1, type: .music),
                          !page.tracks.isEmpty,
                          !Task.isCancelled else {
                        return nil
                    }
                    return page.tracks
                        .map { (track: $0, score: scoreCandidateTrack(target: track, candidate: $0)) }
                        .filter { $0.score >= minimumTrackScore }
                        .max { $0.score < $1.score }
                }
            }

            var best: (track: Track, score: Double)?
            for await item in group {
                guard let item else { continue }
                if let existing = best {
                    if item.score > existing.score {
                        best = item
                    }
                } else {
                    best = item
                }
            }
            return best?.track
        }
    }

    // MARK: - Private Helpers

    private static func stripBracketAndFeat(_ input: String) -> String {
        let ns1 = input as NSString
        let noBrackets = bracketNoiseRegex.stringByReplacingMatches(
            in: input,
            options: [],
            range: NSRange(location: 0, length: ns1.length),
            withTemplate: " "
        )
        let ns2 = noBrackets as NSString
        return featSuffixRegex.stringByReplacingMatches(
            in: noBrackets,
            options: [],
            range: NSRange(location: 0, length: ns2.length),
            withTemplate: ""
        )
    }

    private static func splitArtists(_ input: String) -> [String] {
        let ns = input as NSString
        let replaced = artistSplitRegex.stringByReplacingMatches(
            in: input,
            options: [],
            range: NSRange(location: 0, length: ns.length),
            withTemplate: "\u{001F}"
        )
        return replaced
            .components(separatedBy: "\u{001F}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func stripPunctuationAndSpaces(_ input: String) -> String {
        let ns = input as NSString
        return nonAlnumCJKRegex.stringByReplacingMatches(
            in: input,
            options: [],
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
    }

    private static func bigramDiceSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs)
        let b = Array(rhs)
        guard a.count >= 2, b.count >= 2 else {
            return lhs == rhs ? 1.0 : 0.0
        }
        var aCounts: [String: Int] = [:]
        for i in 0..<(a.count - 1) {
            let bg = String([a[i], a[i + 1]])
            aCounts[bg, default: 0] += 1
        }
        var intersection = 0
        for i in 0..<(b.count - 1) {
            let bg = String([b[i], b[i + 1]])
            if let c = aCounts[bg], c > 0 {
                intersection += 1
                aCounts[bg] = c - 1
            }
        }
        return Double(2 * intersection) / Double((a.count - 1) + (b.count - 1))
    }
}
