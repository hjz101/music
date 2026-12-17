import Foundation

public struct RoamRadioResult: Equatable, Sendable {
    public let tracks: [Track]
    public let topFavoriteCount: Int
    public let forgottenFavoriteCount: Int
    public let discoveryCount: Int

    public init(
        tracks: [Track],
        topFavoriteCount: Int,
        forgottenFavoriteCount: Int,
        discoveryCount: Int
    ) {
        self.tracks = tracks
        self.topFavoriteCount = topFavoriteCount
        self.forgottenFavoriteCount = forgottenFavoriteCount
        self.discoveryCount = discoveryCount
    }
}

/// Builds a ~30-track "遗珠漫游电台" mix combining:
/// - ~50% top-played favorites
/// - ~30% forgotten favorites (never played or dormant > 30 days)
/// - ~20% local / same-artist discovery tracks
public enum RoamRadioBuilder {
    public static func buildMix(
        favorites: [Track],
        discoveryPool: [Track],
        lastPlayedByKey: [String: Date],
        playCountByKey: [String: Int],
        excludedPredicate: ((Track) -> Bool)? = nil,
        limit: Int = 30,
        dormantDays: Int = 30,
        now: Date = Date()
    ) -> RoamRadioResult {
        let clampedLimit = max(1, limit)
        let dormantCutoff = now.addingTimeInterval(-TimeInterval(max(1, dormantDays)) * 86_400)

        func keyOf(_ track: Track) -> String {
            "\(track.sourceId)::\(track.id)"
        }

        func isAllowed(_ track: Track) -> Bool {
            !(excludedPredicate?(track) ?? false)
        }

        // Deduplicate favorites
        var seenFav = Set<String>()
        let cleanFavorites = favorites.filter { track in
            isAllowed(track) && seenFav.insert(keyOf(track)).inserted
        }

        // Split favorites into dormant/never-played vs active
        let forgottenCandidates: [Track] = cleanFavorites
            .filter { track in
                let key = keyOf(track)
                guard let lastPlayed = lastPlayedByKey[key] else { return true }
                return lastPlayed < dormantCutoff
            }
            .sorted { lhs, rhs in
                let ld = lastPlayedByKey[keyOf(lhs)] ?? .distantPast
                let rd = lastPlayedByKey[keyOf(rhs)] ?? .distantPast
                return ld < rd
            }

        let topCandidates: [Track] = cleanFavorites
            .sorted { lhs, rhs in
                let lc = playCountByKey[keyOf(lhs)] ?? 0
                let rc = playCountByKey[keyOf(rhs)] ?? 0
                if lc != rc { return lc > rc }
                let ld = lastPlayedByKey[keyOf(lhs)] ?? .distantPast
                let rd = lastPlayedByKey[keyOf(rhs)] ?? .distantPast
                return ld > rd
            }

        // Build discovery pool preferring artists from favorites
        let favoriteArtists: Set<String> = Set(
            cleanFavorites
                .map { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != "未知歌手" && $0 != "unknown" }
        )

        var seenDisc = seenFav
        var sameArtistDiscovery: [Track] = []
        var generalDiscovery: [Track] = []
        for track in discoveryPool where isAllowed(track) {
            let key = keyOf(track)
            guard seenDisc.insert(key).inserted else { continue }
            let normArtist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if favoriteArtists.contains(normArtist) {
                sameArtistDiscovery.append(track)
            } else {
                generalDiscovery.append(track)
            }
        }
        let orderedDiscovery = sameArtistDiscovery + generalDiscovery

        // Target quotas: 50% top favorites, 30% forgotten favorites, 20% discovery
        let targetForgotten = Int((Double(clampedLimit) * 0.30).rounded())
        let targetDiscovery = Int((Double(clampedLimit) * 0.20).rounded())
        let targetTop = max(1, clampedLimit - targetForgotten - targetDiscovery)

        var pickedKeys = Set<String>()
        var pickedTop: [Track] = []
        var pickedForgotten: [Track] = []
        var pickedDiscovery: [Track] = []

        // Pick forgotten first so dormant gems aren't cannibalized by top-played
        for track in forgottenCandidates where pickedForgotten.count < targetForgotten {
            if pickedKeys.insert(keyOf(track)).inserted {
                pickedForgotten.append(track)
            }
        }
        for track in topCandidates where pickedTop.count < targetTop {
            if pickedKeys.insert(keyOf(track)).inserted {
                pickedTop.append(track)
            }
        }
        for track in orderedDiscovery where pickedDiscovery.count < targetDiscovery {
            if pickedKeys.insert(keyOf(track)).inserted {
                pickedDiscovery.append(track)
            }
        }

        // Backfill any unused quota from remaining pools
        func remainingSlots() -> Int {
            max(0, clampedLimit - (pickedTop.count + pickedForgotten.count + pickedDiscovery.count))
        }
        if remainingSlots() > 0 {
            for track in topCandidates where remainingSlots() > 0 {
                if pickedKeys.insert(keyOf(track)).inserted {
                    pickedTop.append(track)
                }
            }
        }
        if remainingSlots() > 0 {
            for track in forgottenCandidates where remainingSlots() > 0 {
                if pickedKeys.insert(keyOf(track)).inserted {
                    pickedForgotten.append(track)
                }
            }
        }
        if remainingSlots() > 0 {
            for track in orderedDiscovery where remainingSlots() > 0 {
                if pickedKeys.insert(keyOf(track)).inserted {
                    pickedDiscovery.append(track)
                }
            }
        }

        // Interleave buckets (2 top -> 1 forgotten -> 1 discovery) for natural radio pacing
        var interleaved: [Track] = []
        interleaved.reserveCapacity(pickedTop.count + pickedForgotten.count + pickedDiscovery.count)
        var tIdx = 0
        var fIdx = 0
        var dIdx = 0
        while tIdx < pickedTop.count || fIdx < pickedForgotten.count || dIdx < pickedDiscovery.count {
            for _ in 0..<2 where tIdx < pickedTop.count {
                interleaved.append(pickedTop[tIdx])
                tIdx += 1
            }
            if fIdx < pickedForgotten.count {
                interleaved.append(pickedForgotten[fIdx])
                fIdx += 1
            }
            if dIdx < pickedDiscovery.count {
                interleaved.append(pickedDiscovery[dIdx])
                dIdx += 1
            }
        }

        return RoamRadioResult(
            tracks: interleaved,
            topFavoriteCount: pickedTop.count,
            forgottenFavoriteCount: pickedForgotten.count,
            discoveryCount: pickedDiscovery.count
        )
    }
}
