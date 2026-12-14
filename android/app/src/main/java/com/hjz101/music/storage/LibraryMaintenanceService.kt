package com.hjz101.music.storage

import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.remote.RemoteLibraryManager
import com.hjz101.music.remote.RemoteSourceConfig
import com.hjz101.music.ui.screens.LongAudioBookmark
import com.hjz101.music.ui.screens.LongAudioBookmarkStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

// ==================== Local Metadata Override Store ====================

@Serializable
data class TrackMetadataOverride(
    val trackKey: String,
    val title: String,
    val artist: String,
    val album: String? = null
)

class LocalMetadataOverrideStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "metadata_overrides.json")

    private val _overrides = MutableStateFlow<Map<String, TrackMetadataOverride>>(emptyMap())
    val overrides: StateFlow<Map<String, TrackMetadataOverride>> = _overrides.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val list = json.decodeFromString<List<TrackMetadataOverride>>(file.readText())
                _overrides.value = list.associateBy { it.trackKey }
            }
        }
    }

    fun applyOverride(track: Track): Track {
        val ov = _overrides.value[track.stableKey] ?: return track
        return track.copy(
            title = ov.title.ifBlank { track.title },
            artist = ov.artist.ifBlank { track.artist },
            album = ov.album ?: track.album
        )
    }

    suspend fun saveOverride(trackKey: String, title: String, artist: String, album: String?) =
        withContext(Dispatchers.IO) {
            val map = _overrides.value.toMutableMap()
            map[trackKey] = TrackMetadataOverride(
                trackKey = trackKey,
                title = title.trim(),
                artist = artist.trim(),
                album = album?.trim()?.ifBlank { null }
            )
            _overrides.value = map
            persist(map.values.toList())
        }

    suspend fun replaceAll(items: List<TrackMetadataOverride>) = withContext(Dispatchers.IO) {
        _overrides.value = items.associateBy { it.trackKey }
        persist(items)
    }

    private fun persist(items: List<TrackMetadataOverride>) {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(items))
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText())
            tmp.delete()
        }
    }
}

// ==================== M3U / M3U8 Playlist Codec ====================

object M3UPlaylistCodec {
    fun export(playlistName: String, tracks: List<Track>): String {
        val sb = StringBuilder()
        sb.appendLine("#EXTM3U")
        sb.appendLine("#PLAYLIST:$playlistName")
        for (t in tracks) {
            val dur = (t.durationSec ?: -1.0).toInt()
            sb.appendLine("#EXTINF:$dur,${t.artist} - ${t.title}")
            sb.appendLine(t.id)
        }
        return sb.toString()
    }

    fun parse(content: String, fallbackName: String = "导入歌单"): Pair<String, List<Track>> {
        val lines = content.replace("\r\n", "\n").split("\n")
        var playlistName = fallbackName
        var pendingArtist = "未知歌手"
        var pendingTitle: String? = null
        var pendingDuration: Double? = null
        val tracks = mutableListOf<Track>()

        for (raw in lines) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            when {
                line.startsWith("#PLAYLIST:", ignoreCase = true) -> {
                    playlistName = line.substringAfter(":").trim().ifBlank { fallbackName }
                }

                line.startsWith("#EXTINF:", ignoreCase = true) -> {
                    val body = line.substringAfter(":")
                    val durStr = body.substringBefore(",").trim()
                    pendingDuration = durStr.toDoubleOrNull()?.takeIf { it > 0 }
                    val label = body.substringAfter(",", "").trim()
                    if (label.contains(" - ")) {
                        pendingArtist = label.substringBefore(" - ").trim().ifBlank { "未知歌手" }
                        pendingTitle = label.substringAfter(" - ").trim().ifBlank { label }
                    } else if (label.isNotEmpty()) {
                        pendingArtist = "未知歌手"
                        pendingTitle = label
                    }
                }

                line.startsWith("#") -> Unit

                else -> {
                    val isRemote = line.startsWith("http://") || line.startsWith("https://")
                    val inferredTitle = pendingTitle ?: line.substringAfterLast('/').substringBeforeLast('.').ifBlank { line }
                    tracks.add(
                        Track(
                            id = line,
                            sourceId = if (isRemote) "remote" else "local",
                            platformCode = if (isRemote) "m3u" else "local",
                            title = inferredTitle,
                            artist = pendingArtist,
                            durationSec = pendingDuration
                        )
                    )
                    pendingTitle = null
                    pendingArtist = "未知歌手"
                    pendingDuration = null
                }
            }
        }
        return playlistName to tracks
    }
}

// ==================== Full Library Backup & Maintenance ====================

@Serializable
data class XinranBackupSnapshot(
    val version: Int = 1,
    val exportedAtMs: Long = System.currentTimeMillis(),
    val favorites: List<Track> = emptyList(),
    val playlists: List<UserPlaylist> = emptyList(),
    val bookmarks: List<LongAudioBookmark> = emptyList(),
    val metadataOverrides: List<TrackMetadataOverride> = emptyList(),
    val remoteSources: List<RemoteSourceConfig> = emptyList()
)

data class MaintenanceReport(
    val removedDuplicateTracks: Int,
    val cleanedOrphanCacheFiles: Int
)

class LibraryMaintenanceService(
    private val repository: PluginRepository,
    private val libraryStore: LibraryStore,
    private val bookmarkStore: LongAudioBookmarkStore,
    private val metadataOverrideStore: LocalMetadataOverrideStore,
    private val remoteLibraryManager: RemoteLibraryManager
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }

    fun exportBackupJson(): String {
        val snapshot = XinranBackupSnapshot(
            favorites = repository.favorites.value,
            playlists = libraryStore.playlists.value,
            bookmarks = bookmarkStore.bookmarks.value,
            metadataOverrides = metadataOverrideStore.overrides.value.values.toList(),
            remoteSources = remoteLibraryManager.sources.value
        )
        return json.encodeToString(snapshot)
    }

    suspend fun importBackupJson(rawJson: String): XinranBackupSnapshot {
        val snapshot = json.decodeFromString<XinranBackupSnapshot>(rawJson)
        // Restore favorites (add any missing ones)
        val existingFavKeys = repository.favorites.value.map { it.stableKey }.toSet()
        for (fav in snapshot.favorites) {
            if (fav.stableKey !in existingFavKeys) {
                repository.toggleFavorite(fav)
            }
        }
        // Restore playlists
        val existingPlaylistNames = libraryStore.playlists.value.map { it.name }.toSet()
        for (pl in snapshot.playlists) {
            if (pl.name !in existingPlaylistNames) {
                val created = libraryStore.createPlaylist(pl.name)
                for (t in pl.tracks) {
                    libraryStore.addTrackToPlaylist(created.id, t)
                }
            }
        }
        if (snapshot.bookmarks.isNotEmpty()) {
            bookmarkStore.replaceAll(snapshot.bookmarks)
        }
        if (snapshot.metadataOverrides.isNotEmpty()) {
            metadataOverrideStore.replaceAll(snapshot.metadataOverrides)
        }
        if (snapshot.remoteSources.isNotEmpty()) {
            remoteLibraryManager.replaceAll(snapshot.remoteSources)
        }
        return snapshot
    }

    suspend fun importM3uText(rawM3u: String): UserPlaylist {
        val (name, tracks) = M3UPlaylistCodec.parse(rawM3u)
        val playlist = libraryStore.createPlaylist(name)
        for (t in tracks) {
            libraryStore.addTrackToPlaylist(playlist.id, t)
        }
        return playlist
    }

    suspend fun runCleanup(): MaintenanceReport = withContext(Dispatchers.IO) {
        var dupRemoved = 0
        for (pl in libraryStore.playlists.value) {
            val distinct = pl.tracks.distinctBy { it.stableKey }
            dupRemoved += (pl.tracks.size - distinct.size)
        }
        var orphanCount = 0
        for (entry in libraryStore.cachedTracks.value) {
            if (!File(entry.localPath).exists()) {
                libraryStore.removeCachedTrack(entry.track.stableKey)
                orphanCount++
            }
        }
        MaintenanceReport(
            removedDuplicateTracks = dupRemoved,
            cleanedOrphanCacheFiles = orphanCount
        )
    }
}
