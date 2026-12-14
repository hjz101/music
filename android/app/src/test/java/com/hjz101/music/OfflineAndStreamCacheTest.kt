package com.hjz101.music

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.offline.DownloadState
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.OfflineStreamDownloader
import com.hjz101.music.offline.StreamCacheManager
import com.hjz101.music.playback.AudioStreamKind
import com.hjz101.music.playback.AudioStreamSniffer
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class OfflineAndStreamCacheTest {

    private fun fakeFlacBytes(size: Int = 100): ByteArray = ByteArray(size) { 1 }.also {
        it[0] = 'f'.code.toByte()
        it[1] = 'L'.code.toByte()
        it[2] = 'a'.code.toByte()
        it[3] = 'C'.code.toByte()
    }

    private fun fakeId3Mp3Bytes(size: Int = 100): ByteArray = ByteArray(size) { 2 }.also {
        it[0] = 'I'.code.toByte()
        it[1] = 'D'.code.toByte()
        it[2] = '3'.code.toByte()
        it[3] = 3
    }

    @Test
    fun streamCacheStoresHitsFallbacksAndEvictsLruWhileProtectingActiveKey() {
        val dir = Files.createTempDirectory("xinran-stream-cache").toFile()
        try {
            val cache = StreamCacheManager(dir, initialMaxBytes = 250L)
            val t1 = Track("1", "official::wy", "wy", "Song1", "Artist1")
            val t2 = Track("2", "official::wy", "wy", "Song2", "Artist2")
            val t3 = Track("3", "official::wy", "wy", "Song3", "Artist3")

            val k1 = cache.cacheKey(t1, AudioQuality.FLAC)
            val k2 = cache.cacheKey(t2, AudioQuality.Q320K)
            val k3 = cache.cacheKey(t3, AudioQuality.Q128K)

            cache.storeCompleteBytes(fakeFlacBytes(100), k1, "flac", "audio/flac", AudioQuality.FLAC)
            Thread.sleep(5)
            cache.storeCompleteBytes(fakeId3Mp3Bytes(100), k2, "mp3", "audio/mpeg", AudioQuality.Q320K)

            // Higher cached quality (FLAC) should satisfy a lower quality (Q320K) request
            val hit1 = cache.completeCachedFile(t1, AudioQuality.Q320K)
            assertNotNull(hit1)
            assertEquals(AudioQuality.FLAC, hit1?.second)

            // Protect k2 as actively playing, then insert k3 (100 bytes -> total 300 > 250)
            // k1 should be evicted instead of active k2
            cache.activeKey = k2
            Thread.sleep(5)
            cache.storeCompleteBytes(fakeId3Mp3Bytes(100), k3, "mp3", "audio/mpeg", AudioQuality.Q128K)

            assertTrue(cache.currentUsageBytes() <= 250L)
            assertNotNull(cache.completeCachedFile(t2, AudioQuality.Q320K))
            assertNotNull(cache.completeCachedFile(t3, AudioQuality.Q128K))
            assertNull(cache.completeCachedFile(t1, AudioQuality.FLAC))

            // Reload index from disk
            val reloaded = StreamCacheManager(dir, initialMaxBytes = 250L)
            assertEquals(2, reloaded.entryCount())
            reloaded.clearAll()
            assertEquals(0, reloaded.entryCount())
            assertEquals(0L, reloaded.currentUsageBytes())

            // HLS streams are not cacheable
            assertFalse(cache.isCacheable(ResolvedMediaSource("https://cdn.test/live.m3u8", emptyMap(), AudioQuality.Q320K, "lx")))
            assertTrue(cache.isCacheable(ResolvedMediaSource("https://cdn.test/song.flac", emptyMap(), AudioQuality.FLAC, "lx")))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun streamCacheSelfHealsCorruptedNonAudioFiles() {
        val dir = Files.createTempDirectory("xinran-corrupt-cache").toFile()
        try {
            val cache = StreamCacheManager(dir, initialMaxBytes = 1024L)
            val track = Track("corrupt-1", "official::wy", "wy", "坏缓存测试", "歌手")
            val key = cache.cacheKey(track, AudioQuality.FLAC)
            val badFile = cache.storeCompleteBytes(
                "<html><body>Forbidden</body></html>".toByteArray(),
                key,
                "flac",
                "audio/flac",
                AudioQuality.FLAC
            )
            assertTrue(badFile.exists())

            // Looking up the corrupted entry must detect invalid magic bytes, delete it, and return null
            val hit = cache.completeCachedFile(track, AudioQuality.FLAC)
            assertNull(hit)
            assertFalse(badFile.exists())
            assertEquals(0, cache.entryCount())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun audioStreamSnifferValidatesAudioContainersHlsAndRejectsNonAudio() {
        assertEquals(AudioStreamKind.PROGRESSIVE, AudioStreamSniffer.sniff(fakeFlacBytes(16)))
        assertEquals(AudioStreamKind.PROGRESSIVE, AudioStreamSniffer.sniff(fakeId3Mp3Bytes(16)))
        // Raw MP3 frame sync (MPEG1 Layer III 128kbps 44.1kHz -> FF FB 90 00)
        assertEquals(
            AudioStreamKind.PROGRESSIVE,
            AudioStreamSniffer.sniff(byteArrayOf(0xFF.toByte(), 0xFB.toByte(), 0x90.toByte(), 0x00))
        )
        // M4A / MP4 (....ftypM4A )
        assertEquals(
            AudioStreamKind.PROGRESSIVE,
            AudioStreamSniffer.sniff(byteArrayOf(0, 0, 0, 0x20, 'f'.code.toByte(), 't'.code.toByte(), 'y'.code.toByte(), 'p'.code.toByte()))
        )
        // OggS
        assertEquals(AudioStreamKind.PROGRESSIVE, AudioStreamSniffer.sniff("OggS\u0000\u0002".toByteArray()))
        // WAV (RIFF....WAVE)
        assertEquals(AudioStreamKind.PROGRESSIVE, AudioStreamSniffer.sniff("RIFF1234WAVEfmt ".toByteArray()))
        // HLS playlist (#EXTM3U)
        assertEquals(AudioStreamKind.HLS, AudioStreamSniffer.sniff("#EXTM3U\n#EXT-X-VERSION:3\n".toByteArray()))

        // Reject HTML, JSON, encrypted NCM, JPEG image, and empty/short data
        assertEquals(AudioStreamKind.INVALID, AudioStreamSniffer.sniff("<!DOCTYPE html><html></html>".toByteArray()))
        assertEquals(AudioStreamKind.INVALID, AudioStreamSniffer.sniff("{\"code\":403,\"msg\":\"denied\"}".toByteArray()))
        assertEquals(AudioStreamKind.INVALID, AudioStreamSniffer.sniff("CTENFDAM\u0001\u0002\u0003\u0004".toByteArray()))
        assertEquals(
            AudioStreamKind.INVALID,
            AudioStreamSniffer.sniff(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte()))
        )
        assertEquals(AudioStreamKind.INVALID, AudioStreamSniffer.sniff(ByteArray(2)))
    }

    @Test
    fun offlineDownloadManagerCompletesPersistsAndRemovesDownloads() = runBlocking {
        val dir = Files.createTempDirectory("xinran-offline-dl").toFile()
        try {
            val track = Track("dl-1", "official::tx", "tx", "稻香", "周杰伦")
            val fakeDownloader = OfflineStreamDownloader { _, targetFile, onProgress ->
                val data = fakeFlacBytes(1024)
                targetFile.writeBytes(data)
                onProgress(data.size.toLong(), data.size.toLong())
            }
            val manager = OfflineDownloadManager(
                directory = dir,
                mediaResolver = { _, q -> ResolvedMediaSource("https://cdn.test/daoxiang.flac", emptyMap(), q, "lx") },
                downloader = fakeDownloader
            )

            val job = manager.enqueue(track, AudioQuality.FLAC)
            job.join()

            val record = manager.tasks.value[track.stableKey]
            assertNotNull(record)
            assertEquals(DownloadState.COMPLETED, record?.state)
            assertEquals(1.0f, record?.progress ?: 0f, 0.001f)
            assertEquals(1024L, manager.totalDownloadedBytes())

            val file = manager.completedFile(track.stableKey)
            assertNotNull(file)
            assertTrue(file!!.exists())

            // Reload from persisted index
            val reloaded = OfflineDownloadManager(dir, { _, _ -> null }, fakeDownloader)
            assertNotNull(reloaded.completedFile(track.stableKey))

            // Remove cleans up disk file and index
            reloaded.remove(track.stableKey)
            assertNull(reloaded.completedFile(track.stableKey))
            assertFalse(file.exists())

            manager.close()
            reloaded.close()
        } finally {
            dir.deleteRecursively()
        }
    }
}
