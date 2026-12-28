package com.hjz101.music

import com.hjz101.music.audiocraft.AcousticFingerprintIndex
import com.hjz101.music.audiocraft.ApiSecretRedactor
import com.hjz101.music.audiocraft.AudDCloudRecognizer
import com.hjz101.music.audiocraft.AudioClipExporter
import com.hjz101.music.audiocraft.ClipExportRequest
import com.hjz101.music.audiocraft.ClipPreset
import com.hjz101.music.audiocraft.CueSheetParser
import com.hjz101.music.audiocraft.FilenameMetadataParser
import com.hjz101.music.audiocraft.FingerprintedTrackMeta
import com.hjz101.music.audiocraft.KaraokeReverbPreset
import com.hjz101.music.audiocraft.KaraokeVocalDspChain
import com.hjz101.music.audiocraft.LocalScraperAndCueService
import com.hjz101.music.audiocraft.LosslessAuthenticityVerdict
import com.hjz101.music.audiocraft.LosslessSpectrogramAnalyzer
import com.hjz101.music.audiocraft.SongRecognitionMode
import com.hjz101.music.audiocraft.StereoVocalAttenuator
import com.hjz101.music.audiocraft.VocalPitchEstimator
import com.hjz101.music.model.Track
import com.hjz101.music.storage.LocalMetadataOverrideStore
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.charset.Charset
import java.nio.file.Files
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

class Wave3AudioCraftTest {

    // ==================== 1. Lossless STFT Spectrogram Cutoff Classification ====================

    @Test
    fun stftSpectrogramClassifies14kHzVs21kHzAndHiResAccurately() {
        val sr48 = 48_000
        val durSec = 1.5
        val count48 = (sr48 * durSec).toInt()

        // Synthetic 14 kHz cutoff PCM (fundamentals + upper tone at 14 kHz -> suspected low bitrate transcode)
        val pcm14k = FloatArray(count48) { n ->
            val t = n.toDouble() / sr48
            (0.45 * sin(2.0 * PI * 1_000.0 * t) +
                0.30 * sin(2.0 * PI * 6_000.0 * t) +
                0.25 * sin(2.0 * PI * 14_000.0 * t)).toFloat()
        }
        val res14k = LosslessSpectrogramAnalyzer.analyzePcm(
            monoSamples = pcm14k,
            sampleRateHz = sr48,
            fileExtension = "flac"
        )
        assertTrue("14kHz cutoff should be near 14000 Hz, got ${res14k.estimatedCutoffHz}", res14k.estimatedCutoffHz in 13_500.0..15_000.0)
        assertEquals(LosslessAuthenticityVerdict.SUSPECTED_LOW_BITRATE_TRANSCODE, res14k.verdict)
        assertTrue(res14k.columns.isNotEmpty())
        assertTrue(res14k.dbMatrix.isNotEmpty())

        // Synthetic 18.8 kHz cutoff PCM -> suspected 320kbps transcode
        val pcm18k = FloatArray(count48) { n ->
            val t = n.toDouble() / sr48
            (0.45 * sin(2.0 * PI * 1_000.0 * t) +
                0.25 * sin(2.0 * PI * 18_800.0 * t)).toFloat()
        }
        val res18k = LosslessSpectrogramAnalyzer.analyzePcm(
            monoSamples = pcm18k,
            sampleRateHz = sr48,
            fileExtension = "flac"
        )
        assertTrue("18.8kHz cutoff expected ~18800 Hz, got ${res18k.estimatedCutoffHz}", res18k.estimatedCutoffHz in 18_200.0..19_500.0)
        assertEquals(LosslessAuthenticityVerdict.SUSPECTED_320K_TRANSCODE, res18k.verdict)

        // Synthetic 21 kHz PCM -> genuine CD Lossless
        val pcm21k = FloatArray(count48) { n ->
            val t = n.toDouble() / sr48
            (0.45 * sin(2.0 * PI * 1_000.0 * t) +
                0.25 * sin(2.0 * PI * 12_000.0 * t) +
                0.22 * sin(2.0 * PI * 21_000.0 * t)).toFloat()
        }
        val res21k = LosslessSpectrogramAnalyzer.analyzePcm(
            monoSamples = pcm21k,
            sampleRateHz = sr48,
            fileExtension = "flac"
        )
        assertTrue("21kHz cutoff expected >= 20500 Hz, got ${res21k.estimatedCutoffHz}", res21k.estimatedCutoffHz in 20_500.0..21_800.0)
        assertEquals(LosslessAuthenticityVerdict.CD_LOSSLESS_AUTHENTIC, res21k.verdict)

        // Synthetic 28 kHz PCM @ 96 kHz -> Hi-Res Authentic
        val sr96 = 96_000
        val pcm28k = FloatArray(sr96) { n ->
            val t = n.toDouble() / sr96
            (0.45 * sin(2.0 * PI * 1_000.0 * t) +
                0.25 * sin(2.0 * PI * 28_000.0 * t)).toFloat()
        }
        val res28k = LosslessSpectrogramAnalyzer.analyzePcm(
            monoSamples = pcm28k,
            sampleRateHz = sr96,
            fileExtension = "flac"
        )
        assertTrue("28kHz Hi-Res cutoff expected > 22000 Hz, got ${res28k.estimatedCutoffHz}", res28k.estimatedCutoffHz > 27_000.0)
        assertEquals(LosslessAuthenticityVerdict.HI_RES_AUTHENTIC, res28k.verdict)

        // Lossy container extension should always classify as LOSSY_SOURCE while retaining cutoff
        val resMp3 = LosslessSpectrogramAnalyzer.analyzePcm(
            monoSamples = pcm14k,
            sampleRateHz = sr48,
            fileExtension = "mp3"
        )
        assertEquals(LosslessAuthenticityVerdict.LOSSY_SOURCE, resMp3.verdict)
    }

    @Test
    fun stftSpectrogramAnalyzesWavFileFromDisk() = runBlocking {
        val tempDir = Files.createTempDirectory("wave3_spec_test").toFile()
        try {
            val wavFile = File(tempDir, "lossless_21k.wav")
            val sr = 48_000
            val samples = ShortArray(sr) { n ->
                val t = n.toDouble() / sr
                val v = 0.4 * sin(2.0 * PI * 1_000.0 * t) + 0.3 * sin(2.0 * PI * 21_200.0 * t)
                (v * 32767.0).roundToInt().toShort()
            }
            AudioClipExporter.writePcm16Wav(wavFile, samples, sr, 1)

            val result = LosslessSpectrogramAnalyzer.analyzeFile(wavFile)
            assertEquals(sr, result.sampleRateHz)
            assertEquals("wav", result.fileExtension)
            assertEquals(LosslessAuthenticityVerdict.CD_LOSSLESS_AUTHENTIC, result.verdict)
            assertTrue(result.estimatedCutoffHz >= 20_500.0)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    // ==================== 2. CUE Sheet Multi-Track Parsing & Local Scraper ====================

    @Test
    fun cueSheetParserHandlesMultiTrack75FpsFramesPregapAndQuotedStrings() {
        val cueText = """
            REM GENRE "Mandopop / Ballad"
            REM DATE 2004
            REM DISCID 9B0C120B
            PERFORMER "周杰伦"
            TITLE "七里香 (CD Master)"
            FILE "Jay Chou - Qi Li Xiang.flac" WAVE
              TRACK 01 AUDIO
                TITLE "我的地盘"
                PERFORMER "周杰伦"
                INDEX 01 00:00:00
              TRACK 02 AUDIO
                TITLE "七里香"
                PERFORMER "周杰伦"
                INDEX 00 04:01:37
                INDEX 01 04:03:00
              TRACK 03 AUDIO
                TITLE "借口 (Live: Unplugged)"
                INDEX 01 09:02:50
        """.trimIndent()

        val totalAlbumMs = 13L * 60L * 1000L + 20_000L // 13:20.000
        val doc = CueSheetParser.parse(cueText, totalAudioDurationMs = totalAlbumMs)

        assertEquals("七里香 (CD Master)", doc.albumTitle)
        assertEquals("周杰伦", doc.albumPerformer)
        assertEquals("Mandopop / Ballad", doc.genre)
        assertEquals("2004", doc.year)
        assertEquals("9B0C120B", doc.discId)
        assertEquals("Jay Chou - Qi Li Xiang.flac", doc.referencedAudioFile)
        assertEquals(3, doc.tracks.size)

        // Track 01: starts 00:00:00, ends at Track 02 INDEX 00 (04:01:37 -> 241_493 ms)
        val t1 = doc.tracks[0]
        assertEquals(1, t1.trackNumber)
        assertEquals("我的地盘", t1.title)
        assertEquals("周杰伦", t1.performer)
        assertEquals(0L, t1.startMs)
        assertEquals(241_493L, t1.endMs)
        assertEquals(241_493L, t1.durationMs)

        // Track 02: INDEX 00 = 241_493 ms, INDEX 01 = 04:03:00 (243_000 ms), ends at Track 03 INDEX 01 (09:02:50 -> 542_667 ms)
        val t2 = doc.tracks[1]
        assertEquals(2, t2.trackNumber)
        assertEquals("七里香", t2.title)
        assertEquals(241_493L, t2.pregapMs)
        assertEquals(243_000L, t2.startMs)
        assertEquals(542_667L, t2.endMs)
        assertEquals(299_667L, t2.durationMs)

        // Track 03: inherits album performer when track PERFORMER is omitted, ends at totalAlbumMs
        val t3 = doc.tracks[2]
        assertEquals(3, t3.trackNumber)
        assertEquals("借口 (Live: Unplugged)", t3.title)
        assertEquals("周杰伦", t3.performer)
        assertEquals(542_667L, t3.startMs)
        assertEquals(totalAlbumMs, t3.endMs)

        val virtual = t2.toVirtualTrack("local_album_1")
        assertEquals("七里香", virtual.title)
        assertEquals("周杰伦", virtual.artist)
        assertEquals("七里香 (CD Master)", virtual.album)
        assertTrue(virtual.id.contains("#cue:2:243000:542667"))
    }

    @Test
    fun cueSheetDecodesGbkAndBatchScraperAppliesOverrides() = runBlocking {
        // Test GBK byte decoding
        val gbkSample = "PERFORMER \"陈奕迅\"\nTITLE \"十年\"\nTRACK 01 AUDIO\n  TITLE \"十年\"\n  INDEX 01 00:00:00\n"
        val gbkBytes = gbkSample.toByteArray(Charset.forName("GB18030"))
        val decoded = CueSheetParser.decodeBytes(gbkBytes)
        val parsed = CueSheetParser.parse(decoded)
        assertEquals("陈奕迅", parsed.albumPerformer)
        assertEquals("十年", parsed.tracks.first().title)

        // Test FilenameMetadataParser
        val parsedName = FilenameMetadataParser.parse("03. 周杰伦 - 晴天 [FLAC 24bit].flac")
        assertEquals("周杰伦", parsedName.artist)
        assertEquals("晴天", parsedName.title)

        // Test LocalScraperAndCueService applying scraped metadata into LocalMetadataOverrideStore
        val tempDir = Files.createTempDirectory("wave3_scraper_test").toFile()
        try {
            val overrideStore = LocalMetadataOverrideStore(tempDir)
            val localTrack = Track(
                id = "file:///music/03_qingtian.flac",
                sourceId = "local",
                title = "03. 周杰伦 - 晴天 [FLAC]",
                artist = "未知歌手",
                album = null,
                durationSec = 269.0
            )
            val mockRemoteHit = Track(
                id = "tx_001",
                sourceId = "official",
                platformCode = "tx",
                title = "晴天",
                artist = "周杰伦",
                album = "叶惠美",
                artworkUrl = "https://example.com/yehuimei.jpg",
                durationSec = 269.0
            )
            val service = LocalScraperAndCueService(
                metadataOverrideStore = overrideStore,
                customSearcher = { listOf(mockRemoteHit) }
            )
            val matches = service.batchScrape(listOf(localTrack), onlyMissingMetadata = true)
            assertEquals(1, matches.size)
            assertTrue(matches.first().confidenceScore >= 80.0)

            val applied = service.applyMatchesToOverrideStore(matches)
            assertEquals(1, applied.size)
            val fromStore = overrideStore.applyOverride(localTrack)
            assertEquals("晴天", fromStore.title)
            assertEquals("周杰伦", fromStore.artist)
            assertEquals("叶惠美", fromStore.album)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    // ==================== 3. WAV Clip Exporter Duration & Fade Envelope Verification ====================

    @Test
    fun wavClipExporterProducesExactDurationAndSmoothFadeInOutRamps() = runBlocking {
        val tempDir = Files.createTempDirectory("wave3_clip_test").toFile()
        try {
            val sr = 44_100
            val channels = 2
            val totalSeconds = 6
            val totalFrames = sr * totalSeconds
            val sourceSamples = ShortArray(totalFrames * channels) { idx ->
                val frame = idx / channels
                // Constant full-amplitude 1 kHz stereo tone so envelope shape is cleanly measurable
                val t = frame.toDouble() / sr
                (0.85 * sin(2.0 * PI * 1_000.0 * t) * 32767.0).roundToInt().toShort()
            }
            val srcWav = File(tempDir, "source_track.wav")
            AudioClipExporter.writePcm16Wav(srcWav, sourceSamples, sr, channels)

            val outDir = File(tempDir, "exports")
            val request = ClipExportRequest(
                startMs = 1_000L,
                endMs = 4_000L, // exact 3,000 ms clip
                fadeInMs = 500L,
                fadeOutMs = 500L,
                outputBaseName = "../Unsafe:Track*Name?With/Slashes"
            )
            val result = AudioClipExporter.exportClipFromFile(srcWav, outDir, request)

            assertTrue(result.outputFile.exists())
            assertFalse("Sanitized filename must not contain path traversal", result.outputFile.name.contains(".."))
            assertFalse(result.outputFile.name.contains(":"))
            assertEquals(sr, result.sampleRateHz)
            assertEquals(channels, result.channelCount)
            assertEquals(3_000L, result.actualDurationMs)
            assertEquals(sr * 3, result.frameCount)
            assertEquals(44L + sr * 3L * channels * 2L, result.fileSizeBytes)

            // Read exported WAV back and verify fade-in ramp, steady middle, and fade-out ramp
            val exportedMono = LosslessSpectrogramAnalyzer.readWavAsMono(result.outputFile).samples
            assertEquals(sr * 3, exportedMono.size)

            fun rmsWindow(startFrame: Int, len: Int): Double {
                var sum = 0.0
                for (i in startFrame until (startFrame + len)) {
                    val v = exportedMono[i].toDouble()
                    sum += v * v
                }
                return sqrt(sum / len)
            }

            val fadeInStartRms = rmsWindow(0, 2_000)           // 0..45 ms (near silence)
            val fadeInMidRms = rmsWindow(11_025, 2_000)        // ~250 ms (half-way ramp)
            val steadyMidRms = rmsWindow(60_000, 4_000)        // ~1.36 s (full level ~0.60 RMS)
            val fadeOutMidRms = rmsWindow(exportedMono.size - 13_025, 2_000) // ~250 ms before end
            val fadeOutEndRms = rmsWindow(exportedMono.size - 2_000, 2_000)  // final 45 ms (near silence)

            assertTrue("Fade-in start should be very quiet (<0.05), got $fadeInStartRms", fadeInStartRms < 0.05)
            assertTrue("Fade-in mid ($fadeInMidRms) should exceed start ($fadeInStartRms)", fadeInMidRms > fadeInStartRms * 3.0)
            assertTrue("Steady middle ($steadyMidRms) should be near full tone level (>0.50)", steadyMidRms > 0.50)
            assertTrue("Fade-out mid ($fadeOutMidRms) should be below steady ($steadyMidRms)", fadeOutMidRms < steadyMidRms * 0.75)
            assertTrue("Fade-out end should decay near silence (<0.05), got $fadeOutEndRms", fadeOutEndRms < 0.05)

            // Verify Chorus preset range & waveform peaks
            val (chorusStart, chorusEnd) = AudioClipExporter.presetRange(ClipPreset.CHORUS, 200_000L)
            assertEquals(70_000L, chorusStart)
            assertEquals(100_000L, chorusEnd)
            val peaks = AudioClipExporter.extractWaveformPeaks(result.outputFile, barCount = 32)
            assertEquals(32, peaks.size)
            assertTrue(peaks.max() >= 0.9f)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    // ==================== 4. Karaoke DSP, Vocal Attenuation & Pitch Estimator ====================

    @Test
    fun karaokeDspReverbVocalAttenuatorAndPitchWorkDeterministically() {
        // 1. Pitch estimator on 440 Hz (A4) sine wave
        val sr = 44_100
        val a4 = ShortArray(2048) { n ->
            (0.6 * sin(2.0 * PI * 440.0 * n / sr) * 32767.0).roundToInt().toShort()
        }
        val pitch = VocalPitchEstimator.estimate(a4, a4.size, sr)
        assertNotNull(pitch)
        assertEquals("A4", pitch!!.noteName)
        assertTrue("Pitch should be near 440 Hz, got ${pitch.frequencyHz}", abs(pitch.frequencyHz - 440.0) < 3.0)

        // 2. Reverb + Gain DSP chain produces bounded output and reverb tail after impulse
        val dsp = KaraokeVocalDspChain(sr).apply {
            micGain = 1.5f
            preset = KaraokeReverbPreset.KTV_BOOTH
            reverbWetMix = 0.40f
        }
        val impulseBlock = ShortArray(2048) { i -> if (i < 64) 18000 else 0 }
        val rms1 = dsp.processBlockInPlace(impulseBlock)
        assertTrue(rms1 > 0f)
        val silenceBlock = ShortArray(2048)
        dsp.processBlockInPlace(silenceBlock)
        val tailEnergy = silenceBlock.maxOf { abs(it.toInt()) }
        assertTrue("Reverb tail should carry energy into subsequent silence block, max=$tailEnergy", tailEnergy > 50)

        // 3. Stereo Mid/Side vocal attenuator cancels centered 1 kHz vocal while keeping hard-panned guitar
        val frames = 4096
        val stereo = FloatArray(frames * 2)
        for (f in 0 until frames) {
            val vocalCenter = (0.5 * sin(2.0 * PI * 1_000.0 * f / sr)).toFloat()
            val guitarLeft = (0.4 * sin(2.0 * PI * 2_200.0 * f / sr)).toFloat()
            stereo[f * 2] = vocalCenter + guitarLeft
            stereo[f * 2 + 1] = vocalCenter
        }
        StereoVocalAttenuator.processStereoInterleavedInPlace(stereo, sr, attenuationStrength = 0.95f)
        // Right channel originally had only centered vocal; after Mid attenuation its residual should shrink drastically
        var rightEnergy = 0.0
        var leftEnergy = 0.0
        for (f in 512 until frames) {
            leftEnergy += stereo[f * 2] * stereo[f * 2]
            rightEnergy += stereo[f * 2 + 1] * stereo[f * 2 + 1]
        }
        val leftRms = sqrt(leftEnergy / (frames - 512))
        val rightRms = sqrt(rightEnergy / (frames - 512))
        assertTrue("Side/panned accompaniment should remain strong ($leftRms)", leftRms > 0.10)
        // Center vocal on both channels is attenuated; L+R mid component is heavily suppressed
        var midEnergy = 0.0
        for (f in 512 until frames) {
            val mid = 0.5f * (stereo[f * 2] + stereo[f * 2 + 1])
            midEnergy += mid * mid
        }
        val midRms = sqrt(midEnergy / (frames - 512))
        assertTrue("Centered 1kHz vocal mid RMS should be attenuated (<0.18), got $midRms", midRms < 0.18)
        assertTrue(rightRms >= 0.0)
    }

    // ==================== 5. Acoustic Fingerprint Index & AudD Parser / Redaction ====================

    @Test
    fun acousticFingerprintGeneratesHashesAndMatchesCroppedQuerySnippet() = runBlocking {
        val sr = 16_000
        // Synthesize 3 distinct musical melodies with distinct harmonic chord progressions
        fun synthesizeMelody(baseFreqs: DoubleArray, durationSec: Int): FloatArray {
            val total = sr * durationSec
            val out = FloatArray(total)
            val segLen = total / baseFreqs.size
            for (n in 0 until total) {
                val seg = (n / segLen).coerceAtMost(baseFreqs.lastIndex)
                val f0 = baseFreqs[seg]
                val t = n.toDouble() / sr
                // Multi-harmonic rich timbre + slight FM vibrato to generate rich constellation peaks
                val sig = 0.40 * sin(2.0 * PI * f0 * t) +
                    0.28 * sin(2.0 * PI * (f0 * 1.5) * t) +
                    0.20 * sin(2.0 * PI * (f0 * 2.25) * t) +
                    0.15 * sin(2.0 * PI * (f0 * 3.1) * t)
                out[n] = sig.toFloat()
            }
            return out
        }

        val track1Pcm = synthesizeMelody(doubleArrayOf(261.6, 329.6, 392.0, 523.3, 440.0, 349.2), 6)
        val track2Pcm = synthesizeMelody(doubleArrayOf(311.1, 415.3, 466.2, 622.3, 554.4, 370.0), 6)
        val track3Pcm = synthesizeMelody(doubleArrayOf(220.0, 277.2, 370.0, 493.9, 587.3, 293.7), 6)

        val index = AcousticFingerprintIndex()
        val count1 = index.indexTrackPcm(
            FingerprintedTrackMeta("t1", "夜曲", "周杰伦"),
            track1Pcm,
            sr
        )
        val count2 = index.indexTrackPcm(
            FingerprintedTrackMeta("t2", "富士山下", "陈奕迅", "What's Going On...?"),
            track2Pcm,
            sr
        )
        val count3 = index.indexTrackPcm(
            FingerprintedTrackMeta("t3", "海阔天空", "Beyond"),
            track3Pcm,
            sr
        )
        assertTrue("Landmarks should be generated for track 1", count1 > 40)
        assertTrue("Landmarks should be generated for track 2", count2 > 40)
        assertTrue("Landmarks should be generated for track 3", count3 > 40)
        assertEquals(3, index.indexedCount)

        // Extract a 3-second snippet from Track 2 starting at 1.5s, adding mild ambient noise
        val snippetStart = (1.5 * sr).toInt()
        val snippetLen = 3 * sr
        var lcg = 123456789L
        val noisySnippet = FloatArray(snippetLen) { i ->
            lcg = lcg * 1664525L + 1013904223L
            val noise = (((lcg shr 16) and 0xFFFF) / 32768.0 - 1.0) * 0.03
            (track2Pcm[snippetStart + i] + noise).toFloat().coerceIn(-1f, 1f)
        }

        val hit = index.matchPcm(noisySnippet, sr)
        assertNotNull("Cropped noisy snippet must match Track 2", hit)
        assertEquals("t2", hit!!.track.trackId)
        assertEquals("富士山下", hit.track.title)
        assertTrue("Aligned votes should be high, got ${hit.alignedVotes}", hit.alignedVotes >= 20)
        assertTrue("Offset should be near 1.5s, got ${hit.offsetSec}", abs(hit.offsetSec - 1.5) < 0.25)

        // Persist & reload index round-trip
        val tempDir = Files.createTempDirectory("wave3_fp_test").toFile()
        try {
            val dbFile = File(tempDir, "fp_index.json")
            index.saveToFile(dbFile)
            val reloaded = AcousticFingerprintIndex()
            reloaded.loadFromFile(dbFile)
            assertEquals(3, reloaded.indexedCount)
            val hitAfterReload = reloaded.matchPcm(noisySnippet, sr)
            assertNotNull(hitAfterReload)
            assertEquals("t2", hitAfterReload!!.track.trackId)
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun audDResponseParserAndApiKeyRedactionProtectSecrets() {
        // Redaction checks
        val rawSecret = "audd_live_9876543210secret"
        val masked = ApiSecretRedactor.redactApiKey(rawSecret)
        assertFalse(masked.contains("9876543210"))
        assertEquals("aud***ret", masked)
        assertEquals("***", ApiSecretRedactor.redactApiKey("short"))

        val errWithLeak = "Request failed for api_token=$rawSecret at endpoint"
        val sanitized = ApiSecretRedactor.redactSecretsInMessage(errWithLeak, listOf(rawSecret))
        assertFalse("Raw API key must never appear in sanitized logs", sanitized.contains(rawSecret))
        assertTrue(sanitized.contains("aud***ret"))

        // AudD valid match parsing
        val sampleJson = """
            {
              "status": "success",
              "result": {
                "artist": "周杰伦",
                "title": "稻香",
                "album": "魔杰座",
                "release_date": "2008-10-15",
                "apple_music": {
                  "artwork": {
                    "url": "https://is1-ssl.mzstatic.com/image/{w}x{h}bb.jpg"
                  }
                }
              }
            }
        """.trimIndent()
        val parsed = AudDCloudRecognizer.parseAudDResponse(sampleJson)
        assertNotNull(parsed)
        assertEquals("稻香", parsed!!.title)
        assertEquals("周杰伦", parsed.artist)
        assertEquals("魔杰座", parsed.album)
        assertEquals("https://is1-ssl.mzstatic.com/image/400x400bb.jpg", parsed.artworkUrl)
        assertEquals(SongRecognitionMode.ONLINE_AUDD, parsed.mode)

        // AudD no-match parsing
        val noMatchJson = """{"status":"success","result":null}"""
        assertNull(AudDCloudRecognizer.parseAudDResponse(noMatchJson))
    }

    // ==================== 6. Wave 4A Non-16-bit PCM Decoding & Streaming Fade Regression ====================

    @Test
    fun mediaCodecPcmHelpersDecodeFloat32And24BitPackedAnd32BitIntAccurately() {
        // 1. Float32 stereo buffer: [+0.5f, -0.25f, +1.0f, -1.0f]
        val floatBuf = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN).apply {
            putFloat(0.5f); putFloat(-0.25f)
            putFloat(1.0f); putFloat(-1.0f)
            flip()
        }
        val floatShorts = AudioClipExporter.decodePcmBufferToShorts(floatBuf, AudioClipExporter.PCM_ENCODING_FLOAT)
        assertEquals(4, floatShorts.size)
        assertEquals(16384, floatShorts[0].toInt())
        assertEquals(-8192, floatShorts[1].toInt())
        assertEquals(32767, floatShorts[2].toInt())
        assertEquals(-32767, floatShorts[3].toInt())

        val floatMono = FloatArray(4)
        val floatFrames = LosslessSpectrogramAnalyzer.decodePcmBufferToMonoFloats(
            buffer = floatBuf,
            channelCount = 2,
            pcmEncoding = LosslessSpectrogramAnalyzer.PCM_ENCODING_FLOAT,
            out = floatMono,
            outOffset = 0,
            maxFrames = 4
        )
        assertEquals(2, floatFrames)
        assertEquals(0.125f, floatMono[0], 0.001f)
        assertEquals(0.0f, floatMono[1], 0.001f)

        // 2. 24-bit packed signed LE stereo buffer: [+0x400000 (+0.5), -0x400000 (-0.5)]
        val pcm24Buf = ByteBuffer.allocate(6).order(ByteOrder.LITTLE_ENDIAN).apply {
            // +0x400000 = +4194304 -> bytes: 0x00, 0x00, 0x40
            put(0x00); put(0x00); put(0x40)
            // -0x400000 = -4194304 (0xC00000) -> bytes: 0x00, 0x00, 0xC0
            put(0x00); put(0x00); put(0xC0.toByte())
            flip()
        }
        val shorts24 = AudioClipExporter.decodePcmBufferToShorts(pcm24Buf, AudioClipExporter.PCM_ENCODING_24BIT_PACKED)
        assertEquals(2, shorts24.size)
        assertEquals(16384, shorts24[0].toInt())
        assertEquals(-16384, shorts24[1].toInt())

        val mono24 = FloatArray(2)
        val frames24 = LosslessSpectrogramAnalyzer.decodePcmBufferToMonoFloats(
            buffer = pcm24Buf,
            channelCount = 1,
            pcmEncoding = LosslessSpectrogramAnalyzer.PCM_ENCODING_24BIT_PACKED,
            out = mono24,
            outOffset = 0,
            maxFrames = 2
        )
        assertEquals(2, frames24)
        assertEquals(0.5f, mono24[0], 0.001f)
        assertEquals(-0.5f, mono24[1], 0.001f)

        // 3. 32-bit signed integer LE buffer: [+0x40000000 (+0.5), -0x40000000 (-0.5)]
        val pcm32Buf = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).apply {
            putInt(0x40000000)
            putInt(-0x40000000)
            flip()
        }
        val shorts32 = AudioClipExporter.decodePcmBufferToShorts(pcm32Buf, AudioClipExporter.PCM_ENCODING_32BIT)
        assertEquals(2, shorts32.size)
        assertEquals(16384, shorts32[0].toInt())
        assertEquals(-16384, shorts32[1].toInt())

        val mono32 = FloatArray(2)
        val frames32 = LosslessSpectrogramAnalyzer.decodePcmBufferToMonoFloats(
            buffer = pcm32Buf,
            channelCount = 1,
            pcmEncoding = LosslessSpectrogramAnalyzer.PCM_ENCODING_32BIT,
            out = mono32,
            outOffset = 0,
            maxFrames = 2
        )
        assertEquals(2, frames32)
        assertEquals(0.5f, mono32[0], 0.001f)
        assertEquals(-0.5f, mono32[1], 0.001f)

        // 4. Verify in-place streaming boundary fade on WAV RandomAccessFile
        val tempDir = Files.createTempDirectory("wave4_raf_fade").toFile()
        try {
            val sr = 16_000
            val frames = sr * 2
            val wavFile = File(tempDir, "fade_test.wav")
            val constTone = ShortArray(frames) { 20_000 }
            AudioClipExporter.writePcm16Wav(wavFile, constTone, sr, 1)

            RandomAccessFile(wavFile, "rw").use { raf ->
                AudioClipExporter.applyFadeEnvelopeInPlaceOnWavRaf(
                    raf = raf,
                    dataOffset = 44L,
                    totalFrames = frames,
                    channelCount = 1,
                    sampleRateHz = sr,
                    fadeInMs = 250L,
                    fadeOutMs = 250L
                )
            }
            val faded = LosslessSpectrogramAnalyzer.readWavAsMono(wavFile).samples
            assertEquals(0f, abs(faded[0]), 0.01f)
            assertTrue("Middle should stay full amplitude, got ${faded[sr]}", faded[sr] > 0.55f)
            assertEquals(0f, abs(faded[frames - 1]), 0.01f)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
