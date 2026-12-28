package com.hjz101.music.storage

import android.content.ContentUris
import android.content.Context
import android.provider.MediaStore
import com.hjz101.music.model.ArtistStat
import com.hjz101.music.model.CachedTrackEntry
import com.hjz101.music.model.ListeningStats
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.ResolvedMediaSource
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.util.UUID

/**
 * Local persistent library store for user playlists, timestamped play history & listening stats,
 * offline audio cache, and Android MediaStore local music scanning.
 */
class LibraryStore(
    private val context: Context,
    private val storageDir: File
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val mutex = Mutex()

    private val playlistsFile = File(storageDir, "user_playlists.json")
    private val historyFile = File(storageDir, "play_history.json")
    private val cacheManifestFile = File(storageDir, "offline_cache.json")
    private val offlineAudioDir = File(storageDir, "offline_audio").apply { mkdirs() }

    private val _playlists = MutableStateFlow<List<UserPlaylist>>(emptyList())
    val playlists: StateFlow<List<UserPlaylist>> = _playlists.asStateFlow()

    private val _history = MutableStateFlow<List<PlayHistoryEntry>>(emptyList())
    val history: StateFlow<List<PlayHistoryEntry>> = _history.asStateFlow()

    private val _cachedTracks = MutableStateFlow<List<CachedTrackEntry>>(emptyList())
    val cachedTracks: StateFlow<List<CachedTrackEntry>> = _cachedTracks.asStateFlow()

    private val _localTracks = MutableStateFlow<List<Track>>(emptyList())
    val localTracks: StateFlow<List<Track>> = _localTracks.asStateFlow()

    private val downloadClient = OkHttpClient()

    init {
        storageDir.mkdirs()
        _playlists.value = readJsonList(playlistsFile)
        _history.value = readJsonList(historyFile)
        _cachedTracks.value = readJsonList<CachedTrackEntry>(cacheManifestFile)
            .filter { File(it.localPath).exists() }
    }

    // ==================== User Playlists ====================

    suspend fun createPlaylist(name: String): UserPlaylist = mutex.withLock {
        val clean = name.trim().ifBlank { "新建歌单" }
        val playlist = UserPlaylist(
            id = UUID.randomUUID().toString().take(12),
            name = clean
        )
        _playlists.update { listOf(playlist) + it }
        persistAsync(playlistsFile, _playlists.value)
        playlist
    }

    suspend fun deletePlaylist(playlistId: String) = mutex.withLock {
        _playlists.update { list -> list.filterNot { it.id == playlistId } }
        persistAsync(playlistsFile, _playlists.value)
    }

    suspend fun addTrackToPlaylist(playlistId: String, track: Track) = mutex.withLock {
        _playlists.update { list ->
            list.map { pl ->
                if (pl.id == playlistId && pl.tracks.none { it.stableKey == track.stableKey }) {
                    pl.copy(tracks = listOf(track) + pl.tracks)
                } else {
                    pl
                }
            }
        }
        persistAsync(playlistsFile, _playlists.value)
    }

    suspend fun removeTrackFromPlaylist(playlistId: String, trackKey: String) = mutex.withLock {
        _playlists.update { list ->
            list.map { pl ->
                if (pl.id == playlistId) {
                    pl.copy(tracks = pl.tracks.filterNot { it.stableKey == trackKey })
                } else {
                    pl
                }
            }
        }
        persistAsync(playlistsFile, _playlists.value)
    }

    suspend fun replacePlaylists(playlists: List<UserPlaylist>) = mutex.withLock {
        val deduped = playlists.distinctBy { it.id }
        _playlists.value = deduped
        persistAsync(playlistsFile, deduped)
    }

    // ==================== Play History & Listening Stats ====================

    suspend fun recordPlay(track: Track, listenSec: Long = 0L) = mutex.withLock {
        val now = System.currentTimeMillis()
        val addSec = listenSec.coerceAtLeast(track.durationSec?.toLong() ?: 180L)
        _history.update { current ->
            val existing = current.firstOrNull { it.track.stableKey == track.stableKey }
            val updatedEntry = if (existing != null) {
                existing.copy(
                    track = track,
                    lastPlayedAtMs = now,
                    playCount = existing.playCount + 1,
                    totalListenSec = existing.totalListenSec + addSec
                )
            } else {
                PlayHistoryEntry(
                    track = track,
                    lastPlayedAtMs = now,
                    playCount = 1,
                    totalListenSec = addSec
                )
            }
            (listOf(updatedEntry) + current.filterNot { it.track.stableKey == track.stableKey }).take(500)
        }
        persistAsync(historyFile, _history.value)
    }

    fun computeListeningStats(daysWindow: Int? = null): ListeningStats {
        val now = System.currentTimeMillis()
        val entries = if (daysWindow != null) {
            val cutoff = now - daysWindow * 24L * 3600_000L
            _history.value.filter { it.lastPlayedAtMs >= cutoff }
        } else {
            _history.value
        }
        val totalPlays = entries.sumOf { it.playCount }
        val totalSec = entries.sumOf { it.totalListenSec }
        val artistCounts = linkedMapOf<String, Int>()
        for (e in entries) {
            val artist = e.track.artist.ifBlank { "未知歌手" }
            artistCounts[artist] = (artistCounts[artist] ?: 0) + e.playCount
        }
        val topArtists = artistCounts.entries
            .sortedByDescending { it.value }
            .take(5)
            .map { ArtistStat(it.key, it.value) }
        val topTracks = entries.sortedByDescending { it.playCount }.take(10)
        val persona = when {
            totalPlays >= 100 -> "重度旋律旅人"
            totalPlays >= 30 -> "日常漫游听客"
            totalPlays > 0 -> "初遇新声"
            else -> "静待开场"
        }
        return ListeningStats(
            totalPlays = totalPlays,
            totalListenSec = totalSec,
            uniqueTrackCount = entries.size,
            topArtists = topArtists,
            topTracks = topTracks,
            personaTag = persona
        )
    }

    // ==================== Offline Audio Cache ====================

    fun localCachedFile(trackKey: String): File? {
        val entry = _cachedTracks.value.firstOrNull { it.track.stableKey == trackKey } ?: return null
        val file = File(entry.localPath)
        return file.takeIf { it.exists() && it.length() > 0L }
    }

    suspend fun cacheTrackAudio(track: Track, resolved: ResolvedMediaSource): CachedTrackEntry {
        val ext = when {
            resolved.url.contains(".flac", ignoreCase = true) -> "flac"
            resolved.url.contains(".m4a", ignoreCase = true) -> "m4a"
            else -> "mp3"
        }
        val safeName = track.stableKey.hashCode().toUInt().toString(16) + ".$ext"
        val destFile = File(offlineAudioDir, safeName)

        withContext(Dispatchers.IO) {
            val reqBuilder = Request.Builder().url(resolved.url)
            resolved.headers.forEach { (k, v) -> reqBuilder.header(k, v) }
            downloadClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (!resp.isSuccessful) error("下载失败（HTTP ${resp.code}）")
                val body = resp.body ?: error("音频响应为空")
                val tmp = File(offlineAudioDir, "$safeName.tmp")
                body.byteStream().use { input ->
                    tmp.outputStream().use { output -> input.copyTo(output) }
                }
                if (!tmp.renameTo(destFile)) {
                    tmp.copyTo(destFile, overwrite = true)
                    tmp.delete()
                }
            }
        }

        val entry = CachedTrackEntry(
            track = track,
            localPath = destFile.absolutePath,
            qualityCode = resolved.quality.code,
            sizeBytes = destFile.length()
        )
        mutex.withLock {
            _cachedTracks.update { list ->
                listOf(entry) + list.filterNot { it.track.stableKey == track.stableKey }
            }
            persistAsync(cacheManifestFile, _cachedTracks.value)
        }
        return entry
    }

    suspend fun removeCachedTrack(trackKey: String) = mutex.withLock {
        val existing = _cachedTracks.value.firstOrNull { it.track.stableKey == trackKey }
        existing?.let { File(it.localPath).delete() }
        _cachedTracks.update { list -> list.filterNot { it.track.stableKey == trackKey } }
        persistAsync(cacheManifestFile, _cachedTracks.value)
    }

    // ==================== Android MediaStore Local Audio Scan ====================

    suspend fun scanLocalAudio(): List<Track> = withContext(Dispatchers.IO) {
        val out = mutableListOf<Track>()
        val projection = arrayOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.ALBUM_ID,
            MediaStore.Audio.Media.DURATION
        )
        val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0"
        val sortOrder = "${MediaStore.Audio.Media.DATE_ADDED} DESC"

        runCatching {
            context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                null,
                sortOrder
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val albumIdCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID)
                val durCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)

                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    val contentUri = ContentUris.withAppendedId(
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                        id
                    )
                    val albumId = cursor.getLong(albumIdCol)
                    val artUri = ContentUris.withAppendedId(
                        android.net.Uri.parse("content://media/external/audio/albumart"),
                        albumId
                    )
                    val durMs = cursor.getLong(durCol)
                    if (durMs < 5_000L) continue
                    out.add(
                        Track(
                            id = contentUri.toString(),
                            sourceId = "local",
                            platformCode = "local",
                            title = cursor.getString(titleCol).orEmpty().ifBlank { "未知曲目" },
                            artist = cursor.getString(artistCol).orEmpty()
                                .takeIf { it.isNotBlank() && it != "<unknown>" } ?: "本地音乐",
                            album = cursor.getString(albumCol)
                                ?.takeIf { it.isNotBlank() && it != "<unknown>" },
                            artworkUrl = artUri.toString(),
                            durationSec = durMs / 1000.0
                        )
                    )
                }
            }
        }
        _localTracks.value = out
        out
    }

    suspend fun addImportedLocalTrack(track: Track) = mutex.withLock {
        _localTracks.update { current ->
            listOf(track) + current.filterNot { it.stableKey == track.stableKey }
        }
    }

    private inline fun <reified T> readJsonList(file: File): List<T> {
        if (!file.exists()) return emptyList()
        return runCatching { json.decodeFromString<List<T>>(file.readText(Charsets.UTF_8)) }
            .getOrDefault(emptyList())
    }

    private suspend inline fun <reified T> persistAsync(file: File, items: List<T>) {
        withContext(Dispatchers.IO) {
            file.parentFile?.mkdirs()
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(items), Charsets.UTF_8)
            if (!tmp.renameTo(file)) {
                tmp.copyTo(file, overwrite = true)
                tmp.delete()
            }
        }
    }
}
