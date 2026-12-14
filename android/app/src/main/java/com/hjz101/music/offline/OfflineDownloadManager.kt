package com.hjz101.music.offline

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.plugin.LogRedactor
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

@Serializable
enum class DownloadState {
    QUEUED,
    DOWNLOADING,
    COMPLETED,
    FAILED,
    CANCELLED
}

@Serializable
data class DownloadTaskRecord(
    val track: Track,
    val quality: AudioQuality,
    val state: DownloadState,
    val bytesDownloaded: Long = 0L,
    val totalBytes: Long = -1L,
    val localPath: String? = null,
    val errorMessage: String? = null,
    val updatedAtMs: Long = System.currentTimeMillis()
) {
    val progress: Float
        get() = if (totalBytes > 0L) (bytesDownloaded.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f) else 0f
}

fun interface OfflineStreamDownloader {
    suspend fun download(
        source: ResolvedMediaSource,
        targetFile: File,
        onProgress: (downloaded: Long, total: Long) -> Unit
    )
}

/**
 * Manages permanent offline audio downloads with atomic file commits,
 * cancellation, persistence, and progress state updates.
 */
class OfflineDownloadManager(
    val directory: File,
    private val mediaResolver: suspend (Track, AudioQuality) -> ResolvedMediaSource?,
    private val downloader: OfflineStreamDownloader = OkHttpOfflineStreamDownloader()
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val indexFile = File(directory, "offline_downloads.json")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val activeJobs = ConcurrentHashMap<String, Job>()
    private val persistLock = Any()

    private val _tasks = MutableStateFlow<Map<String, DownloadTaskRecord>>(emptyMap())
    val tasks: StateFlow<Map<String, DownloadTaskRecord>> = _tasks.asStateFlow()

    init {
        directory.mkdirs()
        loadIndex()
    }

    fun enqueue(track: Track, quality: AudioQuality = AudioQuality.FLAC): Job {
        val key = track.stableKey
        activeJobs[key]?.cancel()

        val initial = DownloadTaskRecord(
            track = track,
            quality = quality,
            state = DownloadState.QUEUED,
            updatedAtMs = System.currentTimeMillis()
        )
        updateTask(key, initial)

        val job = scope.launch {
            val partFile = File(directory, "${hashKey(key)}.part")
            try {
                updateTask(key, initial.copy(state = DownloadState.DOWNLOADING, updatedAtMs = System.currentTimeMillis()))
                val resolved = mediaResolver(track, quality)
                    ?: throw IllegalStateException("无法解析离线下载链接")
                val ext = inferExtension(resolved.url, resolved.quality)
                val finalFile = File(directory, "${hashKey(key)}.$ext")

                downloader.download(resolved, partFile) { downloaded, total ->
                    _tasks.update { map ->
                        val cur = map[key] ?: return@update map
                        map + (key to cur.copy(
                            state = DownloadState.DOWNLOADING,
                            bytesDownloaded = downloaded,
                            totalBytes = total,
                            updatedAtMs = System.currentTimeMillis()
                        ))
                    }
                }

                if (!partFile.exists() || partFile.length() <= 0L) {
                    throw IllegalStateException("下载文件为空")
                }
                if (finalFile.exists()) finalFile.delete()
                if (!partFile.renameTo(finalFile)) {
                    partFile.copyTo(finalFile, overwrite = true)
                    partFile.delete()
                }
                val size = finalFile.length()
                updateTask(
                    key,
                    DownloadTaskRecord(
                        track = track,
                        quality = resolved.quality,
                        state = DownloadState.COMPLETED,
                        bytesDownloaded = size,
                        totalBytes = size,
                        localPath = finalFile.absolutePath,
                        updatedAtMs = System.currentTimeMillis()
                    )
                )
            } catch (c: CancellationException) {
                partFile.delete()
                val cur = _tasks.value[key]
                if (cur != null && cur.state != DownloadState.COMPLETED) {
                    updateTask(key, cur.copy(state = DownloadState.CANCELLED, updatedAtMs = System.currentTimeMillis()))
                }
                throw c
            } catch (err: Throwable) {
                partFile.delete()
                updateTask(
                    key,
                    DownloadTaskRecord(
                        track = track,
                        quality = quality,
                        state = DownloadState.FAILED,
                        errorMessage = LogRedactor.redact(err.message ?: "下载失败"),
                        updatedAtMs = System.currentTimeMillis()
                    )
                )
            } finally {
                activeJobs.remove(key)
            }
        }
        activeJobs[key] = job
        return job
    }

    fun cancel(trackStableKey: String) {
        activeJobs.remove(trackStableKey)?.cancel()
    }

    fun remove(trackStableKey: String) {
        activeJobs.remove(trackStableKey)?.cancel()
        val existing = _tasks.value[trackStableKey]
        existing?.localPath?.let { File(it).delete() }
        synchronized(persistLock) {
            _tasks.update { it - trackStableKey }
            saveIndexLocked()
        }
    }

    fun completedFile(trackStableKey: String): File? {
        val record = _tasks.value[trackStableKey] ?: return null
        if (record.state != DownloadState.COMPLETED) return null
        val path = record.localPath ?: return null
        val file = File(path)
        return if (file.exists() && file.length() > 0L) file else null
    }

    fun totalDownloadedBytes(): Long = _tasks.value.values
        .filter { it.state == DownloadState.COMPLETED && it.localPath != null }
        .sumOf { File(it.localPath!!).takeIf { f -> f.exists() }?.length() ?: 0L }

    fun close() {
        scope.cancel()
    }

    private fun updateTask(key: String, record: DownloadTaskRecord) {
        synchronized(persistLock) {
            _tasks.update { it + (key to record) }
            saveIndexLocked()
        }
    }

    private fun loadIndex() {
        if (!indexFile.exists()) return
        val list = runCatching {
            json.decodeFromString<List<DownloadTaskRecord>>(indexFile.readText(Charsets.UTF_8))
        }.getOrDefault(emptyList())
        val restored = LinkedHashMap<String, DownloadTaskRecord>()
        for (rec in list) {
            if (rec.state == DownloadState.COMPLETED) {
                val f = rec.localPath?.let { File(it) }
                if (f != null && f.exists() && f.length() > 0L) {
                    restored[rec.track.stableKey] = rec
                }
            } else if (rec.state == DownloadState.DOWNLOADING || rec.state == DownloadState.QUEUED) {
                restored[rec.track.stableKey] = rec.copy(state = DownloadState.CANCELLED)
            } else {
                restored[rec.track.stableKey] = rec
            }
        }
        _tasks.value = restored
    }

    private fun saveIndexLocked() {
        directory.mkdirs()
        val tmp = File(directory, "${indexFile.name}.tmp")
        tmp.writeText(json.encodeToString(_tasks.value.values.toList()), Charsets.UTF_8)
        if (!tmp.renameTo(indexFile)) {
            tmp.copyTo(indexFile, overwrite = true)
            tmp.delete()
        }
    }

    private fun hashKey(raw: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }.take(24)
    }

    private fun inferExtension(url: String, quality: AudioQuality): String {
        val u = url.lowercase()
        return when {
            u.contains(".flac") || quality == AudioQuality.FLAC || quality == AudioQuality.FLAC24 -> "flac"
            u.contains(".m4a") -> "m4a"
            u.contains(".ogg") -> "ogg"
            else -> "mp3"
        }
    }
}

class OkHttpOfflineStreamDownloader(
    private val client: OkHttpClient = OkHttpClient()
) : OfflineStreamDownloader {
    override suspend fun download(
        source: ResolvedMediaSource,
        targetFile: File,
        onProgress: (downloaded: Long, total: Long) -> Unit
    ) {
        val reqBuilder = Request.Builder().url(source.url)
        source.headers.forEach { (k, v) -> reqBuilder.addHeader(k, v) }
        client.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) throw IllegalStateException("HTTP ${resp.code}")
            val body = resp.body ?: throw IllegalStateException("Empty response body")
            val total = body.contentLength()
            val buf = ByteArray(16 * 1024)
            var downloaded = 0L
            FileOutputStream(targetFile).use { out ->
                body.byteStream().use { input ->
                    while (true) {
                        val read = input.read(buf)
                        if (read < 0) break
                        out.write(buf, 0, read)
                        downloaded += read
                        onProgress(downloaded, total)
                    }
                }
            }
        }
    }
}
