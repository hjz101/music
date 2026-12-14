package com.hjz101.music.catalog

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

/**
 * Multi-platform catalog coordinator using an Official-First strategy:
 * fetches official public catalog/lyrics data first across all 6 platforms
 * (kg, tx, wy, kw, mg, qs) and automatically falls back to installed
 * CR3 / MusicFree plugins on failure or empty results.
 */
class CatalogService(
    private val pluginRepository: PluginRepository,
    private val officialCatalog: OfficialCatalogService = OfficialCatalogService()
) {
    private val portalCache = ConcurrentHashMap<String, PlatformPortalSnapshot>()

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
        if (platformCode == null) portalCache.clear() else portalCache.remove(platformCode)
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

        // 2. Automatic fallback to user-installed CR3 / MusicFree catalog plugins
        val queries = platformSeedQueries[code] ?: listOf("热歌", "新歌")
        val hotTracks = pluginRepository.searchAll(queries.first(), platformCode = code)
            .ifEmpty { pluginRepository.searchAll(queries.first()) }
        val freshTracks = if (queries.size > 1) {
            pluginRepository.searchAll(queries[1], platformCode = code)
                .ifEmpty { pluginRepository.searchAll(queries[1]) }
                .ifEmpty { hotTracks }
        } else {
            hotTracks
        }

        val combined = deduplicate(hotTracks + freshTracks)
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

        val featured = buildList {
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

        val recommendSheets = combined.chunked(12).take(4).mapIndexed { idx, chunk ->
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

        val snapshot = PlatformPortalSnapshot(
            platformCode = code,
            daily30Tracks = buildDaily30(combined, code),
            featuredCharts = featured,
            topLists = featured.map { it.summary },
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
     * Official-first lyrics lookup with automatic plugin fallback.
     */
    suspend fun fetchLyrics(track: Track): LyricDocument? {
        val official = try {
            officialCatalog.fetchLyrics(track)
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            null
        }
        if (official != null && official.lines.isNotEmpty()) {
            return official
        }
        return pluginRepository.fetchLyrics(track)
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
