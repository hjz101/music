package com.hjz101.music.model

import kotlinx.serialization.Serializable

@Serializable
enum class CatalogOrigin(val badgeText: String) {
    OFFICIAL("官方数据"),
    PLUGIN("插件回退")
}

@Serializable
data class TopListSummary(
    val id: String,
    val platformCode: String,
    val title: String,
    val description: String = "每天更新",
    val artworkUrl: String? = null,
    val period: String? = null,
    val pluginId: String? = null,
    val rawPayloadJson: String? = null
)

@Serializable
data class RemotePlaylist(
    val id: String,
    val platformCode: String,
    val title: String,
    val creator: String? = null,
    val artworkUrl: String? = null,
    val playCount: Long? = null,
    val trackCount: Int? = null,
    val description: String? = null,
    val pluginId: String? = null,
    val rawPayloadJson: String? = null
)

data class FeaturedChartPreview(
    val summary: TopListSummary,
    val previewTracks: List<Track>,
    val allTracks: List<Track>,
    val origin: CatalogOrigin
)

data class PlatformPortalSnapshot(
    val platformCode: String,
    val daily30Tracks: List<Track>,
    val featuredCharts: List<FeaturedChartPreview>,
    val topLists: List<TopListSummary>,
    val freshTracks: List<Track>,
    val recommendPlaylists: List<RemotePlaylist>,
    val origin: CatalogOrigin,
    val fetchedAtMs: Long = System.currentTimeMillis()
) {
    val isEmpty: Boolean
        get() = daily30Tracks.isEmpty() && topLists.isEmpty() && freshTracks.isEmpty() && recommendPlaylists.isEmpty()
}

@Serializable
data class UserPlaylist(
    val id: String,
    val name: String,
    val createdAtMs: Long = System.currentTimeMillis(),
    val tracks: List<Track> = emptyList()
)

@Serializable
data class PlayHistoryEntry(
    val track: Track,
    val lastPlayedAtMs: Long,
    val playCount: Int = 1,
    val totalListenSec: Long = 0L
)

data class ArtistStat(
    val artist: String,
    val playCount: Int
)

data class ListeningStats(
    val totalPlays: Int,
    val totalListenSec: Long,
    val uniqueTrackCount: Int,
    val topArtists: List<ArtistStat>,
    val topTracks: List<PlayHistoryEntry>,
    val personaTag: String
)

@Serializable
data class CachedTrackEntry(
    val track: Track,
    val localPath: String,
    val qualityCode: String,
    val sizeBytes: Long,
    val cachedAtMs: Long = System.currentTimeMillis()
)

enum class EqPreset(val displayName: String, val bandLevelsMb: List<Int>) {
    FLAT("原声均衡", listOf(0, 0, 0, 0, 0)),
    BASS_BOOST("重低音", listOf(450, 280, 0, 100, 180)),
    VOCAL("清澈人声", listOf(-120, 100, 380, 260, 80)),
    BRIGHT("空气高频", listOf(0, 80, 160, 320, 460)),
    NIGHT("深夜柔光", listOf(200, 120, -80, -140, -220))
}
