import Foundation

public enum CatalogDataOrigin: Equatable, Sendable {
    case official
    case plugin(displayName: String)

    public var badgeText: String {
        switch self {
        case .official: return "官方数据"
        case .plugin(let name): return "插件回退 · \(name)"
        }
    }

    public var isOfficial: Bool {
        if case .official = self { return true }
        return false
    }
}

public struct CatalogFetchResult<Value: Sendable>: Sendable {
    public let value: Value
    public let origin: CatalogDataOrigin

    public init(value: Value, origin: CatalogDataOrigin) {
        self.value = value
        self.origin = origin
    }
}

public struct FeaturedChartPreview: Identifiable, Sendable {
    public let summary: TopListSummary
    public let previewTracks: [Track]
    public let origin: CatalogDataOrigin

    public var id: String { "\(summary.sourceId)::\(summary.id)" }

    public init(summary: TopListSummary, previewTracks: [Track], origin: CatalogDataOrigin) {
        self.summary = summary
        self.previewTracks = previewTracks
        self.origin = origin
    }
}

public struct PlatformPortalSnapshot: Sendable {
    public let platform: PlatformCode
    public let daily30Tracks: [Track]
    public let featuredCharts: [FeaturedChartPreview]
    public let topListGroups: [TopListGroup]
    public let freshTracks: [Track]
    public let newAlbums: [OfficialAlbumSummary]
    public let recommendPlaylists: [RemotePlaylist]
    public let primaryOrigin: CatalogDataOrigin?
    public let fetchedAt: Date

    public var isEmpty: Bool {
        daily30Tracks.isEmpty && topListGroups.isEmpty && freshTracks.isEmpty && recommendPlaylists.isEmpty
    }

    public init(
        platform: PlatformCode,
        daily30Tracks: [Track],
        featuredCharts: [FeaturedChartPreview],
        topListGroups: [TopListGroup],
        freshTracks: [Track],
        newAlbums: [OfficialAlbumSummary],
        recommendPlaylists: [RemotePlaylist],
        primaryOrigin: CatalogDataOrigin?,
        fetchedAt: Date = Date()
    ) {
        self.platform = platform
        self.daily30Tracks = daily30Tracks
        self.featuredCharts = featuredCharts
        self.topListGroups = topListGroups
        self.freshTracks = freshTracks
        self.newAlbums = newAlbums
        self.recommendPlaylists = recommendPlaylists
        self.primaryOrigin = primaryOrigin
        self.fetchedAt = fetchedAt
    }
}

/// Official-first, plugin-fallback catalog coordinator for all platforms (KG, TX, WY, KW, MG, QS).
///
/// Resolution order for every section (charts, chart tracks, fresh songs, playlists, playlist details, search):
/// 1. Try built-in `OfficialCatalogProvider` for `platform` first by default.
/// 2. Whenever the official request fails (network error, HTTP block, signature guard, or empty list),
///    automatically fall back to matching enabled `pluginProviders` in user priority order.
public actor OfficialCatalogService {
    public static let shared = OfficialCatalogService()

    private let httpClient: any HTTPBridgeClient
    private let cacheTTL: TimeInterval
    private var snapshotCache: [String: (sources: [String], snapshot: PlatformPortalSnapshot)] = [:]

    public init(
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        cacheTTL: TimeInterval = 300
    ) {
        self.httpClient = httpClient
        self.cacheTTL = cacheTTL
    }

    public func clearCache(for platform: PlatformCode? = nil) {
        if let platform {
            snapshotCache.removeValue(forKey: platform.code)
        } else {
            snapshotCache.removeAll()
        }
    }

    // MARK: - Portal One-Shot Loader

    public func loadPortalSnapshot(
        platform: PlatformCode,
        pluginProviders: [any MusicSourceProvider],
        date: Date = Date(),
        forceRefresh: Bool = false
    ) async -> PlatformPortalSnapshot {
        let sourceIds = pluginProviders.map(\.sourceId)
        if !forceRefresh,
           let cached = snapshotCache[platform.code],
           cached.sources == sourceIds,
           date.timeIntervalSince(cached.snapshot.fetchedAt) < cacheTTL {
            return cached.snapshot
        }

        async let topListsResult = fetchTopLists(platform: platform, pluginProviders: pluginProviders)
        async let playlistsResult = fetchRecommendSheets(platform: platform, tag: nil, page: 1, pluginProviders: pluginProviders)
        async let freshResult = fetchFreshTracks(platform: platform, pluginProviders: pluginProviders)
        async let albumsResult = fetchNewAlbums(platform: platform)

        let topLists = await topListsResult
        let playlists = await playlistsResult
        let fresh = await freshResult
        let albums = await albumsResult

        let allLists = topLists?.value.flatMap(\.lists) ?? []
        let topTwoLists = Array(allLists.prefix(2))

        let featuredDetails: [(Int, FeaturedChartPreview, [Track])] = await withTaskGroup(
            of: (Int, FeaturedChartPreview, [Track])?.self
        ) { group in
            for (index, summary) in topTwoLists.enumerated() {
                group.addTask {
                    let detail = await self.fetchTopListDetail(
                        platform: platform,
                        list: summary,
                        page: 1,
                        pluginProviders: pluginProviders
                    )
                    let tracks = detail?.value.tracks ?? []
                    let preview = FeaturedChartPreview(
                        summary: summary,
                        previewTracks: Array(tracks.prefix(3)),
                        origin: detail?.origin ?? topLists?.origin ?? .official
                    )
                    return (index, preview, tracks)
                }
            }
            var collected: [(Int, FeaturedChartPreview, [Track])] = []
            for await item in group {
                if let item { collected.append(item) }
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        let featuredCharts = featuredDetails.map(\.1)
        let chartFullTracks = featuredDetails.flatMap(\.2)

        // Fresh tracks ("今天，听点新鲜的"): prefer dedicated new songs, else chart / playlist tracks
        var resolvedFreshTracks: [Track] = {
            if let f = fresh?.value, !f.isEmpty {
                return deduplicateTracks(f)
            }
            return deduplicateTracks(chartFullTracks)
        }()

        // If charts + new songs were both empty, try first recommended playlist or search "热歌"
        if resolvedFreshTracks.isEmpty, let firstSheet = playlists?.value.playlists.first {
            if let sheetDetail = await fetchPlaylistDetail(
                platform: platform,
                sheet: firstSheet,
                page: 1,
                pluginProviders: pluginProviders
            ) {
                resolvedFreshTracks = deduplicateTracks(sheetDetail.value.tracks)
            }
        }
        if resolvedFreshTracks.isEmpty {
            if let searched = await search(
                platform: platform,
                query: "热歌",
                page: 1,
                pluginProviders: pluginProviders
            ) {
                resolvedFreshTracks = deduplicateTracks(searched.value.tracks)
            }
        }

        // Deterministic Daily 30 pool combining chart tracks + fresh tracks
        let combinedPool = deduplicateTracks(chartFullTracks + resolvedFreshTracks)
        let daily30 = Self.buildDaily30(from: combinedPool, platform: platform, date: date)

        let primaryOrigin: CatalogDataOrigin? = {
            if topLists?.origin.isOfficial == true
                || fresh?.origin.isOfficial == true
                || playlists?.origin.isOfficial == true {
                return .official
            }
            return topLists?.origin ?? fresh?.origin ?? playlists?.origin
        }()

        let snapshot = PlatformPortalSnapshot(
            platform: platform,
            daily30Tracks: daily30,
            featuredCharts: featuredCharts,
            topListGroups: topLists?.value ?? [],
            freshTracks: resolvedFreshTracks,
            newAlbums: albums ?? [],
            recommendPlaylists: playlists?.value.playlists ?? [],
            primaryOrigin: primaryOrigin,
            fetchedAt: date
        )
        if !snapshot.isEmpty {
            snapshotCache[platform.code] = (sourceIds, snapshot)
        }
        return snapshot
    }

    // MARK: - Official-First, Plugin-Fallback Endpoints

    public func fetchTopLists(
        platform: PlatformCode,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<[TopListGroup]>? {
        let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        if let groups = try? await official.fetchTopLists(), groups.contains(where: { !$0.lists.isEmpty }) {
            return CatalogFetchResult(value: groups, origin: .official)
        }
        var merged: [TopListGroup] = []
        var seenIds = Set<String>()
        var matchedPluginName: String?
        for provider in pluginProviders where provider.capabilities.contains(.topList) {
            if let groups = try? await provider.fetchTopLists() {
                for g in groups {
                    let unique = g.lists.filter { seenIds.insert($0.id).inserted }
                    if !unique.isEmpty {
                        merged.append(TopListGroup(id: g.id, title: g.title, lists: unique))
                        if matchedPluginName == nil { matchedPluginName = provider.displayName }
                    }
                }
            }
        }
        guard !merged.isEmpty else { return nil }
        return CatalogFetchResult(
            value: merged,
            origin: .plugin(displayName: matchedPluginName ?? "插件")
        )
    }

    public func fetchTopListDetail(
        platform: PlatformCode,
        list: TopListSummary,
        page: Int = 1,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<PlaylistDetailPage>? {
        if OfficialCatalogProvider.isOfficialSourceId(list.sourceId) {
            let targetPlatform = OfficialCatalogProvider.platform(forOfficialSourceId: list.sourceId) ?? platform
            let official = OfficialCatalogProvider(platform: targetPlatform, httpClient: httpClient)
            if let detail = try? await official.fetchTopListDetail(list: list, page: page), !detail.tracks.isEmpty {
                return CatalogFetchResult(value: detail, origin: .official)
            }
        }
        let ordered = prioritizedProviders(matchingSourceId: list.sourceId, in: pluginProviders)
        for provider in ordered where provider.capabilities.contains(.topList) {
            if let detail = try? await provider.fetchTopListDetail(list: list, page: page), !detail.tracks.isEmpty {
                return CatalogFetchResult(value: detail, origin: .plugin(displayName: provider.displayName))
            }
        }
        // Final fallback: if a plugin chart failed, try official chart matching by title or ID
        if !OfficialCatalogProvider.isOfficialSourceId(list.sourceId) {
            let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
            if let detail = try? await official.fetchTopListDetail(list: list, page: page), !detail.tracks.isEmpty {
                return CatalogFetchResult(value: detail, origin: .official)
            }
        }
        return nil
    }

    public func fetchRecommendSheets(
        platform: PlatformCode,
        tag: String? = nil,
        page: Int = 1,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<PlaylistSearchPage>? {
        let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        if let result = try? await official.fetchRecommendSheets(tag: tag, page: page), !result.playlists.isEmpty {
            return CatalogFetchResult(value: result, origin: .official)
        }
        for provider in pluginProviders where provider.capabilities.contains(.recommendSheets) {
            if let result = try? await provider.fetchRecommendSheets(tag: tag, page: page), !result.playlists.isEmpty {
                return CatalogFetchResult(value: result, origin: .plugin(displayName: provider.displayName))
            }
        }
        for provider in pluginProviders {
            if let searched = try? await provider.searchSheets(query: tag ?? "精选", page: page), !searched.playlists.isEmpty {
                return CatalogFetchResult(value: searched, origin: .plugin(displayName: provider.displayName))
            }
        }
        return nil
    }

    public func fetchPlaylistDetail(
        platform: PlatformCode,
        sheet: RemotePlaylist,
        page: Int = 1,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<PlaylistDetailPage>? {
        let targetPlatform = sheet.platformCode
            ?? OfficialCatalogProvider.platform(forOfficialSourceId: sheet.sourceId)
            ?? platform
        if OfficialCatalogProvider.isOfficialSourceId(sheet.sourceId) || sheet.platformCode != nil {
            let official = OfficialCatalogProvider(platform: targetPlatform, httpClient: httpClient)
            if let detail = try? await official.fetchPlaylistDetail(sheet: sheet, page: page), !detail.tracks.isEmpty {
                return CatalogFetchResult(value: detail, origin: .official)
            }
        }
        let ordered = prioritizedProviders(matchingSourceId: sheet.sourceId, in: pluginProviders)
        for provider in ordered where provider.capabilities.contains(.sheetDetail) {
            if let detail = try? await provider.fetchPlaylistDetail(sheet: sheet, page: page), !detail.tracks.isEmpty {
                return CatalogFetchResult(value: detail, origin: .plugin(displayName: provider.displayName))
            }
        }
        return nil
    }

    public func fetchFreshTracks(
        platform: PlatformCode,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<[Track]>? {
        let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        if let tracks = try? await official.fetchNewSongs(), !tracks.isEmpty {
            return CatalogFetchResult(value: deduplicateTracks(tracks), origin: .official)
        }
        for provider in pluginProviders where provider.capabilities.contains(.topList) {
            if let groups = try? await provider.fetchTopLists(),
               let charts = Optional(groups.flatMap(\.lists)), !charts.isEmpty {
                let candidate = charts.first(where: { $0.title.contains("新") }) ?? charts[0]
                if let detail = try? await provider.fetchTopListDetail(list: candidate, page: 1), !detail.tracks.isEmpty {
                    return CatalogFetchResult(
                        value: deduplicateTracks(detail.tracks),
                        origin: .plugin(displayName: provider.displayName)
                    )
                }
            }
        }
        return nil
    }

    public func fetchNewAlbums(platform: PlatformCode) async -> [OfficialAlbumSummary]? {
        let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        return try? await official.fetchNewAlbums()
    }

    public func fetchAlbumTracks(
        album: OfficialAlbumSummary,
        pluginProviders: [any MusicSourceProvider]
    ) async -> [Track] {
        let official = OfficialCatalogProvider(platform: album.platformCode, httpClient: httpClient)
        if let tracks = try? await official.fetchAlbumTracks(album: album), !tracks.isEmpty {
            return deduplicateTracks(tracks)
        }
        // Fallback: search album title + artist via official or plugin search
        if let searched = await search(
            platform: album.platformCode,
            query: "\(album.title) \(album.artist)",
            page: 1,
            pluginProviders: pluginProviders
        ) {
            return searched.value.tracks
        }
        return []
    }

    public func search(
        platform: PlatformCode,
        query: String,
        page: Int = 1,
        pluginProviders: [any MusicSourceProvider]
    ) async -> CatalogFetchResult<SearchPage>? {
        let official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        if let result = try? await official.search(query: query, page: page, type: .music), !result.tracks.isEmpty {
            return CatalogFetchResult(
                value: SearchPage(tracks: deduplicateTracks(result.tracks), isEnd: result.isEnd),
                origin: .official
            )
        }
        var merged: [Track] = []
        var anyHasMore = false
        var matchedPlugin: String?
        for provider in pluginProviders where provider.capabilities.contains(.search) {
            if let result = try? await provider.search(query: query, page: page, type: .music), !result.tracks.isEmpty {
                merged.append(contentsOf: result.tracks)
                if !result.isEnd { anyHasMore = true }
                if matchedPlugin == nil { matchedPlugin = provider.displayName }
            }
        }
        let deduped = deduplicateTracks(merged)
        guard !deduped.isEmpty else { return nil }
        return CatalogFetchResult(
            value: SearchPage(tracks: deduped, isEnd: !anyHasMore),
            origin: .plugin(displayName: matchedPlugin ?? "插件")
        )
    }

    // MARK: - Helpers

    private func prioritizedProviders(
        matchingSourceId sourceId: String,
        in providers: [any MusicSourceProvider]
    ) -> [any MusicSourceProvider] {
        let exact = providers.filter { $0.sourceId == sourceId }
        let rest = providers.filter { $0.sourceId != sourceId }
        return exact + rest
    }

    private func deduplicateTracks(_ tracks: [Track]) -> [Track] {
        var seen: Set<String> = []
        var result: [Track] = []
        result.reserveCapacity(tracks.count)
        for track in tracks {
            let key = "\(track.platformCode?.code ?? track.sourceId)::\(track.resolverSongId)"
            if seen.insert(key).inserted {
                result.append(track)
            }
        }
        return result
    }

    /// Deterministically selects up to 30 tracks per calendar day & platform so "每日 30 首"
    /// stays stable throughout the day and refreshes automatically after midnight.
    public static func buildDaily30(from pool: [Track], platform: PlatformCode, date: Date = Date()) -> [Track] {
        guard !pool.isEmpty else { return [] }
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let dayKey = "\(comps.year ?? 2026)-\(comps.month ?? 1)-\(comps.day ?? 1)-\(platform.code)"
        var state: UInt64 = 14695981039346656037
        for byte in dayKey.utf8 {
            state ^= UInt64(byte)
            state &*= 1099511628211
        }
        var shuffled = pool
        if shuffled.count > 1 {
            for i in stride(from: shuffled.count - 1, through: 1, by: -1) {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let j = Int(state % UInt64(i + 1))
                shuffled.swapAt(i, j)
            }
        }
        return Array(shuffled.prefix(30))
    }
}
