package com.hjz101.music.curation

import com.hjz101.music.lyrics.LyricPhoneticAnnotator
import com.hjz101.music.lyrics.LyricScriptKind
import com.hjz101.music.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

enum class LocalAutoPipelineStage(val stepNumber: Int, val displayName: String, val subtitle: String) {
    SCAN(1, "扫描曲库", "清点本地与导入曲目及音质规格"),
    NORMALIZE(2, "清洗规范", "去除文件名序号、码率后缀与杂乱下划线"),
    TAG(3, "智能打标", "按音质层级、时长与语种自动生成分类标签"),
    DEDUPE(4, "重复检测", "识别同名低码率重复版本并锁定最佳母带"),
    SMART_GROUP(5, "智能分组", "按音质规格与歌手专辑聚合生成虚拟分组"),
    REPORT(6, "汇总报告", "生成可执行的一键整理与归档预览报告")
}

data class LocalPipelineProgress(
    val stage: LocalAutoPipelineStage,
    val fraction: Float,
    val message: String
)

data class NormalizedTrackProposal(
    val trackKey: String,
    val originalTitle: String,
    val originalArtist: String,
    val cleanedTitle: String,
    val cleanedArtist: String,
    val changed: Boolean
)

data class SmartGroupBucket(
    val name: String,
    val trackKeys: List<String>
)

data class LocalAutoPipelineReport(
    val totalScanned: Int,
    val normalizedProposals: List<NormalizedTrackProposal>,
    val autoTagsByTrackKey: Map<String, List<String>>,
    val duplicateClusters: List<DuplicateCluster>,
    val smartGroups: List<SmartGroupBucket>,
    val elapsedMs: Long
) {
    val changedMetadataCount: Int get() = normalizedProposals.count { it.changed }
    val removableDuplicateCount: Int get() = duplicateClusters.sumOf { it.removableKeys.size }
}

/**
 * 6-stage local acoustic/metadata auto-organizer pipeline:
 * `scan -> normalize -> tag -> dedupe -> smart group -> report`
 */
object LocalLibraryAutoPipeline {
    private val leadingTrackNumRegex = Regex("""^\d{1,3}\s*[-._、)]\s*""")
    private val qualitySuffixRegex = Regex(
        """[\[(（【]\s*(?:flac|hi-?res|24bit|320k|128k|sq|hq|无损|母带|mp3|wav)\s*[\])）】]""",
        RegexOption.IGNORE_CASE
    )
    private val extSuffixRegex = Regex("""\.(?:mp3|flac|m4a|wav|aac|ogg|opus|ape|dsf|dff)$""", RegexOption.IGNORE_CASE)
    private val multiSpaceRegex = Regex("""\s+""")

    fun cleanTitleAndArtist(rawTitle: String, rawArtist: String): Pair<String, String> {
        var title = extSuffixRegex.replace(rawTitle.trim(), "")
        title = leadingTrackNumRegex.replaceFirst(title, "")
        title = qualitySuffixRegex.replace(title, " ")
        title = title.replace('_', ' ')
        title = multiSpaceRegex.replace(title, " ").trim()

        var artist = rawArtist.trim().replace('_', ' ')
        artist = multiSpaceRegex.replace(artist, " ").trim()

        // If artist is generic/empty and title contains "Artist - Song", split it cleanly
        val isGenericArtist = artist.isEmpty() || artist == "未知歌手" || artist.equals("unknown", ignoreCase = true)
        if (isGenericArtist && title.contains(" - ")) {
            val left = title.substringBefore(" - ").trim()
            val right = title.substringAfter(" - ").trim()
            if (left.isNotEmpty() && right.isNotEmpty()) {
                artist = left
                title = right
            }
        }
        if (artist.isEmpty()) artist = "未知歌手"
        if (title.isEmpty()) title = rawTitle.trim().ifEmpty { "未命名曲目" }
        return title to artist
    }

    suspend fun run(
        tracks: List<Track>,
        localFilesByKey: Map<String, File> = emptyMap(),
        tagStore: TrackTagStore? = null,
        applyAutoTags: Boolean = false,
        onProgress: (LocalPipelineProgress) -> Unit = {}
    ): LocalAutoPipelineReport = withContext(Dispatchers.Default) {
        val startedAt = System.currentTimeMillis()

        // Stage 1: SCAN
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.SCAN, 0.12f, "扫描 ${tracks.size} 首曲目…"))
        val uniqueTracks = tracks.distinctBy { it.stableKey }

        // Stage 2: NORMALIZE
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.NORMALIZE, 0.28f, "清洗文件名与杂乱标记…"))
        val proposals = mutableListOf<NormalizedTrackProposal>()
        val normalizedTracks = uniqueTracks.map { t ->
            val (cleanTitle, cleanArtist) = cleanTitleAndArtist(t.title, t.artist)
            val changed = cleanTitle != t.title || cleanArtist != t.artist
            proposals.add(
                NormalizedTrackProposal(
                    trackKey = t.stableKey,
                    originalTitle = t.title,
                    originalArtist = t.artist,
                    cleanedTitle = cleanTitle,
                    cleanedArtist = cleanArtist,
                    changed = changed
                )
            )
            t.copy(title = cleanTitle, artist = cleanArtist)
        }

        // Stage 3: TAG
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.TAG, 0.48f, "根据音质、语种与时长自动打标…"))
        val autoTags = linkedMapOf<String, List<String>>()
        for (t in normalizedTracks) {
            val tags = linkedSetOf<String>()
            val tier = inferQualityTierWithFile(t, localFilesByKey[t.stableKey])
            when (tier) {
                TrackQualityTier.HI_RES -> {
                    tags.add("#Hi-Res")
                    tags.add("#无损")
                }
                TrackQualityTier.LOSSLESS_FLAC -> tags.add("#无损")
                TrackQualityTier.LOSSY_320K -> tags.add("#高品")
                else -> Unit
            }
            val dur = t.durationSec ?: 0.0
            when {
                dur >= 360.0 -> tags.add("#长曲")
                dur in 1.0..150.0 -> tags.add("#短曲")
            }
            when (LyricPhoneticAnnotator.detectScript("${t.title} ${t.artist}")) {
                LyricScriptKind.JAPANESE -> tags.add("#日语")
                LyricScriptKind.KOREAN -> tags.add("#韩语")
                LyricScriptKind.CANTONESE -> tags.add("#粤语")
                LyricScriptKind.OTHER -> Unit
            }
            if (t.sourceId.equals("local", ignoreCase = true) || localFilesByKey.containsKey(t.stableKey)) {
                tags.add("#本地曲库")
            }
            val tagList = tags.toList()
            if (tagList.isNotEmpty()) {
                autoTags[t.stableKey] = tagList
                if (applyAutoTags && tagStore != null) {
                    for (tag in tagList) {
                        tagStore.addTag(t.stableKey, tag)
                    }
                }
            }
        }

        // Stage 4: DEDUPE
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.DEDUPE, 0.68f, "检测重复版本与建议保留母带…"))
        val clusters = LibraryDeduplicator.findDuplicateClusters(normalizedTracks)

        // Stage 5: SMART_GROUP
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.SMART_GROUP, 0.86f, "生成音质与歌手智能分组…"))
        val groups = mutableListOf<SmartGroupBucket>()
        val hiResKeys = normalizedTracks.filter {
            inferQualityTierWithFile(it, localFilesByKey[it.stableKey]) == TrackQualityTier.HI_RES
        }.map { it.stableKey }
        if (hiResKeys.isNotEmpty()) groups.add(SmartGroupBucket("Hi-Res 母带精选", hiResKeys))

        val losslessKeys = normalizedTracks.filter {
            inferQualityTierWithFile(it, localFilesByKey[it.stableKey]).rank >= TrackQualityTier.LOSSLESS_FLAC.rank
        }.map { it.stableKey }
        if (losslessKeys.isNotEmpty()) groups.add(SmartGroupBucket("无损音质馆", losslessKeys))

        val topArtistGroups = normalizedTracks
            .groupBy { it.artist }
            .entries
            .filter { it.key != "未知歌手" && it.value.size >= 2 }
            .sortedByDescending { it.value.size }
            .take(5)
        for ((artist, list) in topArtistGroups) {
            groups.add(SmartGroupBucket("歌手精选 · $artist", list.map { it.stableKey }))
        }

        // Stage 6: REPORT
        val elapsed = (System.currentTimeMillis() - startedAt).coerceAtLeast(1L)
        onProgress(LocalPipelineProgress(LocalAutoPipelineStage.REPORT, 1.0f, "6 阶段整理完成（耗时 ${elapsed}ms）"))

        LocalAutoPipelineReport(
            totalScanned = uniqueTracks.size,
            normalizedProposals = proposals,
            autoTagsByTrackKey = autoTags,
            duplicateClusters = clusters,
            smartGroups = groups,
            elapsedMs = elapsed
        )
    }

    private fun inferQualityTierWithFile(track: Track, file: File?): TrackQualityTier {
        val base = TrackQualityTier.detect(track)
        val ext = file?.extension?.lowercase().orEmpty()
        val fromFile = when (ext) {
            "dsf", "dff" -> TrackQualityTier.HI_RES
            "flac", "wav", "alac", "aiff", "ape" -> TrackQualityTier.LOSSLESS_FLAC
            "m4a", "aac", "ogg", "opus" -> TrackQualityTier.LOSSY_320K
            "mp3" -> TrackQualityTier.LOSSY_128K
            else -> TrackQualityTier.UNKNOWN
        }
        return if (fromFile.rank > base.rank) fromFile else base
    }
}
