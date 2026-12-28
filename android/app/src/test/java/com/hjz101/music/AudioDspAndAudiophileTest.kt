package com.hjz101.music

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import com.hjz101.music.audiophile.DemucsHttpClient
import com.hjz101.music.audiophile.DsdContainerFormat
import com.hjz101.music.audiophile.DsdDecodeOptions
import com.hjz101.music.audiophile.DsdRateTier
import com.hjz101.music.audiophile.DsdTargetSampleRate
import com.hjz101.music.audiophile.FourTrackStemMixer
import com.hjz101.music.audiophile.HiResFormatInspector
import com.hjz101.music.audiophile.InstantDspStemsSeparator
import com.hjz101.music.audiophile.NativeDsdSoftDecoder
import com.hjz101.music.audiophile.StemTrackKind
import com.hjz101.music.audiophile.StemsMixerPreset
import com.hjz101.music.audiophile.StemsMixerState
import com.hjz101.music.dsp.AbRepeatAction
import com.hjz101.music.dsp.AbRepeatPhase
import com.hjz101.music.dsp.AudioDeviceAutoSwitchHelper
import com.hjz101.music.dsp.AudioOutputRoute
import com.hjz101.music.dsp.AudioRouteType
import com.hjz101.music.dsp.BatchAlbumLoudnessScanner
import com.hjz101.music.dsp.BatchScanItem
import com.hjz101.music.dsp.BuiltInIrPreset
import com.hjz101.music.dsp.BuiltInIrSynthesizer
import com.hjz101.music.dsp.CrossfeedPreset
import com.hjz101.music.dsp.DecodedStereoPcm
import com.hjz101.music.dsp.DeviceAudioProfileStore
import com.hjz101.music.dsp.DspConfig
import com.hjz101.music.dsp.EbuR128LoudnessEstimator
import com.hjz101.music.dsp.HeadTrackingSpatialService
import com.hjz101.music.dsp.HeadphoneAutoEqProfile
import com.hjz101.music.dsp.ParametricEqBand
import com.hjz101.music.dsp.ParametricEqPreset
import com.hjz101.music.dsp.PitchShiftConfig
import com.hjz101.music.dsp.PlaybackPrecisionStore
import com.hjz101.music.dsp.RbjBiquadFilter
import com.hjz101.music.dsp.ReplayGainMode
import com.hjz101.music.dsp.ReplayGainStore
import com.hjz101.music.dsp.StereoImpulseResponse
import com.hjz101.music.dsp.StereoPartitionedConvolver
import com.hjz101.music.dsp.WavIrLoader
import com.hjz101.music.dsp.XinranAudioProcessor
import com.hjz101.music.hardware.MusicAlarmAndSleepService
import com.hjz101.music.hardware.SleepTimerMode
import com.hjz101.music.model.Track
import com.hjz101.music.smartplay.AudiobookPodcastProService
import com.hjz101.music.smartplay.AutoQueueRadioEngine
import com.hjz101.music.smartplay.AutoQueueRadioMode
import com.hjz101.music.smartplay.BpmAndBeatMixAnalyzer
import com.hjz101.music.smartplay.ChapterMarkerParser
import com.hjz101.music.smartplay.ShowPlaybackProfile
import com.hjz101.music.smartplay.SmartDjCrossfadeConfig
import com.hjz101.music.smartplay.SmartSpeedSilenceAnalyzer
import com.hjz101.music.smartplay.TrackAcousticProfile
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sin
import kotlin.math.sqrt

class AudioDspAndAudiophileTest {

    // ==================== 1. RBJ Parametric EQ, Crossfeed, Convolver, Mono, Balance, Head Tracking ====================

    @Test
    fun rbjBiquadParametricEqBoostsTargetFrequencyAccurately() {
        val sr = 48_000
        val band = ParametricEqBand(frequencyHz = 1000.0, q = 1.41, gainDb = 6.0)
        val filter = RbjBiquadFilter.design(band, sr.toDouble())

        // Analytical response at center frequency should match +6 dB
        assertEquals(6.0, filter.magnitudeDb(1000.0, sr.toDouble()), 0.15)
        // Far away frequency should be near 0 dB
        assertEquals(0.0, filter.magnitudeDb(60.0, sr.toDouble()), 0.25)

        // Run a 1 kHz sine wave through XinranAudioProcessor and verify ~+6 dB (~2x amplitude) gain
        val processor = XinranAudioProcessor(
            DspConfig(
                enabled = true,
                eqEnabled = true,
                bands = listOf(band),
                softLimiterEnabled = false
            )
        )
        val n = 4800
        val left = FloatArray(n) { i -> (0.25 * sin(2.0 * PI * 1000.0 * i / sr)).toFloat() }
        val right = left.copyOf()
        val inputRms = rms(left, 1200, n)

        processor.processStereoFloatBlock(left, right, n, sr)
        val outputRms = rms(left, 1200, n)
        val gainDb = 20.0 * kotlin.math.log10(outputRms / inputRms)
        assertEquals(6.0, gainDb, 0.35)

        // Real-time telemetry should be populated
        val telemetry = processor.telemetry.value
        assertTrue(telemetry.rmsLeft > 0.2f)
        assertEquals(10, telemetry.bandLevels.size)
    }

    @Test
    fun bauerCrossfeedBleedsContralateralLowFreqAndPreservesEnergy() {
        val sr = 48_000
        val n = 4096
        // Hard-panned left 250 Hz sine wave, right channel silent
        val left = FloatArray(n) { i -> (0.5 * sin(2.0 * PI * 250.0 * i / sr)).toFloat() }
        val right = FloatArray(n)

        val processor = XinranAudioProcessor(
            DspConfig(enabled = true, crossfeedPreset = CrossfeedPreset.CMOY)
        )
        processor.processStereoFloatBlock(left, right, n, sr)

        val rightRms = rms(right, 512, n)
        val leftRms = rms(left, 512, n)
        // Right ear must receive filtered contralateral crossfeed bleed, yet remain softer than direct left ear
        assertTrue("Expected crossfeed bleed in right channel, got $rightRms", rightRms > 0.05)
        assertTrue("Direct channel ($leftRms) should exceed crossfeed channel ($rightRms)", leftRms > rightRms)
    }

    @Test
    fun monoDownmixBalanceAndBaseAudioProcessor16BitBufferRoundTrip() {
        val sr = 48_000
        val processor = XinranAudioProcessor(
            DspConfig(enabled = true, channelBalance = 0f, monoDownmix = true)
        )
        val format = AudioProcessor.AudioFormat(sr, 2, C.ENCODING_PCM_16BIT)
        processor.configure(format)
        processor.flush()

        // Feed 16-bit interleaved PCM: L = +0.8, R = 0.0 -> Mono downmix should output ~0.4 on both L and R
        val frames = 256
        val inBuf = ByteBuffer.allocate(frames * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until frames) {
            inBuf.putShort((0.8f * 32767f).toInt().toShort())
            inBuf.putShort(0)
        }
        inBuf.flip()
        processor.queueInput(inBuf)
        val outBuf = processor.output.order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(frames * 4, outBuf.remaining())
        val outL = outBuf.short.toFloat() / 32768f
        val outR = outBuf.short.toFloat() / 32768f
        assertEquals(0.4f, outL, 0.02f)
        assertEquals(outL, outR, 0.002f)

        // Channel balance test: full right (+1.0) should silence left channel
        val balProc = XinranAudioProcessor(DspConfig(enabled = true, channelBalance = 1.0f))
        val l = FloatArray(128) { 0.5f }
        val r = FloatArray(128) { 0.5f }
        balProc.processStereoFloatBlock(l, r, 128, sr)
        assertEquals(0f, l[64], 0.001f)
        assertEquals(0.5f, r[64], 0.001f)
    }

    @Test
    fun partitionedConvolverAndWavIrLoaderProduceValidReverbTail() {
        val sr = 48_000
        // 1. Built-in 4 spaces synthesize normalized non-empty stereo IRs
        for (preset in BuiltInIrPreset.builtInSpaces) {
            val ir = BuiltInIrSynthesizer.synthesize(preset, sr)
            assertTrue(ir.frameCount >= 256)
            assertTrue(ir.envelopePreview(24).max() > 0.9f)
        }

        // 2. Partitioned FFT Convolver with a synthetic delayed impulse echo at tap 600
        val irLen = 1024
        val irL = FloatArray(irLen).apply { this[0] = 0.8f; this[600] = 0.4f }
        val irR = FloatArray(irLen).apply { this[0] = 0.8f; this[600] = 0.4f }
        val convolver = StereoPartitionedConvolver(StereoImpulseResponse(irL, irR, sr, "Echo"), blockSize = 256)

        val total = 2048
        val sigL = FloatArray(total).apply { this[0] = 1.0f }
        val sigR = FloatArray(total).apply { this[0] = 1.0f }
        convolver.processInPlace(sigL, sigR, total, wetMix = 1.0f)

        // Overlap-save has 1 block (256) latency; verify both direct spike and echo energy appear in output
        val directPeak = (0 until 512).maxOf { abs(sigL[it]) }
        val echoPeak = (512 until 1200).maxOf { abs(sigL[it]) }
        assertTrue("Expected direct peak > 0.5, got $directPeak", directPeak > 0.5f)
        assertTrue("Expected echo peak > 0.2, got $echoPeak", echoPeak > 0.2f)

        // 3. WavIrLoader parses a written 16-bit WAV file cleanly
        val tmpWav = Files.createTempFile("xinran-ir-", ".wav").toFile()
        try {
            NativeDsdSoftDecoder.writeWavFile(tmpWav, arrayOf(irL, irR), sr, float32 = false)
            val loaded = WavIrLoader.loadFromFile(tmpWav, sr)
            assertEquals(irLen, loaded.frameCount)
            assertEquals(sr, loaded.sampleRate)
        } finally {
            tmpWav.delete()
        }
    }

    @Test
    fun headTrackingPannerShiftsInterauralLevelWithYaw() {
        val sr = 48_000
        val processor = XinranAudioProcessor(DspConfig(enabled = true, headTrackingEnabled = true, headTrackingStrength = 1.0f))
        val service = HeadTrackingSpatialService(context = null, audioProcessor = processor)
        service.setManualPose(yawDeg = 60f, pitchDeg = 0f)

        val n = 4800
        val l = FloatArray(n) { i -> (0.35 * sin(2.0 * PI * 600.0 * i / sr)).toFloat() }
        val r = l.copyOf()
        processor.processStereoFloatBlock(l, r, n, sr)

        val rmsL = rms(l, 2400, n)
        val rmsR = rms(r, 2400, n)
        assertTrue("Turning head right (+60°) should make left ear ($rmsL) louder than right ear ($rmsR)", rmsL > rmsR * 1.15)
    }

    // ==================== 2. EBU R128 LUFS Estimator & Batch Scanner ====================

    @Test
    fun ebuR128LufsEstimationAndBatchAlbumScannerWorkAccurately() = runBlocking {
        val sr = 48_000
        val n = sr * 2 // 2 seconds
        // Stereo 1 kHz sine at -20 dBFS amplitude (0.1 linear)
        val ampQuiet = 0.1f
        val quietL = FloatArray(n) { i -> (ampQuiet * sin(2.0 * PI * 1000.0 * i / sr)).toFloat() }
        val quietR = quietL.copyOf()
        val mQuiet = EbuR128LoudnessEstimator.analyzePcm(quietL, quietR, sr)

        // Stereo 1 kHz sine at -6 dBFS amplitude (0.5 linear)
        val ampLoud = 0.5f
        val loudL = FloatArray(n) { i -> (ampLoud * sin(2.0 * PI * 1000.0 * i / sr)).toFloat() }
        val loudR = loudL.copyOf()
        val mLoud = EbuR128LoudnessEstimator.analyzePcm(loudL, loudR, sr)

        // Amplitude ratio 5x = +13.98 dB difference in LUFS
        assertEquals(13.98, mLoud.integratedLufs - mQuiet.integratedLufs, 0.4)
        // Stereo 1 kHz sine at amplitude 0.5 has RMS -9 dBFS per channel -> stereo K-weighted LUFS around -6.7 LUFS
        assertTrue("Expected loud LUFS in [-9, -5], got ${mLoud.integratedLufs}", mLoud.integratedLufs in -9.0..-5.0)
        // ReplayGain to -14 LUFS should attenuate the loud track and boost the quiet track
        assertTrue(mLoud.computeGainDb(-14.0, preventClipping = true) < -4.0)
        assertTrue(mQuiet.computeGainDb(-14.0, preventClipping = true) > 3.0)

        // Batch scanner & persistent ReplayGainStore
        val dir = Files.createTempDirectory("xinran-rg-test").toFile()
        try {
            val store = ReplayGainStore(dir)
            store.updateSettings { it.copy(mode = ReplayGainMode.ALBUM, targetLufs = -14.0) }
            val scanner = BatchAlbumLoudnessScanner(store) { file ->
                if (file.name == "t1.wav") DecodedStereoPcm(quietL, quietR, sr)
                else DecodedStereoPcm(loudL, loudR, sr)
            }
            scanner.scanBatch(
                listOf(
                    BatchScanItem("k1", "Track 1", "alb1", File(dir, "t1.wav")),
                    BatchScanItem("k2", "Track 2", "alb1", File(dir, "t2.wav"))
                )
            )
            assertNotNull(store.getTrackMeasurement("k1"))
            assertNotNull(store.getAlbumMeasurement("alb1"))
            val reloaded = ReplayGainStore(dir)
            assertNotNull(reloaded.getAlbumMeasurement("alb1"))
            assertTrue(reloaded.resolvePlaybackGainDb("k1", "alb1") < 0f) // album dominated by loud track
        } finally {
            dir.deleteRecursively()
        }
    }

    // ==================== 3. DeviceAudioProfileStore & PlaybackPrecisionStore ====================

    @Test
    fun deviceAudioProfileStorePersistsPerRouteProfiles() {
        val dir = Files.createTempDirectory("xinran-device-prof").toFile()
        try {
            val store = DeviceAudioProfileStore(dir)
            val btRoute = AudioOutputRoute(AudioRouteType.BLUETOOTH_A2DP, "Sony WH-1000XM5", "AA:BB:CC")
            val usbRoute = AudioOutputRoute(AudioRouteType.USB_DAC, "FiiO KA13", "usb-1")

            store.saveProfile(btRoute, DspConfig(eqEnabled = true, eqPreset = ParametricEqPreset.VOCAL, crossfeedPreset = CrossfeedPreset.CMOY))
            store.saveProfile(usbRoute, DspConfig(eqEnabled = false, convolverPreset = BuiltInIrPreset.WARM_STUDIO))

            val reloaded = DeviceAudioProfileStore(dir)
            val btFound = reloaded.findProfile(btRoute)
            val usbFound = reloaded.findProfile(usbRoute)
            assertNotNull(btFound)
            assertNotNull(usbFound)
            assertEquals(ParametricEqPreset.VOCAL, btFound!!.dspConfig.eqPreset)
            assertEquals(CrossfeedPreset.CMOY, btFound.dspConfig.crossfeedPreset)
            assertEquals(BuiltInIrPreset.WARM_STUDIO, usbFound!!.dspConfig.convolverPreset)

            // Fallback by route type when exact device differs
            val anotherBt = AudioOutputRoute(AudioRouteType.BLUETOOTH_A2DP, "AirPods Pro", "DD:EE:FF")
            assertEquals(AudioRouteType.BLUETOOTH_A2DP, reloaded.findProfile(anotherBt)?.routeType)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun playbackPrecisionStorePitchAndAbLoopStateMachine() {
        val dir = Files.createTempDirectory("xinran-precision").toFile()
        try {
            val store = PlaybackPrecisionStore(dir)
            assertEquals(2.0f, PitchShiftConfig(semitones = 12).pitchMultiplier, 0.001f)
            assertEquals(0.5f, PitchShiftConfig(semitones = -12).pitchMultiplier, 0.001f)

            store.setPitchShift(semitones = 3, cents = 0)
            assertEquals(3, PlaybackPrecisionStore(dir).pitchShift.value.semitones)

            // A-B Repeat state machine with maxLoops = 2
            store.markA(10_000L)
            assertTrue(store.abPhase.value is AbRepeatPhase.MarkASet)
            assertTrue(store.markB(20_000L, maxLoops = 2))
            assertTrue(store.abPhase.value is AbRepeatPhase.Looping)

            // 1st loop boundary triggers SeekTo(10_000)
            assertEquals(AbRepeatAction.SeekTo(10_000L), store.evaluateAbPlayback(20_100L))
            // Hysteresis prevents immediate duplicate seek while player hasn't moved back yet
            assertEquals(AbRepeatAction.None, store.evaluateAbPlayback(20_150L))
            // After seek completes (position back to 10_200), reaching 20_000 finishes loop 2 -> CompletedAllLoops
            assertEquals(AbRepeatAction.None, store.evaluateAbPlayback(10_200L))
            assertEquals(AbRepeatAction.CompletedAllLoops, store.evaluateAbPlayback(20_050L))
            assertEquals(AbRepeatPhase.Idle, store.abPhase.value)
        } finally {
            dir.deleteRecursively()
        }
    }

    // ==================== 4. BPM Detection, Smart DJ Crossfade, AutoQueue Radio ====================

    @Test
    fun bpmDetectorAccuratelyDetectsSynthetic120BpmClickTrackAndPlansCrossfade() {
        val sr = 22_050
        val durationSec = 16.0
        val total = (sr * durationSec).toInt()
        val samples = FloatArray(total)
        // Generate crisp 120 BPM percussive pulses (every 0.5 seconds)
        val beatInterval = (0.5 * sr).toInt()
        var pos = (0.1 * sr).toInt()
        while (pos < total) {
            val pulseLen = minOf(1200, total - pos)
            for (k in 0 until pulseLen) {
                val env = exp(-k / 220.0)
                samples[pos + k] = (env * sin(2.0 * PI * 180.0 * k / sr)).toFloat()
            }
            pos += beatInterval
        }

        val analysis = BpmAndBeatMixAnalyzer.analyzeMonoSamples(samples, sr, durationSec)
        assertTrue("Expected BPM near 120, got ${analysis.bpm}", abs(analysis.bpm - 120.0) <= 2.0)
        assertTrue("Expected reliable confidence, got ${analysis.confidence}", analysis.isReliable)

        val incoming = analysis.copy(bpm = 122.0)
        val plan = BpmAndBeatMixAnalyzer.planSmartCrossfade(
            outgoing = analysis,
            incoming = incoming,
            outgoingDurationSec = 180.0,
            config = SmartDjCrossfadeConfig(enabled = true, barAligned = true, crossfadeBars = 2)
        )
        assertTrue(plan.barAligned)
        assertTrue(plan.isHarmonicTempoMatch)
        assertEquals(4.0, plan.crossfadeDurationSec, 0.25)
    }

    @Test
    fun autoQueueRadioEngineRanksByModeAndExcludesExistingQueue() {
        val seed = Track("s1", "local", "tx", "Sunny Day", "Jay Chou", "Ye Hui Mei")
        val sameArtist = Track("c1", "local", "tx", "Qi Li Xiang", "Jay Chou", "Common Jasmine Orange")
        val similarMood = Track("c2", "local", "tx", "Summer Breeze", "Indie Band", "Bright EP")
        val darkMetal = Track("c3", "local", "tx", "Dark Metal Rain", "Heavy Act", "Nightmare")
        val alreadyQueued = Track("c4", "local", "tx", "Queued Song", "Jay Chou", "Ye Hui Mei")

        val acousticCache = mapOf(
            seed.stableKey to TrackAcousticProfile(valence = 0.7, energy = 0.4, estimatedBpm = 110.0),
            sameArtist.stableKey to TrackAcousticProfile(valence = 0.2, energy = -0.1, estimatedBpm = 90.0),
            similarMood.stableKey to TrackAcousticProfile(valence = 0.72, energy = 0.42, estimatedBpm = 112.0),
            darkMetal.stableKey to TrackAcousticProfile(valence = -0.85, energy = 0.9, estimatedBpm = 175.0)
        )

        val moodRecs = AutoQueueRadioEngine.recommendNext(
            seed = seed,
            candidates = listOf(sameArtist, similarMood, darkMetal, alreadyQueued),
            existingQueueKeys = setOf(alreadyQueued.stableKey),
            mode = AutoQueueRadioMode.ACOUSTIC_MOOD,
            limit = 3,
            acousticCache = acousticCache
        )
        assertFalse(moodRecs.any { it.track.id == "c4" })
        assertEquals("c2", moodRecs.first().track.id)

        val artistRecs = AutoQueueRadioEngine.recommendNext(
            seed = seed,
            candidates = listOf(sameArtist, similarMood, darkMetal),
            mode = AutoQueueRadioMode.SAME_ARTIST_AND_STYLE,
            limit = 3,
            acousticCache = acousticCache
        )
        assertEquals("c1", artistRecs.first().track.id)
    }

    // ==================== 5. Audiobook & Podcast Pro ====================

    @Test
    fun audiobookPodcastProChaptersSpeedClampSmartSpeedAndResume() {
        val notes = """
            00:00 开场与介绍
            [05:30] - 核心架构讨论
            - (1:02:15) 问答环节
        """.trimIndent()
        val chapters = ChapterMarkerParser.parseFromDescription(notes, totalDurationSec = 4200.0)
        assertEquals(3, chapters.size)
        assertEquals(0.0, chapters[0].startSec, 0.01)
        assertEquals(330.0, chapters[1].startSec, 0.01)
        assertEquals(3735.0, chapters[2].startSec, 0.01)
        assertEquals(1, ChapterMarkerParser.currentChapterIndex(400.0, chapters))

        // Smart Speed silence compression detection
        val sr = 16_000
        val pcm = FloatArray(sr * 3) // 1s speech, 1s silence, 1s speech
        for (i in 0 until sr) pcm[i] = (0.4 * sin(2.0 * PI * 300.0 * i / sr)).toFloat()
        for (i in sr * 2 until sr * 3) pcm[i] = (0.4 * sin(2.0 * PI * 300.0 * i / sr)).toFloat()
        val ss = SmartSpeedSilenceAnalyzer.analyzeMonoPcm(pcm, sr)
        assertEquals(1, ss.silenceSpans.size)
        assertEquals(1.0f, ss.speedMultiplierAt(0.5), 0.01f)
        assertTrue(ss.speedMultiplierAt(1.5) >= 1.65f)
        assertTrue(ss.estimatedTimeSavedSec > 0.3)

        // Per-show profile speed clamp (0.75x..3.0x), skip intro/outro, and per-episode resume
        val dir = Files.createTempDirectory("xinran-podcast").toFile()
        try {
            val svc = AudiobookPodcastProService(dir)
            val showKey = "pod::tech-talk"
            val updated = svc.updateShowProfile(showKey, "Tech Talk") {
                it.copy(playbackRate = 5.0f, skipIntroSec = 45, skipOutroSec = 30, smartSpeedEnabled = true)
            }
            assertEquals(ShowPlaybackProfile.MAX_SPEED, updated.playbackRate, 0.001f)
            assertEquals(45_000L, svc.resolveStartPositionMs("ep-1", showKey))
            assertTrue(svc.shouldSkipOutro(showKey, positionMs = 575_000L, durationMs = 600_000L))

            svc.recordEpisodeProgress("ep-1", showKey, positionMs = 123_000L, durationMs = 600_000L, chapterIndex = 1)
            val reloaded = AudiobookPodcastProService(dir)
            assertEquals(123_000L, reloaded.getResumePositionMs("ep-1"))
            assertEquals(123_000L, reloaded.resolveStartPositionMs("ep-1", showKey))
        } finally {
            dir.deleteRecursively()
        }
    }

    // ==================== 6. DSD64 DSF/DFF Soft-Decoder & APE/WavPack/Ogg Inspector ====================

    @Test
    fun dsfAndDffHeaderParserAndFirLutSoftDecoderRecoverSineWave() = runBlocking {
        val dsdRate = 2_822_400 // DSD64
        val durationSec = 0.05  // 50 ms -> 141,120 1-bit samples -> 17,640 bytes/ch
        val totalBits = (dsdRate * durationSec).toInt()
        val bytesPerCh = totalBits / 8

        // Generate 1st-order delta-sigma 1-bit PDM encoding of a 1 kHz sine wave
        val lsbBytes = encodeDeltaSigma1Bit(1000.0, dsdRate, totalBits, lsbFirst = true)
        val msbBytes = encodeDeltaSigma1Bit(1000.0, dsdRate, totalBits, lsbFirst = false)

        val dir = Files.createTempDirectory("xinran-dsd-test").toFile()
        try {
            // 1. Sony DSF file
            val dsfFile = File(dir, "sine1k.dsf")
            dsfFile.writeBytes(buildSyntheticDsf(dsdRate, totalBits.toLong(), lsbBytes, lsbBytes))
            val dsfMeta = NativeDsdSoftDecoder.inspectDsd(dsfFile)
            assertNotNull(dsfMeta)
            assertEquals(DsdContainerFormat.DSF, dsfMeta!!.container)
            assertEquals(DsdRateTier.DSD64, dsfMeta.rateTier)
            assertEquals(2, dsfMeta.channels)
            assertTrue(dsfMeta.lsbFirst)

            val wavOut = NativeDsdSoftDecoder.decodeToCachedWav(
                sourceFile = dsfFile,
                cacheDir = File(dir, "cache"),
                options = DsdDecodeOptions(targetSampleRate = DsdTargetSampleRate.HZ_44100, gainBoostDb = 0.0)
            )
            assertTrue(wavOut.exists() && wavOut.length() > 44L)
            val decoded = NativeDsdSoftDecoder.decodeToPcm(
                dsfFile,
                DsdDecodeOptions(targetSampleRate = DsdTargetSampleRate.HZ_44100, gainBoostDb = 0.0)
            )
            assertEquals(44_100, decoded.sampleRate)
            assertEquals(2, decoded.channels.size)
            // Verify recovered 1 kHz sine wave has clean RMS energy (~0.35 for 0.5 peak sine) and near-zero DC
            val leftPcm = decoded.channels[0]
            val r = rms(leftPcm, 100, leftPcm.size - 100)
            val dc = abs((100 until leftPcm.size - 100).map { leftPcm[it].toDouble() }.average())
            assertTrue("Expected recovered sine RMS > 0.25, got $r", r > 0.25)
            assertTrue("Expected near-zero DC offset, got $dc", dc < 0.05)

            // 2. Philips DSDIFF (.dff) file
            val dffFile = File(dir, "sine1k.dff")
            dffFile.writeBytes(buildSyntheticDff(dsdRate, msbBytes, msbBytes, title = "DSD Test", artist = "Xinran"))
            val dffMeta = NativeDsdSoftDecoder.inspectDsd(dffFile)
            assertNotNull(dffMeta)
            assertEquals(DsdContainerFormat.DFF, dffMeta!!.container)
            assertEquals(DsdRateTier.DSD64, dffMeta.rateTier)
            assertEquals("DSD Test", dffMeta.title)
            assertEquals("Xinran", dffMeta.artist)
            val dffDecoded = NativeDsdSoftDecoder.decodeToPcm(
                dffFile,
                DsdDecodeOptions(targetSampleRate = DsdTargetSampleRate.HZ_44100, gainBoostDb = 0.0)
            )
            assertTrue(rms(dffDecoded.channels[0], 100, dffDecoded.channels[0].size - 100) > 0.25)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun hiResFormatInspectorParsesApeWavPackAndOggVorbisHeaders() {
        // 1. Synthetic APE v3990 header (44.1 kHz, 2ch, 24-bit, 10 frames * 73728 blocks)
        val ape = ByteBuffer.allocate(76).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("MAC ".toByteArray(Charsets.US_ASCII))
            putShort(3990.toShort())
            putShort(0)
            putInt(52) // descriptor bytes -> header starts at offset 52
            position(52)
            putShort(3000.toShort()) // High compression
            putShort(0)
            putInt(73728) // blocksPerFrame
            putInt(73728) // finalFrameBlocks
            putInt(10)    // totalFrames
            putShort(24.toShort()) // bitsPerSample
            putShort(2.toShort())  // channels
            putInt(44_100)         // sampleRate
        }.array()
        val apeInfo = HiResFormatInspector.parseApe(ape, fileSize = 5_000_000L)
        assertNotNull(apeInfo)
        assertEquals(44_100, apeInfo!!.sampleRateHz)
        assertEquals(24, apeInfo.bitsPerSample)
        assertEquals(2, apeInfo.channels)
        assertEquals(737280.0 / 44_100.0, apeInfo.durationSec!!, 0.05)

        // 2. Synthetic WavPack header (96 kHz -> srIdx=13, 24-bit -> bytesPerSample=3 -> flags&3=2, stereo)
        val wvFlags = 2 or (13 shl 23)
        val wv = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("wvpk".toByteArray(Charsets.US_ASCII))
            putInt(24)
            putShort(0x0407)
            put(0); put(0)
            putInt(96_000 * 10) // 10 seconds
            putInt(0)
            putInt(96_000)
            putInt(wvFlags)
            putInt(0)
        }.array()
        val wvInfo = HiResFormatInspector.parseWavPack(wv, fileSize = 3_000_000L)
        assertNotNull(wvInfo)
        assertEquals(96_000, wvInfo!!.sampleRateHz)
        assertEquals(24, wvInfo.bitsPerSample)
        assertEquals(2, wvInfo.channels)
        assertEquals(10.0, wvInfo.durationSec!!, 0.01)

        // 3. Synthetic Ogg Vorbis (identification packet + comment packet + granule position = 48000*5 = 5s)
        val ogg = buildSyntheticOggVorbis(sampleRate = 48_000, channels = 2, durationSec = 5, title = "Vorbis Song", artist = "Tester")
        val oggInfo = HiResFormatInspector.parseOggVorbis(ogg, ogg)
        assertNotNull(oggInfo)
        assertEquals(48_000, oggInfo!!.sampleRateHz)
        assertEquals(2, oggInfo.channels)
        assertEquals(5.0, oggInfo.durationSec!!, 0.01)
        assertEquals("Vorbis Song", oggInfo.title)
        assertEquals("Tester", oggInfo.artist)
    }

    // ==================== 7. Instant On-Device Stems Separator & 4-Track Mixer ====================

    @Test
    fun instantDspStemsSeparatorIsolatesBassVocalsAndSideInstrumentsAndMixerRoutesSoloMute() {
        val sr = 44_100
        val n = 8192
        // Construct composite stereo signal:
        // - 80 Hz centered bass
        // - 1000 Hz centered vocal
        // - 2500 Hz hard-panned left guitar (L = +x, R = -x -> pure Side energy)
        val left = FloatArray(n)
        val right = FloatArray(n)
        for (i in 0 until n) {
            val t = i.toDouble() / sr
            val bass = 0.30 * sin(2.0 * PI * 80.0 * t)
            val vocal = 0.30 * sin(2.0 * PI * 1000.0 * t)
            val sideInst = 0.25 * sin(2.0 * PI * 2500.0 * t)
            left[i] = (bass + vocal + sideInst).toFloat()
            right[i] = (bass + vocal - sideInst).toFloat()
        }

        val sep = InstantDspStemsSeparator.separateStereoPcm(left, right, sr)
        assertEquals(n, sep.frameCount)
        assertEquals(4, sep.stems.size)

        val bassRms = rms(sep.stems[StemTrackKind.BASS]!!.left, 1024, n - 1024)
        val vocalRms = rms(sep.stems[StemTrackKind.VOCALS]!!.left, 1024, n - 1024)
        val otherRms = rms(sep.stems[StemTrackKind.OTHER]!!.left, 1024, n - 1024)
        assertTrue("Bass stem should carry 80 Hz energy ($bassRms)", bassRms > 0.12)
        assertTrue("Vocals stem should carry centered 1 kHz energy ($vocalRms)", vocalRms > 0.12)
        assertTrue("Other stem should carry panned Side instrument energy ($otherRms)", otherRms > 0.10)

        // Verify studio console Solo / Mute routing & 4-track PCM mixing
        val soloVocals = StemsMixerPreset.ACAPELLA_VOCALS.state
        assertEquals(0f, soloVocals.effectiveGain(StemTrackKind.BASS), 0.001f)
        assertEquals(1.15f, soloVocals.effectiveGain(StemTrackKind.VOCALS), 0.001f)

        val karaoke = StemsMixerState.karaokeBacking()
        assertEquals(0f, karaoke.effectiveGain(StemTrackKind.VOCALS), 0.001f)
        assertEquals(1f, karaoke.effectiveGain(StemTrackKind.OTHER), 0.001f)

        val mixL = FloatArray(512)
        val mixR = FloatArray(512)
        val meters = FourTrackStemMixer.mixFrames(sep, soloVocals, 2048, 512, mixL, mixR)
        assertTrue(meters[StemTrackKind.VOCALS]!! > 0.1f)
        assertEquals(0f, meters[StemTrackKind.BASS]!!, 0.001f)
        assertTrue(rms(mixL, 0, 512) > 0.1)
    }

    @Test
    fun demucsHttpClientEnforcesSameOriginStemUrls() {
        val base = "http://192.168.1.50:8765"
        val rel = DemucsHttpClient.resolveSameOriginStemUrl(base, "/v1/stems/abc123/vocals.wav")
        assertEquals("http://192.168.1.50:8765/v1/stems/abc123/vocals.wav", rel.toString())

        val sameAbs = DemucsHttpClient.resolveSameOriginStemUrl(base, "http://192.168.1.50:8765/v1/stems/abc123/drums.wav")
        assertEquals("http://192.168.1.50:8765/v1/stems/abc123/drums.wav", sameAbs.toString())

        // Cross-origin host, port, scheme, and protocol-relative URLs must be rejected
        val malicious = listOf(
            "http://evil.example.com:8765/v1/stems/abc/vocals.wav",
            "http://192.168.1.50:9999/v1/stems/abc/vocals.wav",
            "https://192.168.1.50:8765/v1/stems/abc/vocals.wav",
            "//evil.example.com/v1/stems/abc/vocals.wav"
        )
        for (bad in malicious) {
            var rejected = false
            try {
                DemucsHttpClient.resolveSameOriginStemUrl(base, bad)
            } catch (_: IllegalArgumentException) {
                rejected = true
            }
            assertTrue("Expected cross-origin stem URL to be rejected: $bad", rejected)
        }
    }

    // ==================== 8. Wave 4A Audit Regression Tests ====================

    @Test
    fun xinranAudioProcessorBypasses24Bit32BitAndMultichannelWithoutThrowing() {
        val processor = XinranAudioProcessor(DspConfig(enabled = true, eqEnabled = true))

        val pcm24 = AudioProcessor.AudioFormat(96_000, 2, C.ENCODING_PCM_24BIT)
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, processor.configure(pcm24))
        assertFalse(processor.isActive)

        val pcm32 = AudioProcessor.AudioFormat(96_000, 2, C.ENCODING_PCM_32BIT)
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, processor.configure(pcm32))
        assertFalse(processor.isActive)

        val surround51 = AudioProcessor.AudioFormat(48_000, 6, C.ENCODING_PCM_16BIT)
        assertEquals(AudioProcessor.AudioFormat.NOT_SET, processor.configure(surround51))
        assertFalse(processor.isActive)

        val stereo16 = AudioProcessor.AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT)
        assertEquals(stereo16, processor.configure(stereo16))
        processor.flush()
        assertTrue(processor.isActive)

        // Switching convolver preset never blocks queueInput and activates cleanly via helper
        processor.updateConfig { it.copy(convolverPreset = BuiltInIrPreset.WARM_STUDIO, convolverWetMix = 0.5f) }
        processor.rebuildConvolverBlockingForTest(48_000)
        assertTrue(processor.hasActiveConvolver())
    }

    @Test
    fun deviceAudioProfileMergePreservesLiveReplayGainSilenceTrimmerAndHeadTracking() {
        val liveConfig = DspConfig(
            enabled = true,
            eqEnabled = false,
            replayGainDb = -5.2f,
            silenceTrimmerEnabled = true,
            silenceThresholdDb = -46f,
            headTrackingEnabled = true,
            headTrackingStrength = 0.85f
        )
        val savedBtProfile = DspConfig(
            enabled = true,
            eqEnabled = true,
            eqPreset = ParametricEqPreset.VOCAL,
            autoEqProfile = HeadphoneAutoEqProfile.SONY_WH1000XM5,
            crossfeedPreset = CrossfeedPreset.NATURAL,
            channelBalance = 0.15f,
            monoDownmix = false,
            convolverPreset = BuiltInIrPreset.JAZZ_CLUB,
            convolverWetMix = 0.35f,
            replayGainDb = 0f,
            silenceTrimmerEnabled = false,
            headTrackingEnabled = false
        )

        val merged = AudioDeviceAutoSwitchHelper.mergeDeviceProfile(liveConfig, savedBtProfile)
        // Device-specific settings applied
        assertTrue(merged.eqEnabled)
        assertEquals(ParametricEqPreset.VOCAL, merged.eqPreset)
        assertEquals(HeadphoneAutoEqProfile.SONY_WH1000XM5, merged.autoEqProfile)
        assertEquals(CrossfeedPreset.NATURAL, merged.crossfeedPreset)
        assertEquals(0.15f, merged.channelBalance, 0.001f)
        assertEquals(BuiltInIrPreset.JAZZ_CLUB, merged.convolverPreset)
        assertEquals(0.35f, merged.convolverWetMix, 0.001f)
        // Live per-track & spatial settings preserved
        assertEquals(-5.2f, merged.replayGainDb, 0.001f)
        assertTrue(merged.silenceTrimmerEnabled)
        assertEquals(-46f, merged.silenceThresholdDb, 0.001f)
        assertTrue(merged.headTrackingEnabled)
        assertEquals(0.85f, merged.headTrackingStrength, 0.001f)
    }

    @Test
    fun streamingWavLufsMeasuresAccurateLoudnessWithoutNormalizationCrush() = runBlocking {
        val dir = Files.createTempDirectory("xinran-streaming-lufs").toFile()
        try {
            val sr = 48_000
            val frames = sr * 2 // 2.0 seconds
            // Stereo 1 kHz sine at amplitude 0.7079 (-3 dBFS peak per channel -> stereo K-weighted ~ -3 LUFS)
            val amp = 0.7079f
            val left = FloatArray(frames) { i -> (amp * sin(2.0 * PI * 1000.0 * i / sr)).toFloat() }
            val right = left.copyOf()

            val wav16 = File(dir, "sine_minus3db_16bit.wav")
            NativeDsdSoftDecoder.writeWavFile(wav16, arrayOf(left, right), sr, float32 = false)

            val m16 = BatchAlbumLoudnessScanner.analyzeWavFileStreaming(wav16)
            assertEquals(2.0, m16.durationSec, 0.02)
            assertTrue(
                "Streaming WAV LUFS for -3 dBFS stereo sine must be near -3 LUFS (NOT -60 LUFS!), got ${m16.integratedLufs}",
                m16.integratedLufs in -4.5..-1.5
            )

            // Also verify default BatchAlbumLoudnessScanner (streaming path) saves accurate LUFS
            val store = ReplayGainStore(dir)
            val scanner = BatchAlbumLoudnessScanner(store)
            val results = scanner.scanBatch(
                listOf(BatchScanItem("wav-track-1", "Sine -3dB", "alb-wav", wav16)),
                forceRescan = true
            )
            val scanned = results["wav-track-1"]
            assertNotNull(scanned)
            assertEquals(m16.integratedLufs, scanned!!.integratedLufs, 0.05)

            // Also verify 32-bit float WAV streaming
            val wav32f = File(dir, "sine_minus3db_float32.wav")
            NativeDsdSoftDecoder.writeWavFile(wav32f, arrayOf(left, right), sr, float32 = true)
            val m32f = BatchAlbumLoudnessScanner.analyzeWavFileStreaming(wav32f)
            assertEquals(m16.integratedLufs, m32f.integratedLufs, 0.1)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun streamingDsd64DsfToWavProducesValidHeaderAndNonZeroPcm() = runBlocking {
        val dsdRate = 2_822_400
        val durationSec = 0.12 // ~5,292 output frames at 44.1 kHz (> 4096 streaming chunk boundary)
        val totalBits = (dsdRate * durationSec).toInt()
        val lsbBytes = encodeDeltaSigma1Bit(1000.0, dsdRate, totalBits, lsbFirst = true)

        val dir = Files.createTempDirectory("xinran-dsd-stream").toFile()
        try {
            val dsfFile = File(dir, "stream_test.dsf")
            dsfFile.writeBytes(buildSyntheticDsf(dsdRate, totalBits.toLong(), lsbBytes, lsbBytes))

            val wavOut = NativeDsdSoftDecoder.decodeToCachedWav(
                sourceFile = dsfFile,
                cacheDir = File(dir, "cache"),
                options = DsdDecodeOptions(targetSampleRate = DsdTargetSampleRate.HZ_44100, gainBoostDb = 0.0)
            )
            assertTrue(wavOut.exists())
            val wavBytes = wavOut.readBytes()
            assertTrue("WAV file must exceed 44-byte header", wavBytes.size > 44)
            val hdr = ByteBuffer.wrap(wavBytes, 0, 44).order(ByteOrder.LITTLE_ENDIAN)
            assertEquals("RIFF", String(wavBytes, 0, 4, Charsets.US_ASCII))
            assertEquals(wavBytes.size - 8, hdr.getInt(4))
            assertEquals("WAVE", String(wavBytes, 8, 4, Charsets.US_ASCII))
            assertEquals("data", String(wavBytes, 36, 4, Charsets.US_ASCII))
            assertEquals(wavBytes.size - 44, hdr.getInt(40))

            // Verify non-zero decoded PCM signal energy
            val decodedWav = InstantDspStemsSeparator.readStereoWavUnnormalized(wavOut)
            assertEquals(44_100, decodedWav.sampleRate)
            assertTrue("Expected > 4096 decoded frames, got ${decodedWav.left.size}", decodedWav.left.size > 4096)
            val signalRms = rms(decodedWav.left, 200, decodedWav.left.size - 200)
            assertTrue("Expected non-zero streamed DSD PCM RMS > 0.20, got $signalRms", signalRms > 0.20)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun stemsSeparatorPreservesFullDurationAndLoudnessAndMixerLoadsFromFiles() = runBlocking {
        val dir = Files.createTempDirectory("xinran-stems-full").toFile()
        try {
            val sr = 44_100
            val frames = (sr * 3.8).toInt() // 3.8 seconds (> 3.5s, would fail under old 3s WavIrLoader cap)
            val left = FloatArray(frames)
            val right = FloatArray(frames)
            for (i in 0 until frames) {
                val t = i.toDouble() / sr
                val bass = 0.35 * sin(2.0 * PI * 80.0 * t)
                val vocal = 0.35 * sin(2.0 * PI * 1000.0 * t)
                left[i] = (bass + vocal).toFloat()
                right[i] = (bass + vocal).toFloat()
            }
            val srcWav = File(dir, "long_track_3_8s.wav")
            NativeDsdSoftDecoder.writeWavFile(srcWav, arrayOf(left, right), sr, float32 = false)

            val outDir = File(dir, "stems_out")
            val sepFiles = InstantDspStemsSeparator.separateWavFileToDir(srcWav, "track-long", outDir)
            assertEquals(4, sepFiles.files.size)

            // Verify full duration (>3.5s) and preserved loudness (no -50 dB crush)
            val vocalWav = InstantDspStemsSeparator.readStereoWavUnnormalized(sepFiles.files[StemTrackKind.VOCALS]!!)
            assertEquals(frames, vocalWav.left.size)
            val vocalRms = rms(vocalWav.left, 2048, frames - 2048)
            assertTrue("Separated vocal stem RMS must preserve loudness (> 0.15, no -50 dB crush), got $vocalRms", vocalRms > 0.15)

            // Verify FourTrackStemMixer.loadStemsFromFiles loads all 4 stems cleanly
            val mixer = FourTrackStemMixer()
            mixer.loadStemsFromFiles(sepFiles)
            val state = mixer.uiState.value
            assertTrue("Mixer durationMs should be ~3800 ms (no 3s truncation), got ${state.durationMs}", state.durationMs >= 3_750L)
            mixer.release()
        } finally {
            dir.deleteRecursively()
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun musicAlarmAndSleepServiceMinuteTimerTicksDownAndFiresExpiration() = runTest {
        val dir = Files.createTempDirectory("xinran-sleep-timer").toFile()
        try {
            val svc = MusicAlarmAndSleepService(storageDir = dir, context = null, timerScope = this, tickIntervalMs = 1_000L)
            var expiredCount = 0
            svc.onSleepTimerExpired = { expiredCount++ }

            svc.startMinuteTimer(minutes = 1)
            assertEquals(SleepTimerMode.MINUTES, svc.sleep.value.mode)
            assertEquals(60, svc.sleep.value.remainingSeconds)

            advanceTimeBy(1_000L)
            runCurrent()
            assertEquals(59, svc.sleep.value.remainingSeconds)
            assertEquals(0, expiredCount)

            advanceTimeBy(59_000L)
            runCurrent()
            assertEquals(1, expiredCount)
            assertEquals(SleepTimerMode.OFF, svc.sleep.value.mode)
            assertEquals(0, svc.sleep.value.remainingSeconds)

            // Cancelling mid-countdown prevents expiration
            svc.startMinuteTimer(minutes = 1)
            advanceTimeBy(5_000L)
            runCurrent()
            assertEquals(55, svc.sleep.value.remainingSeconds)
            svc.cancelSleepTimer()
            advanceTimeBy(120_000L)
            runCurrent()
            assertEquals(1, expiredCount)
            assertEquals(SleepTimerMode.OFF, svc.sleep.value.mode)
        } finally {
            dir.deleteRecursively()
        }
    }

    // ==================== Test Signal Helpers ====================

    private fun rms(arr: FloatArray, start: Int, end: Int): Double {
        var sum = 0.0
        val count = (end - start).coerceAtLeast(1)
        for (i in start until end) sum += arr[i] * arr[i]
        return sqrt(sum / count)
    }

    private fun encodeDeltaSigma1Bit(freqHz: Double, dsdRate: Int, totalBits: Int, lsbFirst: Boolean): ByteArray {
        val out = ByteArray(totalBits / 8)
        var integrator = 0.0
        var byteIdx = 0
        for (b in 0 until out.size) {
            var packed = 0
            for (bit in 0 until 8) {
                val sampleIdx = b * 8 + bit
                val target = 0.5 * sin(2.0 * PI * freqHz * sampleIdx / dsdRate)
                val outBit = if (integrator + target >= 0.0) 1 else 0
                integrator += target - (if (outBit == 1) 1.0 else -1.0)
                if (outBit == 1) {
                    packed = if (lsbFirst) (packed or (1 shl bit)) else (packed or (1 shl (7 - bit)))
                }
            }
            out[byteIdx++] = packed.toByte()
        }
        return out
    }

    private fun buildSyntheticDsf(sampleRate: Int, sampleCount: Long, ch0: ByteArray, ch1: ByteArray): ByteArray {
        val blockSize = 4096
        val numBlocks = (ch0.size + blockSize - 1) / blockSize
        val dataPayloadSize = numBlocks * blockSize * 2L
        val totalFileSize = 28L + 52L + 12L + dataPayloadSize
        val baos = ByteArrayOutputStream()
        // DSD chunk (28 bytes)
        baos.write(ByteBuffer.allocate(28).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("DSD ".toByteArray(Charsets.US_ASCII))
            putLong(28L)
            putLong(totalFileSize)
            putLong(0L)
        }.array())
        // fmt chunk (52 bytes)
        baos.write(ByteBuffer.allocate(52).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putLong(52L)
            putInt(1) // format version
            putInt(0) // DSD raw
            putInt(2) // stereo type
            putInt(2) // channel count
            putInt(sampleRate)
            putInt(1) // LSB-first
            putLong(sampleCount)
            putInt(blockSize)
            putInt(0)
        }.array())
        // data chunk header (12 bytes)
        baos.write(ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("data".toByteArray(Charsets.US_ASCII))
            putLong(12L + dataPayloadSize)
        }.array())
        // Interleaved blocks
        for (blk in 0 until numBlocks) {
            val offset = blk * blockSize
            val b0 = ByteArray(blockSize) { 0x69 }
            val b1 = ByteArray(blockSize) { 0x69 }
            val len = minOf(blockSize, ch0.size - offset)
            if (len > 0) {
                System.arraycopy(ch0, offset, b0, 0, len)
                System.arraycopy(ch1, offset, b1, 0, len)
            }
            baos.write(b0)
            baos.write(b1)
        }
        return baos.toByteArray()
    }

    private fun buildSyntheticDff(sampleRate: Int, ch0: ByteArray, ch1: ByteArray, title: String, artist: String): ByteArray {
        fun chunk(id: String, payload: ByteArray): ByteArray {
            val pad = payload.size and 1
            return ByteBuffer.allocate(12 + payload.size + pad).order(ByteOrder.BIG_ENDIAN).apply {
                put(id.toByteArray(Charsets.US_ASCII))
                putLong(payload.size.toLong())
                put(payload)
                if (pad == 1) put(0)
            }.array()
        }
        val fsChunk = chunk("FS  ", ByteBuffer.allocate(4).order(ByteOrder.BIG_ENDIAN).putInt(sampleRate).array())
        val chnlChunk = chunk("CHNL", ByteBuffer.allocate(10).order(ByteOrder.BIG_ENDIAN).putShort(2).put("SLFT".toByteArray()).put("SRGT".toByteArray()).array())
        val cmprChunk = chunk("CMPR", "DSD \u0003DSD".toByteArray(Charsets.US_ASCII))
        val propPayload = ByteArrayOutputStream().apply {
            write("SND ".toByteArray(Charsets.US_ASCII))
            write(fsChunk); write(chnlChunk); write(cmprChunk)
        }.toByteArray()
        val propChunk = chunk("PROP", propPayload)

        val ditiPayload = ByteBuffer.allocate(4 + title.toByteArray().size).order(ByteOrder.BIG_ENDIAN)
            .putInt(title.toByteArray().size).put(title.toByteArray()).array()
        val diarPayload = ByteBuffer.allocate(4 + artist.toByteArray().size).order(ByteOrder.BIG_ENDIAN)
            .putInt(artist.toByteArray().size).put(artist.toByteArray()).array()
        val diinChunk = chunk("DIIN", chunk("DITI", ditiPayload) + chunk("DIAR", diarPayload))

        val interleaved = ByteArray(ch0.size * 2)
        for (i in ch0.indices) {
            interleaved[i * 2] = ch0[i]
            interleaved[i * 2 + 1] = ch1[i]
        }
        val dsdDataChunk = chunk("DSD ", interleaved)

        val body = "DSD ".toByteArray(Charsets.US_ASCII) + propChunk + diinChunk + dsdDataChunk
        return ByteBuffer.allocate(12 + body.size).order(ByteOrder.BIG_ENDIAN).apply {
            put("FRM8".toByteArray(Charsets.US_ASCII))
            putLong(body.size.toLong())
            put(body)
        }.array()
    }

    private fun buildSyntheticOggVorbis(sampleRate: Int, channels: Int, durationSec: Int, title: String, artist: String): ByteArray {
        fun oggPage(payload: ByteArray, granule: Long, seq: Int): ByteArray {
            val out = ByteBuffer.allocate(27 + 1 + payload.size).order(ByteOrder.LITTLE_ENDIAN)
            out.put("OggS".toByteArray(Charsets.US_ASCII))
            out.put(0) // version
            out.put(0) // header type
            out.putLong(granule)
            out.putInt(1) // serial
            out.putInt(seq)
            out.putInt(0) // crc
            out.put(1) // 1 segment
            out.put(payload.size.toByte())
            out.put(payload)
            return out.array()
        }
        val idPkt = ByteBuffer.allocate(30).order(ByteOrder.LITTLE_ENDIAN).apply {
            put(1); put("vorbis".toByteArray())
            putInt(0) // version
            put(channels.toByte())
            putInt(sampleRate)
            putInt(0); putInt(192_000); putInt(0)
            put(0); put(1)
        }.array()
        val comments = listOf("TITLE=$title", "ARTIST=$artist")
        val vendor = "xinran".toByteArray()
        val commBaos = ByteArrayOutputStream().apply {
            write(3); write("vorbis".toByteArray())
            write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(vendor.size).array())
            write(vendor)
            write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(comments.size).array())
            for (c in comments) {
                val b = c.toByteArray(Charsets.UTF_8)
                write(ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(b.size).array())
                write(b)
            }
            write(1)
        }.toByteArray()
        return oggPage(idPkt, 0L, 0) + oggPage(commBaos, (sampleRate * durationSec).toLong(), 1)
    }
}
