package com.hjz101.music.podcast

import com.hjz101.music.model.Track
import com.hjz101.music.plugin.BridgeHttpRequest
import com.hjz101.music.plugin.HttpBridgeClient
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.OkHttpBridgeClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.File
import java.io.StringReader
import java.net.URI
import java.net.URLEncoder
import java.util.UUID
import javax.xml.parsers.SAXParserFactory

@Serializable
data class PodcastFeed(
    val id: String,
    val feedUrl: String,
    val title: String,
    val author: String,
    val artworkUrl: String? = null,
    val description: String? = null,
    val addedAtMs: Long = System.currentTimeMillis()
)

@Serializable
data class PodcastEpisode(
    val id: String,
    val feedUrl: String,
    val feedTitle: String,
    val title: String,
    val author: String,
    val audioUrl: String,
    val artworkUrl: String? = null,
    val durationSec: Double? = null,
    val publishedDate: String? = null,
    val summary: String? = null
) {
    fun toTrack(): Track = Track(
        id = id,
        sourceId = PodcastRadioService.SOURCE_ID,
        platformCode = "podcast",
        title = title,
        artist = author.ifBlank { feedTitle },
        album = feedTitle,
        artworkUrl = artworkUrl,
        durationSec = durationSec,
        rawPayloadJson = buildJsonObject {
            put("streamUrl", audioUrl)
            put("streamURL", audioUrl)
            put("isLive", false)
            put("sourceKind", "podcast")
            put("feedUrl", feedUrl)
        }.toString()
    )
}

@Serializable
data class RadioStation(
    val id: String = UUID.randomUUID().toString().take(12),
    val name: String,
    val subtitle: String = "网络广播",
    val streamUrl: String,
    val artworkUrl: String? = null,
    val country: String? = null,
    val tags: List<String> = emptyList(),
    val bitrateKbps: Int? = null,
    val isCustom: Boolean = true
) {
    fun toTrack(): Track = Track(
        id = "radio-$id",
        sourceId = PodcastRadioService.SOURCE_ID,
        platformCode = "radio",
        title = name,
        artist = subtitle.ifBlank { "网络广播" },
        album = "全球网络电台",
        artworkUrl = artworkUrl,
        durationSec = null,
        rawPayloadJson = buildJsonObject {
            put("streamUrl", streamUrl)
            put("streamURL", streamUrl)
            put("isLive", true)
            put("sourceKind", "radio")
        }.toString()
    )
}

data class ParsedPodcastFeed(
    val feed: PodcastFeed,
    val episodes: List<PodcastEpisode>
)

sealed class PodcastParseException(message: String) : Exception(message) {
    class UnsafeXml : PodcastParseException("检测到不安全的 XML 实体/DTD 声明，已拒绝解析。")
    class InvalidUrl : PodcastParseException("请输入合法的 http:// 或 https:// 链接。")
    class InvalidFeed(detail: String = "无法解析播客 RSS 内容") : PodcastParseException(detail)
}

data class PodcastRadioUiState(
    val feeds: List<PodcastFeed> = emptyList(),
    val selectedFeedUrl: String? = null,
    val episodesByFeed: Map<String, List<PodcastEpisode>> = emptyMap(),
    val customStations: List<RadioStation> = emptyList(),
    val builtInStations: List<RadioStation> = PodcastRadioService.BUILT_IN_STATIONS,
    val radioSearchResults: List<RadioStation> = emptyList(),
    val isLoadingFeed: Boolean = false,
    val isSearchingRadio: Boolean = false,
    val statusMessage: String? = null,
    val lastError: String? = null
) {
    val allLocalStations: List<RadioStation> get() = customStations + builtInStations
    val selectedFeed: PodcastFeed? get() = feeds.firstOrNull { it.feedUrl == selectedFeedUrl }
    val selectedEpisodes: List<PodcastEpisode> get() = selectedFeedUrl?.let { episodesByFeed[it] }.orEmpty()
}

/**
 * XXE-hardened RSS 2.0 / iTunes podcast XML parser.
 * Rejects any DTD / ENTITY declarations before parsing and disables all external entity features.
 */
object RssPodcastXmlParser {
    private val unsafeDtdOrEntityRegex = Regex("""<!\s*(?:DOCTYPE|ENTITY)\b""", RegexOption.IGNORE_CASE)
    private val htmlTagRegex = Regex("""<[^>]+>""")

    fun isSafeHttpUrl(raw: String?): Boolean {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return false
        val uri = runCatching { URI(trimmed) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase()
        return (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
    }

    fun parseDurationSeconds(raw: String?): Double? {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        trimmed.toDoubleOrNull()?.let { secs ->
            if (secs.isFinite() && secs > 0.0) return secs
        }
        val parts = trimmed.split(":").mapNotNull { it.trim().toDoubleOrNull() }
        return when (parts.size) {
            3 -> (parts[0] * 3600.0 + parts[1] * 60.0 + parts[2]).takeIf { it > 0.0 }
            2 -> (parts[0] * 60.0 + parts[1]).takeIf { it > 0.0 }
            else -> null
        }
    }

    fun parse(xmlText: String, feedUrl: String): ParsedPodcastFeed {
        if (xmlText.isBlank()) throw PodcastParseException.InvalidFeed("RSS 响应为空")
        if (unsafeDtdOrEntityRegex.containsMatchIn(xmlText)) {
            throw PodcastParseException.UnsafeXml()
        }

        val factory = SAXParserFactory.newInstance().apply {
            isNamespaceAware = true
            isValidating = false
            runCatching { isXIncludeAware = false }
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
            runCatching { setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false) }
        }

        val handler = RssSaxHandler(feedUrl)
        try {
            val parser = factory.newSAXParser()
            parser.parse(InputSource(StringReader(xmlText)), handler)
        } catch (e: PodcastParseException) {
            throw e
        } catch (e: Exception) {
            val msg = e.message.orEmpty()
            if (msg.contains("DOCTYPE", ignoreCase = true) || msg.contains("ENTITY", ignoreCase = true)) {
                throw PodcastParseException.UnsafeXml()
            }
            throw PodcastParseException.InvalidFeed("RSS XML 解析失败：${LogRedactor.redact(msg)}")
        }

        if (handler.channelTitle.isBlank() && handler.episodes.isEmpty()) {
            throw PodcastParseException.InvalidFeed("未在 RSS 中找到有效的频道标题或音频单集")
        }

        val fallbackHost = runCatching { URI(feedUrl).host }.getOrNull().orEmpty()
        val resolvedTitle = handler.channelTitle.ifBlank { fallbackHost.ifBlank { "未命名播客" } }
        val resolvedAuthor = handler.channelAuthor.ifBlank { resolvedTitle }
        val feed = PodcastFeed(
            id = feedUrl,
            feedUrl = feedUrl,
            title = resolvedTitle,
            author = resolvedAuthor,
            artworkUrl = handler.channelArtworkUrl,
            description = handler.channelDescription.takeIf { it.isNotBlank() }
        )
        val episodes = handler.episodes.map { raw ->
            PodcastEpisode(
                id = raw.guid.ifBlank { raw.audioUrl },
                feedUrl = feedUrl,
                feedTitle = resolvedTitle,
                title = raw.title.ifBlank { "未命名单集" },
                author = raw.author.ifBlank { resolvedAuthor },
                audioUrl = raw.audioUrl,
                artworkUrl = raw.artworkUrl ?: feed.artworkUrl,
                durationSec = raw.durationSec,
                publishedDate = raw.pubDate.takeIf { it.isNotBlank() },
                summary = raw.summary.takeIf { it.isNotBlank() }
            )
        }
        return ParsedPodcastFeed(feed = feed, episodes = episodes)
    }

    private class RssSaxHandler(private val feedUrl: String) : DefaultHandler() {
        data class RawEpisode(
            val guid: String,
            val title: String,
            val author: String,
            val audioUrl: String,
            val artworkUrl: String?,
            val durationSec: Double?,
            val pubDate: String,
            val summary: String
        )

        var channelTitle: String = ""
        var channelAuthor: String = ""
        var channelDescription: String = ""
        var channelArtworkUrl: String? = null
        val episodes = mutableListOf<RawEpisode>()

        private var inItem = false
        private var inChannelImage = false
        private val textBuf = StringBuilder()

        private var itemGuid = ""
        private var itemTitle = ""
        private var itemAuthor = ""
        private var itemAudioUrl: String? = null
        private var itemArtworkUrl: String? = null
        private var itemDurationSec: Double? = null
        private var itemPubDate = ""
        private var itemSummary = ""

        override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes?) {
            val tag = normalizeTag(localName, qName)
            textBuf.setLength(0)

            when (tag) {
                "item" -> {
                    inItem = true
                    itemGuid = ""
                    itemTitle = ""
                    itemAuthor = ""
                    itemAudioUrl = null
                    itemArtworkUrl = null
                    itemDurationSec = null
                    itemPubDate = ""
                    itemSummary = ""
                }
                "image" -> {
                    if (!inItem) inChannelImage = true
                }
                "itunes:image" -> {
                    val href = attributes?.getValue("href")?.trim()
                    if (isSafeHttpUrl(href)) {
                        if (inItem) {
                            if (itemArtworkUrl == null) itemArtworkUrl = href
                        } else if (channelArtworkUrl == null) {
                            channelArtworkUrl = href
                        }
                    }
                }
                "enclosure" -> {
                    if (inItem) {
                        val url = attributes?.getValue("url")?.trim()
                        val type = attributes?.getValue("type")?.trim()?.lowercase().orEmpty()
                        if (isSafeHttpUrl(url)) {
                            val lowerUrl = url!!.lowercase()
                            val isAudioLike = type.isEmpty() ||
                                type.startsWith("audio/") ||
                                lowerUrl.contains(".mp3") ||
                                lowerUrl.contains(".m4a") ||
                                lowerUrl.contains(".aac") ||
                                lowerUrl.contains(".ogg") ||
                                lowerUrl.contains(".opus") ||
                                lowerUrl.contains(".flac") ||
                                lowerUrl.contains(".wav")
                            if (isAudioLike && itemAudioUrl == null) {
                                itemAudioUrl = url
                            }
                        }
                    }
                }
            }
        }

        override fun characters(ch: CharArray, start: Int, length: Int) {
            if (textBuf.length < MAX_ELEMENT_CHARS) {
                val allowed = minOf(length, MAX_ELEMENT_CHARS - textBuf.length)
                textBuf.append(ch, start, allowed)
            }
        }

        override fun endElement(uri: String?, localName: String?, qName: String?) {
            val tag = normalizeTag(localName, qName)
            val text = textBuf.toString().trim()

            if (inItem) {
                when (tag) {
                    "title" -> if (itemTitle.isEmpty()) itemTitle = text
                    "guid" -> if (itemGuid.isEmpty()) itemGuid = text
                    "itunes:author", "author", "dc:creator" -> if (itemAuthor.isEmpty()) itemAuthor = text
                    "itunes:duration", "duration" -> if (itemDurationSec == null) itemDurationSec = parseDurationSeconds(text)
                    "pubdate" -> if (itemPubDate.isEmpty()) itemPubDate = text
                    "description", "itunes:summary", "summary" -> {
                        if (itemSummary.isEmpty()) itemSummary = stripHtml(text)
                    }
                    "item" -> {
                        val audio = itemAudioUrl
                        if (audio != null) {
                            episodes.add(
                                RawEpisode(
                                    guid = itemGuid,
                                    title = itemTitle,
                                    author = itemAuthor,
                                    audioUrl = audio,
                                    artworkUrl = itemArtworkUrl,
                                    durationSec = itemDurationSec,
                                    pubDate = itemPubDate,
                                    summary = itemSummary
                                )
                            )
                        }
                        inItem = false
                    }
                }
            } else if (inChannelImage) {
                when (tag) {
                    "url" -> if (channelArtworkUrl == null && isSafeHttpUrl(text)) channelArtworkUrl = text
                    "image" -> inChannelImage = false
                }
            } else {
                when (tag) {
                    "title" -> if (channelTitle.isEmpty()) channelTitle = text
                    "itunes:author", "author" -> if (channelAuthor.isEmpty()) channelAuthor = text
                    "description", "itunes:summary" -> if (channelDescription.isEmpty()) channelDescription = stripHtml(text)
                }
            }
            textBuf.setLength(0)
        }

        private fun normalizeTag(localName: String?, qName: String?): String {
            val q = qName?.trim()?.lowercase().orEmpty()
            if (q.isNotEmpty()) return q
            return localName?.trim()?.lowercase().orEmpty()
        }

        private fun stripHtml(raw: String): String =
            htmlTagRegex.replace(raw, "").replace(Regex("""\s+"""), " ").trim()

        companion object {
            private const val MAX_ELEMENT_CHARS = 16_384
        }
    }
}

/**
 * Podcast RSS subscription manager & Global Internet Radio browser service.
 */
class PodcastRadioService(
    private val storageDir: File,
    private val httpClient: HttpBridgeClient = OkHttpBridgeClient()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val mutex = Mutex()

    private val feedsFile = File(storageDir, "podcast_feeds.json")
    private val episodesFile = File(storageDir, "podcast_episodes.json")
    private val customStationsFile = File(storageDir, "custom_radio_stations.json")

    private val _state = MutableStateFlow(PodcastRadioUiState())
    val state: StateFlow<PodcastRadioUiState> = _state.asStateFlow()

    init {
        storageDir.mkdirs()
        loadInitialState()
    }

    suspend fun subscribeFeed(urlInput: String): Result<ParsedPodcastFeed> {
        val cleanUrl = urlInput.trim()
        if (!RssPodcastXmlParser.isSafeHttpUrl(cleanUrl)) {
            val err = PodcastParseException.InvalidUrl()
            _state.update { it.copy(lastError = err.message) }
            return Result.failure(err)
        }

        _state.update { it.copy(isLoadingFeed = true, lastError = null, statusMessage = "正在拉取播客 RSS…") }
        return runCatching {
            val parsed = fetchAndParseFeed(cleanUrl)
            mutex.withLock {
                val updatedFeeds = listOf(parsed.feed) + _state.value.feeds.filterNot { it.feedUrl == parsed.feed.feedUrl }
                val updatedEpisodes = _state.value.episodesByFeed + (parsed.feed.feedUrl to parsed.episodes)
                persistFeedsLocked(updatedFeeds)
                persistEpisodesLocked(updatedEpisodes)
                _state.update {
                    it.copy(
                        feeds = updatedFeeds,
                        selectedFeedUrl = parsed.feed.feedUrl,
                        episodesByFeed = updatedEpisodes,
                        isLoadingFeed = false,
                        statusMessage = "已订阅「${parsed.feed.title}」（${parsed.episodes.size} 期单集）",
                        lastError = null
                    )
                }
            }
            parsed
        }.onFailure { err ->
            _state.update {
                it.copy(
                    isLoadingFeed = false,
                    lastError = LogRedactor.redact(err.message ?: "订阅播客失败")
                )
            }
        }
    }

    suspend fun refreshFeed(feedUrl: String): Result<ParsedPodcastFeed> = subscribeFeed(feedUrl)

    fun selectFeed(feedUrl: String) {
        _state.update { it.copy(selectedFeedUrl = feedUrl) }
    }

    suspend fun removeFeed(feedUrl: String) = mutex.withLock {
        val nextFeeds = _state.value.feeds.filterNot { it.feedUrl == feedUrl }
        val nextEpisodes = _state.value.episodesByFeed - feedUrl
        persistFeedsLocked(nextFeeds)
        persistEpisodesLocked(nextEpisodes)
        _state.update {
            it.copy(
                feeds = nextFeeds,
                selectedFeedUrl = if (it.selectedFeedUrl == feedUrl) nextFeeds.firstOrNull()?.feedUrl else it.selectedFeedUrl,
                episodesByFeed = nextEpisodes,
                statusMessage = "已取消订阅"
            )
        }
    }

    suspend fun addCustomStation(name: String, subtitle: String, streamUrl: String): Result<RadioStation> {
        val cleanUrl = streamUrl.trim()
        if (!RssPodcastXmlParser.isSafeHttpUrl(cleanUrl)) {
            val err = PodcastParseException.InvalidUrl()
            _state.update { it.copy(lastError = err.message) }
            return Result.failure(err)
        }
        val cleanName = name.trim().ifEmpty { runCatching { URI(cleanUrl).host }.getOrNull().orEmpty().ifBlank { "自定义电台" } }
        val cleanSub = subtitle.trim().ifEmpty { "自定义广播流" }
        val station = RadioStation(
            name = cleanName,
            subtitle = cleanSub,
            streamUrl = cleanUrl,
            isCustom = true
        )
        mutex.withLock {
            val next = listOf(station) + _state.value.customStations.filterNot { it.streamUrl == cleanUrl }
            persistCustomStationsLocked(next)
            _state.update {
                it.copy(
                    customStations = next,
                    statusMessage = "已添加自定义电台「$cleanName」",
                    lastError = null
                )
            }
        }
        return Result.success(station)
    }

    suspend fun removeCustomStation(stationId: String) = mutex.withLock {
        val next = _state.value.customStations.filterNot { it.id == stationId }
        persistCustomStationsLocked(next)
        _state.update { it.copy(customStations = next, statusMessage = "已删除自定义电台") }
    }

    /**
     * Queries the public Radio Browser API for global internet radio stations.
     */
    suspend fun searchRadioBrowser(
        query: String = "",
        tag: String? = null,
        countryCode: String? = null,
        limit: Int = 25
    ): Result<List<RadioStation>> {
        val cleanQuery = query.trim()
        val cleanTag = tag?.trim().orEmpty()
        val cleanCountry = countryCode?.trim()?.uppercase().orEmpty()
        val boundedLimit = limit.coerceIn(1, 50)

        _state.update { it.copy(isSearchingRadio = true, lastError = null) }
        return withContext(Dispatchers.IO) {
            val params = mutableListOf(
                "limit=$boundedLimit",
                "hidebroken=true",
                "order=votes",
                "reverse=true"
            )
            if (cleanQuery.isNotEmpty()) params.add("name=${URLEncoder.encode(cleanQuery, "UTF-8")}")
            if (cleanTag.isNotEmpty()) params.add("tag=${URLEncoder.encode(cleanTag, "UTF-8")}")
            if (cleanCountry.isNotEmpty()) params.add("countrycode=${URLEncoder.encode(cleanCountry, "UTF-8")}")
            val queryString = params.joinToString("&")

            var lastErr: Throwable? = null
            for (mirror in RADIO_BROWSER_MIRRORS) {
                val url = "$mirror/json/stations/search?$queryString"
                val attempt = runCatching {
                    val resp = httpClient.send(
                        BridgeHttpRequest(
                            url = url,
                            method = "GET",
                            headers = mapOf(
                                "User-Agent" to "XinranMusic/1.0 (Android)",
                                "Accept" to "application/json"
                            ),
                            timeoutMs = 12_000
                        )
                    )
                    if (resp.statusCode !in 200..299) error("Radio Browser 返回 HTTP ${resp.statusCode}")
                    parseRadioBrowserJson(resp.body)
                }
                if (attempt.isSuccess) {
                    val stations = attempt.getOrThrow()
                    _state.update {
                        it.copy(
                            radioSearchResults = stations,
                            isSearchingRadio = false,
                            statusMessage = if (stations.isEmpty()) "未找到匹配的在线电台" else "找到 ${stations.size} 个全球电台",
                            lastError = null
                        )
                    }
                    return@withContext Result.success(stations)
                } else {
                    lastErr = attempt.exceptionOrNull()
                }
            }
            val err = lastErr ?: IllegalStateException("全球电台检索失败")
            _state.update {
                it.copy(
                    isSearchingRadio = false,
                    lastError = LogRedactor.redact(err.message ?: "全球电台检索失败")
                )
            }
            Result.failure(err)
        }
    }

    internal fun parseRadioBrowserJson(body: String): List<RadioStation> {
        val arr = json.parseToJsonElement(body).jsonArray
        val out = ArrayList<RadioStation>(arr.size)
        for (el in arr) {
            val obj = el.jsonObject
            val rawUrl = (obj["url_resolved"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: (obj["url"] as? JsonPrimitive)?.contentOrNull
                ?: continue
            if (!RssPodcastXmlParser.isSafeHttpUrl(rawUrl)) continue
            val uuid = (obj["stationuuid"] as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() }
                ?: UUID.randomUUID().toString().take(12)
            val name = (obj["name"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            if (name.isEmpty()) continue
            val country = (obj["country"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            val tagsRaw = (obj["tags"] as? JsonPrimitive)?.contentOrNull.orEmpty()
            val tags = tagsRaw.split(",").map { it.trim() }.filter { it.isNotEmpty() }.take(4)
            val bitrate = (obj["bitrate"] as? JsonPrimitive)?.contentOrNull?.toIntOrNull()?.takeIf { it > 0 }
            val favicon = (obj["favicon"] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { RssPodcastXmlParser.isSafeHttpUrl(it) }
            val subtitleParts = buildList {
                if (country != null) add(country)
                if (tags.isNotEmpty()) add(tags.take(2).joinToString(" / "))
                if (bitrate != null) add("${bitrate}kbps")
            }
            out.add(
                RadioStation(
                    id = uuid,
                    name = name,
                    subtitle = subtitleParts.joinToString(" · ").ifBlank { "全球网络电台" },
                    streamUrl = rawUrl,
                    artworkUrl = favicon,
                    country = country,
                    tags = tags,
                    bitrateKbps = bitrate,
                    isCustom = false
                )
            )
        }
        return out
    }

    private suspend fun fetchAndParseFeed(url: String): ParsedPodcastFeed = withContext(Dispatchers.IO) {
        val resp = httpClient.send(
            BridgeHttpRequest(
                url = url,
                method = "GET",
                headers = mapOf(
                    "User-Agent" to "XinranMusic/1.0 PodcastClient",
                    "Accept" to "application/rss+xml, application/xml, text/xml"
                ),
                timeoutMs = 20_000
            )
        )
        if (resp.statusCode !in 200..299) {
            throw PodcastParseException.InvalidFeed("拉取 RSS 失败（HTTP ${resp.statusCode}）")
        }
        RssPodcastXmlParser.parse(resp.body, url)
    }

    private fun loadInitialState() {
        val feeds = if (feedsFile.exists()) {
            runCatching { json.decodeFromString<List<PodcastFeed>>(feedsFile.readText(Charsets.UTF_8)) }.getOrDefault(emptyList())
        } else emptyList()
        val episodes = if (episodesFile.exists()) {
            runCatching { json.decodeFromString<Map<String, List<PodcastEpisode>>>(episodesFile.readText(Charsets.UTF_8)) }.getOrDefault(emptyMap())
        } else emptyMap()
        val custom = if (customStationsFile.exists()) {
            runCatching { json.decodeFromString<List<RadioStation>>(customStationsFile.readText(Charsets.UTF_8)) }.getOrDefault(emptyList())
        } else emptyList()
        _state.value = PodcastRadioUiState(
            feeds = feeds,
            selectedFeedUrl = feeds.firstOrNull()?.feedUrl,
            episodesByFeed = episodes,
            customStations = custom
        )
    }

    private suspend fun persistFeedsLocked(feeds: List<PodcastFeed>) = withContext(Dispatchers.IO) {
        writeAtomic(feedsFile, json.encodeToString(feeds))
    }

    private suspend fun persistEpisodesLocked(map: Map<String, List<PodcastEpisode>>) = withContext(Dispatchers.IO) {
        writeAtomic(episodesFile, json.encodeToString(map))
    }

    private suspend fun persistCustomStationsLocked(stations: List<RadioStation>) = withContext(Dispatchers.IO) {
        writeAtomic(customStationsFile, json.encodeToString(stations))
    }

    private fun writeAtomic(file: File, content: String) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${file.name}.tmp")
        tmp.writeText(content, Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(content, Charsets.UTF_8)
            tmp.delete()
        }
    }

    companion object {
        const val SOURCE_ID = "builtin.podcast_radio"

        private val RADIO_BROWSER_MIRRORS = listOf(
            "https://de1.api.radio-browser.info",
            "https://all.api.radio-browser.info"
        )

        val BUILT_IN_STATIONS: List<RadioStation> = listOf(
            RadioStation(
                id = "cnr-music-radio",
                name = "CNR 音乐之声 · MusicRadio",
                subtitle = "华语流行 / 权威金曲榜",
                streamUrl = "https://ngcdn003.cnr.cn/live/yyzs/index.m3u8",
                country = "China",
                tags = listOf("Chinese", "Pop"),
                isCustom = false
            ),
            RadioStation(
                id = "cnr-voice-of-china",
                name = "CNR 中国之声",
                subtitle = "华语综合新闻与文化广播",
                streamUrl = "https://ngcdn001.cnr.cn/live/zgzs/index.m3u8",
                country = "China",
                tags = listOf("Chinese", "News"),
                isCustom = false
            ),
            RadioStation(
                id = "cri-hitfm",
                name = "CRI Hit FM 88.7",
                subtitle = "欧美流行 / 都市热歌",
                streamUrl = "https://sk.cri.cn/887.m3u8",
                country = "China",
                tags = listOf("Pop", "Hit"),
                isCustom = false
            ),
            RadioStation(
                id = "somafm-groove",
                name = "SomaFM · Groove Salad",
                subtitle = "Ambient / Chillout · 256k",
                streamUrl = "https://ice1.somafm.com/groovesalad-256-mp3",
                country = "USA",
                tags = listOf("Ambient", "Chillout"),
                bitrateKbps = 256,
                isCustom = false
            ),
            RadioStation(
                id = "somafm-lush",
                name = "SomaFM · Lush",
                subtitle = "女声电子 / 迷幻舒缓",
                streamUrl = "https://ice1.somafm.com/lush-128-mp3",
                country = "USA",
                tags = listOf("Electronic", "Vocal"),
                bitrateKbps = 128,
                isCustom = false
            ),
            RadioStation(
                id = "somafm-drone",
                name = "SomaFM · Drone Zone",
                subtitle = "深度专注 / 氛围环境音",
                streamUrl = "https://ice1.somafm.com/dronezone-128-mp3",
                country = "USA",
                tags = listOf("Ambient", "Focus"),
                bitrateKbps = 128,
                isCustom = false
            ),
            RadioStation(
                id = "radioparadise-main",
                name = "Radio Paradise · Main Mix",
                subtitle = "精选独立 / 摇滚 / 民谣 320k",
                streamUrl = "https://stream.radioparadise.com/aac-320",
                country = "USA",
                tags = listOf("Indie", "Rock"),
                bitrateKbps = 320,
                isCustom = false
            ),
            RadioStation(
                id = "radioparadise-mellow",
                name = "Radio Paradise · Mellow Mix",
                subtitle = "轻柔晚间陪伴 320k",
                streamUrl = "https://stream.radioparadise.com/mellow-320",
                country = "USA",
                tags = listOf("Mellow", "Folk"),
                bitrateKbps = 320,
                isCustom = false
            ),
            RadioStation(
                id = "jazz24",
                name = "Jazz24 · 24h 爵士电台",
                subtitle = "经典与当代爵士",
                streamUrl = "https://live.amperwave.net/direct/ppm-jazz24aac-ibc1",
                country = "USA",
                tags = listOf("Jazz"),
                isCustom = false
            )
        )

        /**
         * Extracts the direct playable stream URL from a Podcast/Radio [Track]'s `rawPayloadJson`.
         */
        fun extractStreamUrl(track: Track): String? {
            val raw = track.rawPayloadJson ?: return null
            val obj = runCatching { Json.parseToJsonElement(raw).jsonObject }.getOrNull() ?: return null
            val url = (obj["streamUrl"] as? JsonPrimitive)?.contentOrNull
                ?: (obj["streamURL"] as? JsonPrimitive)?.contentOrNull
            return url?.takeIf { RssPodcastXmlParser.isSafeHttpUrl(it) }
        }
    }
}
