package com.hjz101.music.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

// ==================== Long Audio Bookmark Store ====================

@Serializable
data class LongAudioBookmark(
    val id: String = UUID.randomUUID().toString(),
    val trackKey: String,
    val trackTitle: String,
    val positionMs: Long,
    val note: String = "",
    val createdAtMs: Long = System.currentTimeMillis()
)

class LongAudioBookmarkStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "long_audio_bookmarks.json")

    private val _bookmarks = MutableStateFlow<List<LongAudioBookmark>>(emptyList())
    val bookmarks: StateFlow<List<LongAudioBookmark>> = _bookmarks.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                _bookmarks.value = json.decodeFromString(file.readText())
            }
        }
    }

    suspend fun addBookmark(track: Track, positionMs: Long, note: String) = withContext(Dispatchers.IO) {
        val entry = LongAudioBookmark(
            trackKey = track.stableKey,
            trackTitle = track.title,
            positionMs = positionMs.coerceAtLeast(0L),
            note = note.trim().ifBlank { "断点书签" }
        )
        val updated = listOf(entry) + _bookmarks.value
        _bookmarks.value = updated
        persist(updated)
    }

    suspend fun deleteBookmark(id: String) = withContext(Dispatchers.IO) {
        val updated = _bookmarks.value.filterNot { it.id == id }
        _bookmarks.value = updated
        persist(updated)
    }

    suspend fun replaceAll(items: List<LongAudioBookmark>) = withContext(Dispatchers.IO) {
        _bookmarks.value = items
        persist(items)
    }

    private fun persist(items: List<LongAudioBookmark>) {
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(items))
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText())
            tmp.delete()
        }
    }
}

// ==================== Pomodoro Focus Dialog ====================

@Composable
fun FocusPomodoroDialog(
    isMusicPlaying: Boolean,
    onToggleMusic: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    var focusMinutes by remember { mutableIntStateOf(25) }
    var isBreakPhase by remember { mutableStateOf(false) }
    var remainingSec by remember { mutableIntStateOf(25 * 60) }
    var running by remember { mutableStateOf(false) }
    var completedSessions by remember { mutableIntStateOf(0) }

    LaunchedEffect(running, remainingSec) {
        if (!running) return@LaunchedEffect
        if (remainingSec > 0) {
            delay(1_000L)
            remainingSec -= 1
        } else {
            if (!isBreakPhase) {
                completedSessions += 1
                isBreakPhase = true
                remainingSec = 5 * 60
            } else {
                isBreakPhase = false
                remainingSec = focusMinutes * 60
                running = false
            }
        }
    }

    val mm = remainingSec / 60
    val ss = remainingSec % 60

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp),
            shape = RoundedCornerShape(28.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(
                modifier = Modifier.padding(22.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Default.Timer, contentDescription = null, tint = colors.accentPrimary)
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = if (isBreakPhase) "番茄专注 · 休息中" else "番茄专注模式",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }

                Spacer(Modifier.height(16.dp))

                Box(
                    modifier = Modifier
                        .size(176.dp)
                        .clip(CircleShape)
                        .background(
                            if (isBreakPhase) Color(0xFF43A047).copy(alpha = 0.14f)
                            else colors.accentPrimary.copy(alpha = 0.14f)
                        )
                        .border(
                            2.dp,
                            if (isBreakPhase) Color(0xFF43A047) else colors.accentPrimary,
                            CircleShape
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(
                            text = "%02d:%02d".format(mm, ss),
                            style = MaterialTheme.typography.displaySmall,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = "已完成 $completedSessions 轮专注",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.textSecondary
                        )
                    }
                }

                Spacer(Modifier.height(18.dp))

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(15, 25, 45, 60).forEach { mins ->
                        val selected = !isBreakPhase && focusMinutes == mins
                        Text(
                            text = "${mins}分钟",
                            style = MaterialTheme.typography.labelMedium,
                            color = if (selected) colors.accentInkForeground else colors.textPrimary,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (selected) colors.accentInk else colors.surfacePill)
                                .clickable {
                                    focusMinutes = mins
                                    isBreakPhase = false
                                    remainingSec = mins * 60
                                    running = false
                                }
                                .padding(horizontal = 12.dp, vertical = 7.dp)
                        )
                    }
                }

                Spacer(Modifier.height(18.dp))

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Button(
                        onClick = {
                            running = !running
                            if (running && !isMusicPlaying) {
                                onToggleMusic()
                            }
                        },
                        modifier = Modifier.weight(1f),
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accentInk,
                            contentColor = colors.accentInkForeground
                        )
                    ) {
                        Icon(
                            if (running) Icons.Default.Pause else Icons.Default.PlayArrow,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(if (running) "暂停专注" else "开始专注")
                    }
                    OutlinedButton(
                        onClick = {
                            running = false
                            isBreakPhase = false
                            remainingSec = focusMinutes * 60
                        },
                        shape = CircleShape
                    ) {
                        Icon(Icons.Default.Refresh, contentDescription = "重置", tint = colors.textPrimary)
                    }
                }
            }
        }
    }
}

// ==================== Long Audio Bookmarks Dialog ====================

@Composable
fun BookmarksSheetDialog(
    currentTrack: Track,
    currentPositionMs: Long,
    bookmarkStore: LongAudioBookmarkStore,
    onJumpToMs: (Long) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val allBookmarks by bookmarkStore.bookmarks.collectAsState()
    val trackBookmarks = remember(allBookmarks, currentTrack.stableKey) {
        allBookmarks.filter { it.trackKey == currentTrack.stableKey }
    }
    val scope = rememberCoroutineScope()
    var noteInput by remember { mutableStateOf("") }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(18.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "长音频断点书签",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textSecondary)
                    }
                }
                Text(
                    text = "当前进度 ${formatBookmarkMs(currentPositionMs)} · ${currentTrack.title}",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.textSecondary
                )
                Spacer(Modifier.height(10.dp))

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    OutlinedTextField(
                        value = noteInput,
                        onValueChange = { noteInput = it },
                        singleLine = true,
                        placeholder = { Text("书签备注（可选）") },
                        modifier = Modifier.weight(1f)
                    )
                    Button(
                        onClick = {
                            val note = noteInput
                            noteInput = ""
                            scope.launch {
                                bookmarkStore.addBookmark(currentTrack, currentPositionMs, note)
                            }
                        },
                        shape = CircleShape,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = colors.accentInk,
                            contentColor = colors.accentInkForeground
                        )
                    ) {
                        Icon(Icons.Default.BookmarkAdd, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("标记")
                    }
                }

                Spacer(Modifier.height(14.dp))
                if (trackBookmarks.isEmpty()) {
                    Text(
                        text = "当前曲目还没有断点书签，适合播客、有声书与长 Mix 记录精彩段落。",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.textSecondary
                    )
                } else {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 280.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        items(trackBookmarks, key = { it.id }) { bm ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.surfacePill)
                                    .clickable {
                                        onJumpToMs(bm.positionMs)
                                        onDismiss()
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    text = formatBookmarkMs(bm.positionMs),
                                    style = MaterialTheme.typography.labelLarge,
                                    fontWeight = FontWeight.Bold,
                                    color = colors.accentPrimary
                                )
                                Spacer(Modifier.width(10.dp))
                                Text(
                                    text = bm.note,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.textPrimary,
                                    modifier = Modifier.weight(1f)
                                )
                                IconButton(
                                    onClick = { scope.launch { bookmarkStore.deleteBookmark(bm.id) } },
                                    modifier = Modifier.size(30.dp)
                                ) {
                                    Icon(
                                        Icons.Default.Delete,
                                        contentDescription = "删除",
                                        tint = colors.textSecondary,
                                        modifier = Modifier.size(16.dp)
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun formatBookmarkMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
}
