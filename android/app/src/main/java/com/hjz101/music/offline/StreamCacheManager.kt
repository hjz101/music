package com.hjz101.music.offline

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.playback.AudioStreamKind
import com.hjz101.music.playback.AudioStreamSniffer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

/**
 * LRU disk cache for streamed audio ("边播边存"), ported from iOS MusicCore StreamCacheManager.
 * Protects the actively playing key from eviction and persists its index atomically.
 */
class StreamCacheManager(
    val directory: File,
    initialMaxBytes: Long = 1_073_741_824L // 1 GiB
) {
    @Serializable
    data class CacheEntry(
        val key: String,
        val fileName: String,
        val byteSize: Long,
        val contentType: String? = null,
        val qualityCode: String,
        val lastAccessedAtMs: Long
    )

    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val indexFile = File(directory, "stream_cache_index.json")
    private val lock = Any()
    private val entries = LinkedHashMap<String, CacheEntry>()
    private val inFlightKeys = ConcurrentHashMap.newKeySet<String>()

    @Volatile
    var activeKey: String? = null

    @Volatile
    private var _maxBytes: Long = initialMaxBytes.coerceAtLeast(1L)

    var maxBytes: Long
        get() = _maxBytes
        set(value) {
            setMaxBytes(value, excludingKey = activeKey)
        }

    init {
        directory.mkdirs()
        loadIndex()
    }

    fun setMaxBytes(bytes: Long, excludingKey: String? = null) {
        synchronized(lock) {
            _maxBytes = bytes.coerceAtLeast(1L)
        }
        evictIfNeeded(excludingKey = excludingKey)
    }

    fun cacheKey(track: Track, quality: AudioQuality): String {
        val qualityTag = if (track.sourceId == "remote") "native" else quality.code
        val raw = "${track.sourceId}::${track.id}::$qualityTag"
        val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    fun isCacheable(source: ResolvedMediaSource): Boolean {
        val u = source.url.lowercase()
        if (!u.startsWith("http://") && !u.startsWith("https://")) return false
        if (u.contains(".m3u8")) return false
        return true
    }

    fun completeCachedFile(track: Track, preferredQuality: AudioQuality): Pair<File, AudioQuality>? {
        val allOrdered = listOf(AudioQuality.FLAC24, AudioQuality.FLAC, AudioQuality.Q320K, AudioQuality.Q128K)
        val idx = allOrdered.indexOf(preferredQuality).coerceAtLeast(0)
        // Prefer requested quality, then higher cached quality, then lower fallback qualities
        val higherOrEqual = allOrdered.subList(0, idx + 1).reversed()
        val lowerFallback = allOrdered.subList(idx + 1, allOrdered.size)
        val candidates = higherOrEqual + lowerFallback

        synchronized(lock) {
            for (candidate in candidates) {
                val key = cacheKey(track, candidate)
                val entry = entries[key] ?: continue
                val file = File(directory, entry.fileName)
                if (!file.exists() || file.length() <= 0L || !isValidAudioFile(file)) {
                    file.delete()
                    entries.remove(key)
                    saveIndexLocked()
                    continue
                }
                entries[key] = entry.copy(lastAccessedAtMs = System.currentTimeMillis())
                saveIndexLocked()
                val actualQuality = AudioQuality.entries.firstOrNull { it.code == entry.qualityCode } ?: candidate
                return file to actualQuality
            }
            return null
        }
    }

    fun storeCompleteBytes(
        data: ByteArray,
        key: String,
        fileExtension: String = "mp3",
        contentType: String? = null,
        quality: AudioQuality
    ): File {
        directory.mkdirs()
        val ext = fileExtension.trim().lowercase().ifEmpty { "mp3" }
        val fileName = "$key.$ext"
        val target = File(directory, fileName)
        val tmp = File(directory, "$fileName.tmp")
        tmp.writeBytes(data)
        if (target.exists()) target.delete()
        if (!tmp.renameTo(target)) {
            tmp.copyTo(target, overwrite = true)
            tmp.delete()
        }
        commitEntry(key, fileName, data.size.toLong(), contentType, quality)
        return target
    }

    fun storeCompleteFile(
        tempFile: File,
        key: String,
        fileExtension: String = "mp3",
        contentType: String? = null,
        quality: AudioQuality
    ): File {
        directory.mkdirs()
        val ext = fileExtension.trim().lowercase().ifEmpty { "mp3" }
        val fileName = "$key.$ext"
        val target = File(directory, fileName)
        val byteSize = tempFile.length()
        if (target.exists()) target.delete()
        if (!tempFile.renameTo(target)) {
            tempFile.copyTo(target, overwrite = true)
            tempFile.delete()
        }
        commitEntry(key, fileName, byteSize, contentType, quality)
        return target
    }

    /**
     * Downloads a resolved HTTP(S) stream in the background into the LRU cache ("边播边存").
     */
    suspend fun cacheRemoteInBackground(
        track: Track,
        source: ResolvedMediaSource,
        okHttpClient: OkHttpClient
    ): File? = withContext(Dispatchers.IO) {
        if (!isCacheable(source)) return@withContext null
        val key = cacheKey(track, source.quality)
        synchronized(lock) {
            val existing = entries[key]
            if (existing != null && File(directory, existing.fileName).exists()) {
                return@withContext File(directory, existing.fileName)
            }
        }
        if (!inFlightKeys.add(key)) return@withContext null
        val partFile = File(directory, "$key.part")
        try {
            val reqBuilder = Request.Builder().url(source.url)
            source.headers.forEach { (k, v) -> reqBuilder.addHeader(k, v) }
            okHttpClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) return@withContext null
                val body = resp.body ?: return@withContext null
                val contentType = resp.header("Content-Type")
                val ext = inferExtension(source.url, contentType, source.quality)
                FileOutputStream(partFile).use { out ->
                    body.byteStream().copyTo(out)
                }
                if (partFile.length() <= 0L || !isValidAudioFile(partFile)) {
                    partFile.delete()
                    return@withContext null
                }
                storeCompleteFile(partFile, key, ext, contentType, source.quality)
            }
        } catch (c: CancellationException) {
            partFile.delete()
            throw c
        } catch (_: Throwable) {
            partFile.delete()
            null
        } finally {
            inFlightKeys.remove(key)
        }
    }

    fun currentUsageBytes(): Long = synchronized(lock) {
        entries.values.sumOf { it.byteSize }
    }

    fun entryCount(): Int = synchronized(lock) { entries.size }

    fun evictIfNeeded(excludingKey: String? = null) {
        synchronized(lock) {
            var total = entries.values.sumOf { it.byteSize }
            if (total <= _maxBytes) return

            val protectedKeys = buildSet {
                excludingKey?.let { add(it) }
                activeKey?.let { add(it) }
            }
            val oldestFirst = entries.values
                .filter { it.key !in protectedKeys }
                .sortedBy { it.lastAccessedAtMs }

            for (entry in oldestFirst) {
                if (total <= _maxBytes) break
                File(directory, entry.fileName).delete()
                entries.remove(entry.key)
                total -= entry.byteSize
            }
            saveIndexLocked()
        }
    }

    fun removeEntry(key: String) {
        synchronized(lock) {
            val removed = entries.remove(key) ?: return
            File(directory, removed.fileName).delete()
            saveIndexLocked()
        }
    }

    fun clearAll() {
        synchronized(lock) {
            entries.values.forEach { File(directory, it.fileName).delete() }
            entries.clear()
            saveIndexLocked()
        }
    }

    private fun isValidAudioFile(file: File): Boolean {
        return runCatching {
            file.inputStream().use { input ->
                val buf = ByteArray(128)
                val n = input.read(buf)
                if (n < 4) return false
                AudioStreamSniffer.sniff(buf.copyOf(n)) == AudioStreamKind.PROGRESSIVE
            }
        }.getOrDefault(false)
    }

    private fun commitEntry(
        key: String,
        fileName: String,
        byteSize: Long,
        contentType: String?,
        quality: AudioQuality
    ) {
        synchronized(lock) {
            val oldFileName = entries[key]?.fileName
            if (oldFileName != null && oldFileName != fileName) {
                File(directory, oldFileName).delete()
            }
            entries[key] = CacheEntry(
                key = key,
                fileName = fileName,
                byteSize = byteSize,
                contentType = contentType,
                qualityCode = quality.code,
                lastAccessedAtMs = System.currentTimeMillis()
            )
            saveIndexLocked()
        }
        evictIfNeeded(excludingKey = key)
    }

    private fun inferExtension(url: String, contentType: String?, quality: AudioQuality): String {
        val ct = contentType?.lowercase().orEmpty()
        return when {
            ct.contains("flac") || url.lowercase().contains(".flac") || quality == AudioQuality.FLAC || quality == AudioQuality.FLAC24 -> "flac"
            ct.contains("mp4") || ct.contains("aac") || url.lowercase().contains(".m4a") -> "m4a"
            ct.contains("ogg") || url.lowercase().contains(".ogg") -> "ogg"
            else -> "mp3"
        }
    }

    private fun loadIndex() {
        if (!indexFile.exists()) return
        val loaded = runCatching {
            json.decodeFromString<List<CacheEntry>>(indexFile.readText(Charsets.UTF_8))
        }.getOrDefault(emptyList())
        synchronized(lock) {
            entries.clear()
            for (e in loaded) {
                if (File(directory, e.fileName).exists()) {
                    entries[e.key] = e
                }
            }
        }
    }

    private fun saveIndexLocked() {
        directory.mkdirs()
        val tmp = File(directory, "${indexFile.name}.tmp")
        tmp.writeText(json.encodeToString(entries.values.toList()), Charsets.UTF_8)
        if (!tmp.renameTo(indexFile)) {
            tmp.copyTo(indexFile, overwrite = true)
            tmp.delete()
        }
    }
}
