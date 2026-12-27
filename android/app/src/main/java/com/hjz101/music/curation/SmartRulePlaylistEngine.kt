package com.hjz101.music.curation

import com.hjz101.music.model.PlatformCode
import com.hjz101.music.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

// ==================== Custom Track Tags Store ====================

class TrackTagStore(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "track_custom_tags.json")

    private val _tagsByTrack = MutableStateFlow<Map<String, List<String>>>(emptyMap())
    val tagsByTrack: StateFlow<Map<String, List<String>>> = _tagsByTrack.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                _tagsByTrack.value = json.decodeFromString<Map<String, List<String>>>(file.readText(Charsets.UTF_8))
            }
        }
    }

    fun tagsFor(trackKey: String): List<String> = _tagsByTrack.value[trackKey].orEmpty()

    fun allKnownTags(): List<String> =
        _tagsByTrack.value.values.flatten().distinct().sorted()

    suspend fun addTag(trackKey: String, rawTag: String) {
        val cleaned = normalizeTag(rawTag) ?: return
        _tagsByTrack.update { map ->
            val current = map[trackKey].orEmpty()
            if (cleaned in current) map else map + (trackKey to (current + cleaned))
        }
        persist()
    }

    suspend fun removeTag(trackKey: String, rawTag: String) {
        val cleaned = normalizeTag(rawTag) ?: return
        _tagsByTrack.update { map ->
            val updated = map[trackKey].orEmpty().filterNot { it.equals(cleaned, ignoreCase = true) }
            if (updated.isEmpty()) map - trackKey else map + (trackKey to updated)
        }
        persist()
    }

    suspend fun setTags(trackKey: String, tags: List<String>) {
        val cleaned = tags.mapNotNull { normalizeTag(it) }.distinct()
        _tagsByTrack.update { map ->
            if (cleaned.isEmpty()) map - trackKey else map + (trackKey to cleaned)
        }
        persist()
    }

    companion object {
        fun normalizeTag(raw: String): String? {
            val trimmed = raw.trim().trimStart('#').trim()
            return trimmed.takeIf { it.isNotEmpty() }?.let { "#$it" }
        }
    }

    private suspend fun persist() = withContext(Dispatchers.IO) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(_tagsByTrack.value), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }
}

// ==================== Smart Rule Playlist Models ====================

@Serializable
enum class SmartRuleMatchMode(val displayName: String, val shortLabel: String) {
    ALL("满足全部条件 (AND)", "AND"),
    ANY("满足任一条件 (OR)", "OR")
}

@Serializable
enum class SmartRuleField(val displayName: String, val placeholder: String) {
    ARTIST("歌手", "例如 周杰伦"),
    TAG("自定义标签", "例如 #深夜"),
    PLATFORM("平台 / 曲源", "wy / tx / kg / local"),
    MIN_PLAYS("播放次数", "例如 5"),
    ADDED_DAYS("加入天数内", "例如 30"),
    FORMAT("音质 / 无损", "lossless / hires / 320k"),
    DURATION("时长 (秒)", "例如 240"),
    IS_FAVORITE("已收藏", "true")
}

@Serializable
enum class SmartRuleOperator(val displayName: String) {
    EQUALS("等于"),
    NOT_EQUALS("不等于"),
    CONTAINS("包含"),
    NOT_CONTAINS("不包含"),
    GREATER_THAN_OR_EQUAL("≥"),
    LESS_THAN_OR_EQUAL("≤"),
    IS_TRUE("是"),
    IS_FALSE("否")
}

@Serializable
enum class SmartPlaylistSortOrder(val displayName: String) {
    PLAY_COUNT_DESC("按播放次数"),
    RECENTLY_ADDED("按最近加入"),
    DURATION_DESC("时长从长到短"),
    DURATION_ASC("时长从短到长"),
    TITLE_ASC("按曲名排序")
}

@Serializable
data class SmartPlaylistCondition(
    val id: String = UUID.randomUUID().toString().take(8),
    val field: SmartRuleField,
    val op: SmartRuleOperator,
    val value: String = ""
) {
    val summaryText: String
        get() = when (op) {
            SmartRuleOperator.IS_TRUE -> "${this.field.displayName}：是"
            SmartRuleOperator.IS_FALSE -> "${this.field.displayName}：否"
            else -> "${this.field.displayName} ${op.displayName} $value"
        }
}

@Serializable
data class SmartRulePlaylist(
    val id: String = UUID.randomUUID().toString().take(12),
    val name: String,
    val matchMode: SmartRuleMatchMode = SmartRuleMatchMode.ALL,
    val conditions: List<SmartPlaylistCondition>,
    val sortOrder: SmartPlaylistSortOrder = SmartPlaylistSortOrder.PLAY_COUNT_DESC,
    val limit: Int? = null,
    val isBuiltIn: Boolean = false,
    val updatedAtMs: Long = System.currentTimeMillis()
)

data class SmartRuleTrackContext(
    val track: Track,
    val tags: List<String> = emptyList(),
    val playCount: Int = 0,
    val lastPlayedAtMs: Long? = null,
    val addedAtMs: Long? = null,
    val isFavorite: Boolean = false,
    val qualityTier: TrackQualityTier = TrackQualityTier.detect(track)
)

/**
 * Rule-based smart playlist engine + persistent store aligned with iOS `SmartRulePlaylistStore.swift`.
 */
class SmartRulePlaylistEngine(private val storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val file = File(storageDir, "smart_rule_playlists.json")

    private val _playlists = MutableStateFlow<List<SmartRulePlaylist>>(emptyList())
    val playlists: StateFlow<List<SmartRulePlaylist>> = _playlists.asStateFlow()

    companion object {
        private const val DAY_MS = 24L * 3600_000L

        fun builtInPresets(): List<SmartRulePlaylist> = listOf(
            SmartRulePlaylist(
                id = "builtin_high_plays",
                name = "高频单曲循环",
                matchMode = SmartRuleMatchMode.ALL,
                conditions = listOf(
                    SmartPlaylistCondition(
                        field = SmartRuleField.MIN_PLAYS,
                        op = SmartRuleOperator.GREATER_THAN_OR_EQUAL,
                        value = "5"
                    )
                ),
                sortOrder = SmartPlaylistSortOrder.PLAY_COUNT_DESC,
                limit = 50,
                isBuiltIn = true
            ),
            SmartRulePlaylist(
                id = "builtin_lossless_favorites",
                name = "无损珍藏",
                matchMode = SmartRuleMatchMode.ALL,
                conditions = listOf(
                    SmartPlaylistCondition(
                        field = SmartRuleField.FORMAT,
                        op = SmartRuleOperator.CONTAINS,
                        value = "lossless"
                    )
                ),
                sortOrder = SmartPlaylistSortOrder.TITLE_ASC,
                isBuiltIn = true
            ),
            SmartRulePlaylist(
                id = "builtin_recent_30d",
                name = "近 30 天新入库",
                matchMode = SmartRuleMatchMode.ALL,
                conditions = listOf(
                    SmartPlaylistCondition(
                        field = SmartRuleField.ADDED_DAYS,
                        op = SmartRuleOperator.LESS_THAN_OR_EQUAL,
                        value = "30"
                    )
                ),
                sortOrder = SmartPlaylistSortOrder.RECENTLY_ADDED,
                isBuiltIn = true
            )
        )

        fun evaluate(
            rule: SmartRulePlaylist,
            contexts: List<SmartRuleTrackContext>,
            nowMs: Long = System.currentTimeMillis()
        ): List<Track> {
            val matched = if (rule.conditions.isEmpty()) {
                contexts
            } else {
                contexts.filter { ctx ->
                    when (rule.matchMode) {
                        SmartRuleMatchMode.ALL -> rule.conditions.all { matchesCondition(it, ctx, nowMs) }
                        SmartRuleMatchMode.ANY -> rule.conditions.any { matchesCondition(it, ctx, nowMs) }
                    }
                }
            }

            val sorted = when (rule.sortOrder) {
                SmartPlaylistSortOrder.PLAY_COUNT_DESC -> matched.sortedByDescending { it.playCount }
                SmartPlaylistSortOrder.RECENTLY_ADDED -> matched.sortedByDescending { it.addedAtMs ?: it.lastPlayedAtMs ?: 0L }
                SmartPlaylistSortOrder.DURATION_DESC -> matched.sortedByDescending { it.track.durationSec ?: 0.0 }
                SmartPlaylistSortOrder.DURATION_ASC -> matched.sortedBy { it.track.durationSec ?: Double.MAX_VALUE }
                SmartPlaylistSortOrder.TITLE_ASC -> matched.sortedBy { it.track.title.lowercase() }
            }

            val limited = rule.limit?.takeIf { it > 0 }?.let { sorted.take(it) } ?: sorted
            return limited.map { it.track }
        }

        private fun matchesCondition(
            cond: SmartPlaylistCondition,
            ctx: SmartRuleTrackContext,
            nowMs: Long
        ): Boolean {
            val needle = cond.value.trim().lowercase()
            return when (cond.field) {
                SmartRuleField.ARTIST -> compareString(ctx.track.artist.lowercase(), needle, cond.op)
                SmartRuleField.TAG -> {
                    val normalizedNeedle = needle.trimStart('#')
                    val tagValues = ctx.tags.map { it.trim().lowercase().trimStart('#') }
                    when (cond.op) {
                        SmartRuleOperator.CONTAINS -> tagValues.any { it.contains(normalizedNeedle) }
                        SmartRuleOperator.NOT_CONTAINS -> tagValues.none { it.contains(normalizedNeedle) }
                        SmartRuleOperator.EQUALS -> tagValues.any { it == normalizedNeedle }
                        SmartRuleOperator.NOT_EQUALS -> tagValues.none { it == normalizedNeedle }
                        else -> tagValues.any { it.contains(normalizedNeedle) }
                    }
                }
                SmartRuleField.PLATFORM -> {
                    val actual = PlatformCode.normalize(ctx.track.platformCode)
                        ?: ctx.track.platformCode?.lowercase()
                        ?: ctx.track.sourceId.lowercase()
                    val expected = PlatformCode.normalize(needle) ?: needle
                    compareString(actual, expected, cond.op)
                }
                SmartRuleField.MIN_PLAYS -> {
                    val target = needle.toIntOrNull() ?: return false
                    compareNumber(ctx.playCount.toDouble(), target.toDouble(), cond.op)
                }
                SmartRuleField.ADDED_DAYS -> {
                    val maxDays = needle.toDoubleOrNull() ?: return false
                    val ts = ctx.addedAtMs ?: ctx.lastPlayedAtMs ?: return false
                    val ageDays = ((nowMs - ts).coerceAtLeast(0L)).toDouble() / DAY_MS.toDouble()
                    compareNumber(ageDays, maxDays, cond.op)
                }
                SmartRuleField.FORMAT -> {
                    val tokens = buildSet {
                        add(ctx.qualityTier.name.lowercase())
                        add(ctx.qualityTier.displayName.lowercase())
                        if (ctx.qualityTier.rank >= TrackQualityTier.LOSSLESS_FLAC.rank) {
                            add("lossless")
                            add("flac")
                        }
                        if (ctx.qualityTier == TrackQualityTier.HI_RES) {
                            add("hires")
                            add("hi-res")
                        }
                        if (ctx.qualityTier == TrackQualityTier.LOSSY_320K) add("320k")
                        if (ctx.qualityTier == TrackQualityTier.LOSSY_128K) add("128k")
                    }
                    when (cond.op) {
                        SmartRuleOperator.EQUALS, SmartRuleOperator.CONTAINS ->
                            tokens.any { it.contains(needle) || needle.contains(it) }
                        SmartRuleOperator.NOT_EQUALS, SmartRuleOperator.NOT_CONTAINS ->
                            tokens.none { it.contains(needle) }
                        else -> false
                    }
                }
                SmartRuleField.DURATION -> {
                    val targetSec = needle.toDoubleOrNull() ?: return false
                    val dur = ctx.track.durationSec ?: return false
                    compareNumber(dur, targetSec, cond.op)
                }
                SmartRuleField.IS_FAVORITE -> when (cond.op) {
                    SmartRuleOperator.IS_TRUE -> ctx.isFavorite
                    SmartRuleOperator.IS_FALSE -> !ctx.isFavorite
                    else -> ctx.isFavorite == (needle == "true")
                }
            }
        }

        private fun compareString(actual: String, target: String, op: SmartRuleOperator): Boolean = when (op) {
            SmartRuleOperator.EQUALS -> actual == target
            SmartRuleOperator.NOT_EQUALS -> actual != target
            SmartRuleOperator.CONTAINS -> actual.contains(target)
            SmartRuleOperator.NOT_CONTAINS -> !actual.contains(target)
            else -> actual.contains(target)
        }

        private fun compareNumber(actual: Double, target: Double, op: SmartRuleOperator): Boolean = when (op) {
            SmartRuleOperator.GREATER_THAN_OR_EQUAL -> actual >= target
            SmartRuleOperator.LESS_THAN_OR_EQUAL -> actual <= target
            SmartRuleOperator.EQUALS -> actual == target
            SmartRuleOperator.NOT_EQUALS -> actual != target
            else -> actual >= target
        }
    }

    init {
        storageDir.mkdirs()
        val loaded = if (file.exists()) {
            runCatching {
                json.decodeFromString<List<SmartRulePlaylist>>(file.readText(Charsets.UTF_8))
            }.getOrNull()
        } else {
            null
        }
        _playlists.value = loaded?.takeIf { it.isNotEmpty() } ?: builtInPresets()
    }

    suspend fun saveRule(rule: SmartRulePlaylist) {
        val updated = rule.copy(updatedAtMs = System.currentTimeMillis())
        _playlists.update { list ->
            val exists = list.any { it.id == updated.id }
            if (exists) list.map { if (it.id == updated.id) updated else it } else listOf(updated) + list
        }
        persist()
    }

    suspend fun deleteRule(ruleId: String) {
        _playlists.update { list -> list.filterNot { it.id == ruleId && !it.isBuiltIn } }
        persist()
    }

    private suspend fun persist() = withContext(Dispatchers.IO) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(_playlists.value), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }
}
