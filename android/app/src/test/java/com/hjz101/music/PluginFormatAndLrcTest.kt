package com.hjz101.music

import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.NativeCryptoBridge
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PluginFormatAndLrcTest {
    @Test
    fun detectsMusicFreeLxQtCr3AndRejectsEncryptedBlobs() {
        val mf = PluginFormatDetector.detect("module.exports = { platform: 'qq', search() {} };")
        assertTrue(mf is PluginDetectionResult.Supported && mf.protocol == PluginProtocolKind.MUSICFREE)

        val lx = PluginFormatDetector.detect("// @name DemoLX\n// @version 1.2.0\nglobalThis.lx.on(lx.EVENT_NAMES.request, () => {});")
        assertTrue(lx is PluginDetectionResult.Supported && lx.protocol == PluginProtocolKind.LX && lx.headerName == "DemoLX")

        val qt = PluginFormatDetector.detect("globalThis.MusicPlugin = { info: { name: 'DemoQT' }, async getMusicUrl() {} };")
        assertTrue(qt is PluginDetectionResult.Supported && qt.protocol == PluginProtocolKind.QT)

        val cr3 = PluginFormatDetector.detect("exports.manifest = { manifestVersion: 3, engines: { logicRuntime: 'ceru-js@1' } };")
        assertTrue(cr3 is PluginDetectionResult.Supported && cr3.protocol == PluginProtocolKind.CR3)

        val encrypted = PluginFormatDetector.detect("CR3:encrypted-blob")
        assertTrue(encrypted is PluginDetectionResult.Unsupported)
    }

    @Test
    fun nativeCryptoHandlesShortAesKeyEmptyHmacAndNullJson() {
        // Short AES key (<16 bytes) must pad instead of throwing InvalidKeyException
        val encHex = NativeCryptoBridge.handle(
            "aes_encrypt",
            """{"text":"secret","key":"shortkey","iv":null,"mode":"ecb"}"""
        )
        assertTrue(encHex.isNotEmpty())

        // Empty HMAC key must follow RFC 2104 (zero-padded block) without throwing
        val hmac = NativeCryptoBridge.handle("hmac_sha256", """{"text":"abc","key":""}""")
        assertEquals(64, hmac.length)

        // Expanded LogRedactor coverage
        val sensitive = "https://alice:hunter2@api.test/v1?vkey=999 CERU_KEY-secret123 Bearer eyJabc x-api-key=topsecret"
        val clean = LogRedactor.redact(sensitive)
        assertTrue(!clean.contains("hunter2"))
        assertTrue(!clean.contains("999"))
        assertTrue(!clean.contains("secret123"))
        assertTrue(!clean.contains("eyJabc"))
        assertTrue(!clean.contains("topsecret"))
    }

    @Test
    fun parsesStandardEnhancedYrcQrcAndBilingualLrcWithWordTimings() {
        val main = "[offset:500]\n[00:10.50]<00:10.50>Hello <00:11.00>World\n[12500,2000](12500,500,0)Second (13000,500,0)Line\n[15000,1500]你(15000,400)好(15400,500)"
        val trans = "[00:10.50]你好世界"
        val doc = LrcParser.parse(main, trans)

        assertTrue(doc.isSynced)
        assertTrue(doc.hasWordTiming)
        assertEquals(3, doc.lines.size)
        assertEquals(10.0, doc.lines[0].timeSec, 0.01)
        assertEquals("Hello World", doc.lines[0].text)
        assertEquals("你好世界", doc.lines[0].translation)
        assertEquals(2, doc.lines[0].words.size)
        assertEquals("Hello ", doc.lines[0].words[0].text)
        assertEquals("Second Line", doc.lines[1].text)
        assertEquals(2, doc.lines[1].words.size)
        assertEquals("你好", doc.lines[2].text)
        assertEquals(2, doc.lines[2].words.size)
        assertEquals(0, doc.activeLineIndex(10.2))
        assertEquals(1, doc.activeLineIndex(12.2))

        // Same-timestamp inline bilingual merging + HTML entity decoding
        val inlineBilingual = "[00:05.00]Don&apos;t go\n[00:05.00]别走\n[00:09.00]一路向北"
        val mergedDoc = LrcParser.parse(inlineBilingual)
        assertEquals(2, mergedDoc.lines.size)
        assertEquals("Don't go", mergedDoc.lines[0].text)
        assertEquals("别走", mergedDoc.lines[0].translation)

        // Fallback karaoke tokenization for standard LRC
        val fallbackWords = LrcParser.buildKaraokeWords(mergedDoc.lines[1], nextLineTimeSec = 13.0)
        assertEquals(4, fallbackWords.size)
        assertEquals("一", fallbackWords[0].text)
        assertEquals("北", fallbackWords[3].text)
        assertTrue(fallbackWords[0].startSec < fallbackWords[3].endSec)
    }

    @Test
    fun lyricMatcherPenalizesVersionMismatchesAndRanksWordLevelHigher() {
        val target = com.hjz101.music.model.Track(
            id = "1",
            sourceId = "p1",
            title = "晴天",
            artist = "周杰伦",
            durationSec = 269.0
        )
        val exact = target.copy(id = "2", sourceId = "p2", title = "晴天 (原版)", durationSec = 270.0)
        val djVersion = target.copy(id = "3", sourceId = "p2", title = "晴天 (DJ加快版)", artist = "某翻唱", durationSec = 190.0)

        val exactScore = com.hjz101.music.lyrics.LyricMatcher.scoreCandidateTrack(target, exact)
        val djScore = com.hjz101.music.lyrics.LyricMatcher.scoreCandidateTrack(target, djVersion)
        assertTrue("Exact match ($exactScore) should far outscore DJ cover ($djScore)", exactScore > djScore + 40.0)

        val plainDoc = LrcParser.parse("[00:01.00]Line1\n[00:05.00]Line2")
        val yrcDoc = LrcParser.parse("[1000,2000](1000,500,0)Line(1500,500,0)1\n[5000,2000](5000,500,0)Line(5500,500,0)2")
        assertTrue(
            com.hjz101.music.lyrics.LyricMatcher.scoreLyricDocument(yrcDoc) >
                com.hjz101.music.lyrics.LyricMatcher.scoreLyricDocument(plainDoc)
        )

        // Offset shifts word timings as well
        val shifted = com.hjz101.music.lyrics.LyricPronunciationEngine.applyOffset(yrcDoc, 0.5)
        assertEquals(1.5, shifted.lines[0].words[0].startSec, 0.01)
    }

    @Test
    fun nativeCryptoAndRedactorAndQualityChain() {
        assertEquals("5d41402abc4b2a76b9719d911017c592", NativeCryptoBridge.handle("md5", """{"text":"hello"}"""))
        assertEquals(
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
            NativeCryptoBridge.handle("sha256", """{"text":"hello"}""")
        )

        val redacted = LogRedactor.redact("https://api.test/stream?id=1&token=abc123&s=salt99")
        assertTrue(redacted.contains("token=<redacted>"))
        assertTrue(redacted.contains("s=<redacted>"))
        assertTrue(!redacted.contains("abc123"))

        assertEquals(listOf(AudioQuality.FLAC, AudioQuality.Q320K, AudioQuality.Q128K), AudioQuality.FLAC.fallbackChain())
    }

    @Test
    fun stripsNonSungCreditLinesAndDetectsDuetAlignment() {
        val raw = """
            [00:00.00]作词：方文山
            [00:01.00]作曲：周杰伦
            [00:02.00]编曲：林迈可
            [00:03.00]版权声明：未经许可不得翻唱
            [00:10.00]男：故事的小黄花
            [00:14.00]女：从出生那年就飘着
            [00:18.00]合：童年的荡秋千
        """.trimIndent()
        val doc = LrcParser.parse(raw)
        assertEquals(3, doc.lines.size)
        assertEquals(com.hjz101.music.model.LyricAlignment.START, doc.lines[0].alignment)
        assertEquals(com.hjz101.music.model.LyricAlignment.END, doc.lines[1].alignment)
        assertEquals(com.hjz101.music.model.LyricAlignment.CENTER, doc.lines[2].alignment)
    }

    @Test
    fun lyricMatcherNormalizesTraditionalChineseAndPenalizesWrongArtist() {
        val target = com.hjz101.music.model.Track(
            id = "1",
            sourceId = "p1",
            title = "晴天",
            artist = "周杰伦",
            durationSec = 269.0
        )
        val traditional = target.copy(id = "2", sourceId = "p2", title = "晴天", artist = "周杰倫", durationSec = 269.5)
        val wrongArtist = target.copy(id = "3", sourceId = "p2", title = "晴天", artist = "完全不同的歌手", durationSec = 269.0)

        val tradScore = com.hjz101.music.lyrics.LyricMatcher.scoreCandidateTrack(target, traditional)
        val wrongScore = com.hjz101.music.lyrics.LyricMatcher.scoreCandidateTrack(target, wrongArtist)
        assertTrue("Traditional Chinese artist match ($tradScore) should strongly outscore wrong artist ($wrongScore)", tradScore > wrongScore + 40.0)
    }

    @Test
    fun longToneCurveRisesFastThenDriftsSmoothly() {
        val early = com.hjz101.music.ui.components.computeSyllableRevealProgress(
            positionSec = 0.28,
            startSec = 0.0,
            endSec = 2.0
        )
        val mid = com.hjz101.music.ui.components.computeSyllableRevealProgress(
            positionSec = 1.0,
            startSec = 0.0,
            endSec = 2.0
        )
        val end = com.hjz101.music.ui.components.computeSyllableRevealProgress(
            positionSec = 2.0,
            startSec = 0.0,
            endSec = 2.0
        )
        assertTrue("Long-tone attack should reach ~0.78-0.82 by 0.28s, got $early", early in 0.75..0.85)
        assertTrue("Midpoint should drift smoothly above attack ($early < $mid < 1.0)", mid > early && mid < 1.0)
        assertEquals(1.0, end, 0.001)
    }

    @Test
    fun audioQualityProbeDetectsFlac24Flac16AndHonestLossyMp3() {
        fun makeFlacHeader(sampleRate: Int, bitDepth: Int): ByteArray {
            val h = ByteArray(42)
            h[0] = 'f'.code.toByte(); h[1] = 'L'.code.toByte(); h[2] = 'a'.code.toByte(); h[3] = 'C'.code.toByte()
            h[4] = 0; h[5] = 0; h[6] = 0; h[7] = 34
            val info = (sampleRate.toLong() shl 44) or (((bitDepth - 1).toLong() and 0x1FL) shl 36)
            for (i in 0 until 8) {
                h[18 + i] = ((info ushr (56 - i * 8)) and 0xFFL).toByte()
            }
            return h
        }

        val hiRes = com.hjz101.music.playback.AudioQualityProbe.inspectHeader(
            makeFlacHeader(96_000, 24),
            claimedQuality = AudioQuality.FLAC
        )
        assertEquals(AudioQuality.FLAC24, hiRes?.detectedQuality)
        assertEquals(96_000, hiRes?.sampleRateHz)
        assertEquals(24, hiRes?.bitDepth)

        val cdFlac = com.hjz101.music.playback.AudioQualityProbe.inspectHeader(
            makeFlacHeader(44_100, 16),
            claimedQuality = AudioQuality.FLAC24
        )
        assertEquals(AudioQuality.FLAC, cdFlac?.detectedQuality)
        assertEquals(44_100, cdFlac?.sampleRateHz)
        assertEquals(16, cdFlac?.bitDepth)

        val fakeFlacMp3 = byteArrayOf('I'.code.toByte(), 'D'.code.toByte(), '3'.code.toByte(), 3, 0, 0)
        val mp3Probe = com.hjz101.music.playback.AudioQualityProbe.inspectHeader(
            fakeFlacMp3,
            contentType = "audio/mpeg",
            claimedQuality = AudioQuality.FLAC
        )
        assertEquals(AudioQuality.Q320K, mp3Probe?.detectedQuality)
    }
}
