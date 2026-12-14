package com.hjz101.music

import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.offline.DownloadState
import com.hjz101.music.offline.OfflineDownloadManager
import com.hjz101.music.offline.OfflineStreamDownloader
import com.hjz101.music.offline.StreamCacheManager
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class OfflineAndStreamCacheTest {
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

            cache.storeCompleteBytes(ByteArray(100) { 1 }, k1, "flac", "audio/flac", AudioQuality.FLAC)
            Thread.sleep(5)
            cache.storeCompleteBytes(ByteArray(100) { 2 }, k2, "mp3", "audio/mpeg", AudioQuality.Q320K)

            // Higher cached quality (FLAC) should satisfy a lower quality (Q320K) request
            val hit1 = cache.completeCachedFile(t1, AudioQuality.Q320K)
            assertNotNull(hit1)
            assertEquals(AudioQuality.FLAC, hit1?.second)

            // Protect k2 as actively playing, then insert k3 (100 bytes -> total 300 > 250)
            // k1 should be evicted instead of active k2
            cache.activeKey = k2
            Thread.sleep(5)
            cache.storeCompleteBytes(ByteArray(100) { 3 }, k3, "mp3", "audio/mpeg", AudioQuality.Q128K)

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
    fun offlineDownloadManagerCompletesPersistsAndRemovesDownloads() = runBlocking {
        val dir = Files.createTempDirectory("xinran-offline-dl").toFile()
        try {
            val track = Track("dl-1", "official::tx", "tx", "稻香", "周杰伦")
            val fakeDownloader = OfflineStreamDownloader { _, targetFile, onProgress ->
                val data = ByteArray(1024) { 7 }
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
