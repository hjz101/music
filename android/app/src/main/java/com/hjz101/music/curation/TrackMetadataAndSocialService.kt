package com.hjz101.music.curation

import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import java.net.URLEncoder

// ==================== Credits & Discography Models ====================

@Serializable
enum class CreditRole(val displayName: String, val sortOrder: Int) {
    LYRICIST("作词", 0),
    COMPOSER("作曲", 1),
    ARRANGER("编曲", 2),
    PRODUCER("制作人", 3),
    MIXING("混音", 4),
    MASTERING("母带", 5),
    RECORDING("录音", 6),
    PERFORMER("演奏 / 和声", 7),
    OTHER("制作信息", 8)
}

@Serializable
data class TrackCreditEntry(
    val role: CreditRole,
    val roleLabel: String = role.displayName,
    val names: List<String>
) {
    val id: String get() = "${role.name}::$roleLabel"
}

data class TrackCreditsSummary(
    val trackTitle: String,
    val artist: String,
    val album: String? = null,
    val releaseYear: Int? = null,
    val entries: List<TrackCreditEntry>
) {
    val isEmpty: Boolean get() = entries.isEmpty()
}

data class DiscographyAlbumGroup(
    val id: String,
    val albumTitle: String,
    val releaseYear: Int? = null,
    val artworkUrl: String? = null,
    val tracks: List<Track>
)

data class DiscographyYearSection(
    val year: Int?,
    val albums: List<DiscographyAlbumGroup>
) {
    val displayTitle: String get() = year?.toString() ?: "未知年份"
    val trackCount: Int get() = albums.sumOf { it.tracks.size }
}

data class ArtistDiscographyTimeline(
    val artistName: String,
    val totalTrackCount: Int,
    val totalAlbumCount: Int,
    val yearSections: List<DiscographyYearSection>,
    val allTracks: List<Track>
)

// ==================== Comments & MV Models ====================

data class TrackComment(
    val id: String,
    val author: String,
    val avatarUrl: String? = null,
    val content: String,
    val likedCount: Int = 0,
    val timeMillis: Long = 0L,
    val location: String? = null,
    val isHot: Boolean = false
)

data class TrackCommentPage(
    val sourcePlatform: String,
    val hotComments: List<TrackComment>,
    val recentComments: List<TrackComment>,
    val totalCount: Int,
    val hasMore: Boolean
)

data class MusicVideoCandidate(
    val id: String,
    val platformCode: String,
    val title: String,
    val artist: String,
    val coverUrl: String? = null,
    val durationSec: Double? = null,
    val playCount: Long? = null,
    val resolutions: Map<Int, String> = emptyMap()
) {
    val bestPlayableUrl: String?
        get() = resolutions.entries.maxByOrNull { it.key }?.value
}

/**
 * Aggregated service for track credits extraction, artist discography timeline & all-tracks aggregation,
 * song hot/recent comments, and MV metadata resolution.
 * Aligned with iOS `TrackCreditsAndTimelineService.swift` & `TrackCommentsAndMVService.swift`.
 */
class TrackMetadataAndSocialService(
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    companion object {
        private const val DESKTOP_UA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        private val lrcStampPrefixRegex = Regex("""^(?:\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?])+\s*""")
        private val creditLineRegex = Regex("""^([^:：/]{1,18})\s*[:：]\s*(.+)$""")
        private val yearRegex = Regex("""\b(19\d{2}|20[0-3]\d)\b""")

        /**
         * Extracts structured production credits (作词/作曲/编曲/制作人/混音/母带/录音) from raw LRC text.
         */
        fun extractCreditsFromLyrics(track: Track, rawLyric: String): TrackCreditsSummary {
            val grouped = linkedMapOf<CreditRole, LinkedHashSet<String>>()
            for (rawLine in rawLyric.replace("\r\n", "\n").split('\n').take(40)) {
                val stripped = lrcStampPrefixRegex.replace(rawLine.trim(), "").trim()
                if (stripped.isEmpty()) continue
                val m = creditLineRegex.matchEntire(stripped) ?: continue
                val label = m.groupValues[1].trim()
                val role = classifyRole(label) ?: continue
                val names = m.groupValues[2]
                    .split('/', '、', ',', '，', '&')
                    .map { it.trim() }
                    .filter { it.isNotEmpty() && it.length <= 40 }
                if (names.isNotEmpty()) {
                    grouped.getOrPut(role) { linkedSetOf() }.addAll(names)
                }
            }
            val entries = grouped.entries
                .sortedBy { it.key.sortOrder }
                .map { (role, names) -> TrackCreditEntry(role = role, names = names.toList()) }
            return TrackCreditsSummary(
                trackTitle = track.title,
                artist = track.artist,
                album = track.album,
                releaseYear = extractReleaseYear(track),
                entries = entries
            )
        }

        /**
         * Aggregates all tracks belonging to an artist across local/library/remote pools
         * and groups them into a reverse-chronological discography timeline by year & album.
         */
        fun buildArtistDiscography(artistName: String, trackPool: List<Track>): ArtistDiscographyTimeline {
            val needle = artistName.trim().lowercase()
            val matching = trackPool
                .filter { t ->
                    val artistLower = t.artist.lowercase()
                    needle.isNotEmpty() && (
                        artistLower == needle ||
                            artistLower.split('/', ',', '&', '、').any { it.trim() == needle } ||
                            artistLower.contains(needle)
                        )
                }
                .distinctBy { it.stableKey }

            val albumBuckets = linkedMapOf<String, MutableList<Track>>()
            for (t in matching) {
                val albumTitle = t.album?.trim()?.takeIf { it.isNotEmpty() } ?: "单曲与精选"
                albumBuckets.getOrPut(albumTitle) { mutableListOf() }.add(t)
            }

            val albums = albumBuckets.entries.map { (albumTitle, tracks) ->
                val year = tracks.firstNotNullOfOrNull { extractReleaseYear(it) }
                val cover = tracks.firstNotNullOfOrNull { it.artworkUrl?.takeIf { u -> u.isNotBlank() } }
                DiscographyAlbumGroup(
                    id = "${artistName.lowercase()}::${albumTitle.lowercase()}",
                    albumTitle = albumTitle,
                    releaseYear = year,
                    artworkUrl = cover,
                    tracks = tracks
                )
            }

            val byYear = albums.groupBy { it.releaseYear }
                .entries
                .sortedWith(compareByDescending<Map.Entry<Int?, List<DiscographyAlbumGroup>>> { it.key ?: Int.MIN_VALUE })
                .map { (year, list) ->
                    DiscographyYearSection(year = year, albums = list.sortedBy { it.albumTitle.lowercase() })
                }

            return ArtistDiscographyTimeline(
                artistName = artistName,
                totalTrackCount = matching.size,
                totalAlbumCount = albums.size,
                yearSections = byYear,
                allTracks = matching
            )
        }

        private fun classifyRole(label: String): CreditRole? {
            val l = label.lowercase()
            return when {
                l.contains("作词") || l == "词" || l.contains("填词") || l.contains("lyric") -> CreditRole.LYRICIST
                l.contains("作曲") || l == "曲" || l.contains("谱曲") || l.contains("compos") -> CreditRole.COMPOSER
                l.contains("编曲") || l.contains("arrang") -> CreditRole.ARRANGER
                l.contains("制作") || l.contains("produc") -> CreditRole.PRODUCER
                l.contains("混音") || l.contains("缩混") || l.contains("mix") -> CreditRole.MIXING
                l.contains("母带") || l.contains("master") -> CreditRole.MASTERING
                l.contains("录音") || l.contains("record") -> CreditRole.RECORDING
                l.contains("吉他") || l.contains("钢琴") || l.contains("贝斯") ||
                    l.contains("弦乐") || l.contains("和声") || l.contains("鼓") -> CreditRole.PERFORMER
                else -> null
            }
        }

        private fun extractReleaseYear(track: Track): Int? {
            val raw = track.rawPayloadJson
            if (!raw.isNullOrBlank()) {
                yearRegex.find(raw)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { return it }
            }
            val album = track.album.orEmpty()
            return yearRegex.find(album)?.groupValues?.getOrNull(1)?.toIntOrNull()
        }
    }

    // ==================== Comments ====================

    suspend fun fetchComments(track: Track, page: Int = 0, pageSize: Int = 20): TrackCommentPage {
        val safePage = page.coerceAtLeast(0)
        val safeSize = pageSize.coerceIn(5, 50)
        val platform = PlatformCode.normalize(track.platformCode)

        val wyId = if (platform == "wy") {
            track.id.takeIf { it.all { ch -> ch.isDigit() } }
        } else {
            searchNeteaseSongId(track)
        }

        if (!wyId.isNullOrBlank()) {
            val offset = safePage * safeSize
            val resp = try {
                httpClient.send(
                    BridgeHttpRequest(
                        url = "https://music.163.com/api/v1/resource/comments/R_SO_4_$wyId?limit=$safeSize&offset=$offset",
                        headers = mapOf("Referer" to "https://music.163.com/", "User-Agent" to DESKTOP_UA)
                    )
                )
            } catch (c: CancellationException) {
                throw c
            } catch (_: Throwable) {
                null
            }
            if (resp != null && resp.statusCode in 200..299) {
                val root = runCatching { json.parseToJsonElement(resp.body) as? JsonObject }.getOrNull()
                if (root != null) {
                    val hot = parseNeteaseComments(root["hotComments"] as? JsonArray, isHot = true)
                    val recent = parseNeteaseComments(root["comments"] as? JsonArray, isHot = false)
                    val total = (root["total"] as? JsonPrimitive)?.intOrNull ?: (hot.size + recent.size)
                    val more = (root["more"] as? JsonPrimitive)?.contentOrNull?.equals("true", ignoreCase = true) == true
                    return TrackCommentPage(
                        sourcePlatform = "wy",
                        hotComments = hot,
                        recentComments = recent,
                        totalCount = total,
                        hasMore = more
                    )
                }
            }
        }

        return TrackCommentPage(
            sourcePlatform = platform ?: "wy",
            hotComments = emptyList(),
            recentComments = emptyList(),
            totalCount = 0,
            hasMore = false
        )
    }

    // ==================== MV Metadata ====================

    suspend fun searchMusicVideos(track: Track, limit: Int = 6): List<MusicVideoCandidate> {
        val query = "${track.title} ${track.artist}".trim()
        if (query.isEmpty()) return emptyList()
        val encoded = URLEncoder.encode(query, "UTF-8")
        val resp = try {
            httpClient.send(
                BridgeHttpRequest(
                    url = "https://music.163.com/api/search/get/web?s=$encoded&type=1004&limit=${limit.coerceIn(1, 15)}&offset=0",
                    headers = mapOf("Referer" to "https://music.163.com/", "User-Agent" to DESKTOP_UA)
                )
            )
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return emptyList()
        }
        if (resp.statusCode !in 200..299) return emptyList()
        val root = runCatching { json.parseToJsonElement(resp.body) as? JsonObject }.getOrNull() ?: return emptyList()
        val mvs = ((root["result"] as? JsonObject)?.get("mvs") as? JsonArray) ?: return emptyList()
        return mvs.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val id = (obj["id"] as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
            val title = (obj["name"] as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
            val artist = (obj["artistName"] as? JsonPrimitive)?.contentOrNull ?: track.artist
            val cover = (obj["cover"] as? JsonPrimitive)?.contentOrNull?.replace("http://", "https://")
            val durMs = (obj["duration"] as? JsonPrimitive)?.longOrNull
            val playCount = (obj["playCount"] as? JsonPrimitive)?.longOrNull
            MusicVideoCandidate(
                id = id,
                platformCode = "wy",
                title = title,
                artist = artist,
                coverUrl = cover,
                durationSec = durMs?.let { it / 1000.0 },
                playCount = playCount
            )
        }
    }

    private suspend fun searchNeteaseSongId(track: Track): String? {
        val query = "${track.title} ${track.artist}".trim()
        if (query.isEmpty()) return null
        val encoded = URLEncoder.encode(query, "UTF-8")
        val resp = try {
            httpClient.send(
                BridgeHttpRequest(
                    url = "https://music.163.com/api/search/get/web?s=$encoded&type=1&limit=3&offset=0",
                    headers = mapOf("Referer" to "https://music.163.com/", "User-Agent" to DESKTOP_UA)
                )
            )
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            return null
        }
        if (resp.statusCode !in 200..299) return null
        val root = runCatching { json.parseToJsonElement(resp.body) as? JsonObject }.getOrNull() ?: return null
        val songs = ((root["result"] as? JsonObject)?.get("songs") as? JsonArray) ?: return null
        val first = songs.firstOrNull() as? JsonObject ?: return null
        return (first["id"] as? JsonPrimitive)?.contentOrNull
    }

    private fun parseNeteaseComments(arr: JsonArray?, isHot: Boolean): List<TrackComment> {
        if (arr == null) return emptyList()
        return arr.mapNotNull { elem ->
            val obj = elem as? JsonObject ?: return@mapNotNull null
            val id = (obj["commentId"] as? JsonPrimitive)?.contentOrNull ?: return@mapNotNull null
            val content = (obj["content"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            if (content.isEmpty()) return@mapNotNull null
            val user = obj["user"] as? JsonObject
            val author = (user?.get("nickname") as? JsonPrimitive)?.contentOrNull ?: "乐迷"
            val avatar = (user?.get("avatarUrl") as? JsonPrimitive)?.contentOrNull?.replace("http://", "https://")
            val likes = (obj["likedCount"] as? JsonPrimitive)?.intOrNull ?: 0
            val timeMs = (obj["time"] as? JsonPrimitive)?.longOrNull ?: 0L
            val loc = ((obj["ipLocation"] as? JsonObject)?.get("location") as? JsonPrimitive)?.contentOrNull
            TrackComment(
                id = id,
                author = author,
                avatarUrl = avatar,
                content = content,
                likedCount = likes,
                timeMillis = timeMs,
                location = loc?.takeIf { it.isNotBlank() },
                isHot = isHot
            )
        }
    }
}
