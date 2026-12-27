package com.hjz101.music.smartplay

import com.hjz101.music.model.Track
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt

// ==================== Chapters & Show Profile Models ====================

@Serializable
data class AudioChapter(
    val id: String,
    val title: String,
    val startSec: Double,
    val endSec: Double? = null
) {
    fun contains(timeSec: Double): Boolean {
        if (!timeSec.isFinite() || timeSec < startSec) return false
        return endSec == null || timeSec < endSec
    }

    val formattedStart: String get() = formatTimestamp(startSec)

    companion object {
        fun formatTimestamp(seconds: Double): String {
            val total = seconds.coerceAtLeast(0.0).toInt()
            val h = total / 3600
            val m = (total % 3600) / 60
            val s = total % 60
            return if (h > 0) String.format("%d:%02d:%02d", h, m, s) else String.format("%02d:%02d", m, s)
        }
    }
}

@Serializable
data class ShowPlaybackProfile(
    val showKey: String,
    val showTitle: String = "",
    val playbackRate: Float = 1.0f, // 0.75x .. 3.0x
    val skipIntroSec: Int = 0,      // 0 .. 300
    val skipOutroSec: Int = 0,      // 0 .. 300
    val smartSpeedEnabled: Boolean = false,
    val vocalBoostEnabled: Boolean = false,
    val lastEpisodeId: String? = null,
    val lastPositionMs: Long = 0L,
    val lastChapterIndex: Int? = null,
    val updatedAtMs: Long = System.currentTimeMillis()
) {
    fun clamped(): ShowPlaybackProfile = copy(
        playbackRate = playbackRate.coerceIn(MIN_SPEED, MAX_SPEED),
        skipIntroSec = skipIntroSec.coerceIn(0, MAX_SKIP_SEC),
        skipOutroSec = skipOutroSec.coerceIn(0, MAX_SKIP_SEC),
        lastPositionMs = lastPositionMs.coerceAtLeast(0L)
    )

    companion object {
        const val MIN_SPEED = 0.75f
        const val MAX_SPEED = 3.0f
        const val MAX_SKIP_SEC = 300
        val SPEED_PRESETS = listOf(0.75f, 1.0f, 1.25f, 1.5f, 1.75f, 2.0f, 2.5f, 3.0f)

        fun showKeyFor(track: Track): String {
            val group = track.album?.trim().takeIf { !it.isNullOrEmpty() }
                ?: track.artist.trim().takeIf { it.isNotEmpty() }
                ?: track.title
            return "${track.sourceId}::${group.lowercase()}"
        }
    }
}

@Serializable
data class EpisodeResumeRecord(
    val episodeKey: String,
    val showKey: String,
    val positionMs: Long,
    val durationMs: Long = 0L,
    val completed: Boolean = false,
    val updatedAtMs: Long = System.currentTimeMillis()
) {
    val progressFraction: Float
        get() = if (durationMs > 0L) (positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
}

// ==================== Chapter Parser (Show Notes + ID3v2 CHAP) ====================

object ChapterMarkerParser {
    private val lineRegex = Regex("""(?:^|\s)[\(\[\{]?(\d{1,2}:\d{2}(?::\d{2})?)[\)\]\}]?(?=\s|$|[-–—:：])""")

    /**
     * Parses timestamped chapters from podcast show notes / descriptions
     * (e.g. `00:00 Intro`, `1:02:15 Outro`, `[05:30] - Topic`, `- (12:45) Chapter`).
     */
    fun parseFromDescription(text: String, totalDurationSec: Double? = null): List<AudioChapter> {
        val raw = mutableListOf<Pair<Double, String>>()
        for (line in text.lineSequence()) {
            val trimmed = line.trim()
            if (trimmed.isEmpty()) continue
            val match = lineRegex.find(trimmed) ?: continue
            val tsStr = match.groupValues[1]
            val sec = parseTimestamp(tsStr) ?: continue
            val before = trimmed.substring(0, match.range.first).trim(' ', '\t', '-', '–', '—', '•', '*', '·', ':', '：')
            val after = trimmed.substring(match.range.last + 1).trim(' ', '\t', '-', '–', '—', '•', '*', '·', ':', '：')
            val title = when {
                after.isNotEmpty() -> after
                before.isNotEmpty() -> before
                else -> "章节 ${AudioChapter.formatTimestamp(sec)}"
            }
            raw.add(sec to title)
        }
        if (raw.isEmpty()) return emptyList()
        val sorted = raw.sortedBy { it.first }
        val deduped = mutableListOf<Pair<Double, String>>()
        for (item in sorted) {
            if (deduped.isEmpty() || abs(deduped.last().first - item.first) >= 0.5) {
                deduped.add(item)
            }
        }
        return finalizeBounds(
            deduped.mapIndexed { idx, (start, title) ->
                AudioChapter(id = "note-$idx-${(start * 1000).toLong()}", title = title, startSec = start)
            },
            totalDurationSec
        )
    }

    /**
     * Parses embedded ID3v2 CHAP frames from an MP3/ID3 header byte array.
     */
    fun parseId3v2Chapters(bytes: ByteArray, totalDurationSec: Double? = null): List<AudioChapter> {
        if (bytes.size < 10 || bytes[0] != 'I'.code.toByte() || bytes[1] != 'D'.code.toByte() || bytes[2] != '3'.code.toByte()) {
            return emptyList()
        }
        val versionMajor = bytes[3].toInt() and 0xFF
        val tagSize = ((bytes[6].toInt() and 0x7F) shl 21) or
            ((bytes[7].toInt() and 0x7F) shl 14) or
            ((bytes[8].toInt() and 0x7F) shl 7) or
            (bytes[9].toInt() and 0x7F)
        val endLimit = min(bytes.size, 10 + tagSize)
        val chapters = mutableListOf<AudioChapter>()
        var pos = 10
        while (pos + 10 <= endLimit) {
            val frameId = String(bytes, pos, 4, Charsets.US_ASCII)
            if (frameId.all { it == '\u0000' }) break
            val frameSize = if (versionMajor == 4) {
                ((bytes[pos + 4].toInt() and 0x7F) shl 21) or
                    ((bytes[pos + 5].toInt() and 0x7F) shl 14) or
                    ((bytes[pos + 6].toInt() and 0x7F) shl 7) or
                    (bytes[pos + 7].toInt() and 0x7F)
            } else {
                ByteBuffer.wrap(bytes, pos + 4, 4).order(ByteOrder.BIG_ENDIAN).int
            }
            val payloadStart = pos + 10
            if (frameSize <= 0 || payloadStart + frameSize > endLimit) break

            if (frameId == "CHAP") {
                var cursor = payloadStart
                while (cursor < payloadStart + frameSize && bytes[cursor] != 0.toByte()) cursor++
                val elementId = String(bytes, payloadStart, cursor - payloadStart, Charsets.ISO_8859_1)
                cursor++ // skip null terminator
                if (cursor + 16 <= payloadStart + frameSize) {
                    val bb = ByteBuffer.wrap(bytes, cursor, 16).order(ByteOrder.BIG_ENDIAN)
                    val startMs = bb.int.toLong() and 0xFFFFFFFFL
                    val endMs = bb.int.toLong() and 0xFFFFFFFFL
                    cursor += 16
                    var title = elementId.ifBlank { "第 ${chapters.size + 1} 章" }
                    // Look for embedded TIT2 sub-frame inside CHAP
                    if (cursor + 11 <= payloadStart + frameSize &&
                        String(bytes, cursor, 4, Charsets.US_ASCII) == "TIT2"
                    ) {
                        val subLen = ByteBuffer.wrap(bytes, cursor + 4, 4).order(ByteOrder.BIG_ENDIAN).int
                        val subStart = cursor + 10
                        if (subLen > 1 && subStart + subLen <= payloadStart + frameSize) {
                            val enc = bytes[subStart].toInt() and 0xFF
                            val charset = if (enc == 3) Charsets.UTF_8 else Charsets.ISO_8859_1
                            val extracted = String(bytes, subStart + 1, subLen - 1, charset).trim('\u0000', ' ')
                            if (extracted.isNotEmpty()) title = extracted
                        }
                    }
                    chapters.add(
                        AudioChapter(
                            id = "id3-chap-${chapters.size}-$startMs",
                            title = title,
                            startSec = startMs / 1000.0,
                            endSec = if (endMs > startMs) endMs / 1000.0 else null
                        )
                    )
                }
            }
            pos = payloadStart + frameSize
        }
        return finalizeBounds(chapters.sortedBy { it.startSec }, totalDurationSec)
    }

    fun currentChapterIndex(atSec: Double, chapters: List<AudioChapter>): Int? {
        if (chapters.isEmpty() || !atSec.isFinite()) return null
        val t = max(0.0, atSec)
        var best: Int? = null
        for (i in chapters.indices) {
            if (chapters[i].startSec <= t + 0.05) best = i else break
        }
        return best
    }

    fun finalizeBounds(chapters: List<AudioChapter>, totalDurationSec: Double?): List<AudioChapter> =
        chapters.mapIndexed { idx, ch ->
            val nextStart = chapters.getOrNull(idx + 1)?.startSec
            val resolvedEnd = ch.endSec ?: nextStart ?: totalDurationSec?.takeIf { it > ch.startSec }
            ch.copy(endSec = resolvedEnd)
        }

    private fun parseTimestamp(raw: String): Double? {
        val parts = raw.split(":").mapNotNull { it.toIntOrNull() }
        return when (parts.size) {
            2 -> if (parts[0] >= 0 && parts[1] in 0..59) (parts[0] * 60 + parts[1]).toDouble() else null
            3 -> if (parts[0] >= 0 && parts[1] in 0..59 && parts[2] in 0..59) {
                (parts[0] * 3600 + parts[1] * 60 + parts[2]).toDouble()
            } else null
            else -> null
        }
    }
}

// ==================== Smart Speed Silence Compression ====================

@Serializable
data class SilenceSpan(
    val startSec: Double,
    val endSec: Double
) {
    val durationSec: Double get() = max(0.0, endSec - startSec)
    fun contains(timeSec: Double): Boolean = timeSec >= startSec && timeSec < endSec
}

@Serializable
data class SmartSpeedAnalysis(
    val totalDurationSec: Double,
    val silenceSpans: List<SilenceSpan>,
    val totalSilenceSec: Double,
    val estimatedTimeSavedSec: Double,
    val thresholdDb: Double = -42.0,
    val minSilenceSec: Double = 0.35
) {
    /**
     * Real-time speed multiplier at [timeSec]: `1.0f` during active speech, `1.75f`–`2.2f` across silent pauses.
     */
    fun speedMultiplierAt(timeSec: Double): Float {
        if (!timeSec.isFinite() || silenceSpans.isEmpty()) return 1.0f
        var lo = 0
        var hi = silenceSpans.lastIndex
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val span = silenceSpans[mid]
            when {
                timeSec < span.startSec -> hi = mid - 1
                timeSec >= span.endSec -> lo = mid + 1
                else -> {
                    val boost = (1.65 + min(0.55, span.durationSec * 0.25)).coerceIn(1.65, 2.2)
                    return boost.toFloat()
                }
            }
        }
        return 1.0f
    }
}

object SmartSpeedSilenceAnalyzer {
    fun analyzeMonoPcm(
        samples: FloatArray,
        sampleRate: Int,
        thresholdDb: Double = -42.0,
        minSilenceSec: Double = 0.35
    ): SmartSpeedAnalysis {
        val sr = sampleRate.coerceAtLeast(8_000)
        val totalDur = samples.size.toDouble() / sr
        if (samples.isEmpty()) {
            return SmartSpeedAnalysis(0.0, emptyList(), 0.0, 0.0, thresholdDb, minSilenceSec)
        }
        val frameSamples = max(64, (sr * 0.025).roundToInt()) // 25 ms windows
        val thresholdLin = 10.0.pow(thresholdDb / 20.0)

        val spans = mutableListOf<SilenceSpan>()
        var silenceStartSec: Double? = null
        var idx = 0
        while (idx < samples.size) {
            val end = min(samples.size, idx + frameSamples)
            var sumSq = 0.0
            for (i in idx until end) {
                val s = samples[i].toDouble()
                sumSq += s * s
            }
            val rms = sqrt(sumSq / (end - idx))
            val tSec = idx.toDouble() / sr
            if (rms < thresholdLin) {
                if (silenceStartSec == null) silenceStartSec = tSec
            } else if (silenceStartSec != null) {
                if (tSec - silenceStartSec >= minSilenceSec) {
                    spans.add(SilenceSpan(silenceStartSec, tSec))
                }
                silenceStartSec = null
            }
            idx = end
        }
        if (silenceStartSec != null && totalDur - silenceStartSec >= minSilenceSec) {
            spans.add(SilenceSpan(silenceStartSec, totalDur))
        }

        val totalSilence = spans.sumOf { it.durationSec }
        val saved = spans.sumOf { span ->
            val mult = (1.65 + min(0.55, span.durationSec * 0.25)).coerceIn(1.65, 2.2)
            span.durationSec * (1.0 - 1.0 / mult)
        }
        return SmartSpeedAnalysis(
            totalDurationSec = totalDur,
            silenceSpans = spans,
            totalSilenceSec = totalSilence,
            estimatedTimeSavedSec = saved,
            thresholdDb = thresholdDb,
            minSilenceSec = minSilenceSec
        )
    }
}

// ==================== Persistent Audiobook & Podcast Pro Service ====================

@Serializable
private data class AudiobookPodcastPayload(
    val showProfiles: Map<String, ShowPlaybackProfile> = emptyMap(),
    val episodeResumes: Map<String, EpisodeResumeRecord> = emptyMap(),
    val chaptersByEpisode: Map<String, List<AudioChapter>> = emptyMap()
)

class AudiobookPodcastProService(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "audiobook_podcast_pro.json")
    private val lock = Any()

    private val _showProfiles = MutableStateFlow<Map<String, ShowPlaybackProfile>>(emptyMap())
    val showProfiles: StateFlow<Map<String, ShowPlaybackProfile>> = _showProfiles.asStateFlow()

    private val _episodeResumes = MutableStateFlow<Map<String, EpisodeResumeRecord>>(emptyMap())
    val episodeResumes: StateFlow<Map<String, EpisodeResumeRecord>> = _episodeResumes.asStateFlow()

    private val _chaptersByEpisode = MutableStateFlow<Map<String, List<AudioChapter>>>(emptyMap())
    val chaptersByEpisode: StateFlow<Map<String, List<AudioChapter>>> = _chaptersByEpisode.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val payload = json.decodeFromString<AudiobookPodcastPayload>(file.readText())
                _showProfiles.value = payload.showProfiles.mapValues { it.value.clamped() }
                _episodeResumes.value = payload.episodeResumes
                _chaptersByEpisode.value = payload.chaptersByEpisode
            }
        }
    }

    fun getShowProfile(showKey: String, defaultTitle: String = ""): ShowPlaybackProfile =
        _showProfiles.value[showKey] ?: ShowPlaybackProfile(showKey = showKey, showTitle = defaultTitle)

    fun getShowProfileForTrack(track: Track): ShowPlaybackProfile {
        val key = ShowPlaybackProfile.showKeyFor(track)
        return getShowProfile(key, track.album ?: track.artist)
    }

    fun updateShowProfile(
        showKey: String,
        defaultTitle: String = "",
        mutate: (ShowPlaybackProfile) -> ShowPlaybackProfile
    ): ShowPlaybackProfile {
        synchronized(lock) {
            val current = _showProfiles.value[showKey] ?: ShowPlaybackProfile(showKey = showKey, showTitle = defaultTitle)
            val updated = mutate(current).clamped().copy(updatedAtMs = System.currentTimeMillis())
            val nextMap = _showProfiles.value.toMutableMap()
            nextMap[showKey] = updated
            _showProfiles.value = nextMap
            persistLocked()
            return updated
        }
    }

    fun saveChapters(episodeKey: String, chapters: List<AudioChapter>) {
        synchronized(lock) {
            val next = _chaptersByEpisode.value.toMutableMap()
            next[episodeKey] = chapters
            _chaptersByEpisode.value = next
            persistLocked()
        }
    }

    fun parseAndStoreChapters(episodeKey: String, showNotes: String, totalDurationSec: Double? = null): List<AudioChapter> {
        val parsed = ChapterMarkerParser.parseFromDescription(showNotes, totalDurationSec)
        if (parsed.isNotEmpty()) {
            saveChapters(episodeKey, parsed)
        }
        return parsed
    }

    fun getChapters(episodeKey: String): List<AudioChapter> =
        _chaptersByEpisode.value[episodeKey].orEmpty()

    /**
     * Records per-episode resume position and syncs latest episode progress to the show profile.
     */
    fun recordEpisodeProgress(
        episodeKey: String,
        showKey: String,
        positionMs: Long,
        durationMs: Long = 0L,
        chapterIndex: Int? = null
    ) {
        val safePos = positionMs.coerceAtLeast(0L)
        val safeDur = durationMs.coerceAtLeast(0L)
        val completed = safeDur > 0L && safePos >= (safeDur - 3000L).coerceAtLeast(0L)
        synchronized(lock) {
            val nextResumes = _episodeResumes.value.toMutableMap()
            nextResumes[episodeKey] = EpisodeResumeRecord(
                episodeKey = episodeKey,
                showKey = showKey,
                positionMs = if (completed) 0L else safePos,
                durationMs = safeDur,
                completed = completed,
                updatedAtMs = System.currentTimeMillis()
            )
            _episodeResumes.value = nextResumes

            val currentShow = _showProfiles.value[showKey] ?: ShowPlaybackProfile(showKey = showKey)
            val nextShows = _showProfiles.value.toMutableMap()
            nextShows[showKey] = currentShow.copy(
                lastEpisodeId = episodeKey,
                lastPositionMs = if (completed) 0L else safePos,
                lastChapterIndex = chapterIndex,
                updatedAtMs = System.currentTimeMillis()
            ).clamped()
            _showProfiles.value = nextShows
            persistLocked()
        }
    }

    fun getResumePositionMs(episodeKey: String): Long =
        _episodeResumes.value[episodeKey]?.takeIf { !it.completed }?.positionMs ?: 0L

    /**
     * Computes effective initial start position accounting for saved resume position vs show skip-intro seconds.
     */
    fun resolveStartPositionMs(episodeKey: String, showKey: String): Long {
        val resume = getResumePositionMs(episodeKey)
        if (resume > 1000L) return resume
        val skipIntroSec = getShowProfile(showKey).skipIntroSec
        return skipIntroSec * 1000L
    }

    /**
     * Returns true when playback has reached the show's skip-outro boundary and should advance to next episode.
     */
    fun shouldSkipOutro(showKey: String, positionMs: Long, durationMs: Long): Boolean {
        if (durationMs <= 0L) return false
        val skipOutroSec = getShowProfile(showKey).skipOutroSec
        if (skipOutroSec <= 0) return false
        val boundaryMs = durationMs - skipOutroSec * 1000L
        return boundaryMs > 5_000L && positionMs >= boundaryMs
    }

    /**
     * Computes effective playback speed combining per-show base rate (0.75x..3.0x) and Smart Speed silence multiplier.
     */
    fun resolveEffectivePlaybackRate(
        showKey: String,
        positionSec: Double,
        smartSpeedAnalysis: SmartSpeedAnalysis? = null
    ): Float {
        val profile = getShowProfile(showKey)
        val base = profile.playbackRate
        val mult = if (profile.smartSpeedEnabled && smartSpeedAnalysis != null) {
            smartSpeedAnalysis.speedMultiplierAt(positionSec)
        } else 1.0f
        return (base * mult).coerceIn(ShowPlaybackProfile.MIN_SPEED, 3.5f)
    }

    private fun persistLocked() {
        val payload = AudiobookPodcastPayload(
            showProfiles = _showProfiles.value,
            episodeResumes = _episodeResumes.value,
            chaptersByEpisode = _chaptersByEpisode.value
        )
        runCatching { file.writeText(json.encodeToString(payload)) }
    }
}
