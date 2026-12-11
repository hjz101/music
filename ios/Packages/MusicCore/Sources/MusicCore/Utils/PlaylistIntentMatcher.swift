import Foundation

public struct PlaylistMatchCandidate: Equatable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Deterministic fuzzy matcher used by Siri / Shortcuts `PlayNamedPlaylistIntent`.
public enum PlaylistIntentMatcher {
    public static func bestMatch(
        named query: String,
        in candidates: [PlaylistMatchCandidate]
    ) -> PlaylistMatchCandidate? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty, !candidates.isEmpty else { return nil }

        // 1. Exact case-insensitive match
        if let exact = candidates.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle
        }) {
            return exact
        }
        // 2. Prefix match (prefer shortest name for closest match)
        let prefixMatches = candidates.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(needle)
        }
        if let bestPrefix = prefixMatches.min(by: { $0.name.count < $1.name.count }) {
            return bestPrefix
        }
        // 3. Substring match (prefer shortest name)
        let substringMatches = candidates.filter {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains(needle)
        }
        if let bestSub = substringMatches.min(by: { $0.name.count < $1.name.count }) {
            return bestSub
        }
        return nil
    }
}
