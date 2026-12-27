package com.hjz101.music.curation

import com.hjz101.music.model.Track
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

data class BundleTrackItem(
    val track: Track,
    val audioFile: File?,
    val lrcContent: String? = null
)

data class OfflineBundleExportResult(
    val zipFile: File,
    val exportedAudioCount: Int,
    val exportedLyricCount: Int,
    val skippedTrackKeys: List<String>,
    val m3u8EntryName: String,
    val m3u8Content: String,
    val totalBytes: Long
)

/**
 * Exports a playlist into a Car / DAP-friendly ZIP bundle containing:
 * - Numbered sanitized audio files (`audio/01 - Artist - Title.flac`)
 * - Relative-path UTF-8 `#EXTM3U` `.m3u8` playlist at archive root
 * - Optional matching `.lrc` sidecar files alongside each audio track
 */
object OfflineBundleExporter {
    private val unsafeCharsRegex = Regex("""[\\/:*?"<>|\u0000-\u001F]""")
    private val multiSpaceRegex = Regex("""\s+""")

    fun sanitizeFileName(raw: String, fallback: String = "track"): String {
        val cleaned = multiSpaceRegex.replace(unsafeCharsRegex.replace(raw, " "), " ")
            .trim()
            .trim('.')
            .take(80)
        return cleaned.ifEmpty { fallback }
    }

    fun validateZipEntryPath(path: String): String {
        val normalized = path.replace('\\', '/').trimStart('/')
        require(normalized.isNotEmpty()) { "ZIP 条目路径不能为空" }
        require(!normalized.contains('\u0000')) { "ZIP 条目路径包含非法空字节" }
        val segments = normalized.split('/')
        require(segments.none { it == ".." || it.isEmpty() }) { "检测到不安全的 ZIP 路径穿越：$path" }
        return normalized
    }

    suspend fun exportBundle(
        playlistName: String,
        items: List<BundleTrackItem>,
        outputDir: File,
        includeLyrics: Boolean = true,
        compressAudio: Boolean = false
    ): OfflineBundleExportResult = withContext(Dispatchers.IO) {
        outputDir.mkdirs()
        val safePlaylistName = sanitizeFileName(playlistName, fallback = "XinranPlaylist")
        val targetZip = File(outputDir, "${safePlaylistName}_bundle.zip")
        val tempZip = File(outputDir, ".${safePlaylistName}_bundle.zip.tmp")

        val m3uBuilder = StringBuilder().apply {
            appendLine("#EXTM3U")
            appendLine("#PLAYLIST:$playlistName")
        }
        val usedPaths = mutableSetOf<String>()
        val skippedKeys = mutableListOf<String>()
        var exportedAudio = 0
        var exportedLyrics = 0

        try {
            ZipOutputStream(BufferedOutputStream(FileOutputStream(tempZip))).use { zos ->
                items.forEachIndexed { idx, item ->
                    val audio = item.audioFile
                    if (audio == null || !audio.exists() || !audio.isFile || audio.length() <= 0L) {
                        skippedKeys.add(item.track.stableKey)
                        return@forEachIndexed
                    }
                    val ext = audio.extension.lowercase().takeIf { it.isNotBlank() && it.length <= 6 } ?: "mp3"
                    val prefix = String.format(Locale.US, "%02d", idx + 1)
                    val baseLabel = sanitizeFileName("${item.track.artist} - ${item.track.title}", "track_${idx + 1}")
                    var baseEntry = "audio/$prefix - $baseLabel"
                    var audioEntryPath = validateZipEntryPath("$baseEntry.$ext")
                    var suffix = 2
                    while (!usedPaths.add(audioEntryPath)) {
                        baseEntry = "audio/$prefix - ${baseLabel}_$suffix"
                        audioEntryPath = validateZipEntryPath("$baseEntry.$ext")
                        suffix++
                    }

                    writeFileEntry(zos, audioEntryPath, audio, compress = compressAudio)
                    exportedAudio++

                    val durationInt = (item.track.durationSec ?: -1.0).toInt()
                    m3uBuilder.appendLine("#EXTINF:$durationInt,${item.track.artist} - ${item.track.title}")
                    m3uBuilder.appendLine(audioEntryPath)

                    if (includeLyrics && !item.lrcContent.isNullOrBlank()) {
                        val lrcPath = validateZipEntryPath("$baseEntry.lrc")
                        if (usedPaths.add(lrcPath)) {
                            writeTextEntry(zos, lrcPath, item.lrcContent)
                            exportedLyrics++
                        }
                    }
                }

                val m3uEntryName = validateZipEntryPath("$safePlaylistName.m3u8")
                val m3uContent = m3uBuilder.toString()
                writeTextEntry(zos, m3uEntryName, m3uContent)

                zos.finish()
            }

            if (targetZip.exists()) targetZip.delete()
            if (!tempZip.renameTo(targetZip)) {
                tempZip.copyTo(targetZip, overwrite = true)
                tempZip.delete()
            }

            OfflineBundleExportResult(
                zipFile = targetZip,
                exportedAudioCount = exportedAudio,
                exportedLyricCount = exportedLyrics,
                skippedTrackKeys = skippedKeys,
                m3u8EntryName = "$safePlaylistName.m3u8",
                m3u8Content = m3uBuilder.toString(),
                totalBytes = targetZip.length()
            )
        } catch (err: Throwable) {
            tempZip.delete()
            throw err
        }
    }

    private fun writeFileEntry(zos: ZipOutputStream, entryPath: String, file: File, compress: Boolean) {
        val entry = ZipEntry(entryPath).apply {
            time = file.lastModified().takeIf { it > 0L } ?: System.currentTimeMillis()
            if (!compress) {
                method = ZipEntry.STORED
                size = file.length()
                compressedSize = file.length()
                crc = computeCrc32(file)
            } else {
                method = ZipEntry.DEFLATED
            }
        }
        zos.putNextEntry(entry)
        file.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                zos.write(buf, 0, n)
            }
        }
        zos.closeEntry()
    }

    private fun writeTextEntry(zos: ZipOutputStream, entryPath: String, content: String) {
        val bytes = content.toByteArray(Charsets.UTF_8)
        val entry = ZipEntry(entryPath).apply {
            method = ZipEntry.DEFLATED
            time = System.currentTimeMillis()
        }
        zos.putNextEntry(entry)
        zos.write(bytes)
        zos.closeEntry()
    }

    private fun computeCrc32(file: File): Long {
        val crc = java.util.zip.CRC32()
        file.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n <= 0) break
                crc.update(buf, 0, n)
            }
        }
        return crc.value
    }
}
