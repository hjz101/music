package com.hjz101.music.catalog

import com.hjz101.music.curation.ArtistDiscographyTimeline
import com.hjz101.music.curation.TrackMetadataAndSocialService
import com.hjz101.music.lyrics.AmllLyricProvider
import com.hjz101.music.lyrics.TtmlLyricParser
import com.hjz101.music.lyrics.YrcAndKrcParser
import com.hjz101.music.model.CatalogOrigin
import com.hjz101.music.model.FeaturedChartPreview
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.PlatformPortalSnapshot
import com.hjz101.music.model.RemotePlaylist
import com.hjz101.music.model.TopListSummary
import com.hjz101.music.model.Track
import com.hjz101.music.storage.PluginRepository
import kotlinx.coroutines.CancellationException
import java.util.Calendar
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs

/**
 * Multi-platform catalog coordinator using an Official-First strategy:
 * fetches official public catalog/lyrics data first across all 6 platforms
 * (kg, tx, wy, kw, mg, qs) and automatically falls back to installed
 * CR3 / MusicFree plugins on failure or empty results.
 */
class CatalogService(
    private val pluginRepository: PluginRepository,
    private val officialCatalog: OfficialCatalogService = OfficialCatalogService(),
    private val amllLyricProvider: AmllLyricProvider? = null
) {
    private val portalCache = ConcurrentHashMap<String, PlatformPortalSnapshot>()
    private val topListTrackCache = ConcurrentHashMap<String, List<Track>>()
    private val sheetTrackCache = ConcurrentHashMap<String, List<Track>>()

    companion object {
        private const val CACHE_TTL_MS = 5 * 60 * 1000L

        private val platformSeedQueries = mapOf(
            "tx" to listOf("华语热歌", "流行精选"),
            "wy" to listOf("独立民谣", "深夜电台"),
            "kg" to listOf("飙升热歌", "华语金曲"),
            "kw" to listOf("无损经典", "车载金曲"),
            "mg" to listOf("现场金曲", "华语新歌"),
            "qs" to listOf("氛围轻音乐", "热门精选")
        )

        fun buildDaily30(pool: List<Track>, platformCode: String): List<Track> {
            if (pool.isEmpty()) return emptyList()
            val cal = Calendar.getInstance()
            val dayKey = "${cal.get(Calendar.YEAR)}-${cal.get(Calendar.MONTH) + 1}-${cal.get(Calendar.DAY_OF_MONTH)}-$platformCode"
            var state = 0xcbf29ce484222325uL
            for (b in dayKey.toByteArray(Charsets.UTF_8)) {
                state = state xor (b.toUByte().toULong())
                state *= 0x100000001b3uL
            }
            val shuffled = pool.toMutableList()
            for (i in shuffled.lastIndex downTo 1) {
                state = state * 6364136223846793005uL + 1442695040888963407uL
                val j = (state % (i + 1).toULong()).toInt()
                val tmp = shuffled[i]
                shuffled[i] = shuffled[j]
                shuffled[j] = tmp
            }
            return shuffled.take(30)
        }
    }

    fun clearCache(platformCode: String? = null) {
        if (platformCode == null) {
            portalCache.clear()
            topListTrackCache.clear()
            sheetTrackCache.clear()
        } else {
            portalCache.remove(platformCode)
        }
    }

    suspend fun loadTopListTracks(topList: TopListSummary): List<Track> {
        val cacheKey = "${topList.pluginId}:${topList.id}"
        topListTrackCache[cacheKey]?.let { return it }
        val tracks = pluginRepository.fetchTopListDetail(topList)
        if (tracks.isNotEmpty()) {
            topListTrackCache[cacheKey] = tracks
        }
        return tracks
    }

    suspend fun loadPlaylistTracks(sheet: RemotePlaylist): List<Track> {
        val cacheKey = "${sheet.pluginId}:${sheet.id}"
        sheetTrackCache[cacheKey]?.let { return it }
        val tracks = pluginRepository.fetchSheetTracks(sheet, page = 1)
        if (tracks.isNotEmpty()) {
            sheetTrackCache[cacheKey] = tracks
        }
        return tracks
    }

    suspend fun loadPortalSnapshot(
        platformCode: String,
        forceRefresh: Boolean = false
    ): PlatformPortalSnapshot {
        val code = PlatformCode.normalize(platformCode) ?: platformCode
        if (!forceRefresh) {
            portalCache[code]?.let { cached ->
                if (System.currentTimeMillis() - cached.fetchedAtMs < CACHE_TTL_MS) {
                    return cached
                }
            }
        }

        // 1. Official public catalog first (matching iOS OfficialFirstPlatformProvider)
        val official = try {
            officialCatalog.loadPortalSnapshot(code)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
        if (official != null && !official.isEmpty) {
            portalCache[code] = official
            return official
        }

        // 2. Prefer real MusicFree plugin catalog protocol (getTopLists + getTopListDetail + getRecommendSheetsByTag)
        val pluginTopLists = pluginRepository.fetchTopLists(code)
        val pluginFeatured = buildList {
            for (summary in pluginTopLists.take(2)) {
                val tracks = loadTopListTracks(summary)
                if (tracks.isNotEmpty()) {
                    add(
                        FeaturedChartPreview(
                            summary = summary,
                            previewTracks = tracks.take(3),
                            allTracks = tracks,
                            origin = CatalogOrigin.PLUGIN
                        )
                    )
                }
            }
        }
        val pluginSheets = pluginRepository.fetchRecommendSheets(code, page = 1)

        // 3. Fall back to search-seeded discovery only when the installed plugin doesn't expose top lists
        var hotTracks = pluginFeatured.getOrNull(0)?.allTracks.orEmpty()
        var freshTracks = pluginFeatured.getOrNull(1)?.allTracks.orEmpty()
        if (hotTracks.isEmpty() && freshTracks.isEmpty()) {
            val queries = platformSeedQueries[code] ?: listOf("热歌", "新歌")
            hotTracks = pluginRepository.searchAll(queries.first(), platformCode = code)
                .ifEmpty { pluginRepository.searchAll(queries.first()) }
            freshTracks = if (queries.size > 1) {
                pluginRepository.searchAll(queries[1], platformCode = code)
                    .ifEmpty { pluginRepository.searchAll(queries[1]) }
                    .ifEmpty { hotTracks }
            } else {
                hotTracks
            }
        } else if (freshTracks.isEmpty()) {
            freshTracks = hotTracks
        }

        val combined = deduplicate(hotTracks + freshTracks)

        val featured = if (pluginFeatured.isNotEmpty()) {
            pluginFeatured
        } else {
            val hotChart = TopListSummary(
                id = "$code-hot",
                platformCode = code,
                title = "热歌飙升榜",
                description = "每天更新",
                artworkUrl = hotTracks.firstOrNull()?.artworkUrl
            )
            val newChart = TopListSummary(
                id = "$code-new",
                platformCode = code,
                title = "今日新声榜",
                description = "每天更新",
                artworkUrl = freshTracks.firstOrNull()?.artworkUrl
            )
            buildList {
                if (hotTracks.isNotEmpty()) {
                    add(
                        FeaturedChartPreview(
                            summary = hotChart,
                            previewTracks = hotTracks.take(3),
                            allTracks = hotTracks,
                            origin = CatalogOrigin.PLUGIN
                        )
                    )
                }
                if (freshTracks.isNotEmpty()) {
                    add(
                        FeaturedChartPreview(
                            summary = newChart,
                            previewTracks = freshTracks.take(3),
                            allTracks = freshTracks,
                            origin = CatalogOrigin.PLUGIN
                        )
                    )
                }
            }
        }

        val recommendSheets = if (pluginSheets.isNotEmpty()) {
            pluginSheets
        } else {
            combined.chunked(12).take(4).mapIndexed { idx, chunk ->
                RemotePlaylist(
                    id = "$code-sheet-$idx",
                    platformCode = code,
                    title = when (idx) {
                        0 -> "每日灵感歌单"
                        1 -> "午后轻律动"
                        2 -> "深夜独处时"
                        else -> "高能循环精选"
                    },
                    creator = "欣然推荐",
                    artworkUrl = chunk.firstOrNull()?.artworkUrl,
                    trackCount = chunk.size
                )
            }
        }

        val snapshot = PlatformPortalSnapshot(
            platformCode = code,
            daily30Tracks = buildDaily30(combined, code),
            featuredCharts = featured,
            topLists = pluginTopLists.ifEmpty { featured.map { it.summary } },
            freshTracks = freshTracks,
            recommendPlaylists = recommendSheets,
            origin = CatalogOrigin.PLUGIN
        )
        if (!snapshot.isEmpty) {
            portalCache[code] = snapshot
        }
        return snapshot
    }

    /**
     * Official-first multi-platform search with plugin fallback/merge.
     */
    suspend fun searchAll(query: String, platformCode: String? = null): List<Track> {
        val officialTracks = try {
            officialCatalog.search(query, platformCode = platformCode)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }
        val pluginTracks = try {
            pluginRepository.searchAll(query, platformCode = platformCode)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }
        return deduplicate(officialTracks + pluginTracks)
    }

    /**
     * Parses raw lyrics in TTML (AMLL), YRC, KRC, or LRC format into a unified [LyricDocument].
     */
    fun parseRichLyrics(raw: String, translation: String? = null): LyricDocument =
        YrcAndKrcParser.parseAny(raw, translation)

    /**
     * Official-first lyrics lookup with AMLL word-timed TTML enrichment,
     * TTML/YRC/KRC re-parsing, and automatic plugin fallback.
     */
    suspend fun fetchLyrics(track: Track): LyricDocument? {
        val officialRaw = try {
            officialCatalog.fetchLyrics(track)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
        val official = officialRaw?.let { normalizeRichLyricDocument(it) }
        val officialHasWords = official != null && official.lines.any { it.words.isNotEmpty() }
        if (officialHasWords) {
            return official
        }

        // Try AMLL community word-timed TTML when wired (preserves deterministic offline unit tests when null)
        if (amllLyricProvider != null) {
            val amllDoc = try {
                amllLyricProvider.fetchLyricDocument(track)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            if (amllDoc != null && amllDoc.lines.isNotEmpty()) {
                return mergeFallbackTranslations(amllDoc, official)
            }
        }

        if (official != null && official.lines.isNotEmpty()) {
            return official
        }
        return pluginRepository.fetchLyrics(track)?.let { normalizeRichLyricDocument(it) }
    }

    /**
     * Aggregates all tracks for an artist from local/library pool plus multi-platform search,
     * ordered by discography timeline.
     */
    suspend fun fetchArtistTracks(
        artistName: String,
        platformCode: String? = null,
        localPool: List<Track> = emptyList()
    ): List<Track> {
        val cleanArtist = artistName.trim()
        if (cleanArtist.isEmpty()) return emptyList()
        val remoteHits = try {
            searchAll(cleanArtist, platformCode = platformCode)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }
        val combined = deduplicate(localPool + remoteHits)
        val timeline = TrackMetadataAndSocialService.buildArtistDiscography(cleanArtist, combined)
        return if (timeline.allTracks.isNotEmpty()) timeline.allTracks else remoteHits
    }

    suspend fun fetchArtistDiscography(
        artistName: String,
        platformCode: String? = null,
        localPool: List<Track> = emptyList()
    ): ArtistDiscographyTimeline {
        val cleanArtist = artistName.trim()
        val remoteHits = if (cleanArtist.isEmpty()) {
            emptyList()
        } else {
            try {
                searchAll(cleanArtist, platformCode = platformCode)
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                emptyList()
            }
        }
        val combined = deduplicate(localPool + remoteHits)
        return TrackMetadataAndSocialService.buildArtistDiscography(cleanArtist, combined)
    }

    private fun normalizeRichLyricDocument(doc: LyricDocument): LyricDocument {
        if (doc.lines.isEmpty() || doc.lines.any { it.words.isNotEmpty() }) return doc
        val joined = doc.lines.joinToString("\n") { it.text }
        if (TtmlLyricParser.looksLikeTtml(joined) ||
            YrcAndKrcParser.looksLikeYrc(joined) ||
            YrcAndKrcParser.looksLikeKrcText(joined)
        ) {
            val reparsed = YrcAndKrcParser.parseAny(joined)
            if (reparsed.lines.isNotEmpty()) {
                return mergeFallbackTranslations(reparsed, doc)
            }
        }
        return doc
    }

    private fun mergeFallbackTranslations(primary: LyricDocument, fallback: LyricDocument?): LyricDocument {
        if (fallback == null || fallback.lines.isEmpty()) return primary
        if (primary.lines.any { !it.translation.isNullOrBlank() }) return primary
        val transSource = fallback.lines.filter { !it.translation.isNullOrBlank() }
        if (transSource.isEmpty()) return primary
        val mergedLines = primary.lines.map { line ->
            val nearest = transSource.minByOrNull { abs(it.timeSec - line.timeSec) }
            if (nearest != null && abs(nearest.timeSec - line.timeSec) <= 0.6) {
                line.copy(translation = nearest.translation)
            } else {
                line
            }
        }
        return primary.copy(lines = mergedLines)
    }

    private fun deduplicate(tracks: List<Track>): List<Track> {
        val seen = LinkedHashSet<String>()
        val out = ArrayList<Track>(tracks.size)
        for (t in tracks) {
            if (seen.add(t.stableKey)) out.add(t)
        }
        return out
    }
}
