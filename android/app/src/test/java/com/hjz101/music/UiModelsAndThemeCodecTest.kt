package com.hjz101.music

import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.library.ListeningHeatmapBuilder
import com.hjz101.music.ui.library.PlaylistFolderStore
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.AppExperienceConfig
import com.hjz101.music.ui.theme.AppFontFamilyOption
import com.hjz101.music.ui.theme.CustomThemeConfig
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.ui.theme.LyricStyleConfig
import com.hjz101.music.ui.theme.NowPlayingArchitecture
import com.hjz101.music.ui.theme.OrbitVisualStyle
import com.hjz101.music.ui.visuals.AudioVisualUniforms
import com.hjz101.music.ui.visuals.QuickCommandCatalog
import com.hjz101.music.ui.visuals.QuickCommandId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.nio.charset.StandardCharsets
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Base64
import kotlin.random.Random

class UiModelsAndThemeCodecTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    // ==================== 1. XINRAN-THEME Codec Tests ====================

    @Test
    fun `XINRAN-THEME share code roundtrip preserves fields and normalizes hex`() {
        val original = CustomThemeConfig(
            isEnabled = true,
            name = "暗夜霓虹",
            primaryHex = "ff4d8d",
            secondaryHex = "#00e5ff",
            backgroundBlurRadius = 36.0,
            backgroundImageOpacity = 0.45,
            glassTintStrength = 0.30,
            layoutArchitecture = NowPlayingArchitecture.CLASSIC_VINYL_DECK
        )

        val shareCode = original.encodeShareCode()
        assertTrue(shareCode.startsWith(CustomThemeConfig.SHARE_PREFIX))

        val decoded = CustomThemeConfig.decodeShareCode(shareCode)
        assertNotNull(decoded)
        assertEquals(true, decoded!!.isEnabled)
        assertEquals("暗夜霓虹", decoded.name)
        assertEquals("#FF4D8D", decoded.primaryHex)
        assertEquals("#00E5FF", decoded.secondaryHex)
        assertEquals(36.0, decoded.backgroundBlurRadius, 0.001)
        assertEquals(0.45, decoded.backgroundImageOpacity, 0.001)
        assertEquals(0.30, decoded.glassTintStrength, 0.001)
        assertEquals(NowPlayingArchitecture.CLASSIC_VINYL_DECK, decoded.layoutArchitecture)
    }

    @Test
    fun `XINRAN-THEME decodes iOS JSON payload with camelCase layoutArchitecture and clamps out-of-range values`() {
        val iosJson = """
            {
              "isEnabled": true,
              "name": "iOS 复古主题",
              "primaryHex": "#10b981",
              "secondaryHex": "#f59e0b",
              "backgroundBlurRadius": 120.0,
              "backgroundImageOpacity": 0.99,
              "glassTintStrength": -0.5,
              "layoutArchitecture": "retroTTPlayer"
            }
        """.trimIndent()
        val encoded = CustomThemeConfig.SHARE_PREFIX + Base64.getEncoder()
            .encodeToString(iosJson.toByteArray(StandardCharsets.UTF_8))

        val decoded = CustomThemeConfig.decodeShareCode("  $encoded \n")
        assertNotNull(decoded)
        assertEquals("iOS 复古主题", decoded!!.name)
        assertEquals("#10B981", decoded.primaryHex)
        assertEquals("#F59E0B", decoded.secondaryHex)
        assertEquals(60.0, decoded.backgroundBlurRadius, 0.001)
        assertEquals(0.85, decoded.backgroundImageOpacity, 0.001)
        assertEquals(0.0, decoded.glassTintStrength, 0.001)
        assertEquals(NowPlayingArchitecture.RETRO_TTPLAYER, decoded.layoutArchitecture)
    }

    @Test
    fun `XINRAN-THEME rejects missing prefix, invalid base64, and corrupt JSON`() {
        assertNull(CustomThemeConfig.decodeShareCode("invalid-code"))
        assertNull(CustomThemeConfig.decodeShareCode("OTHER-PREFIX:e30="))
        assertNull(CustomThemeConfig.decodeShareCode("XINRAN-THEME:"))
        assertNull(CustomThemeConfig.decodeShareCode("XINRAN-THEME:!!!not-base64!!!"))
        val badJsonB64 = Base64.getEncoder().encodeToString("{not-json".toByteArray(StandardCharsets.UTF_8))
        assertNull(CustomThemeConfig.decodeShareCode("XINRAN-THEME:$badJsonB64"))
    }

    // ==================== 2. CustomThemeStore Persistence Tests ====================

    @Test
    fun `CustomThemeStore persists theme, lyric style, experience, and wallpaper across reloads`() {
        val dir = tempFolder.newFolder("theme_store_test")
        val store = CustomThemeStore(dir)

        store.updateTheme(
            CustomThemeConfig(
                isEnabled = true,
                name = "星河杂志",
                primaryHex = "#8B5CF6",
                secondaryHex = "#38BDF8",
                layoutArchitecture = NowPlayingArchitecture.EDITORIAL_MAGAZINE
            )
        )
        store.updateLyricStyle(
            LyricStyleConfig(
                fontFamily = AppFontFamilyOption.SERIF,
                fontSizeSp = 26f,
                activeColorHex = "#FDE68A",
                inactiveColorHex = "#94A3B8",
                strokeEnabled = true,
                glowEnabled = true,
                glowRadiusDp = 14f
            )
        )
        store.updateExperience(
            AppExperienceConfig(
                pureOfflineMode = true,
                allowMultiAppAudio = true,
                cacheWhileListening = false,
                autoFollowSystemTheme = false,
                globalFontFamily = AppFontFamilyOption.MONOSPACE,
                orbitVisualStyle = OrbitVisualStyle.WAVE_CROWN,
                agslShaderPreset = AgslShaderPreset.BLACK_HOLE_NEBULA,
                agslIntensity = 1.2f,
                agslHighRefreshRate = false
            )
        )
        store.recordRecentCommand(QuickCommandId.PARAMETRIC_EQ.name)
        store.saveWallpaperBytes(byteArrayOf(1, 2, 3, 4))
        assertTrue(store.hasWallpaper.value)

        // Reload from disk in a fresh instance
        val reloaded = CustomThemeStore(dir)
        assertEquals("星河杂志", reloaded.themeConfig.value.name)
        assertEquals(NowPlayingArchitecture.EDITORIAL_MAGAZINE, reloaded.themeConfig.value.layoutArchitecture)
        assertEquals(AppFontFamilyOption.SERIF, reloaded.lyricStyle.value.fontFamily)
        assertEquals(26f, reloaded.lyricStyle.value.fontSizeSp, 0.01f)
        assertTrue(reloaded.lyricStyle.value.strokeEnabled)
        assertTrue(reloaded.experience.value.pureOfflineMode)
        assertEquals(OrbitVisualStyle.WAVE_CROWN, reloaded.experience.value.orbitVisualStyle)
        assertEquals(AgslShaderPreset.BLACK_HOLE_NEBULA, reloaded.experience.value.agslShaderPreset)
        assertEquals(listOf(QuickCommandId.PARAMETRIC_EQ.name), reloaded.experience.value.recentCommandIds)
        assertTrue(reloaded.hasWallpaper.value)

        // Reset clears wallpaper and defaults
        reloaded.reset()
        assertFalse(reloaded.hasWallpaper.value)
        assertFalse(reloaded.themeConfig.value.isEnabled)
        assertEquals(AgslShaderPreset.FLUID_AURORA, reloaded.experience.value.agslShaderPreset)
    }

    // ==================== 3. PlaylistFolderStore CRUD & Shuffle Pool Tests ====================

    @Test
    fun `PlaylistFolderStore supports CRUD, move, JSON reload, and deduplicated whole-folder shuffle`() {
        val dir = tempFolder.newFolder("playlist_folder_test")
        val store = PlaylistFolderStore(dir)

        val work = store.createFolder("通勤歌单", "#6366F1")
        val night = store.createFolder("深夜氛围", "#10B981")
        assertEquals(2, store.folders.value.size)

        assertTrue(store.renameFolder(work.id, "清晨通勤"))
        assertTrue(store.addPlaylistToFolder(work.id, "pl-1"))
        assertTrue(store.addPlaylistToFolder(work.id, "pl-2"))
        // Adding duplicate playlist ID returns false
        assertFalse(store.addPlaylistToFolder(work.id, "pl-1"))

        val t1 = Track(id = "1", sourceId = "wy", title = "夜曲", artist = "周杰伦")
        val t2 = Track(id = "2", sourceId = "wy", title = "晴天", artist = "周杰伦")
        val t3 = Track(id = "3", sourceId = "tx", title = "青花瓷", artist = "周杰伦")
        val playlists = listOf(
            UserPlaylist(id = "pl-1", name = "A", tracks = listOf(t1, t2)),
            UserPlaylist(id = "pl-2", name = "B", tracks = listOf(t2, t3)) // t2 duplicated across playlists
        )

        val combined = store.collectFolderTracks(work.id, playlists)
        assertEquals(listOf("wy::1", "wy::2", "tx::3"), combined.map { it.stableKey })

        val shuffled = store.collectShuffledTracks(work.id, playlists, Random(42))
        assertEquals(3, shuffled.size)
        assertEquals(combined.map { it.stableKey }.toSet(), shuffled.map { it.stableKey }.toSet())

        // Move pl-2 from work to night
        assertTrue(store.movePlaylistToFolder("pl-2", night.id))

        // Reload from disk and verify state
        val reloaded = PlaylistFolderStore(dir)
        val reloadedWork = reloaded.folders.value.first { it.id == work.id }
        val reloadedNight = reloaded.folders.value.first { it.id == night.id }
        assertEquals("清晨通勤", reloadedWork.name)
        assertEquals(listOf("pl-1"), reloadedWork.playlistIds)
        assertEquals(listOf("pl-2"), reloadedNight.playlistIds)

        assertTrue(reloaded.deleteFolder(night.id))
        assertEquals(1, reloaded.folders.value.size)
    }

    // ==================== 4. 365-Day Heatmap Aggregation Tests ====================

    @Test
    fun `ListeningHeatmapBuilder aggregates 365 days, streaks, intensity buckets, and ignores older entries`() {
        val anchorDate = LocalDate.of(2026, 12, 27)
        val nowMs = anchorDate.atTime(15, 0).toInstant(ZoneOffset.UTC).toEpochMilli()

        fun dayMs(daysAgo: Long, hour: Int = 12): Long =
            anchorDate.minusDays(daysAgo).atTime(hour, 0).toInstant(ZoneOffset.UTC).toEpochMilli()

        val sampleTrack = Track(id = "t1", sourceId = "wy", title = "稻香", artist = "周杰伦")
        val history = listOf(
            // Today: 2 entries on same day -> aggregated to 8 plays
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(0, 10), playCount = 5, totalListenSec = 1000L),
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(0, 14), playCount = 3, totalListenSec = 600L),
            // Yesterday: 4 plays
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(1), playCount = 4, totalListenSec = 800L),
            // 2 days ago: 2 plays -> 3-day current streak!
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(2), playCount = 2, totalListenSec = 400L),
            // Earlier 4-day streak (days 20..23 ago)
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(20), playCount = 1, totalListenSec = 200L),
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(21), playCount = 6, totalListenSec = 1200L),
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(22), playCount = 1, totalListenSec = 200L),
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(23), playCount = 1, totalListenSec = 200L),
            // Out of 365-day window (400 days ago -> must be ignored)
            PlayHistoryEntry(track = sampleTrack, lastPlayedAtMs = dayMs(400), playCount = 99, totalListenSec = 99999L)
        )

        val summary = ListeningHeatmapBuilder.build365DayHeatmap(history, nowMs = nowMs)

        assertEquals(365, summary.cells.size)
        assertEquals(7, summary.activeDays)
        assertEquals(3, summary.currentStreakDays)
        assertEquals(4, summary.longestStreakDays)
        assertEquals(23, summary.totalPlays)
        assertEquals(4600L, summary.totalListenSeconds)

        // Verify level buckets (maxPlays = 8 on today)
        val todayCell = summary.cells.last()
        assertEquals("2026-12-27", todayCell.dayKey)
        assertEquals(8, todayCell.playCount)
        assertEquals(4, todayCell.level)

        val yesterdayCell = summary.cells[summary.cells.lastIndex - 1]
        assertEquals(4, yesterdayCell.playCount)
        assertEquals(2, yesterdayCell.level) // 4/8 = 0.50 -> level 2

        val twoDaysAgoCell = summary.cells[summary.cells.lastIndex - 2]
        assertEquals(2, twoDaysAgoCell.playCount)
        assertEquals(1, twoDaysAgoCell.level) // 2/8 = 0.25 -> level 1

        val threeDaysAgoCell = summary.cells[summary.cells.lastIndex - 3]
        assertEquals(0, threeDaysAgoCell.level)
    }

    // ==================== 5. QuickCommandPalette Search Filter Tests ====================

    @Test
    fun `QuickCommandCatalog provides 20+ actions and searches Chinese and English keywords accurately`() {
        assertTrue(QuickCommandCatalog.all.size >= 20)
        assertEquals(QuickCommandId.entries.size, QuickCommandCatalog.all.size)

        // Blank / whitespace returns full catalog
        assertEquals(QuickCommandCatalog.all.size, QuickCommandCatalog.search("   ").size)

        // Exact & bilingual keyword hits
        assertEquals(QuickCommandId.PARAMETRIC_EQ, QuickCommandCatalog.search("PEQ").firstOrNull()?.id)
        assertTrue(QuickCommandCatalog.search("SMB").any { it.id == QuickCommandId.ADD_REMOTE_SOURCE })
        assertEquals(QuickCommandId.BATCH_LUFS, QuickCommandCatalog.search("LUFS").firstOrNull()?.id)
        assertTrue(QuickCommandCatalog.search("BPM").any { it.id == QuickCommandId.SMART_DJ_CROSSFADE })
        assertTrue(QuickCommandCatalog.search("离线").any { it.id == QuickCommandId.TOGGLE_OFFLINE_MODE })
        assertTrue(QuickCommandCatalog.search("歌单").any { it.id == QuickCommandId.PLAYLIST_FOLDERS })
        assertTrue(QuickCommandCatalog.search("歌词").any { it.id == QuickCommandId.SPEECH_TO_LYRICS })
        assertTrue(QuickCommandCatalog.search("黑胶").any { it.id == QuickCommandId.NOW_PLAYING_ARCHITECTURE })
        assertTrue(QuickCommandCatalog.search("Mac").any { it.id == QuickCommandId.LAN_HANDOFF })

        // Non-existent query returns empty list
        assertTrue(QuickCommandCatalog.search("zzzzzz-nonexistent").isEmpty())
    }

    // ==================== 6. AudioVisualUniforms Sanity Test ====================

    @Test
    fun `AudioVisualUniforms computes smoothed bass, mid, treble and 8-band outputs cleanly`() {
        val raw = FloatArray(16) { idx -> if (idx < 4) 0.9f else if (idx < 10) 0.5f else 0.2f }
        val first = AudioVisualUniforms.compute(raw, previous = null)
        assertTrue(first.bass > 0.85f)
        assertTrue(first.mid in 0.45f..0.55f)
        assertTrue(first.treble in 0.15f..0.25f)

        val silence = FloatArray(16) { 0f }
        val decayed = AudioVisualUniforms.compute(silence, previous = first, smoothing = 0.25f)
        assertTrue(decayed.bass < first.bass && decayed.bass > 0.5f)
    }
}
