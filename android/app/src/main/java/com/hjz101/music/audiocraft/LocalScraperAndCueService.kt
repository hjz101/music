package com.hjz101.music.audiocraft

import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.catalog.OfficialCatalogService
import com.hjz101.music.model.Track
import com.hjz101.music.storage.LocalMetadataOverrideStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

// ==================== 1. CUE Sheet Models & Full Parser ====================

/**
 * Represents a single split virtual track segment parsed from a `.cue` sheet.
 */
data class CueTrackEntry(
    val trackNumber: Int,
    val title: String,
    val performer: String,
    val albumTitle: String? = null,
    val genre: String? = null,
    val year: String? = null,
    val sourceFile: String? = null,
    val isrc: String? = null,
    val pregapMs: Long? = null,
    val startMs: Long,
    val endMs: Long? = null
) {
    val durationMs: Long?
        get() = endMs?.let { (it - startMs).coerceAtLeast(0L) }

    val startSeconds: Double
        get() = startMs / 1000.0

    val endSeconds: Double?
        get() = endMs?.let { it / 1000.0 }

    /**
     * Converts this CUE track segment into a virtual [Track] referencing the parent整轨 audio.
     */
    fun toVirtualTrack(
        parentAudioId: String,
        artworkUrl: String? = null
    ): Track = Track(
        id = "$parentAudioId#cue:$trackNumber:$startMs:${endMs ?: -1L}",
        sourceId = "local_cue",
        platformCode = "cue",
        title = title,
        artist = performer.ifBlank { "未知歌手" },
        album = albumTitle,
        artworkUrl = artworkUrl,
        durationSec = durationMs?.let { it / 1000.0 }
    )
}

/**
 * Full parsed `.cue` sheet document.
 */
data class CueSheetDocument(
    val albumTitle: String? = null,
    val albumPerformer: String? = null,
    val genre: String? = null,
    val year: String? = null,
    val comment: String? = null,
    val discId: String? = null,
    val catalog: String? = null,
    val referencedAudioFile: String? = null,
    val tracks: List<CueTrackEntry> = emptyList()
)

/**
 * Full `.cue` sheet parser supporting `PERFORMER`, `TITLE`, `FILE`, `TRACK`,
 * `INDEX 00`/`01 mm:ss:ff` (75 fps CD audio frames), `REM GENRE/DATE/COMMENT/DISCID`,
 * quoted strings with embedded spaces/symbols, and UTF-8/GB18030 auto-decoding.
 */
object CueSheetParser {

    /**
     * Decodes raw `.cue` bytes trying UTF-8 (with BOM strip) first, then UTF-16,
     * then GB18030 / GBK for Chinese CUE sheets.
     */
    fun decodeBytes(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        // Strip UTF-8 BOM
        if (bytes.size >= 3 &&
            bytes[0] == 0xEF.toByte() &&
            bytes[1] == 0xBB.toByte() &&
            bytes[2] == 0xBF.toByte()
        ) {
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        }
        // UTF-16 BOM
        if (bytes.size >= 2) {
            val b0 = bytes[0].toInt() and 0xFF
            val b1 = bytes[1].toInt() and 0xFF
            if (b0 == 0xFF && b1 == 0xFE) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
            if (b0 == 0xFE && b1 == 0xFF) return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        }
        // Strict UTF-8 validation
        val strictUtf8 = runCatching {
            val decoder = Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
            decoder.decode(ByteBuffer.wrap(bytes)).toString()
        }.getOrNull()
        if (strictUtf8 != null) return strictUtf8

        // Fallback to GB18030 / GBK
        for (name in listOf("GB18030", "GBK", "ISO-8859-1")) {
            val decoded = runCatching {
                String(bytes, Charset.forName(name))
            }.getOrNull()
            if (decoded != null) return decoded
        }
        return String(bytes, Charsets.UTF_8)
    }

    /**
     * Parses a `.cue` timestamp in `mm:ss:ff` (75 CD frames per second) to milliseconds.
     */
    fun parseCueTimestampMs(timestamp: String): Long? {
        val parts = timestamp.trim().split(":")
        if (parts.size != 3) return null
        val minutes = parts[0].toLongOrNull() ?: return null
        val seconds = parts[1].toLongOrNull() ?: return null
        val frames = parts[2].toLongOrNull() ?: return null
        if (minutes < 0 || seconds < 0 || frames < 0) return null
        val baseMs = (minutes * 60L + seconds) * 1000L
        val frameMs = (frames * 1000.0 / 75.0).roundToLong()
        return baseMs + frameMs
    }

    /**
     * Parses a `.cue` file from disk on [Dispatchers.IO].
     */
    suspend fun parseFile(
        file: File,
        totalAudioDurationMs: Long? = null
    ): CueSheetDocument = withContext(Dispatchers.IO) {
        val content = decodeBytes(file.readBytes())
        parse(content, totalAudioDurationMs)
    }

    /**
     * Parses `.cue` text into a [CueSheetDocument] with resolved start/end timestamps per track.
     */
    fun parse(
        content: String,
        totalAudioDurationMs: Long? = null
    ): CueSheetDocument {
        val cleaned = content.removePrefix("\uFEFF").replace("\r\n", "\n").replace("\r", "\n")
        val lines = cleaned.split("\n")

        var albumTitle: String? = null
        var albumPerformer: String? = null
        var genre: String? = null
        var year: String? = null
        var comment: String? = null
        var discId: String? = null
        var catalog: String? = null
        var currentFile: String? = null
        var firstFile: String? = null

        data class MutableTrack(
            val trackNumber: Int,
            var title: String? = null,
            var performer: String? = null,
            var sourceFile: String? = null,
            var isrc: String? = null,
            var index00Ms: Long? = null,
            var index01Ms: Long? = null
        )

        val rawTracks = mutableListOf<MutableTrack>()
        var currentTrack: MutableTrack? = null

        for (rawLine in lines) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            val upper = line.uppercase()

            when {
                upper.startsWith("REM ") -> {
                    val remBody = line.substring(4).trim()
                    val remUpper = remBody.uppercase()
                    when {
                        remUpper.startsWith("GENRE ") -> {
                            genre = extractCueValue(remBody.substring(6))
                        }
                        remUpper.startsWith("DATE ") -> {
                            year = extractCueValue(remBody.substring(5))
                        }
                        remUpper.startsWith("COMMENT ") -> {
                            comment = extractCueValue(remBody.substring(8))
                        }
                        remUpper.startsWith("DISCID ") -> {
                            discId = extractCueValue(remBody.substring(7))
                        }
                    }
                }

                upper.startsWith("CATALOG ") -> {
                    catalog = extractCueValue(line.substring(8))
                }

                upper.startsWith("FILE ") -> {
                    val fileName = parseFileCommand(line.substring(5))
                    if (!fileName.isNullOrBlank()) {
                        currentFile = fileName
                        if (firstFile == null) firstFile = fileName
                    }
                }

                upper.startsWith("TRACK ") -> {
                    val tokens = line.split(Regex("\\s+"))
                    val num = tokens.getOrNull(1)?.toIntOrNull()
                    if (num != null) {
                        val tr = MutableTrack(trackNumber = num, sourceFile = currentFile)
                        rawTracks.add(tr)
                        currentTrack = tr
                    }
                }

                upper.startsWith("TITLE ") -> {
                    val value = extractCueValue(line.substring(6))
                    if (currentTrack == null) {
                        albumTitle = value
                    } else {
                        currentTrack.title = value
                    }
                }

                upper.startsWith("PERFORMER ") -> {
                    val value = extractCueValue(line.substring(10))
                    if (currentTrack == null) {
                        albumPerformer = value
                    } else {
                        currentTrack.performer = value
                    }
                }

                upper.startsWith("ISRC ") -> {
                    if (currentTrack != null) {
                        currentTrack.isrc = extractCueValue(line.substring(5))
                    }
                }

                upper.startsWith("INDEX ") -> {
                    val tr = currentTrack ?: continue
                    val tokens = line.split(Regex("\\s+"))
                    val indexNum = tokens.getOrNull(1)?.toIntOrNull() ?: continue
                    val ts = tokens.getOrNull(2)?.let { parseCueTimestampMs(it) } ?: continue
                    when (indexNum) {
                        0 -> tr.index00Ms = ts
                        1 -> tr.index01Ms = ts
                    }
                }
            }
        }

        // Only keep tracks with valid INDEX 01 (or fallback INDEX 00)
        val valid = rawTracks.filter { it.index01Ms != null || it.index00Ms != null }
        val entries = valid.mapIndexed { idx, tr ->
            val startMs = tr.index01Ms ?: tr.index00Ms ?: 0L
            val next = valid.getOrNull(idx + 1)
            val endMs = when {
                next != null && next.sourceFile == tr.sourceFile -> {
                    // Use next track's pre-gap (INDEX 00) if >= startMs, otherwise next INDEX 01
                    val candidate = next.index00Ms?.takeIf { it >= startMs }
                        ?: next.index01Ms
                    candidate?.takeIf { it >= startMs }
                }
                next == null && totalAudioDurationMs != null && totalAudioDurationMs >= startMs -> {
                    totalAudioDurationMs
                }
                else -> null
            }
            CueTrackEntry(
                trackNumber = tr.trackNumber,
                title = tr.title?.ifBlank { null } ?: "Track ${tr.trackNumber.toString().padStart(2, '0')}",
                performer = tr.performer?.ifBlank { null } ?: albumPerformer.orEmpty().ifBlank { "未知歌手" },
                albumTitle = albumTitle,
                genre = genre,
                year = year,
                sourceFile = tr.sourceFile ?: firstFile,
                isrc = tr.isrc,
                pregapMs = tr.index00Ms,
                startMs = startMs,
                endMs = endMs
            )
        }

        return CueSheetDocument(
            albumTitle = albumTitle,
            albumPerformer = albumPerformer,
            genre = genre,
            year = year,
            comment = comment,
            discId = discId,
            catalog = catalog,
            referencedAudioFile = firstFile,
            tracks = entries
        )
    }

    private fun extractCueValue(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.startsWith("\"")) {
            val endQuote = trimmed.indexOf('"', startIndex = 1)
            if (endQuote > 0) {
                return trimmed.substring(1, endQuote).trim()
            }
            return trimmed.removePrefix("\"").removeSuffix("\"").trim()
        }
        return trimmed
    }

    private fun parseFileCommand(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return null
        if (trimmed.startsWith("\"")) {
            val endQuote = trimmed.indexOf('"', startIndex = 1)
            if (endQuote > 0) {
                return trimmed.substring(1, endQuote).trim()
            }
        }
        // Unquoted: strip trailing type token (WAVE / MP3 / BINARY / AIFF / FLAC)
        val parts = trimmed.split(Regex("\\s+"))
        return if (parts.size >= 2) parts.dropLast(1).joinToString(" ") else parts.firstOrNull()
    }
}

// ==================== 2. Local Filename Parser & Batch Metadata Scraper ====================

data class ParsedFilenameMetadata(
    val title: String,
    val artist: String?
)

data class ScrapedTrackMatch(
    val localTrack: Track,
    val matchedTitle: String,
    val matchedArtist: String,
    val matchedAlbum: String?,
    val matchedArtworkUrl: String?,
    val matchedPlatform: String,
    val confidenceScore: Double
)

data class BatchScrapeProgress(
    val isRunning: Boolean = false,
    val processedCount: Int = 0,
    val totalCount: Int = 0,
    val currentTrackTitle: String = "",
    val matches: List<ScrapedTrackMatch> = emptyList(),
    val appliedCount: Int = 0,
    val statusMessage: String? = null
)

object FilenameMetadataParser {
    private val TRACK_NUM_PREFIX = Regex("^\\s*\\d{1,3}\\s*[.\\-_、]\\s*")
    private val BRACKET_NOISE = Regex("\\s*[\\[(【（](flac|ape|wav|alac|mp3|aac|hi-?res|24bit|16bit|320k|128k|lossless|sq|hq|无损)[^\\])】）]*[\\])】）]", RegexOption.IGNORE_CASE)
    private val EXTENSION_SUFFIX = Regex("\\.(flac|wav|mp3|m4a|aac|ogg|opus|ape|wv|dsf|dff|aiff|alac)$", RegexOption.IGNORE_CASE)

    fun parse(rawFilenameOrTitle: String): ParsedFilenameMetadata {
        val stripped = rawFilenameOrTitle
            .substringAfterLast('/')
            .substringAfterLast('\\')
            .replace(EXTENSION_SUFFIX, "")
            .replace(BRACKET_NOISE, "")
            .replace(TRACK_NUM_PREFIX, "")
            .trim()

        val separator = listOf(" - ", " – ", " — ", "_-_").firstOrNull { stripped.contains(it) }
        if (separator != null) {
            val left = stripped.substringBefore(separator).trim()
            val right = stripped.substringAfter(separator).trim()
            if (left.isNotEmpty() && right.isNotEmpty()) {
                return ParsedFilenameMetadata(title = right, artist = left)
            }
        }
        return ParsedFilenameMetadata(title = stripped.ifBlank { rawFilenameOrTitle.trim() }, artist = null)
    }

    fun isMeaningfulName(name: String?): Boolean {
        val cleaned = name?.trim()?.lowercase().orEmpty()
        if (cleaned.isEmpty()) return false
        return cleaned !in setOf("unknown", "unknown artist", "unknown album", "未知", "未知歌手", "未知专辑", "<unknown>", "various")
    }
}

/**
 * Batch local track metadata & cover scraper querying [CatalogService] or [OfficialCatalogService]
 * and applying matched metadata overrides cleanly to [LocalMetadataOverrideStore].
 */
class LocalScraperAndCueService(
    private val metadataOverrideStore: LocalMetadataOverrideStore,
    private val catalogService: CatalogService? = null,
    private val officialCatalogService: OfficialCatalogService? = null,
    private val customSearcher: (suspend (query: String) -> List<Track>)? = null
) {
    private val _progress = MutableStateFlow(BatchScrapeProgress())
    val progress: StateFlow<BatchScrapeProgress> = _progress.asStateFlow()

    /**
     * Filters local tracks that are missing meaningful artist, album, or artwork.
     */
    fun selectScrapeCandidates(
        tracks: List<Track>,
        onlyMissingMetadata: Boolean
    ): List<Track> {
        if (!onlyMissingMetadata) return tracks
        return tracks.filter { track ->
            val missingArtist = !FilenameMetadataParser.isMeaningfulName(track.artist)
            val missingAlbum = !FilenameMetadataParser.isMeaningfulName(track.album)
            val missingArt = track.artworkUrl.isNullOrBlank()
            missingArtist || missingAlbum || missingArt
        }
    }

    /**
     * Scrapes metadata for a single local [Track] by parsing its filename/title and scoring remote candidates.
     */
    suspend fun scrapeSingleTrack(localTrack: Track): ScrapedTrackMatch? {
        val parsed = FilenameMetadataParser.parse(localTrack.title)
        val cleanArtist = localTrack.artist.takeIf { FilenameMetadataParser.isMeaningfulName(it) } ?: parsed.artist
        val query = buildString {
            append(parsed.title)
            if (!cleanArtist.isNullOrBlank()) {
                append(' ')
                append(cleanArtist)
            }
        }.trim()
        if (query.isEmpty()) return null

        val candidates = try {
            when {
                customSearcher != null -> customSearcher.invoke(query)
                catalogService != null -> catalogService.searchAll(query)
                officialCatalogService != null -> officialCatalogService.search(query)
                else -> emptyList()
            }
        } catch (c: CancellationException) {
            throw c
        } catch (_: Throwable) {
            emptyList()
        }

        if (candidates.isEmpty()) return null

        val best = candidates
            .map { candidate -> candidate to scoreCandidate(parsed.title, cleanArtist, localTrack.durationSec, candidate) }
            .maxByOrNull { it.second }
            ?: return null

        val (bestTrack, score) = best
        if (score < 35.0) return null

        return ScrapedTrackMatch(
            localTrack = localTrack,
            matchedTitle = bestTrack.title.ifBlank { parsed.title },
            matchedArtist = bestTrack.artist.ifBlank { cleanArtist.orEmpty().ifBlank { "未知歌手" } },
            matchedAlbum = bestTrack.album?.takeIf { FilenameMetadataParser.isMeaningfulName(it) },
            matchedArtworkUrl = bestTrack.artworkUrl?.takeIf { it.isNotBlank() },
            matchedPlatform = bestTrack.platformCode ?: bestTrack.sourceId,
            confidenceScore = score.coerceIn(0.0, 100.0)
        )
    }

    /**
     * Runs batch scraping over [localTracks] on [Dispatchers.IO] and emits progress via [progress].
     */
    suspend fun batchScrape(
        localTracks: List<Track>,
        onlyMissingMetadata: Boolean = true
    ): List<ScrapedTrackMatch> = withContext(Dispatchers.IO) {
        val targets = selectScrapeCandidates(localTracks, onlyMissingMetadata)
        if (targets.isEmpty()) {
            _progress.value = BatchScrapeProgress(
                isRunning = false,
                statusMessage = "暂无需要补充元数据或封面的本地曲目。"
            )
            return@withContext emptyList()
        }

        _progress.value = BatchScrapeProgress(
            isRunning = true,
            processedCount = 0,
            totalCount = targets.size,
            statusMessage = "正在匹配 ${targets.size} 首本地曲目…"
        )

        val matches = mutableListOf<ScrapedTrackMatch>()
        targets.forEachIndexed { idx, track ->
            _progress.value = _progress.value.copy(
                processedCount = idx,
                currentTrackTitle = track.title,
                matches = matches.toList()
            )
            val hit = scrapeSingleTrack(track)
            if (hit != null) {
                matches.add(hit)
            }
        }

        _progress.value = BatchScrapeProgress(
            isRunning = false,
            processedCount = targets.size,
            totalCount = targets.size,
            matches = matches.toList(),
            statusMessage = "匹配完成：成功识别 ${matches.size}/${targets.size} 首曲目。"
        )
        matches
    }

    /**
     * Applies scraped metadata matches to [LocalMetadataOverrideStore] and returns updated [Track] list.
     */
    suspend fun applyMatchesToOverrideStore(
        matches: List<ScrapedTrackMatch>
    ): List<Track> = withContext(Dispatchers.IO) {
        val updated = ArrayList<Track>(matches.size)
        for (item in matches) {
            metadataOverrideStore.saveOverride(
                trackKey = item.localTrack.stableKey,
                title = item.matchedTitle,
                artist = item.matchedArtist,
                album = item.matchedAlbum
            )
            val applied = metadataOverrideStore.applyOverride(item.localTrack).copy(
                artworkUrl = item.matchedArtworkUrl ?: item.localTrack.artworkUrl
            )
            updated.add(applied)
        }
        _progress.value = _progress.value.copy(
            appliedCount = updated.size,
            statusMessage = "已写入 ${updated.size} 首曲目的本地元数据覆盖层。"
        )
        updated
    }

    internal fun scoreCandidate(
        expectedTitle: String,
        expectedArtist: String?,
        expectedDurationSec: Double?,
        candidate: Track
    ): Double {
        val titleScore = tokenSimilarity(expectedTitle, candidate.title) * 60.0
        val artistScore = if (!expectedArtist.isNullOrBlank()) {
            tokenSimilarity(expectedArtist, candidate.artist) * 28.0
        } else {
            if (FilenameMetadataParser.isMeaningfulName(candidate.artist)) 14.0 else 0.0
        }
        val durationScore = if (expectedDurationSec != null && expectedDurationSec > 5.0 && candidate.durationSec != null && candidate.durationSec > 5.0) {
            val diff = abs(expectedDurationSec - candidate.durationSec)
            when {
                diff <= 2.0 -> 10.0
                diff <= 6.0 -> 6.0
                diff <= 15.0 -> 2.0
                else -> -8.0
            }
        } else {
            4.0
        }
        val artworkBonus = if (!candidate.artworkUrl.isNullOrBlank()) 2.0 else 0.0
        return (titleScore + artistScore + durationScore + artworkBonus).coerceIn(0.0, 100.0)
    }

    private fun tokenSimilarity(a: String, b: String): Double {
        val na = normalizeForMatch(a)
        val nb = normalizeForMatch(b)
        if (na.isEmpty() || nb.isEmpty()) return 0.0
        if (na == nb) return 1.0
        if (na.contains(nb) || nb.contains(na)) {
            return (min(na.length, nb.length).toDouble() / max(na.length, nb.length).toDouble()).coerceAtLeast(0.75)
        }
        // Character bigram Dice coefficient (works well for both CJK and Latin text)
        val bgA = bigrams(na)
        val bgB = bigrams(nb)
        if (bgA.isEmpty() || bgB.isEmpty()) return 0.0
        var intersection = 0
        val countsB = HashMap<String, Int>()
        for (g in bgB) countsB[g] = (countsB[g] ?: 0) + 1
        for (g in bgA) {
            val c = countsB[g] ?: 0
            if (c > 0) {
                intersection++
                countsB[g] = c - 1
            }
        }
        return (2.0 * intersection.toDouble()) / (bgA.size + bgB.size).toDouble()
    }

    private fun normalizeForMatch(s: String): String =
        s.lowercase()
            .replace(Regex("[\\s\\p{Punct}·—–（）()【】\\[\\]《》]+"), "")
            .trim()

    private fun bigrams(s: String): List<String> {
        if (s.length <= 1) return listOf(s)
        return (0 until s.length - 1).map { s.substring(it, it + 2) }
    }
}
