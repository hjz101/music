package com.hjz101.music.ui.extras

import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.lyrics.LyricMatcher
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import kotlinx.coroutines.CancellationException
import java.time.Instant
import java.time.ZoneId
import kotlin.math.min

enum class PromptMood(val displayName: String) {
    CALM("舒缓治愈"),
    ENERGETIC("高燃动感"),
    MELANCHOLY("伤感思绪"),
    HAPPY("轻快愉悦"),
    FOCUS("专注沉浸"),
    ROMANTIC("温柔浪漫"),
    NOSTALGIC("经典怀旧"),
    NIGHT("深夜氛围")
}

enum class PromptEnergy(val displayName: String) {
    LOW("低能量 · 轻柔"),
    MEDIUM("中能量 · 均衡"),
    HIGH("高能量 · 澎湃")
}

enum class PromptTempo(val displayName: String) {
    SLOW("慢节奏"),
    MODERATE("中速律动"),
    FAST("快节奏")
}

enum class PromptTimeOfDay(val displayName: String, val hourRange: IntRange) {
    MORNING("清晨", 5..10),
    AFTERNOON("午后", 11..16),
    EVENING("傍晚", 17..21),
    LATE_NIGHT("深夜", 22..23)
}

data class SmartPromptPlan(
    val rawPrompt: String,
    val suggestedName: String,
    val moods: List<PromptMood>,
    val energy: PromptEnergy?,
    val tempo: PromptTempo?,
    val scenes: List<String>,
    val timeOfDay: PromptTimeOfDay?,
    val languageHints: List<String>,
    val artistHints: List<String>,
    val targetCount: Int,
    val moodTags: List<String>,
    val searchQueries: List<String>,
    val localKeywords: List<String>
)

data class ScoredTrackCandidate(
    val track: Track,
    val score: Double,
    val matchedReasons: List<String>
)

data class SmartPromptGenerationResult(
    val plan: SmartPromptPlan,
    val tracks: List<Track>,
    val scored: List<ScoredTrackCandidate>
)

/**
 * Natural-language Chinese/English prompt parser and local+catalog playlist curator.
 * Extracts mood, energy, tempo, scene, time-of-day, language, artist, and count tokens
 * (e.g., "深夜 舒缓 华语 25首" or "workout energetic 15") and ranks tracks from user
 * library, favorites, play history, custom tags, and optional catalog search results.
 */
object SmartPromptPlaylistEngine {
    const val DEFAULT_TRACK_COUNT = 20
    const val MIN_TRACK_COUNT = 5
    const val MAX_TRACK_COUNT = 100

    val presetPrompts: List<String> = listOf(
        "深夜 舒缓 华语 25首",
        "深夜雨天写代码 轻音乐 20首",
        "workout energetic 15",
        "90年代 粤语怀旧经典 20首",
        "午后咖啡馆 治愈民谣 18首",
        "周末开车兜风 轻快流行 25首",
        "专注自习 钢琴纯音乐 15首"
    )

    private data class SceneRule(
        val triggers: List<String>,
        val sceneLabel: String,
        val mood: PromptMood? = null,
        val energy: PromptEnergy? = null,
        val tempo: PromptTempo? = null,
        val timeOfDay: PromptTimeOfDay? = null,
        val language: String? = null,
        val queries: List<String>,
        val localHints: List<String>
    )

    private val sceneRules: List<SceneRule> = listOf(
        SceneRule(
            triggers = listOf("深夜", "半夜", "午夜", "凌晨", "失眠", "助眠", "晚安", "雨夜", "late night", "midnight", "sleep", "night"),
            sceneLabel = "深夜独处",
            mood = PromptMood.NIGHT,
            energy = PromptEnergy.LOW,
            tempo = PromptTempo.SLOW,
            timeOfDay = PromptTimeOfDay.LATE_NIGHT,
            queries = listOf("深夜 舒缓 治愈", "雨夜 温柔 轻音乐"),
            localHints = listOf("夜", "深夜", "雨", "眠", "晚安", "月", "梦", "night", "rain", "sleep", "moon", "midnight")
        ),
        SceneRule(
            triggers = listOf("清晨", "早安", "早上", "晨跑", "morning", "sunrise", "wake"),
            sceneLabel = "清晨微光",
            mood = PromptMood.HAPPY,
            energy = PromptEnergy.MEDIUM,
            tempo = PromptTempo.MODERATE,
            timeOfDay = PromptTimeOfDay.MORNING,
            queries = listOf("清晨 轻快 治愈", "早安 活力 流行"),
            localHints = listOf("晨", "早安", "阳光", "morning", "sun", "light")
        ),
        SceneRule(
            triggers = listOf("午后", "下午", "咖啡", "咖啡馆", "慵懒", "afternoon", "cafe", "coffee", "chill"),
            sceneLabel = "午后咖啡",
            mood = PromptMood.CALM,
            energy = PromptEnergy.LOW,
            tempo = PromptTempo.SLOW,
            timeOfDay = PromptTimeOfDay.AFTERNOON,
            queries = listOf("午后 咖啡馆 慵懒 爵士", "治愈 民谣 吉他"),
            localHints = listOf("午后", "咖啡", "爵士", "民谣", "慵懒", "chill", "cafe", "jazz", "acoustic")
        ),
        SceneRule(
            triggers = listOf("傍晚", "黄昏", "日落", "下班", "evening", "sunset", "dusk"),
            sceneLabel = "黄昏日落",
            mood = PromptMood.ROMANTIC,
            energy = PromptEnergy.MEDIUM,
            tempo = PromptTempo.MODERATE,
            timeOfDay = PromptTimeOfDay.EVENING,
            queries = listOf("黄昏 日落 抒情 流行", "傍晚 温柔 City Pop"),
            localHints = listOf("黄昏", "日落", "夕阳", "晚风", "sunset", "evening", "city")
        ),
        SceneRule(
            triggers = listOf("舒缓", "治愈", "放松", "温柔", "安静", "轻柔", "平静", "calm", "relax", "soothing", "healing", "peaceful", "soft", "ambient"),
            sceneLabel = "舒缓放松",
            mood = PromptMood.CALM,
            energy = PromptEnergy.LOW,
            tempo = PromptTempo.SLOW,
            queries = listOf("舒缓 治愈 轻音乐", "温柔 抒情 精选"),
            localHints = listOf("舒缓", "治愈", "安静", "温柔", "轻音乐", "抒情", "calm", "relax", "soft", "ambient", "ballad")
        ),
        SceneRule(
            triggers = listOf("健身", "跑步", "运动", "燃脂", "高燃", "动感", "活力", "电音", "节奏", "workout", "gym", "run", "running", "energetic", "energy", "hype", "cardio", "edm", "pump", "fast", "upbeat"),
            sceneLabel = "高燃运动",
            mood = PromptMood.ENERGETIC,
            energy = PromptEnergy.HIGH,
            tempo = PromptTempo.FAST,
            queries = listOf("健身 燃脂 动感 电音", "跑步 高燃 节奏 流行"),
            localHints = listOf("燃", "动感", "运动", "健身", "电音", "摇滚", "节奏", "workout", "energetic", "edm", "remix", "rock", "dance", "beat", "fast", "run")
        ),
        SceneRule(
            triggers = listOf("代码", "编程", "工作", "学习", "专注", "自习", "阅读", "coding", "work", "study", "focus", "deep work", "lofi", "lo-fi"),
            sceneLabel = "专注沉浸",
            mood = PromptMood.FOCUS,
            energy = PromptEnergy.LOW,
            tempo = PromptTempo.MODERATE,
            queries = listOf("Lo-Fi 专注 轻音乐", "钢琴 纯音乐 自习"),
            localHints = listOf("专注", "学习", "代码", "钢琴", "纯音乐", "lofi", "lo-fi", "focus", "study", "piano", "instrumental")
        ),
        SceneRule(
            triggers = listOf("开车", "兜风", "自驾", "公路", "通勤", "地铁", "driving", "drive", "road", "car", "commute"),
            sceneLabel = "公路兜风",
            mood = PromptMood.HAPPY,
            energy = PromptEnergy.MEDIUM,
            tempo = PromptTempo.MODERATE,
            queries = listOf("自驾 兜风 轻快 流行", "公路 City Pop 律动"),
            localHints = listOf("兜风", "公路", "车载", "风", "夏", "海", "drive", "road", "city")
        ),
        SceneRule(
            triggers = listOf("伤感", "难过", "emo", "寂寞", "孤独", "失恋", "悲伤", "sad", "melancholy", "lonely", "heartbreak"),
            sceneLabel = "情绪疗愈",
            mood = PromptMood.MELANCHOLY,
            energy = PromptEnergy.LOW,
            tempo = PromptTempo.SLOW,
            queries = listOf("深夜 emo 伤感 抒情", "温柔 疗愈 情歌"),
            localHints = listOf("伤感", "孤单", "emo", "寂寞", "眼泪", "sad", "lonely", "blue")
        ),
        SceneRule(
            triggers = listOf("开心", "快乐", "轻快", "元气", "甜蜜", "夏日", "happy", "cheerful", "joy", "bright", "summer", "fun"),
            sceneLabel = "元气轻快",
            mood = PromptMood.HAPPY,
            energy = PromptEnergy.HIGH,
            tempo = PromptTempo.FAST,
            queries = listOf("轻快 元气 流行", "夏日 甜蜜 节奏"),
            localHints = listOf("开心", "轻快", "甜", "夏", "阳光", "happy", "bright", "summer", "pop")
        ),
        SceneRule(
            triggers = listOf("浪漫", "约会", "心动", "情歌", "恋爱", "romantic", "love", "date"),
            sceneLabel = "心动浪漫",
            mood = PromptMood.ROMANTIC,
            energy = PromptEnergy.MEDIUM,
            tempo = PromptTempo.SLOW,
            queries = listOf("浪漫 温柔 情歌", "心动 R&B 抒情"),
            localHints = listOf("爱", "浪漫", "情歌", "心动", "love", "romantic", "r&b")
        ),
        SceneRule(
            triggers = listOf("怀旧", "老歌", "经典", "90年代", "80年代", "港风", "复古", "retro", "classic", "nostalgic", "vintage", "oldies"),
            sceneLabel = "经典怀旧",
            mood = PromptMood.NOSTALGIC,
            energy = PromptEnergy.MEDIUM,
            tempo = PromptTempo.MODERATE,
            queries = listOf("经典 怀旧 金曲", "90年代 华语 老歌"),
            localHints = listOf("经典", "怀旧", "老歌", "复古", "90", "80", "retro", "classic")
        ),
        SceneRule(
            triggers = listOf("华语", "国语", "中文", "mandarin", "chinese", "cpop", "c-pop"),
            sceneLabel = "华语精选",
            language = "华语",
            queries = listOf("华语 热门 精选", "华语 抒情 金曲"),
            localHints = listOf("华语", "国语", "中文", "周杰伦", "林俊杰", "陈奕迅", "邓紫棋", "毛不易", "王菲", "mandarin", "chinese")
        ),
        SceneRule(
            triggers = listOf("粤语", "广东歌", "香港", "cantonese", "cantopop", "hk"),
            sceneLabel = "粤语港风",
            language = "粤语",
            queries = listOf("粤语 经典 金曲", "陈奕迅 张国荣 粤语"),
            localHints = listOf("粤语", "港风", "陈奕迅", "张学友", "张国荣", "beyond", "cantonese")
        ),
        SceneRule(
            triggers = listOf("日语", "日系", "动漫", "二次元", "jpop", "j-pop", "japanese", "anime", "acg"),
            sceneLabel = "日系动漫",
            language = "日语",
            queries = listOf("日系 流行 精选", "动漫 经典 OST"),
            localHints = listOf("日语", "日系", "动漫", "yoasobi", "米津玄师", "radwimps", "anime", "jpop", "ost")
        ),
        SceneRule(
            triggers = listOf("欧美", "英文", "英语", "english", "western", "us", "uk"),
            sceneLabel = "欧美流行",
            language = "欧美",
            queries = listOf("欧美 热门 流行", "欧美 抒情 精选"),
            localHints = listOf("欧美", "英文", "taylor", "weeknd", "coldplay", "billie", "ed sheeran", "english", "pop")
        ),
        SceneRule(
            triggers = listOf("纯音乐", "轻音乐", "钢琴", "古典", "器乐", "配乐", "instrumental", "piano", "classical", "orchestra", "bgm"),
            sceneLabel = "纯音乐",
            language = "纯音乐",
            energy = PromptEnergy.LOW,
            queries = listOf("唯美 钢琴 纯音乐", "治愈 器乐 轻音乐"),
            localHints = listOf("纯音乐", "轻音乐", "钢琴", "古典", "弦乐", "piano", "instrumental", "classical", "ost")
        ),
        SceneRule(
            triggers = listOf("民谣", "吉他", "folk", "acoustic", "indie"),
            sceneLabel = "治愈民谣",
            queries = listOf("华语 治愈 民谣", "原声 吉他 民谣"),
            localHints = listOf("民谣", "吉他", "原声", "folk", "acoustic", "indie")
        ),
        SceneRule(
            triggers = listOf("慢节奏", "慢歌", "slow"),
            sceneLabel = "慢板节奏",
            tempo = PromptTempo.SLOW,
            queries = listOf("慢歌 抒情 精选"),
            localHints = listOf("慢", "抒情", "ballad", "slow")
        ),
        SceneRule(
            triggers = listOf("快节奏", "快歌", "bpm", "hiphop", "hip-hop", "rap", "说唱"),
            sceneLabel = "快节奏律动",
            tempo = PromptTempo.FAST,
            energy = PromptEnergy.HIGH,
            queries = listOf("快节奏 律动 流行", "说唱 Hip-Hop 热门"),
            localHints = listOf("快", "说唱", "rap", "hiphop", "beat", "fast")
        )
    )

    private val explicitCountRegex = Regex("""(?i)(\d{1,3})\s*(?:首|首歌|曲|tracks?|songs?)""")
    private val prefixCountRegex = Regex("""(?i)(?:top|来|要|生成|pick|make|curate)\s*(\d{1,3})\b""")
    private val standaloneCountRegex = Regex("""(?<![\d])(\d{1,3})(?![\d]|年代|s\b)""", RegexOption.IGNORE_CASE)
    private val explicitArtistRegex = Regex("""(?i)(?:歌手|艺人|artist|by)\s*[:：=]?\s*([\u4e00-\u9fa5A-Za-z0-9·\-]{2,24})""")
    private val possessiveArtistRegex = Regex("""([\u4e00-\u9fa5A-Za-z]{2,12})的(?:歌|音乐|单曲|精选)""")
    private val tokenSplitRegex = Regex("""[\s,，。、;/|+]+""")

    private val genericStopWords: Set<String> = buildSet {
        addAll(
            listOf(
                "给我", "帮我", "生成", "创建", "推荐", "一个", "一些", "一份", "适合", "听的",
                "歌单", "歌曲", "音乐", "精选", "模式", "风格", "氛围", "节奏", "列表", "的", "和", "与",
                "a", "an", "the", "for", "with", "and", "of", "to", "me", "my", "make", "create",
                "playlist", "music", "songs", "tracks", "vibe", "vibes", "mood", "list", "mix", "top"
            )
        )
        sceneRules.forEach { rule -> rule.triggers.forEach { add(it.lowercase()) } }
    }

    fun parsePrompt(prompt: String): SmartPromptPlan {
        val trimmed = prompt.trim()
        if (trimmed.isEmpty()) {
            return SmartPromptPlan(
                rawPrompt = "",
                suggestedName = "AI 智能精选歌单",
                moods = listOf(PromptMood.CALM),
                energy = PromptEnergy.MEDIUM,
                tempo = PromptTempo.MODERATE,
                scenes = listOf("每日精选"),
                timeOfDay = null,
                languageHints = emptyList(),
                artistHints = emptyList(),
                targetCount = DEFAULT_TRACK_COUNT,
                moodTags = listOf("精选"),
                searchQueries = listOf("热门 华语 精选", "治愈 流行"),
                localKeywords = emptyList()
            )
        }

        val lower = trimmed.lowercase()
        val targetCount = extractTargetCount(trimmed)

        val moods = LinkedHashSet<PromptMood>()
        val scenes = LinkedHashSet<String>()
        val languages = LinkedHashSet<String>()
        val queries = LinkedHashSet<String>()
        val localHints = LinkedHashSet<String>()
        var energy: PromptEnergy? = null
        var tempo: PromptTempo? = null
        var timeOfDay: PromptTimeOfDay? = null

        for (rule in sceneRules) {
            if (rule.triggers.any { lower.contains(it.lowercase()) }) {
                scenes.add(rule.sceneLabel)
                rule.mood?.let { moods.add(it) }
                if (energy == null && rule.energy != null) energy = rule.energy
                if (tempo == null && rule.tempo != null) tempo = rule.tempo
                if (timeOfDay == null && rule.timeOfDay != null) timeOfDay = rule.timeOfDay
                rule.language?.let { languages.add(it) }
                rule.queries.forEach { queries.add(it) }
                rule.localHints.forEach { localHints.add(it.lowercase()) }
            }
        }

        // Explicit artist extraction
        val artistHints = LinkedHashSet<String>()
        explicitArtistRegex.findAll(trimmed).forEach { m ->
            val candidate = m.groupValues[1].trim()
            if (candidate.isNotEmpty() && candidate.lowercase() !in genericStopWords) {
                artistHints.add(candidate)
            }
        }
        possessiveArtistRegex.findAll(trimmed).forEach { m ->
            val candidate = m.groupValues[1].trim()
            if (candidate.isNotEmpty() && candidate.lowercase() !in genericStopWords) {
                artistHints.add(candidate)
            }
        }

        // Strip count expressions and tokenize remaining meaningful terms
        val withoutCount = explicitCountRegex.replace(trimmed, " ")
            .let { prefixCountRegex.replace(it, " ") }
        val rawTokens = tokenSplitRegex.split(withoutCount)
            .map { it.trim() }
            .filter { it.length >= 2 && it.all { ch -> !ch.isDigit() } }

        for (token in rawTokens) {
            val tokenLower = token.lowercase()
            localHints.add(tokenLower)
            if (tokenLower !in genericStopWords && !tokenLower.endsWith("年代")) {
                artistHints.add(token)
            }
        }

        val orderedQueries = LinkedHashSet<String>()
        if (artistHints.isNotEmpty()) {
            orderedQueries.add(artistHints.take(2).joinToString(" "))
        }
        val directTerms = rawTokens.filter { it.lowercase() !in setOf("给我", "帮我", "生成", "推荐", "歌单", "playlist", "songs", "tracks") }
        if (directTerms.isNotEmpty()) {
            orderedQueries.add(directTerms.take(3).joinToString(" "))
        }
        orderedQueries.addAll(queries)
        if (orderedQueries.isEmpty()) {
            orderedQueries.add(trimmed)
        }

        val moodTags = buildList {
            timeOfDay?.let { add(it.displayName) }
            moods.take(2).forEach { add(it.displayName) }
            languages.take(2).forEach { add(it) }
            energy?.let { add(it.displayName.substringBefore(" ·")) }
        }.distinct().ifEmpty { listOf("自定义场景") }

        val cleanDisplay = explicitCountRegex.replace(trimmed, "").trim().ifBlank { trimmed }
        val suggestedName = when {
            cleanDisplay.length <= 16 -> "AI · $cleanDisplay"
            scenes.isNotEmpty() -> "AI · ${scenes.first()}精选"
            else -> "AI · ${cleanDisplay.take(12)}"
        }

        return SmartPromptPlan(
            rawPrompt = trimmed,
            suggestedName = suggestedName,
            moods = moods.toList(),
            energy = energy,
            tempo = tempo,
            scenes = scenes.toList(),
            timeOfDay = timeOfDay,
            languageHints = languages.toList(),
            artistHints = artistHints.toList(),
            targetCount = targetCount,
            moodTags = moodTags,
            searchQueries = orderedQueries.take(5).toList(),
            localKeywords = (localHints + artistHints.map { it.lowercase() }).toList()
        )
    }

    private fun extractTargetCount(prompt: String): Int {
        explicitCountRegex.find(prompt)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { n ->
            return n.coerceIn(MIN_TRACK_COUNT, MAX_TRACK_COUNT)
        }
        prefixCountRegex.find(prompt)?.groupValues?.getOrNull(1)?.toIntOrNull()?.let { n ->
            return n.coerceIn(MIN_TRACK_COUNT, MAX_TRACK_COUNT)
        }
        // Fallback: trailing or standalone count number (skip years >= 1900 or decades like 80/90年代)
        val candidates = standaloneCountRegex.findAll(prompt)
            .mapNotNull { it.groupValues[1].toIntOrNull() }
            .filter { it in 1..200 && it !in setOf(60, 70, 80, 90) }
            .toList()
        val chosen = candidates.lastOrNull() ?: return DEFAULT_TRACK_COUNT
        return chosen.coerceIn(MIN_TRACK_COUNT, MAX_TRACK_COUNT)
    }

    fun scoreAndCurate(
        prompt: String,
        libraryTracks: List<Track>,
        favorites: List<Track> = emptyList(),
        history: List<PlayHistoryEntry> = emptyList(),
        tagsByTrack: Map<String, List<String>> = emptyMap(),
        remoteCandidates: List<Track> = emptyList(),
        fillFromPoolIfShort: Boolean = true,
        zoneId: ZoneId = ZoneId.systemDefault()
    ): SmartPromptGenerationResult {
        val plan = parsePrompt(prompt)
        return scoreAndCurate(
            plan = plan,
            libraryTracks = libraryTracks,
            favorites = favorites,
            history = history,
            tagsByTrack = tagsByTrack,
            remoteCandidates = remoteCandidates,
            fillFromPoolIfShort = fillFromPoolIfShort,
            zoneId = zoneId
        )
    }

    fun scoreAndCurate(
        plan: SmartPromptPlan,
        libraryTracks: List<Track>,
        favorites: List<Track> = emptyList(),
        history: List<PlayHistoryEntry> = emptyList(),
        tagsByTrack: Map<String, List<String>> = emptyMap(),
        remoteCandidates: List<Track> = emptyList(),
        fillFromPoolIfShort: Boolean = true,
        zoneId: ZoneId = ZoneId.systemDefault()
    ): SmartPromptGenerationResult {
        val favoriteKeys = favorites.map { it.stableKey }.toSet()
        val historyByKey = history.associateBy { it.track.stableKey }

        // Deduplicate pool preserving priority: favorites -> history -> library -> remote
        val dedupedPool = LinkedHashMap<String, Track>()
        val allSources = buildList {
            addAll(favorites)
            history.forEach { add(it.track) }
            addAll(libraryTracks)
            addAll(remoteCandidates)
        }
        for (track in allSources) {
            val normKey = "${LyricMatcher.cleanTitle(track.title)}|${track.artist.trim().lowercase()}"
            if (!dedupedPool.containsKey(normKey)) {
                dedupedPool[normKey] = track
            }
        }

        val scoredCandidates = ArrayList<ScoredTrackCandidate>(dedupedPool.size)
        for (track in dedupedPool.values) {
            val haystack = buildString {
                append(track.title).append(' ')
                append(track.artist).append(' ')
                append(track.album.orEmpty()).append(' ')
                append(track.platformCode.orEmpty())
            }.lowercase()
            val simplifiedHaystack = LyricMatcher.toSimplified(haystack)
            val tags = tagsByTrack[track.stableKey].orEmpty()
            val tagsLower = tags.map { it.trimStart('#').lowercase() }

            var score = 0.0
            val reasons = mutableListOf<String>()

            // 1. Artist hint match (highest signal)
            val artistLower = LyricMatcher.toSimplified(track.artist.lowercase())
            for (hint in plan.artistHints) {
                val cleanHint = LyricMatcher.toSimplified(hint.lowercase())
                if (cleanHint.isNotEmpty() && (artistLower.contains(cleanHint) || simplifiedHaystack.contains(cleanHint))) {
                    score += if (artistLower.contains(cleanHint)) 24.0 else 12.0
                    reasons.add("匹配「$hint」")
                }
            }

            // 2. Custom user tag match
            for (kw in plan.localKeywords) {
                if (kw.isEmpty()) continue
                if (tagsLower.any { it.contains(kw) || kw.contains(it) }) {
                    score += 14.0
                    if (reasons.size < 3) reasons.add("标签 #$kw")
                }
            }

            // 3. Title / artist / album / language keyword match
            var kwHits = 0
            for (kw in plan.localKeywords) {
                if (kw.length < 2) continue
                val simpKw = LyricMatcher.toSimplified(kw)
                if (simplifiedHaystack.contains(simpKw)) {
                    score += if (simpKw.length >= 3) 7.0 else 5.0
                    kwHits++
                    if (reasons.size < 3) reasons.add("词条「$kw」")
                }
            }

            // 4. Language script bonus (Chinese / Japanese / English)
            if ("华语" in plan.languageHints && containsCjk(track.title)) {
                score += 6.0
                if (reasons.size < 3) reasons.add("华语曲目")
            }
            if ("日语" in plan.languageHints && containsKana(track.title + track.artist)) {
                score += 8.0
                if (reasons.size < 3) reasons.add("日语曲目")
            }
            if ("欧美" in plan.languageHints && isMostlyLatin(track.title)) {
                score += 6.0
                if (reasons.size < 3) reasons.add("欧美曲目")
            }

            // 5. Energy & tempo duration/title heuristics
            val duration = track.durationSec ?: 0.0
            when (plan.energy) {
                PromptEnergy.HIGH -> {
                    if (duration in 140.0..250.0) score += 2.5
                }
                PromptEnergy.LOW -> {
                    if (duration >= 210.0) score += 2.5
                }
                else -> Unit
            }

            // 6. Time-of-day play history affinity
            val hist = historyByKey[track.stableKey]
            if (hist != null) {
                val playBonus = min(10.0, hist.playCount * 1.5)
                score += playBonus
                if (plan.timeOfDay != null) {
                    val playedHour = Instant.ofEpochMilli(hist.lastPlayedAtMs).atZone(zoneId).hour
                    val inWindow = when (plan.timeOfDay) {
                        PromptTimeOfDay.LATE_NIGHT -> playedHour >= 22 || playedHour <= 4
                        else -> playedHour in plan.timeOfDay.hourRange
                    }
                    if (inWindow) {
                        score += 8.0
                        if (reasons.size < 3) reasons.add("${plan.timeOfDay.displayName}常听")
                    }
                }
            }

            // 7. Favorite affinity
            if (track.stableKey in favoriteKeys) {
                score += 5.0
                if (reasons.isEmpty()) reasons.add("我的收藏")
            }

            // 8. Remote catalog candidate baseline (came from prompt-derived search query)
            if (remoteCandidates.any { it.stableKey == track.stableKey } && kwHits == 0) {
                score += 4.0
                if (reasons.isEmpty()) reasons.add("场景检索")
            }

            if (score > 0.0 || fillFromPoolIfShort) {
                scoredCandidates.add(
                    ScoredTrackCandidate(
                        track = track,
                        score = score,
                        matchedReasons = reasons.distinct().take(3)
                    )
                )
            }
        }

        val sorted = scoredCandidates.sortedWith(
            compareByDescending<ScoredTrackCandidate> { it.score }
                .thenByDescending { it.track.stableKey in favoriteKeys }
                .thenBy { it.track.title }
        )

        // Apply gentle artist diversity unless user explicitly asked for specific artist(s)
        val selected = if (plan.artistHints.isNotEmpty()) {
            sorted.take(plan.targetCount)
        } else {
            applyArtistDiversity(sorted, plan.targetCount)
        }

        return SmartPromptGenerationResult(
            plan = plan,
            tracks = selected.map { it.track },
            scored = selected
        )
    }

    suspend fun generateWithCatalog(
        prompt: String,
        libraryTracks: List<Track>,
        favorites: List<Track> = emptyList(),
        history: List<PlayHistoryEntry> = emptyList(),
        tagsByTrack: Map<String, List<String>> = emptyMap(),
        catalogService: CatalogService? = null,
        allowRemoteSearch: Boolean = true
    ): SmartPromptGenerationResult {
        val plan = parsePrompt(prompt)
        val remoteTracks = mutableListOf<Track>()
        if (catalogService != null && allowRemoteSearch) {
            for (query in plan.searchQueries.take(3)) {
                val hits = try {
                    catalogService.searchAll(query)
                } catch (c: CancellationException) {
                    throw c
                } catch (_: Throwable) {
                    emptyList()
                }
                remoteTracks.addAll(hits.take(12))
                if (remoteTracks.size >= plan.targetCount) break
            }
        }
        return scoreAndCurate(
            plan = plan,
            libraryTracks = libraryTracks,
            favorites = favorites,
            history = history,
            tagsByTrack = tagsByTrack,
            remoteCandidates = remoteTracks
        )
    }

    private fun applyArtistDiversity(
        ranked: List<ScoredTrackCandidate>,
        limit: Int
    ): List<ScoredTrackCandidate> {
        val result = ArrayList<ScoredTrackCandidate>(min(limit, ranked.size))
        val deferred = ArrayList<ScoredTrackCandidate>()
        val artistCounts = HashMap<String, Int>()
        val maxPerArtist = if (limit <= 12) 2 else 3

        for (item in ranked) {
            if (result.size >= limit) break
            val artistKey = item.track.artist.trim().lowercase()
            val count = artistCounts[artistKey] ?: 0
            if (artistKey.isEmpty() || count < maxPerArtist) {
                result.add(item)
                artistCounts[artistKey] = count + 1
            } else {
                deferred.add(item)
            }
        }
        for (item in deferred) {
            if (result.size >= limit) break
            result.add(item)
        }
        return result
    }

    private fun containsCjk(text: String): Boolean =
        text.any { it in '\u4E00'..'\u9FFF' }

    private fun containsKana(text: String): Boolean =
        text.any { it in '\u3040'..'\u30FF' }

    private fun isMostlyLatin(text: String): Boolean {
        val letters = text.filter { it.isLetter() }
        if (letters.isEmpty()) return false
        val latin = letters.count { it in 'A'..'Z' || it in 'a'..'z' }
        return latin.toDouble() / letters.length.toDouble() >= 0.7
    }
}
