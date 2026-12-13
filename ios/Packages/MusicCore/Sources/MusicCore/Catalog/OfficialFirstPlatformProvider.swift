import Foundation

/// A `MusicSourceProvider` wrapper for a standard `PlatformCode` (`kg`, `tx`, `wy`, `kw`, `mg`, `qs`)
/// that always attempts the built-in `OfficialCatalogProvider` first, and transparently falls back
/// to the user's enabled `pluginFallbacks` whenever the official endpoint errors or returns empty.
public struct OfficialFirstPlatformProvider: MusicSourceProvider, Sendable {
    public let platform: PlatformCode
    public let official: OfficialCatalogProvider
    public let pluginFallbacks: [any MusicSourceProvider]

    public init(
        platform: PlatformCode,
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        pluginFallbacks: [any MusicSourceProvider] = []
    ) {
        self.platform = platform
        self.official = OfficialCatalogProvider(platform: platform, httpClient: httpClient)
        self.pluginFallbacks = pluginFallbacks
    }

    public var sourceId: String { official.sourceId }
    public var displayName: String { platform.displayName }

    public var capabilities: SourceCapabilities {
        var union = official.capabilities
        for p in pluginFallbacks {
            // CR3 already participates in PlaybackResolver's external chain.
            union.formUnion(p is CR3ProviderHandle ? p.capabilities.subtracting(.resolveMedia) : p.capabilities)
        }
        return union
    }

    public func resolveMedia(track: Track, quality: AudioQuality) async throws -> ResolvedMediaSource {
        var lastError: Error?
        for p in pluginFallbacks where !(p is CR3ProviderHandle) && p.capabilities.contains(.resolveMedia) {
            try Task.checkCancellation()
            do {
                return try await p.resolveMedia(track: track, quality: quality)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if official.capabilities.contains(.resolveMedia) {
            do {
                return try await official.resolveMedia(track: track, quality: quality)
            } catch is CancellationError {
                throw CancellationError()
            } catch PluginError.unsupportedCapability {
                // Keep prior plugin error if any
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PluginError.unsupportedCapability
    }

    public func fetchLyric(track: Track) async throws -> LyricPayload? {
        if let lrc = try? await official.fetchLyric(track: track), !lrc.rawLyric.isEmpty {
            return lrc
        }
        for p in pluginFallbacks where p.capabilities.contains(.lyric) {
            if let lrc = try? await p.fetchLyric(track: track), !lrc.rawLyric.isEmpty {
                return lrc
            }
        }
        return nil
    }

    public func search(query: String, page: Int, type: SearchType) async throws -> SearchPage {
        if type == .sheet {
            throw PluginError.unsupportedCapability
        }
        do {
            let res = try await official.search(query: query, page: page, type: .music)
            if !res.tracks.isEmpty { return res }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to plugins
        }

        var lastError: Error?
        var merged: [Track] = []
        var seen = Set<String>()
        var anyHasMore = false
        for p in pluginFallbacks where p.capabilities.contains(.search) {
            do {
                let res = try await p.search(query: query, page: page, type: .music)
                for t in res.tracks where seen.insert(t.resolverSongId).inserted {
                    merged.append(t)
                }
                if !res.isEnd && !res.tracks.isEmpty { anyHasMore = true }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty {
            return SearchPage(tracks: merged, isEnd: !anyHasMore)
        }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }

    public func searchSheets(query: String, page: Int) async throws -> PlaylistSearchPage {
        do {
            let res = try await official.searchSheets(query: query, page: page)
            if !res.playlists.isEmpty { return res }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to plugins
        }

        var lastError: Error?
        var merged: [RemotePlaylist] = []
        var seen = Set<String>()
        var anyHasMore = false
        for p in pluginFallbacks {
            do {
                let res = try await p.searchSheets(query: query, page: page)
                for pl in res.playlists where seen.insert(pl.id).inserted {
                    merged.append(pl)
                }
                if !res.isEnd && !res.playlists.isEmpty { anyHasMore = true }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty {
            return PlaylistSearchPage(playlists: merged, isEnd: !anyHasMore)
        }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }

    public func fetchTopLists() async throws -> [TopListGroup] {
        do {
            let groups = try await official.fetchTopLists()
            if groups.contains(where: { !$0.lists.isEmpty }) {
                return groups
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to plugins
        }

        var lastError: Error?
        var merged: [TopListGroup] = []
        var seenIds = Set<String>()
        for p in pluginFallbacks where p.capabilities.contains(.topList) {
            do {
                let groups = try await p.fetchTopLists()
                for g in groups {
                    let unique = g.lists.filter { seenIds.insert($0.id).inserted }
                    if !unique.isEmpty {
                        merged.append(TopListGroup(id: g.id, title: g.title, lists: unique))
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty { return merged }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }

    public func fetchTopListDetail(list: TopListSummary, page: Int) async throws -> PlaylistDetailPage {
        if OfficialCatalogProvider.isOfficialSourceId(list.sourceId) {
            do {
                let res = try await official.fetchTopListDetail(list: list, page: page)
                if !res.tracks.isEmpty { return res }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to plugins
            }
        }

        var lastError: Error?
        for p in pluginFallbacks where p.capabilities.contains(.topList) {
            do {
                let res = try await p.fetchTopListDetail(list: list, page: page)
                if !res.tracks.isEmpty { return res }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }

    public func fetchRecommendSheets(tag: String?, page: Int) async throws -> PlaylistSearchPage {
        do {
            let res = try await official.fetchRecommendSheets(tag: tag, page: page)
            if !res.playlists.isEmpty { return res }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to plugins
        }

        var lastError: Error?
        var merged: [RemotePlaylist] = []
        var seen = Set<String>()
        var anyHasMore = false
        for p in pluginFallbacks where p.capabilities.contains(.recommendSheets) {
            do {
                let res = try await p.fetchRecommendSheets(tag: tag, page: page)
                for item in res.playlists where seen.insert(item.id).inserted {
                    merged.append(item)
                }
                if !res.isEnd && !res.playlists.isEmpty { anyHasMore = true }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if !merged.isEmpty {
            return PlaylistSearchPage(playlists: merged, isEnd: !anyHasMore)
        }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }

    public func fetchPlaylistDetail(sheet: RemotePlaylist, page: Int) async throws -> PlaylistDetailPage {
        if OfficialCatalogProvider.isOfficialSourceId(sheet.sourceId) || sheet.platformCode == platform {
            do {
                let res = try await official.fetchPlaylistDetail(sheet: sheet, page: page)
                if !res.tracks.isEmpty { return res }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to plugins
            }
        }

        var lastError: Error?
        for p in pluginFallbacks where p.capabilities.contains(.sheetDetail) {
            do {
                let res = try await p.fetchPlaylistDetail(sheet: sheet, page: page)
                if !res.tracks.isEmpty { return res }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OfficialCatalogError.emptyResult(platform: platform)
    }
}
