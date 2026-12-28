package com.hjz101.music.ui.library

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.ListeningStats
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.theme.CustomThemeConfig
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.charset.StandardCharsets
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.UUID
import kotlin.random.Random

// ==================== 1. 365-Day Listening Calendar Heatmap Engine ====================

@Immutable
data class ListeningHeatmapCell(
    val dayKey: String,
    val epochDay: Long,
    val playCount: Int,
    val listenSeconds: Long,
    /** Intensity bucket 0 (inactive) through 4 (peak activity). */
    val level: Int
)

@Immutable
data class ListeningHeatmapSummary(
    val cells: List<ListeningHeatmapCell>,
    /** Leading blank weekday slots (0 = Sunday .. 6 = Saturday) for calendar row alignment. */
    val leadingWeekdayOffset: Int,
    val activeDays: Int,
    val currentStreakDays: Int,
    val longestStreakDays: Int,
    val totalPlays: Int,
    val totalListenSeconds: Long
)

object ListeningHeatmapBuilder {
    private val dayFormatter: DateTimeFormatter = DateTimeFormatter.ISO_LOCAL_DATE

    /**
     * Aggregates [PlayHistoryEntry] items into a 365-day UTC calendar heatmap aligned with iOS
     * `ListeningHeatmapBuilder.build365DayHeatmap`.
     */
    fun build365DayHeatmap(
        history: List<PlayHistoryEntry>,
        nowMs: Long = System.currentTimeMillis()
    ): ListeningHeatmapSummary {
        val today = Instant.ofEpochMilli(nowMs).atZone(ZoneOffset.UTC).toLocalDate()
        val startDate = today.minusDays(364)

        val playsByDay = HashMap<LocalDate, Int>()
        val secsByDay = HashMap<LocalDate, Long>()

        for (entry in history) {
            if (entry.playCount <= 0 && entry.totalListenSec <= 0L) continue
            val day = Instant.ofEpochMilli(entry.lastPlayedAtMs).atZone(ZoneOffset.UTC).toLocalDate()
            if (day.isBefore(startDate) || day.isAfter(today)) continue
            playsByDay[day] = (playsByDay[day] ?: 0) + entry.playCount.coerceAtLeast(0)
            secsByDay[day] = (secsByDay[day] ?: 0L) + entry.totalListenSec.coerceAtLeast(0L)
        }

        val rawDays = ArrayList<Triple<LocalDate, Int, Long>>(365)
        var maxPlays = 0
        for (offset in 0..364) {
            val d = startDate.plusDays(offset.toLong())
            val p = playsByDay[d] ?: 0
            val s = secsByDay[d] ?: 0L
            if (p > maxPlays) maxPlays = p
            rawDays.add(Triple(d, p, s))
        }

        var activeDays = 0
        var totalPlays = 0
        var totalSeconds = 0L
        var longestStreak = 0
        var runningStreak = 0
        val cells = ArrayList<ListeningHeatmapCell>(365)

        for ((date, plays, secs) in rawDays) {
            val active = plays > 0 || secs > 0L
            if (active) {
                activeDays += 1
                runningStreak += 1
                if (runningStreak > longestStreak) longestStreak = runningStreak
            } else {
                runningStreak = 0
            }
            totalPlays += plays
            totalSeconds += secs

            val level = when {
                !active -> 0
                plays == 0 -> 1
                maxPlays <= 3 -> plays.coerceIn(1, 4)
                else -> {
                    val ratio = plays.toDouble() / maxPlays.toDouble()
                    when {
                        ratio <= 0.25 -> 1
                        ratio <= 0.50 -> 2
                        ratio <= 0.75 -> 3
                        else -> 4
                    }
                }
            }
            cells.add(
                ListeningHeatmapCell(
                    dayKey = date.format(dayFormatter),
                    epochDay = date.toEpochDay(),
                    playCount = plays,
                    listenSeconds = secs,
                    level = level
                )
            )
        }

        // Current streak counts consecutive active days ending today (or yesterday if today not started).
        var currentStreak = 0
        if (cells.isNotEmpty()) {
            var idx = cells.lastIndex
            if (cells[idx].level == 0 && idx > 0 && cells[idx - 1].level > 0) {
                idx -= 1
            }
            while (idx >= 0 && cells[idx].level > 0) {
                currentStreak += 1
                idx -= 1
            }
        }

        // ISO DayOfWeek: MONDAY=1..SUNDAY=7 -> Sunday=0, Monday=1..Saturday=6
        val leadingOffset = startDate.dayOfWeek.value % 7

        return ListeningHeatmapSummary(
            cells = cells,
            leadingWeekdayOffset = leadingOffset,
            activeDays = activeDays,
            currentStreakDays = currentStreak,
            longestStreakDays = longestStreak,
            totalPlays = totalPlays,
            totalListenSeconds = totalSeconds
        )
    }
}

/**
 * GitHub-style 365-day listening calendar heatmap card for Tab 4 (Library).
 */
@Composable
fun ListeningHeatmapCard(
    history: List<PlayHistoryEntry>,
    modifier: Modifier = Modifier,
    accentColor: Color = LocalXinranColors.current.accentSecondary,
    onOpenRecapPoster: (() -> Unit)? = null
) {
    val colors = LocalXinranColors.current
    val summary = remember(history) { ListeningHeatmapBuilder.build365DayHeatmap(history) }
    var selectedCell by remember { mutableStateOf<ListeningHeatmapCell?>(null) }

    val totalSlots = summary.leadingWeekdayOffset + summary.cells.size
    val weekCount = (totalSlots + 6) / 7
    val shape = RoundedCornerShape(24.dp)

    fun cellColor(level: Int): Color = when (level) {
        0 -> if (colors.isDark) Color.White.copy(alpha = 0.07f) else Color.Black.copy(alpha = 0.06f)
        1 -> accentColor.copy(alpha = 0.28f)
        2 -> accentColor.copy(alpha = 0.50f)
        3 -> accentColor.copy(alpha = 0.74f)
        else -> accentColor
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.surfaceGlassStrong)
            .border(1.dp, colors.borderHairline, shape)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    text = "365 天听歌热力图",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Text(
                    text = "活跃 ${summary.activeDays} 天 · 连续 ${summary.currentStreakDays} 天 · 最长 ${summary.longestStreakDays} 天",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )
            }
            if (onOpenRecapPoster != null) {
                Box(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(accentColor.copy(alpha = 0.16f))
                        .border(0.8.dp, accentColor.copy(alpha = 0.35f), CircleShape)
                        .clickable(onClick = onOpenRecapPoster)
                        .padding(horizontal = 12.dp, vertical = 6.dp)
                ) {
                    Text(
                        text = "听歌海报",
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = accentColor
                    )
                }
            }
        }

        // 53-week horizontal GitHub matrix
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(3.dp)
        ) {
            for (week in 0 until weekCount) {
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    for (dow in 0 until 7) {
                        val slot = week * 7 + dow
                        val cellIdx = slot - summary.leadingWeekdayOffset
                        if (cellIdx in summary.cells.indices) {
                            val cell = summary.cells[cellIdx]
                            val isSelected = selectedCell?.dayKey == cell.dayKey
                            Box(
                                modifier = Modifier
                                    .size(11.dp)
                                    .clip(RoundedCornerShape(3.dp))
                                    .background(cellColor(cell.level))
                                    .border(
                                        width = if (isSelected) 1.dp else 0.dp,
                                        color = if (isSelected) colors.textPrimary else Color.Transparent,
                                        shape = RoundedCornerShape(3.dp)
                                    )
                                    .clickable { selectedCell = cell }
                            )
                        } else {
                            Spacer(Modifier.size(11.dp))
                        }
                    }
                }
            }
        }

        // Selected day tooltip or intensity legend
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            val tip = selectedCell
            Text(
                text = if (tip != null) {
                    "${tip.dayKey}：播放 ${tip.playCount} 次 · ${(tip.listenSeconds / 60L)} 分钟"
                } else {
                    "累计 ${summary.totalPlays} 次播放 · ${(summary.totalListenSeconds / 3600.0).let { "%.1f".format(it) }} 小时"
                },
                style = MaterialTheme.typography.labelSmall,
                color = colors.textSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Text("少", fontSize = 10.sp, color = colors.textTertiary)
                for (lvl in 0..4) {
                    Box(
                        modifier = Modifier
                            .size(9.dp)
                            .clip(RoundedCornerShape(2.dp))
                            .background(cellColor(lvl))
                    )
                }
                Text("多", fontSize = 10.sp, color = colors.textTertiary)
            }
        }
    }
}

// ==================== 2. Playlist Folder Store & Dialog ====================

@Serializable
data class PlaylistFolder(
    val id: String,
    val name: String,
    val accentHex: String = "#6366F1",
    val playlistIds: List<String> = emptyList(),
    val createdAtMs: Long = System.currentTimeMillis()
)

/**
 * File-backed Playlist Folder Store supporting CRUD, moving playlists between folders,
 * JSON persistence, and deduplicated whole-folder shuffle pools.
 */
class PlaylistFolderStore(
    storageDir: File
) {
    private val json = Json {
        ignoreUnknownKeys = true
        prettyPrint = true
        encodeDefaults = true
    }

    private val folderFile = File(storageDir.apply { mkdirs() }, "playlist_folders.json")

    private val _folders = MutableStateFlow(loadFromDisk())
    val folders: StateFlow<List<PlaylistFolder>> = _folders.asStateFlow()

    @Synchronized
    fun createFolder(name: String, accentHex: String = "#6366F1"): PlaylistFolder {
        val cleanName = name.trim().take(32).ifEmpty { "新建歌单夹" }
        val folder = PlaylistFolder(
            id = UUID.randomUUID().toString().take(12),
            name = cleanName,
            accentHex = CustomThemeConfig.normalizedHex(accentHex, "#6366F1")
        )
        _folders.value = listOf(folder) + _folders.value
        persistToDisk()
        return folder
    }

    @Synchronized
    fun renameFolder(folderId: String, newName: String): Boolean {
        val clean = newName.trim().take(32)
        if (clean.isEmpty()) return false
        var changed = false
        _folders.value = _folders.value.map { folder ->
            if (folder.id == folderId) {
                changed = true
                folder.copy(name = clean)
            } else {
                folder
            }
        }
        if (changed) persistToDisk()
        return changed
    }

    @Synchronized
    fun deleteFolder(folderId: String): Boolean {
        val before = _folders.value.size
        _folders.value = _folders.value.filterNot { it.id == folderId }
        val removed = _folders.value.size != before
        if (removed) persistToDisk()
        return removed
    }

    @Synchronized
    fun replaceFolders(folders: List<PlaylistFolder>) {
        _folders.value = folders.distinctBy { it.id }
        persistToDisk()
    }

    @Synchronized
    fun addPlaylistToFolder(folderId: String, playlistId: String): Boolean {
        if (playlistId.isBlank()) return false
        var changed = false
        _folders.value = _folders.value.map { folder ->
            if (folder.id == folderId && playlistId !in folder.playlistIds) {
                changed = true
                folder.copy(playlistIds = folder.playlistIds + playlistId)
            } else {
                folder
            }
        }
        if (changed) persistToDisk()
        return changed
    }

    @Synchronized
    fun removePlaylistFromFolder(folderId: String, playlistId: String): Boolean {
        var changed = false
        _folders.value = _folders.value.map { folder ->
            if (folder.id == folderId && playlistId in folder.playlistIds) {
                changed = true
                folder.copy(playlistIds = folder.playlistIds.filterNot { it == playlistId })
            } else {
                folder
            }
        }
        if (changed) persistToDisk()
        return changed
    }

    /**
     * Moves a playlist exclusively into [targetFolderId], removing it from any other folder.
     */
    @Synchronized
    fun movePlaylistToFolder(playlistId: String, targetFolderId: String): Boolean {
        if (_folders.value.none { it.id == targetFolderId }) return false
        _folders.value = _folders.value.map { folder ->
            val cleaned = folder.playlistIds.filterNot { it == playlistId }
            if (folder.id == targetFolderId) {
                folder.copy(playlistIds = cleaned + playlistId)
            } else {
                folder.copy(playlistIds = cleaned)
            }
        }
        persistToDisk()
        return true
    }

    /**
     * Collects all unique tracks (deduplicated by [Track.stableKey]) across every playlist in [folderId].
     */
    fun collectFolderTracks(folderId: String, allPlaylists: List<UserPlaylist>): List<Track> {
        val folder = _folders.value.firstOrNull { it.id == folderId } ?: return emptyList()
        val byId = allPlaylists.associateBy { it.id }
        val seen = LinkedHashSet<String>()
        val result = ArrayList<Track>()
        for (pid in folder.playlistIds) {
            val playlist = byId[pid] ?: continue
            for (track in playlist.tracks) {
                if (seen.add(track.stableKey)) {
                    result.add(track)
                }
            }
        }
        return result
    }

    /**
     * Builds a whole-folder deduplicated shuffled track queue.
     */
    fun collectShuffledTracks(
        folderId: String,
        allPlaylists: List<UserPlaylist>,
        random: Random = Random.Default
    ): List<Track> = collectFolderTracks(folderId, allPlaylists).shuffled(random)

    private fun loadFromDisk(): List<PlaylistFolder> {
        if (!folderFile.exists()) return emptyList()
        return runCatching {
            json.decodeFromString<List<PlaylistFolder>>(folderFile.readText(StandardCharsets.UTF_8))
        }.getOrDefault(emptyList())
    }

    private fun persistToDisk() {
        runCatching {
            folderFile.parentFile?.mkdirs()
            val payload = json.encodeToString(_folders.value)
            val tmp = File(folderFile.parentFile, "playlist_folders.json.tmp")
            tmp.writeText(payload, StandardCharsets.UTF_8)
            if (!tmp.renameTo(folderFile)) {
                tmp.copyTo(folderFile, overwrite = true)
                tmp.delete()
            }
        }
    }
}

/**
 * Full-screen dialog for organizing playlists into folders and launching whole-folder shuffle playback.
 */
@Composable
fun PlaylistFoldersDialog(
    folderStore: PlaylistFolderStore,
    allPlaylists: List<UserPlaylist>,
    onPlayTracks: (List<Track>, Int) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val folders by folderStore.folders.collectAsState()

    var showCreateDialog by remember { mutableStateOf(false) }
    var newFolderName by remember { mutableStateOf("") }
    var renamingFolder by remember { mutableStateOf<PlaylistFolder?>(null) }
    var renameInput by remember { mutableStateOf("") }
    var managingFolder by remember { mutableStateOf<PlaylistFolder?>(null) }

    val folderPalette = listOf("#6366F1", "#10B981", "#F43F5E", "#F59E0B", "#0EA5E9", "#8B5CF6")

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        PastelMeshBackground(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "歌单文件夹",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "分类归档自建歌单 · 支持整夹去重随机播放",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(
                        onClick = {
                            newFolderName = ""
                            showCreateDialog = true
                        },
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.accentPrimary)
                    ) {
                        Icon(Icons.Default.Add, contentDescription = "新建歌单夹", tint = Color.White)
                    }
                    Spacer(Modifier.width(8.dp))
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                if (folders.isEmpty()) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(28.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            Icon(Icons.Default.Folder, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(48.dp))
                            Text(
                                text = "还没有歌单文件夹",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = "创建「通勤」「深夜」「运动」等歌单夹，一键整夹随机播放",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary
                            )
                            Button(onClick = { showCreateDialog = true }) {
                                Icon(Icons.Default.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Text("新建歌单文件夹")
                            }
                        }
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 6.dp, bottom = 32.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        items(folders, key = { it.id }) { folder ->
                            val folderAccent = CustomThemeConfig.parseHexColor(folder.accentHex, colors.accentPrimary)
                            val tracks = remember(folder, allPlaylists) {
                                folderStore.collectFolderTracks(folder.id, allPlaylists)
                            }
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(24.dp))
                                    .background(colors.surfaceGlassStrong)
                                    .border(1.dp, folderAccent.copy(alpha = 0.28f), RoundedCornerShape(24.dp))
                                    .padding(16.dp),
                                verticalArrangement = Arrangement.spacedBy(12.dp)
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Box(
                                        modifier = Modifier
                                            .size(42.dp)
                                            .clip(RoundedCornerShape(13.dp))
                                            .background(folderAccent.copy(alpha = 0.18f)),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(Icons.Default.Folder, contentDescription = null, tint = folderAccent)
                                    }
                                    Spacer(Modifier.width(12.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            text = folder.name,
                                            style = MaterialTheme.typography.titleMedium,
                                            fontWeight = FontWeight.Bold,
                                            color = colors.textPrimary
                                        )
                                        Text(
                                            text = "${folder.playlistIds.size} 个歌单 · ${tracks.size} 首去重曲目",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = colors.textSecondary
                                        )
                                    }
                                    IconButton(onClick = {
                                        renamingFolder = folder
                                        renameInput = folder.name
                                    }) {
                                        Icon(Icons.Default.Edit, contentDescription = "重命名", tint = colors.textSecondary)
                                    }
                                    IconButton(onClick = { folderStore.deleteFolder(folder.id) }) {
                                        Icon(Icons.Default.Delete, contentDescription = "删除", tint = colors.textTertiary)
                                    }
                                }

                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Button(
                                        onClick = {
                                            val shuffled = folderStore.collectShuffledTracks(folder.id, allPlaylists)
                                            if (shuffled.isNotEmpty()) {
                                                onPlayTracks(shuffled, 0)
                                                onDismiss()
                                            }
                                        },
                                        enabled = tracks.isNotEmpty(),
                                        colors = ButtonDefaults.buttonColors(containerColor = folderAccent),
                                        modifier = Modifier.weight(1f)
                                    ) {
                                        Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text("整夹随机播放")
                                    }
                                    OutlinedButton(
                                        onClick = { managingFolder = folder },
                                        modifier = Modifier.weight(1f)
                                    ) {
                                        Icon(Icons.AutoMirrored.Filled.PlaylistAdd, contentDescription = null, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text("管理歌单")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (showCreateDialog) {
        AlertDialog(
            onDismissRequest = { showCreateDialog = false },
            title = { Text("新建歌单文件夹") },
            text = {
                OutlinedTextField(
                    value = newFolderName,
                    onValueChange = { newFolderName = it.take(32) },
                    label = { Text("文件夹名称") },
                    placeholder = { Text("如：深夜氛围 / 运动燃脂") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val accent = folderPalette[folders.size % folderPalette.size]
                        folderStore.createFolder(newFolderName, accent)
                        showCreateDialog = false
                    }
                ) { Text("创建") }
            },
            dismissButton = {
                TextButton(onClick = { showCreateDialog = false }) { Text("取消") }
            }
        )
    }

    renamingFolder?.let { target ->
        AlertDialog(
            onDismissRequest = { renamingFolder = null },
            title = { Text("重命名歌单夹") },
            text = {
                OutlinedTextField(
                    value = renameInput,
                    onValueChange = { renameInput = it.take(32) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        folderStore.renameFolder(target.id, renameInput)
                        renamingFolder = null
                    }
                ) { Text("保存") }
            },
            dismissButton = {
                TextButton(onClick = { renamingFolder = null }) { Text("取消") }
            }
        )
    }

    managingFolder?.let { target ->
        val latest = folders.firstOrNull { it.id == target.id } ?: target
        AlertDialog(
            onDismissRequest = { managingFolder = null },
            title = { Text("选择「${latest.name}」包含的歌单") },
            text = {
                if (allPlaylists.isEmpty()) {
                    Text("暂无自建歌单，请先在曲库创建歌单。")
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        allPlaylists.forEach { pl ->
                            val included = pl.id in latest.playlistIds
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(10.dp))
                                    .clickable {
                                        if (included) {
                                            folderStore.removePlaylistFromFolder(latest.id, pl.id)
                                        } else {
                                            folderStore.addPlaylistToFolder(latest.id, pl.id)
                                        }
                                    }
                                    .padding(vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Checkbox(
                                    checked = included,
                                    onCheckedChange = { checked ->
                                        if (checked) {
                                            folderStore.addPlaylistToFolder(latest.id, pl.id)
                                        } else {
                                            folderStore.removePlaylistFromFolder(latest.id, pl.id)
                                        }
                                    }
                                )
                                Column(Modifier.weight(1f)) {
                                    Text(pl.name, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                    Text("${pl.tracks.size} 首", style = MaterialTheme.typography.bodySmall)
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { managingFolder = null }) { Text("完成") }
            }
        )
    }
}

// ==================== 3. Listening Recap Poster Dialog ====================

/**
 * Shareable-style gradient Listening Recap Poster Dialog combining [ListeningStats]
 * and [ListeningHeatmapSummary].
 */
@Composable
fun ListeningRecapPosterDialog(
    stats: ListeningStats,
    history: List<PlayHistoryEntry>,
    periodLabel: String = "365 天听歌档案",
    primaryColor: Color = LocalXinranColors.current.accentPrimary,
    secondaryColor: Color = LocalXinranColors.current.accentSecondary,
    onDismiss: () -> Unit
) {
    val heatmap = remember(history) { ListeningHeatmapBuilder.build365DayHeatmap(history) }
    val totalHours = remember(stats.totalListenSec) { "%.1f".format(stats.totalListenSec / 3600.0) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.72f))
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(20.dp),
            contentAlignment = Alignment.Center
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(30.dp))
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                primaryColor.copy(alpha = 0.92f),
                                Color(0xFF171C36),
                                secondaryColor.copy(alpha = 0.72f)
                            )
                        )
                    )
                    .border(1.2.dp, Color.White.copy(alpha = 0.28f), RoundedCornerShape(30.dp))
                    .padding(22.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.16f))
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.AutoAwesome, contentDescription = null, tint = Color.White, modifier = Modifier.size(14.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = "XINRAN · $periodLabel",
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = Color.White
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.16f))
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                }

                // Persona hero title
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = "你的音乐人格",
                        style = MaterialTheme.typography.labelMedium,
                        color = Color.White.copy(alpha = 0.74f)
                    )
                    Text(
                        text = stats.personaTag,
                        fontSize = 30.sp,
                        fontWeight = FontWeight.ExtraBold,
                        color = Color.White
                    )
                }

                // 3 Hero metric tiles
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    RecapMetricTile(value = "${totalHours}h", label = "累计聆听", modifier = Modifier.weight(1f))
                    RecapMetricTile(value = "${stats.totalPlays}", label = "播放次数", modifier = Modifier.weight(1f))
                    RecapMetricTile(value = "${heatmap.longestStreakDays}天", label = "最长连听", modifier = Modifier.weight(1f))
                }

                // Top Artists section
                if (stats.topArtists.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(Color.Black.copy(alpha = 0.28f))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.LocalFireDepartment, contentDescription = null, tint = Color(0xFFFBBF24), modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(
                                text = "年度最爱歌手 TOP ${stats.topArtists.take(3).size}",
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.Bold,
                                color = Color.White
                            )
                        }
                        stats.topArtists.take(3).forEachIndexed { idx, artistStat ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    text = "${idx + 1}. ${artistStat.artist}",
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    color = Color.White,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f)
                                )
                                Text(
                                    text = "${artistStat.playCount} 次",
                                    fontFamily = FontFamily.Monospace,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = Color.White.copy(alpha = 0.78f)
                                )
                            }
                        }
                    }
                }

                // Top Track highlight
                stats.topTracks.firstOrNull()?.let { top ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(18.dp))
                            .background(Color.White.copy(alpha = 0.12f))
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "单曲循环之冠",
                                style = MaterialTheme.typography.labelSmall,
                                color = Color.White.copy(alpha = 0.74f)
                            )
                            Text(
                                text = "${top.track.title} · ${top.track.artist}",
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.Bold,
                                color = Color.White,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        Text(
                            text = "${top.playCount}x",
                            fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.ExtraBold,
                            fontSize = 18.sp,
                            color = Color(0xFFFDE68A)
                        )
                    }
                }

                Text(
                    text = "欣然音乐 · 活跃 ${heatmap.activeDays} 天 / 365 天 · 共聆听 ${stats.uniqueTrackCount} 首独特旋律",
                    style = MaterialTheme.typography.labelSmall,
                    color = Color.White.copy(alpha = 0.72f)
                )
            }
        }
    }
}

@Composable
private fun RecapMetricTile(
    value: String,
    label: String,
    modifier: Modifier = Modifier
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(16.dp))
            .background(Color.White.copy(alpha = 0.14f))
            .padding(vertical = 12.dp, horizontal = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(
            text = value,
            fontFamily = FontFamily.Monospace,
            fontSize = 20.sp,
            fontWeight = FontWeight.ExtraBold,
            color = Color.White,
            maxLines = 1
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            color = Color.White.copy(alpha = 0.76f)
        )
    }
}
