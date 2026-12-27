package com.hjz101.music.curation

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.io.File

@Serializable
enum class StorageBucketKind(
    val displayName: String,
    val subtitle: String,
    val isReclaimable: Boolean
) {
    STREAM_CACHE(
        displayName = "流媒体播放缓存",
        subtitle = "边播边存产生的临时音频缓存，可随时安全清理",
        isReclaimable = true
    ),
    OFFLINE_DOWNLOADS(
        displayName = "离线下载曲库",
        subtitle = "用户主动下载的离线音频，受保护不会被一键清理删除",
        isReclaimable = false
    ),
    WIFI_IMPORTS(
        displayName = "Wi-Fi 传歌导入目录",
        subtitle = "通过局域网传歌导入的本地原文件，受保护不会被自动删除",
        isReclaimable = false
    ),
    ORPHAN_FILES(
        displayName = "孤儿与残留临时文件",
        subtitle = "未登记索引的孤儿缓存、.tmp / .part 断传残留与空文件",
        isReclaimable = true
    ),
    TEMP_EXPORTS(
        displayName = "导出与临时快照",
        subtitle = "车载 ZIP 导出包与临时备份文件，可随时清理",
        isReclaimable = true
    )
}

@Serializable
data class StorageBucketStat(
    val kind: StorageBucketKind,
    val bytes: Long,
    val fileCount: Int,
    val isReclaimable: Boolean = kind.isReclaimable
)

@Serializable
data class StorageHealthReport(
    val buckets: List<StorageBucketStat>,
    val totalBytes: Long,
    val reclaimableBytes: Long,
    val orphanPaths: List<String> = emptyList(),
    val scannedAtMs: Long = System.currentTimeMillis()
) {
    fun stat(kind: StorageBucketKind): StorageBucketStat? = buckets.firstOrNull { it.kind == kind }
}

data class StorageCleanResult(
    val kind: StorageBucketKind,
    val freedBytes: Long,
    val removedFileCount: Int
)

data class StorageBulkCleanResult(
    val freedBytes: Long,
    val removedFileCount: Int,
    val report: StorageHealthReport
)

data class StorageHealthConfig(
    val streamCacheDir: File,
    val offlineDownloadsDir: File,
    val wifiImportsDir: File,
    val tempExportsDir: File
) {
    companion object {
        fun forAppDirs(filesDir: File, cacheDir: File): StorageHealthConfig = StorageHealthConfig(
            streamCacheDir = File(cacheDir, "stream_cache"),
            offlineDownloadsDir = File(filesDir, "offline_downloads"),
            wifiImportsDir = File(filesDir, "wifi_imports"),
            tempExportsDir = File(cacheDir, "exports")
        )
    }
}

/**
 * Scans `stream_cache`, `offline_downloads`, `wifi_imports`, `exports`, and detects orphan/partial files
 * off the main thread; performs safe cleanup returning exact freed bytes while protecting user downloads & imports.
 */
class StorageHealthScanner(private val config: StorageHealthConfig) {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    suspend fun scan(): StorageHealthReport = withContext(Dispatchers.IO) {
        val orphans = detectOrphanFiles()
        val orphanPathSet = orphans.map { it.canonicalPath }.toSet()

        val streamStat = measureDirectory(
            dir = config.streamCacheDir,
            kind = StorageBucketKind.STREAM_CACHE,
            excludePaths = orphanPathSet
        )
        val downloadsStat = measureDirectory(
            dir = config.offlineDownloadsDir,
            kind = StorageBucketKind.OFFLINE_DOWNLOADS,
            excludePaths = orphanPathSet
        )
        val wifiStat = measureDirectory(
            dir = config.wifiImportsDir,
            kind = StorageBucketKind.WIFI_IMPORTS,
            excludePaths = orphanPathSet
        )
        val tempExportStat = measureDirectory(
            dir = config.tempExportsDir,
            kind = StorageBucketKind.TEMP_EXPORTS,
            excludePaths = orphanPathSet
        )
        val orphanBytes = orphans.sumOf { it.length().coerceAtLeast(0L) }
        val orphanStat = StorageBucketStat(
            kind = StorageBucketKind.ORPHAN_FILES,
            bytes = orphanBytes,
            fileCount = orphans.size,
            isReclaimable = true
        )

        val buckets = listOf(streamStat, downloadsStat, wifiStat, orphanStat, tempExportStat)
        val total = buckets.sumOf { it.bytes }
        val reclaimable = buckets.filter { it.isReclaimable }.sumOf { it.bytes }

        StorageHealthReport(
            buckets = buckets,
            totalBytes = total,
            reclaimableBytes = reclaimable,
            orphanPaths = orphans.map { it.absolutePath }
        )
    }

    suspend fun cleanBucket(kind: StorageBucketKind): StorageCleanResult = withContext(Dispatchers.IO) {
        if (!kind.isReclaimable) {
            return@withContext StorageCleanResult(kind = kind, freedBytes = 0L, removedFileCount = 0)
        }
        when (kind) {
            StorageBucketKind.ORPHAN_FILES -> {
                val orphans = detectOrphanFiles()
                var freed = 0L
                var count = 0
                for (f in orphans) {
                    val len = f.length().coerceAtLeast(0L)
                    if (f.delete()) {
                        freed += len
                        count++
                    }
                }
                StorageCleanResult(kind, freed, count)
            }
            StorageBucketKind.STREAM_CACHE -> clearDirectoryContents(config.streamCacheDir, kind)
            StorageBucketKind.TEMP_EXPORTS -> clearDirectoryContents(config.tempExportsDir, kind)
            StorageBucketKind.OFFLINE_DOWNLOADS, StorageBucketKind.WIFI_IMPORTS ->
                StorageCleanResult(kind, 0L, 0)
        }
    }

    suspend fun cleanAllReclaimable(): StorageBulkCleanResult = withContext(Dispatchers.IO) {
        var totalFreed = 0L
        var totalCount = 0
        for (kind in listOf(
            StorageBucketKind.ORPHAN_FILES,
            StorageBucketKind.STREAM_CACHE,
            StorageBucketKind.TEMP_EXPORTS
        )) {
            val res = cleanBucket(kind)
            totalFreed += res.freedBytes
            totalCount += res.removedFileCount
        }
        val after = scan()
        StorageBulkCleanResult(
            freedBytes = totalFreed,
            removedFileCount = totalCount,
            report = after
        )
    }

    private fun detectOrphanFiles(): List<File> {
        val orphans = mutableListOf<File>()
        val seen = mutableSetOf<String>()

        fun addOrphan(file: File) {
            val path = runCatching { file.canonicalPath }.getOrDefault(file.absolutePath)
            if (seen.add(path)) orphans.add(file)
        }

        // 1. Always flag .tmp / .part / 0-byte audio files across all managed directories
        val allDirs = listOf(
            config.streamCacheDir,
            config.offlineDownloadsDir,
            config.wifiImportsDir,
            config.tempExportsDir
        )
        for (dir in allDirs) {
            if (!dir.exists() || !dir.isDirectory) continue
            dir.walkTopDown().filter { it.isFile }.forEach { f ->
                val lower = f.name.lowercase()
                if (lower.endsWith(".tmp") || lower.endsWith(".part") || lower.endsWith(".partial")) {
                    addOrphan(f)
                } else if (f.length() == 0L && !lower.endsWith(".json")) {
                    addOrphan(f)
                }
            }
        }

        // 2. Unreferenced audio files in stream_cache when stream_cache_index.json exists
        val streamIndex = File(config.streamCacheDir, "stream_cache_index.json")
        if (streamIndex.exists() && config.streamCacheDir.isDirectory) {
            val referenced = parseReferencedFileNames(streamIndex, "fileName")
            config.streamCacheDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name != streamIndex.name && f.name !in referenced) {
                    addOrphan(f)
                }
            }
        }

        // 3. Unreferenced files in offline_downloads when offline_downloads.json exists
        val downloadIndex = File(config.offlineDownloadsDir, "offline_downloads.json")
        if (downloadIndex.exists() && config.offlineDownloadsDir.isDirectory) {
            val referencedPaths = parseReferencedLocalPaths(downloadIndex)
            config.offlineDownloadsDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name != downloadIndex.name) {
                    val canon = runCatching { f.canonicalPath }.getOrDefault(f.absolutePath)
                    if (canon !in referencedPaths && f.name !in referencedPaths) {
                        addOrphan(f)
                    }
                }
            }
        }

        return orphans
    }

    private fun parseReferencedFileNames(indexFile: File, field: String): Set<String> {
        val raw = runCatching { indexFile.readText(Charsets.UTF_8) }.getOrNull() ?: return emptySet()
        val elem = runCatching { json.parseToJsonElement(raw) }.getOrNull() ?: return emptySet()
        val out = mutableSetOf<String>()
        when (elem) {
            is JsonArray -> elem.forEach { item ->
                ((item as? JsonObject)?.get(field) as? JsonPrimitive)?.contentOrNull?.let { out.add(it) }
            }
            is JsonObject -> elem.values.forEach { item ->
                ((item as? JsonObject)?.get(field) as? JsonPrimitive)?.contentOrNull?.let { out.add(it) }
            }
            else -> Unit
        }
        return out
    }

    private fun parseReferencedLocalPaths(indexFile: File): Set<String> {
        val raw = runCatching { indexFile.readText(Charsets.UTF_8) }.getOrNull() ?: return emptySet()
        val elem = runCatching { json.parseToJsonElement(raw) }.getOrNull() ?: return emptySet()
        val out = mutableSetOf<String>()
        fun collect(obj: JsonObject?) {
            val path = (obj?.get("localPath") as? JsonPrimitive)?.contentOrNull ?: return
            val f = File(path)
            out.add(runCatching { f.canonicalPath }.getOrDefault(f.absolutePath))
            out.add(f.name)
        }
        when (elem) {
            is JsonArray -> elem.forEach { collect(it as? JsonObject) }
            is JsonObject -> elem.values.forEach { collect(it as? JsonObject) }
            else -> Unit
        }
        return out
    }

    private fun measureDirectory(
        dir: File,
        kind: StorageBucketKind,
        excludePaths: Set<String>
    ): StorageBucketStat {
        if (!dir.exists() || !dir.isDirectory) {
            return StorageBucketStat(kind = kind, bytes = 0L, fileCount = 0)
        }
        var totalBytes = 0L
        var count = 0
        dir.walkTopDown().filter { it.isFile }.forEach { f ->
            val canon = runCatching { f.canonicalPath }.getOrDefault(f.absolutePath)
            if (canon in excludePaths) return@forEach
            totalBytes += f.length().coerceAtLeast(0L)
            count++
        }
        return StorageBucketStat(kind = kind, bytes = totalBytes, fileCount = count)
    }

    private fun clearDirectoryContents(dir: File, kind: StorageBucketKind): StorageCleanResult {
        if (!dir.exists() || !dir.isDirectory) return StorageCleanResult(kind, 0L, 0)
        var freed = 0L
        var removed = 0
        val files = dir.walkBottomUp().filter { it != dir }.toList()
        for (f in files) {
            if (f.isFile) {
                val len = f.length().coerceAtLeast(0L)
                if (f.delete()) {
                    freed += len
                    removed++
                }
            } else if (f.isDirectory) {
                f.delete()
            }
        }
        return StorageCleanResult(kind = kind, freedBytes = freed, removedFileCount = removed)
    }

    companion object {
        fun formatBytes(bytes: Long): String {
            if (bytes < 1024L) return "$bytes B"
            val kb = bytes / 1024.0
            if (kb < 1024.0) return String.format("%.1f KB", kb)
            val mb = kb / 1024.0
            if (mb < 1024.0) return String.format("%.1f MB", mb)
            return String.format("%.2f GB", mb / 1024.0)
        }
    }
}
