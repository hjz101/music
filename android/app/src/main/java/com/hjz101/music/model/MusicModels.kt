package com.hjz101.music.model

import kotlinx.serialization.Serializable

@Serializable
enum class AudioQuality(val code: String, val displayName: String, val lxKey: String, val mfKey: String) {
    Q128K("128k", "标准 128k", "128k", "low"),
    Q320K("320k", "极高 320k", "320k", "standard"),
    FLAC("flac", "无损 FLAC", "flac", "high"),
    FLAC24("flac24bit", "Hi-Res 24bit", "flac24bit", "super");

    fun fallbackChain(): List<AudioQuality> {
        val ordered = listOf(FLAC24, FLAC, Q320K, Q128K)
        val idx = ordered.indexOf(this).coerceAtLeast(0)
        return ordered.subList(idx, ordered.size)
    }
}

@Serializable
enum class PlayMode {
    SEQUENTIAL,
    LOOP_ALL,
    LOOP_ONE,
    SHUFFLE;

    fun next(): PlayMode = when (this) {
        SEQUENTIAL -> LOOP_ALL
        LOOP_ALL -> LOOP_ONE
        LOOP_ONE -> SHUFFLE
        SHUFFLE -> SEQUENTIAL
    }
}

@Serializable
enum class PluginProtocolKind {
    MUSICFREE,
    LX,
    QT,
    CR3
}

object PlatformCode {
    fun normalize(raw: String?): String? {
        val cleaned = raw?.trim()?.lowercase().orEmpty()
        if (cleaned.isEmpty()) return null
        return when {
            cleaned == "tx" || cleaned.contains("qq") || cleaned.contains("tencent") -> "tx"
            cleaned == "wy" || cleaned.contains("netease") || cleaned.contains("网易") || cleaned.contains("163") -> "wy"
            cleaned == "kg" || cleaned.contains("kugou") || cleaned.contains("酷狗") -> "kg"
            cleaned == "kw" || cleaned.contains("kuwo") || cleaned.contains("酷我") -> "kw"
            cleaned == "mg" || cleaned.contains("migu") || cleaned.contains("咪咕") -> "mg"
            cleaned == "qs" || cleaned.contains("qishui") || cleaned.contains("汽水") -> "qs"
            else -> cleaned
        }
    }
}

@Serializable
data class Track(
    val id: String,
    val sourceId: String,
    val platformCode: String? = null,
    val title: String,
    val artist: String,
    val album: String? = null,
    val artworkUrl: String? = null,
    val durationSec: Double? = null,
    val rawPayloadJson: String? = null
) {
    val stableKey: String get() = "$sourceId::$id"
}

@Serializable
data class InstalledPlugin(
    val id: String,
    val name: String,
    val version: String = "0.0.0",
    val protocol: PluginProtocolKind,
    val isEnabled: Boolean = true,
    val fileName: String,
    val sourceUrl: String? = null,
    val supportedPlatforms: List<String> = emptyList()
)

data class ResolvedMediaSource(
    val url: String,
    val headers: Map<String, String> = emptyMap(),
    val quality: AudioQuality,
    val resolverId: String
)

enum class LyricAlignment {
    CENTER,
    START,
    END
}

data class LyricWord(
    val text: String,
    val startSec: Double,
    val endSec: Double
)

data class LyricLine(
    val timeSec: Double,
    val text: String,
    val translation: String? = null,
    val endTimeSec: Double? = null,
    val words: List<LyricWord> = emptyList(),
    val alignment: LyricAlignment = LyricAlignment.CENTER
)

data class LyricDocument(
    val lines: List<LyricLine>,
    val isSynced: Boolean
) {
    val hasWordTiming: Boolean get() = lines.any { it.words.isNotEmpty() }

    fun activeLineIndex(atSeconds: Double): Int? {
        if (!isSynced || lines.isEmpty()) return null
        var result: Int? = null
        for (i in lines.indices) {
            if (lines[i].timeSec <= atSeconds + 0.05) {
                result = i
            } else {
                break
            }
        }
        return result
    }

    fun effectiveEndTime(index: Int): Double {
        val line = lines.getOrNull(index) ?: return 0.0
        val explicit = line.endTimeSec
        if (explicit != null && explicit > line.timeSec + 0.05) return explicit
        val next = lines.getOrNull(index + 1)
        if (next != null && next.timeSec > line.timeSec + 0.05) return next.timeSec
        return line.timeSec + 4.0
    }
}
