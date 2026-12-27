package com.hjz101.music

import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.LyricLine
import com.hjz101.music.model.LyricWord
import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.ui.extras.DiscoverSectionVisibility
import com.hjz101.music.ui.extras.LayoutDensity
import com.hjz101.music.ui.extras.LyricSourceKind
import com.hjz101.music.ui.extras.LyricSourceSearchEngine
import com.hjz101.music.ui.extras.LyricSyncBadge
import com.hjz101.music.ui.extras.MiniPlayerStyle
import com.hjz101.music.ui.extras.PluginSubscriptionHubStore
import com.hjz101.music.ui.extras.PromptEnergy
import com.hjz101.music.ui.extras.PromptMood
import com.hjz101.music.ui.extras.PromptTempo
import com.hjz101.music.ui.extras.PromptTimeOfDay
import com.hjz101.music.ui.extras.SmartPromptPlaylistEngine
import com.hjz101.music.ui.extras.SubscriptionUrlValidation
import com.hjz101.music.ui.extras.UiLayoutCustomizationStore
import com.hjz101.music.ui.extras.UiLayoutPreferences
import com.hjz101.music.ui.extras.WrappedPeriod
import com.hjz101.music.ui.extras.WrappedStoryStatsBuilder
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

class Wave3UxExtrasTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    // ==================== 1. SmartPromptPlaylistEngine ====================

    @Test
    fun smartPromptParsesChineseMoodLanguageTimeAndCount() {
        val plan = SmartPromptPlaylistEngine.parsePrompt("深夜 舒缓 华语 25首")
        assertEquals(25, plan.targetCount)
        assertEquals(PromptTimeOfDay.LATE_NIGHT, plan.timeOfDay)
        assertEquals(PromptEnergy.LOW, plan.energy)
        assertEquals(PromptTempo.SLOW, plan.tempo)
        assertTrue(PromptMood.NIGHT in plan.moods)
        assertTrue(PromptMood.CALM in plan.moods)
        assertTrue("华语" in plan.languageHints)
        assertTrue(plan.searchQueries.isNotEmpty())
    }

    @Test
    fun smartPromptParsesEnglishWorkoutEnergyAndCount() {
        val plan = SmartPromptPlaylistEngine.parsePrompt("workout energetic 15")
        assertEquals(15, plan.targetCount)
        assertEquals(PromptEnergy.HIGH, plan.energy)
        assertEquals(PromptTempo.FAST, plan.tempo)
        assertTrue(PromptMood.ENERGETIC in plan.moods)
    }

    @Test
    fun smartPromptClampsCountAndIgnoresDecadeNumbers() {
        val low = SmartPromptPlaylistEngine.parsePrompt("专注 钢琴 2首")
        assertEquals(SmartPromptPlaylistEngine.MIN_TRACK_COUNT, low.targetCount)

        val high = SmartPromptPlaylistEngine.parsePrompt("华语 经典 999首")
        assertEquals(SmartPromptPlaylistEngine.MAX_TRACK_COUNT, high.targetCount)

        val decade = SmartPromptPlaylistEngine.parsePrompt("90年代 粤语怀旧经典")
        assertEquals(SmartPromptPlaylistEngine.DEFAULT_TRACK_COUNT, decade.targetCount)
        assertTrue("粤语" in decade.languageHints)
        assertTrue(PromptMood.NOSTALGIC in decade.moods)
    }

    @Test
    fun smartPromptRanksByMoodTagsHistoryAndRespectsCount() {
        val nightTrack = Track(
            id = "t1",
            sourceId = "local",
            platformCode = "wy",
            title = "深夜雨夜钢琴",
            artist = "林宥嘉",
            album = "夜曲",
            durationSec = 250.0
        )
        val workoutTrack = Track(
            id = "t2",
            sourceId = "local",
            platformCode = "tx",
            title = "Power Gym EDM Remix",
            artist = "DJ Pump",
            album = "Workout Hits",
            durationSec = 190.0
        )
        val fillerTracks = (3..18).map { i ->
            Track(
                id = "t$i",
                sourceId = "local",
                title = "Track $i",
                artist = "Artist $i",
                durationSec = 200.0
            )
        }

        val lateNightTs = LocalDate.of(2026, 6, 10)
            .atTime(23, 30)
            .toInstant(ZoneOffset.UTC)
            .toEpochMilli()
        val history = listOf(
            PlayHistoryEntry(track = nightTrack, lastPlayedAtMs = lateNightTs, playCount = 8, totalListenSec = 2000L)
        )
        val tags = mapOf(
            nightTrack.stableKey to listOf("#深夜", "#舒缓"),
            workoutTrack.stableKey to listOf("#健身", "#动感")
        )

        val nightResult = SmartPromptPlaylistEngine.scoreAndCurate(
            prompt = "深夜 舒缓 华语 6首",
            libraryTracks = listOf(workoutTrack) + fillerTracks,
            favorites = listOf(nightTrack),
            history = history,
            tagsByTrack = tags,
            zoneId = ZoneOffset.UTC
        )
        assertEquals(6, nightResult.tracks.size)
        assertEquals(nightTrack.stableKey, nightResult.tracks.first().stableKey)

        val workoutResult = SmartPromptPlaylistEngine.scoreAndCurate(
            prompt = "workout energetic 5",
            libraryTracks = listOf(nightTrack, workoutTrack) + fillerTracks,
            tagsByTrack = tags,
            zoneId = ZoneOffset.UTC
        )
        assertEquals(5, workoutResult.tracks.size)
        assertEquals(workoutTrack.stableKey, workoutResult.tracks.first().stableKey)
    }

    // ==================== 2. WrappedStoryStatsBuilder ====================

    @Test
    fun wrappedStoryComputesPeakHourTopArtistLoyaltyAndStreak() {
        val baseDay = LocalDate.of(2026, 12, 20)
        fun utcMs(daysAgo: Long, hour: Int): Long =
            baseDay.minusDays(daysAgo).atTime(hour, 15).toInstant(ZoneOffset.UTC).toEpochMilli()

        val nowMs = baseDay.atTime(23, 50).toInstant(ZoneOffset.UTC).toEpochMilli()

        val t1 = Track(id = "1", sourceId = "wy", title = "夜曲", artist = "周杰伦", durationSec = 226.0)
        val t2 = Track(id = "2", sourceId = "wy", title = "晴天", artist = "周杰伦", durationSec = 269.0)
        val t3 = Track(id = "3", sourceId = "tx", title = "富士山下", artist = "陈奕迅", durationSec = 259.0)
        val t4 = Track(id = "4", sourceId = "tx", title = "稻香", artist = "周杰伦", durationSec = 223.0)
        val t5 = Track(id = "5", sourceId = "kg", title = "起风了", artist = "买辣椒也用券", durationSec = 325.0)
        val t6 = Track(id = "6", sourceId = "kg", title = "孤勇者", artist = "陈奕迅", durationSec = 256.0)

        // 4 consecutive days ending on baseDay (daysAgo 0,1,2,3) + older 2-day run (daysAgo 10,11)
        val history = listOf(
            PlayHistoryEntry(t1, lastPlayedAtMs = utcMs(0, 23), playCount = 10, totalListenSec = 2260L),
            PlayHistoryEntry(t2, lastPlayedAtMs = utcMs(1, 23), playCount = 6, totalListenSec = 1614L),
            PlayHistoryEntry(t3, lastPlayedAtMs = utcMs(2, 14), playCount = 5, totalListenSec = 1295L),
            PlayHistoryEntry(t4, lastPlayedAtMs = utcMs(3, 23), playCount = 4, totalListenSec = 892L),
            PlayHistoryEntry(t5, lastPlayedAtMs = utcMs(10, 9), playCount = 3, totalListenSec = 975L),
            PlayHistoryEntry(t6, lastPlayedAtMs = utcMs(11, 20), playCount = 2, totalListenSec = 512L)
        )
        val playlists = listOf(UserPlaylist(id = "pl1", name = "夜听", tracks = listOf(t1, t2)))

        val stats = WrappedStoryStatsBuilder.compute(
            history = history,
            favorites = listOf(t1, t3),
            playlists = playlists,
            period = WrappedPeriod.YEAR_365,
            nowMs = nowMs,
            zoneId = ZoneOffset.UTC
        )

        assertEquals(30, stats.totalPlays)
        assertEquals(6, stats.uniqueTrackCount)
        assertEquals(2, stats.favoritesCount)
        assertEquals(1, stats.playlistsCount)
        assertEquals(5, stats.topFiveSongs.size)
        assertEquals("夜曲", stats.topFiveSongs.first().track.title)

        // Top artist: 周杰伦 = 10 + 6 + 4 = 20 / 30 = 66.7%
        assertNotNull(stats.topArtist)
        assertEquals("周杰伦", stats.topArtist?.artist)
        assertEquals(20, stats.topArtist?.playCount)
        assertEquals(66.7, stats.topArtist?.loyaltyPercent ?: 0.0, 0.1)

        // Peak hour = 23 (10 + 6 + 4 = 20 plays at 23:00)
        assertEquals(23, stats.peakHour)
        assertEquals(20, stats.hourlyPlays[23])
        assertEquals("深夜微光巡航者", stats.personaTitle)

        // 365-day streak: 6 active days, 4 consecutive current & longest streak
        assertEquals(6, stats.activeDays365)
        assertEquals(4, stats.currentStreakDays)
        assertEquals(4, stats.longestStreakDays)
        assertTrue(stats.shareSummaryText.contains("周杰伦"))
    }

    // ==================== 3. LyricSourceSearchEngine ====================

    @Test
    fun lyricSourceParsesLrclibAndRoundTripsWordTimedBilingualLrc() {
        val target = Track(id = "s1", sourceId = "wy", title = "Lemon", artist = "米津玄师", durationSec = 255.0)
        val lrclibJson = """
            [
              {
                "id": 101,
                "trackName": "Lemon",
                "artistName": "米津玄师",
                "duration": 255.0,
                "syncedLyrics": "[00:01.50]夢ならばどれほどよかったでしょう\n[00:06.20]未だにあなたのことを夢にみる",
                "plainLyrics": "夢ならばどれほどよかったでしょう"
              },
              {
                "id": 102,
                "trackName": "Lemon",
                "artistName": "米津玄师",
                "duration": 255.0,
                "syncedLyrics": null,
                "plainLyrics": "夢ならばどれほどよかったでしょう\n未だにあなたのことを夢にみる"
              }
            ]
        """.trimIndent()

        val parsed = LyricSourceSearchEngine.parseLrclibSearchResponse(lrclibJson, target)
        assertEquals(2, parsed.size)
        assertEquals(LyricSourceKind.LRCLIB, parsed[0].sourceKind)
        assertEquals(LyricSyncBadge.LINE_SYNCED, parsed[0].syncBadge)
        assertEquals(LyricSyncBadge.PLAIN_TEXT, parsed[1].syncBadge)
        assertTrue(parsed[0].previewLines.first().contains("夢ならば"))

        // Round-trip word-timed + bilingual document via Enhanced LRC
        val richDoc = LyricDocument(
            lines = listOf(
                LyricLine(
                    timeSec = 1.5,
                    text = "Hello World",
                    translation = "你好世界",
                    words = listOf(
                        LyricWord("Hello ", 1.5, 2.0),
                        LyricWord("World", 2.0, 2.8)
                    )
                )
            ),
            isSynced = true
        )
        val serialized = LyricSourceSearchEngine.serializeDocumentToLrc(richDoc, title = "Test", artist = "Singer")
        val reparsed = LrcParser.parse(serialized)
        assertTrue(reparsed.isSynced)
        assertTrue(reparsed.hasWordTiming)
        assertEquals("你好世界", reparsed.lines.first().translation)
    }

    // ==================== 4. PluginSubscriptionHubStore ====================

    @Test
    fun pluginSubscriptionStoreValidatesSsrfUrlsAndPersistsCrud() = runTest {
        val dir = tempFolder.newFolder("plugin_subs")

        // Valid URLs
        assertTrue(
            PluginSubscriptionHubStore.validateSubscriptionUrl("https://cdn.example.com/plugins.json")
                is SubscriptionUrlValidation.Valid
        )
        assertTrue(
            PluginSubscriptionHubStore.validateSubscriptionUrl("http://plugins.xinran.dev/index.js")
                is SubscriptionUrlValidation.Valid
        )

        // Blocked SSRF / invalid URLs
        val blockedUrls = listOf(
            "",
            "file:///etc/passwd",
            "ftp://example.com/plugins.json",
            "https://user:secret@example.com/plugins.json",
            "http://localhost:8080/plugins.json",
            "http://127.0.0.1/plugins.json",
            "http://10.0.0.5/plugins.json",
            "http://172.16.4.2/plugins.json",
            "http://192.168.1.1/plugins.json",
            "http://169.254.169.254/latest/meta-data/",
            "http://100.64.0.1/plugins.json",
            "http://[::1]/plugins.json",
            "http://[::ffff:127.0.0.1]/plugins.json",
            "http://metadata.google.internal/computeMetadata/v1/",
            "http://printer.local/plugins.json"
        )
        for (bad in blockedUrls) {
            assertTrue(
                "Expected blocked URL: $bad",
                PluginSubscriptionHubStore.validateSubscriptionUrl(bad) is SubscriptionUrlValidation.Invalid
            )
        }

        // CRUD & persistence
        val store = PluginSubscriptionHubStore(dir)
        val added = store.addSubscription(
            url = "https://cdn.example.com/musicfree/plugins.json",
            name = "主力订阅",
            autoUpdate = true
        ).getOrThrow()
        assertEquals(1, store.entries.size)
        assertEquals("主力订阅", added.name)

        // Duplicate URL rejected
        val dup = store.addSubscription(url = "https://cdn.example.com/musicfree/plugins.json")
        assertTrue(dup.isFailure)

        // Update + sync metadata
        val updated = store.updateSubscription(
            id = added.id,
            name = "精选音源库",
            autoUpdate = false
        ).getOrThrow()
        assertEquals("精选音源库", updated.name)
        assertFalse(updated.autoUpdate)

        val syncedAt = Instant.parse("2026-12-27T12:00:00Z").toEpochMilli()
        store.recordSyncResult(added.id, syncedCount = 7, errorMessage = null, syncedAtMs = syncedAt)
        store.setAutoUpdateOnLaunch(false)

        // Reload from disk
        val reloaded = PluginSubscriptionHubStore(dir)
        assertFalse(reloaded.state.value.autoUpdateOnLaunch)
        assertEquals(1, reloaded.entries.size)
        assertEquals("精选音源库", reloaded.entries.first().name)
        assertEquals(7, reloaded.entries.first().pluginCount)
        assertEquals(syncedAt, reloaded.entries.first().lastSyncedAtMs)

        // Delete
        assertTrue(reloaded.deleteSubscription(added.id))
        assertTrue(reloaded.entries.isEmpty())
        assertTrue(PluginSubscriptionHubStore(dir).entries.isEmpty())
    }

    // ==================== 5. UiLayoutCustomizationStore ====================

    @Test
    fun uiLayoutStorePersistsAndClampsOutOfRangeValues() = runTest {
        val dir = tempFolder.newFolder("ui_layout")
        val store = UiLayoutCustomizationStore(dir)

        assertEquals(UiLayoutPreferences.DEFAULT, store.preferences.value)

        // Clamping checks
        store.setDefaultStartupTab(99)
        assertEquals(3, store.preferences.value.defaultStartupTab)
        store.setDefaultStartupTab(-4)
        assertEquals(0, store.preferences.value.defaultStartupTab)
        store.setDefaultStartupTab(2)
        assertEquals(2, store.preferences.value.defaultStartupTab)

        store.setArtworkCornerRadiusDp(4)
        assertEquals(12, store.preferences.value.artworkCornerRadiusDp)
        store.setArtworkCornerRadiusDp(99)
        assertEquals(32, store.preferences.value.artworkCornerRadiusDp)
        store.setArtworkCornerRadiusDp(24)
        assertEquals(24, store.preferences.value.artworkCornerRadiusDp)

        store.setDensity(LayoutDensity.COMPACT)
        store.setMiniPlayerStyle(MiniPlayerStyle.DOCKED_BAR)
        store.setShowTabBarLabels(false)
        store.setDiscoverSections {
            DiscoverSectionVisibility(
                showHeroCharts = true,
                showQuickCapsules = false,
                showDaily30AndFm = true,
                showFreshToday = false,
                showPlaylists = true
            )
        }

        // Reload from disk and verify persistence
        val reloaded = UiLayoutCustomizationStore(dir)
        val p = reloaded.preferences.value
        assertEquals(2, p.defaultStartupTab)
        assertEquals(LayoutDensity.COMPACT, p.density)
        assertEquals(MiniPlayerStyle.DOCKED_BAR, p.miniPlayerStyle)
        assertEquals(24, p.artworkCornerRadiusDp)
        assertFalse(p.showTabBarLabels)
        assertFalse(p.discoverSections.showQuickCapsules)
        assertFalse(p.discoverSections.showFreshToday)
        assertTrue(p.discoverSections.showHeroCharts)

        // Out-of-range JSON on disk is sanitized on load
        File(dir, "ui_layout_preferences.json").writeText(
            """{"defaultStartupTab": 42, "artworkCornerRadiusDp": 2}""",
            Charsets.UTF_8
        )
        val sanitized = UiLayoutCustomizationStore(dir).preferences.value
        assertEquals(3, sanitized.defaultStartupTab)
        assertEquals(12, sanitized.artworkCornerRadiusDp)

        // Minimalist preset & reset
        reloaded.applyMinimalistPreset()
        assertEquals(UiLayoutPreferences.MINIMALIST, reloaded.preferences.value)
        reloaded.resetDefaults()
        assertEquals(UiLayoutPreferences.DEFAULT, reloaded.preferences.value)
    }
}
